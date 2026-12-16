from django.contrib import admin

from .models import TreatmentSession


@admin.register(TreatmentSession)
class TreatmentSessionAdmin(admin.ModelAdmin):
    # stimulation_current is editable on the change form (fixing session data)
    # Column and form label "Stimulation current (mA)" come from the field's verbose_name
    list_display = ("id", "case", "device", "performed_by", "session_date", "stimulation_current")
    list_filter = ("session_date",)
    search_fields = ("case__patient__username",)