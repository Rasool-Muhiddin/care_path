"""Excel export of one PNP case; cases/export.py calls it for this diagnosis."""

from django.utils import timezone
from openpyxl import Workbook
from openpyxl.styles import Alignment, Font

from cases.export import (
    _SECTION_FONT, _TITLE_FONT, _WRAP, DATE_FMT, DATETIME_FMT, TIME_FMT, _local, _table_sheet, _visits_sheet, _widths,
    case_records,
)

from .report import SymptomHistory, case_sections

_VALUE = Alignment(wrap_text=True, vertical="top", horizontal="left")


def build_workbook(case, date_from=None, date_to=None) -> Workbook:
    sessions, _, visits = case_records(case, date_from, date_to)
    history = SymptomHistory(case, sessions)
    wb = Workbook()
    wb.remove(wb.active)
    _case_sheet(wb, case, date_from, date_to)
    _sessions_sheet(wb, sessions, history)
    _symptoms_sheet(wb, case, sessions, history)
    _table_sheet(
        wb, "Before & Latest",
        ["Symptom", "Before treatment (1–10)", "Latest (1–10)", "Change", "Date of latest"], [44, 24, 16, 12, 18],
        history.before_and_latest(), {2: "0", 3: "0", 4: "+0;−0;0", 5: DATE_FMT},
    )
    _visits_sheet(wb, visits)
    wb.properties.title = f"Axon case #{case.pk}"
    wb.properties.creator = "Axon"
    return wb


def _case_sheet(wb, case, date_from, date_to):
    ws = wb.create_sheet("Patient & Case")
    _widths(ws, [36, 70])
    ws.cell(row=1, column=1, value=f"Axon — Case #{case.pk}").font = _TITLE_FONT
    period = f"{date_from or 'start'} to {date_to or 'today'}" if date_from or date_to else "All time"
    rows = [("Export period", period), ("Exported at", _local(timezone.now()).strftime("%Y-%m-%d %H:%M"))]
    row = 2
    for title, lines in [(None, rows), *case_sections(case)]:
        if title:
            row += 1
            ws.cell(row=row, column=1, value=title).font = _SECTION_FONT
            row += 1
        for label, value in lines:
            name = ws.cell(row=row, column=1, value=label)
            name.font, name.alignment = Font(bold=True), _WRAP
            cell = ws.cell(row=row, column=2, value=value if value not in ("", None) else "—")
            if isinstance(value, str) and value:
                cell.data_type = "s"  # text starting with "=" is not a formula
            cell.alignment = _VALUE
            row += 1
    ws.freeze_panes = "A4"


def _sessions_sheet(wb, sessions, history):
    _table_sheet(
        wb, "Sessions",
        ["No.", "Date", "Time", "Duration (min)", "Symptom check-in", "Logged late", "Logged at"],
        [8, 14, 10, 16, 18, 14, 18],
        [
            [
                number, _local(s.session_date).date(),
                # Yesterday's session recorded today: the time of day is not known
                None if s.logged_late else _local(s.session_date).time().replace(second=0, microsecond=0),
                s.duration_minutes, "Yes" if s.pk in history.by_session else "Skipped",
                "Yes" if s.logged_late else "No", _local(s.created_at),
            ]
            for number, s in enumerate(sessions, start=1)
        ],
        {1: "0", 2: DATE_FMT, 3: TIME_FMT, 4: "0", 7: DATETIME_FMT},
    )


def _symptoms_sheet(wb, case, sessions, history):
    """One row per session after the row of the severity before treatment."""
    rows = [["Before treatment", timezone.localdate(case.created_at), *history.baseline_row()]]
    rows += [
        [f"Session {number}", timezone.localdate(s.session_date), *history.session_row(s)]
        for number, s in enumerate(sessions, start=1)
    ]
    _table_sheet(
        wb, "Symptom Ratings", ["Point", "Date", *history.labels], [20, 14, *[18] * len(history.codes)], rows,
        {2: DATE_FMT, **{3 + i: "0" for i in range(len(history.codes))}},
    )
