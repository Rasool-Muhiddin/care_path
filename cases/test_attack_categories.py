import json
from pathlib import Path

from django.test import SimpleTestCase

from .attack_categories import SHORT_ATTACK_SECONDS, AttackCategory, attack_category, category_counts
from .models import AttackEvent

SHARED = json.loads((Path(__file__).parent / "testdata/attack_categories.json").read_text(encoding="utf-8"))


class AttackCategoryTests(SimpleTestCase):
    """test/attack_category_test.dart checks the app against the same file."""

    def test_same_definition_as_the_shared_file(self):
        self.assertEqual(SHORT_ATTACK_SECONDS, SHARED["short_below_seconds"])
        self.assertEqual(
            [{"key": c.key, "label": c.label, "color": c.color, "text_color": c.text_color} for c in AttackCategory],
            SHARED["categories"],
        )

    def test_shared_cases(self):
        for case in SHARED["cases"]:
            with self.subTest(case):
                category = attack_category(case["is_milder"], case["duration_seconds"])
                self.assertEqual(category.key, case["category"])
                attack = AttackEvent(is_milder=case["is_milder"], duration_seconds=case["duration_seconds"])
                self.assertIs(attack.category, category)

    def test_counts_are_in_display_order(self):
        attacks = [AttackEvent(is_milder=m, duration_seconds=s) for m, s in
                   ((None, 60), (True, 60), (True, 5), (False, 5), (False, 60), (False, 9))]
        self.assertEqual(category_counts(attacks), [2, 1, 3])
        self.assertEqual(category_counts([]), [0, 0, 0])
