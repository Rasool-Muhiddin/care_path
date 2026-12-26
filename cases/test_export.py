import io
from datetime import datetime, timedelta
from decimal import Decimal

from django.utils import timezone
from openpyxl import load_workbook
from rest_framework import status
from rest_framework.test import APITestCase

from accounts.models import UserRole
from chat.models import ChatMessage
from config.testing import CareWorldMixin, make_clinic, make_user
from devices.models import Clinic, DeviceType
from treatments.models import TreatmentSession

from .export import build_case_workbook, export_filename
from .models import AttackEvent, Case, CaseStatus, DiagnosisType


def export_url(case, query=""):
    return f"/api/cases/{case.pk}/export.xlsx{query}"


def aware(y, m, d, hh=10, mm=0):
    return timezone.make_aware(datetime(y, m, d, hh, mm))


class ExportFixtureMixin(CareWorldMixin):
    @classmethod
    def setUpTestData(cls):
        super().setUpTestData()
        cls.sup_engineer = make_user("sup_eng", UserRole.ENGINEER, first_name="Sara", last_name="Eng")
        clinic = make_clinic(
            "Baghdad Clinic", cls.sup_engineer,
            make_user("sup_eng_2", UserRole.ENGINEER, first_name="Omar", last_name="Second"),
        )
        dtype = DeviceType.objects.create(name="Type A")
        cls.device_1.clinic = clinic
        cls.device_1.device_type = dtype
        cls.device_1.save()
        cls.patient_1.first_name, cls.patient_1.last_name = "Ali", "Hassan"
        cls.patient_1.phone_number = "07700000000"
        cls.patient_1.save()
        Case.objects.filter(pk=cls.case_1.pk).update(
            created_at=aware(2026, 9, 1), monthly_episode_count=8, episode_duration_minutes=240,
            disease_type="with_aura", symptoms="Nausea", current_medications="Topiramate",
            total_sessions_planned=30, treatment_plan="Daily sessions",
        )
        cls.case_1.refresh_from_db()
        TreatmentSession.objects.filter(case=cls.case_1).delete()
        for day, current in ((5, "1.50"), (12, "1000.00"), (20, "12345.67"), (3, None)):
            month = 10 if day != 3 else 11
            TreatmentSession.objects.create(
                case=cls.case_1, device=cls.device_1, performed_by=cls.patient_1,
                session_date=aware(2026, month, day), duration_minutes=20,
                stimulation_current=Decimal(current) if current else None,
            )
        cls.attack_on_time = AttackEvent.objects.create(
            case=cls.case_1, occurred_at=aware(2026, 10, 6), duration_seconds=3 * 3600,
            severity=7, took_medication=True, is_milder=True, milder_note="=أخف من قبل",
        )
        late = AttackEvent.objects.create(
            case=cls.case_1, occurred_at=aware(2026, 11, 4), duration_seconds=3600,
            severity=4, took_medication=False,
        )
        AttackEvent.objects.filter(pk=late.pk).update(created_at=aware(2026, 11, 7))
        AttackEvent.objects.filter(pk=cls.attack_on_time.pk).update(created_at=aware(2026, 10, 6, 11))
        ChatMessage.objects.create(case=cls.case_1, sender=cls.patient_1, text="SECRET CHAT TEXT")


class CaseExportPermissionTests(ExportFixtureMixin, APITestCase):
    def test_doctor_exports_own_case(self):
        response = self.client_for(self.doctor_a).get(export_url(self.case_1))
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(
            response["Content-Type"],
            "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
        )
        today = timezone.localdate().isoformat()
        self.assertEqual(
            response["Content-Disposition"], f'attachment; filename="axon_patient_1_{today}.xlsx"'
        )
        load_workbook(io.BytesIO(response.content))  # a valid workbook

    def test_doctor_cannot_export_another_doctors_case(self):
        response = self.client_for(self.doctor_b).get(export_url(self.case_1))
        self.assertEqual(response.status_code, status.HTTP_404_NOT_FOUND)

    def test_engineer_exports_any_case(self):
        for case in (self.case_1, self.case_2, self.orphan_case):
            response = self.client_for(self.engineer).get(export_url(case))
            self.assertEqual(response.status_code, status.HTTP_200_OK, case.pk)

    def test_patient_and_anonymous_cannot_export(self):
        self.assertEqual(
            self.client_for(self.patient_1).get(export_url(self.case_1)).status_code,
            status.HTTP_403_FORBIDDEN,
        )
        self.assertEqual(self.client_for().get(export_url(self.case_1)).status_code, status.HTTP_401_UNAUTHORIZED)

    def test_role_less_superuser_cannot_export_via_api(self):
        response = self.client_for(self.no_role).get(export_url(self.case_1))
        self.assertEqual(response.status_code, status.HTTP_403_FORBIDDEN)

    def test_bad_dates(self):
        client = self.client_for(self.doctor_a)
        for query in ("?from=2026-13-01", "?to=abc", "?from=2026-11-02&to=2026-11-01"):
            self.assertEqual(client.get(export_url(self.case_1, query)).status_code, 400, query)

    def test_unknown_case(self):
        self.assertEqual(self.client_for(self.engineer).get("/api/cases/999999/export.xlsx").status_code, 404)


class CaseExportContentTests(ExportFixtureMixin, APITestCase):
    def workbook(self, query=""):
        response = self.client_for(self.engineer).get(export_url(self.case_1, query))
        self.assertEqual(response.status_code, 200)
        return load_workbook(io.BytesIO(response.content))

    @staticmethod
    def column(ws, title):
        headers = [c.value for c in ws[1]]
        idx = headers.index(title)
        return [row[idx] for row in ws.iter_rows(min_row=2, values_only=True)]

    def test_sheets_and_headers(self):
        wb = self.workbook()
        self.assertEqual(
            wb.sheetnames,
            ["Patient & Case", "Sessions", "Attacks", "Daily Summary", "Visits", "Comparison"],
        )
        self.assertEqual(
            [c.value for c in wb["Sessions"][1]],
            ["Date", "Time", "Duration (min)", "Stimulation current (µA)"],
        )
        self.assertEqual(
            [c.value for c in wb["Attacks"][1]],
            ["Date & time", "Category", "Approximate time", "Duration (min)", "Duration (h:mm:ss)",
             "Severity (1–10)", "Medication taken", "Logged late (>24 h)", "Logged at",
             "Milder than usual", "Patient note"],
        )
        for name in ("Sessions", "Attacks", "Daily Summary"):
            self.assertEqual(wb[name].freeze_panes, "A2")
            self.assertTrue(wb[name]["A1"].font.bold)

    def test_unit_is_microamps_in_the_file(self):
        wb = self.workbook()
        self.assertEqual(wb["Sessions"]["D1"].value, "Stimulation current (\u00b5A)")
        headers = [c.value for c in wb["Comparison"][2]]
        self.assertIn("Avg current (\u00b5A)", headers)
        for ws in wb.worksheets:
            for row in ws.iter_rows(values_only=True):
                self.assertFalse(any(isinstance(v, str) and "(mA)" in v for v in row))

    def test_patient_and_case_details(self):
        ws = self.workbook()["Patient & Case"]
        values = {row[0]: row[1] for row in ws.iter_rows(values_only=True) if row[0]}
        self.assertEqual(values["Patient name"], "Ali Hassan")
        self.assertEqual(values["Username"], "patient_1")
        self.assertEqual(values["Phone"], "07700000000")
        self.assertEqual(values["Doctor"], "doctor_a")
        self.assertEqual(values["Supervising engineers"], "Sara Eng, Omar Second")
        self.assertEqual(values["Clinic"], "Baghdad Clinic")
        self.assertEqual(values["Device serial number"], "SN-1")
        self.assertEqual(values["Device type"], "Type A")
        self.assertEqual(values["Migraine type"], "Migraine with Aura")
        self.assertEqual(values["Required sessions (planned)"], 30)
        self.assertEqual(values["Recorded sessions"], 4)
        self.assertEqual(values["Status"], "In Treatment")
        self.assertEqual(values["Treatment plan"], "Daily sessions")
        before = [row for row in ws.iter_rows(values_only=True) if row[0] == "Average attacks / month"][0]
        self.assertEqual(before[1], 8)

    def test_age_and_gender(self):
        def details():
            ws = self.workbook()["Patient & Case"]
            return {row[0]: row[1] for row in ws.iter_rows(values_only=True) if row[0]}

        values = details()
        self.assertEqual((values["Age"], values["Gender"]), ("—", "—"))
        Case.objects.filter(pk=self.case_1.pk).update(age=0, gender="female")
        values = details()
        self.assertEqual((values["Age"], values["Gender"]), (0, "Female"))

    def test_epilepsy_seizure_type_labels(self):
        Case.objects.filter(pk=self.orphan_case.pk).update(seizure_types=["focal_impaired", "generalized_tc"])
        self.orphan_case.refresh_from_db()
        ws = build_case_workbook(self.orphan_case)["Patient & Case"]
        values = {row[0]: row[1] for row in ws.iter_rows(values_only=True) if row[0]}
        self.assertEqual(
            values["Seizure types"],
            "Focal with impaired consciousness\nGeneralized tonic clonic seizure",
        )
        # No severity column for epilepsy
        self.assertNotIn("Severity (1–10)", [c.value for c in build_case_workbook(self.orphan_case)["Attacks"][1]])

    def test_sessions_rows_with_large_currents(self):
        ws = self.workbook()["Sessions"]
        self.assertEqual(self.column(ws, "Stimulation current (µA)"), [1.5, 1000.0, 12345.67, None])
        self.assertEqual(ws["D2"].number_format, "0.00")
        self.assertEqual(ws["A2"].number_format, "yyyy-mm-dd")
        self.assertEqual(self.column(ws, "Duration (min)"), [20, 20, 20, 20])

    def test_attack_rows_and_late_flag(self):
        ws = self.workbook()["Attacks"]
        self.assertEqual(self.column(ws, "Logged late (>24 h)"), ["No", "Yes"])
        self.assertEqual(self.column(ws, "Medication taken"), ["Yes", "No"])
        self.assertEqual(self.column(ws, "Severity (1–10)"), [7, 4])
        self.assertEqual(self.column(ws, "Duration (min)"), [180, 60])

    def test_milder_answer_and_note(self):
        AttackEvent.objects.create(
            case=self.case_1, occurred_at=aware(2026, 11, 5), duration_seconds=60,
            severity=4, took_medication=False, is_milder=False,
        )
        AttackEvent.objects.create(
            case=self.case_1, occurred_at=aware(2026, 11, 6), duration_seconds=9,
            severity=1, took_medication=False, is_milder=True,
        )
        ws = self.workbook()["Attacks"]
        self.assertEqual(self.column(ws, "Category"), ["Milder", "Normal", "Normal", "Short"])
        self.assertEqual([ws[f"B{r}"].fill.fgColor.rgb[-6:] for r in (2, 3, 5)], ["F97316", "C62828", "FDD835"])
        self.assertEqual(self.column(ws, "Milder than usual"), ["Yes", "—", "No", "Yes"])
        self.assertEqual(self.column(ws, "Patient note"), ["=أخف من قبل", None, None, None])
        self.assertEqual(ws["K2"].data_type, "s")  # typed text, never a formula
        self.assertEqual((ws["I2"].number_format, ws["A2"].number_format), ("yyyy-mm-dd hh:mm",) * 2)
        self.assertEqual((ws["D2"].number_format, ws["E2"].number_format, ws["F2"].number_format), ("0.00", "[h]:mm:ss", "0"))

    def test_date_range_filters_sessions_and_attacks(self):
        wb = self.workbook("?from=2026-11-01&to=2026-11-30")
        self.assertEqual(len(self.column(wb["Sessions"], "Date")), 1)
        self.assertEqual(len(self.column(wb["Attacks"], "Date & time")), 1)

    def daily_rows(self, query=""):
        ws = self.workbook(query)["Daily Summary"]
        return [(r[0].date().isoformat(), *r[1:]) for r in ws.iter_rows(min_row=2, values_only=True)]

    def test_daily_summary(self):
        # Same day as the 12 Oct session: one attack at 00:30 Baghdad time (still
        # the 11th in UTC) and one logged days later
        for hh, mm, seconds in ((0, 30, 5), (23, 30, 600)):
            AttackEvent.objects.create(
                case=self.case_1, occurred_at=aware(2026, 10, 12, hh, mm), duration_seconds=seconds,
                severity=5, took_medication=False,
            )
        self.assertEqual(self.daily_rows(), [
            ("2026-10-05", "Yes", 1.5, 0, 0, 0, 0),
            ("2026-10-06", "No", None, 1, 0, 1, 0),
            ("2026-10-12", "Yes", 1000, 2, 1, 0, 1),
            ("2026-10-20", "Yes", 12345.67, 0, 0, 0, 0),
            ("2026-11-03", "Yes", None, 0, 0, 0, 0),
            ("2026-11-04", "No", None, 1, 1, 0, 0),  # logged on the 7th
        ])
        ws = self.workbook()["Daily Summary"]
        self.assertEqual(
            [c.value for c in ws[1]],
            ["Date", "Session", "Stimulation current (µA)", "Number of attacks", "Normal", "Milder", "Short"],
        )
        self.assertEqual(
            (ws["A2"].number_format, ws["C2"].number_format, ws["D2"].number_format),
            ("yyyy-mm-dd", "0.00", "0"),
        )
        self.assertEqual(ws.auto_filter.ref, "A1:G7")

    def test_daily_summary_respects_the_date_range(self):
        self.assertEqual(self.daily_rows("?from=2026-10-06&to=2026-10-12"), [
            ("2026-10-06", "No", None, 1, 0, 1, 0),
            ("2026-10-12", "Yes", 1000, 0, 0, 0, 0),
        ])
        self.assertEqual(self.daily_rows("?from=2026-12-01&to=2026-12-02"), [])

    def test_comparison_tables_and_charts(self):
        ws = self.workbook("?from=2026-10-01&to=2026-11-30")["Comparison"]
        rows = list(ws.iter_rows(values_only=True))
        monthly_title = next(i for i, r in enumerate(rows) if r[0] == "Monthly")
        october = rows[monthly_title + 2]
        self.assertEqual(october[0].date().isoformat(), "2026-10-01")
        self.assertEqual(october[2:7], (3, 1, 0, 1, 0))  # sessions, attacks, normal, milder, short
        self.assertAlmostEqual(october[7], (1.5 + 1000 + 12345.67) / 3, places=2)
        self.assertEqual(october[8:10], (1.5, 12345.67))
        self.assertEqual(october[10], 180)  # average attack duration (min)
        self.assertEqual(october[11], 7)
        november = rows[monthly_title + 3]
        self.assertEqual(november[2:7], (1, 1, 1, 0, 0))
        self.assertIsNone(november[7])  # no current recorded
        # Weekly table: weeks start on Saturday
        first_week = rows[2]
        self.assertEqual(first_week[0].weekday(), 5)
        self.assertEqual(len(ws._charts), 2)
        # The charts plot sessions / attacks / the categories and avg / min / max current
        refs = [[str(s.val.numRef.f) for s in chart.series] for chart in ws._charts]
        columns = [[ref.split("$")[1] for ref in chart] for chart in refs]
        self.assertEqual(columns, [["C", "D", "E", "F", "G"], ["H", "I", "J"]])

    def test_no_chat_messages_in_export(self):
        wb = self.workbook()
        for ws in wb.worksheets:
            for row in ws.iter_rows(values_only=True):
                self.assertNotIn("SECRET CHAT TEXT", [str(v) for v in row])

    def test_closed_case_and_empty_case(self):
        Case.objects.filter(pk=self.case_2.pk).update(status=CaseStatus.CLOSED)
        TreatmentSession.objects.filter(case=self.case_2).delete()
        self.case_2.refresh_from_db()
        wb = build_case_workbook(self.case_2)
        self.assertEqual(wb["Sessions"].max_row, 1)


class ExportFilenameTests(APITestCase):
    def test_ascii_only(self):
        from datetime import date

        user = make_user("علي.x y", UserRole.PATIENT)
        case = Case.objects.create(patient=user, diagnosis_type=DiagnosisType.MIGRAINE)
        self.assertEqual(export_filename(case, date(2026, 12, 17)), "axon_x_y_2026-12-17.xlsx")
        arabic = make_user("مريض", UserRole.PATIENT)
        case2 = Case.objects.create(patient=arabic, diagnosis_type=DiagnosisType.MIGRAINE)
        self.assertEqual(export_filename(case2, date(2026, 12, 17)), f"axon_case{case2.pk}_2026-12-17.xlsx")
