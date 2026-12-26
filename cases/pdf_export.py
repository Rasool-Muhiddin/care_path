"""PDF report of one case for a doctor to read or print: patient & case
details, statistics tables (summary, per month, per week) and clinic visits.
English, A4, no charts (they are in the Excel file, cases/export.py) and no
chat messages. Used by CasePdfExportView.

The figures come from the same helpers as the Excel export, so both files
always agree. The details mirror the app's case screen
(lib/features/case_summary/case_summary_section.dart) and the summary its
statistics screen (lib/features/attack_stats/attack_statistics_screen.dart).

Library: fpdf2 with uharfbuzz. HarfBuzz shapes Arabic (and Kurdish / Persian
letters) from the font's own tables and fpdf2 applies the Unicode bidi
algorithm per line, so Arabic, and Arabic mixed with drug names and numbers,
reads correctly. Both install with pip alone: no system packages.
"""

import math
import re
from datetime import timedelta

from django.conf import settings
from django.utils import timezone
from fpdf import FPDF
from fpdf.enums import TableBordersLayout, TableCellFillMode
from fpdf.fonts import FontFace

from devices.models import engineers_of_device

from .attack_categories import SHORT_ATTACK_SECONDS, AttackCategory, category_counts
from .export import CATEGORY_LABELS, case_records, report_bounds, weekly_and_monthly_rows
from .models import ATTACK_MAX_DAYS_BACK, CaseVisit, DiagnosisType, SeizureType, clean_free_text

# Shown on every case in the app; mirrors projectManagerName in
# lib/core/settings/project_credits.dart (cases.test_pdf_export checks it).
PROJECT_MANAGER_NAME = "أ.د. امير فريد البكري"

FOOTER_TEXT = "Axon — confidential patient report"

# Latin and Arabic in one font (OFL); embedded as a subset. The web app
# serves the same files.
_FONT_DIR = settings.BASE_DIR / "web" / "fonts"
_FONT = "Plex"

_NAVY = (31, 58, 95)
_TEXT = (33, 37, 41)
_MUTED = (110, 117, 125)
_BORDER = (205, 210, 216)
_HEADER_FILL = (233, 238, 244)
_LABEL_FILL = (246, 248, 250)

_ARABIC = r"\u0590-\u08FF\uFB1D-\uFDFF\uFE70-\uFEFF"
_ARABIC_WORD = re.compile(rf"[{_ARABIC}]+")
_LATIN_WORD = re.compile(r"[A-Za-z\u00C0-\u024F]+")
_RLM, _LRM = "\u200f", "\u200e"  # invisible right-to-left / left-to-right marks
# Explicit direction marks typed or pasted into a note could reorder the text
# around them; the bidi algorithm does not need them.
_DIRECTION_MARKS = re.compile(r"[\u200e\u200f\u202a-\u202e\u2066-\u2069]")

# A table row must fit on one page, so longer texts continue in further rows
_MAX_LINES_PER_ROW = 24
_CHAR_WIDTH_MM = 1.6  # average at the table font size


# ---------------------------------------------------------------------------
# Text and number formatting
# ---------------------------------------------------------------------------

def _clean(value) -> str:
    if value is None:
        return ""
    text = str(value).replace("\r\n", "\n").replace("\r", "\n").replace("\t", " ")
    return clean_free_text(_DIRECTION_MARKS.sub("", text))


def _or_dash(value) -> str:
    return _clean(value) or "—"


def is_rtl(text) -> bool:
    """Right to left when at least half of the words are Arabic. Not simply the
    first letter: "Topiramate 50 mg مرتين يومياً" is an Arabic sentence."""
    arabic = len(_ARABIC_WORD.findall(text))
    return arabic > 0 and arabic >= len(_LATIN_WORD.findall(text))


def directed(text) -> str:
    """Every paragraph between marks of its own direction, so its order and its
    final punctuation are right whatever the paragraphs around it are."""
    marked = []
    for line in text.split("\n"):
        mark = _RLM if is_rtl(line) else _LRM
        marked.append(f"{mark}{line}{mark}" if line.strip() else line)
    return "\n".join(marked)


def _date(value) -> str:
    return value.strftime("%Y-%m-%d")


def _number(value, decimals=2) -> str:
    """Up to [decimals] decimals, without trailing zeros; — for None."""
    if value is None:
        return "—"
    text = f"{value:.{decimals}f}"
    return text.rstrip("0").rstrip(".") if "." in text else text


def _duration(seconds) -> str:
    """'3 h 20 min', '1 min 45 s', '45 s': formatAttackDuration in the app."""
    if seconds is None:
        return "—"
    total = math.floor(seconds + 0.5)
    h, m, s = total // 3600, total % 3600 // 60, total % 60
    parts = [f"{h} h"] if h else []
    if m:
        parts.append(f"{m} min")
    if s and not h:
        parts.append(f"{s} s")
    return " ".join(parts) or "0 s"


def _share(count, total) -> str:
    return f"{count} ({math.floor(100 * count / total + 0.5)}%)" if total else "0"


def _average(values):
    return sum(values) / len(values) if values else None


def _person(user) -> str:
    return _clean(user.get_full_name() or user.username) if user else ""


def split_for_rows(text, width_mm) -> list[str]:
    """[text] in pieces of at most about _MAX_LINES_PER_ROW lines in a column
    of [width_mm], cut between words (or inside a word longer than a piece)."""
    per_line = max(int(width_mm / _CHAR_WIDTH_MM), 1)
    pieces, current, lines, column = [], "", 1, 0
    for token in re.findall(r"\n|[^\S\n]+|\S+", text):
        for part in (token[i:i + per_line] for i in range(0, len(token), per_line)):
            if part == "\n":
                lines, column = lines + 1, 0
            elif column + len(part) > per_line:
                lines, column = lines + 1, len(part)
            else:
                column += len(part)
            if lines > _MAX_LINES_PER_ROW:
                pieces.append(current.strip())
                current, lines, column = "", 1, 0 if part == "\n" else len(part)
            current += part
    pieces.append(current.strip())
    return [p for p in pieces if p] or [""]


# ---------------------------------------------------------------------------
# Document
# ---------------------------------------------------------------------------

class _Report(FPDF):
    def __init__(self, running_title, generated_at):
        super().__init__(orientation="portrait", unit="mm", format="A4")
        self.running_title = running_title
        self.generated_at = generated_at
        self.set_margins(14, 14, 14)
        self.set_auto_page_break(True, margin=18)
        self.add_font(_FONT, "", _FONT_DIR / "IBMPlexSansArabic-Regular.ttf")
        self.add_font(_FONT, "B", _FONT_DIR / "IBMPlexSansArabic-SemiBold.ttf")
        self.set_text_shaping(True)  # direction: from each text's first letter
        self.set_draw_color(*_BORDER)
        self.set_line_width(0.2)

    def text_style(self, size, style="", color=_TEXT):
        self.set_font(_FONT, style, size)
        self.set_text_color(*color)

    # Called by fpdf2 on every page
    def header(self):
        if self.page_no() == 1:
            return
        self.text_style(8, color=_MUTED)
        self.cell(0, 5, self.running_title, new_x="LMARGIN", new_y="NEXT")
        self.line(self.l_margin, self.get_y() + 1, self.w - self.r_margin, self.get_y() + 1)
        self.ln(4)

    def footer(self):
        self.set_y(-13)
        self.line(self.l_margin, self.get_y(), self.w - self.r_margin, self.get_y())
        self.ln(1.5)
        # Without shaping: the page count is filled in at the end, as plain text
        with self.local_context():
            self.set_text_shaping(False)
            self.text_style(8, color=_MUTED)
            third = self.epw / 3
            self.cell(third, 5, FOOTER_TEXT)
            self.cell(third, 5, f"Generated {self.generated_at}", align="C")
            self.cell(third, 5, f"Page {self.page_no()} of {{nb}}", align="R")
        self.set_text_shaping(True)

    # Building blocks -------------------------------------------------------

    def section(self, title):
        if self.will_page_break(40):
            self.add_page()
        elif self.get_y() > 30:
            self.ln(5)
        self.text_style(14, "B", _NAVY)
        self.cell(0, 8, title, new_x="LMARGIN", new_y="NEXT")
        self.set_draw_color(*_NAVY)
        self.line(self.l_margin, self.get_y(), self.w - self.r_margin, self.get_y())
        self.set_draw_color(*_BORDER)
        self.ln(2)

    def subsection(self, title, caption=""):
        if self.will_page_break(30):
            self.add_page()
        else:
            self.ln(2.5)
        self.text_style(11, "B", _NAVY)
        self.cell(0, 6, title, new_x="LMARGIN", new_y="NEXT")
        if caption:
            self.note(caption)
        self.ln(1)

    def note(self, text):
        self.text_style(8.5, color=_MUTED)
        self.multi_cell(0, 4.5, text, align="L", new_x="LMARGIN", new_y="NEXT")

    def _cell_align(self, text, width):
        """Long Arabic text starts at the right edge; a single line (a name)
        stays next to its label, as in the app."""
        if not is_rtl(text):
            return "L"
        return "R" if "\n" in text or self.get_string_width(text) > width - 4 else "L"

    def details(self, rows):
        """Label / value table."""
        widths = (58, self.epw - 58)
        self.text_style(9.5)
        with self.table(
            col_widths=widths, first_row_as_headings=False, line_height=5.2, padding=(0.7, 2),
            borders_layout=TableBordersLayout.ALL, v_align="T",
        ) as table:
            label_style = FontFace(emphasis="BOLD", color=_NAVY, fill_color=_LABEL_FILL)
            for label, value in rows:
                value = _or_dash(value)
                align = self._cell_align(value, widths[1])
                for i, piece in enumerate(split_for_rows(value, widths[1])):
                    row = table.row()
                    row.cell(label if i == 0 else f"{label} (continued)", style=label_style, align="L")
                    row.cell(directed(piece), align=align)

    def grid(self, headers, rows, widths, align="C", size=8.5, header_styles=None):
        """Table with a header row repeated on every page. [align]: "C" for
        figures; "text" for free text (each cell by its own direction).
        [header_styles]: {title: FontFace} for headers that differ."""
        self.text_style(size)
        scale = self.epw / sum(widths)
        widths = [w * scale for w in widths]
        with self.table(
            col_widths=widths, line_height=4.8, padding=(0.8, 1.5),
            borders_layout=TableBordersLayout.ALL, v_align="T" if align == "text" else "M",
            headings_style=FontFace(emphasis="BOLD", color=_NAVY, fill_color=_HEADER_FILL),
            cell_fill_mode=TableCellFillMode.NONE,
        ) as table:
            heading = table.row()
            for title in headers:
                heading.cell(title, align="L" if align == "text" else "C", style=(header_styles or {}).get(title))
            for values in rows:
                texts = [_or_dash(v) for v in values]
                columns = [split_for_rows(t, w) for t, w in zip(texts, widths)]
                for i in range(max(map(len, columns))):
                    row = table.row()
                    for text, pieces in zip(texts, columns):
                        row.cell(
                            directed(pieces[i]) if i < len(pieces) else "",
                            align=("R" if is_rtl(text) else "L") if align == "text" else align,
                        )


# ---------------------------------------------------------------------------
# Content
# ---------------------------------------------------------------------------

def build_case_pdf_bytes(case, date_from=None, date_to=None) -> bytes:
    """The report for [case]. The statistics and visits are limited to the
    inclusive local dates [date_from, date_to] (None = open-ended); the
    details always describe the whole case."""
    sessions, attacks, visits = case_records(case, date_from, date_to)
    first, last = report_bounds(case, sessions, attacks, date_from, date_to)
    patient = _person(case.patient)

    pdf = _Report(
        running_title=f"Case #{case.pk} · {patient}",
        generated_at=timezone.localtime().strftime("%Y-%m-%d %H:%M"),
    )
    pdf.set_title(f"Axon case #{case.pk}")
    pdf.set_author("Axon")
    pdf.set_lang("en")
    pdf.add_page()

    pdf.text_style(20, "B", _NAVY)
    pdf.cell(0, 10, "Patient Report", new_x="LMARGIN", new_y="NEXT")
    pdf.text_style(13, "B")
    pdf.multi_cell(0, 7, directed(patient), align="L", new_x="LMARGIN", new_y="NEXT")
    if date_from or date_to:
        period = f"{_date(first)} to {_date(last)}"
    else:
        period = f"all time ({_date(first)} to {_date(last)})"
    pdf.note(
        f"Case #{case.pk} · {case.get_diagnosis_type_display()} · Statistics and visits: {period}"
    )
    pdf.ln(2)

    _details_section(pdf, case)
    _statistics_section(pdf, case, sessions, attacks, first, last)
    _visits_section(pdf, visits, bool(date_from or date_to))
    return bytes(pdf.output())


def _details_section(pdf, case):
    patient, device = case.patient, case.device
    clinic = device.clinic if device else None
    engineers = [_person(e) for e in engineers_of_device(device)]
    recorded = case.sessions.count()
    registered = timezone.localdate(case.created_at)
    diagnosis = case.get_diagnosis_type_display()
    if case.total_sessions_planned is None:
        completed = f"{recorded} (no total planned)"
    else:
        remaining = max(case.total_sessions_planned - recorded, 0)
        completed = f"{recorded} of {case.total_sessions_planned} ({remaining} remaining)"

    pdf.section("Patient and case details")
    pdf.subsection("Patient")
    pdf.details([
        ("Name", _person(patient)),
        ("Username", patient.username),
        ("Phone", patient.phone_number),
        ("Age", case.age),
        ("Gender", case.get_gender_display()),
    ])

    pdf.subsection("Before treatment", "The patient's condition at registration")
    rows = [
        ("Diagnosis", diagnosis),
        (f"{diagnosis} type", case.get_disease_type_display() if case.disease_type else ""),
    ]
    if case.diagnosis_type == DiagnosisType.EPILEPSY:
        labels = dict(SeizureType.choices)
        rows.append(("Seizure types", "\n".join(f"• {labels.get(c, c)}" for c in case.seizure_types or [])))
    minutes = case.episode_duration_minutes
    rows += [
        ("Average attacks / month", case.monthly_episode_count),
        ("Average attack duration", _duration(minutes * 60) if minutes is not None else ""),
        ("Symptoms", case.symptoms),
        ("Medications", case.current_medications),
        ("Initial evaluation", case.initial_evaluation),
        ("Registered", _date(registered)),
    ]
    pdf.details(rows)

    pdf.subsection("General information", "Since the case was created; treatment starts on that day")
    pdf.details([
        ("Project Manager", PROJECT_MANAGER_NAME),
        ("Doctor", _person(case.doctor)),
        ("Status", case.get_status_display()),
        ("Supervising Engineers" if len(engineers) > 1 else "Supervising Engineer",
         ", ".join(engineers) or "Not assigned"),
        ("Treatment start", _date(registered)),
        ("Required sessions", f"{(timezone.localdate() - registered).days + 1} (one per day since registration)"),
        ("Sessions recorded", recorded),
        ("Sessions completed", completed),
        ("Treatment plan", case.treatment_plan),
        ("Device", device.device_type.name if device and device.device_type else ""),
        ("Device serial number", device.serial_number if device else ""),
        ("Clinic", clinic.name if clinic else ""),
        ("Last updated", _date(timezone.localdate(case.updated_at))),
    ])


def _confirmed_days(case, first, last):
    """(confirmed, past) days in [first, last]: how many fully past days are
    covered by a "no unlogged attacks" confirmation, as in AttackAnalysis."""
    covered = {
        timezone.localdate(at) - timedelta(days=i)
        for at in case.attack_log_confirmations.values_list("confirmed_at", flat=True)
        for i in range(1, ATTACK_MAX_DAYS_BACK + 1)
    }
    past = max((min(last, timezone.localdate() - timedelta(days=1)) - first).days + 1, 0)
    return sum(1 for i in range(past) if first + timedelta(days=i) in covered), past


def _statistics_section(pdf, case, sessions, attacks, first, last):
    is_migraine = case.diagnosis_type == DiagnosisType.MIGRAINE
    weekly, monthly = weekly_and_monthly_rows(first, last, sessions, attacks)
    durations = [a.duration_seconds for a in attacks]
    currents = [float(s.stimulation_current) for s in sessions if s.stimulation_current is not None]
    not_asked = sum(1 for a in attacks if a.is_milder is None and a.category is AttackCategory.NORMAL)
    # Per month over the days so far, as in the Excel export
    days = max((min(last, timezone.localdate()) - first).days + 1, 1)
    per_month = _number(len(attacks) / (days / 30.44), 1)
    if case.monthly_episode_count is not None:
        per_month += f" (before treatment: {case.monthly_episode_count})"
    confirmed, past = _confirmed_days(case, first, last)

    def microamps(value):
        return f"{_number(value)} µA" if value is not None else "—"

    normal, milder, short = (_share(n, len(attacks)) for n in category_counts(attacks))
    if not_asked:
        normal += f"; {not_asked} logged without the milder question"
    duration = _duration(_average(durations))
    if durations:
        duration += f" (range {_duration(min(durations))} – {_duration(max(durations))})"

    pdf.section("Statistics")
    pdf.subsection("Period summary", f"{_date(first)} to {_date(last)}")
    rows = [
        ("Sessions", len(sessions)),
        ("Attacks", len(attacks)),
        ("Average attacks / month", per_month),
        ("Normal attacks", normal),
        (f"Milder attacks (≥ {SHORT_ATTACK_SECONDS} s)", milder),
        (f"Short attacks (< {SHORT_ATTACK_SECONDS} s)", short),
        ("Average attack duration", duration),
    ]
    if is_migraine:
        severity = _average([a.severity for a in attacks if a.severity is not None])
        rows.append(("Average severity", f"{severity:.1f} / 10" if severity is not None else ""))
    rows += [
        ("With medication", _share(sum(1 for a in attacks if a.took_medication), len(attacks))),
        ("Confirmed \"no unlogged attacks\"", f"{confirmed} of {past} past days"),
        ("Current: last", microamps(currents[-1] if currents else None)),
        ("Current: average", microamps(_average(currents))),
        ("Current: min / max", f"{microamps(min(currents))} / {microamps(max(currents))}" if currents else ""),
    ]
    pdf.details(rows)

    category_styles = {
        c.label: FontFace(emphasis="BOLD", color=f"#{c.text_color}", fill_color=f"#{c.color}") for c in AttackCategory
    }

    def table(rows, first_title, first_width, label):
        headers = [first_title, "Sessions", "Attacks", *CATEGORY_LABELS, "Avg current (µA)", "Min current (µA)",
                   "Max current (µA)", "Avg attack duration"]
        widths = [first_width, 18, 16, 16, 15, 14, 19, 19, 19, 22]
        if is_migraine:
            headers.append("Avg severity (1–10)")
            widths.append(18)
        body = []
        for start, end, n_sessions, n_attacks, n_normal, n_milder, n_short, avg, low, high, minutes, severity in rows:
            row = [label(start, end), n_sessions, n_attacks, n_normal, n_milder, n_short,
                   _number(avg), _number(low), _number(high), _duration(minutes * 60 if minutes is not None else None)]
            if is_migraine:
                row.append(f"{severity:.1f}" if severity is not None else "")
            body.append(row)
        pdf.grid(headers, body, widths, header_styles=category_styles)

    pdf.subsection("Per month")
    table(monthly, "Month", 24, lambda start, end: start.strftime("%b %Y"))
    pdf.subsection("Per week", "Weeks run from Saturday to Friday")
    table(weekly, "Week", 36, lambda start, end: f"{_date(start)} – {end:%m-%d}")


def _visits_section(pdf, visits, is_range):
    fields = [(CaseVisit._meta.get_field(f).verbose_name, f) for f in CaseVisit.TEXT_FIELDS]
    pdf.section("Clinic visits")
    if not visits:
        pdf.note("No visits recorded in this period." if is_range else "No visits recorded.")
        return
    newest_first = visits[::-1]
    latest = newest_first[0]
    pdf.subsection("Latest visit")
    pdf.details([
        ("Visit number", latest.visit_number),
        ("Visit date", _date(latest.visit_date)),
        ("Doctor", latest.created_by_name),
        *((label, getattr(latest, f)) for label, f in fields),
    ])
    pdf.subsection(f"All visits ({len(visits)})", "Newest first")
    pdf.grid(
        ["No.", "Date", *(label for label, _ in fields)],
        [[v.visit_number, _date(v.visit_date), *(getattr(v, f) for _, f in fields)] for v in newest_first],
        [9, 20, 38, 38, 40, 37], align="text", size=8,
    )
