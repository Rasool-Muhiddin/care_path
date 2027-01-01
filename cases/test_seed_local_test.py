from io import StringIO
from unittest import mock

from django.core.management import CommandError, call_command
from django.db import connection
from django.test import TestCase, override_settings
from django.utils import timezone

from accounts.models import User, UserRole
from devices.models import Device
from pnp.report import SymptomHistory
from treatments.models import TreatmentSession
from treatments.serializers import ask_about_yesterday

from .attack_types import AttackTypes
from .management.commands.seed_local_test import PASSWORD
from .models import AttackEvent, Case


def seed():
    call_command("seed_local_test", stdout=StringIO())


class SeedLocalTestTests(TestCase):
    # The test runner always sets DEBUG to False
    def test_refuses_when_debug_is_off(self):
        with self.assertRaisesMessage(CommandError, "DEBUG is False"):
            seed()
        self.assertFalse(User.objects.exists())

    @override_settings(DEBUG=True)
    def test_refuses_a_remote_database(self):
        with mock.patch.object(connection, "vendor", "postgresql"), \
                mock.patch.dict(connection.settings_dict, {"HOST": "db.example.com"}):
            with self.assertRaisesMessage(CommandError, "not on this computer"):
                seed()
        self.assertFalse(User.objects.exists())

    @override_settings(DEBUG=True)
    def test_seeds_resets_and_keeps_other_data(self):
        other = User.objects.create_user("someone_else", password="x", role=UserRole.PATIENT)
        for _ in range(2):
            seed()
            AttackEvent.objects.filter(seizure_type=None).delete()  # changed while testing; the next run restores it
        seed()
        self.assertTrue(User.objects.filter(pk=other.pk).exists())
        self.assertEqual(User.objects.filter(username__startswith="test_").count(), 9)
        for each in Case.objects.all():
            each.full_clean()
            if each.diagnosis_type == "pnp":
                each.pnp_details.full_clean()
            for attack in each.attack_events.all():
                attack.full_clean()
        case = Case.objects.get(patient__username="test_patient")
        attacks = case.attack_events.all()
        types = AttackTypes(case)
        self.assertEqual([t.color_name for t in types.assigned], ["Red", "Yellow", "Blue", "Green"])
        self.assertEqual({types.of(a) for a in attacks}, {*types.assigned, types.unclassified, types.removed})
        self.assertTrue(any((a.created_at - a.occurred_at).days >= 2 for a in attacks))  # back-dated
        self.assertGreater(case.sessions.count(), 20)
        # Today is free, so the patient can end a session, and yesterday is asked about
        self.assertFalse(TreatmentSession.objects.filter(session_date__date=timezone.localdate()).exists())
        self.assertTrue(ask_about_yesterday(case))
        self.assertEqual(TreatmentSession.objects.filter(logged_late=True).count(), 2)
        self.assertEqual(case.device.clinic.engineers()[0].username, "test_engineer")
        self.assertTrue(User.objects.get(username="test_manager").is_manager)

        # Three colors, and a migraine case without any; neither is asked about yesterday
        three = Case.objects.get(patient__username="test_patient3")
        migraine = Case.objects.get(patient__username="test_migraine")
        self.assertEqual({AttackTypes(three).of(a) for a in three.attack_events.all()},
                         {*AttackTypes(three).assigned, AttackTypes(three).unclassified})
        self.assertEqual([t.color_name for t in AttackTypes(three).assigned], ["Red", "Yellow", "Green"])
        self.assertEqual((migraine.seizure_type_colors, migraine.attack_events.filter(severity=None).count()), ([], 0))
        for other_case in (three, migraine):
            self.assertFalse(ask_about_yesterday(other_case))
            self.assertEqual(other_case.device.clinic, case.device.clinic)

        # PNP: a course under way that improves, and one that has not started
        diabetic = Case.objects.get(patient__username="test_pnp_diabetic")
        cipn = Case.objects.get(patient__username="test_pnp_cipn")
        history = SymptomHistory(diabetic, list(diabetic.sessions.order_by("session_date")))
        self.assertEqual((len(history.by_session), len(history.codes)), (4, 5))
        self.assertTrue(all(change < 0 for _, _, _, change, _ in history.before_and_latest()))
        self.assertFalse(diabetic.sessions.filter(
            session_date__date__gte=timezone.localdate() - timezone.timedelta(days=1)).exists())
        self.assertEqual((cipn.disease_type, cipn.sessions.count()), ("cipn", 0))
        self.assertEqual(Device.objects.filter(device_type__treats=["pnp"]).count(), 3)

        response = self.client.post("/api/auth/login/", {"username": "test_patient", "password": PASSWORD})
        self.assertEqual(response.status_code, 200)
