import io
import re
from datetime import date, timedelta
from pathlib import Path

from django.conf import settings
from django.forms import MultipleChoiceField
from django.test import TestCase
from django.urls import reverse
from django.utils import timezone
from openpyxl import load_workbook

from accounts.models import User
from axon_admin.dashboard import dashboard_stats
from cases.app_support import UPDATE_MESSAGE_PATIENT, UPDATE_MESSAGE_STAFF
from cases.management.commands.send_attack_reminders import patients_due_for_reminder
from cases.models import Case, NeuropathyType
from cases.pdf_export import build_case_pdf_bytes
from config.testing import CareWorldMixin, make_user, results
from devices.models import Device, DeviceType
from treatments.models import TreatmentSession
from treatments.serializers import ask_about_yesterday

from . import rules
from .models import PnpDetails, SymptomCheckIn
from .report import SymptomHistory, case_sections, signed
from .testing import PNP, PnpWorldMixin


def add_session(case, days_ago, minutes=30, ratings=None):
    at = timezone.now() - timedelta(days=days_ago)
    session = TreatmentSession.objects.create(
        case=case, device=case.device, performed_by=case.patient, session_date=at, duration_minutes=minutes)
    TreatmentSession.objects.filter(pk=session.pk).update(created_at=at)
    session.refresh_from_db()
    if ratings:
        SymptomCheckIn.objects.create(session=session, ratings=ratings)
    return session


class RulesTests(TestCase):
    def test_expected_end_spreads_the_sessions_over_the_week(self):
        start = date(2027, 1, 2)
        for total, per_week, days in ((1, 3, 0), (3, 3, 4), (4, 3, 7), (10, 3, 21), (10, 7, 9), (8, 1, 49)):
            self.assertEqual(rules.expected_end(start, total, per_week), start + timedelta(days=days), (total, per_week))

    def test_bmi(self):
        self.assertEqual(str(rules.body_mass_index(80, 170)), "27.7")
        self.assertIsNone(rules.body_mass_index(80, None))

    def test_the_app_has_the_same_lists_and_limits(self):
        source = Path(settings.BASE_DIR, "lib/features/pnp/models/pnp_details.dart").read_text(encoding="utf-8")
        case_model = Path(settings.BASE_DIR, "lib/features/doctor/models/case_model.dart").read_text(encoding="utf-8")
        for name, choices, text in (
            ("AffectedSite", rules.AffectedSite, source), ("PnpSymptom", rules.Symptom, source),
            ("DiabetesType", rules.DiabetesType, source), ("NeuropathyMedication", rules.Medication, source),
            ("NeuropathyType", NeuropathyType, case_model),
        ):
            body = re.search(rf"enum {name} \{{(.*?);", text, re.S).group(1)
            self.assertEqual(re.findall(r"\w+\(\s*'([^']*)',\s*'([^']*)'", body), [tuple(c) for c in choices.choices], name)
        for constant, value in (
            ("maxSessionMinutes", rules.MAX_SESSION_MINUTES), ("defaultSessionMinutes", rules.DEFAULT_SESSION_MINUTES),
            ("maxSessionsPlanned", rules.MAX_SESSIONS_PLANNED), ("maxSessionsPerWeek", rules.MAX_SESSIONS_PER_WEEK),
        ):
            self.assertIn(f"const {constant} = {value};", source)
        for field, key in (("diabetes_duration_years", "diabetesYears"), ("hba1c", "hba1c"), ("weight_kg", "weightKg"),
                           ("height_cm", "heightCm")):
            _, low, high = rules.LIMITS[field]
            self.assertIn(f"const {key}Limits = ({low}, {high});", source)


class CaseApiTests(PnpWorldMixin, TestCase):
    def setUp(self):
        self.patient_5 = make_user("patient_5", "patient")

    def payload(self, pnp=None, **fields):
        return {
            "patient": self.patient_5.pk, "doctor": self.doctor_a.pk, "device": str(self.hitop_free.pk), "age": 60,
            "gender": "male", "diagnosis_type": "pnp", "disease_type": "diabetic", "total_sessions_planned": 10,
            "pnp": PNP | (pnp or {}), **fields,
        }

    def create(self, pnp=None, **fields):
        return self.client_for(self.doctor_a).post("/api/cases/", self.payload(pnp, **fields), format="json")

    def test_doctor_creates_a_case_with_every_field(self):
        response = self.create({
            "diabetes_type": "type_2", "diabetes_duration_years": 12, "hba1c": "8.4", "weight_kg": "80", "height_cm": "170",
            "medications": ["other", "duloxetine"], "medications_other": "Vitamin B12",
        })
        self.assertEqual(response.status_code, 201, response.data)
        pnp = response.data["pnp"]
        self.assertEqual(pnp["affected_sites"], ["toes_feet", "fingers_hands"])  # list order
        self.assertEqual(list(pnp["symptoms"].items()), [("burning", 6), ("pain", 8), ("other", 4)])
        self.assertEqual((pnp["bmi"], pnp["expected_end_date"], pnp["actual_end_date"]), ("27.7", "2027-01-23", None))
        self.assertEqual(pnp["medications"], ["duloxetine", "other"])
        self.assertEqual(response.data["remaining_sessions_count"], 10)
        case = Case.objects.get(pk=response.data["id"])
        case.full_clean()
        case.pnp_details.full_clean()

    def test_what_is_refused(self):
        for pnp, field in (
            ({"affected_sites": []}, "affected_sites"),
            ({"affected_sites": ["knee"]}, "affected_sites"),
            ({"affected_sites": ["legs", "legs"]}, "affected_sites"),
            ({"affected_sites": ["other"]}, "affected_sites_other"),
            ({"affected_sites_other": "back"}, "affected_sites_other"),
            ({"symptoms": {}}, "symptoms"),
            ({"symptoms": {"pain": 0}}, "symptoms"),
            ({"symptoms": {"pain": 11}}, "symptoms"),
            ({"symptoms": {"pain": True}}, "symptoms"),
            ({"symptoms": {"itching": 3}}, "symptoms"),
            ({"symptoms_other": ""}, "symptoms_other"),
            ({"session_duration_minutes": 61}, "session_duration_minutes"),
            ({"sessions_per_week": 8}, "sessions_per_week"),
            ({"hba1c": "30"}, "hba1c"),
            ({"diabetes_duration_years": 5}, "diabetes_duration_years"),
            ({"on_dialysis": True}, "on_dialysis"),
            ({"chemotherapy_agent": "Paclitaxel"}, "chemotherapy_agent"),
            ({"medications": ["other"]}, "medications_other"),
            ({"medications": ["aspirin"]}, "medications"),
        ):
            with self.subTest(pnp=pnp):
                response = self.create(pnp)
                self.assertEqual(response.status_code, 400)
                self.assertIn(field, response.data["pnp"])
        for fields, field in (
            ({"disease_type": ""}, "disease_type"),
            ({"disease_type": "focal"}, "disease_type"),
            ({"total_sessions_planned": None}, "total_sessions_planned"),
            ({"total_sessions_planned": 0}, "total_sessions_planned"),
            ({"total_sessions_planned": 101}, "total_sessions_planned"),
            ({"monthly_episode_count": 4}, "monthly_episode_count"),
            ({"symptoms": "text"}, "symptoms"),
            ({"seizure_type_colors": [{"code": "typical_absence", "color": "red"}]}, "seizure_type_colors"),
            ({"device": str(self.device_free.pk)}, "device"),
        ):
            with self.subTest(fields=fields):
                response = self.create(**fields)
                self.assertEqual(response.status_code, 400)
                self.assertIn(field, response.data)
        without = self.payload()
        del without["pnp"]
        response = self.client_for(self.doctor_a).post("/api/cases/", without, format="json")
        self.assertIn("affected_sites", response.data["pnp"])
        self.assertFalse(Case.objects.filter(patient=self.patient_5).exists())

    def test_fields_of_one_neuropathy_type(self):
        self.assertEqual(self.create({"on_dialysis": True}, disease_type="uremic").status_code, 201)
        Case.objects.filter(patient=self.patient_5).delete()
        self.assertEqual(self.create({"chemotherapy_agent": "Paclitaxel"}, disease_type="cipn").status_code, 201)

    def test_the_other_diagnoses_take_no_pnp_fields_and_no_hitop_device(self):
        common = {"diagnosis_type": "migraine", "disease_type": "chronic"}
        response = self.create(**common, device=None)
        self.assertIn("pnp", response.data)
        response = self.client_for(self.doctor_a).post(
            "/api/cases/", self.payload(**common) | {"pnp": None}, format="json")
        self.assertEqual(response.status_code, 400)
        self.assertIn("device", response.data)
        response = self.client_for(self.doctor_a).post(
            "/api/cases/", self.payload(**common, device=str(self.device_free.pk)) | {"pnp": None}, format="json")
        self.assertEqual(response.status_code, 201, response.data)
        self.assertIsNone(response.data["pnp"])
        self.assertFalse(PnpDetails.objects.filter(case__patient=self.patient_5).exists())

    def patch(self, **fields):
        return self.client_for(self.doctor_a).patch(f"/api/cases/{self.case.pk}/", fields, format="json")

    def test_edit_keeps_what_is_not_sent(self):
        response = self.patch(pnp={"symptoms": {"pain": 9}, "symptoms_other": ""}, treatment_plan="Three a week")
        self.assertEqual(response.status_code, 200, response.data)
        self.assertEqual(response.data["pnp"]["symptoms"], {"pain": 9})
        self.assertEqual(response.data["pnp"]["affected_sites"], ["toes_feet", "fingers_hands"])
        self.assertEqual(self.patch(pnp={"symptoms": {}}).status_code, 400)
        self.assertEqual(self.patch(status="closed").status_code, 200)

    def test_type_change_checks_the_fields_of_the_old_type(self):
        self.assertEqual(self.patch(disease_type="uremic", pnp={"on_dialysis": True}).status_code, 200)
        self.assertIn("on_dialysis", self.patch(disease_type="cipn").data["pnp"])
        self.assertEqual(self.patch(disease_type="cipn", pnp={"on_dialysis": None}).status_code, 200)

    def test_extend_and_shorten_the_course(self):
        for days_ago in (6, 4, 2):
            add_session(self.case, days_ago)
        url = f"/api/cases/{self.case.pk}/"
        done = self.client_for(self.doctor_a).get(url).data
        self.assertEqual(done["remaining_sessions_count"], 0)
        self.assertEqual(done["pnp"]["actual_end_date"], str(timezone.localdate() - timedelta(days=2)))
        self.assertIn("total_sessions_planned", self.patch(total_sessions_planned=2).data)
        extended = self.patch(total_sessions_planned=5).data
        self.assertEqual((extended["remaining_sessions_count"], extended["pnp"]["actual_end_date"]), (2, None))
        self.assertEqual(extended["pnp"]["expected_end_date"], "2027-01-11")

    def test_the_diagnosis_is_for_good(self):
        self.assertIn("diagnosis_type", self.patch(diagnosis_type="migraine", disease_type="").data)
        response = self.client_for(self.doctor_a).patch(
            f"/api/cases/{self.case_1.pk}/", {"diagnosis_type": "pnp", "disease_type": "cipn"}, format="json")
        self.assertIn("diagnosis_type", response.data)

    def test_case_list_has_a_fixed_number_of_queries(self):
        client = self.client_for(self.engineer)
        with self.assertNumQueries(2):
            client.get("/api/cases/")
        for i in range(3):
            case = Case.objects.create(
                patient=make_user(f"more_{i}", "patient"), diagnosis_type="pnp", disease_type="cipn", total_sessions_planned=4)
            PnpDetails.objects.create(case=case, **PNP | {"start_date": date(2027, 1, 2)})
        with self.assertNumQueries(2):
            client.get("/api/cases/")


class OldAppTests(PnpWorldMixin, TestCase):
    """App versions up to 0.1.20 send no X-Axon-Diagnoses and would show a PNP
    case as migraine."""

    def old(self, user):
        return self.client_for(user, app=None)

    def test_the_patient_is_asked_to_update(self):
        response = self.old(self.patient_4).get("/api/cases/")
        self.assertEqual(response.status_code, 426)
        self.assertEqual(next(iter(response.data.values())), UPDATE_MESSAGE_PATIENT)  # what the app shows
        response = self.old(self.patient_4).post(
            "/api/sessions/", {"case": self.case.pk, "stimulation_current": "5", "session_date": timezone.now()})
        self.assertEqual(response.status_code, 426)
        self.assertFalse(self.case.sessions.exists())

    def test_a_patient_with_an_older_closed_pnp_case_sees_the_active_one(self):
        Case.objects.filter(pk=self.case.pk).update(status="closed")
        Case.objects.create(patient=self.patient_4, diagnosis_type="migraine")
        self.assertEqual(self.old(self.patient_4).get("/api/cases/").status_code, 200)

    def test_staff_see_the_case_with_a_request_to_update(self):
        cases = {c["id"]: c for c in results(self.old(self.doctor_a).get("/api/cases/"))}
        pnp = cases[self.case.pk]
        self.assertEqual(pnp["patient_name"], f"patient_4 — {UPDATE_MESSAGE_STAFF}")
        self.assertEqual(pnp["treatment_plan"], UPDATE_MESSAGE_STAFF)
        self.assertEqual(cases[self.case_1.pk]["patient_name"], "patient_1")
        for fields in ({"treatment_plan": UPDATE_MESSAGE_STAFF}, {"status": "closed"}):
            response = self.old(self.doctor_a).patch(f"/api/cases/{self.case.pk}/", fields)
            self.assertEqual(response.status_code, 426)
        self.case.refresh_from_db()
        self.assertEqual((self.case.treatment_plan, self.case.status), ("", "in_treatment"))

    def test_the_other_cases_work_as_before(self):
        self.assertEqual(self.old(self.patient_1).get("/api/cases/").status_code, 200)
        response = self.old(self.patient_1).post(
            "/api/sessions/", {"case": self.case_1.pk, "stimulation_current": "5", "session_date": timezone.now()})
        self.assertEqual(response.status_code, 201, response.data)
        self.assertEqual(
            self.old(self.doctor_a).patch(f"/api/cases/{self.case_1.pk}/", {"treatment_plan": "x"}).status_code, 200)

    def test_devices_for_a_new_case(self):
        def serials(client):
            return {d["serial_number"] for d in results(client.get("/api/devices/?available=true"))}
        self.assertEqual(serials(self.old(self.doctor_a)), {"SN-FREE"})
        self.assertEqual(serials(self.client_for(self.doctor_a)), {"SN-FREE", "HT-2"})
        # The engineer's list of all devices is complete in every version
        everything = results(self.old(self.engineer).get("/api/devices/"))
        self.assertEqual(len(everything), Device.objects.count())


class SessionTests(PnpWorldMixin, TestCase):
    def post(self, **fields):
        return self.client_for(self.patient_4).post(
            "/api/sessions/", {"case": self.case.pk, "duration_minutes": 30, "session_date": timezone.now(), **fields}, format="json")

    def check_in(self, session, ratings, user=None):
        return self.client_for(user or self.patient_4).post(
            "/api/pnp/check-ins/", {"session": session, "ratings": ratings}, format="json")

    def test_duration_is_required_and_at_most_an_hour(self):
        for minutes in (None, 0, 61, -5):
            self.assertIn("duration_minutes", self.post(duration_minutes=minutes).data, minutes)
        self.assertIn("stimulation_current", self.post(stimulation_current="1.5").data)
        response = self.post(duration_minutes=60)
        self.assertEqual((response.status_code, response.data["duration_minutes"]), (201, 60))
        self.assertEqual(response.data["device"], self.hitop_device.pk)

    def test_one_a_day_and_yesterday_only(self):
        Case.objects.filter(pk=self.case.pk).update(created_at=timezone.now() - timedelta(days=5))
        today = timezone.localdate()
        self.assertEqual(self.post().status_code, 201)
        self.assertEqual(self.post().status_code, 400)
        self.assertEqual(self.post(for_date=str(today - timedelta(days=2))).status_code, 400)
        late = self.post(for_date=str(today - timedelta(days=1)))
        self.assertEqual((late.status_code, late.data["logged_late"]), (201, True))

    def test_no_daily_question(self):
        Case.objects.filter(pk=self.case.pk).update(created_at=timezone.now() - timedelta(days=5))
        self.case.refresh_from_db()
        self.assertFalse(ask_about_yesterday(self.case))

    def test_no_session_after_the_planned_ones(self):
        for days_ago in (6, 4, 2):
            add_session(self.case, days_ago)
        self.assertIn("case", self.post().data)
        Case.objects.filter(pk=self.case.pk).update(total_sessions_planned=4)
        self.assertEqual(self.post().status_code, 201)

    def test_no_attacks_and_no_reminder_to_log_them(self):
        client = self.client_for(self.patient_4)
        attack = client.post("/api/attack-events/", {
            "case": self.case.pk, "occurred_at": timezone.now(), "duration_seconds": 60, "took_medication": False})
        self.assertEqual(attack.status_code, 400)
        self.assertIn("case", attack.data)
        self.assertEqual(
            client.post("/api/attack-log-confirmations/", {"case": self.case.pk, "had_unlogged": False}).status_code, 400)
        User.objects.update(date_joined=timezone.now() - timedelta(days=30))
        for user in (self.patient_1, self.patient_4):
            user.device_tokens.create(token=f"t-{user.pk}", platform="android")
        self.assertEqual(list(patients_due_for_reminder()), [self.patient_1])

    def test_check_in(self):
        session = self.post().data["id"]
        for ratings in ({}, {"pain": 0}, {"pain": 11}, {"numbness": 3}, "x"):  # numbness: not a symptom of the case
            self.assertEqual(self.check_in(session, ratings).status_code, 400, ratings)
        response = self.check_in(session, {"pain": 5, "burning": 3, "other": 2})
        self.assertEqual(response.status_code, 201, response.data)
        self.assertEqual(self.check_in(session, {"pain": 1}).status_code, 400)  # once
        for user, count in ((self.patient_4, 1), (self.doctor_a, 1), (self.engineer, 1), (self.doctor_b, 0), (self.patient_1, 0)):
            found = results(self.client_for(user).get(f"/api/pnp/check-ins/?case={self.case.pk}"))
            self.assertEqual(len(found), count, user)
        stored = results(self.client_for(self.doctor_a).get("/api/pnp/check-ins/"))[0]
        self.assertEqual(stored["ratings"], {"burning": 3, "pain": 5, "other": 2})

    def test_check_in_only_for_an_own_pnp_session_of_today(self):
        old = add_session(self.case, 2)
        self.assertIn("session", self.check_in(old.pk, {"pain": 5}).data)
        today = add_session(self.case, 0)
        self.assertIn("session", self.check_in(today.pk, {"pain": 5}, self.patient_1).data)
        self.assertEqual(self.check_in(today.pk, {"pain": 5}, self.doctor_a).status_code, 403)
        migraine = add_session(self.case_1, 0)
        self.assertIn("session", self.check_in(migraine.pk, {"pain": 5}, self.patient_1).data)
        url = f"/api/pnp/check-ins/{SymptomCheckIn.objects.create(session=today, ratings={'pain': 2}).pk}/"
        for method in ("patch", "delete"):
            self.assertEqual(getattr(self.client_for(self.patient_4), method)(url).status_code, 405)


class DeviceTypeTests(PnpWorldMixin, TestCase):
    def test_existing_types_treat_epilepsy_and_migraine(self):
        self.assertEqual(DeviceType.objects.create(name="Old").treats, ["migraine", "epilepsy"])
        self.assertEqual(self.device_free.treats, ["migraine", "epilepsy"])  # a device without a type

    def test_the_manager_edits_it(self):
        url = f"/api/device-types/{self.hitop.pk}/"
        self.assertEqual(self.client_for(self.engineer).patch(url, {"treats": ["epilepsy"]}, format="json").status_code, 403)
        manager = self.client_for(self.manager)
        for wrong in ([], ["flu"], ["pnp", "pnp"], "pnp"):
            self.assertIn("treats", manager.patch(url, {"treats": wrong}, format="json").data)
        self.assertEqual(manager.patch(url, {"description": "x"}, format="json").data["treats"], ["pnp"])
        self.assertEqual(manager.patch(url, {"treats": ["pnp", "migraine"]}, format="json").status_code, 200)

    def test_a_type_that_changes_keeps_its_cases(self):
        DeviceType.objects.filter(pk=self.hitop.pk).update(treats=["migraine"])
        doctor = self.client_for(self.doctor_a)
        url = f"/api/cases/{self.case.pk}/"
        same = {"treatment_plan": "x", "device": str(self.hitop_device.pk)}
        self.assertEqual(doctor.patch(url, same, format="json").status_code, 200)
        self.assertIn("device", doctor.patch(url, {"device": str(self.hitop_free.pk)}, format="json").data)


class ReportTests(PnpWorldMixin, TestCase):
    @classmethod
    def setUpTestData(cls):
        super().setUpTestData()
        Case.objects.filter(pk=cls.case.pk).update(created_at=timezone.now() - timedelta(days=9))
        add_session(cls.case, 6, 28, {"pain": 7, "burning": 6, "other": 4})
        add_session(cls.case, 3, 31)  # skipped the check-in
        add_session(cls.case, 1, 30, {"pain": 3, "burning": 7})

    def test_before_and_latest(self):
        history = SymptomHistory(self.case, list(self.case.sessions.order_by("session_date")))
        today = timezone.localdate()
        self.assertEqual(history.before_and_latest(), [
            ("Burning", 6, 7, 1, today - timedelta(days=1)),
            ("Pain", 8, 3, -5, today - timedelta(days=1)),
            ("تشنج ليلي", 4, 4, 0, today - timedelta(days=6)),
        ])
        self.assertEqual([signed(c) for c in (1, -5, 0, None)], ["+1", "−5", "0", ""])

    def test_sections(self):
        text = str(case_sections(self.case))
        for expected in ("Diabetic neuropathy", "Toes and feet, Fingers and hands", "Pain: 8", "3 of 3 (100%)",
                         "Course completed", "2027-01-06"):
            self.assertIn(expected, text)
        self.assertNotIn("ttack", text)

    def test_workbook(self):
        response = self.client_for(self.doctor_a).get(f"/api/cases/{self.case.pk}/export.xlsx")
        self.assertEqual(response.status_code, 200)
        wb = load_workbook(io.BytesIO(response.content))
        self.assertEqual(wb.sheetnames, ["Patient & Case", "Sessions", "Symptom Ratings", "Before & Latest", "Visits"])
        sessions = list(wb["Sessions"].iter_rows(min_row=2, values_only=True))
        self.assertEqual([(s[3], s[4]) for s in sessions], [(28, "Yes"), (31, "Skipped"), (30, "Yes")])
        ratings = list(wb["Symptom Ratings"].iter_rows(values_only=True))
        self.assertEqual(ratings[0][2:], ("Burning", "Pain", "تشنج ليلي"))
        self.assertEqual([r[3] for r in ratings[1:]], [8, 7, None, 3])
        self.assertEqual(list(wb["Before & Latest"].iter_rows(min_row=3, max_row=3, values_only=True))[0][:4], ("Pain", 8, 3, -5))

    def test_range_limits_the_sessions(self):
        day = timezone.localdate() - timedelta(days=3)
        response = self.client_for(self.engineer).get(f"/api/cases/{self.case.pk}/export.xlsx?from={day}&to={day}")
        wb = load_workbook(io.BytesIO(response.content))
        self.assertEqual(wb["Sessions"].max_row, 2)
        self.assertIsNone(wb["Before & Latest"]["C3"].value)

    def test_pdf(self):
        response = self.client_for(self.engineer).get(f"/api/cases/{self.case.pk}/export.pdf")
        self.assertEqual(response.status_code, 200)
        self.assertTrue(response.content.startswith(b"%PDF"))
        # Every symptom, no session yet, no device
        PnpDetails.objects.filter(case=self.case).update(symptoms={s: 5 for s in rules.Symptom.values})
        self.case.sessions.all().delete()
        Case.objects.filter(pk=self.case.pk).update(device=None, doctor=None)
        self.assertTrue(build_case_pdf_bytes(Case.objects.get(pk=self.case.pk)).startswith(b"%PDF"))


class AdminTests(PnpWorldMixin, TestCase):
    def setUp(self):
        self.client.force_login(self.no_role)

    def form(self, url):
        """The values of the change form, as the browser would send them."""
        response = self.client.get(url)
        self.assertEqual(response.status_code, 200)
        data = {}
        forms = [response.context["adminform"].form]
        for inline in response.context["inline_admin_formsets"]:
            forms += [inline.formset.management_form, *inline.formset.forms]
        for form in forms:
            for field in form:
                value = field.value()
                if isinstance(field.field, MultipleChoiceField) and not value:
                    continue  # no box ticked: not sent
                if field.name in ("symptoms", "ratings") and isinstance(value, dict):
                    data.update({f"{field.html_name}-{code}": v for code, v in value.items()})
                elif hasattr(field.field.widget, "widgets") and value is not None:
                    for i, part in enumerate(field.field.widget.decompress(value)):
                        data[f"{field.html_name}_{i}"] = part or ""
                else:
                    data[field.html_name] = "" if value is None else value
        return response, data

    def test_edit_a_pnp_case(self):
        url = reverse("admin:cases_case_change", args=[self.case.pk])
        add_session(self.case, 1)
        response, data = self.form(url)
        self.assertNotContains(response, "Seizure types")
        self.assertNotContains(response, "Attacks:")
        self.assertContains(response, "Symptoms before treatment")
        prefix = "pnp_details-0-symptoms"
        response = self.client.post(url, data | {f"{prefix}-pain": "10", f"{prefix}-other": "", "pnp_details-0-symptoms_other": ""})
        self.assertEqual(response.status_code, 302, getattr(response, "context", None) and response.context["errors"])
        self.details.refresh_from_db()
        self.assertEqual(self.details.symptoms, {"burning": 6, "pain": 10})
        response = self.client.post(url, data | {f"{prefix}-pain": "", f"{prefix}-burning": "", f"{prefix}-other": ""})
        self.assertContains(response, "Select at least one symptom.")

    def test_add_a_case_of_each_diagnosis(self):
        url = reverse("admin:cases_case_add")
        response, data = self.form(url)
        patient = make_user("patient_6", "patient")
        common = data | {"patient": patient.pk, "doctor": self.doctor_a.pk, "status": "in_treatment"}
        pnp = {
            "diagnosis_type": "pnp", "disease_type": "cipn", "total_sessions_planned": 10, "device": str(self.hitop_free.pk),
            "pnp_details-0-affected_sites": ["legs"], "pnp_details-0-symptoms-pain": "4",
            "pnp_details-0-sessions_per_week": "3", "pnp_details-0-start_date": "2027-01-02",
        }
        response = self.client.post(url, common | {"diagnosis_type": "pnp", "disease_type": "cipn", "total_sessions_planned": 10})
        self.assertContains(response, "Fill in the peripheral neuropathy details")
        response = self.client.post(url, common | pnp | {"diagnosis_type": "migraine", "disease_type": "", "device": ""})
        self.assertContains(response, "leave these fields empty")
        response = self.client.post(url, common | pnp | {"device": str(self.device_free.pk)})
        self.assertContains(response, "is not for Peripheral Neuropathy")
        response = self.client.post(url, common | pnp)
        self.assertEqual(response.status_code, 302, getattr(response, "context", None) and response.context["errors"])
        case = Case.objects.get(patient=patient)
        self.assertEqual(case.pnp_details.symptoms, {"pain": 4})
        case.delete()
        response = self.client.post(url, common | {"diagnosis_type": "migraine"})
        self.assertEqual(response.status_code, 302)
        self.assertFalse(PnpDetails.objects.filter(case__patient=patient).exists())

    def test_filters_sessions_and_ratings(self):
        session = add_session(self.case, 1, ratings={"pain": 3})
        cases = reverse("admin:cases_case_changelist")
        for query, count in (("diagnosis_type__exact=pnp", 1), ("neuropathy=diabetic", 1), ("neuropathy=cipn", 0)):
            self.assertEqual(self.client.get(f"{cases}?{query}").context["cl"].result_count, count, query)
        url = reverse("admin:treatments_treatmentsession_change", args=[session.pk])
        response, data = self.form(url)
        self.assertContains(response, "Severity after the session")
        self.assertEqual(self.client.post(url, data | {"symptom_check_in-0-ratings-pain": "2"}).status_code, 302)
        self.assertEqual(SymptomCheckIn.objects.get().ratings, {"pain": 2})
        self.assertContains(self.client.post(url, data | {"duration_minutes": "90"}), "60")
        self.assertContains(self.client.get(reverse("admin:pnp_symptomcheckin_changelist")), "Pain 2")
        other = self.client.get(reverse("admin:treatments_treatmentsession_change", args=[self.session_1.pk]))
        self.assertNotContains(other, "Severity after the session")

    def test_device_type_form(self):
        url = reverse("admin:devices_devicetype_change", args=[self.hitop.pk])
        _, data = self.form(url)
        self.assertEqual(data["treats"], ["pnp"])
        data["setup_schema"] = "{}"
        self.assertEqual(self.client.post(url, data | {"treats": ["pnp", "epilepsy"]}).status_code, 302)
        self.hitop.refresh_from_db()
        self.assertEqual(self.hitop.treats, ["pnp", "epilepsy"])

    def test_index_and_exports(self):
        self.assertEqual(self.client.get(reverse("admin:index")).status_code, 200)
        self.assertEqual(dashboard_stats()["active_cases"], 4)
        response = self.client.post(reverse("admin:cases_case_changelist"), {
            "action": "export_case_excel", "_selected_action": [self.case.pk]})
        self.assertEqual(response.status_code, 200)
        self.assertIn("Symptom Ratings", load_workbook(io.BytesIO(response.content)).sheetnames)


class DeleteAccountTests(PnpWorldMixin, TestCase):
    def test_everything_of_the_patient_goes(self):
        add_session(self.case, 1, ratings={"pain": 3})
        self.patient_4.delete()
        self.assertFalse(PnpDetails.objects.exists() or SymptomCheckIn.objects.exists())


class OtherDiagnosesTests(CareWorldMixin, TestCase):
    def test_their_case_has_a_null_pnp(self):
        data = results(self.client_for(self.doctor_a).get("/api/cases/"))[0]
        self.assertIsNone(data["pnp"])
