import io
import zipfile
from datetime import timedelta

from django import forms
from django.contrib import admin, messages
from django.db.models import Count, Exists, OuterRef
from django.http import HttpResponse
from django.template.loader import render_to_string
from django.urls import reverse
from django.utils import timezone
from django.utils.html import format_html
from django.utils.text import Truncator

from axon_admin.actions import CaseFilter, ExportActionsMixin, SafeSaveMixin, XLSX_CONTENT_TYPE, confirm_action
from devices.models import engineers_of_device, engineers_prefetch
from treatments.models import TreatmentSession

from .attack_types import (
    MAX_PATIENT_DESCRIPTION, MAX_SEIZURE_TYPES, AttackTypes, SeverityColor, without_description,
)
from .diagnoses import codes_without_attacks, diagnosis_of, registered
from .export import build_case_workbook_bytes, export_filename
from .models import (
    AttackEvent, AttackLogConfirmation, Case, CaseStatus, CaseVisit, CaseVisitCounter, DiagnosisType, NeuropathyType,
    SeizureType,
    clean_seizure_types,
)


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


class PatientDescriptionFilter(admin.SimpleListFilter):
    """Epilepsy cases by whether every seizure type has its description."""

    title = "patient descriptions"
    parameter_name = "descriptions"

    def lookups(self, request, model_admin):
        return (("missing", "Missing patient descriptions"), ("complete", "Complete"), ("no_types", "No seizure types set"))

    def queryset(self, request, queryset):
        if self.value() not in ("missing", "complete", "no_types"):
            return queryset
        # In Python: the types are a JSON list, and there are few epilepsy cases
        wanted = [
            pk for pk, types in Case.objects.filter(diagnosis_type=DiagnosisType.EPILEPSY).order_by()
            .values_list("pk", "seizure_type_colors")
            if self.value() == ("no_types" if not types else "missing" if without_description(types) else "complete")
        ]
        return queryset.filter(pk__in=wanted)


class NeuropathyTypeFilter(admin.SimpleListFilter):
    title = "neuropathy type"
    parameter_name = "neuropathy"

    def lookups(self, request, model_admin):
        return NeuropathyType.choices

    def queryset(self, request, queryset):
        if self.value() not in NeuropathyType.values:
            return queryset
        return queryset.filter(diagnosis_type=DiagnosisType.PNP, disease_type=self.value())


class SeizureTypesWidget(forms.Widget):
    """The seizure types of a case as a table: type, color, description for the
    patient, remove. Always one row per possible type (four), so the empty
    rows add types without any script."""

    template_name = "admin/axon_seizure_types.html"
    columns = ("code", "color", "patient_description", "remove")

    def format_value(self, value):
        return list(value or [])

    def get_context(self, name, value, attrs):
        context = super().get_context(name, value, attrs)
        rows = context["widget"]["value"]
        context.update(
            rows=[{"index": i, **(rows[i] if i < len(rows) else {})} for i in range(MAX_SEIZURE_TYPES)],
            types=SeizureType.choices,
            colors=list(SeverityColor),
            max_length=MAX_PATIENT_DESCRIPTION,
        )
        return context

    def value_from_datadict(self, data, files, name):
        rows = [{c: data.get(f"{name}-{i}-{c}", "") for c in self.columns} for i in range(MAX_SEIZURE_TYPES)]
        return [row for row in rows if any(row.values())]

    def value_omitted_from_data(self, data, files, name):
        # All rows empty = remove every type; not on the form = leave them
        return f"{name}-0-code" not in data

    def id_for_label(self, id_):
        return f"{id_}-0-code"


class SeizureTypesField(forms.Field):
    """Case.seizure_type_colors from SeizureTypesWidget. Only what a row needs
    is checked here; the rules shared with the app are in Case.clean()."""

    widget = SeizureTypesWidget

    def clean(self, rows):
        types, errors = [], []
        for number, row in enumerate(rows or [], start=1):
            if row.get("remove"):
                continue
            if not row["code"]:
                errors.append(f"Row {number}: choose a seizure type, or tick Remove.")
            elif not row["color"]:
                errors.append(f"Row {number}: choose a color for {dict(SeizureType.choices).get(row['code'], row['code'])}.")
            types.append({c: row[c] for c in ("code", "color", "patient_description")})
        if errors:
            raise forms.ValidationError(errors)
        return types

    def has_changed(self, initial, rows):
        try:
            return clean_seizure_types(self.clean(rows)) != clean_seizure_types(initial or [])
        except (forms.ValidationError, ValueError):  # ValueError: not one of the colors
            return True


class CaseAdminForm(forms.ModelForm):
    seizure_type_colors = SeizureTypesField(
        label="Seizure types",
        required=False,
        help_text=(
            "Epilepsy only and required there, each type and each color once. A type with recorded attacks cannot be "
            "removed; change its color instead. Red is the most severe, green the least severe. When "
            "logging an attack the patient sees only the color and the description, never the type. Changing a "
            "color also recolors the attacks already logged."
        ),
    )


@admin.register(Case)
class CaseAdmin(SafeSaveMixin, ExportActionsMixin, admin.ModelAdmin):
    form = CaseAdminForm
    list_display = (
        "id", "patient_link", "age", "gender", "doctor", "diagnosis_type", "status", "device_link",
        "sessions", "attacks", "patient_descriptions", "created_at",
    )
    list_display_links = ("id",)
    list_filter = ("status", "diagnosis_type", NeuropathyTypeFilter, PatientDescriptionFilter, "gender", ActivityFilter, "device__clinic", "device__clinic__responsible_engineers", "doctor")
    search_fields = (
        "=id", "patient__username", "patient__first_name", "patient__last_name", "patient__phone_number",
        "doctor__username", "doctor__first_name", "doctor__last_name", "device__serial_number",
    )
    date_hierarchy = "created_at"
    ordering = ("-created_at", "-id")
    autocomplete_fields = ("patient", "doctor", "device")
    readonly_fields = ("created_at", "updated_at", "linked_info", "records_summary")
    list_select_related = ("patient", "doctor", "device")
    # Sessions and attacks: only a summary with links to their own lists
    # (records_summary); there are too many of them to edit here
    inlines = (ConfirmationInline,)
    actions = ("export_case_excel", "close_cases")
    fieldsets = (
        (None, {"fields": ("patient", "age", "gender", "doctor", "device", "status", "linked_info")}),
        ("Sessions and attacks", {"fields": ("records_summary",)}),
        ("Diagnosis", {"fields": (
            "diagnosis_type", "disease_type", "seizure_type_colors", "monthly_episode_count",
            "episode_duration_minutes", "symptoms", "current_medications",
        )}),
        ("Treatment", {"fields": (
            "total_sessions_planned", "initial_evaluation", "treatment_plan", "device_setup_parameters",
        )}),
        ("Timestamps", {"fields": ("created_at", "updated_at")}),
    )

    # Only for the diagnoses with attacks (cases/diagnoses.py)
    _attack_fields = (
        "seizure_type_colors", "monthly_episode_count", "episode_duration_minutes", "symptoms", "current_medications",
    )

    def get_fieldsets(self, request, obj=None):
        fieldsets = super().get_fieldsets(request, obj)
        if obj is None:
            return [f for f in fieldsets if f[1]["fields"] != ("records_summary",)]
        if diagnosis_of(obj.diagnosis_type).has_attacks:
            return fieldsets
        return [
            (title, {**options, "fields": tuple(f for f in options["fields"] if f not in self._attack_fields)})
            for title, options in fieldsets
        ]

    def get_inlines(self, request, obj):
        """A new case gets the inlines of every diagnosis: each checks that it
        is filled for its own diagnosis and for no other."""
        if obj is None:
            return tuple(inline for d in registered().values() for inline in d.case_inlines())
        diagnosis = diagnosis_of(obj.diagnosis_type)
        return (*diagnosis.case_inlines(), *(self.inlines if diagnosis.has_attacks else ()))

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
        return obj._attacks if obj.diagnosis_type not in codes_without_attacks() else "—"

    @admin.display(description="patient descriptions")
    def patient_descriptions(self, obj):
        """How many of the seizure types have a description for the patient"""
        if obj.diagnosis_type != DiagnosisType.EPILEPSY:
            return "—"
        types = obj.seizure_type_colors or []
        if not types:
            return "No types set"
        missing = len(without_description(types))
        if not missing:
            return f"✓ {len(types)} of {len(types)}"
        return format_html(
            '<strong style="color:var(--error-fg)">✗ {} of {}</strong>', len(types) - missing, len(types),
        )

    @admin.display(description="totals and the latest 5")
    def records_summary(self, obj):
        types = AttackTypes(obj)
        attacks = list(obj.attack_events.only("seizure_type"))
        shown = types.shown_for(attacks)
        latest = list(obj.attack_events.order_by("-occurred_at", "-id")[:5])
        return render_to_string("admin/axon_case_records.html", {
            "case": obj,
            "session_count": obj.sessions.count(),
            "sessions": obj.sessions.order_by("-session_date", "-id")[:5],
            "attack_count": len(attacks),
            "attack_types": list(zip(shown, types.counts(attacks, shown))),
            "attacks": [(a, types.of(a) if types.has_types else None) for a in latest],
            "has_attacks": diagnosis_of(obj.diagnosis_type).has_attacks,
        })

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
    list_filter = (CaseFilter, "seizure_type", "is_milder", "took_medication", "time_is_approximate", "case__diagnosis_type")
    search_fields = (
        "=case__id", "case__patient__username", "case__patient__first_name", "case__patient__last_name", "milder_note",
    )
    search_help_text = "Case number, patient name or note"
    date_hierarchy = "occurred_at"
    ordering = ("-occurred_at", "-id")
    autocomplete_fields = ("case",)
    # The milder question was dropped after app version 0.1.15: history only
    readonly_fields = ("is_milder", "milder_note", "created_at")
    list_select_related = ("case__patient",)

    def get_form(self, request, obj=None, change=False, **kwargs):
        kwargs["help_texts"] = {"seizure_type": "Epilepsy: required, one of the types of the case. Migraine: leave empty."}
        return super().get_form(request, obj, change, **kwargs)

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
