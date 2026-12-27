"""Seizure types ranked by severity and their colors: the only definition in
the backend.

The doctor orders the seizure types of an epilepsy case from the most severe
to the least severe (Case.seizure_types, at most MAX_SEIZURE_TYPES). The rank
gives the color: 1 = black ... 5 = green. The patient picks a color when
logging an attack and the attack stores the type's code
(AttackEvent.seizure_type), never the color: re-ranking a case therefore also
recolors its earlier attacks.

Attacks without a type are "Unclassified", attacks whose type the doctor has
since removed from the case are "Removed type"; both are grey. Migraine cases
have no types at all.

The app has the same rules in lib/core/attacks/attack_type.dart. Both are
tested against cases/testdata/seizure_colors.json.
"""

from collections import Counter
from dataclasses import dataclass
from enum import Enum


class SeverityColor(Enum):
    """Most severe first. Colors are RRGGBB; text_color is readable on color."""

    BLACK = ("Black", "111111", "FFFFFF")
    RED = ("Red", "D32F2F", "FFFFFF")
    YELLOW = ("Yellow", "FDD835", "111827")
    BLUE = ("Blue", "2563EB", "FFFFFF")
    GREEN = ("Green", "22C55E", "111827")

    def __init__(self, label, color, text_color):
        self.label = label
        self.color = color
        self.text_color = text_color


RANK_COLORS = tuple(SeverityColor)
MAX_SEIZURE_TYPES = len(RANK_COLORS)

GREY_LABEL, GREY, GREY_TEXT = "Grey", "8B95A5", "111827"
UNCLASSIFIED_LABEL = "Unclassified"
# Used when the doctor ranked the seizure type that is itself called "Unclassified"
UNCLASSIFIED_LABEL_LONG = "Unclassified (no type recorded)"
REMOVED_LABEL = "Removed type"


@dataclass(frozen=True)
class AttackType:
    """What an attack is shown as. rank: 1 = most severe, None = grey."""

    label: str
    rank: int | None
    color_name: str
    color: str
    text_color: str


def ranked_codes(case) -> list[str]:
    """The seizure type codes a patient of [case] can choose, most severe first."""
    return list(case.seizure_types or [])[:MAX_SEIZURE_TYPES] if case.diagnosis_type == "epilepsy" else []


class AttackTypes:
    """The attack types of one case, from its current ranking."""

    def __init__(self, case):
        from .models import SeizureType

        labels = dict(SeizureType.choices)
        self.has_types = case.diagnosis_type == "epilepsy"
        self._by_code = {
            code: AttackType(labels.get(code, code), rank, color.label, color.color, color.text_color)
            for rank, (code, color) in enumerate(zip(ranked_codes(case), RANK_COLORS), start=1)
        }
        self.ranked = list(self._by_code.values())
        taken = UNCLASSIFIED_LABEL in (t.label for t in self.ranked)
        self.unclassified = AttackType(
            UNCLASSIFIED_LABEL_LONG if taken else UNCLASSIFIED_LABEL, None, GREY_LABEL, GREY, GREY_TEXT,
        )
        self.removed = AttackType(REMOVED_LABEL, None, GREY_LABEL, GREY, GREY_TEXT)

    def of(self, attack) -> AttackType:
        if not attack.seizure_type:
            return self.unclassified
        return self._by_code.get(attack.seizure_type, self.removed)

    def shown_for(self, attacks) -> list[AttackType]:
        """The types a table or legend lists: the ranked ones, "Unclassified",
        and "Removed type" only when one of [attacks] has it. [] for migraine."""
        if not self.has_types:
            return []
        shown = [*self.ranked, self.unclassified]
        if any(self.of(a) == self.removed for a in attacks):
            shown.append(self.removed)
        return shown

    def day_counts(self, attacks) -> list[tuple[AttackType, int]]:
        """A calendar day: (type, count) of the types that occurred, by rank,
        then one grey count of all attacks without a current type."""
        counts = Counter(t if t.rank else self.unclassified for t in map(self.of, attacks))
        return [(t, counts[t]) for t in (*self.ranked, self.unclassified) if counts[t]]

    def counts(self, attacks, shown) -> list[int]:
        """How many of [attacks] are of each type in [shown]."""
        counts = Counter(self.of(a) for a in attacks)
        return [counts[t] for t in shown]
