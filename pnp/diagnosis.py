from cases.diagnoses import Diagnosis

from . import rules

# Case fields that belong to the follow-up by attacks
_ATTACK_FIELDS = {
    "monthly_episode_count": "Attacks are not recorded for peripheral neuropathy.",
    "episode_duration_minutes": "Attacks are not recorded for peripheral neuropathy.",
    "symptoms": "Peripheral neuropathy has its own symptom list.",
    "current_medications": "Peripheral neuropathy has its own medication list.",
}


class PeripheralNeuropathy(Diagnosis):
    """A short course of HiToP sessions of at most an hour, not daily, followed
    by symptom ratings instead of attacks."""

    has_attacks = False
    asks_about_yesterday = False
    details_relation = "pnp_details"
    details_key = "pnp"

    def details_serializer(self):
        from .serializers import PnpDetailsSerializer

        return PnpDetailsSerializer(source=self.details_relation, required=False, allow_null=True)

    def case_errors(self, values, case):
        errors = {f: message for f, message in _ATTACK_FIELDS.items() if values.get(f) not in (None, "")}
        if not values.get("disease_type"):
            errors["disease_type"] = "Choose the neuropathy type."
        planned = values.get("total_sessions_planned")
        if planned is None or not 1 <= planned <= rules.MAX_SESSIONS_PLANNED:
            errors["total_sessions_planned"] = f"Plan from 1 to {rules.MAX_SESSIONS_PLANNED} sessions."
        elif case is not None and planned != case.total_sessions_planned and planned < case.sessions.count():
            errors["total_sessions_planned"] = (
                f"{case.sessions.count()} sessions are already recorded; the plan cannot be shorter."
            )
        return errors

    def details_errors(self, values, disease_type):
        return rules.details_errors(values, disease_type)

    def session_errors(self, duration_minutes, stimulation_current):
        errors = {}
        if duration_minutes is not None and not 1 <= duration_minutes <= rules.MAX_SESSION_MINUTES:
            errors["duration_minutes"] = f"مدة الجلسة يجب أن تكون من 1 إلى {rules.MAX_SESSION_MINUTES} دقيقة."
        if stimulation_current is not None:
            errors["stimulation_current"] = "The stimulation current is not recorded for peripheral neuropathy."
        return errors

    def refuse_new_session(self, case, duration_minutes):
        if duration_minutes is None:
            return {"duration_minutes": "مدة الجلسة مطلوبة."}
        if case.sessions.count() >= (case.total_sessions_planned or 0):
            return {"case": "اكتملت جلسات الدورة العلاجية. راجع طبيبك إذا احتجت إلى جلسات إضافية."}
        return {}

    def workbook(self, case, date_from, date_to):
        from .export import build_workbook

        return build_workbook(case, date_from, date_to)

    def pdf(self, case, date_from, date_to):
        from .pdf_export import build_pdf_bytes

        return build_pdf_bytes(case, date_from, date_to)

    def case_inlines(self):
        from .admin import PnpDetailsInline

        return (PnpDetailsInline,)

    def session_inlines(self):
        from .admin import SymptomCheckInInline

        return (SymptomCheckInInline,)
