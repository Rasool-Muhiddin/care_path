from datetime import date, datetime, timedelta
from datetime import timezone as dt_timezone
from unittest import mock

from django.utils import timezone
from rest_framework import status
from rest_framework.test import APITestCase

from cases.models import Case, CaseStatus
from config.testing import CareWorldMixin, results

from .models import MissedSessionAnswer, TreatmentSession

SESSIONS = "/api/sessions/"


def session_url(session):
    return f"{SESSIONS}{session.pk}/"


def payload(case, **extra):
    return {"case": case.pk, "session_date": timezone.now().isoformat(), **extra}


class SessionScopeTests(CareWorldMixin, APITestCase):
    """C2: الجلسات للقراءة فقط عبر الـ API — الإنشاء للمريض وحده لحالته."""

    def test_doctor_and_engineer_cannot_create_sessions(self):
        before = TreatmentSession.objects.count()
        for user in (self.doctor_a, self.engineer):
            response = self.client_for(user).post(SESSIONS, payload(self.case_1), format="json")
            self.assertEqual(response.status_code, status.HTTP_403_FORBIDDEN)
        self.assertEqual(TreatmentSession.objects.count(), before)

    def test_nobody_can_edit_or_delete_sessions_via_api(self):
        for user in (self.doctor_a, self.engineer, self.patient_1):
            client = self.client_for(user)
            for response in (
                client.patch(session_url(self.session_1), {"doctor_notes": "x"}, format="json"),
                client.put(session_url(self.session_1), payload(self.case_1), format="json"),
                client.delete(session_url(self.session_1)),
            ):
                self.assertEqual(response.status_code, status.HTTP_405_METHOD_NOT_ALLOWED)
        self.session_1.refresh_from_db()
        self.assertEqual(self.session_1.case, self.case_1)
        self.assertNotEqual(self.session_1.doctor_notes, "x")

    def test_doctor_and_engineer_can_read_sessions(self):
        self.assertEqual(
            [s["id"] for s in results(self.client_for(self.doctor_a).get(SESSIONS))], [self.session_1.pk]
        )
        engineer_ids = {s["id"] for s in results(self.client_for(self.engineer).get(SESSIONS))}
        self.assertEqual(engineer_ids, {self.session_1.pk, self.session_2.pk})

    def test_patient_cannot_create_session_for_another_patient(self):
        response = self.client_for(self.patient_1).post(SESSIONS, payload(self.case_2), format="json")
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)

    def test_patient_sees_only_own_sessions(self):
        response = self.client_for(self.patient_1).get(SESSIONS)
        self.assertEqual([s["id"] for s in results(response)], [self.session_1.pk])

    def test_unknown_role_sees_and_creates_nothing(self):
        client = self.client_for(self.no_role)
        self.assertEqual(results(client.get(SESSIONS)), [])
        response = client.post(SESSIONS, payload(self.case_1), format="json")
        self.assertEqual(response.status_code, status.HTTP_403_FORBIDDEN)


class PatientSessionRuleTests(CareWorldMixin, APITestCase):
    """H8 + H9: قواعد جلسة المريض اليومية."""

    def test_device_and_date_come_from_server(self):
        old_date = (timezone.now() - timedelta(days=30)).isoformat()
        response = self.client_for(self.patient_1).post(
            SESSIONS,
            {"case": self.case_1.pk, "session_date": old_date, "device": str(self.device_2.pk)},
            format="json",
        )
        self.assertEqual(response.status_code, status.HTTP_201_CREATED)
        session = TreatmentSession.objects.get(pk=response.data["id"])
        self.assertEqual(session.device, self.device_1)
        self.assertLess(abs(timezone.now() - session.session_date), timedelta(minutes=1))

    def test_no_session_on_closed_case(self):
        Case.objects.filter(pk=self.case_1.pk).update(status=CaseStatus.CLOSED)
        response = self.client_for(self.patient_1).post(SESSIONS, payload(self.case_1), format="json")
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)

    def test_patient_cannot_send_doctor_notes(self):
        response = self.client_for(self.patient_1).post(
            SESSIONS, payload(self.case_1, doctor_notes="x"), format="json"
        )
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)

    def test_one_session_per_day(self):
        client = self.client_for(self.patient_1)
        self.assertEqual(client.post(SESSIONS, payload(self.case_1), format="json").status_code, 201)
        self.assertEqual(client.post(SESSIONS, payload(self.case_1), format="json").status_code, 400)
        self.assertEqual(TreatmentSession.objects.filter(case=self.case_1).count(), 2)  # القديمة + اليوم

    def test_daily_limit_rechecked_under_lock(self):
        # طلب متزامن: فحص validate مرّ (False)، لكن الطلب الآخر حفظ قبله
        # فيرى create() الجلسة داخل القفل (True) ويرفض.
        with mock.patch("treatments.serializers.session_exists_on", side_effect=[False, True]):
            response = self.client_for(self.patient_1).post(SESSIONS, payload(self.case_1), format="json")
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertEqual(TreatmentSession.objects.filter(case=self.case_1).count(), 1)


# 10:00 صباحاً بتوقيت بغداد يوم 2026-10-08 (07:00 UTC)
BAGHDAD_MORNING = datetime(2026, 10, 8, 7, 0, tzinfo=dt_timezone.utc)


class BaghdadDayTests(CareWorldMixin, APITestCase):
    """H7: "اليوم" في قاعدة الجلسة اليومية هو يوم بغداد وليس يوم UTC."""

    def post_with_previous_session_at(self, created_at_utc):
        previous = TreatmentSession.objects.create(case=self.case_1, session_date=created_at_utc)
        TreatmentSession.objects.filter(pk=previous.pk).update(created_at=created_at_utc)
        with mock.patch("django.utils.timezone.now", return_value=BAGHDAD_MORNING):
            return self.client_for(self.patient_1).post(SESSIONS, payload(self.case_1), format="json")

    def test_session_after_baghdad_midnight_counts_as_today(self):
        # 22:30 UTC يوم 7 = 01:30 بغداد يوم 8 → جلسة اليوم موجودة
        response = self.post_with_previous_session_at(datetime(2026, 10, 7, 22, 30, tzinfo=dt_timezone.utc))
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)

    def test_session_before_baghdad_midnight_counts_as_yesterday(self):
        # 20:30 UTC يوم 7 = 23:30 بغداد يوم 7 → أمس
        response = self.post_with_previous_session_at(datetime(2026, 10, 7, 20, 30, tzinfo=dt_timezone.utc))
        self.assertEqual(response.status_code, status.HTTP_201_CREATED)

    def test_server_session_date_is_baghdad_local(self):
        with mock.patch("django.utils.timezone.now", return_value=BAGHDAD_MORNING):
            response = self.client_for(self.patient_1).post(SESSIONS, payload(self.case_1), format="json")
        self.assertEqual(response.status_code, status.HTTP_201_CREATED)
        session = TreatmentSession.objects.get(pk=response.data["id"])
        self.assertEqual(timezone.localdate(session.session_date), date(2026, 10, 8))
        # الـ API يرسل الوقت مع إزاحة بغداد؛ Flutter يحوّله بـ toLocal()
        self.assertTrue(response.data["session_date"].endswith("+03:00"))


class StimulationCurrentTests(CareWorldMixin, APITestCase):
    """TreatmentSession.stimulation_current: optional in the API (older apps),
    > 0, at most 2 decimals, no upper limit; readable by doctor and engineer."""

    def post(self, **extra):
        return self.client_for(self.patient_1).post(SESSIONS, payload(self.case_1, **extra), format="json")

    def test_stored_and_returned(self):
        response = self.post(stimulation_current="1.5")
        self.assertEqual(response.status_code, status.HTTP_201_CREATED, response.data)
        self.assertEqual(response.data["stimulation_current"], "1.50")
        session = TreatmentSession.objects.get(pk=response.data["id"])
        self.assertEqual(str(session.stimulation_current), "1.50")

    def test_no_upper_limit(self):
        for value, stored in (("50.01", "50.01"), ("1000", "1000.00"), ("12345.67", "12345.67"),
                              ("99999999.99", "99999999.99")):
            TreatmentSession.objects.filter(case=self.case_1).delete()
            response = self.post(stimulation_current=value)
            self.assertEqual(response.status_code, status.HTTP_201_CREATED, (value, response.data))
            self.assertEqual(response.data["stimulation_current"], stored)
            session = TreatmentSession.objects.get(pk=response.data["id"])
            self.assertEqual(str(session.stimulation_current), stored)

    def test_json_number_accepted(self):
        TreatmentSession.objects.filter(case=self.case_1).delete()
        response = self.post(stimulation_current=1234.5)
        self.assertEqual(response.status_code, status.HTTP_201_CREATED, response.data)
        self.assertEqual(response.data["stimulation_current"], "1234.50")

    def test_rejected_values(self):
        TreatmentSession.objects.filter(case=self.case_1).delete()
        for bad in ("1.555", "0", "0.00", "-1", "abc", "1e3", "100000000"):
            response = self.post(stimulation_current=bad)
            self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST, bad)
            self.assertIn("stimulation_current", response.data, bad)

    def test_older_apps_without_the_field_still_end_sessions(self):
        response = self.post()
        self.assertEqual(response.status_code, status.HTTP_201_CREATED, response.data)
        self.assertIsNone(response.data["stimulation_current"])

    def test_doctor_and_engineer_see_it(self):
        TreatmentSession.objects.filter(pk=self.session_1.pk).update(stimulation_current="0.75")
        for user in (self.doctor_a, self.engineer):
            rows = {s["id"]: s for s in results(self.client_for(user).get(SESSIONS))}
            self.assertEqual(rows[self.session_1.pk]["stimulation_current"], "0.75")

    def test_admin_change_form_has_the_field(self):
        from django.contrib.admin.sites import site
        from django.test import RequestFactory

        request = RequestFactory().get("/admin/")
        request.user = self.no_role  # superuser
        model_admin = site._registry[TreatmentSession]
        form = model_admin.get_form(request, obj=self.session_1)
        self.assertIn("stimulation_current", form.base_fields)
        self.assertIn("stimulation_current", model_admin.list_display)
        self.assertEqual(form.base_fields["stimulation_current"].label, "Stimulation current (µA)")


YESTERDAY = f"{SESSIONS}yesterday/"


class YesterdaySessionTests(CareWorldMixin, APITestCase):
    """A session the patient forgot to record: yesterday only, by the server's
    Baghdad date (BAGHDAD_MORNING is 2026-10-08)."""

    def setUp(self):
        TreatmentSession.objects.all().delete()
        Case.objects.update(created_at=datetime(2026, 10, 1, 9, 0, tzinfo=dt_timezone.utc))
        self.freeze(BAGHDAD_MORNING)

    def freeze(self, now):
        patcher = mock.patch("django.utils.timezone.now", return_value=now)
        patcher.start()
        self.addCleanup(patcher.stop)

    def post(self, day=None, user=None, **extra):
        data = payload(self.case_1, stimulation_current="1500", **extra)
        if day:
            data["for_date"] = day
        return self.client_for(user or self.patient_1).post(SESSIONS, data, format="json")

    def ask(self, user=None):
        response = self.client_for(user or self.patient_1).get(YESTERDAY, {"case": self.case_1.pk})
        self.assertEqual(response.status_code, 200, response.data)
        self.assertEqual(str(response.data["day"]), "2026-10-07")
        return response.data["ask"]

    def answer_no(self, day="2026-10-07", user=None):
        return self.client_for(user or self.patient_1).post(
            YESTERDAY, {"case": self.case_1.pk, "day": day}, format="json"
        ).status_code

    def test_saved_on_yesterday_and_marked(self):
        self.assertTrue(self.ask())
        response = self.post("2026-10-07")
        self.assertEqual(response.status_code, 201, response.data)
        session = TreatmentSession.objects.get()
        self.assertEqual(timezone.localdate(session.session_date), date(2026, 10, 7))
        self.assertEqual((session.logged_late, str(session.stimulation_current)), (True, "1500.00"))
        self.assertEqual((session.created_at, session.performed_by), (BAGHDAD_MORNING, self.patient_1))
        self.assertFalse(self.ask())
        seen = results(self.client_for(self.doctor_a).get(SESSIONS))[0]
        self.assertTrue(seen["logged_late"])

    def test_one_session_per_calendar_day(self):
        self.assertEqual(self.post("2026-10-07").status_code, 201)
        self.assertEqual(self.post("2026-10-07").status_code, 400)
        today = self.post()  # today's session is still possible, once
        self.assertEqual((today.status_code, today.data["logged_late"]), (201, False))
        self.assertEqual(self.post("2026-10-08").status_code, 400)
        self.assertEqual(TreatmentSession.objects.count(), 2)

    def test_todays_session_first_then_yesterdays(self):
        self.assertEqual(self.post("2026-10-08").status_code, 201)
        self.assertFalse(TreatmentSession.objects.get().logged_late)
        self.assertEqual(self.post("2026-10-07").status_code, 201)

    def test_older_and_future_days_are_rejected(self):
        for day in ("2026-10-06", "2026-09-07", "2026-10-09", "yesterday"):
            response = self.post(day)
            self.assertEqual(response.status_code, 400, day)
            self.assertIn("for_date", response.data)
        self.assertFalse(TreatmentSession.objects.exists())

    def test_left_open_past_midnight(self):
        # 00:30 on the 9th in Baghdad: the 7th is two days ago now
        self.freeze(datetime(2026, 10, 8, 21, 30, tzinfo=dt_timezone.utc))
        self.assertEqual(self.post("2026-10-07").status_code, 400)
        self.assertEqual(self.answer_no(), 400)

    def test_not_before_registration_and_not_on_a_closed_case(self):
        Case.objects.update(created_at=datetime(2026, 10, 7, 21, 30, tzinfo=dt_timezone.utc))  # the 8th, 00:30
        self.assertFalse(self.ask())
        self.assertEqual(self.post("2026-10-07").status_code, 400)
        Case.objects.update(created_at=datetime(2026, 10, 7, 20, 30, tzinfo=dt_timezone.utc))
        self.assertTrue(self.ask())
        Case.objects.update(status=CaseStatus.CLOSED)
        self.assertFalse(self.ask())
        self.assertEqual(self.post("2026-10-07").status_code, 400)

    def test_no_is_remembered(self):
        self.assertEqual(self.answer_no(), 201)
        self.assertEqual(self.answer_no(), 201)  # another device
        self.assertEqual(MissedSessionAnswer.objects.get().day, date(2026, 10, 7))
        self.assertFalse(self.ask())
        # "Yes" on a device that still shows the question
        self.assertEqual(self.post("2026-10-07").status_code, 201)
        self.assertFalse(MissedSessionAnswer.objects.exists())
        self.assertEqual(self.answer_no(), 400)

    def test_no_only_about_yesterday(self):
        for day in ("2026-10-06", "2026-10-08", ""):
            self.assertEqual(self.answer_no(day), 400, day)

    def test_permissions(self):
        for user in (self.doctor_a, self.engineer):
            self.assertEqual(self.client_for(user).get(YESTERDAY, {"case": self.case_1.pk}).status_code, 403)
            self.assertEqual(self.answer_no(user=user), 403)
        self.assertEqual(self.client_for(self.patient_2).get(YESTERDAY, {"case": self.case_1.pk}).status_code, 404)
        self.assertEqual(self.client_for(self.patient_2).get(YESTERDAY).status_code, 404)
        self.assertEqual(self.answer_no(user=self.patient_2), 400)
        self.assertEqual(self.post("2026-10-07", user=self.patient_2).status_code, 400)
        self.assertFalse(MissedSessionAnswer.objects.exists())
