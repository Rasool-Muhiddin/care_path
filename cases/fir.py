"""Frequency Improvement Rate (FIR) of a case per calendar month:

    FIR = (F_before - F_after) / F_before x 100

F_before: attacks per month before treatment (Case.monthly_episode_count).
F_after: attacks logged in the month, all types together. Where the case covers
only a part of the month (the current one so far, the one it was registered in,
or the one a closed case ended in) they are normalized to 30 days. Negative =
more attacks than before. None when F_before is missing or 0, and while the case
covers fewer than MIN_DAYS of the month: one attack would decide the rate.

The app has the same rules in lib/core/attacks/fir.dart; both are tested
against cases/testdata/fir.json.
"""

import math
from calendar import monthrange
from dataclasses import dataclass
from datetime import date, timedelta

from django.utils import timezone

from .models import CaseStatus

FIR_TITLE = "Frequency Improvement Rate (FIR)"
FIR_FORMULA = "FIR = (before − this month) ÷ before × 100"
FIR_NOT_SET = "Before-treatment attack count not set"
FIR_TOO_EARLY = "Not enough data yet"
MIN_DAYS = 7


@dataclass(frozen=True)
class MonthFir:
    before: int | None
    attacks: int
    days: int  # of the month that the case covers
    partial: bool
    so_far: bool  # partial because the month is not over

    @property
    def after(self) -> float:
        return self.attacks / self.days * 30 if self.partial else self.attacks

    @property
    def too_early(self) -> bool:
        return bool(self.before) and self.days < MIN_DAYS

    @property
    def value(self) -> float | None:
        """In percent, rounded to one decimal (5 away from zero, as in the app)"""
        if not self.before or self.too_early:
            return None
        percent = (self.before - self.after) / self.before * 100
        return math.copysign(math.floor(abs(percent) * 10 + 0.5), percent) / 10 + 0.0  # + 0.0: never "-0.0"


def month_fir(before, attack_days, month_start, first, last, ongoing=True) -> MonthFir | None:
    """The FIR of the month from [month_start]. [first], [last]: the days the
    case covers, [last] being today while it is [ongoing]. None for a month
    outside them."""
    length = monthrange(month_start.year, month_start.month)[1]
    month_end = month_start + timedelta(days=length - 1)
    if month_end < first or month_start > last:
        return None
    days = (min(month_end, last) - max(month_start, first)).days + 1
    return MonthFir(
        before=before, attacks=sum(1 for d in attack_days if month_start <= d <= month_end),
        days=days, partial=days < length, so_far=ongoing and last < month_end,
    )


class CaseFir:
    """The FIR of any month of [case], always from all of its attacks: a
    report limited to some dates still shows that of the whole month."""

    def __init__(self, case):
        self.before = case.monthly_episode_count
        self.attack_days = [
            timezone.localdate(at) for at in case.attack_events.order_by().values_list("occurred_at", flat=True)
        ]
        sessions = case.sessions.order_by().values_list("session_date", flat=True)
        activity = [*self.attack_days, *(timezone.localdate(at) for at in sessions)]
        registered = timezone.localdate(case.created_at)
        self.first = min([registered, *activity])
        self.ongoing = case.status != CaseStatus.CLOSED
        # A closed case: stop at its last activity, as the reports do
        self.last = timezone.localdate() if self.ongoing else max([registered, *activity])

    def month(self, start: date) -> MonthFir | None:
        return month_fir(self.before, self.attack_days, start, self.first, self.last, self.ongoing)


def fir_percent(value) -> str:
    """"62.5%", "−12.5%" (with a real minus sign)"""
    return f"{value:.1f}%".replace("-", "−")
