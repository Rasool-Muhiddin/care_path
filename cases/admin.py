import io
import zipfile
from datetime import timedelta

from django import forms
from django.contrib import admin, messages
from django.db.models import Count, Exists, OuterRef
from django.http import HttpResponse
from django.urls import reverse
from django.utils import timezone
from django.utils.html import format_html, format_html_join
from django.utils.text import Truncator

from axon_admin.actions import XLSX_CONTENT_TYPE, ExportActionsMixin, SafeSaveMixin, confirm_action
from devices.models import engineers_of_device, engineers_prefetch
from treatments.models import TreatmentSession

from .attack_types import AttackTypes, SeverityColor
from .export import build_case_workbook_bytes, export_filename
from .models import AttackEvent, AttackLogConfirmation, Case, CaseStatus, CaseVisit, CaseVisitCounter, SeizureType


class SessionInline(admin.TabularInline):
    """Correct session dates, durations and currents in place."""

    model = TreatmentSession
    extra = 0
    fields = ("session_date", "duration_minutes", "stimulation_current", "device", "performed_by", "doctor_notes", "logged_late", "created_at")
    readonly_fields = ("created_at",)
    autocomplete_fields = ("device", "performed_by")
    ordering = ("-session_date", "-id")
    show_change_link = True


class AttackInline(admin.TabularInline):
    model = AttackEvent
    extra = 0
    fields = ("occurred_at", "time_is_approximate", "duration_seconds", "severity", "took_medication",
              "seizure_type", "is_milder", "milder_note", "created_at")
    readonly_fields = ("is_milder", "milder_note", "created_at")  # milder: history only
    ordering = ("-occurred_at", "-id")
    show_change_link = True


class ConfirmationInline(admin.TabularInline):
    model = AttackLogConfirmation
    extra = 0
    fields = ("had_unlogged", "confirmed_at")
    readonly_fields = ("had_unlogged", "confirmed_at")
    can_delete = False
    show_change_link = True

    def has_add_permission(self, request, obj=None):
        return False


class ActivityFilter(admin.SimpleListFilter):
    """Active cases with / without a session in the last 7 days."""

    title = "session activity"
    parameter_name = "activity"
    days = 7

    def lookups(self, request, model_admin):
        return (("inactive", f"Active, no session in {self.days} days"), ("active", f"Session in last {self.days} days"))

    def queryset(self, request, queryset):
        if self.value() not in ("inactive", "active"):
            return queryset
        recent = TreatmentSession.objects.filter(
            case=OuterRef("pk"), session_date__gte=timezone.now() - timedelta(days=self.days)
        )
        queryset = queryset.annotate(_recent=Exists(recent))
        if self.value() == "inactive":
            return queryset.exclude(status=CaseStatus.CLOSED).filter(_recent=False)
        return queryset.filter(_recent=True)


class SeizureTypeColorsWidget(forms.MultiWidget):
    """One list of seizure types per color, most severe color first."""

    def __init__(self):
        choices = [("", "— not used —"), *SeizureType.choices]
        super().__init__({c.key: forms.Select(choices=choices) for c in SeverityColor})

    def decompress(self, value):
        codes = {item["color"]: item["code"] for item in value or []}
        return [codes.get(c.key, "") for c in SeverityColor]

    def render(self, name, value, attrs=None, renderer=None):
        # The stored value, or after a form error the codes as submitted
        if not value or isinstance(value[0], dict):
            value = self.decompress(value)
        return format_html("<div>{}</div>", format_html_join("", (
            '<p style="margin:0 0 6px"><label for="{0}" style="display:inline-block;width:70px;padding:2px 8px;'
            'margin-right:8px;border-radius:4px;background:#{1};color:#{2}">{3}</label>{4}</p>'
        ), (
            (f"id_{name}_{c.key}", c.color, c.text_color, c.label,
             widget.render(f"{name}_{c.key}", code, {"id": f"id_{name}_{c.key}"}, renderer))
            for c, widget, code in zip(SeverityColor, self.widgets, value)
        )))


class SeizureTypeColorsField(forms.MultiValueField):
    """Case.seizure_type_colors. A color cannot be used twice by design; the
    other rules are in Case.clean()."""

    def __init__(self, **kwargs):
        choices = [("", ""), *SeizureType.choices]
        super().__init__(
            [forms.ChoiceField(choices=choices, required=False) for _ in SeverityColor],
            widget=SeizureTypeColorsWidget(), required=False, **kwargs,
        )

    def compress(self, codes):
        return [{"code": code, "color": c.key} for c, code in zip(SeverityColor, codes) if code]


class CaseAdminForm(forms.ModelForm):
    seizure_type_colors = SeizureTypeColorsField(
        label="Seizure types and colors",
        help_text=(
            "Epilepsy only. Black is the most severe, green the least severe. The patient sees only the colors; "
            "changing one also recolors the attacks already logged."
        ),
    )


@admin.register(Case)
class CaseAdmin(SafeSaveMixin, ExportActionsMixin, admin.ModelAdmin):
    form = CaseAdminForm
    list_display = (
        "id", "patient_link", "age", "gender", "doctor", "diagnosis_type", "status", "device_link",
        "sessions", "attacks", "created_at",
    )
    list_display_links = ("id",)
    list_filter = ("status", "diagnosis_type", "gender", ActivityFilter, "device__clinic", "device__clinic__responsible_engineers", "doctor")
    search_fields = (
        "=id", "patient__username", "patient__first_name", "patient__last_name", "patient__phone_number",
        "doctor__username", "doctor__first_name", "doctor__last_name", "device__serial_number",
    )
    date_hierarchy = "created_at"
    ordering = ("-created_at", "-id")
    autocomplete_fields = ("patient", "doctor", "device")
    readonly_fields = ("created_at", "updated_at", "linked_info")
    list_select_related = ("patient", "doctor", "device")
    inlines = (SessionInline, AttackInline, ConfirmationInline)
    actions = ("export_case_excel", "close_cases")
    fieldsets = (
        (None, {"fields": ("patient", "age", "gender", "doctor", "device", "status", "linked_info")}),
        ("Diagnosis", {"fields": (
            "diagnosis_type", "disease_type", "seizure_type_colors", "monthly_episode_count",
            "episode_duration_minutes", "symptoms", "current_medications",
        )}),
        ("Treatment", {"fields": (
            "total_sessions_planned", "initial_evaluation", "treatment_plan", "device_setup_parameters",
        )}),
        ("Timestamps", {"fields": ("created_at", "updated_at")}),
    )

    def get_queryset(self, request):
        return (
            super().get_queryset(request)
            .annotate(_sessions=Count("sessions", distinct=True), _attacks=Count("attack_events", distinct=True))
        )

    @admin.display(description="patient", ordering="patient__username")
    def patient_link(self, obj):
        url = reverse("admin:accounts_user_change", args=[obj.patient_id])
        return format_html('<a href="{}">{}</a>', url, obj.patient.get_full_name() or obj.patient.username)

    @admin.display(description="device", ordering="device__serial_number")
    def device_link(self, obj):
        if not obj.device_id:
            return "—"
        return format_html(
            '<a href="{}">{}</a>', reverse("admin:devices_device_change", args=[obj.device_id]), obj.device
        )

    @admin.display(description="sessions", ordering="_sessions")
    def sessions(self, obj):
        planned = f" / {obj.total_sessions_planned}" if obj.total_sessions_planned is not None else ""
        return f"{obj._sessions}{planned}"

    @admin.display(description="attacks", ordering="_attacks")
    def attacks(self, obj):
        return obj._attacks

    @admin.display(description="linked info")
    def linked_info(self, obj):
        if not obj.pk:
            return "—"
        device = obj.device
        clinic = device.clinic if device else None
        engineers = ", ".join(e.get_full_name() or e.username for e in engineers_of_device(device))
        export_url = reverse("case-export", args=[obj.pk])
        return format_html(
            "Clinic: {} · Supervising engineers: {} · Device type: {} · Phone: {}<br>"
            "API export (doctor/engineer token): <code>{}</code>",
            clinic.name if clinic else "—",
            engineers or "Not assigned",
            device.device_type.name if device and device.device_type else "—",
            obj.patient.phone_number or "—",
            export_url,
        )

    @admin.action(description="Export case Excel file (full workbook)")
    def export_case_excel(self, request, queryset):
        cases = list(queryset.select_related(
            "patient", "doctor", "device__device_type", "device__clinic"
        ).prefetch_related(engineers_prefetch("device__clinic__responsible_engineers")))
        if len(cases) == 1:
            case = cases[0]
            response = HttpResponse(build_case_workbook_bytes(case), content_type=XLSX_CONTENT_TYPE)
            response["Content-Disposition"] = f'attachment; filename="{export_filename(case)}"'
            return response
        if len(cases) > 50:
            self.message_user(request, "Select at most 50 cases for a full export.", messages.ERROR)
            return None
        buffer = io.BytesIO()
        with zipfile.ZipFile(buffer, "w", zipfile.ZIP_DEFLATED) as archive:
            used = set()
            for case in cases:
                name = export_filename(case)
                if name in used:
                    name = name.replace(".xlsx", f"_case{case.pk}.xlsx")
                used.add(name)
                archive.writestr(name, build_case_workbook_bytes(case))
        response = HttpResponse(buffer.getvalue(), content_type="application/zip")
        response["Content-Disposition"] = (
            f'attachment; filename="axon_cases_{timezone.localdate():%Y-%m-%d}.zip"'
        )
        return response

    @admin.action(description="Close selected cases (frees their devices)")
    def close_cases(self, request, queryset):
        page = confirm_action(
            self, request, queryset, action="close_cases",
            title="Close cases",
            message=(
                "The selected cases will be closed. Their devices become free for other patients; "
                "sessions, attacks and chats stay with the closed case as history."
            ),
            button="Yes, close them",
        )
        if page is not None:
            return page
        closed = 0
        for case in queryset.exclude(status=CaseStatus.CLOSED):
            case.status = CaseStatus.CLOSED
            case.save(update_fields=["status", "updated_at"])
            closed += 1
        self.message_user(request, f"{closed} case(s) closed; their devices are now free.", messages.SUCCESS)
        return None



@admin.register(AttackEvent)
class AttackEventAdmin(SafeSaveMixin, ExportActionsMixin, admin.ModelAdmin):
    list_display = (
        "id", "case", "occurred_at", "time_is_approximate", "duration_seconds",
        "severity", "took_medication", "seizure_type", "shown_as", "is_milder", "short_milder_note", "logged_late", "created_at",
    )
    list_filter = ("seizure_type", "is_milder", "took_medication", "time_is_approximate", "case__diagnosis_type")
    search_fields = (
        "=case__id", "case__patient__username", "case__patient__first_name", "case__patient__last_name", "milder_note",
    )
    date_hierarchy = "occurred_at"
    ordering = ("-occurred_at", "-id")
    autocomplete_fields = ("case",)
    # The milder question was dropped after app version 0.1.15: history only
    readonly_fields = ("is_milder", "milder_note", "created_at")
    list_select_related = ("case__patient",)

    @admin.display(description="color")
    def shown_as(self, obj):
        types = AttackTypes(obj.case)
        if not types.has_types:
            return "—"
        shown = types.of(obj)
        text = shown.color_name if shown.severity else shown.label
        return format_html(
            '<span style="background:#{};color:#{};padding:2px 8px;border-radius:6px;white-space:nowrap">{}</span>',
            shown.color, shown.text_color, text,
        )

    @admin.display(description="milder attack note", ordering="milder_note")
    def short_milder_note(self, obj):
        return Truncator(obj.milder_note).chars(60) or "—"

    @admin.display(description="logged late (>24 h)", boolean=True)
    def logged_late(self, obj):
        return obj.created_at - obj.occurred_at > timedelta(hours=24)


@admin.register(AttackLogConfirmation)
class AttackLogConfirmationAdmin(ExportActionsMixin, admin.ModelAdmin):
    list_display = ("id", "case", "had_unlogged", "confirmed_at")
    list_filter = ("had_unlogged",)
    search_fields = ("=case__id", "case__patient__username")
    date_hierarchy = "confirmed_at"
    ordering = ("-confirmed_at", "-id")
    autocomplete_fields = ("case",)
    readonly_fields = ("confirmed_at",)
    list_select_related = ("case__patient",)


@admin.register(CaseVisit)
class CaseVisitAdmin(SafeSaveMixin, ExportActionsMixin, admin.ModelAdmin):
    list_display = ("id", "case", "visit_number", "visit_date", "created_by", "updated_at")
    list_filter = (
        "visit_date",
        ("created_by", admin.RelatedOnlyFieldListFilter),
        ("case", admin.RelatedOnlyFieldListFilter),
    )
    search_fields = (
        "=case__id", "case__patient__username", "case__patient__first_name", "case__patient__last_name",
        *CaseVisit.TEXT_FIELDS,
    )
    date_hierarchy = "visit_date"
    ordering = ("-visit_date", "-id")
    autocomplete_fields = ("case", "created_by")
    list_select_related = ("case__patient", "created_by")
    fields = ("case", "visit_number", "visit_date", *CaseVisit.TEXT_FIELDS, "created_by", "created_at", "updated_at")

    def get_readonly_fields(self, request, obj=None):
        # The number belongs to its case, so a saved visit stays there
        return ("visit_number", "created_at", "updated_at") + (("case",) if obj else ())

    def save_model(self, request, obj, form, change):
        if not change and obj.created_by is None:
            obj.created_by = request.user
        super().save_model(request, obj, form, change)


@admin.register(CaseVisitCounter)
class CaseVisitCounterAdmin(admin.ModelAdmin):
    """Internal numbering; kept off the admin index and read-only."""

    list_display = ("case", "last_number")
    list_select_related = ("case__patient",)

    def has_module_permission(self, request):
        return False

    def has_add_permission(self, request):
        return False

    def has_change_permission(self, request, obj=None):
        return False
