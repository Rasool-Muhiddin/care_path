"""PDF report of one case for a doctor to read or print: patient & case
details, statistics tables (summary, per month, per week), the session
calendar and clinic visits. The stimulation current is also drawn as a curve:
one for the last 12 months and a small one under every month of the calendar.
Its points also show the attacks of their period: a pie of the seizure types
with the number of attacks above it.
English, A4, no chat messages; the other charts are in the Excel file
(cases/export.py). Used by CasePdfExportView.

The figures come from the same helpers as the Excel export, so both files
always agree. The details mirror the app's case screen
(lib/features/case_summary/case_summary_section.dart) and the summary its
statistics screen (lib/features/attack_stats/attack_statistics_screen.dart).
The calendar mirrors the doctor's and engineer's one
(lib/core/widgets/session_calendar.dart with showCurrent).

Library: fpdf2 with uharfbuzz. HarfBuzz shapes Arabic (and Kurdish / Persian
letters) from the font's own tables and fpdf2 applies the Unicode bidi
algorithm per line, so Arabic, and Arabic mixed with drug names and numbers,
reads correctly. Both install with pip alone: no system packages.
"""

import math
import re
from calendar import monthrange
from collections import defaultdict
from datetime import timedelta

from django.conf import settings
from django.utils import timezone
from fpdf import FPDF
from fpdf.enums import TableBordersLayout, TableCellFillMode
from fpdf.fonts import FontFace

from devices.models import engineers_of_device

from .attack_types import AttackTypes
from .diagnoses import diagnosis_of
from .export import calendar_months, case_records, report_bounds, weekly_and_monthly_rows
from .fir import FIR_FORMULA, FIR_NOT_SET, FIR_TOO_EARLY, MIN_DAYS, CaseFir, fir_percent
from .models import ATTACK_MAX_DAYS_BACK, CaseVisit, DiagnosisType, clean_free_text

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
_WARNING = (194, 65, 12)  # a negative FIR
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

# Session days: the app's sessionColor (#BBF7D0, lib/core/attacks/attack_type.dart),
# much paler than the badge of a green seizure type (attack_types.py).
_SESSION_FILL = (187, 247, 208)
_OUTSIDE_FILL = (246, 246, 246)
_OUTSIDE_TEXT = (165, 170, 176)
_GRID = (172, 180, 188)  # darker than _BORDER: visible between two session days

# Calendar measures in mm. A month has at most six weeks, and two six-week
# months never follow each other, so two months with their curves fit on a page
# (on the first one, with the title and the legend, only if they are short).
_WEEKDAYS = ("Sat", "Sun", "Mon", "Tue", "Wed", "Thu", "Fri")
_MONTH_TITLE_HEIGHT = 7
_WEEKDAY_HEIGHT = 5
_DAY_HEIGHT = 11.8
_TOTALS_HEIGHT = 6
_FIR_HEIGHT = 4.5
_MONTH_GAP = 5
_LEGEND_LINE = 5

# Curves of the stimulation current, in mm: one line with point markers, in
# one dark color. A period with attacks has a larger marker in the colors of
# their types; the number above it is what a grayscale print relies on.
# The heights are without the legend of the markers.
_MONTH_CURVE_HEIGHT = 30
_YEAR_CURVE_HEIGHT = 60
_YEAR_CURVE_MONTHS = 12
_CURVE_CAPTION = 5
_CURVE_LABELS = 4.6  # below the plot
_CURVE_AXIS = 17  # left of the plot
_CURVE_PADDING = 5  # above and below the scale, for the numbers at the points
_CURVE_LEGEND_LINE = 3.8
_POINT_RADIUS = 1.15
_ATTACKS_RADIUS = 2
_ATTACKS_NUMBER = (8, 2.8)  # font size in pt, height in mm
_CURVE_LEGEND_TEXT = "Circle colors = attack types in this period; number = total attacks"
_CURVE_LEGEND_TEXT_ONE_COLOR = "Circle = attacks in this period; number = total attacks"
_CURVE_LEGEND_TEXT_AXIS = "; circle on the axis = no current recorded"
_CURVE_GRID = (222, 226, 230)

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

    def grid(self, headers, rows, widths, align="C", size=8.5, header_styles=None, side_padding=1.5):
        """Table with a header row repeated on every page. [align]: "C" for
        figures; "text" for free text (each cell by its own direction).
        [header_styles]: {title: FontFace} for headers that differ."""
        self.text_style(size)
        scale = self.epw / sum(widths)
        widths = [w * scale for w in widths]
        with self.table(
            col_widths=widths, line_height=4.8, padding=(0.8, side_padding),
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

    # Calendar --------------------------------------------------------------

    def fitted_text(self, x, y, width, height, text, size, style="", color=_TEXT, align="C"):
        """One line, in a smaller font when it is wider than [width]."""
        self.text_style(size, style, color)
        needed = self.get_string_width(text)
        if needed > width:
            self.text_style(size * width / needed, style, color)
        self.set_xy(x, y)
        # new_x/new_y: stay on the line, whatever the text
        self.cell(width, height, text, align=align, new_x="LEFT", new_y="TOP")

    def box(self, x, y, width, height, fill=None):
        """A calendar cell or legend swatch. The colors do not leak: tables
        written later would use the fill color for their cells."""
        with self.local_context(fill_color=fill or (255, 255, 255), draw_color=_GRID):
            self.rect(x, y, width, height, style="DF" if fill else "D")

    def type_box(self, attack_type, x, y, width, height):
        """The app's badge, with a thin dark outline: yellow stays visible in
        print, also on a session day and in grayscale."""
        with self.local_context(fill_color=f"#{attack_type.color}", draw_color=_TEXT, line_width=0.1):
            self.rect(x, y, width, height, style="DF", round_corners=True, corner_radius=1)

    def attack_counts(self, x, y, width, height, counts):
        """A badge for each (type, count); together at most [width] wide."""
        shown = [(t, str(n)) for t, n in counts]
        if not shown:
            return
        size, padding, gap = 9, 1.1, 0.8
        self.text_style(size, "B")
        widths = [max(self.get_string_width(text) + 2 * padding, height) for _, text in shown]
        total = sum(widths) + gap * (len(shown) - 1)
        scale = min(width / total, 1)
        left = x + (width - total * scale) / 2
        for (attack_type, text), badge in zip(shown, widths):
            self.type_box(attack_type, left, y, badge * scale, height)
            self.fitted_text(
                left, y, badge * scale, height, text, size * scale, "B", bytes.fromhex(attack_type.text_color),
            )
            left += (badge + gap) * scale

    def type_list(self, types, counts, total):
        """One line per type: its color and name, and how many
        of the [total] attacks are of it."""
        for attack_type, count in zip(types, counts):
            if self.will_page_break(6):
                self.add_page()
            x, y = self.l_margin, self.get_y()
            self.type_box(attack_type, x + 1, y + 0.7, 6, 4.4)
            self.set_xy(x + 9, y)
            self.text_style(9.5)
            name = f"{attack_type.color_name}: {attack_type.label}" if attack_type.severity else attack_type.label
            self.cell(self.epw - 9 - 28, 5.8, name)
            self.text_style(9.5, "B")
            self.cell(28, 5.8, _share(count, total), align="R", new_x="LMARGIN", new_y="NEXT")

    def day_cell(self, x, y, width, day, sessions, counts, in_range):
        """Three lines as in the app: attacks, day number, current."""
        fill = _OUTSIDE_FILL if not in_range else _SESSION_FILL if sessions else None
        self.box(x, y, width, _DAY_HEIGHT, fill)
        if not in_range:
            self.fitted_text(x, y + 4.6, width, 4.4, str(day), 10, color=_OUTSIDE_TEXT)
            return
        self.attack_counts(x + 1, y + 0.7, width - 2, 3.9, counts)
        self.fitted_text(x, y + 4.6, width, 4.4, str(day), 10.5, "B" if sessions else "")
        if len(sessions) > 1:  # older data; the app flags it the same way
            self.fitted_text(x + width - 6, y + 4.6, 5, 4.4, f"×{len(sessions)}", 7, "B")
        if sessions:  # the latest session of the day
            self.fitted_text(x + 1, y + 8.6, width - 2, 3.2, _number(sessions[-1].stimulation_current), 8)

    def fir_line(self, fir, shown_attacks):
        """The month's Frequency Improvement Rate and what it comes from.
        [shown_attacks]: in the grid, fewer if the report starts or ends
        within the month; the FIR is always that of the whole month."""
        parts = [("FIR: ", "B", _TEXT)]
        if fir is None:
            parts.append(("—", "", _MUTED))
        elif not fir.before:
            parts.append((f"—   {FIR_NOT_SET}", "", _MUTED))
        else:
            if fir.too_early:
                parts.append((FIR_TOO_EARLY, "", _TEXT))
            else:
                parts.append((fir_percent(fir.value), "B", _WARNING if fir.value < 0 else _TEXT))
            figures = f"before: {fir.before} / month  ·  this month{' so far' if fir.so_far else ''}: {fir.attacks}"
            if fir.attacks != shown_attacks:
                figures += " (whole month)"
            if fir.partial:
                figures += f" in {fir.days} day{'' if fir.days == 1 else 's'}"
                if not fir.too_early:
                    figures += f" = {_number(fir.after, 1)} per 30 days"
                    parts.append((" so far" if fir.so_far else " (partial month)", "", _TEXT))
            parts.append((f"   ({figures})", "", _MUTED))
        for text, style, color in parts:
            self.text_style(9, style, color)
            with self.local_context():
                margin, self.c_margin = self.c_margin, 0
                self.cell(self.get_string_width(text), _FIR_HEIGHT, text)
                self.c_margin = margin
        self.ln(_FIR_HEIGHT)

    def month(self, start, first, last, sessions_by_day, attacks_by_day, types, legend, fir):
        """The grid of the month from [start], its totals, its FIR and the curve
        of its stimulation current. Never split: the caller makes sure that
        month_height fits on the page."""
        x0, width = self.l_margin, self.epw / 7
        self.text_style(12, "B", _NAVY)
        self.cell(0, _MONTH_TITLE_HEIGHT, f"{start:%B %Y}", align="C", new_x="LMARGIN", new_y="NEXT")
        y = self.get_y()
        for i, name in enumerate(_WEEKDAYS):
            self.fitted_text(x0 + i * width, y, width, _WEEKDAY_HEIGHT, name, 8.5, "B", _MUTED)
        y += _WEEKDAY_HEIGHT

        days = month_days(start)
        month_sessions, month_attacks = [], []
        for i, day in enumerate(days, start=leading_blanks(start)):
            sessions, attacks = sessions_by_day.get(day, []), attacks_by_day.get(day, [])
            month_sessions += sessions
            month_attacks += attacks
            self.day_cell(
                x0 + i % 7 * width, y + i // 7 * _DAY_HEIGHT, width, day.day,
                sessions, types.day_counts(attacks), first <= day <= last,
            )
        self.set_xy(x0, y + month_weeks(start) * _DAY_HEIGHT + 0.5)
        self.text_style(9, "B")
        by_color = " · ".join(
            f"{t.color_name.lower()}: {n}" for t, n in types.day_counts(month_attacks)
        ) if types.has_types else ""
        self.cell(
            0, _TOTALS_HEIGHT - 0.5,
            f"Sessions: {len(month_sessions)}   |   Attacks: {len(month_attacks)}{f" ({by_color})" if by_color else ""}",
            new_x="LMARGIN", new_y="NEXT",
        )
        self.set_x(x0 + self.c_margin)
        self.fir_line(fir, len(month_attacks))
        blocks = three_day_blocks(start)
        self.current_curve(
            three_day_averages(start, sessions_by_day),
            [f"{a.day}–{b.day} {a:%b}" if a != b else f"{a.day} {a:%b}" for a, b in blocks],
            "Stimulation current. Each point = average current over 3 days", _MONTH_CURVE_HEIGHT,
            [types.day_counts([x for day in month_days(start) if a <= day <= b for x in attacks_by_day.get(day, [])])
             for a, b in blocks],
            legend,
        )

    # Curve of the stimulation current -------------------------------------

    def current_curve(self, values, labels, caption, height, counts, legend):
        """A line through [values] (µA), one per label; None leaves a gap in
        the line. [counts]: for each value the (type, number) of the attacks of
        its period, drawn as the marker of the point, or on the axis where there
        is no value. [legend]: see attack_legend; it comes below the [height],
        which includes the caption. The caller makes sure that
        height + curve_legend_height(legend) fits on the page."""
        x0, y0 = self.l_margin, self.get_y()
        known = [v for v in values if v is not None]
        self.text_style(8.5, color=_MUTED)
        self.cell(self.epw * 0.58, _CURVE_CAPTION, caption)
        if known:
            self.cell(
                0, _CURVE_CAPTION, f"Min average: {_number(min(known))} µA  ·  Max average: {_number(max(known))} µA",
                align="R",
            )
        left, right = x0 + _CURVE_AXIS, x0 + self.epw
        top, bottom = y0 + _CURVE_CAPTION, y0 + height - _CURVE_LABELS
        band = (right - left) / len(values)
        ticks = axis_ticks(min(known), max(known), steps=max(int((bottom - top) / 7), 3)) if known else []

        def y_of(value):
            share = (value - ticks[0]) / (ticks[-1] - ticks[0])
            return bottom - _CURVE_PADDING - share * (bottom - top - 2 * _CURVE_PADDING)

        points = [None if v is None else (left + (i + 0.5) * band, y_of(v)) for i, v in enumerate(values)]
        with self.local_context(draw_color=_CURVE_GRID, line_width=0.1):
            for tick in ticks:
                self.line(left, y_of(tick), right, y_of(tick))
            for i in range(len(values)):
                x = left + (i + 0.5) * band
                self.line(x, top, x, bottom)
        with self.local_context(draw_color=_MUTED, line_width=0.25):
            self.line(left, top, left, bottom)
            self.line(left, bottom, right, bottom)
        for tick in ticks:
            self.fitted_text(x0, y_of(tick) - 1.6, _CURVE_AXIS - 0.5, 3.2, f"{_number(tick, 6)} µA", 7.5, align="R")
        for i, label in enumerate(labels):
            self.fitted_text(left + i * band, bottom + 0.6, band, 3.6, label, 7.5)
        if not known:
            self.fitted_text(
                left, (top + bottom) / 2 - 2, right - left, 4, "No stimulation current recorded", 8.5, color=_MUTED,
            )
        with self.local_context(draw_color=_NAVY, line_width=0.5):
            for a, b in zip(points, points[1:]):
                if a and b:
                    self.line(*a, *b)
        # Everything at a point stays inside its band, so neighbours never overlap
        markers, numbers = [], []
        for i, (point, by_type) in enumerate(zip(points, counts)):
            lines = [(point, p) for p in points[max(i - 1, 0):i + 2] if point and p and p != point]
            if not by_type:
                continue
            x, y = point or (left + (i + 0.5) * band, bottom - _ATTACKS_RADIUS)
            markers.append((x, y, by_type))
            area = (x - band / 2 + 0.2, top, x + band / 2 - 0.2, bottom)
            total = str(sum(n for _, n in by_type))
            self.text_style(_ATTACKS_NUMBER[0], "B")
            size = (min(self.get_string_width(total) + 0.4, band - 0.5), _ATTACKS_NUMBER[1])
            number = free_box((x, y), size, area, lines) or centered_box((x, y), size)
            numbers.append((number, total))
        with self.local_context(fill_color=_NAVY, draw_color=(255, 255, 255), line_width=0.3):
            for point, by_type in zip(points, counts):
                if point and not by_type:
                    self.circle(*point, _POINT_RADIUS, style="DF")
        for x, y, by_type in markers:
            self.attacks_marker(x, y, _ATTACKS_RADIUS, by_type)
        for (x1, y1, x2, y2), total in numbers:
            self.fitted_text(x1, y1, x2 - x1, y2 - y1, total, _ATTACKS_NUMBER[0], "B")
        on_axis = any(by_type and not point for point, by_type in zip(points, counts))
        self._curve_legend(x0, y0 + height, legend, on_axis)
        self.set_xy(x0, y0 + height + curve_legend_height(legend))

    def attacks_marker(self, x, y, radius, by_type):
        """A circle around (x, y) split between the (type, number) pairs,
        clockwise from the top, with a thin dark outline."""
        total, done = sum(n for _, n in by_type), 0
        box = (x - radius, y - radius, 2 * radius)
        for attack_type, n in by_type:
            with self.local_context(fill_color=f"#{attack_type.color}"):
                if n == total:
                    self.circle(x, y, radius, style="F")
                else:
                    self.solid_arc(*box, 360 * done / total - 90, 360 * (done + n) / total - 90, style="F")
            done += n
        if len(by_type) > 1:
            # Thinner next to a very small slice, which they would cover
            smallest = 2 * math.pi * radius * min(n for _, n in by_type) / total
            with self.local_context(draw_color=(255, 255, 255), line_width=min(0.2, smallest * 0.3)):
                done = 0
                for _, n in by_type:
                    angle = 2 * math.pi * done / total
                    self.line(x, y, x + radius * math.sin(angle), y - radius * math.cos(angle))
                    done += n
        with self.local_context(draw_color=_TEXT, line_width=0.15):
            self.circle(x, y, radius, style="D")

    def _curve_legend(self, x0, y0, legend, on_axis):
        """The types of the markers, then what a marker means, in the lines
        curve_legend_height counts on: long names make the font smaller."""
        texts = [label for _, label in legend]
        texts.append(
            (_CURVE_LEGEND_TEXT if len(legend) > 1 else _CURVE_LEGEND_TEXT_ONE_COLOR)
            + (_CURVE_LEGEND_TEXT_AXIS if on_axis else "")
        )
        lines = round(curve_legend_height(legend) / _CURVE_LEGEND_LINE)
        swatch, gap, size = 3.4, 3, 7.5
        while True:
            self.text_style(size, color=_TEXT)
            places, x, line = [], 0, 0
            for i, text in enumerate(texts):
                width = self.get_string_width(text) + (swatch if i < len(legend) else 0)
                if x and x + width > self.epw - 2 * self.c_margin:
                    x, line = 0, line + 1
                places.append((x0 + self.c_margin + x, y0 + line * _CURVE_LEGEND_LINE))
                x += width + gap
            if line < lines or size <= 5:
                break
            size -= 0.25
        for i, (text, (x, y)) in enumerate(zip(texts, places)):
            if i < len(legend):
                self.attacks_marker(x + 1.4, y + _CURVE_LEGEND_LINE / 2, 1.2, [(legend[i][0], 1)])
                x += swatch
            self.text_style(size, color=_TEXT if i < len(legend) else _MUTED)
            with self.local_context():
                self.set_xy(x - self.c_margin, y)
                self.cell(self.get_string_width(text) + 2 * self.c_margin, _CURVE_LEGEND_LINE, text)

    def calendar_legend(self, has_outside_days, legend):
        def fill_swatch(fill):
            return lambda x, y: self.box(x, y, 3.6, 3.6, fill)

        def type_swatch(attack_type):
            return lambda x, y: self.type_box(attack_type, x, y, 3.6, 3.6)

        items = [
            (fill_swatch(_SESSION_FILL), "Session day"),
            *((type_swatch(t), label) for t, label in legend),
            (None, "Small bottom number: stimulation current in µA (— = not recorded)"),
        ]
        if has_outside_days:
            items.append((fill_swatch(_OUTSIDE_FILL), "Outside the report period"))
        self.ln(1)
        for draw, text in items:
            self.text_style(8.5, color=_TEXT)
            swatch = 5 if draw else 0
            width = swatch + self.get_string_width(text) + 2 * self.c_margin
            if self.get_x() + width > self.w - self.r_margin:
                self.ln(_LEGEND_LINE)
            x, y = self.get_x(), self.get_y()
            if draw:
                draw(x + self.c_margin, y + 0.7)
            self.set_xy(x + swatch, y)
            self.cell(width - swatch, _LEGEND_LINE, text)
            self.set_x(x + width + 2)
        self.ln(_LEGEND_LINE)


def month_days(start):
    return [start + timedelta(days=i) for i in range(monthrange(start.year, start.month)[1])]


def leading_blanks(start) -> int:
    """Empty cells before the 1st: weeks start on Saturday (weekday 5)."""
    return (start.weekday() + 2) % 7


def month_weeks(start) -> int:
    return math.ceil((leading_blanks(start) + len(month_days(start))) / 7)


def month_height(start, legend) -> float:
    return (
        _MONTH_TITLE_HEIGHT + _WEEKDAY_HEIGHT + month_weeks(start) * _DAY_HEIGHT + _TOTALS_HEIGHT + _FIR_HEIGHT
        + _MONTH_CURVE_HEIGHT + curve_legend_height(legend)
    )


def attack_legend(types, attacks):
    """[(type, label)] of the colors attacks are drawn in, most severe first"""
    return [(t, t.label) for t in types.legend_for(attacks)]


def curve_legend_height(legend) -> float:
    return (1 if len(legend) < 2 else 2) * _CURVE_LEGEND_LINE


def centered_box(center, size):
    """(x1, y1, x2, y2) of a text of [size] just above the marker."""
    (x, y), (width, height) = center, size
    top = y - _ATTACKS_RADIUS - 0.3 - height
    return x - width / 2, top, x + width / 2, top + height


def free_box(center, size, area, lines):
    """The place nearest to centered_box that is inside [area] and touches
    neither the marker at [center] nor the [lines]; None if there is none."""
    x1, y1, x2, y2 = centered_box(center, size)
    (cx, cy), step = center, 0.5
    moves = sorted(
        ((i * step, j * step) for i in range(-16, 17) for j in range(-24, 25)),
        # Below the marker only if there is no place above it
        key=lambda m: (m[1] > 2 * _ATTACKS_RADIUS, math.hypot(*m), m),
    )
    for dx, dy in moves:
        box = (x1 + dx, y1 + dy, x2 + dx, y2 + dy)
        if box[0] < area[0] or box[1] < area[1] or box[2] > area[2] or box[3] > area[3]:
            continue
        near = (min(max(cx, box[0]), box[2]), min(max(cy, box[1]), box[3]))
        if math.dist(near, center) < _ATTACKS_RADIUS + 0.2:
            continue
        if not any(line_crosses(a, b, box) for a, b in lines):
            return box
    return None


def line_crosses(a, b, box, margin=0.35) -> bool:
    """Whether the line from [a] to [b] comes within [margin] of [box]."""
    start, end = 0.0, 1.0
    for axis in (0, 1):
        low, high, delta = box[axis] - margin, box[axis + 2] + margin, b[axis] - a[axis]
        if abs(delta) < 1e-9:
            if not low <= a[axis] <= high:
                return False
            continue
        enter, leave = sorted(((low - a[axis]) / delta, (high - a[axis]) / delta))
        start, end = max(start, enter), min(end, leave)
    return start <= end


def three_day_blocks(start):
    """(first, last) day of the ten points of a month: 1–3, 4–6, ... 25–27 and
    28 to the end of the month."""
    days = month_days(start)
    return [(days[i], days[i + 2] if i < 27 else days[-1]) for i in range(0, 28, 3)]


def three_day_averages(start, sessions_by_day):
    """The average current of the days with a recorded current in each block,
    None without any. A day counts once, with its latest recorded current (more
    than one session on a day exists only in older data)."""
    averages = []
    for first, last in three_day_blocks(start):
        days = [
            [float(s.stimulation_current) for s in sessions_by_day.get(day, []) if s.stimulation_current is not None]
            for day in month_days(start) if first <= day <= last
        ]
        averages.append(_average([currents[-1] for currents in days if currents]))
    return averages


def axis_ticks(low, high, steps=3) -> list[float]:
    """Round values from below [low] to above [high], at most [steps] + 2
    intervals. Nearly equal values do not fill the height: it would look like a big change."""
    span = max(high - low, high * 0.1)
    power = 10 ** math.floor(math.log10(span / steps))
    step = next(m * power for m in (1, 2, 2.5, 5, 10) if m * power >= span / steps * 0.999)
    first, last = math.floor(low / step + 1e-9), math.ceil(high / step - 1e-9)
    if last - first < 2:
        first, last = max(first - 1, 0), last + 1
    return [i * step for i in range(first, last + 1)]


def is_longer_than_a_month(first, last) -> bool:
    following = (first.replace(day=1) + timedelta(days=32)).replace(day=1)
    return last >= following.replace(day=min(first.day, monthrange(following.year, following.month)[1]))


# ---------------------------------------------------------------------------
# Content
# ---------------------------------------------------------------------------

def build_case_pdf_bytes(case, date_from=None, date_to=None) -> bytes:
    """The report for [case]. The statistics and visits are limited to the
    inclusive local dates [date_from, date_to] (None = open-ended); the
    details always describe the whole case."""
    own = diagnosis_of(case.diagnosis_type).pdf(case, date_from, date_to)
    if own is not None:
        return own
    sessions, attacks, visits = case_records(case, date_from, date_to)
    first, last = report_bounds(case, sessions, attacks, date_from, date_to)
    is_range = bool(date_from or date_to)
    pdf = _new_report(case, first, last, is_range)

    _details_section(pdf, case)
    types = AttackTypes(case)
    fir = CaseFir(case)
    _statistics_section(pdf, case, sessions, attacks, types, first, last, fir)
    _calendar_section(pdf, sessions, attacks, types, first, last, fir)
    _visits_section(pdf, visits, is_range)
    return bytes(pdf.output())


def _new_report(case, first, last, is_range) -> _Report:
    """The document with the title of the first page."""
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
    if is_range:
        period = f"{_date(first)} to {_date(last)}"
    else:
        period = f"all time ({_date(first)} to {_date(last)})"
    pdf.note(
        f"Case #{case.pk} · {case.get_diagnosis_type_display()} · Statistics and visits: {period}"
    )
    pdf.ln(2)
    return pdf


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
        rows.append(("Seizure types (most severe first)", "\n".join(
            f"{t.color_name}: {t.label}" for t in AttackTypes(case).assigned
        )))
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


def _sessions_total(sessions):
    """The number, and the days whose session was recorded a day later."""
    late = [_date(timezone.localdate(s.session_date)) for s in sessions if s.logged_late]
    return f"{len(sessions)} ({len(late)} logged late: {', '.join(late)})" if late else len(sessions)


def _statistics_section(pdf, case, sessions, attacks, types, first, last, fir):
    is_migraine = case.diagnosis_type == DiagnosisType.MIGRAINE
    shown = types.shown_for(attacks)
    weekly, monthly = weekly_and_monthly_rows(first, last, sessions, attacks, types, shown)
    durations = [a.duration_seconds for a in attacks]
    currents = [float(s.stimulation_current) for s in sessions if s.stimulation_current is not None]
    # Per month over the days so far, as in the Excel export
    days = max((min(last, timezone.localdate()) - first).days + 1, 1)
    per_month = _number(len(attacks) / (days / 30.44), 1)
    if case.monthly_episode_count is not None:
        per_month += f" (before treatment: {case.monthly_episode_count})"
    confirmed, past = _confirmed_days(case, first, last)

    def microamps(value):
        return f"{_number(value)} µA" if value is not None else "—"

    duration = _duration(_average(durations))
    if durations:
        duration += f" (range {_duration(min(durations))} – {_duration(max(durations))})"

    pdf.section("Statistics")
    pdf.subsection("Period summary", f"{_date(first)} to {_date(last)}")
    rows = [
        ("Sessions", _sessions_total(sessions)),
        ("Attacks", len(attacks)),
        ("Average attacks / month", per_month),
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

    if shown:
        pdf.subsection("Attacks by seizure type", "Colors chosen by the doctor, most severe first")
        pdf.type_list(shown, types.counts(attacks, shown), len(attacks))

    # A column per type is headed by its color, as in the list above;
    # the names are too long. The columns with figures get the width.
    type_titles = [t.color_name if t.severity else t.label.split(" (")[0] for t in shown]
    type_styles = {
        title: FontFace(emphasis="BOLD", color=f"#{t.text_color}", fill_color=f"#{t.color}")
        for title, t in zip(type_titles, shown)
    }

    def table(rows, first_title, first_width, label, firs=()):
        headers = [first_title, "Sessions", "Attacks", *type_titles, "Avg current (µA)", "Min current (µA)",
                   "Max current (µA)", "Avg attack duration"]
        widths = [first_width, 18, 16, *(11 if t.severity else 22 for t in shown), 19, 19, 19, 22]
        if is_migraine:
            headers.append("Avg severity (1–10)")
            widths.append(18)
        if firs:
            headers.append("FIR")
            widths.append(17)
        body = []
        for i, (start, end, n_sessions, n_attacks, *by_type, avg, low, high, minutes, severity) in enumerate(rows):
            row = [label(start, end), n_sessions, n_attacks, *by_type,
                   _number(avg), _number(low), _number(high), _duration(minutes * 60 if minutes is not None else None)]
            if is_migraine:
                row.append(f"{severity:.1f}" if severity is not None else "")
            if firs:
                month = firs[i]
                if month is None or not month.before:
                    row.append("")
                elif month.too_early:
                    row.append(FIR_TOO_EARLY)
                else:
                    row.append(fir_percent(month.value) + ("*" if month.partial else ""))
            body.append(row)
        pdf.grid(headers, body, widths, header_styles=type_styles, **({"size": 7, "side_padding": 0.6} if shown else {}))

    pdf.subsection("Per month", (
        f"Frequency Improvement Rate: {FIR_FORMULA}  ·  * partial month: attacks ÷ days × 30 (min. {MIN_DAYS} days)" if fir.before else f"FIR: {FIR_NOT_SET}"
    ))
    table(monthly, "Month", 24, lambda start, end: start.strftime("%b %Y"), [fir.month(row[0]) for row in monthly])
    _yearly_curve(pdf, [(row[0], row[4 + len(shown)]) for row in monthly], attacks, types, first, last)
    pdf.subsection("Per week", "Weeks run from Saturday to Friday")
    table(weekly, "Week", 36, lambda start, end: f"{_date(start)} – {end:%m-%d}")


def _yearly_curve(pdf, months, attacks, types, first, last):
    """[months]: (first day, average current) of each month of the report."""
    if not is_longer_than_a_month(first, last):
        return
    if not attacks and all(average is None for _, average in months):
        return
    legend = attack_legend(types, attacks)
    by_month = defaultdict(list)
    for attack in attacks:
        day = timezone.localdate(attack.occurred_at)
        by_month[day.year, day.month].append(attack)
    shown = months[-_YEAR_CURVE_MONTHS:]
    caption = "" if shown == months else (
        f"The report covers {len(months)} calendar months; the latest {len(shown)} are shown"
    )
    if pdf.will_page_break(16 + _YEAR_CURVE_HEIGHT + curve_legend_height(legend)):
        pdf.add_page()
    pdf.subsection("Stimulation current by month", caption)
    pdf.current_curve(
        [average for _, average in shown], [f"{start:%b %Y}" for start, _ in shown],
        "Each point = monthly average (all sessions of the month)", _YEAR_CURVE_HEIGHT,
        [types.day_counts(by_month[start.year, start.month]) for start, _ in shown], legend,
    )


def _by_local_day(records, field):
    days = defaultdict(list)
    for record in records:
        days[timezone.localdate(getattr(record, field))].append(record)
    return days


def _calendar_section(pdf, sessions, attacks, types, first, last, fir):
    """One grid with its curve per month of [first, last], two on a page."""
    sessions_by_day = _by_local_day(sessions, "session_date")
    attacks_by_day = _by_local_day(attacks, "occurred_at")
    months = calendar_months(first, last)
    legend = attack_legend(types, attacks)
    has_outside_days = first != months[0][0] or last != months[-1][1]

    pdf.add_page()  # so that the months pair up
    pdf.section("Session Calendar")
    for i, (start, _) in enumerate(months):
        if i and pdf.will_page_break(_MONTH_GAP + month_height(start, legend)):
            pdf.add_page()
        elif i:
            pdf.ln(_MONTH_GAP)
        pdf.month(start, first, last, sessions_by_day, attacks_by_day, types, legend, fir.month(start))
        if i == 0:
            pdf.calendar_legend(has_outside_days, legend)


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
