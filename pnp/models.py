from django.core.exceptions import ValidationError
from django.db import models
from django.utils import timezone

from cases.models import Case, clean_free_text
from treatments.models import TreatmentSession

from . import rules
from .rules import AffectedSite, DiabetesType, Medication, Symptom


class PnpDetails(models.Model):
    """What a peripheral neuropathy case has besides the common Case fields.

    On Case itself: disease_type (the neuropathy type, NeuropathyType),
    total_sessions_planned, initial_evaluation and treatment_plan. The epilepsy
    and migraine fields of Case stay empty. The rules are in rules.py."""

    case = models.OneToOneField(Case, on_delete=models.CASCADE, related_name="pnp_details")

    affected_sites = models.JSONField(default=list, help_text="AffectedSite codes")
    affected_sites_other = models.CharField("other affected site", max_length=200, blank=True)

    # Baseline, before treatment: {Symptom code: severity 1-10}
    symptoms = models.JSONField(
        "symptoms before treatment", default=dict, help_text="Severity before treatment, 1 (mild) to 10 (worst).",
    )
    symptoms_other = models.CharField("other symptom", max_length=100, blank=True)

    # Course plan; the number of sessions is Case.total_sessions_planned
    session_duration_minutes = models.PositiveSmallIntegerField(
        "planned session duration (minutes)", default=rules.DEFAULT_SESSION_MINUTES,
    )
    sessions_per_week = models.PositiveSmallIntegerField("planned sessions per week")
    start_date = models.DateField("planned start date")

    # Optional clinical values
    diabetes_type = models.CharField(max_length=20, choices=DiabetesType.choices, blank=True)
    diabetes_duration_years = models.PositiveSmallIntegerField("diabetes duration (years)", null=True, blank=True)
    hba1c = models.DecimalField("latest HbA1c (%)", max_digits=3, decimal_places=1, null=True, blank=True)
    weight_kg = models.DecimalField("weight (kg)", max_digits=4, decimal_places=1, null=True, blank=True)
    height_cm = models.DecimalField("height (cm)", max_digits=4, decimal_places=1, null=True, blank=True)
    medications = models.JSONField(
        "current neuropathy medications", default=list, blank=True, help_text="Medication codes",
    )
    medications_other = models.CharField("other medication", max_length=200, blank=True)
    on_dialysis = models.BooleanField(
        "kidney dialysis", null=True, blank=True, help_text="Uremic neuropathy only",
    )
    chemotherapy_agent = models.CharField(
        max_length=200, blank=True, help_text="Chemotherapy-induced neuropathy (CIPN) only",
    )

    class Meta:
        verbose_name = "peripheral neuropathy details"
        verbose_name_plural = "peripheral neuropathy details"

    def __str__(self) -> str:
        return f"PNP details of case #{self.case_id}"

    def values(self) -> dict:
        return {f.name: getattr(self, f.name) for f in self._meta.concrete_fields if f.name not in ("id", "case")}

    def clean(self):
        super().clean()
        errors = rules.details_errors(self.values(), self.case.disease_type)
        if errors:
            raise ValidationError(errors)

    def save(self, *args, **kwargs):
        self.affected_sites = rules.in_list_order(self.affected_sites, AffectedSite)
        self.medications = rules.in_list_order(self.medications, Medication)
        self.symptoms = {code: self.symptoms[code] for code in rules.in_list_order(self.symptoms, Symptom)}
        for field in ("affected_sites_other", "symptoms_other", "medications_other", "chemotherapy_agent"):
            setattr(self, field, clean_free_text(getattr(self, field)))
        super().save(*args, **kwargs)

    # Computed -------------------------------------------------------------

    @property
    def bmi(self):
        return rules.body_mass_index(self.weight_kg, self.height_cm)

    @property
    def expected_end_date(self):
        """By the plan; it moves when sessions are added."""
        return rules.expected_end(self.start_date, self.case.total_sessions_planned, self.sessions_per_week)

    @property
    def actual_end_date(self):
        """The day of the last planned session; None until it was done."""
        planned = self.case.total_sessions_planned
        recorded = getattr(self.case, "sessions_count", None)  # annotated in CaseViewSet
        if not planned or (recorded is not None and recorded < planned):
            return None
        dates = self.case.sessions.order_by("session_date", "id").values_list("session_date", flat=True)
        last = dates[planned - 1:planned].first()
        return timezone.localdate(last) if last else None

    def symptom_label(self, code) -> str:
        return self.symptoms_other if code == Symptom.OTHER and self.symptoms_other else Symptom(code).label


class SymptomCheckIn(models.Model):
    """How severe the patient felt the symptoms of the case after one session.
    No row = the patient skipped it."""

    session = models.OneToOneField(TreatmentSession, on_delete=models.CASCADE, related_name="symptom_check_in")
    ratings = models.JSONField(
        "severity after the session", help_text="Severity now, 1 (mild) to 10 (worst), as rated by the patient.",
    )
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        ordering = ["-session__session_date", "-id"]
        verbose_name = "symptom check-in"

    def __str__(self) -> str:
        return f"Check-in of session #{self.session_id}"

    def clean(self):
        super().clean()
        error = rules.severities_error(self.ratings) or (None if self.ratings else "Rate at least one symptom.")
        if error:
            raise ValidationError({"ratings": error})

    def save(self, *args, **kwargs):
        self.ratings = {code: self.ratings[code] for code in rules.in_list_order(self.ratings, Symptom)}
        super().save(*args, **kwargs)
