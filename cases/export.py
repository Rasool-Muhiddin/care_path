"""Excel (.xlsx) export of one case: patient & case details, sessions,
attacks, a daily summary, clinic visits, and a weekly / monthly comparison with native Excel charts.

Used by the API (CaseExportView: doctor for own cases, engineer for every
case, never the patient) and by the Django admin ("Export case Excel file").
Chat messages are never exported.

Times are written in the server time zone (Asia/Baghdad) as naive Excel
datetimes. Weeks start on Saturday and an attack counts as "logged late"
when it was entered more than 24 h after it happened, matching the app
(lib/core/attacks/attack_stats.dart, attack_models.dart).
"""

import io
import re
from datetime import date, datetime, time, timedelta

from django.utils import timezone
from openpyxl import Workbook
from openpyxl.chart import BarChart, LineChart, Reference
from openpyxl.styles import Alignment, Font, PatternFill
from openpyxl.utils import get_column_letter

from devices.models import engineers_of_device

from .attack_categories import AttackCategory, category_counts
from .models import CaseStatus, CaseVisit, DiagnosisType, SeizureType

LATE_LOG_THRESHOLD = timedelta(hours=24)

DATE_FMT = "yyyy-mm-dd"
TIME_FMT = "hh:mm"
DATETIME_FMT = "yyyy-mm-dd hh:mm"
CURRENT_FMT = "0.00"
ONE_DECIMAL_FMT = "0.0"

_HEADER_FONT = Font(bold=True, color="FFFFFF")
_HEADER_FILL = PatternFill("solid", fgColor="1F3A5F")
_SECTION_FONT = Font(bold=True, size=12, color="1F3A5F")
_TITLE_FONT = Font(bold=True, size=14)
_WRAP = Alignment(wrap_text=True, vertical="top")
# {title: AttackCategory}: headers and values shown in the category's color
_CATEGORY_BY_LABEL = {c.label: c for c in AttackCategory}
CATEGORY_LABELS = [c.label for c in AttackCategory]


# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

def _local(dt):
    """Aware datetime -> naive Baghdad datetime (Excel has no time zones)."""
    if dt is None:
        return None
    return timezone.localtime(dt).replace(tzinfo=None)


def _name(user):
    if user is None:
        return ""
    return user.get_full_name() or user.username


def _current(value):
    return float(value) if value is not None else None


def _avg(values):
    values = [v for v in values if v is not None]
    return sum(values) / len(values) if values else None


def _saturday_week_start(day: date) -> date:
    # Python: Monday=0 .. Saturday=5, Sunday=6
    return day - timedelta(days=(day.weekday() - 5) % 7)


def _month_start(day: date) -> date:
    return day.replace(day=1)


def _next_month(day: date) -> date:
    return date(day.year + (day.month == 12), day.month % 12 + 1, 1)


def export_filename(case, today=None, extension="xlsx") -> str:
    """axon_<patient-username>_<YYYY-MM-DD>.<extension>, ASCII only."""
    today = today or timezone.localdate()
    username = re.sub(r"[^A-Za-z0-9._-]+", "_", case.patient.username).strip("._-")
    return f"axon_{username or f'case{case.pk}'}_{today:%Y-%m-%d}.{extension}"


def _color_as(cell, category):
    cell.fill = PatternFill("solid", fgColor=category.color)
    cell.font = Font(bold=True, color=category.text_color)


def _header_row(ws, row, headers):
    for col, title in enumerate(headers, start=1):
        cell = ws.cell(row=row, column=col, value=title)
        cell.font = _HEADER_FONT
        cell.fill = _HEADER_FILL
        cell.alignment = Alignment(vertical="center", wrap_text=True)
        if title in _CATEGORY_BY_LABEL:
            _color_as(cell, _CATEGORY_BY_LABEL[title])


def _widths(ws, widths):
    for col, width in enumerate(widths, start=1):
        ws.column_dimensions[get_column_letter(col)].width = width


def _table_sheet(wb, title, headers, widths, rows, formats, wrap=()):
    """Sheet with a bold frozen header row, an auto filter and per-column
    number formats ({column index (1-based): format}). wrap: columns whose
    long text wraps."""
    ws = wb.create_sheet(title)
    _header_row(ws, 1, headers)
    ws.freeze_panes = "A2"
    _widths(ws, widths)
    for r, values in enumerate(rows, start=2):
        for c, value in enumerate(values, start=1):
            cell = ws.cell(row=r, column=c, value=value)
            if isinstance(value, str):
                cell.data_type = "s"  # typed text starting with "=" is not a formula
            if c in formats and value is not None:
                cell.number_format = formats[c]
            if c in wrap:
                cell.alignment = _WRAP
    last_row = max(len(rows) + 1, 1)
    ws.auto_filter.ref = f"A1:{get_column_letter(len(headers))}{last_row}"
    return ws


# ---------------------------------------------------------------------------
# Data
# ---------------------------------------------------------------------------

def _range_bounds(date_from, date_to):
    """Aware [start, end) for inclusive local dates (None = open)."""
    tz = timezone.get_current_timezone()
    start = timezone.make_aware(datetime.combine(date_from, time.min), tz) if date_from else None
    end = timezone.make_aware(datetime.combine(date_to + timedelta(days=1), time.min), tz) if date_to else None
    return start, end


def _filtered(queryset, field, start, end):
    if start is not None:
        queryset = queryset.filter(**{f"{field}__gte": start})
    if end is not None:
        queryset = queryset.filter(**{f"{field}__lt": end})
    return queryset


def case_records(case, date_from=None, date_to=None):
    """(sessions, attacks, visits) of [case], oldest first, limited to the
    inclusive local dates [date_from, date_to] (None = open-ended)."""
    start, end = _range_bounds(date_from, date_to)
    sessions = _filtered(case.sessions.all(), "session_date", start, end).order_by("session_date", "id")
    attacks = _filtered(case.attack_events.all(), "occurred_at", start, end).order_by("occurred_at", "id")
    visits = case.visits.select_related("created_by").order_by("visit_date", "visit_number")
    if date_from:
        visits = visits.filter(visit_date__gte=date_from)
    if date_to:
        visits = visits.filter(visit_date__lte=date_to)
    return list(sessions), list(attacks), list(visits)


def report_bounds(case, sessions, attacks, date_from=None, date_to=None):
    """First and last local day the weekly / monthly tables cover."""
    today = timezone.localdate()
    first = date_from or timezone.localdate(case.created_at)
    dates = [timezone.localdate(s.session_date) for s in sessions] + [
        timezone.localdate(a.occurred_at) for a in attacks
    ]
    if dates and not date_from:
        first = min([first, *dates])
    if date_to:
        last = date_to
    elif case.status == CaseStatus.CLOSED and dates:
        last = max(dates)  # a closed case: stop at its last activity
    else:
        last = max([today, *dates])
    return first, max(first, last)


def weekly_and_monthly_rows(first, last, sessions, attacks):
    """_comparison_rows for the weeks (from Saturday) and the months that
    overlap [first, last]."""
    weeks = _periods(first, last, _saturday_week_start, lambda d: d + timedelta(days=7))
    months = calendar_months(first, last)
    return _comparison_rows(weeks, sessions, attacks), _comparison_rows(months, sessions, attacks)


def calendar_months(first, last):
    """(first day, last day) of every month that overlaps [first, last]."""
    return _periods(first, last, _month_start, _next_month)


def _periods(first_day, last_day, start_of, next_of):
    periods = []
    p = start_of(first_day)
    while p <= last_day:
        nxt = next_of(p)
        periods.append((p, nxt - timedelta(days=1)))
        p = nxt
    return periods


def _comparison_rows(periods, sessions, attacks):
    """One row per period: start, end, sessions, attacks, attacks per category
    (three columns, AttackCategory order), current avg/min/max, average attack duration (min) and average severity."""
    rows = []
    for p_start, p_end in periods:
        s_in = [s for s in sessions if p_start <= timezone.localdate(s.session_date) <= p_end]
        a_in = [a for a in attacks if p_start <= timezone.localdate(a.occurred_at) <= p_end]
        currents = [_current(s.stimulation_current) for s in s_in if s.stimulation_current is not None]
        durations = [a.duration_seconds / 60 for a in a_in]
        severities = [a.severity for a in a_in if a.severity is not None]
        rows.append([
            p_start,
            p_end,
            len(s_in),
            len(a_in),
            *category_counts(a_in),
            _avg(currents),
            min(currents) if currents else None,
            max(currents) if currents else None,
            _avg(durations),
            _avg(severities),
        ])
    return rows


# ---------------------------------------------------------------------------
# Workbook
# ---------------------------------------------------------------------------

def build_case_workbook(case, date_from=None, date_to=None) -> Workbook:
    """The workbook for [case], with sessions, attacks and visits limited to the
    inclusive local dates [date_from, date_to] (None = open-ended)."""
    sessions, attacks, visits = case_records(case, date_from, date_to)
    is_migraine = case.diagnosis_type == DiagnosisType.MIGRAINE

    wb = Workbook()
    wb.remove(wb.active)
    _patient_case_sheet(wb, case, sessions, attacks, date_from, date_to)
    _sessions_sheet(wb, sessions)
    _attacks_sheet(wb, attacks, is_migraine)
    _daily_summary_sheet(wb, sessions, attacks)
    _visits_sheet(wb, visits)
    _comparison_sheet(wb, case, sessions, attacks, date_from, date_to)
    wb.properties.title = f"Axon case #{case.pk}"
    wb.properties.creator = "Axon"
    return wb


def build_case_workbook_bytes(case, date_from=None, date_to=None) -> bytes:
    buffer = io.BytesIO()
    build_case_workbook(case, date_from, date_to).save(buffer)
    return buffer.getvalue()


def _patient_case_sheet(wb, case, sessions, attacks, date_from, date_to):
    ws = wb.create_sheet("Patient & Case")
    _widths(ws, [34, 60, 34])
    ws.cell(row=1, column=1, value=f"Axon — Case #{case.pk}").font = _TITLE_FONT
    period = (
        f"{date_from.isoformat() if date_from else 'start'} to {date_to.isoformat() if date_to else 'today'}"
        if (date_from or date_to) else "All time"
    )
    ws.cell(row=2, column=1, value="Export period")
    ws.cell(row=2, column=2, value=period)
    ws.cell(row=3, column=1, value="Exported at")
    exported = ws.cell(row=3, column=2, value=_local(timezone.now()))
    exported.number_format = DATETIME_FMT
    exported.alignment = Alignment(horizontal="left")

    row = 5
    device = case.device
    clinic = device.clinic if device else None
    engineers = ", ".join(_name(e) for e in engineers_of_device(device))
    patient = case.patient
    is_epilepsy = case.diagnosis_type == DiagnosisType.EPILEPSY
    is_migraine = case.diagnosis_type == DiagnosisType.MIGRAINE
    seizure_labels = dict(SeizureType.choices)
    recorded = case.sessions.count()

    def section(title):
        nonlocal row
        if row > 5:
            row += 1  # blank line between sections
        ws.cell(row=row, column=1, value=title).font = _SECTION_FONT
        row += 1

    def line(label, value, fmt=None):
        nonlocal row
        label_cell = ws.cell(row=row, column=1, value=label)
        label_cell.font = Font(bold=True)
        label_cell.alignment = _WRAP
        cell = ws.cell(row=row, column=2, value=value if value not in ("", None) else "—")
        cell.alignment = Alignment(wrap_text=True, vertical="top", horizontal="left")
        if fmt and value is not None:
            cell.number_format = fmt
        row += 1

    section("Patient")
    line("Patient name", _name(patient))
    line("Username", patient.username)
    line("Phone", patient.phone_number)
    line("Age", case.age)
    line("Gender", case.get_gender_display())

    section("Case")
    line("Case ID", case.pk)
    line("Status", case.get_status_display())
    line("Registration date (treatment start)", _local(case.created_at), DATETIME_FMT)
    line("Last updated", _local(case.updated_at), DATETIME_FMT)
    line("Doctor", _name(case.doctor))
    line("Supervising engineers", engineers or "Not assigned")
    line("Clinic", clinic.name if clinic else "")
    line("Device serial number", device.serial_number if device else "")
    line("Device type", device.device_type.name if device and device.device_type else "")
    line("Diagnosis", case.get_diagnosis_type_display())
    line(
        f"{case.get_diagnosis_type_display()} type",
        case.get_disease_type_display() if case.disease_type else "",
    )
    if is_epilepsy:
        line(
            "Seizure types",
            "\n".join(seizure_labels.get(code, code) for code in case.seizure_types or []),
        )
    line("Symptoms", case.symptoms)
    line("Current medications", case.current_medications)
    line("Initial evaluation", case.initial_evaluation)
    line("Treatment plan", case.treatment_plan)
    line("Required sessions (planned)", case.total_sessions_planned)
    line("Recorded sessions", recorded)
    if case.total_sessions_planned is not None:
        line("Remaining sessions", max(case.total_sessions_planned - recorded, 0))

    # Before treatment (baseline entered at registration) vs Current (logged
    # attacks). "Current" columns: this calendar month, and the export period.
    row += 1
    ws.cell(row=row, column=1, value="Before treatment vs Current").font = _SECTION_FONT
    row += 1
    _header_row(ws, row, ["Measure", "Before treatment", "Current (this month)", "Current (export period)"])
    ws.column_dimensions["C"].width = 24
    ws.column_dimensions["D"].width = 24
    row += 1

    today = timezone.localdate()
    month_start = _month_start(today)
    month_attacks = [
        a for a in case.attack_events.all() if timezone.localdate(a.occurred_at) >= month_start
    ]
    # Attacks per month over the export period: count / (days / 30.44)
    first = date_from or timezone.localdate(case.created_at)
    last = min(date_to or today, today)
    days = max((last - first).days + 1, 1)
    per_month_period = len(attacks) / (days / 30.44)

    def compare(label, before, this_month, period_value, fmt):
        nonlocal row
        ws.cell(row=row, column=1, value=label).font = Font(bold=True)
        for col, value in ((2, before), (3, this_month), (4, period_value)):
            cell = ws.cell(row=row, column=col, value=value if value is not None else "—")
            if value is not None:
                cell.number_format = fmt
            cell.alignment = Alignment(horizontal="right")
        row += 1

    compare(
        "Average attacks / month", case.monthly_episode_count, len(month_attacks),
        round(per_month_period, 1), ONE_DECIMAL_FMT,
    )
    compare(
        "Average attack duration (min)", case.episode_duration_minutes,
        _avg([a.duration_seconds / 60 for a in month_attacks]),
        _avg([a.duration_seconds / 60 for a in attacks]), ONE_DECIMAL_FMT,
    )
    if is_migraine:
        compare(
            "Average severity (1–10)", None,
            _avg([a.severity for a in month_attacks if a.severity is not None]),
            _avg([a.severity for a in attacks if a.severity is not None]), ONE_DECIMAL_FMT,
        )
    currents = [_current(s.stimulation_current) for s in sessions if s.stimulation_current is not None]
    compare("Average stimulation current (µA)", None, None, _avg(currents), CURRENT_FMT)
    compare("Sessions in export period", None, None, len(sessions), "0")
    compare("Attacks in export period", None, None, len(attacks), "0")
    ws.freeze_panes = "A5"


def _sessions_sheet(wb, sessions):
    rows = [
        [
            _local(s.session_date).date(),
            _local(s.session_date).time().replace(second=0, microsecond=0),
            s.duration_minutes,
            _current(s.stimulation_current),
        ]
        for s in sessions
    ]
    _table_sheet(
        wb, "Sessions",
        ["Date", "Time", "Duration (min)", "Stimulation current (µA)"],
        [14, 10, 16, 26],
        rows,
        {1: DATE_FMT, 2: TIME_FMT, 3: "0", 4: CURRENT_FMT},
    )


def _attacks_sheet(wb, attacks, is_migraine):
    headers = ["Date & time", "Category", "Approximate time", "Duration (min)", "Duration (h:mm:ss)"]
    widths = [18, 12, 18, 16, 18]
    if is_migraine:
        headers.append("Severity (1–10)")
        widths.append(16)
    headers += ["Medication taken", "Logged late (>24 h)", "Logged at", "Milder than usual", "Patient note"]
    widths += [18, 20, 18, 18, 50]
    rows = []
    for a in attacks:
        values = [
            _local(a.occurred_at),
            a.category.label,
            "Yes" if a.time_is_approximate else "No",
            round(a.duration_seconds / 60, 2),
            timedelta(seconds=a.duration_seconds),
        ]
        if is_migraine:
            values.append(a.severity)
        values += [
            "Yes" if a.took_medication else "No",
            "Yes" if a.created_at - a.occurred_at > LATE_LOG_THRESHOLD else "No",
            _local(a.created_at),
            {True: "Yes", False: "No", None: "—"}[a.is_milder],  # — = not asked
            a.milder_note or None,
        ]
        rows.append(values)
    note_column = len(headers)
    formats = {1: DATETIME_FMT, 4: "0.00", 5: "[h]:mm:ss", note_column - 2: DATETIME_FMT}
    if is_migraine:
        formats[6] = "0"
    ws = _table_sheet(wb, "Attacks", headers, widths, rows, formats, wrap=(note_column,))
    for row, attack in enumerate(attacks, start=2):
        _color_as(ws.cell(row=row, column=2), attack.category)


def _daily_summary_sheet(wb, sessions, attacks):
    """One row per local day with a session or at least one attack (counted on
    the day it happened). The current is that of the day's latest session, as
    in the app's calendar."""
    session_by_day = {timezone.localdate(s.session_date): s for s in sessions}  # sorted: latest wins
    attacks_by_day = {}
    for a in attacks:
        attacks_by_day.setdefault(timezone.localdate(a.occurred_at), []).append(a)
    rows = []
    for day in sorted(session_by_day.keys() | attacks_by_day.keys()):
        day_attacks = attacks_by_day.get(day, [])
        session = session_by_day.get(day)
        rows.append([
            day,
            "Yes" if session else "No",
            _current(session.stimulation_current) if session else None,
            len(day_attacks),
            *category_counts(day_attacks),
        ])
    _table_sheet(
        wb, "Daily Summary",
        ["Date", "Session", "Stimulation current (µA)", "Number of attacks", *CATEGORY_LABELS],
        [14, 10, 26, 20, 10, 10, 10],
        rows,
        {1: DATE_FMT, 3: CURRENT_FMT, 4: "0", 5: "0", 6: "0", 7: "0"},
    )


def _visits_sheet(wb, visits):
    fields = CaseVisit.TEXT_FIELDS
    headers = ["Visit number", "Visit date", "Doctor"]
    headers += [CaseVisit._meta.get_field(f).verbose_name for f in fields]
    rows = [
        [v.visit_number, v.visit_date, v.created_by_name, *(getattr(v, f) or None for f in fields)]
        for v in visits
    ]
    _table_sheet(
        wb, "Visits", headers, [14, 14, 24, 40, 40, 40, 40], rows,
        {1: "0", 2: DATE_FMT}, wrap=range(1, len(headers) + 1),
    )


_COMPARISON_HEADERS = [
    "Period start", "Period end", "Sessions", "Attacks", *CATEGORY_LABELS,
    "Avg current (µA)", "Min current (µA)", "Max current (µA)",
    "Avg attack duration (min)", "Avg severity (1–10)",
]
_COMPARISON_FORMATS = {
    1: DATE_FMT, 2: DATE_FMT, 3: "0", 4: "0", 5: "0", 6: "0", 7: "0",
    8: CURRENT_FMT, 9: CURRENT_FMT, 10: CURRENT_FMT, 11: ONE_DECIMAL_FMT, 12: ONE_DECIMAL_FMT,
}


def _comparison_sheet(wb, case, sessions, attacks, date_from, date_to):
    ws = wb.create_sheet("Comparison")
    _widths(ws, [14, 14, 10, 10, 10, 10, 10, 16, 16, 16, 22, 18])
    first, last = report_bounds(case, sessions, attacks, date_from, date_to)
    weekly, monthly = weekly_and_monthly_rows(first, last, sessions, attacks)

    def table(top, title, rows):
        ws.cell(row=top, column=1, value=title).font = _SECTION_FONT
        _header_row(ws, top + 1, _COMPARISON_HEADERS)
        for r, values in enumerate(rows, start=top + 2):
            for c, value in enumerate(values, start=1):
                cell = ws.cell(row=r, column=c, value=value)
                if value is not None and c in _COMPARISON_FORMATS:
                    cell.number_format = _COMPARISON_FORMATS[c]
        return top + 1, top + 1 + len(rows)  # header row, last data row

    weekly_header, weekly_last = table(1, "Weekly (weeks start on Saturday)", weekly)
    monthly_top = weekly_last + 3
    monthly_header, monthly_last = table(monthly_top, "Monthly", monthly)
    ws.freeze_panes = "A3"

    # Charts on the monthly table when there is more than one month, else the
    # weekly one (a single bar says little).
    if len(monthly) > 1:
        header, last_row, label = monthly_header, monthly_last, "month"
    else:
        header, last_row, label = weekly_header, weekly_last, "week"
    if last_row <= header:
        return
    categories = Reference(ws, min_col=1, min_row=header + 1, max_row=last_row)

    bars = BarChart()
    bars.type = "col"
    bars.title = f"Sessions vs attacks per {label}"
    bars.y_axis.title = "Count"
    bars.x_axis.title = f"{label.capitalize()} starting"
    bars.add_data(Reference(ws, min_col=3, max_col=7, min_row=header, max_row=last_row), titles_from_data=True)
    # Sessions, all attacks, then one bar per category
    for series, color in zip(bars.series, ("9CA3AF", "1F3A5F", *(c.color for c in AttackCategory))):
        series.graphicalProperties.solidFill = color
    bars.set_categories(categories)
    bars.x_axis.number_format = DATE_FMT
    bars.height, bars.width = 8, 18
    ws.add_chart(bars, "N2")

    line = LineChart()
    line.title = f"Stimulation current per {label} (µA)"
    line.y_axis.title = "µA"
    line.x_axis.title = f"{label.capitalize()} starting"
    line.add_data(Reference(ws, min_col=8, max_col=10, min_row=header, max_row=last_row), titles_from_data=True)
    line.set_categories(categories)
    line.x_axis.number_format = DATE_FMT
    line.height, line.width = 8, 18
    ws.add_chart(line, "N20")


def parse_export_date(raw):
    """'YYYY-MM-DD' -> date; None for missing/empty; ValueError if invalid."""
    if raw in (None, ""):
        return None
    return date.fromisoformat(raw.strip())


