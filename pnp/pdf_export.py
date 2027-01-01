"""PDF report of one PNP case; cases/pdf_export.py calls it for this diagnosis."""

from django.utils import timezone

from cases.export import case_records, report_bounds
from cases.pdf_export import PROJECT_MANAGER_NAME, _new_report, _visits_section

from .report import SymptomHistory, case_sections, day_text, signed


def build_pdf_bytes(case, date_from=None, date_to=None) -> bytes:
    sessions, _, visits = case_records(case, date_from, date_to)
    is_range = bool(date_from or date_to)
    pdf = _new_report(case, *report_bounds(case, sessions, [], date_from, date_to), is_range)

    pdf.section("Patient and case details")
    for title, rows in case_sections(case):
        pdf.subsection(title)
        pdf.details([("Project Manager", PROJECT_MANAGER_NAME), *rows] if title == "Case" else rows)

    history = SymptomHistory(case, sessions)
    pdf.section("Symptom progress")
    pdf.subsection("Before treatment → latest rating", "Severity from 1 (mild) to 10 (worst); a minus is an improvement")
    pdf.grid(
        ["Symptom", "Before treatment", "Latest", "Change", "Date of latest"],
        [(label, before, latest, signed(change), day_text(day))
         for label, before, latest, change, day in history.before_and_latest()],
        [70, 30, 22, 22, 38],
    )
    _sessions_section(pdf, case, sessions, history)
    _visits_section(pdf, visits, is_range)
    return bytes(pdf.output())


def _sessions_section(pdf, case, sessions, history):
    pdf.subsection("Sessions and symptom ratings", "The ratings are the patient's, right after the session (— = skipped)")
    rows = [["", "Before treatment", "", "", *history.baseline_row()]]
    for number, s in enumerate(sessions, start=1):
        at = timezone.localtime(s.session_date)
        rows.append([
            number, day_text(at), "logged late" if s.logged_late else f"{at:%H:%M}",
            f"{s.duration_minutes} min" if s.duration_minutes is not None else "", *history.session_row(s),
        ])
    pdf.grid(
        ["No.", "Date", "Time", "Duration", *history.labels], rows,
        [9, 21, 15, 16, *[max(121 / max(len(history.codes), 1), 13)] * len(history.codes)], size=7.5, side_padding=0.6,
    )
