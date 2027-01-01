import json
from datetime import date, timedelta
from pathlib import Path

from django.test import SimpleTestCase
from django.utils import timezone
from rest_framework.test import APITestCase

from config.testing import CareWorldMixin

from .fir import CaseFir, fir_percent, month_fir
from .models import AttackEvent, Case

SHARED = json.loads((Path(__file__).parent / "testdata/fir.json").read_text(encoding="utf-8"))


class MonthFirTests(SimpleTestCase):
    """test/fir_test.dart checks the app against the same file."""

    def test_shared_cases(self):
        day = date.fromisoformat
        for c in SHARED["cases"]:
            with self.subTest(c["name"]):
                fir = month_fir(
                    c["before"], [day(d) for d, n in c["attacks"] for _ in range(n)], day(c["month"]),
                    day(c["first"]), day(c["last"]), c["ongoing"],
                )
                self.assertEqual(
                    fir and {k: getattr(fir, k) for k in ("attacks", "days", "partial", "so_far", "after", "value")},
                    c["expected"],
                )

    def test_percent(self):
        self.assertEqual([fir_percent(v) for v in (100.0, 62.5, 0.0, -12.5)], ["100.0%", "62.5%", "0.0%", "−12.5%"])


class CaseFirTests(CareWorldMixin, APITestCase):
    def test_days_of_a_case(self):
        today = timezone.localdate()
        Case.objects.filter(pk=self.case_1.pk).update(
            created_at=timezone.now() - timedelta(days=70), monthly_episode_count=10,
        )
        self.case_1.refresh_from_db()
        self.case_1.sessions.all().delete()
        AttackEvent.objects.filter(case=self.case_1).delete()
        AttackEvent.objects.create(
            case=self.case_1, occurred_at=timezone.now() - timedelta(days=60), duration_seconds=60, severity=5,
            took_medication=False,
        )
        month = (today - timedelta(days=20)).replace(day=1)  # at least 20 days covered, whatever today is
        fir = CaseFir(self.case_1)
        self.assertEqual((fir.first, fir.last), (today - timedelta(days=70), today))
        self.assertEqual(fir.month(month).value, 100)
        # Closed: no improvement is claimed for the time after its last activity
        self.case_1.status = "closed"
        closed = CaseFir(self.case_1)
        self.assertEqual(closed.last, today - timedelta(days=60))
        self.assertIsNone(closed.month(month))
