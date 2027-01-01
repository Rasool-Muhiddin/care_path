import json
from pathlib import Path

from django.test import SimpleTestCase

from .attack_types import MAX_SEIZURE_TYPES, AttackTypes, SeverityColor, assign_colors
from .models import AttackEvent, Case

SHARED = json.loads((Path(__file__).parent / "testdata/seizure_colors.json").read_text(encoding="utf-8"))


def colors(**codes):
    """colors(red="generalized_tc", ...) as Case.seizure_type_colors"""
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
        for diagnosis, key in (("epilepsy", "no_type"), ("migraine", "migraine")):
            other = AttackTypes(case(diagnosis=diagnosis)).other
            self.assertEqual(
                {"label": other.label, "color_name": other.color_name, "color": other.color,
                 "text_color": other.text_color}, SHARED[key],
            )
        self.assertEqual(MAX_SEIZURE_TYPES, 4)

    def test_the_current_color_of_the_type(self):
        attack = AttackEvent(seizure_type="typical_absence")
        types = AttackTypes(case(green="typical_absence", yellow="focal_impaired", red="generalized_tc"))
        self.assertEqual([t.color_name for t in types.assigned], ["Red", "Yellow", "Green"])  # by severity
        self.assertEqual((types.of(attack).severity, types.of(attack).color_name), (4, "Green"))
        changed = AttackTypes(case(red="generalized_tc", blue="typical_absence")).of(attack)
        self.assertEqual((changed.severity, changed.color_name, changed.label), (3, "Blue", "Typical absence seizure"))

    def test_codes_without_colors(self):
        """App versions up to 0.1.16: known types keep their color, new ones
        get the first free color."""
        current = colors(red="a", yellow="b", green="c")
        self.assertEqual(assign_colors(["c", "b", "a"], current), current)
        self.assertEqual(assign_colors(["new", "c", "b", "a"], current), colors(red="a", yellow="b", blue="new", green="c"))
        self.assertEqual(assign_colors(["c", "x", "y"], current), colors(red="x", yellow="y", green="c"))
        self.assertEqual(assign_colors(["a", "b"], None), colors(red="a", yellow="b"))

    def test_attacks_without_a_current_type_are_listed_only_if_there_are_any(self):
        types = AttackTypes(case(red="typical_absence"))
        typed, removed, missing = AttackEvent(seizure_type="typical_absence"), AttackEvent(seizure_type="generalized_tc"), AttackEvent()
        self.assertEqual((types.of(removed), types.of(missing)), (types.other, types.other))
        for listed in (types.shown_for, types.legend_for):
            self.assertEqual([t.label for t in listed([typed])], ["Typical absence seizure"])
            self.assertEqual([t.label for t in listed([typed, missing])], ["Typical absence seizure", "Type not set"])
        attacks = [removed, missing, missing, typed]
        self.assertEqual(types.counts(attacks, types.shown_for(attacks)), [1, 3])
        self.assertEqual([(t.label, n) for t, n in types.day_counts(attacks)], [("Typical absence seizure", 1), ("Type not set", 3)])

    def test_migraine_has_no_types_and_is_red(self):
        types = AttackTypes(case(diagnosis="migraine"))
        self.assertEqual((types.assigned, types.shown_for([AttackEvent()])), ([], []))
        self.assertEqual([(t.label, t.color_name) for t in types.legend_for([])], [("Attacks", "Red")])
        self.assertEqual(types.day_counts([AttackEvent(), AttackEvent()]), [(types.other, 2)])
