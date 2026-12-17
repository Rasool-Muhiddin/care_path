"""Figures for the admin index page (templates/admin/axon_index.html).

Days and weeks are Baghdad days (TIME_ZONE); weeks start on Saturday like
the app's statistics.
"""

from datetime import datetime, time, timedelta

from django.db.models import Exists, OuterRef
from django.utils import timezone

from accounts.models import User, UserRole
from cases.models import AttackEvent, Case, CaseStatus
from devices.models import Device
from treatments.models import TreatmentSession

INACTIVE_DAYS = 7
INACTIVE_LIST_LIMIT = 25


def _day_start(day):
    return timezone.make_aware(datetime.combine(day, time.min))


def week_start(day):
    # Python: Monday=0 .. Saturday=5
    return day - timedelta(days=(day.weekday() - 5) % 7)


def dashboard_stats():
    today = timezone.localdate()
    today_start = _day_start(today)
    week_begin = _day_start(week_start(today))
    now = timezone.now()

    users = User.objects.filter(is_active=True)
    active_cases = Case.objects.exclude(status=CaseStatus.CLOSED)
    linked = Device.objects.filter(
        Exists(active_cases.filter(device=OuterRef("pk")))
    ).count()
    devices_total = Device.objects.count()

    recent_session = TreatmentSession.objects.filter(
        case=OuterRef("pk"), session_date__gte=now - timedelta(days=INACTIVE_DAYS)
    )
    inactive = (
        active_cases.annotate(recent=Exists(recent_session))
        .filter(recent=False)
        .select_related("patient", "doctor")
        .order_by("created_at")
    )

    return {
        "patients": users.filter(role=UserRole.PATIENT).count(),
        "doctors": users.filter(role=UserRole.DOCTOR).count(),
        "engineers": users.filter(role=UserRole.ENGINEER).count(),
        "active_cases": active_cases.count(),
        "closed_cases": Case.objects.filter(status=CaseStatus.CLOSED).count(),
        "devices_total": devices_total,
        "devices_linked": linked,
        "devices_free": devices_total - linked,
        "sessions_today": TreatmentSession.objects.filter(session_date__gte=today_start).count(),
        "sessions_week": TreatmentSession.objects.filter(session_date__gte=week_begin).count(),
        "attacks_week": AttackEvent.objects.filter(occurred_at__gte=week_begin).count(),
        "week_start": week_start(today),
        "inactive_days": INACTIVE_DAYS,
        "inactive_count": inactive.count(),
        "inactive_cases": list(inactive[:INACTIVE_LIST_LIMIT]),
        # The server does not record which app version each user runs (only
        # the published AppVersion rows), so this cannot be computed.
        "app_version_tracked": False,
    }
