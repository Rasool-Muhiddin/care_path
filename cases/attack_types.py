"""Seizure types and their colors: the only definition in the backend.

The doctor gives each seizure type of an epilepsy case its own color
(Case.seizure_type_colors, at most one type per color). The colors have a fixed
severity: red = most severe ... green = least severe, so a patient whose
third type is mild can have red, yellow and green. Every list of types is in
that order. The patient picks a color when logging an attack and the attack
stores the type's code (AttackEvent.seizure_type), never the color: changing a
type's color therefore also recolors its earlier attacks.

Up to app version 0.1.19 there was a fifth color, black, above red. Migration
0027 gave the cases that used it other colors (without_black).

The patient never sees the names of the types, only the colors, each with the
doctor's own words for it (the optional "patient_description" of a type).

Attacks without a type are "Unclassified", attacks whose type the doctor has
since removed from the case are "Removed type"; both are grey. Migraine cases
have no types at all.

The app has the same rules in lib/core/attacks/. Both are tested against
cases/testdata/seizure_colors.json.
"""

from collections import Counter
from dataclasses import dataclass
from enum import Enum


class SeverityColor(Enum):
    """Most severe first. Colors are RRGGBB; text_color is readable on color."""

    RED = ("Red", "D32F2F", "FFFFFF")
    YELLOW = ("Yellow", "FDD835", "111827")
    BLUE = ("Blue", "2563EB", "FFFFFF")
    GREEN = ("Green", "22C55E", "111827")

    def __init__(self, label, color, text_color):
        self.label = label
        self.color = color
        self.text_color = text_color

    @property
    def key(self) -> str:
        """As stored and in the API: "red" ... "green"."""
        return self.name.lower()


COLOR_KEYS = tuple(c.key for c in SeverityColor)  # most severe first
MAX_SEIZURE_TYPES = len(COLOR_KEYS)  # one type per color
REMOVED_COLOR = "black"  # still offered by app versions up to 0.1.19
MAX_PATIENT_DESCRIPTION = 200  # characters; the app has the same limit (seizure_type.dart)

GREY_LABEL, GREY, GREY_TEXT = "Grey", "8B95A5", "111827"
UNCLASSIFIED_LABEL = "Unclassified"
# Used when the doctor selected the seizure type that is itself called "Unclassified"
UNCLASSIFIED_LABEL_LONG = "Unclassified (no type recorded)"
REMOVED_LABEL = "Removed type"


@dataclass(frozen=True)
class AttackType:
    """What an attack is shown as. severity: 1 = red, the most severe, ...
    4 = green; None = grey."""

    label: str
    severity: int | None
    color_name: str
    color: str
    text_color: str


def by_severity(type_colors) -> list[dict]:
    """Case.seizure_type_colors, most severe color first."""
    return sorted(type_colors or [], key=lambda item: COLOR_KEYS.index(item["color"]))


def without_black(type_colors) -> list[dict]:
    """[type_colors] with the colors migration 0027 gave the cases that used
    black: the same order of severity, colored from red down."""
    if len(type_colors) > MAX_SEIZURE_TYPES:
        raise ValueError("More types than colors")
    order = (REMOVED_COLOR, *COLOR_KEYS)
    ordered = sorted(type_colors, key=lambda item: order.index(item["color"]))
    return [{**item, "color": color} for item, color in zip(ordered, COLOR_KEYS)]


def without_description(type_colors) -> list[dict]:
    """The types of a case that the patient sees as a color only."""
    return [item for item in type_colors or [] if not item.get("patient_description")]


def assign_colors(codes, current) -> list[dict]:
    """Colors for a list of codes sent without colors (app versions up to
    0.1.16): types already in [current] keep their color, each new type gets
    the first free color, most severe first."""
    kept = {item["code"]: item["color"] for item in current or [] if item["code"] in codes}
    free = iter(key for key in COLOR_KEYS if key not in kept.values())
    return by_severity([{"code": code, "color": kept.get(code) or next(free)} for code in codes])


def keep_descriptions(type_colors, current) -> list[dict]:
    """[type_colors] as sent by an app: a type sent without
    "patient_description" (every app up to 0.1.18; later ones when the doctor
    did not change it) keeps the one it has in [current]. "" removes it."""
    stored = {item["code"]: item.get("patient_description", "") for item in current or []}
    return [{"patient_description": stored.get(item["code"], ""), **item} for item in type_colors]


def case_type_codes(case) -> list[str]:
    """The seizure type codes a patient of [case] can choose, most severe first."""
    return [i["code"] for i in by_severity(case.seizure_type_colors)] if case.diagnosis_type == "epilepsy" else []


class AttackTypes:
    """The attack types of one case, with their current colors."""

    def __init__(self, case):
        from .models import SeizureType

        labels = dict(SeizureType.choices)
        self.has_types = case.diagnosis_type == "epilepsy"
        self._by_code = {}
        for item in by_severity(case.seizure_type_colors) if self.has_types else []:
            code, color = item["code"], SeverityColor[item["color"].upper()]
            self._by_code[code] = AttackType(
                labels.get(code, code), COLOR_KEYS.index(color.key) + 1, color.label, color.color, color.text_color,
            )
        self.assigned = list(self._by_code.values())
        taken = UNCLASSIFIED_LABEL in (t.label for t in self.assigned)
        self.unclassified = AttackType(
            UNCLASSIFIED_LABEL_LONG if taken else UNCLASSIFIED_LABEL, None, GREY_LABEL, GREY, GREY_TEXT,
        )
        self.removed = AttackType(REMOVED_LABEL, None, GREY_LABEL, GREY, GREY_TEXT)

    def of(self, attack) -> AttackType:
        if not attack.seizure_type:
            return self.unclassified
        return self._by_code.get(attack.seizure_type, self.removed)

    def shown_for(self, attacks) -> list[AttackType]:
        """The types a table or legend lists: the case's types, "Unclassified",
        and "Removed type" only when one of [attacks] has it. [] for migraine."""
        if not self.has_types:
            return []
        shown = [*self.assigned, self.unclassified]
        if any(self.of(a) == self.removed for a in attacks):
            shown.append(self.removed)
        return shown

    def day_counts(self, attacks) -> list[tuple[AttackType, int]]:
        """A calendar day: (type, count) of the types that occurred, by
        severity, then one grey count of all attacks without a current type."""
        counts = Counter(t if t.severity else self.unclassified for t in map(self.of, attacks))
        return [(t, counts[t]) for t in (*self.assigned, self.unclassified) if counts[t]]

    def counts(self, attacks, shown) -> list[int]:
        """How many of [attacks] are of each type in [shown]."""
        counts = Counter(self.of(a) for a in attacks)
        return [counts[t] for t in shown]
