"""Which diagnoses the app that sent a request can show.

The app sends them in X-Axon-Diagnoses. Versions up to 0.1.20 don't: they know
epilepsy and migraine, and show a case of any other diagnosis as migraine, with
attacks and daily sessions. For such a case they get a request to update:

- patient: an error instead of the case, which the home screen shows as text;
- doctor and engineer: the case stays in their lists, but its name and texts
  say that the app has to be updated, and it cannot be changed.
"""

from rest_framework import status
from rest_framework.exceptions import APIException

from .models import DiagnosisType

DIAGNOSES_HEADER = "HTTP_X_AXON_DIAGNOSES"
WITHOUT_HEADER = frozenset({DiagnosisType.MIGRAINE.value, DiagnosisType.EPILEPSY.value})

UPDATE_MESSAGE_PATIENT = "يرجى تحديث تطبيق Axon إلى أحدث إصدار لعرض حالتك وتسجيل جلساتك."
UPDATE_MESSAGE_STAFF = "Please update the app to open this case."


class UpdateRequired(APIException):
    status_code = status.HTTP_426_UPGRADE_REQUIRED
    default_code = "update_required"


def supported_diagnoses(request) -> frozenset:
    header = request.META.get(DIAGNOSES_HEADER)
    if header is None:
        return WITHOUT_HEADER
    return frozenset(code.strip() for code in header.split(",") if code.strip())


def is_supported(request, diagnosis_type) -> bool:
    return diagnosis_type in supported_diagnoses(request)


def require_support(request, diagnosis_type) -> None:
    if not is_supported(request, diagnosis_type):
        patient = getattr(request.user, "role", None) == "patient"
        raise UpdateRequired(UPDATE_MESSAGE_PATIENT if patient else UPDATE_MESSAGE_STAFF)


def for_old_app(data: dict) -> dict:
    """A case as an app that does not know its diagnosis can show it."""
    return {
        **data,
        "patient_name": f"{data['patient_name']} — {UPDATE_MESSAGE_STAFF}",
        "disease_type": "",
        "symptoms": UPDATE_MESSAGE_STAFF,
        "current_medications": UPDATE_MESSAGE_STAFF,
        "initial_evaluation": UPDATE_MESSAGE_STAFF,
        "treatment_plan": UPDATE_MESSAGE_STAFF,
    }
