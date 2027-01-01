import math
import random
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
from .fir import CaseFir
from .models import AttackEvent, AttackLogConfirmation, Case, CaseVisit, SeizureType
from .pdf_export import (
    attack_legend, axis_ticks, build_case_pdf_bytes, curve_legend_height, directed, is_longer_than_a_month, is_rtl,
    leading_blanks, line_crosses, month_height, month_weeks, split_for_rows, three_day_averages, three_day_blocks,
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
        self.assertEqual(monthly[0], ["Oct 2026", 3, 1, "4449.06", "1.5", "12345.67", "3 h", "7.0", "87.5%"])
        self.assertEqual(monthly[1], ["Nov 2026", 1, 1, "—", "—", "—", "1 h", "4.0", "87.5%"])
        self.assertEqual(grids[1][1][0][0], "2026-09-26 – 10-02")

    def test_attacks_by_seizure_type(self):
        make_epilepsy(self.case_1, "generalized_tc", "typical_absence")
        for hh, code in ((8, "typical_absence"), (9, "typical_absence"), (10, "generalized_tc"), (11, "myoclonic_tc")):
            log_attack(self.case_1, aware(2026, 10, 12, hh), code)
        with mock.patch.object(pdf_export._Report, "type_list", autospec=True) as type_list:
            _, grids = self.report(self.case_1, *self.range())
        _, types, counts, total = type_list.call_args.args
        self.assertEqual([t.label for t in types], [
            "Generalized tonic clonic seizure", "Typical absence seizure", "Type not set",
        ])
        self.assertEqual((counts, total), ([1, 2, 3], 6))
        headers, monthly = grids[0]
        self.assertEqual(headers[2:6], ["Attacks", "Red", "Yellow", "Type not set"])
        self.assertEqual(monthly[0][:6], ["Oct 2026", 3, 5, 1, 2, 2])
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
        self.assertEqual(len(cells), 31 + 30)
        self.assertEqual(cells[date(2026, 10, 4)], ([], [], False))
        self.assertEqual(cells[date(2026, 10, 5)], ([Decimal("1.50")], [], True))
        self.assertEqual(cells[date(2026, 10, 6)], ([], [("White", 1)], True))
        self.assertEqual(cells[date(2026, 10, 7)], ([], [("Red", 1), ("Yellow", 2), ("White", 2)], True))
        self.assertEqual(cells[date(2026, 11, 3)], ([None], [], True))
        self.assertEqual(cells[date(2026, 11, 11)], ([], [], False))

    def test_fir_under_every_month(self):
        def lines(before, *dates):
            Case.objects.filter(pk=self.case_1.pk).update(
                monthly_episode_count=before, created_at=aware(2026, 10, 5), status="closed",
            )
            self.case_1.refresh_from_db()
            found, current = [], None

            def spy_cell(pdf, width, height=None, text="", *args, **kwargs):
                if height == pdf_export._FIR_HEIGHT and text:
                    if text == "FIR: ":
                        found.append("")
                    found[-1] += text
                return real(pdf, width, height, text, *args, **kwargs)

            real = pdf_export._Report.cell
            with mock.patch.object(pdf_export._Report, "cell", spy_cell):
                build_case_pdf_bytes(self.case_1, *dates)
            return found

        # Closed case, registered on 5 October, last activity on 4 November
        self.assertEqual(
            lines(5, date(2026, 11, 1), date(2026, 11, 30)),
            ["FIR: Not enough data yet   (before: 5 / month  ·  this month: 1 in 4 days)"],
        )
        log_attack(self.case_1, aware(2026, 11, 8, 12))
        self.assertEqual(lines(5, date(2026, 10, 1), date(2026, 11, 30)), [
            "FIR: 77.8% (partial month)   (before: 5 / month  ·  this month: 1 in 27 days = 1.1 per 30 days)",
            "FIR: −50.0% (partial month)   (before: 5 / month  ·  this month: 2 in 8 days = 7.5 per 30 days)",
        ])
        self.assertIn("1 (whole month) in 27 days", lines(5, date(2026, 10, 20), date(2026, 10, 31))[0])
        self.assertEqual(lines(None, date(2026, 10, 1), date(2026, 10, 31)),
                         ["FIR: —   Before-treatment attack count not set"])

    def test_two_short_months_share_the_first_page(self):
        months, _ = self.calendar(self.case_1, date(2026, 11, 5), date(2026, 12, 10))
        self.assertEqual(months[0][0], months[1][0])

    def test_days_are_baghdad_days(self):
        # 23:30 on 31 October in Baghdad is still 31 October, 00:30 is the 1st
        for month, day, hour in ((10, 31, 23), (11, 1, 0)):
            AttackEvent.objects.create(
                case=self.case_1, occurred_at=aware(2026, month, day, hour, 30), duration_seconds=60,
                took_medication=False,
            )
        _, cells = self.calendar(self.case_1, date(2026, 10, 1), date(2026, 11, 30))
        self.assertEqual(cells[date(2026, 10, 31)][1], [("Red", 1)])
        self.assertEqual(cells[date(2026, 11, 1)][1], [("Red", 1)])

    def test_weeks_start_on_saturday(self):
        self.assertEqual(leading_blanks(date(2026, 8, 1)), 0)  # a Saturday
        self.assertEqual(leading_blanks(date(2026, 5, 1)), 6)  # a Friday
        self.assertEqual([month_weeks(date(2026, m, 1)) for m in (2, 5, 8)], [4 + 1, 6, 5])

    def test_two_months_always_fit_on_a_page(self):
        starts = [date(2020 + i // 12, i % 12 + 1, 1) for i in range(12 * 28)]
        make_epilepsy(self.case_1, "generalized_tc", "typical_absence")  # a taller legend than for migraine
        legend = attack_legend(AttackTypes(self.case_1), [])
        tallest = max(month_height(a, legend) + month_height(b, legend) for a, b in zip(starts, starts[1:]))
        # After the first page: 23 mm of page header
        self.assertLessEqual(23 + tallest + pdf_export._MONTH_GAP, 297 - 18)
        # First page: 33 mm with the section title, 31 mm (six lines) of legend
        self.assertLessEqual(33 + max(month_height(start, legend) for start in starts) + 31, 297 - 18)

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
            AttackTypes(self.case_1), date(2026, 10, 5), date(2026, 11, 10), CaseFir(self.case_1),
        )
        self.assertEqual((pdf.fill_color, pdf.draw_color, pdf.line_width), before)

    def test_all_types_on_a_day_with_the_longest_names(self):
        longest = sorted(SeizureType, key=lambda t: len(t.label))[-4:]
        make_epilepsy(self.case_1, *longest)
        for code in (*longest, "myoclonic_tc", None):
            log_attack(self.case_1, aware(2026, 10, 7, 12), code)
        months, cells = self.calendar(self.case_1, date(2026, 10, 5), date(2026, 11, 10))
        self.assertEqual(len(cells[date(2026, 10, 7)][1]), 5)
        self.assertEqual(len(months), 2)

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
        # One or two months on the first page, two on every other one
        self.assertIn(len({page for page, _ in months}), (9, 10))


class CasePdfCurrentCurveTests(ExportFixtureMixin, APITestCase):
    def setUp(self):
        self.case_1.sessions.all().delete()

    def sessions(self, *day_currents):
        for day, current in day_currents:
            TreatmentSession.objects.create(
                case=self.case_1, device=self.device_1, session_date=aware(day.year, day.month, day.day, 23, 30),
                stimulation_current=current,
            )

    def curves(self, first, last):
        """Every curve that is drawn: [(values, labels, caption)], the yearly
        one first. Fails if one is on another page than its month. Their attacks
        are in self.counts ([[(color, number)] per point]) and self.legends."""
        drawn, month_page = [], []
        self.counts, self.legends = [], []
        real_curve, real_month = pdf_export._Report.current_curve, pdf_export._Report.month

        def spy_month(pdf, *args):
            month_page.append(pdf.page_no())
            real_month(pdf, *args)
            month_page.pop()

        def spy_curve(pdf, values, labels, caption, height, counts, legend):
            page = pdf.page_no()
            self.assertEqual(month_page or [page], [page])
            drawn.append((values, labels, caption))
            self.assertEqual(len(counts), len(values))
            self.counts.append([[(t.color_name, n) for t, n in by_type] for by_type in counts])
            self.legends.append([(t.color_name, label) for t, label in legend])
            top = pdf.get_y()
            real_curve(pdf, values, labels, caption, height, counts, legend)
            self.assertEqual(
                (pdf.page_no(), round(pdf.get_y() - top, 3)), (page, round(height + curve_legend_height(legend), 3)),
            )

        with mock.patch.object(pdf_export._Report, "month", spy_month), \
                mock.patch.object(pdf_export._Report, "current_curve", spy_curve):
            self.assertTrue(build_case_pdf_bytes(self.case_1, first, last).startswith(b"%PDF-"))
        return drawn

    def test_three_day_blocks(self):
        for start, end in ((date(2026, 2, 1), 28), (date(2028, 2, 1), 29), (date(2026, 4, 1), 30), (date(2026, 10, 1), 31)):
            self.assertEqual(
                [(a.day, b.day) for a, b in three_day_blocks(start)],
                [(1, 3), (4, 6), (7, 9), (10, 12), (13, 15), (16, 18), (19, 21), (22, 24), (25, 27), (28, end)],
            )

    def test_monthly_curve(self):
        october = [(date(2026, 10, d), c) for d, c in (
            (1, "100"), (3, "200.5"), (4, None), (7, "300"), (27, "10"), (28, "400"), (31, "500"))]
        self.sessions(*october, (date(2026, 11, 1), "900"))
        curves = self.curves(date(2026, 10, 1), date(2026, 10, 31))
        self.assertEqual(len(curves), 1)  # one month: no yearly curve
        values, labels, caption = curves[0]
        self.assertEqual(values, [150.25, None, 300, None, None, None, None, None, 10, 450])
        self.assertEqual((labels[0], labels[-1]), ("1–3 Oct", "28–31 Oct"))
        self.assertIn("Each point = average current over 3 days", caption)

    def test_a_day_counts_once_with_its_latest_current(self):
        class Session:
            def __init__(self, current):
                self.stimulation_current = current

        day = date(2026, 10, 1)
        by_day = {day: [Session(100), Session(200), Session(None)], day + timedelta(days=1): [Session(400)]}
        self.assertEqual(three_day_averages(day, by_day), [300] + [None] * 9)

    def test_yearly_curve(self):
        self.sessions((date(2026, 8, 5), "100"), (date(2026, 8, 6), "300"), (date(2026, 10, 5), "50"), (date(2026, 10, 6), None))
        (values, labels, caption), *months = self.curves(date(2026, 8, 1), date(2026, 10, 31))
        self.assertEqual((values, labels), ([200, None, 50], ["Aug 2026", "Sep 2026", "Oct 2026"]))
        self.assertIn("Each point = monthly average", caption)
        self.assertEqual(len(months), 3)

    def test_yearly_curve_shows_the_latest_12_months_and_says_so(self):
        self.sessions(*((date(2025 + i // 12, i % 12 + 1, 10), 100 + i) for i in range(18)))
        with mock.patch.object(pdf_export._Report, "note", autospec=True, side_effect=pdf_export._Report.note) as note:
            values, labels, _ = self.curves(date(2025, 1, 1), date(2026, 6, 30))[0]
        self.assertEqual(values, [float(100 + i) for i in range(6, 18)])
        self.assertEqual((labels[0], labels[-1]), ("Jul 2025", "Jun 2026"))
        self.assertIn("The report covers 18 calendar months; the latest 12 are shown", [c.args[1] for c in note.call_args_list])
        with mock.patch.object(pdf_export._Report, "note", autospec=True, side_effect=pdf_export._Report.note) as note:
            self.assertEqual(len(self.curves(date(2025, 7, 1), date(2026, 6, 30))[0][0]), 12)
        self.assertFalse(any("are shown" in c.args[1] for c in note.call_args_list))

    def test_no_yearly_curve_for_a_month_or_less_or_without_any_current_and_attack(self):
        for first, last, longer in (
            (date(2026, 10, 1), date(2026, 10, 31), False), (date(2026, 10, 15), date(2026, 11, 14), False),
            (date(2026, 10, 15), date(2026, 11, 15), True), (date(2026, 1, 31), date(2026, 2, 27), False),
            (date(2026, 12, 5), date(2027, 1, 4), False), (date(2026, 12, 5), date(2027, 1, 5), True),
        ):
            self.assertEqual(is_longer_than_a_month(first, last), longer, (first, last))
        self.sessions((date(2026, 10, 20), None))
        (values, *_), *months = self.curves(date(2026, 10, 1), date(2026, 12, 31))  # attacks only
        self.assertEqual((values, len(months)), ([None] * 3, 3))
        self.assertEqual(self.counts[0], [[("Red", 1)], [("Red", 1)], []])
        self.case_1.attack_events.all().delete()
        curves = self.curves(date(2026, 10, 1), date(2026, 12, 31))
        self.assertEqual([values for values, *_ in curves], [[None] * 10] * 3)  # the months only, all empty

    def test_axis(self):
        self.assertEqual(axis_ticks(1161, 3009, steps=6), [1000, 1500, 2000, 2500, 3000, 3500])
        for steps in (3, 6):
            for low, high in ((0.01, 0.01), (1.5, 1.5), (0.5, 12345.67), (999, 1001), (99999999, 99999999.99), (870, 1066)):
                ticks = axis_ticks(low, high, steps)
                self.assertTrue(0 <= ticks[0] <= low and high <= ticks[-1] * (1 + 1e-9), (low, high, ticks))
                self.assertTrue(3 <= len(ticks) <= steps + 3, (low, high, ticks))
        # 999 and 1001 stay close to each other on the page
        ticks = axis_ticks(999, 1001)
        self.assertGreater(ticks[-1] - ticks[0], 50)

    def test_no_values_at_the_points(self):
        """The axis shows the current; only numbers of attacks are at the points."""
        red = AttackTypes(self.case_1).other
        _, texts, _ = self.draw([1012.5, 1013.5, 1017.0], [[], [(red, 3)], []])
        on_plot = [t for t, _, _ in texts if t and "µA" not in t]
        self.assertEqual(on_plot, ["3"])

    def test_attacks_by_type_at_the_points(self):
        make_epilepsy(self.case_1, "generalized_tc", "typical_absence")
        self.case_1.attack_events.all().delete()
        self.sessions((date(2026, 10, 1), "100"), (date(2026, 10, 31), "200"))
        for day, hour, code in (
            (1, 0, "typical_absence"), (3, 23, "generalized_tc"), (3, 23, "typical_absence"),
            (4, 0, None), (6, 12, "myoclonic_tc"),  # no session on 4 - 6 October; the second type was removed
            (31, 23, "generalized_tc"),
        ):
            log_attack(self.case_1, aware(2026, 10, day, hour, 30), code)
        log_attack(self.case_1, aware(2026, 11, 1, 0, 10), "typical_absence")
        yearly, october, november = self.curves(date(2026, 10, 1), date(2026, 11, 30))
        self.assertEqual(self.counts[0], [[("Red", 2), ("Yellow", 2), ("White", 2)], [("Yellow", 1)]])
        self.assertEqual(self.counts[1], [
            [("Red", 1), ("Yellow", 2)], [("White", 2)], *[[]] * 7, [("Red", 1)],
        ])
        self.assertEqual(october[0][:2], [100, None])
        self.assertEqual(self.counts[2], [[("Yellow", 1)], *[[]] * 9])
        self.assertEqual(self.legends, [[
            ("Red", "Generalized tonic clonic seizure"), ("Yellow", "Typical absence seizure"),
            ("White", "Type not set"),
        ]] * 3)

    def test_migraine_attacks_have_one_color(self):
        self.sessions((date(2026, 10, 6), "100"))
        self.curves(date(2026, 10, 1), date(2026, 10, 31))
        self.assertEqual(self.counts[0], [[], [("Red", 1)], *[[]] * 8])
        self.assertEqual(self.legends[0], [("Red", "Attacks")])

    def draw(self, values, counts, height=pdf_export._YEAR_CURVE_HEIGHT):
        """One curve: (markers [(x, y, by_type)], texts [(text, style, box)],
        bottom of the plot)."""
        pdf = pdf_export._Report("t", "g")
        pdf.add_page()
        before = (pdf.fill_color, pdf.draw_color, pdf.line_width)
        bottom = pdf.get_y() + height - pdf_export._CURVE_LABELS
        with mock.patch.object(pdf, "fitted_text", wraps=pdf.fitted_text) as text, \
                mock.patch.object(pdf, "attacks_marker", wraps=pdf.attacks_marker) as marker:
            pdf.current_curve(
                values, [""] * len(values), "", height, counts, attack_legend(AttackTypes(self.case_1), []),
            )
        self.assertEqual((pdf.fill_color, pdf.draw_color, pdf.line_width), before)
        markers = [(c.args[0], c.args[1], c.args[3]) for c in marker.call_args_list if c.args[2] == pdf_export._ATTACKS_RADIUS]
        texts = []
        for call in text.call_args_list:
            x, y, width, text_height, content, _, *style = call.args
            texts.append((content, "".join(style), (x, y, x + width, y + text_height)))
        return markers, texts, bottom

    def test_attacks_without_current_are_on_the_axis(self):
        make_epilepsy(self.case_1, "generalized_tc")
        red = AttackTypes(self.case_1).assigned[0]
        for values in ([100.0, None, 300.0], [None, None, None]):
            markers, texts, bottom = self.draw(values, [[], [(red, 12)], []])
            self.assertEqual(len(markers), 1)
            self.assertAlmostEqual(markers[0][1] + pdf_export._ATTACKS_RADIUS, bottom)
            (number, _, box), = [t for t in texts if t[1] == "B"]
            self.assertEqual(number, "12")
            self.assertLess(box[3], markers[0][1] - pdf_export._ATTACKS_RADIUS)
            for content, style, other in texts:
                if content == "No stimulation current recorded":
                    self.assertLess(other[3], box[1])

    def test_numbers_never_overlap(self):
        make_epilepsy(self.case_1, "generalized_tc", "typical_absence", "focal_impaired", "myoclonic_tc")
        types = AttackTypes(self.case_1)
        everything = [*types.assigned, types.other]
        rng = random.Random(1)
        cases = [([1.0, 12345.67] * 6, 60), ([12345.67, 1.0] * 5, pdf_export._MONTH_CURVE_HEIGHT)]
        for points, height in ((12, 60), (10, pdf_export._MONTH_CURVE_HEIGHT)) * 6:
            cases.append(([rng.choice((rng.uniform(1, 9999), 5000.0)) for _ in range(points)], height))
        for values, height in cases:
            counts = [[(t, rng.choice((1, 3, 40, 250))) for t in rng.sample(everything, rng.randint(1, 5))] for _ in values]
            markers, texts, bottom = self.draw(values, counts, height)
            centers = [m[:2] for m in markers]
            numbers = [(t, box) for t, style, box in texts if style == "B"]
            self.assertEqual([t for t, _ in numbers], [str(sum(n for _, n in c)) for c in counts])
            boxes = [box for _, box in numbers]
            for i, box in enumerate(boxes):
                for line in zip(centers, centers[1:]):
                    self.assertFalse(line_crosses(*line, box, margin=0), (values, i))
            for i, a in enumerate(boxes):
                self.assertLessEqual(a[3], bottom)
                for b in boxes[i + 1:]:
                    self.assertFalse(a[0] < b[2] and b[0] < a[2] and a[1] < b[3] and b[1] < a[3], (values, a, b))
                for x, y in centers:
                    near = (min(max(x, a[0]), a[2]), min(max(y, a[1]), a[3]))
                    self.assertGreater(math.dist(near, (x, y)), pdf_export._ATTACKS_RADIUS)

    def test_line_crosses(self):
        box = (10, 10, 20, 20)
        for a, b, crosses in (
            ((0, 15), (30, 15), True), ((0, 0), (30, 30), True), ((12, 12), (13, 13), True),
            ((0, 5), (30, 5), False), ((0, 15), (9, 15), False), ((0, 19), (11, 31), False), ((15, 0), (15, 9), False),
        ):
            self.assertEqual(line_crosses(a, b, box, margin=0), crosses, (a, b))

    def test_legend_fits_with_the_longest_names(self):
        make_epilepsy(self.case_1, *sorted(SeizureType, key=lambda t: len(t.label))[-4:])
        log_attack(self.case_1, aware(2026, 10, 7), "myoclonic_tc")
        legend = attack_legend(AttackTypes(self.case_1), list(self.case_1.attack_events.all()))
        pdf = pdf_export._Report("t", "g")
        pdf.add_page()
        top = pdf.get_y()
        for on_axis, smallest in ((False, 5.75), (True, 5.25)):
            with mock.patch.object(pdf, "cell", wraps=pdf.cell) as cell, \
                    mock.patch.object(pdf, "set_xy", wraps=pdf.set_xy) as place:
                pdf._curve_legend(pdf.l_margin, top, legend, on_axis)
            self.assertEqual(len(cell.call_args_list), 6)
            for position, text in zip(place.call_args_list, cell.call_args_list):
                self.assertLessEqual(position.args[0] + text.args[0], pdf.w - pdf.r_margin + pdf.c_margin)
                self.assertLess(position.args[1], top + curve_legend_height(legend) - 1)
            self.assertEqual("on the axis" in cell.call_args.args[2], on_axis)
            self.assertGreaterEqual(pdf.font_size_pt, smallest)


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
