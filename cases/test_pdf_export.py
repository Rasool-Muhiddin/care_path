import re
from unittest import mock

from django.conf import settings
from django.utils import timezone
from rest_framework import status
from rest_framework.test import APITestCase

from chat.models import ChatMessage

from . import pdf_export
from .models import AttackEvent, AttackLogConfirmation, Case, CaseVisit
from .pdf_export import build_case_pdf_bytes, directed, is_rtl, split_for_rows
from .test_export import ExportFixtureMixin, aware


def pdf_url(case, query=""):
    return f"/api/cases/{case.pk}/export.pdf{query}"


class CasePdfPermissionTests(ExportFixtureMixin, APITestCase):
    def assert_pdf(self, response):
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(response["Content-Type"], "application/pdf")
        self.assertTrue(response.content.startswith(b"%PDF-"))
        self.assertTrue(response.content.rstrip().endswith(b"%%EOF"))
        self.assertRegex(response.content, rb"/Type /Page\b")
        self.assertIn(b"/FontFile2", response.content)  # the font is embedded

    def test_doctor_exports_own_case_only(self):
        response = self.client_for(self.doctor_a).get(pdf_url(self.case_1))
        self.assert_pdf(response)
        self.assertEqual(
            response["Content-Disposition"],
            f'attachment; filename="axon_patient_1_{timezone.localdate().isoformat()}.pdf"',
        )
        self.assertEqual(self.client_for(self.doctor_b).get(pdf_url(self.case_1)).status_code, 404)

    def test_engineer_exports_any_case(self):
        # orphan_case: epilepsy, no doctor, device, sessions, attacks or visits
        for case in (self.case_1, self.case_2, self.orphan_case):
            self.assert_pdf(self.client_for(self.engineer).get(pdf_url(case)))

    def test_patient_role_less_and_anonymous_cannot_export(self):
        for user in (self.patient_1, self.no_role):
            self.assertEqual(self.client_for(user).get(pdf_url(self.case_1)).status_code, 403)
        self.assertEqual(self.client_for().get(pdf_url(self.case_1)).status_code, 401)

    def test_bad_dates_and_unknown_case(self):
        client = self.client_for(self.doctor_a)
        for query in ("?from=2026-13-01", "?from=2026-11-02&to=2026-11-01"):
            self.assertEqual(client.get(pdf_url(self.case_1, query)).status_code, 400, query)
        self.assertEqual(client.get("/api/cases/999999/export.pdf").status_code, 404)


class CasePdfContentTests(ExportFixtureMixin, APITestCase):
    @classmethod
    def setUpTestData(cls):
        super().setUpTestData()
        for month, text in ((10, "دوخة خفيفة"), (11, "none")):
            CaseVisit.objects.create(
                case=cls.case_1, created_by=cls.doctor_a, visit_date=aware(2026, month, 8).date(), new_symptoms=text,
            )

    def report(self, case, *dates):
        """The tables written to the PDF: ({label: value}, [(headers, rows)])."""
        details, grids = {}, []
        real_details, real_grid = pdf_export._Report.details, pdf_export._Report.grid

        def spy_details(pdf, rows):
            details.update(rows)
            return real_details(pdf, rows)

        def spy_grid(pdf, headers, rows, *args, **kwargs):
            grids.append((headers, rows))
            return real_grid(pdf, headers, rows, *args, **kwargs)

        with mock.patch.object(pdf_export._Report, "details", spy_details), \
                mock.patch.object(pdf_export._Report, "grid", spy_grid):
            self.assertTrue(build_case_pdf_bytes(case, *dates).startswith(b"%PDF-"))
        return details, grids

    def range(self):
        return aware(2026, 10, 1).date(), aware(2026, 11, 30).date()

    def test_details(self):
        details, _ = self.report(self.case_1)
        self.assertEqual(details["Name"], "Ali Hassan")
        self.assertEqual(details["Phone"], "07700000000")
        self.assertEqual(details["Migraine type"], "Migraine with Aura")
        self.assertEqual(details["Average attacks / month"].split(" (")[1], "before treatment: 8)")
        self.assertEqual(details["Supervising Engineers"], "Sara Eng, Omar Second")
        self.assertEqual(details["Sessions completed"], "4 of 30 (26 remaining)")
        self.assertEqual(details["Clinic"], "Baghdad Clinic")
        self.assertEqual(details["Project Manager"], pdf_export.PROJECT_MANAGER_NAME)
        self.assertNotIn("Seizure types", details)

    def test_epilepsy_has_seizure_types_and_no_severity(self):
        Case.objects.filter(pk=self.orphan_case.pk).update(seizure_types=["focal_impaired"])
        self.orphan_case.refresh_from_db()
        details, grids = self.report(self.orphan_case)
        self.assertEqual(details["Seizure types"], "• Focal with impaired consciousness")
        self.assertNotIn("Average severity", details)
        self.assertFalse(any("severity" in h for h in grids[0][0]))
        self.assertEqual(details["Supervising Engineer"], "Not assigned")

    def test_summary_and_monthly_table(self):
        confirmation = AttackLogConfirmation.objects.create(case=self.case_1, had_unlogged=False)
        AttackLogConfirmation.objects.filter(pk=confirmation.pk).update(confirmed_at=aware(2026, 10, 20))
        details, grids = self.report(self.case_1, *self.range())
        self.assertEqual((details["Sessions"], details["Attacks"]), (4, 2))
        self.assertEqual(details["Normal attacks"], "1 (50%); 1 logged without the milder question")
        self.assertEqual(details["Milder attacks (≥ 10 s)"], "1 (50%)")
        self.assertEqual(details["Short attacks (< 10 s)"], "0 (0%)")
        self.assertEqual(details["Average attack duration"], "2 h (range 1 h – 3 h)")
        self.assertEqual(details["Average severity"], "5.5 / 10")
        self.assertEqual(details["With medication"], "1 (50%)")
        self.assertEqual(details["Current: last"], "12345.67 µA")
        self.assertEqual(details["Current: min / max"], "1.5 µA / 12345.67 µA")
        monthly_headers, monthly = grids[0]
        self.assertEqual(monthly_headers[2:6], ["Attacks", "Normal", "Milder", "Short"])
        self.assertEqual(monthly[0], ["Oct 2026", 3, 1, 0, 1, 0, "4449.06", "1.5", "12345.67", "3 h", "7.0"])
        self.assertEqual(monthly[1], ["Nov 2026", 1, 1, 1, 0, 0, "—", "—", "—", "1 h", "4.0"])
        self.assertEqual(grids[1][1][0][0], "2026-09-26 – 10-02")

    def test_confirmed_days(self):
        first, last = self.range()
        confirmation = AttackLogConfirmation.objects.create(case=self.case_1, had_unlogged=False)
        AttackLogConfirmation.objects.filter(pk=confirmation.pk).update(confirmed_at=aware(2026, 10, 5))
        with mock.patch.object(timezone, "localdate", side_effect=self.localdate_on(aware(2026, 11, 1))):
            # 28 Sep - 4 Oct are covered, 1 - 4 Oct inside the range; 31 past days
            self.assertEqual(pdf_export._confirmed_days(self.case_1, first, last), (4, 31))

    @staticmethod
    def localdate_on(now):
        real = timezone.localdate
        return lambda value=None: real(value or now)

    def test_visits_latest_in_full_then_all_newest_first(self):
        details, grids = self.report(self.case_1)
        self.assertEqual((details["Visit number"], details["New Symptoms"]), (2, "none"))
        self.assertEqual([row[0] for row in grids[-1][1]], [2, 1])
        # A date range limits the visits too
        details, grids = self.report(self.case_1, aware(2026, 10, 1).date(), aware(2026, 10, 31).date())
        self.assertEqual(details["New Symptoms"], "دوخة خفيفة")
        self.assertEqual([row[0] for row in grids[-1][1]], [1])

    def test_no_chat_messages(self):
        ChatMessage.objects.create(case=self.case_1, sender=self.patient_1, text="SECRET CHAT TEXT")
        details, grids = self.report(self.case_1)
        self.assertNotIn("SECRET CHAT TEXT", f"{details}{grids}")

    def test_very_long_and_odd_texts(self):
        Case.objects.filter(pk=self.case_1.pk).update(
            symptoms="صداع شديد مع غثيان. " * 400, treatment_plan="W" * 3000,
            initial_evaluation="line\n" * 200 + "\x0b\u202e\U0001f600",
        )
        self.case_1.refresh_from_db()
        CaseVisit.objects.create(
            case=self.case_1, created_by=self.doctor_a, side_effects="W" * 2500, new_symptoms="x\n" * 150,
        )
        self.assertTrue(build_case_pdf_bytes(self.case_1).startswith(b"%PDF-"))

    def test_milder_attack_only_data_does_not_need_sessions(self):
        AttackEvent.objects.filter(case=self.case_1).delete()
        self.case_1.sessions.all().delete()
        details, _ = self.report(self.case_1)
        self.assertEqual((details["Normal attacks"], details["Current: last"]), ("0", "—"))


class PdfTextTests(APITestCase):
    def test_direction(self):
        self.assertTrue(is_rtl("علي حسن"))
        self.assertTrue(is_rtl("Topiramate 50 mg مرتين يومياً عند الحاجة"))
        self.assertFalse(is_rtl("Mustafa Kareem, Omar سارة"))
        self.assertFalse(is_rtl("12.5 — "))
        self.assertEqual(directed("ok.\nنعم."), "\u200eok.\u200e\n\u200fنعم.\u200f")

    def test_split_keeps_every_word(self):
        text = " ".join(f"word{i}" for i in range(2000))
        pieces = split_for_rows(text, 40)
        self.assertGreater(len(pieces), 1)
        self.assertEqual(" ".join(pieces).split(), text.split())
        self.assertEqual("".join(split_for_rows("x" * 5000, 40)), "x" * 5000)
        self.assertEqual(split_for_rows("", 40), [""])

    def test_project_manager_matches_the_app(self):
        dart = (settings.BASE_DIR / "lib/core/settings/project_credits.dart").read_text(encoding="utf-8")
        name = re.search(r"projectManagerName = '([^']+)'", dart).group(1)
        self.assertEqual(name, pdf_export.PROJECT_MANAGER_NAME)
