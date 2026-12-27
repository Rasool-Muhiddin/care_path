import json
from pathlib import Path

from django.test import SimpleTestCase

from .attack_types import (
    GREY, GREY_TEXT, MAX_SEIZURE_TYPES, REMOVED_LABEL, UNCLASSIFIED_LABEL, UNCLASSIFIED_LABEL_LONG,
    AttackTypes, SeverityColor, assign_colors,
)
from .models import AttackEvent, Case

SHARED = json.loads((Path(__file__).parent / "testdata/seizure_colors.json").read_text(encoding="utf-8"))


def colors(**codes):
    """colors(black="generalized_tc", ...) as Case.seizure_type_colors"""
    return [{"code": code, "color": color} for color, code in codes.items()]


def case(diagnosis="epilepsy", **codes):
    return Case(diagnosis_type=diagnosis, seizure_type_colors=colors(**codes))


class AttackTypesTests(SimpleTestCase):
    """test/attack_type_test.dart checks the app against the same file."""

    def test_same_colors_as_the_shared_file(self):
        self.assertEqual(
            [{"key": c.key, "label": c.label, "color": c.color, "text_color": c.text_color} for c in SeverityColor],
            SHARED["colors"],
        )
        self.assertEqual({"color": GREY, "text_color": GREY_TEXT}, SHARED["grey"])
        self.assertEqual(
            {"unclassified": UNCLASSIFIED_LABEL, "unclassified_when_selected": UNCLASSIFIED_LABEL_LONG,
             "removed": REMOVED_LABEL}, SHARED["labels"],
        )
        self.assertEqual(MAX_SEIZURE_TYPES, 5)

    def test_the_current_color_of_the_type(self):
        attack = AttackEvent(seizure_type="typical_absence")
        types = AttackTypes(case(green="typical_absence", red="focal_impaired", black="generalized_tc"))
        self.assertEqual([t.color_name for t in types.assigned], ["Black", "Red", "Green"])  # by severity
        self.assertEqual((types.of(attack).severity, types.of(attack).color_name), (5, "Green"))
        changed = AttackTypes(case(black="generalized_tc", yellow="typical_absence")).of(attack)
        self.assertEqual((changed.severity, changed.color_name, changed.label), (3, "Yellow", "Typical absence seizure"))

    def test_codes_without_colors(self):
        """App versions up to 0.1.16: known types keep their color, new ones
        get the first free color."""
        current = colors(black="a", red="b", green="c")
        self.assertEqual(assign_colors(["c", "b", "a"], current), current)
        self.assertEqual(assign_colors(["new", "c", "b", "a"], current), colors(black="a", red="b", yellow="new", green="c"))
        self.assertEqual(assign_colors(["c", "x", "y"], current), colors(black="x", red="y", green="c"))
        self.assertEqual(assign_colors(["a", "b"], None), colors(black="a", red="b"))

    def test_grey_for_removed_and_missing_types(self):
        types = AttackTypes(case(black="typical_absence"))
        removed, missing = AttackEvent(seizure_type="generalized_tc"), AttackEvent()
        self.assertEqual((types.of(removed).label, types.of(removed).color), ("Removed type", GREY))
        self.assertEqual((types.of(missing).label, types.of(missing).color), ("Unclassified", GREY))
        self.assertEqual([t.label for t in types.shown_for([missing])], ["Typical absence seizure", "Unclassified"])
        shown = types.shown_for([missing, removed])
        self.assertEqual([t.label for t in shown], ["Typical absence seizure", "Unclassified", "Removed type"])
        attacks = [removed, missing, missing, AttackEvent(seizure_type="typical_absence")]
        self.assertEqual(types.counts(attacks, shown), [1, 2, 1])

    def test_seizure_type_called_unclassified_is_not_the_grey_one(self):
        types = AttackTypes(case(black="unclassified"))
        chosen, missing = types.of(AttackEvent(seizure_type="unclassified")), types.of(AttackEvent())
        self.assertEqual((chosen.label, chosen.color_name), ("Unclassified", "Black"))
        self.assertEqual((missing.label, missing.color_name), ("Unclassified (no type recorded)", "Grey"))

    def test_migraine_has_no_types(self):
        types = AttackTypes(case(diagnosis="migraine"))
        self.assertEqual((types.assigned, types.shown_for([AttackEvent()])), ([], []))
