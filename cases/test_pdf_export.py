import re
import time
from datetime import date, timedelta
from decimal import Decimal
from unittest import mock

from django.conf import settings
from django.utils import timezone
from rest_framework import status
from rest_framework.test import APITestCase

from chat.models import ChatMessage
from treatments.models import TreatmentSession

from . import pdf_export
from .attack_types import AttackTypes
from .models import AttackEvent, AttackLogConfirmation, Case, CaseVisit, SeizureType
from .pdf_export import (
    build_case_pdf_bytes, directed, is_rtl, leading_blanks, month_height, month_weeks, split_for_rows,
)
from .test_attack_types import colors
from .test_export import ExportFixtureMixin, aware, log_attack, make_epilepsy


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
        self.assertFalse(any("Seizure types" in label for label in details))

    def test_epilepsy_has_seizure_types_and_no_severity(self):
        Case.objects.filter(pk=self.orphan_case.pk).update(seizure_type_colors=colors(green="focal_impaired"))
        self.orphan_case.refresh_from_db()
        details, grids = self.report(self.orphan_case)
        self.assertEqual(
            details["Seizure types (most severe first)"], "Green: Focal with impaired consciousness",
        )
        self.assertNotIn("Average severity", details)
        self.assertFalse(any("severity" in h for h in grids[0][0]))
        self.assertEqual(details["Supervising Engineer"], "Not assigned")

    def test_summary_and_monthly_table(self):
        confirmation = AttackLogConfirmation.objects.create(case=self.case_1, had_unlogged=False)
        AttackLogConfirmation.objects.filter(pk=confirmation.pk).update(confirmed_at=aware(2026, 10, 20))
        details, grids = self.report(self.case_1, *self.range())
        self.assertEqual((details["Sessions"], details["Attacks"]), (4, 2))
        self.assertNotIn("ilder", f"{details}{grids}")
        self.assertEqual(details["Average attack duration"], "2 h (range 1 h – 3 h)")
        self.assertEqual(details["Average severity"], "5.5 / 10")
        self.assertEqual(details["With medication"], "1 (50%)")
        self.assertEqual(details["Current: last"], "12345.67 µA")
        self.assertEqual(details["Current: min / max"], "1.5 µA / 12345.67 µA")
        monthly_headers, monthly = grids[0]
        self.assertEqual(monthly_headers[1:4], ["Sessions", "Attacks", "Avg current (µA)"])  # migraine: no types
        self.assertEqual(monthly[0], ["Oct 2026", 3, 1, "4449.06", "1.5", "12345.67", "3 h", "7.0"])
        self.assertEqual(monthly[1], ["Nov 2026", 1, 1, "—", "—", "—", "1 h", "4.0"])
        self.assertEqual(grids[1][1][0][0], "2026-09-26 – 10-02")

    def test_attacks_by_seizure_type(self):
        make_epilepsy(self.case_1, "generalized_tc", "typical_absence")
        for hh, code in ((8, "typical_absence"), (9, "typical_absence"), (10, "generalized_tc"), (11, "myoclonic_tc")):
            log_attack(self.case_1, aware(2026, 10, 12, hh), code)
        with mock.patch.object(pdf_export._Report, "type_list", autospec=True) as type_list:
            _, grids = self.report(self.case_1, *self.range())
        _, types, counts, total = type_list.call_args.args
        self.assertEqual([t.label for t in types], [
            "Generalized tonic clonic seizure", "Typical absence seizure", "Unclassified", "Removed type",
        ])
        self.assertEqual((counts, total), ([1, 2, 2, 1], 6))
        headers, monthly = grids[0]
        self.assertEqual(headers[2:7], ["Attacks", "Red", "Yellow", "Unclassified", "Removed type"])
        self.assertEqual(monthly[0][:7], ["Oct 2026", 3, 5, 1, 2, 1, 1])
        self.report(self.case_1, *self.range())  # and with the real list

    def test_sessions_logged_late(self):
        last = self.case_1.sessions.order_by("session_date").first()
        self.case_1.sessions.filter(pk=last.pk).update(logged_late=True)
        details, _ = self.report(self.case_1, *self.range())
        self.assertRegex(details["Sessions"], r"^\d+ \(1 logged late: 2026-10-05\)$")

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

    def test_no_data(self):
        AttackEvent.objects.filter(case=self.case_1).delete()
        self.case_1.sessions.all().delete()
        details, _ = self.report(self.case_1)
        self.assertEqual((details["Attacks"], details["Current: last"]), (0, "—"))


class CasePdfCalendarTests(ExportFixtureMixin, APITestCase):
    def calendar(self, case, *dates):
        """What the calendar draws: ({(page, month title)}, {date: cell}).
        A cell is (current of each session, attack counts, in range)."""
        months, cells = [], {}
        real_month, real_cell = pdf_export._Report.month, pdf_export._Report.day_cell

        def spy_month(pdf, start, *args):
            page = pdf.page_no()
            months.append((page, start))
            real_month(pdf, start, *args)
            self.assertEqual(pdf.page_no(), page, f"{start} is split across pages")

        def spy_cell(pdf, x, y, width, day, sessions, counts, in_range):
            cells[months[-1][1].replace(day=day)] = (
                [s.stimulation_current for s in sessions], [(t.color_name, n) for t, n in counts], in_range,
            )
            real_cell(pdf, x, y, width, day, sessions, counts, in_range)

        with mock.patch.object(pdf_export._Report, "month", spy_month), \
                mock.patch.object(pdf_export._Report, "day_cell", spy_cell):
            self.assertTrue(build_case_pdf_bytes(case, *dates).startswith(b"%PDF-"))
        return months, cells

    def test_cells(self):
        make_epilepsy(self.case_1, "generalized_tc", "typical_absence")
        for code in ("typical_absence", None, "typical_absence", "generalized_tc", "myoclonic_tc"):
            log_attack(self.case_1, aware(2026, 10, 7), code)
        months, cells = self.calendar(self.case_1, date(2026, 10, 5), date(2026, 11, 10))
        self.assertEqual([start for _, start in months], [date(2026, 10, 1), date(2026, 11, 1)])
        self.assertEqual(months[0][0], months[1][0])  # two months on one page
        self.assertEqual(len(cells), 31 + 30)
        self.assertEqual(cells[date(2026, 10, 4)], ([], [], False))
        self.assertEqual(cells[date(2026, 10, 5)], ([Decimal("1.50")], [], True))
        self.assertEqual(cells[date(2026, 10, 6)], ([], [("Grey", 1)], True))
        self.assertEqual(cells[date(2026, 10, 7)], ([], [("Red", 1), ("Yellow", 2), ("Grey", 2)], True))
        self.assertEqual(cells[date(2026, 11, 3)], ([None], [], True))
        self.assertEqual(cells[date(2026, 11, 11)], ([], [], False))

    def test_days_are_baghdad_days(self):
        # 23:30 on 31 October in Baghdad is still 31 October, 00:30 is the 1st
        for month, day, hour in ((10, 31, 23), (11, 1, 0)):
            AttackEvent.objects.create(
                case=self.case_1, occurred_at=aware(2026, month, day, hour, 30), duration_seconds=60,
                took_medication=False,
            )
        _, cells = self.calendar(self.case_1, date(2026, 10, 1), date(2026, 11, 30))
        self.assertEqual(cells[date(2026, 10, 31)][1], [("Grey", 1)])
        self.assertEqual(cells[date(2026, 11, 1)][1], [("Grey", 1)])

    def test_weeks_start_on_saturday(self):
        self.assertEqual(leading_blanks(date(2026, 8, 1)), 0)  # a Saturday
        self.assertEqual(leading_blanks(date(2026, 5, 1)), 6)  # a Friday
        self.assertEqual([month_weeks(date(2026, m, 1)) for m in (2, 5, 8)], [4 + 1, 6, 5])

    def test_two_months_always_fit_on_a_page(self):
        starts = [date(2020 + i // 12, i % 12 + 1, 1) for i in range(12 * 28)]
        tallest = max(month_height(a) + month_height(b) for a, b in zip(starts, starts[1:]))
        # First page: 33 mm of page header and section title, 31 mm (six lines) of legend
        self.assertLessEqual(33 + tallest + 31 + pdf_export._MONTH_GAP, 297 - 18)

    def test_long_values_shrink_to_fit(self):
        pdf = pdf_export._Report("t", "g")
        pdf.add_page()
        pdf.fitted_text(20, 50, 5, 4, "12345678.90", 8)
        self.assertLess(pdf.font_size_pt, 8)
        self.assertLessEqual(pdf.get_string_width("12345678.90"), 5.001)
        pdf.fitted_text(20, 50, 24, 4, "12345.67", 8)
        self.assertEqual(pdf.font_size_pt, 8)

    def test_colors_do_not_leak_into_the_visits_tables(self):
        # fpdf2 tables paint their cells with the current fill color
        pdf = pdf_export._Report("t", "g")
        before = (pdf.fill_color, pdf.draw_color, pdf.line_width)
        pdf_export._calendar_section(
            pdf, list(self.case_1.sessions.all()), list(self.case_1.attack_events.all()),
            AttackTypes(self.case_1), date(2026, 10, 5), date(2026, 11, 10),
        )
        self.assertEqual((pdf.fill_color, pdf.draw_color, pdf.line_width), before)

    def test_legend_and_two_months_fit_with_the_longest_names(self):
        longest = sorted(SeizureType, key=lambda t: len(t.label))[-4:]
        make_epilepsy(self.case_1, *longest)
        for code in (*longest, "myoclonic_tc", None):
            log_attack(self.case_1, aware(2026, 10, 7, 12), code)
        months, cells = self.calendar(self.case_1, date(2026, 10, 5), date(2026, 11, 10))
        self.assertEqual(len(cells[date(2026, 10, 7)][1]), 5)
        self.assertEqual(months[0][0], months[1][0])

    def test_endpoint_with_18_months_of_daily_data(self):
        make_epilepsy(self.case_1, "generalized_tc", "typical_absence")
        first = date(2025, 5, 1)
        days = [first + timedelta(days=i) for i in range(549)]  # to 31 October 2026
        TreatmentSession.objects.bulk_create(
            TreatmentSession(
                case=self.case_1, device=self.device_1, session_date=aware(d.year, d.month, d.day),
                stimulation_current=Decimal("12345.67"),
            ) for d in days
        )
        AttackEvent.objects.bulk_create(
            AttackEvent(
                case=self.case_1, occurred_at=aware(d.year, d.month, d.day, 12), duration_seconds=seconds,
                seizure_type=code, took_medication=False,
            ) for d in days for seconds, code in ((60, "generalized_tc"), (60, "typical_absence"), (5, None))
        )
        client = self.client_for(self.doctor_a)
        started = time.perf_counter()
        response = client.get(pdf_url(self.case_1, f"?from={first}&to={days[-1]}"))
        elapsed = time.perf_counter() - started
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertTrue(response.content.startswith(b"%PDF-"))
        self.assertTrue(response.content.rstrip().endswith(b"%%EOF"))
        self.assertLess(elapsed, 20)  # about 2 s; the server's limit is 60 s
        self.assertLess(len(response.content), 1024 * 1024)
        months, _ = self.calendar(self.case_1, first, days[-1])
        self.assertEqual(len(months), 18)
        self.assertEqual(len({page for page, _ in months}), 9)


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
