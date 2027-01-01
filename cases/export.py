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
from openpyxl.chart.shapes import GraphicalProperties
from openpyxl.styles import Alignment, Font, PatternFill
from openpyxl.utils import get_column_letter

from devices.models import engineers_of_device

from .attack_types import AttackTypes, SeverityColor
from .diagnoses import diagnosis_of
from .fir import FIR_FORMULA, FIR_NOT_SET, FIR_TOO_EARLY, MIN_DAYS, CaseFir
from .models import CaseStatus, CaseVisit, DiagnosisType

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
# Sessions stay neutral in the charts: their bar stands next to the one of a
# green seizure type. Migraine attacks are red, as in the app.
_SESSIONS_COLOR, _MIGRAINE_COLOR = "CBD5E1", SeverityColor.RED.color
_WARNING_FONT = Font(bold=True, color="C2410C")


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


def _color_as(cell, attack_type):
    cell.fill = PatternFill("solid", fgColor=attack_type.color)
    cell.font = Font(bold=True, color=attack_type.text_color)


def _header_row(ws, row, headers, types=(), start=1):
    """[types]: the AttackTypes among [headers]; shown in their color, and the
    row gets room for their long names."""
    by_label = {t.label: t for t in types}
    if by_label:
        ws.row_dimensions[row].height = 62
    for col, title in enumerate(headers, start=start):
        cell = ws.cell(row=row, column=col, value=title)
        cell.font = _HEADER_FONT
        cell.fill = _HEADER_FILL
        cell.alignment = Alignment(vertical="center", wrap_text=True)
        if title in by_label:
            _color_as(cell, by_label[title])


def _widths(ws, widths):
    for col, width in enumerate(widths, start=1):
        ws.column_dimensions[get_column_letter(col)].width = width


def _table_sheet(wb, title, headers, widths, rows, formats, wrap=(), types=()):
    """Sheet with a bold frozen header row, an auto filter and per-column
    number formats ({column index (1-based): format}). wrap: columns whose
    long text wraps."""
    ws = wb.create_sheet(title)
    _header_row(ws, 1, headers, types)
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


def weekly_and_monthly_rows(first, last, sessions, attacks, types, shown):
    """_comparison_rows for the weeks (from Saturday) and the months that
    overlap [first, last]."""
    weeks = _periods(first, last, _saturday_week_start, lambda d: d + timedelta(days=7))
    months = calendar_months(first, last)
    return tuple(_comparison_rows(p, sessions, attacks, types, shown) for p in (weeks, months))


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


def _comparison_rows(periods, sessions, attacks, types, shown):
    """One row per period: start, end, sessions, attacks, attacks per seizure
    type (one column for each of [shown]), current avg/min/max, average attack
    duration (min) and average severity."""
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
            *types.counts(a_in, shown),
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
    own = diagnosis_of(case.diagnosis_type).workbook(case, date_from, date_to)
    if own is not None:
        return own
    sessions, attacks, visits = case_records(case, date_from, date_to)
    is_migraine = case.diagnosis_type == DiagnosisType.MIGRAINE
    types = AttackTypes(case)

    wb = Workbook()
    wb.remove(wb.active)
    _patient_case_sheet(wb, case, sessions, attacks, date_from, date_to)
    _sessions_sheet(wb, sessions)
    _attacks_sheet(wb, attacks, types, is_migraine)
    _daily_summary_sheet(wb, sessions, attacks, types)
    _visits_sheet(wb, visits)
    _comparison_sheet(wb, case, sessions, attacks, types, date_from, date_to)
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
            "Seizure types (most severe first)",
            "\n".join(f"{t.color_name}: {t.label}" for t in AttackTypes(case).assigned),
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
            # Yesterday's session recorded today: the time of day is not known
            None if s.logged_late else _local(s.session_date).time().replace(second=0, microsecond=0),
            s.duration_minutes,
            _current(s.stimulation_current),
            "Yes" if s.logged_late else "No",
            _local(s.created_at),
        ]
        for s in sessions
    ]
    _table_sheet(
        wb, "Sessions",
        ["Date", "Time", "Duration (min)", "Stimulation current (µA)", "Logged late", "Logged at"],
        [14, 10, 16, 26, 14, 18],
        rows,
        {1: DATE_FMT, 2: TIME_FMT, 3: "0", 4: CURRENT_FMT, 6: DATETIME_FMT},
    )


def _attacks_sheet(wb, attacks, types, is_migraine):
    headers, widths = ["Date & time"], [18]
    if types.has_types:
        headers += ["Seizure type", "Color"]
        widths += [44, 8, 10]
    headers += ["Approximate time", "Duration (min)", "Duration (h:mm:ss)"]
    widths += [18, 16, 18]
    if is_migraine:
        headers.append("Severity (1–10)")
        widths.append(16)
    headers += ["Medication taken", "Logged late (>24 h)", "Logged at"]
    widths += [18, 20, 18]
    rows = []
    for a in attacks:
        values = [_local(a.occurred_at)]
        if types.has_types:
            shown = types.of(a)
            values += [shown.label, shown.color_name]
        values += [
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
        ]
        rows.append(values)
    by_title = {
        "Date & time": DATETIME_FMT, "Duration (min)": "0.00", "Duration (h:mm:ss)": "[h]:mm:ss",
        "Severity (1–10)": "0", "Logged at": DATETIME_FMT,
    }
    formats = {i: by_title[h] for i, h in enumerate(headers, start=1) if h in by_title}
    ws = _table_sheet(wb, "Attacks", headers, widths, rows, formats)
    if types.has_types:
        for row, attack in enumerate(attacks, start=2):
            _color_as(ws.cell(row=row, column=headers.index("Color") + 1), types.of(attack))


_TYPE_WIDTH = 20  # a column headed by a seizure type's name


def _daily_summary_sheet(wb, sessions, attacks, types):
    """One row per local day with a session or at least one attack (counted on
    the day it happened). The current is that of the day's latest session, as
    in the app's calendar."""
    session_by_day = {timezone.localdate(s.session_date): s for s in sessions}  # sorted: latest wins
    attacks_by_day = {}
    for a in attacks:
        attacks_by_day.setdefault(timezone.localdate(a.occurred_at), []).append(a)
    shown = types.shown_for(attacks)
    rows = []
    for day in sorted(session_by_day.keys() | attacks_by_day.keys()):
        day_attacks = attacks_by_day.get(day, [])
        session = session_by_day.get(day)
        rows.append([
            day,
            "Yes" if session else "No",
            _current(session.stimulation_current) if session else None,
            len(day_attacks),
            *types.counts(day_attacks, shown),
        ])
    _table_sheet(
        wb, "Daily Summary",
        ["Date", "Session", "Stimulation current (µA)", "Number of attacks", *(t.label for t in shown)],
        [14, 10, 26, 20, *[_TYPE_WIDTH] * len(shown)],
        rows,
        {1: DATE_FMT, 3: CURRENT_FMT, **{4 + i: "0" for i in range(len(shown) + 1)}},
        types=shown,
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


# (header, number format, width) before and after the columns per seizure type
_COMPARISON_BEFORE = (
    ("Period start", DATE_FMT, 14), ("Period end", DATE_FMT, 14), ("Sessions", "0", 10), ("Attacks", "0", 10),
)
_COMPARISON_AFTER = (
    ("Avg current (µA)", CURRENT_FMT, 16), ("Min current (µA)", CURRENT_FMT, 16), ("Max current (µA)", CURRENT_FMT, 16),
    ("Avg attack duration (min)", ONE_DECIMAL_FMT, 22), ("Avg severity (1–10)", ONE_DECIMAL_FMT, 18),
)


# Columns from the stacked chart to its helper table, which stays out of sight
# to the right of the charts
_CHART_DATA_OFFSET = 18


def _stacked_bars(ws, periods, shown, column):
    """Sessions next to the attacks stacked by seizure type. Excel has no chart
    that is both grouped and stacked, so this is a stacked chart over a helper
    table at [column] with three rows per period: the sessions, the attacks by
    type, and an empty one as the gap. [periods]: (label, sessions, counts of
    [shown]). The label is a text: Excel would put dates on a time axis and
    draw the three rows of a period on top of each other."""
    ws.cell(row=1, column=column, value="Data of the bar chart").font = _SECTION_FONT
    _header_row(ws, 2, ["Period", "Sessions", *(t.label for t in shown)], shown, start=column)
    row = 3
    for label, sessions, counts in periods:
        for values in ([sessions], [None, *counts], []):
            for c, value in enumerate([label, *values], start=column):
                ws.cell(row=row, column=c, value=value or None)
            row += 1
    last_row = row - 1

    bars = BarChart()
    bars.type, bars.grouping, bars.overlap, bars.gapWidth = "col", "stacked", 100, 0
    bars.add_data(
        Reference(ws, min_col=column + 1, max_col=column + 1 + len(shown), min_row=2, max_row=last_row),
        titles_from_data=True,
    )
    for series, color in zip(bars.series, (_SESSIONS_COLOR, *(t.color for t in shown))):
        series.graphicalProperties = GraphicalProperties(solidFill=color)
        series.graphicalProperties.line.solidFill = "FFFFFF"  # separates the segments
    bars.set_categories(Reference(ws, min_col=column, min_row=3, max_row=last_row))
    # One label per period, not one per row
    bars.x_axis.tickLblSkip = bars.x_axis.tickMarkSkip = 3
    return bars


def _show_labels(chart):
    """openpyxl hides the axes and lets the title and legend cover the bars"""
    chart.x_axis.delete = chart.y_axis.delete = False
    chart.title.overlay = chart.legend.overlay = False
    chart.x_axis.title.overlay = chart.y_axis.title.overlay = False


def _fir_column(ws, case, header_row, column, month_starts):
    """FIR of each month below [header_row], and under the table what it means."""
    _header_row(ws, header_row, ["FIR %"], start=column)
    ws.column_dimensions[get_column_letter(column)].width = 20
    fir = CaseFir(case)
    row = header_row
    for row, start in enumerate(month_starts, start=header_row + 1):
        month = fir.month(start)
        cell = ws.cell(row=row, column=column, value=month.value if month else None)
        if month is None:
            continue
        if month.value is None:
            cell.value = FIR_TOO_EARLY if month.too_early else "—"
            cell.alignment = Alignment(horizontal="right")
            continue
        cell.number_format = '0.0"*"' if month.partial else ONE_DECIMAL_FMT
        if month.value < 0:
            cell.font = _WARNING_FONT
    note = (
        f"{FIR_FORMULA} (before treatment: {fir.before} attacks / month). Negative: more attacks than before. "
        f"* Partial month: attacks ÷ days covered × 30, from {MIN_DAYS} days on." if fir.before else f"FIR %: {FIR_NOT_SET}"
    )
    ws.cell(row=row + 1, column=1, value=note).font = Font(italic=True, color="6B7280")


def _comparison_sheet(wb, case, sessions, attacks, types, date_from, date_to):
    ws = wb.create_sheet("Comparison")
    shown = types.shown_for(attacks)
    columns = [*_COMPARISON_BEFORE, *((t.label, "0", _TYPE_WIDTH) for t in shown), *_COMPARISON_AFTER]
    _widths(ws, [width for _, _, width in columns])
    first, last = report_bounds(case, sessions, attacks, date_from, date_to)
    weekly, monthly = weekly_and_monthly_rows(first, last, sessions, attacks, types, shown)

    def table(top, title, rows):
        ws.cell(row=top, column=1, value=title).font = _SECTION_FONT
        _header_row(ws, top + 1, [header for header, _, _ in columns], shown)
        for r, values in enumerate(rows, start=top + 2):
            for c, (value, (_, number_format, _)) in enumerate(zip(values, columns), start=1):
                cell = ws.cell(row=r, column=c, value=value)
                if value is not None:
                    cell.number_format = number_format
        return top + 1, top + 1 + len(rows)  # header row, last data row

    weekly_header, weekly_last = table(1, "Weekly (weeks start on Saturday)", weekly)
    monthly_top = weekly_last + 3
    monthly_header, monthly_last = table(monthly_top, "Monthly", monthly)
    _fir_column(ws, case, monthly_header, len(columns) + 1, [row[0] for row in monthly])
    ws.freeze_panes = "A3"

    # Charts on the monthly table when there is more than one month, else the
    # weekly one (a single bar says little).
    if len(monthly) > 1:
        header, last_row, label = monthly_header, monthly_last, "month"
    else:
        header, last_row, label = weekly_header, weekly_last, "week"
    if last_row <= header:
        return
    periods = Reference(ws, min_col=1, min_row=header + 1, max_row=last_row)
    chart_column = get_column_letter(len(columns) + 3)  # after the FIR and a gap
    last_count = len(_COMPARISON_BEFORE) + len(shown)

    if shown:
        rows = monthly if len(monthly) > 1 else weekly
        first_type = len(_COMPARISON_BEFORE)
        bars = _stacked_bars(
            ws, [(f"{r[0]:%Y-%m}" if rows is monthly else r[0].isoformat(), r[2],
                  r[first_type:first_type + len(shown)]) for r in rows], shown,
            len(columns) + 3 + _CHART_DATA_OFFSET,
        )
    else:
        bars = BarChart()
        bars.type = "col"
        bars.add_data(Reference(ws, min_col=3, max_col=4, min_row=header, max_row=last_row), titles_from_data=True)
        for series, color in zip(bars.series, (_SESSIONS_COLOR, _MIGRAINE_COLOR)):
            series.graphicalProperties.solidFill = color
        bars.set_categories(periods)
    bars.title = f"Sessions vs attacks per {label}"
    bars.y_axis.title = "Count"
    bars.x_axis.title = f"{label.capitalize()} starting"
    bars.x_axis.number_format = DATE_FMT
    # Taller with seizure types: their long names are in the legend
    bars.height, bars.width = (11, 24) if shown else (8, 18)
    if shown:
        bars.legend.position = "b"
    _show_labels(bars)
    ws.add_chart(bars, f"{chart_column}2")

    line = LineChart()
    line.title = f"Stimulation current per {label} (µA)"
    line.y_axis.title = "µA"
    line.x_axis.title = f"{label.capitalize()} starting"
    line.add_data(
        Reference(ws, min_col=last_count + 1, max_col=last_count + 3, min_row=header, max_row=last_row),
        titles_from_data=True,
    )
    line.set_categories(periods)
    line.x_axis.number_format = DATE_FMT
    line.height, line.width = 8, 18
    _show_labels(line)
    ws.add_chart(line, f"{chart_column}22")


def parse_export_date(raw):
    """'YYYY-MM-DD' -> date; None for missing/empty; ValueError if invalid."""
    if raw in (None, ""):
        return None
    return date.fromisoformat(raw.strip())
