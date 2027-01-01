"""What the Excel and the PDF export of a PNP case contain, so that both agree."""

from django.utils import timezone

from cases.export import _name
from cases.models import CaseStatus
from devices.models import engineers_of_device

from .models import SymptomCheckIn
from .rules import AffectedSite, Medication, Symptom


def day_text(value) -> str:
    return value.strftime("%Y-%m-%d") if value else ""


def _with_other(codes, choices, other_text) -> str:
    return ", ".join(other_text if code == "other" and other_text else choices(code).label for code in codes)


def _plain(value) -> str:
    return "" if value is None else str(value).removesuffix(".0")


def case_sections(case) -> list[tuple[str, list[tuple[str, object]]]]:
    """[(title, [(label, value)])] with the details of the case."""
    d, patient, device = case.pnp_details, case.patient, case.device
    clinic = device.clinic if device else None
    engineers = ", ".join(_name(e) for e in engineers_of_device(device))
    recorded, planned = case.sessions.count(), case.total_sessions_planned

    clinical = [
        ("Diabetes type", d.get_diabetes_type_display()),
        ("Diabetes duration", f"{d.diabetes_duration_years} years" if d.diabetes_duration_years is not None else ""),
        ("Latest HbA1c", f"{_plain(d.hba1c)}%" if d.hba1c is not None else ""),
        ("Weight", f"{_plain(d.weight_kg)} kg" if d.weight_kg is not None else ""),
        ("Height", f"{_plain(d.height_cm)} cm" if d.height_cm is not None else ""),
        ("BMI", _plain(d.bmi)),
        ("Current neuropathy medications", _with_other(d.medications, Medication, d.medications_other)),
    ]
    if d.on_dialysis is not None:
        clinical.append(("Kidney dialysis", "Yes" if d.on_dialysis else "No"))
    if d.chemotherapy_agent:
        clinical.append(("Chemotherapy agent", d.chemotherapy_agent))

    return [
        ("Patient", [
            ("Name", _name(patient)),
            ("Username", patient.username),
            ("Phone", patient.phone_number),
            ("Age", case.age),
            ("Gender", case.get_gender_display()),
        ]),
        ("Case", [
            ("Case ID", case.pk),
            ("Diagnosis", case.get_diagnosis_type_display()),
            ("Neuropathy type", case.get_disease_type_display()),
            ("Affected sites", _with_other(d.affected_sites, AffectedSite, d.affected_sites_other)),
            ("Symptoms before treatment (1–10)", "\n".join(
                f"{d.symptom_label(code)}: {severity}" for code, severity in d.symptoms.items()
            )),
            ("Initial evaluation", case.initial_evaluation),
            ("Status", case.get_status_display()),
            ("Registered", day_text(timezone.localdate(case.created_at))),
            ("Doctor", _name(case.doctor)),
            ("Supervising engineers", engineers or "Not assigned"),
            ("Clinic", clinic.name if clinic else ""),
            ("Device", device.device_type.name if device and device.device_type else ""),
            ("Device serial number", device.serial_number if device else ""),
        ]),
        ("Clinical values", clinical),
        ("Course plan and progress", [
            ("Sessions planned", planned),
            ("Planned session duration", f"{d.session_duration_minutes} min"),
            ("Planned sessions per week", d.sessions_per_week),
            ("Sessions completed", f"{recorded} of {planned} ({min(round(100 * recorded / planned), 100)}%)"),
            ("Sessions remaining", max(planned - recorded, 0)),
            ("Course", "Course completed" if recorded >= planned else
                "Closed before the end" if case.status == CaseStatus.CLOSED else "In progress"),
            ("Planned start date", day_text(d.start_date)),
            ("Expected end date", day_text(d.expected_end_date)),
            ("Actual end date", day_text(d.actual_end_date)),
            ("Treatment plan", case.treatment_plan),
        ]),
    ]


class SymptomHistory:
    """The baseline of a case and the ratings after [sessions] (oldest first)."""

    def __init__(self, case, sessions):
        self.details = case.pnp_details
        self.by_session = dict(
            SymptomCheckIn.objects.filter(session__in=sessions).values_list("session_id", "ratings")
        )
        rated = {code for ratings in self.by_session.values() for code in ratings}
        # A symptom the doctor removed later keeps its ratings (no baseline)
        self.codes = [c for c in Symptom.values if c in self.details.symptoms or c in rated]
        self.labels = [self.details.symptom_label(c) for c in self.codes]
        self._sessions = sessions

    def baseline_row(self) -> list:
        return [self.details.symptoms.get(c) for c in self.codes]

    def session_row(self, session) -> list:
        ratings = self.by_session.get(session.pk, {})
        return [ratings.get(c) for c in self.codes]

    def before_and_latest(self) -> list[tuple]:
        """(label, before, latest, change, day of the latest) per symptom."""
        rows = []
        for code, label in zip(self.codes, self.labels):
            before, latest, day = self.details.symptoms.get(code), None, None
            for session in self._sessions:
                rating = self.by_session.get(session.pk, {}).get(code)
                if rating is not None:
                    latest, day = rating, timezone.localdate(session.session_date)
            change = latest - before if None not in (latest, before) else None
            rows.append((label, before, latest, change, day))
        return rows


def signed(change) -> str:
    """-5 as "−5", 2 as "+2"."""
    return "" if change is None else f"+{change}" if change > 0 else str(change).replace("-", "−")
