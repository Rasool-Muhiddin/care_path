from django import forms
from django.contrib import admin
from django.db.models import Count, Exists, OuterRef
from django.urls import reverse
from django.utils.html import format_html

from axon_admin.actions import ExportActionsMixin, SafeSaveMixin
from cases.models import Case, CaseStatus, DiagnosisType

from .models import Clinic, Device, DeviceType, default_treats, engineers_prefetch


def _active_cases():
    return Case.objects.exclude(status=CaseStatus.CLOSED)


class DeviceInline(admin.TabularInline):
    model = Device
    extra = 0
    fields = ("serial_number", "device_type", "status", "installed_at", "last_maintenance_at")
    autocomplete_fields = ("device_type",)
    show_change_link = True


@admin.register(Clinic)
class ClinicAdmin(SafeSaveMixin, ExportActionsMixin, admin.ModelAdmin):
    list_display = ("name", "engineers", "contact_person", "phone_number", "devices_count", "created_at")
    list_filter = ("responsible_engineers",)
    search_fields = ("name", "contact_person", "phone_number", "address")
    ordering = ("name",)
    date_hierarchy = "created_at"
    filter_horizontal = ("responsible_engineers",)
    readonly_fields = ("created_at",)
    inlines = (DeviceInline,)
    export_m2m = ("responsible_engineers",)

    def get_queryset(self, request):
        # distinct: the engineer filter joins the link table
        return (
            super().get_queryset(request)
            .annotate(_devices=Count("devices", distinct=True))
            .prefetch_related(engineers_prefetch())
        )

    @admin.display(description="supervising engineers")
    def engineers(self, obj):
        return ", ".join(e.get_full_name() or e.username for e in obj.engineers()) or "—"

    @admin.display(description="devices", ordering="_devices")
    def devices_count(self, obj):
        return obj._devices


class DeviceTypeForm(forms.ModelForm):
    treats = forms.MultipleChoiceField(
        choices=DiagnosisType.choices, widget=forms.CheckboxSelectMultiple, initial=default_treats,
        help_text=DeviceType._meta.get_field("treats").help_text,
    )


@admin.register(DeviceType)
class DeviceTypeAdmin(SafeSaveMixin, ExportActionsMixin, admin.ModelAdmin):
    form = DeviceTypeForm
    list_display = ("name", "treated", "is_active", "devices_count", "updated_at")
    list_filter = ("is_active",)
    search_fields = ("name", "description")
    ordering = ("name",)
    readonly_fields = ("created_at", "updated_at")

    def get_queryset(self, request):
        return super().get_queryset(request).annotate(_devices=Count("devices"))

    @admin.display(description="treats")
    def treated(self, obj):
        return ", ".join(dict(DiagnosisType.choices).get(code, code) for code in obj.treats)

    @admin.display(description="devices", ordering="_devices")
    def devices_count(self, obj):
        return obj._devices


class CaseHistoryInline(admin.TabularInline):
    """Every case this device was used in (the active one and history).
    Change the link from the case itself (Case admin checks the rules)."""

    model = Case
    fk_name = "device"
    extra = 0
    fields = ("case_link", "patient", "doctor", "status", "created_at")
    readonly_fields = fields
    can_delete = False
    ordering = ("-created_at",)
    verbose_name_plural = "case history"

    def has_add_permission(self, request, obj=None):
        return False

    @admin.display(description="case")
    def case_link(self, obj):
        return format_html('<a href="{}">#{}</a>', reverse("admin:cases_case_change", args=[obj.pk]), obj.pk)


class LinkFilter(admin.SimpleListFilter):
    title = "link"
    parameter_name = "link"

    def lookups(self, request, model_admin):
        return (("linked", "Linked to an active case"), ("free", "Free"))

    def queryset(self, request, queryset):
        if self.value() == "linked":
            return queryset.filter(_linked=True)
        if self.value() == "free":
            return queryset.filter(_linked=False)
        return queryset


@admin.register(Device)
class DeviceAdmin(SafeSaveMixin, ExportActionsMixin, admin.ModelAdmin):
    list_display = ("serial_number", "device_type", "clinic", "status", "linked_patient", "last_maintenance_at", "updated_at")
    list_filter = ("status", LinkFilter, "device_type", "clinic", "clinic__responsible_engineers")
    search_fields = ("serial_number", "clinic__name")
    ordering = ("serial_number",)
    autocomplete_fields = ("device_type", "clinic")
    readonly_fields = ("id", "created_at", "updated_at")
    list_select_related = ("device_type", "clinic")
    inlines = (CaseHistoryInline,)

    def get_queryset(self, request):
        return super().get_queryset(request).annotate(
            _linked=Exists(_active_cases().filter(device=OuterRef("pk")))
        )

    @admin.display(description="linked to")
    def linked_patient(self, obj):
        if not obj._linked:
            return "Free"
        case = _active_cases().filter(device=obj).select_related("patient").first()
        if case is None:
            return "Free"
        return format_html(
            '<a href="{}">#{} {}</a>', reverse("admin:cases_case_change", args=[case.pk]), case.pk,
            case.patient.get_full_name() or case.patient.username,
        )
