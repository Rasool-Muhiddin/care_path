from django import forms
from django.contrib import admin

from axon_admin.actions import ExportActionsMixin, SafeSaveMixin
from cases.models import DiagnosisType

from . import rules
from .models import PnpDetails, SymptomCheckIn
from .rules import AffectedSite, Medication, Symptom


class SeveritiesWidget(forms.Widget):
    """{symptom: severity} as one list of 1-10 per symptom; "—" = without it."""

    template_name = "admin/pnp_severities.html"

    def get_context(self, name, value, attrs):
        context = super().get_context(name, value, attrs)
        value = value if isinstance(value, dict) else {}
        context["rows"] = [(code, label, value.get(code)) for code, label in Symptom.choices]
        context["severities"] = range(rules.MIN_SEVERITY, rules.MAX_SEVERITY + 1)
        return context

    def format_value(self, value):
        return value

    def value_from_datadict(self, data, files, name):
        chosen = {code: data.get(f"{name}-{code}", "") for code in Symptom.values}
        return {code: int(v) if v.isdigit() else v for code, v in chosen.items() if v}

    def value_omitted_from_data(self, data, files, name):
        return f"{name}-{Symptom.values[0]}" not in data


class SeveritiesField(forms.Field):
    widget = SeveritiesWidget

    def clean(self, value):
        error = rules.severities_error(value or {})
        if error:
            raise forms.ValidationError(error)
        return super().clean(value)

    def has_changed(self, initial, data):
        return (initial or {}) != (data or {})


class CodesField(forms.MultipleChoiceField):
    widget = forms.CheckboxSelectMultiple

    def has_changed(self, initial, data):
        return set(initial or []) != set(data or [])


class PnpDetailsForm(forms.ModelForm):
    affected_sites = CodesField(choices=AffectedSite.choices, required=False)
    symptoms = SeveritiesField(
        label="Symptoms before treatment", required=False,
        help_text="Severity from 1 (mild) to 10 (worst); — = the patient does not have it.",
    )
    medications = CodesField(label="Current neuropathy medications", choices=Medication.choices, required=False)


class PnpDetailsFormSet(forms.models.BaseInlineFormSet):
    def clean(self):
        super().clean()
        form = self.forms[0] if self.forms else None
        filled = bool(form and (form.instance.pk or form.has_changed()))
        is_pnp = self.instance.diagnosis_type == DiagnosisType.PNP
        if is_pnp and not filled:
            raise forms.ValidationError("Fill in the peripheral neuropathy details for this diagnosis.")
        if filled and not is_pnp:
            raise forms.ValidationError("Only for the diagnosis Peripheral Neuropathy (PNP): leave these fields empty.")


class PnpDetailsInline(admin.StackedInline):
    model = PnpDetails
    form = PnpDetailsForm
    formset = PnpDetailsFormSet
    can_delete = False
    verbose_name_plural = "Peripheral neuropathy (PNP) details"
    readonly_fields = ("bmi", "expected_end_date", "actual_end_date")
    fieldsets = (
        (None, {"fields": ("affected_sites", "affected_sites_other", "symptoms", "symptoms_other")}),
        ("Course plan (the number of sessions is \"Total sessions planned\" of the case)", {"fields": (
            "start_date", "sessions_per_week", "session_duration_minutes", "expected_end_date", "actual_end_date",
        )}),
        ("Optional clinical values", {"fields": (
            "diabetes_type", "diabetes_duration_years", "hba1c", "weight_kg", "height_cm", "bmi",
            "medications", "medications_other", "on_dialysis", "chemotherapy_agent",
        )}),
    )


class SymptomCheckInForm(forms.ModelForm):
    ratings = SeveritiesField(label="Severity after the session")


class SymptomCheckInInline(admin.StackedInline):
    model = SymptomCheckIn
    form = SymptomCheckInForm
    readonly_fields = ("created_at",)
    verbose_name_plural = "Symptom ratings"


@admin.register(SymptomCheckIn)
class SymptomCheckInAdmin(SafeSaveMixin, ExportActionsMixin, admin.ModelAdmin):
    form = SymptomCheckInForm
    list_display = ("id", "case", "session_date", "severities", "created_at")
    list_filter = (("session__case", admin.RelatedOnlyFieldListFilter),)
    search_fields = (
        "=session__case__id", "session__case__patient__username", "session__case__patient__first_name",
        "session__case__patient__last_name",
    )
    search_help_text = "Case number or patient name"
    date_hierarchy = "session__session_date"
    autocomplete_fields = ("session",)
    readonly_fields = ("created_at",)
    list_select_related = ("session__case__patient", "session__case__pnp_details")

    @admin.display(description="case", ordering="session__case")
    def case(self, obj):
        return obj.session.case

    @admin.display(description="session", ordering="session__session_date")
    def session_date(self, obj):
        return obj.session.session_date

    @admin.display(description="severity now")
    def severities(self, obj):
        details = obj.session.case.pnp_details
        return ", ".join(f"{details.symptom_label(code)} {value}" for code, value in obj.ratings.items())
