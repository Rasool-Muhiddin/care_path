"""The values of a PNP case and what is allowed in them: one place for the API,
the Django admin and the seed data. The app mirrors the lists and limits in
lib/features/pnp/models/pnp_details.dart (pnp.tests checks it).

Codes are stored, so never rename one.
"""

from datetime import timedelta
from decimal import Decimal

from django.db import models


class AffectedSite(models.TextChoices):
    TOES_FEET = "toes_feet", "Toes and feet"
    LEGS = "legs", "Legs"
    FINGERS_HANDS = "fingers_hands", "Fingers and hands"
    OTHER = "other", "Others"


class Symptom(models.TextChoices):
    BURNING = "burning", "Burning"
    TINGLING = "tingling", "Tingling"
    NUMBNESS = "numbness", "Numbness"
    REDUCED_SENSATION = "reduced_sensation", "Reduced sensation to heat and cold"
    PAIN = "pain", "Pain"
    MUSCLE_WEAKNESS = "muscle_weakness", "Muscle weakness"
    POOR_BALANCE = "poor_balance", "Poor balance"
    ULCERS = "ulcers", "Ulcers"
    OTHER = "other", "Others"


class DiabetesType(models.TextChoices):
    TYPE_1 = "type_1", "Type 1"
    TYPE_2 = "type_2", "Type 2"
    NOT_DIABETIC = "not_diabetic", "Not diabetic"


class Medication(models.TextChoices):
    DULOXETINE = "duloxetine", "Duloxetine"
    PREGABALIN = "pregabalin", "Pregabalin"
    GABAPENTIN = "gabapentin", "Gabapentin"
    BIOTIN = "biotin", "Biotin (Vitamin B7)"
    LACOSAMIDE = "lacosamide", "Lacosamide"
    NAFTIDROFURYL = "naftidrofuryl", "Naftidrofuryl"
    OTHER = "other", "Other"


MIN_SEVERITY, MAX_SEVERITY = 1, 10
MAX_SESSION_MINUTES = 60
DEFAULT_SESSION_MINUTES = 30
MAX_SESSIONS_PER_WEEK = 7  # at most one a day
MAX_SESSIONS_PLANNED = 100

# field: (label, lowest, highest)
LIMITS = {
    "session_duration_minutes": ("Planned session duration (minutes)", 1, MAX_SESSION_MINUTES),
    "sessions_per_week": ("Planned sessions per week", 1, MAX_SESSIONS_PER_WEEK),
    "diabetes_duration_years": ("Diabetes duration (years)", 0, 100),
    "hba1c": ("HbA1c (%)", 3, 20),
    "weight_kg": ("Weight (kg)", 20, 400),
    "height_cm": ("Height (cm)", 50, 250),
}


def severities_error(value, allowed=Symptom.values) -> str | None:
    """What is wrong with {symptom code: severity}."""
    if not isinstance(value, dict) or any(
        code not in allowed or not isinstance(severity, int) or isinstance(severity, bool)
        or not MIN_SEVERITY <= severity <= MAX_SEVERITY
        for code, severity in value.items()
    ):
        return f"Give each symptom a severity from {MIN_SEVERITY} to {MAX_SEVERITY}."
    return None


def _codes_error(value, choices) -> str | None:
    if not isinstance(value, list) or any(code not in choices.values for code in value):
        return "Choose from the list."
    return "Each one can be selected only once." if len(set(value)) != len(value) else None


def details_errors(values, neuropathy_type) -> dict:
    """{field: message} for the values of PnpDetails."""
    from cases.models import NeuropathyType

    errors = {}
    sites, symptoms, medications = (values.get(f) for f in ("affected_sites", "symptoms", "medications"))
    errors["affected_sites"] = (
        _codes_error(sites, AffectedSite) or (None if sites else "Select at least one affected site.")
    )
    errors["symptoms"] = severities_error(symptoms) or (None if symptoms else "Select at least one symptom.")
    errors["medications"] = _codes_error(medications, Medication)

    for field, text_field, name in (
        ("affected_sites", "affected_sites_other", "affected site"),
        ("symptoms", "symptoms_other", "symptom"),
        ("medications", "medications_other", "medication"),
    ):
        chosen, text = "other" in (values.get(field) or ()), (values.get(text_field) or "").strip()
        if chosen and not text:
            errors[text_field] = f"Describe the other {name}."
        elif text and not chosen:
            errors[text_field] = f'Only with the {name} "Other".'

    if not values.get("start_date"):
        errors["start_date"] = "The planned start date is required."
    for field, (label, low, high) in LIMITS.items():
        value = values.get(field)
        if value is None:
            if field in ("session_duration_minutes", "sessions_per_week"):
                errors[field] = f"{label} is required."
        elif not low <= value <= high:
            errors[field] = f"{label} must be from {low} to {high}."

    if values.get("diabetes_duration_years") is not None and values.get("diabetes_type") not in (
        DiabetesType.TYPE_1, DiabetesType.TYPE_2,
    ):
        errors.setdefault("diabetes_duration_years", "Only with diabetes type 1 or type 2.")
    if values.get("on_dialysis") is not None and neuropathy_type != NeuropathyType.UREMIC:
        errors["on_dialysis"] = "Only for uremic neuropathy."
    if (values.get("chemotherapy_agent") or "").strip() and neuropathy_type != NeuropathyType.CIPN:
        errors["chemotherapy_agent"] = "Only for chemotherapy-induced neuropathy (CIPN)."
    return {field: message for field, message in errors.items() if message}


def in_list_order(codes, choices) -> list:
    return [code for code in choices.values if code in codes]


def expected_end(start_date, total_sessions, per_week):
    """The day of the last session when the sessions are spread evenly over the
    week: 10 sessions, 3 a week = 3 weeks after the first one."""
    if not (start_date and total_sessions and per_week):
        return None
    return start_date + timedelta(days=(total_sessions - 1) * 7 // per_week)


def body_mass_index(weight_kg, height_cm):
    if not (weight_kg and height_cm):
        return None
    return (Decimal(weight_kg) / (Decimal(height_cm) / 100) ** 2).quantize(Decimal("0.1"))
