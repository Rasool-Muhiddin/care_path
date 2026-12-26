"""The category of an attack, the only definition in the backend.

Every attack is in exactly one category:
- Short: under SHORT_ATTACK_SECONDS, whether or not the patient called it milder.
- Milder: the patient called it milder than usual, and it is not short.
- Normal: everything else, also attacks logged before the milder question
  existed (is_milder is None).
Without a recorded duration only the patient's answer counts.

The app has the same rule in lib/core/attacks/attack_category.dart. Both are
tested against cases/testdata/attack_categories.json.
"""

from collections import Counter
from enum import Enum

SHORT_ATTACK_SECONDS = 10


class AttackCategory(Enum):
    """In display order. Colors are RRGGBB; text_color is readable on color."""

    NORMAL = ("normal", "Normal", "C62828", "FFFFFF")
    MILDER = ("milder", "Milder", "F97316", "111827")
    SHORT = ("short", "Short", "FDD835", "111827")

    def __init__(self, key, label, color, text_color):
        self.key = key
        self.label = label
        self.color = color
        self.text_color = text_color


def attack_category(is_milder, duration_seconds) -> AttackCategory:
    if duration_seconds is not None and duration_seconds < SHORT_ATTACK_SECONDS:
        return AttackCategory.SHORT
    return AttackCategory.MILDER if is_milder else AttackCategory.NORMAL


def category_counts(attacks) -> list[int]:
    """How many of [attacks] are in each category, in AttackCategory order."""
    counts = Counter(a.category for a in attacks)
    return [counts[c] for c in AttackCategory]
