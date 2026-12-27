"""Test accounts and data for trying the app against a backend on this PC.

    python manage.py seed_local_test          (run again = back to the start)

Creates an epilepsy patient with a few weeks of history (four seizure
types, no session yesterday), a second one with three types, a migraine
patient, their doctor, a regular engineer, a manager engineer and a Django
admin user. Only the test_* accounts
and what belongs to them are replaced; other data is left alone.

The password is public (it is right here), so the command refuses to run
unless DEBUG is on and the database is on this computer.
"""

from datetime import datetime, time, timedelta
from decimal import Decimal

from django.conf import settings
from django.core.management.base import BaseCommand, CommandError
from django.db import connection, transaction
from django.utils import timezone

from accounts.models import User, UserRole
from cases.models import (
    AttackEvent,
    AttackLogConfirmation,
    Case,
    CaseVisit,
    DiagnosisType,
    EpilepsyType,
    Gender,
    MigraineType,
    SeizureType,
)
from devices.models import Clinic, Device, DeviceStatus, DeviceType
from treatments.models import TreatmentSession

PASSWORD = "axon-local-1"
CLINIC = "عيادة الاختبار المحلي"
DEVICE_TYPE = "TVNS E (local test)"
REGISTERED_DAYS_AGO = 35
# patient -> device serial number
DEVICE_SERIALS = {
    "test_patient": "LOCAL-TEST-0001",
    "test_patient3": "LOCAL-TEST-0002",
    "test_migraine": "LOCAL-TEST-0003",
}

# (username, role, first name, last name, extra fields, what it is for)
ACCOUNTS = (
    ("test_patient", UserRole.PATIENT, "علي", "حسن الموسوي", {"phone_number": "07700000001"}, "patient: epilepsy, 4 seizure types, no session yesterday"),
    ("test_patient3", UserRole.PATIENT, "حسين", "جاسم العبيدي", {"phone_number": "07700000002"},
     "patient: epilepsy, 3 seizure types"),
    ("test_migraine", UserRole.PATIENT, "مريم", "عادل الربيعي", {"phone_number": "07700000003"},
     "patient: migraine"),
    ("test_doctor", UserRole.DOCTOR, "زينب", "عبد الكريم", {"specialty": "Neurology"}, "doctor"),
    ("test_engineer", UserRole.ENGINEER, "سارة", "محمود", {}, "engineer (supervises the clinic)"),
    ("test_manager", UserRole.ENGINEER, "Mustafa", "Kareem", {"is_manager": True}, "manager engineer"),
    ("test_admin", "", "Local", "Admin", {"is_staff": True, "is_superuser": True}, "Django admin only"),
)

# Days ago without a session: today, so "end session" can be tried, and
# yesterday, so the app asks about it. LATE_DAYS were recorded a day later.
LATE_DAYS = {5, 14}
SKIPPED_DAYS = {0, 1, 4, 9, 10, 17, 23, 30}

# Colors that do not follow each other: no yellow (cases/attack_types.py)
TYPE_COLORS = ("black", "red", "blue", "green")
SEVERE, IMPAIRED, PRESERVED, MYOCLONIC = SEIZURE_TYPES = (
    SeizureType.FOCAL_TO_BILATERAL_TC,
    SeizureType.FOCAL_IMPAIRED,
    SeizureType.FOCAL_PRESERVED,
    SeizureType.GENERALIZED_MYOCLONIC,
)
NOT_IN_CASE = SeizureType.TYPICAL_ABSENCE  # as if the doctor removed it later

# days ago, "hh:mm", approximate time, seconds, took medication,
# logged after (days), seizure type (None = logged before the types).
# 6 days ago has an attack of each type and one without a type, 13 days ago
# three types, and 9 and 4 days ago have attacks but no session.
ATTACKS = (
    (33, "08:15", False, 150, True, 0, None),
    (31, "21:40", False, 120, False, 0, None),
    (28, "13:00", True, 95, True, 3, None),
    (25, "07:30", False, 140, False, 0, None),
    (21, "18:00", True, 110, True, 5, NOT_IN_CASE),
    (18, "10:20", False, 125, False, 0, IMPAIRED),
    (13, "09:45", False, 130, True, 0, SEVERE),
    (13, "12:10", False, 40, False, 0, PRESERVED),
    (13, "17:30", False, 6, False, 0, MYOCLONIC),
    (11, "16:10", False, 70, False, 0, PRESERVED),
    (9, "15:20", False, 8, False, 0, MYOCLONIC),
    (8, "22:00", True, 90, False, 2, IMPAIRED),
    (6, "11:30", False, 115, True, 0, SEVERE),
    (6, "13:15", False, 100, False, 0, IMPAIRED),
    (6, "15:00", False, 90, False, 0, IMPAIRED),
    (6, "16:40", False, 5, False, 0, MYOCLONIC),
    (6, "19:05", False, 45, False, 0, PRESERVED),
    (6, "21:10", False, 30, False, 0, None),
    (4, "10:30", False, 85, True, 0, IMPAIRED),
    (4, "20:00", False, 50, False, 0, PRESERVED),
    (2, "14:20", False, 60, False, 0, PRESERVED),
    (1, "08:00", False, 7, False, 0, MYOCLONIC),
)

# The two smaller patients: registered 14 days ago, a session every day up to
# yesterday except SMALL_SKIPPED_DAYS, so only test_patient is asked about it.
SMALL_REGISTERED_DAYS_AGO = 14
SMALL_SKIPPED_DAYS = {0, 6, 10}
# days ago, "hh:mm", seconds, took medication, seizure type
THREE_TYPES_ATTACKS = (
    (12, "09:20", 80, False, None),
    (9, "18:30", 120, True, SeizureType.GENERALIZED_TC),
    (7, "11:05", 20, False, SeizureType.TYPICAL_ABSENCE),
    (5, "16:45", 75, False, SeizureType.FOCAL_IMPAIRED),
    (5, "20:15", 15, False, SeizureType.TYPICAL_ABSENCE),
    (2, "08:40", 95, False, SeizureType.FOCAL_IMPAIRED),
)
# days ago, "hh:mm", seconds, took medication, severity
MIGRAINE_ATTACKS = (
    (11, "10:00", 4 * 3600, True, 7),
    (8, "17:30", 2 * 3600, False, 4),
    (3, "13:15", 6 * 3600, True, 8),
)

# days ago, then CaseVisit.TEXT_FIELDS
VISITS = (
    (28, "Carbamazepine 200 mg ثلاث مرات يومياً", "", "بداية العلاج، لا تغيير بعد.", "وخز خفيف عند الأذن"),
    (7, "Carbamazepine 200 mg twice daily", "دوخة خفيفة بعد الجلسة تزول خلال ساعة.",
     "Attacks are shorter and less frequent.", ""),
)


def refuse_unless_local():
    if not settings.DEBUG:
        raise CommandError("Refused: this command is for local testing only (DEBUG is False).")
    database = connection.settings_dict
    if connection.vendor != "sqlite" and database.get("HOST") not in ("", "localhost", "127.0.0.1", "::1"):
        raise CommandError("Refused: the database is not on this computer.")


class Command(BaseCommand):
    help = "Create (or reset) the local test accounts and their data. Refuses to run when DEBUG is False."

    def handle(self, *args, **options):
        refuse_unless_local()
        self.today = timezone.localdate()
        with transaction.atomic():
            self._remove_previous()
            users = self._create_users()
            case = self._create_case(users)
            self._create_history(case, users)
            self._create_small_patients(users, case.device)
        self.stdout.write(self.style.SUCCESS(f"Local test data is ready. Password of every account: {PASSWORD}"))
        for username, *_, purpose in ACCOUNTS:
            self.stdout.write(f"  {username:<14} {purpose}")

    def _at(self, days_ago, clock="10:00"):
        """Aware Baghdad time [days_ago] days before today."""
        return timezone.make_aware(
            datetime.combine(self.today - timedelta(days=days_ago), time.fromisoformat(clock))
        )

    @staticmethod
    def _remove_previous():
        usernames = [account[0] for account in ACCOUNTS]
        Case.objects.filter(patient__username__in=DEVICE_SERIALS).delete()
        Device.objects.filter(serial_number__in=DEVICE_SERIALS.values()).delete()
        DeviceType.objects.filter(name=DEVICE_TYPE, devices__isnull=True).delete()
        Clinic.objects.filter(name=CLINIC).delete()
        User.objects.filter(username__in=usernames).delete()

    @staticmethod
    def _create_users():
        return {
            username: User.objects.create_user(
                username=username, password=PASSWORD, role=role, first_name=first, last_name=last, **extra
            )
            for username, role, first, last, extra, _ in ACCOUNTS
        }

    def _create_case(self, users):
        clinic = Clinic.objects.create(name=CLINIC, address="بغداد", contact_person="د. زينب عبد الكريم")
        clinic.set_engineers([users["test_engineer"]])
        device_type, _ = DeviceType.objects.get_or_create(name=DEVICE_TYPE)
        device = Device.objects.create(
            serial_number=DEVICE_SERIALS["test_patient"], device_type=device_type, clinic=clinic, status=DeviceStatus.ACTIVE,
        )
        case = Case.objects.create(
            patient=users["test_patient"], doctor=users["test_doctor"], device=device,
            age=29, gender=Gender.MALE,
            diagnosis_type=DiagnosisType.EPILEPSY, disease_type=EpilepsyType.FOCAL,
            seizure_type_colors=[{"code": t, "color": c} for t, c in zip(SEIZURE_TYPES, TYPE_COLORS)],
            monthly_episode_count=12, episode_duration_minutes=2,
            symptoms="نوبات بؤرية مع شرود وحركات لا إرادية باليد اليمنى، وأحياناً فقدان وعي قصير.",
            current_medications="Carbamazepine 200 mg ثلاث مرات يومياً",
            initial_evaluation="صرع بؤري في الفص الصدغي الأيسر. MRI طبيعي.",
            treatment_plan="Daily sessions for three months, then re-evaluation.",
            total_sessions_planned=90,
        )
        Case.objects.filter(pk=case.pk).update(created_at=self._at(REGISTERED_DAYS_AGO))
        case.refresh_from_db()
        return case

    def _create_history(self, case, users):
        patient = users["test_patient"]
        # created_at is set on insert, so the past is written with update()
        for days_ago in range(REGISTERED_DAYS_AGO - 1, -1, -1):
            if days_ago in SKIPPED_DAYS:
                continue
            day = REGISTERED_DAYS_AGO - days_ago
            late = days_ago in LATE_DAYS
            session = TreatmentSession.objects.create(
                case=case, device=case.device, performed_by=patient, logged_late=late,
                session_date=self._at(days_ago, "12:00" if late else "20:30"),
                stimulation_current=Decimal(900 + 35 * day) + Decimal(day % 4) * Decimal("0.25"),
            )
            TreatmentSession.objects.filter(pk=session.pk).update(
                created_at=self._at(days_ago - 1, "09:10") if late else session.session_date
            )

        for days_ago, clock, approximate, seconds, medication, logged_after, seizure_type in ATTACKS:
            occurred_at = self._at(days_ago, clock)
            attack = AttackEvent.objects.create(
                case=case, occurred_at=occurred_at, time_is_approximate=approximate, duration_seconds=seconds,
                took_medication=medication, seizure_type=seizure_type,
            )
            AttackEvent.objects.filter(pk=attack.pk).update(
                created_at=occurred_at + timedelta(days=logged_after, minutes=20)
            )

        # Confirmed 2 days ago: the weekly question does not pop up first
        for days_ago in (20, 2):
            confirmation = AttackLogConfirmation.objects.create(case=case, had_unlogged=False)
            AttackLogConfirmation.objects.filter(pk=confirmation.pk).update(confirmed_at=self._at(days_ago, "20:40"))

        for days_ago, *texts in VISITS:
            CaseVisit.objects.create(
                case=case, created_by=users["test_doctor"], visit_date=self.today - timedelta(days=days_ago),
                **dict(zip(CaseVisit.TEXT_FIELDS, texts)),
            )

    def _create_small_patients(self, users, first_device):
        common = {
            "doctor": users["test_doctor"], "monthly_episode_count": 8, "total_sessions_planned": 60,
            "treatment_plan": "Daily sessions for two months, then re-evaluation.",
        }
        three_types = self._create_small_case(
            users["test_patient3"], first_device, THREE_TYPES_ATTACKS, "seizure_type",
            age=17, gender=Gender.MALE, diagnosis_type=DiagnosisType.EPILEPSY, disease_type=EpilepsyType.GENERALIZED,
            seizure_type_colors=[  # the third type is mild: green, not yellow
                {"code": SeizureType.GENERALIZED_TC, "color": "black"},
                {"code": SeizureType.FOCAL_IMPAIRED, "color": "red"},
                {"code": SeizureType.TYPICAL_ABSENCE, "color": "green"},
            ],
            episode_duration_minutes=1, symptoms="نوبات توترية رمعية، وشرود قصير متكرر.",
            current_medications="Valproate 500 mg twice daily", initial_evaluation="EEG: generalized discharges.",
            **common,
        )
        migraine = self._create_small_case(
            users["test_migraine"], first_device, MIGRAINE_ATTACKS, "severity",
            age=34, gender=Gender.FEMALE, diagnosis_type=DiagnosisType.MIGRAINE, disease_type=MigraineType.WITH_AURA,
            episode_duration_minutes=240, symptoms="صداع نصفي نابض مع غثيان وحساسية للضوء.",
            current_medications="Topiramate 50 mg daily", initial_evaluation="Neurological examination normal.",
            **common,
        )
        return three_types, migraine

    def _create_small_case(self, patient, first_device, attacks, last_field, **fields):
        device = Device.objects.create(
            serial_number=DEVICE_SERIALS[patient.username], device_type=first_device.device_type,
            clinic=first_device.clinic, status=DeviceStatus.ACTIVE,
        )
        case = Case.objects.create(patient=patient, device=device, **fields)
        Case.objects.filter(pk=case.pk).update(created_at=self._at(SMALL_REGISTERED_DAYS_AGO))
        for days_ago in range(SMALL_REGISTERED_DAYS_AGO - 1, -1, -1):
            if days_ago in SMALL_SKIPPED_DAYS:
                continue
            session = TreatmentSession.objects.create(
                case=case, device=device, performed_by=patient, session_date=self._at(days_ago, "19:00"),
                stimulation_current=Decimal(1000 + 40 * (SMALL_REGISTERED_DAYS_AGO - days_ago)),
            )
            TreatmentSession.objects.filter(pk=session.pk).update(created_at=session.session_date)
        for days_ago, clock, seconds, medication, last in attacks:
            occurred_at = self._at(days_ago, clock)
            attack = AttackEvent.objects.create(
                case=case, occurred_at=occurred_at, duration_seconds=seconds, took_medication=medication,
                **{last_field: last},
            )
            AttackEvent.objects.filter(pk=attack.pk).update(created_at=occurred_at + timedelta(minutes=20))
        confirmation = AttackLogConfirmation.objects.create(case=case, had_unlogged=False)
        AttackLogConfirmation.objects.filter(pk=confirmation.pk).update(confirmed_at=self._at(2, "20:40"))
        return case
