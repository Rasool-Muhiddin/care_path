from django.contrib import admin

from axon_admin.actions import ExportActionsMixin, SafeSaveMixin

from .models import TreatmentSession


@admin.register(TreatmentSession)
class TreatmentSessionAdmin(SafeSaveMixin, ExportActionsMixin, admin.ModelAdmin):
    # stimulation_current is editable on the change form (fixing session data).
    # Column and form label "Stimulation current (µA)" come from the field's verbose_name.
    list_display = (
        "id", "case", "session_date", "duration_minutes", "stimulation_current",
        "device", "performed_by", "created_at",
    )
    list_filter = ("case__status", "case__diagnosis_type", "device__clinic")
    search_fields = (
        "=case__id", "case__patient__username", "case__patient__first_name",
        "case__patient__last_name", "device__serial_number",
    )
    date_hierarchy = "session_date"
    ordering = ("-session_date", "-id")
    autocomplete_fields = ("case", "device", "performed_by")
    readonly_fields = ("created_at",)
    list_select_related = ("case__patient", "device", "performed_by")
    fields = (
        "case", "session_date", "duration_minutes", "stimulation_current", "device",
        "performed_by", "device_parameters", "doctor_notes", "created_at",
    )
