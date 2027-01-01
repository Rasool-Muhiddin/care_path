"""A PNP patient next to the shared test data (config/testing.py)."""

from datetime import date

from cases.models import Case
from config.testing import CareWorldMixin
from devices.models import Device, DeviceType

from .models import PnpDetails

NEW_APP = "migraine,epilepsy,pnp"

# The "pnp" object as the app sends it for a new diabetic case
PNP = {
    "affected_sites": ["fingers_hands", "toes_feet"],
    "affected_sites_other": "",
    "symptoms": {"pain": 8, "burning": 6, "other": 4},
    "symptoms_other": "تشنج ليلي",
    "session_duration_minutes": 30,
    "sessions_per_week": 3,
    "start_date": "2027-01-02",
}


class PnpWorldMixin(CareWorldMixin):
    """case: patient_4, doctor_a, diabetic neuropathy, 3 sessions planned."""

    @classmethod
    def setUpTestData(cls):
        super().setUpTestData()
        cls.hitop = DeviceType.objects.create(name="HiToP PNP", treats=["pnp"])
        cls.hitop_device = Device.objects.create(serial_number="HT-1", device_type=cls.hitop)
        cls.hitop_free = Device.objects.create(serial_number="HT-2", device_type=cls.hitop)
        cls.case = Case.objects.create(
            patient=cls.patient_4, doctor=cls.doctor_a, device=cls.hitop_device, diagnosis_type="pnp",
            disease_type="diabetic", total_sessions_planned=3,
        )
        cls.details = PnpDetails.objects.create(case=cls.case, **PNP | {"start_date": date(2027, 1, 2)})

    def client_for(self, user=None, app=NEW_APP):
        client = super().client_for(user)
        if app is not None:
            client.defaults["HTTP_X_AXON_DIAGNOSES"] = app
        return client
