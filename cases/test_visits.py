import io
from datetime import date, timedelta

from django.contrib.admin.helpers import ACTION_CHECKBOX_NAME
from django.db import IntegrityError, transaction
from django.test import TestCase
from django.urls import reverse
from django.utils import timezone
from openpyxl import load_workbook
from rest_framework.test import APITestCase

from config.testing import CareWorldMixin, results

from .export import build_case_workbook, build_case_workbook_bytes
from .models import Case, CaseStatus, CaseVisit

URL = "/api/case-visits/"


def detail(visit):
    return f"{URL}{visit.pk}/"


def make_visit(case, user, day=None, **texts):
    extra = {"visit_date": day} if day else {}
    return CaseVisit.objects.create(case=case, created_by=user, **extra, **(texts or {"side_effects": "None"}))


class VisitNumberTests(CareWorldMixin, TestCase):
    def test_numbers_count_per_case(self):
        self.assertEqual([make_visit(self.case_1, self.doctor_a).visit_number for _ in range(3)], [1, 2, 3])
        self.assertEqual(make_visit(self.case_2, self.doctor_b).visit_number, 1)

    def test_deleted_number_is_never_reused(self):
        visits = [make_visit(self.case_1, self.doctor_a) for _ in range(3)]
        visits[2].delete()
        self.assertEqual(make_visit(self.case_1, self.doctor_a).visit_number, 4)
        CaseVisit.objects.filter(case=self.case_1).delete()
        self.assertEqual(make_visit(self.case_1, self.doctor_a).visit_number, 5)

    def test_saving_a_stale_case_does_not_reset_numbering(self):
        stale = Case.objects.get(pk=self.case_1.pk)
        make_visit(self.case_1, self.doctor_a)
        stale.treatment_plan = "New plan"
        stale.save()
        self.assertEqual(make_visit(self.case_1, self.doctor_a).visit_number, 2)

    def test_editing_keeps_the_number(self):
        visit = make_visit(self.case_1, self.doctor_a)
        visit.side_effects = "Nausea"
        visit.save()
        self.assertEqual(visit.visit_number, 1)
        self.assertEqual(make_visit(self.case_1, self.doctor_a).visit_number, 2)

    def test_number_is_unique_per_case(self):
        make_visit(self.case_1, self.doctor_a)
        with self.assertRaises(IntegrityError), transaction.atomic():
            CaseVisit.objects.create(case=self.case_1, visit_number=1, side_effects="x")

    def test_deletions(self):
        visit = make_visit(self.case_1, self.doctor_a)
        self.doctor_a.delete()
        visit.refresh_from_db()
        self.assertIsNone(visit.created_by)
        self.assertEqual(visit.created_by_name, "Deleted user")
        self.patient_1.delete()  # the patient's data goes with the account
        self.assertFalse(CaseVisit.objects.exists())


class VisitApiTests(CareWorldMixin, APITestCase):
    def setUp(self):
        self.today = timezone.localdate()

    def post(self, user, case=None, **data):
        body = {"case": (case or self.case_1).pk, **(data or {"new_symptoms": "Dizziness"})}
        return self.client_for(user).post(URL, body, format="json")

    # ---- create
    def test_doctor_creates_visit(self):
        response = self.post(
            self.doctor_a, current_medications=" Topiramate\n50 mg ", visit_number=40, created_by=self.doctor_b.pk
        )
        self.assertEqual(response.status_code, 201, response.data)
        self.assertEqual(response.data["visit_number"], 1)
        self.assertEqual(response.data["visit_date"], self.today.isoformat())
        self.assertEqual(response.data["current_medications"], "Topiramate\n50 mg")
        self.assertEqual(response.data["created_by"], self.doctor_a.pk)
        self.assertEqual(response.data["created_by_name"], "doctor_a")
        self.assertTrue(response.data["can_edit"])

    def test_each_text_field_alone_is_enough_and_one_is_required(self):
        for field in CaseVisit.TEXT_FIELDS:
            self.assertEqual(self.post(self.doctor_a, **{field: "x"}).status_code, 201, field)
        for empty in ({"visit_date": self.today.isoformat()}, {"side_effects": "  \n "}):
            self.assertEqual(self.post(self.doctor_a, **empty).status_code, 400)
        self.assertEqual(CaseVisit.objects.count(), 4)

    def test_visit_date_past_allowed_future_rejected(self):
        past = self.today - timedelta(days=90)
        self.assertEqual(self.post(self.doctor_a, side_effects="x", visit_date=past.isoformat()).status_code, 201)
        future = self.today + timedelta(days=1)
        response = self.post(self.doctor_a, side_effects="x", visit_date=future.isoformat())
        self.assertEqual(response.status_code, 400)
        self.assertIn("visit_date", response.data)

    def test_only_the_cases_doctor_creates(self):
        self.assertEqual(self.post(self.doctor_b).status_code, 400)
        self.assertEqual(self.post(self.doctor_a, case=self.orphan_case).status_code, 400)
        for user in (self.engineer, self.manager, self.patient_1, self.no_role):
            self.assertEqual(self.post(user).status_code, 403, user.username)
        self.assertEqual(self.post(None).status_code, 401)
        self.assertFalse(CaseVisit.objects.exists())

    def test_closed_case_still_accepts_visits(self):
        Case.objects.filter(pk=self.case_1.pk).update(status=CaseStatus.CLOSED)
        self.assertEqual(self.post(self.doctor_a).status_code, 201)

    # ---- edit
    def test_doctor_edits_own_visit(self):
        visit = make_visit(self.case_1, self.doctor_a, side_effects="Nausea")
        client = self.client_for(self.doctor_a)
        response = client.patch(
            detail(visit), {"side_effects": "", "new_symptoms": "Fatigue", "visit_date": "2026-01-05"}, format="json"
        )
        self.assertEqual(response.status_code, 200, response.data)
        visit.refresh_from_db()
        self.assertEqual((visit.side_effects, visit.new_symptoms), ("", "Fatigue"))
        self.assertEqual((visit.visit_date, visit.visit_number), (date(2026, 1, 5), 1))
        # Emptying the last filled text
        self.assertEqual(client.patch(detail(visit), {"new_symptoms": " "}, format="json").status_code, 400)

    def test_visit_cannot_move_to_another_case(self):
        visit = make_visit(self.case_1, self.doctor_a)
        other = Case.objects.create(patient=self.patient_4, doctor=self.doctor_a, diagnosis_type="migraine")
        response = self.client_for(self.doctor_a).patch(detail(visit), {"case": other.pk}, format="json")
        self.assertEqual(response.status_code, 400)

    def test_new_doctor_of_the_case_reads_but_does_not_edit_older_visits(self):
        visit = make_visit(self.case_1, self.doctor_a)
        Case.objects.filter(pk=self.case_1.pk).update(doctor=self.doctor_b)
        client = self.client_for(self.doctor_b)
        self.assertFalse(client.get(detail(visit)).data["can_edit"])
        self.assertEqual(client.patch(detail(visit), {"side_effects": "x"}, format="json").status_code, 403)
        # ... and the previous doctor no longer sees the case
        self.assertEqual(
            self.client_for(self.doctor_a).patch(detail(visit), {"side_effects": "x"}, format="json").status_code, 404
        )

    def test_others_cannot_edit_and_nobody_deletes(self):
        visit = make_visit(self.case_1, self.doctor_a)
        for user, code in (
            (self.doctor_b, 404), (self.engineer, 403), (self.manager, 403), (self.patient_1, 403), (self.no_role, 403),
        ):
            response = self.client_for(user).patch(detail(visit), {"side_effects": "x"}, format="json")
            self.assertEqual(response.status_code, code, user.username)
        for user in (self.doctor_a, self.manager, self.patient_1):
            self.assertIn(self.client_for(user).delete(detail(visit)).status_code, (403, 405), user.username)
        self.assertTrue(CaseVisit.objects.filter(pk=visit.pk, side_effects="None").exists())

    # ---- read
    def test_read_scope(self):
        mine, other = make_visit(self.case_1, self.doctor_a), make_visit(self.case_2, self.doctor_b)
        rows = results(self.client_for(self.doctor_a).get(URL))
        self.assertEqual([r["id"] for r in rows], [mine.pk])
        self.assertEqual(self.client_for(self.doctor_a).get(detail(other)).status_code, 404)
        for user in (self.engineer, self.manager):
            rows = results(self.client_for(user).get(URL))
            self.assertEqual({r["id"] for r in rows}, {mine.pk, other.pk})
            self.assertFalse(any(r["can_edit"] for r in rows))

    def test_patient_has_no_access(self):
        visit = make_visit(self.case_1, self.doctor_a)
        client = self.client_for(self.patient_1)
        for url in (URL, f"{URL}?case={self.case_1.pk}", detail(visit)):
            self.assertEqual(client.get(url).status_code, 403, url)
        self.assertNotIn("visit", str(client.get(f"/api/cases/{self.case_1.pk}/").data).lower())

    def test_latest_first_paginated_and_filters(self):
        days = [date(2026, 3, 1), date(2026, 5, 1), date(2026, 4, 1), date(2026, 5, 1)]
        for day in days:
            make_visit(self.case_1, self.doctor_a, day)
        make_visit(self.case_2, self.doctor_b, date(2026, 6, 1))
        client = self.client_for(self.engineer)

        def numbers(query):
            return [r["visit_number"] for r in results(client.get(f"{URL}?case={self.case_1.pk}{query}"))]

        self.assertEqual(numbers(""), [4, 2, 3, 1])
        self.assertEqual(numbers("&visit_number=3"), [3])
        self.assertEqual(numbers("&visit_number=9"), [])
        self.assertEqual(numbers("&date=2026-05-01"), [4, 2])
        self.assertEqual(numbers("&date=2026-05-02"), [])
        self.assertEqual(numbers("&date_from=2026-04-01&date_to=2026-05-01"), [4, 2, 3])
        page = client.get(f"{URL}?case={self.case_1.pk}&page_size=1").data
        self.assertEqual((page["count"], len(page["results"])), (4, 1))
        for bad in ("date=2026-13-01", "date_from=x", "visit_number=abc", "case=x"):
            self.assertEqual(client.get(f"{URL}?{bad}").status_code, 400, bad)


class VisitExportTests(CareWorldMixin, TestCase):
    def setUp(self):
        make_visit(self.case_1, self.doctor_a, date(2026, 5, 1), current_medications="=SUM(1)", new_symptoms="صداع")
        make_visit(self.case_1, self.doctor_a, date(2026, 3, 1), side_effects="a\x0bb")

    def test_visits_sheet(self):
        wb = load_workbook(io.BytesIO(build_case_workbook_bytes(self.case_1)))
        rows = list(wb["Visits"].iter_rows(values_only=True))
        self.assertEqual(rows[0], (
            "Visit number", "Visit date", "Doctor", "Current Medications", "New Symptoms",
            "Changes in Medical Condition", "Side Effects",
        ))
        self.assertEqual([(r[0], r[1].date(), r[2]) for r in rows[1:]],
                         [(2, date(2026, 3, 1), "doctor_a"), (1, date(2026, 5, 1), "doctor_a")])
        self.assertEqual(rows[1][3:], (None, None, None, "a b"))
        self.assertEqual(rows[2][3:5], ("=SUM(1)", "صداع"))
        self.assertEqual(wb["Visits"]["D3"].data_type, "s")  # text, not a formula

    def test_date_range_and_no_visits(self):
        ws = build_case_workbook(self.case_1, date(2026, 4, 1), date(2026, 5, 1))["Visits"]
        self.assertEqual([r[0] for r in ws.iter_rows(min_row=2, values_only=True)], [1])
        self.assertEqual(build_case_workbook(self.case_2)["Visits"].max_row, 1)


class VisitAdminTests(CareWorldMixin, TestCase):
    changelist = reverse("admin:cases_casevisit_changelist")
    add = reverse("admin:cases_casevisit_add")

    def setUp(self):
        self.client.force_login(self.no_role)  # superuser
        self.visit = make_visit(self.case_1, self.doctor_a, side_effects="Skin redness")

    def form(self, **changes):
        return {"case": self.case_1.pk, "visit_date": timezone.localdate().isoformat(), **changes}

    def test_list_filters_search_and_exports(self):
        for query in ("", f"?case__id__exact={self.case_1.pk}", f"?created_by__id__exact={self.doctor_a.pk}", "?q=redness"):
            self.assertContains(self.client.get(self.changelist + query), "1 case visit", msg_prefix=query)
        self.assertContains(self.client.get(self.changelist + "?q=nothing-like-this"), "0 case visits")
        for action in ("export_selected_csv", "export_selected_xlsx"):
            response = self.client.post(self.changelist, {"action": action, ACTION_CHECKBOX_NAME: [self.visit.pk]})
            self.assertEqual(response.status_code, 200)
            self.assertIn("attachment", response["Content-Disposition"])

    def test_add_validates_and_numbers(self):
        self.assertContains(self.client.post(self.add, self.form()), CaseVisit.EMPTY_MESSAGE)
        future = (timezone.localdate() + timedelta(days=1)).isoformat()
        self.assertContains(
            self.client.post(self.add, self.form(side_effects="x", visit_date=future)), CaseVisit.FUTURE_MESSAGE
        )
        self.assertEqual(self.client.post(self.add, self.form(side_effects="x")).status_code, 302)
        added = CaseVisit.objects.get(visit_number=2)
        self.assertEqual(added.created_by, self.no_role)

    def test_superuser_deletes_a_visit_and_a_case_with_visits(self):
        url = reverse("admin:cases_casevisit_delete", args=[self.visit.pk])
        self.assertEqual(self.client.post(url, {"post": "yes"}).status_code, 302)
        self.assertFalse(CaseVisit.objects.exists())
        make_visit(self.case_1, self.doctor_a)
        url = reverse("admin:cases_case_delete", args=[self.case_1.pk])
        self.assertEqual(self.client.post(url, {"post": "yes"}).status_code, 302)
        self.assertFalse(Case.objects.filter(pk=self.case_1.pk).exists())

    def test_counter_is_hidden_and_read_only(self):
        self.assertNotContains(self.client.get("/admin/"), "casevisitcounter")
        url = reverse("admin:cases_casevisitcounter_change", args=[self.case_1.visit_counter.pk])
        self.assertEqual(self.client.post(url, {"last_number": 0}).status_code, 403)
