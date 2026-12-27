import json
from pathlib import Path

from django.test import SimpleTestCase

from .attack_types import (
    GREY, GREY_TEXT, MAX_SEIZURE_TYPES, RANK_COLORS, REMOVED_LABEL, UNCLASSIFIED_LABEL, UNCLASSIFIED_LABEL_LONG,
    AttackTypes,
)
from .models import AttackEvent, Case

SHARED = json.loads((Path(__file__).parent / "testdata/seizure_colors.json").read_text(encoding="utf-8"))


def case(*seizure_types, diagnosis="epilepsy"):
    return Case(diagnosis_type=diagnosis, seizure_types=list(seizure_types))


class AttackTypesTests(SimpleTestCase):
    """test/attack_type_test.dart checks the app against the same file."""

    def test_same_colors_as_the_shared_file(self):
        self.assertEqual(
            [{"label": c.label, "color": c.color, "text_color": c.text_color} for c in RANK_COLORS], SHARED["ranks"],
        )
        self.assertEqual({"color": GREY, "text_color": GREY_TEXT}, SHARED["grey"])
        self.assertEqual(
            {"unclassified": UNCLASSIFIED_LABEL, "unclassified_when_ranked": UNCLASSIFIED_LABEL_LONG,
             "removed": REMOVED_LABEL}, SHARED["labels"],
        )
        self.assertEqual(MAX_SEIZURE_TYPES, 5)

    def test_colors_follow_the_current_ranking(self):
        attack = AttackEvent(seizure_type="generalized_tc")
        first = AttackTypes(case("generalized_tc", "typical_absence")).of(attack)
        self.assertEqual((first.rank, first.color_name, first.label), (1, "Black", "Generalized tonic clonic seizure"))
        second = AttackTypes(case("typical_absence", "generalized_tc")).of(attack)
        self.assertEqual((second.rank, second.color_name), (2, "Red"))

    def test_grey_for_removed_and_missing_types(self):
        types = AttackTypes(case("typical_absence"))
        removed, missing = AttackEvent(seizure_type="generalized_tc"), AttackEvent()
        self.assertEqual((types.of(removed).label, types.of(removed).color), ("Removed type", GREY))
        self.assertEqual((types.of(missing).label, types.of(missing).color), ("Unclassified", GREY))
        self.assertEqual([t.label for t in types.shown_for([missing])], ["Typical absence seizure", "Unclassified"])
        shown = types.shown_for([missing, removed])
        self.assertEqual([t.label for t in shown], ["Typical absence seizure", "Unclassified", "Removed type"])
        attacks = [removed, missing, missing, AttackEvent(seizure_type="typical_absence")]
        self.assertEqual(types.counts(attacks, shown), [1, 2, 1])

    def test_seizure_type_called_unclassified_is_not_the_grey_one(self):
        types = AttackTypes(case("unclassified"))
        chosen, missing = types.of(AttackEvent(seizure_type="unclassified")), types.of(AttackEvent())
        self.assertEqual((chosen.label, chosen.color_name), ("Unclassified", "Black"))
        self.assertEqual((missing.label, missing.color_name), ("Unclassified (no type recorded)", "Grey"))

    def test_migraine_has_no_types(self):
        types = AttackTypes(case(diagnosis="migraine"))
        self.assertEqual((types.ranked, types.shown_for([AttackEvent()])), ([], []))
