from django.contrib import admin
from django.utils.safestring import mark_safe

from axon_admin.actions import CaseFilter, ExportActionsMixin, SafeSaveMixin

from cases.diagnoses import diagnosis_of

from .models import MissedSessionAnswer, TreatmentSession


@admin.register(TreatmentSession)
class TreatmentSessionAdmin(SafeSaveMixin, ExportActionsMixin, admin.ModelAdmin):
    # stimulation_current is editable on the change form (fixing session data).
    # The form label "Stimulation current (µA)" comes from the field's verbose_name.
    list_display = (
        "id", "case", "session_date", "duration_minutes", "current",
        "device", "performed_by", "logged_late", "created_at",
    )
    list_filter = (CaseFilter, "logged_late", "case__status", "case__diagnosis_type", "device__clinic")
    search_fields = (
        "=case__id", "case__patient__username", "case__patient__first_name",
        "case__patient__last_name", "device__serial_number",
    )
    search_help_text = "Case number, patient name or device serial number"
    date_hierarchy = "session_date"
    ordering = ("-session_date", "-id")
    autocomplete_fields = ("case", "device", "performed_by")
    readonly_fields = ("created_at",)
    list_select_related = ("case__patient", "device", "performed_by")
    fields = (
        "case", "session_date", "duration_minutes", "stimulation_current", "device",
        "performed_by", "device_parameters", "doctor_notes", "logged_late", "created_at",
    )

    def get_inlines(self, request, obj):
        return diagnosis_of(obj.case.diagnosis_type).session_inlines() if obj else ()

    # The admin prints table headers in capitals, and a capital µA reads as MA
    @admin.display(
        description=mark_safe('Stimulation current (<span style="text-transform:none">µA</span>)'),
        ordering="stimulation_current",
    )
    def current(self, obj):
        return obj.stimulation_current


@admin.register(MissedSessionAnswer)
class MissedSessionAnswerAdmin(ExportActionsMixin, admin.ModelAdmin):
    """The patient's answers; deleting one makes the app ask again (that day only)."""

    list_display = ("id", "case", "day", "answered_at")
    list_filter = ("case__status",)
    search_fields = ("=case__id", "case__patient__username", "case__patient__first_name", "case__patient__last_name")
    date_hierarchy = "day"
    ordering = ("-day", "-id")
    readonly_fields = ("case", "day", "answered_at")
    list_select_related = ("case__patient",)

    def has_add_permission(self, request):
        return False
