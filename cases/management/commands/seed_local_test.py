"""Test accounts and data for trying the app against a backend on this PC.

    python manage.py seed_local_test          (run again = back to the start)

Creates one epilepsy patient with a few weeks of history, a doctor, a regular
engineer, a manager engineer and a Django admin user. Only the test_* accounts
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
    SeizureType,
)
from devices.models import Clinic, Device, DeviceStatus, DeviceType
from treatments.models import TreatmentSession

PASSWORD = "axon-local-1"
CLINIC = "عيادة الاختبار المحلي"
DEVICE_SERIAL = "LOCAL-TEST-0001"
DEVICE_TYPE = "TVNS E (local test)"
REGISTERED_DAYS_AGO = 35

# (username, role, first name, last name, extra fields, what it is for)
ACCOUNTS = (
    ("test_patient", UserRole.PATIENT, "علي", "حسن الموسوي", {"phone_number": "07700000001"}, "patient"),
    ("test_doctor", UserRole.DOCTOR, "زينب", "عبد الكريم", {"specialty": "Neurology"}, "doctor"),
    ("test_engineer", UserRole.ENGINEER, "سارة", "محمود", {}, "engineer (supervises the clinic)"),
    ("test_manager", UserRole.ENGINEER, "Mustafa", "Kareem", {"is_manager": True}, "manager engineer"),
    ("test_admin", "", "Local", "Admin", {"is_staff": True, "is_superuser": True}, "Django admin only"),
)

# Days ago without a session: today, so "end session" can be tried, and
# yesterday, so the app asks about it. LATE_DAYS were recorded a day later.
LATE_DAYS = {5, 14}
SKIPPED_DAYS = {0, 1, 4, 9, 10, 17, 23, 30}

# Most severe first: black, red, yellow, blue (cases/attack_types.py)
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
        Case.objects.filter(patient__username="test_patient").delete()
        Device.objects.filter(serial_number=DEVICE_SERIAL).delete()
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
            serial_number=DEVICE_SERIAL, device_type=device_type, clinic=clinic, status=DeviceStatus.ACTIVE,
        )
        case = Case.objects.create(
            patient=users["test_patient"], doctor=users["test_doctor"], device=device,
            age=29, gender=Gender.MALE,
            diagnosis_type=DiagnosisType.EPILEPSY, disease_type=EpilepsyType.FOCAL,
            seizure_types=list(SEIZURE_TYPES),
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
