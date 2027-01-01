"""What differs from one diagnosis to another.

Epilepsy and migraine are followed by attacks: that is the base class here and
needs no registration. A diagnosis that works differently lives in its own app
(pnp is the first), subclasses Diagnosis and registers it in its AppConfig.
The shared code (cases, treatments, exports, admin) only asks diagnosis_of(),
so another diagnosis does not touch the existing ones.

To add one: DiagnosisType and DISEASE_TYPE_CHOICES_BY_DIAGNOSIS in
cases/models.py, a new app with its Diagnosis, and the app's side
(lib/features/doctor/models/case_model.dart).
"""


class Diagnosis:
    """The attack-based follow-up of epilepsy and migraine."""

    # Attacks, the weekly confirmations and the reminder to log attacks
    has_attacks = True
    # The app asks about a session not recorded yesterday (daily sessions)
    asks_about_yesterday = True

    # A one-to-one record with the fields of this diagnosis only: the relation
    # on Case, and the key of its serializer in the API
    details_relation = None
    details_key = None

    def details_serializer(self):
        """The nested serializer behind details_key."""
        raise NotImplementedError

    def case_errors(self, values, case) -> dict:
        """{field: message} for the fields of Case itself. values: all field
        values after the change; case: the stored case, None when creating."""
        return {}

    def details_errors(self, values, disease_type) -> dict:
        """{field: message} for the record behind details_relation."""
        return {}

    def session_errors(self, duration_minutes, stimulation_current) -> dict:
        """{field: message} for a session, from the app or the admin."""
        return {}

    def refuse_new_session(self, case, duration_minutes) -> dict:
        """More rules for a session the patient records: {field: message}."""
        return {}

    def workbook(self, case, date_from, date_to):
        """The Excel export; None = the common one (cases/export.py)."""
        return None

    def pdf(self, case, date_from, date_to):
        """The PDF report; None = the common one (cases/pdf_export.py)."""
        return None

    def case_inlines(self) -> tuple:
        """Django admin inlines on a case of this diagnosis."""
        return ()

    def session_inlines(self) -> tuple:
        """Django admin inlines on a session of such a case."""
        return ()


ATTACK_BASED = Diagnosis()
_registered: dict[str, Diagnosis] = {}


def register(code: str, diagnosis: Diagnosis) -> None:
    _registered[code] = diagnosis


def registered() -> dict[str, Diagnosis]:
    """The diagnoses with their own app, by DiagnosisType value."""
    return dict(_registered)


def diagnosis_of(code) -> Diagnosis:
    return _registered.get(code, ATTACK_BASED)


def codes_without_attacks() -> list[str]:
    return [code for code, diagnosis in _registered.items() if not diagnosis.has_attacks]
