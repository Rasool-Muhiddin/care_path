from django.db import connection
from django.db.migrations.executor import MigrationExecutor
from django.test import TransactionTestCase
from django.utils import timezone

from .attack_types import AttackTypes
from .models import AttackEvent
from .test_attack_types import colors


class MigrationTestCase(TransactionTestCase):
    def migrate(self, target):
        executor = MigrationExecutor(connection)
        executor.migrate(target)
        loader = MigrationExecutor(connection).loader
        # Without the apps that need a later version of cases (pnp): not migrated now
        others = [
            node for node in loader.graph.leaf_nodes() if node[0] != "cases" and node in loader.applied_migrations
        ]
        return loader.project_state(others + target).apps.get_model("cases", "Case")

    def tearDown(self):
        executor = MigrationExecutor(connection)
        executor.migrate(executor.loader.graph.leaf_nodes())


class SeizureTypeColorsMigrationTests(MigrationTestCase):
    """0026: the colors by rank become explicit colors, and back."""

    BEFORE, AFTER = [("cases", "0025_attack_seizure_type")], [("cases", "0026_seizure_type_colors")]

    def test_rank_to_color_and_back(self):
        Case = self.migrate(self.BEFORE)
        User = Case._meta.get_field("patient").related_model
        five = ["generalized_tc", "focal_impaired", "typical_absence", "focal_preserved", "generalized_atonic"]

        def make(name, diagnosis, types):
            patient = User.objects.create(username=name, role="patient")
            return Case.objects.create(patient=patient, diagnosis_type=diagnosis, seizure_types=types)

        cases = [make("a", "epilepsy", five), make("b", "epilepsy", five[1:3]), make("c", "epilepsy", []),
                 make("d", "migraine", [])]
        updated = [case.updated_at for case in cases]

        Case = self.migrate(self.AFTER)
        after = [Case.objects.get(pk=case.pk) for case in cases]
        self.assertEqual([case.seizure_type_colors for case in after], [
            colors(**dict(zip(("black", "red", "yellow", "blue", "green"), five))),
            colors(black="focal_impaired", red="typical_absence"), [], [],
        ])
        self.assertEqual([case.updated_at for case in after], updated)

        Case = self.migrate(self.BEFORE)
        self.assertEqual([Case.objects.get(pk=case.pk).seizure_types for case in cases], [five, five[1:3], [], []])
        Case.objects.all().delete()  # 0027 stops at a case with five types


class RemoveBlackMigrationTests(MigrationTestCase):
    """0027: the cases with black get the four other colors, in the same order."""

    BEFORE, AFTER = [("cases", "0026_seizure_type_colors")], [("cases", "0027_remove_black_seizure_color")]
    A, B, C, D, E = "generalized_tc", "focal_impaired", "typical_absence", "focal_preserved", "generalized_atonic"

    def make(self, Case, name, types, diagnosis="epilepsy"):
        patient = Case._meta.get_field("patient").related_model.objects.create(username=name, role="patient")
        return Case.objects.create(
            patient=patient, diagnosis_type=diagnosis, seizure_type_colors=types, seizure_types=[t["code"] for t in types],
        )

    def test_colors_shift_in_order(self):
        A, B, C, D = self.A, self.B, self.C, self.D
        text = "رجفة قوية"
        described = [{"code": A, "color": "black", "patient_description": text}, {"code": B, "color": "blue"}]
        expected = [
            (colors(black=A), colors(red=A)),
            (colors(black=A, red=B), colors(red=A, yellow=B)),
            (described, [{**described[0], "color": "red"}, {**described[1], "color": "yellow"}]),
            (colors(green=C, black=A, red=B), colors(red=A, yellow=B, blue=C)),  # stored out of order
            (colors(black=A, red=B, yellow=C, green=D), colors(red=A, yellow=B, blue=C, green=D)),
            # Without black: nothing changes
            (colors(yellow=A), colors(yellow=A)),
            (colors(red=A, green=B), colors(red=A, green=B)),
            ([], []),
        ]
        Case = self.migrate(self.BEFORE)
        cases = [self.make(Case, f"p{i}", before) for i, (before, _) in enumerate(expected)]
        attack = Case._meta.apps.get_model("cases", "AttackEvent").objects.create(
            case=cases[2], occurred_at=timezone.now(), duration_seconds=60, took_medication=False, seizure_type=A,
        )
        Case = self.migrate(self.AFTER)
        for case, (before, after) in zip(cases, expected):
            with self.subTest(before):
                migrated = Case.objects.get(pk=case.pk)
                self.assertEqual(migrated.seizure_type_colors, after)
                self.assertEqual(migrated.seizure_types, [t["code"] for t in after])
                self.assertEqual(migrated.updated_at, case.updated_at)
        # An earlier attack keeps its type and has the new color
        real = AttackEvent.objects.select_related("case").get(pk=attack.pk)
        self.assertEqual((real.seizure_type, AttackTypes(real.case).of(real).color_name), (A, "Red"))
        # And back: the new colors are valid there too
        Case = self.migrate(self.BEFORE)
        self.assertEqual(Case.objects.get(pk=cases[0].pk).seizure_type_colors, colors(red=A))

    def test_five_types_stop_it_and_nothing_changes(self):
        Case = self.migrate(self.BEFORE)
        one = self.make(Case, "one", colors(black=self.A))
        five = self.make(Case, "five", colors(black=self.A, red=self.B, yellow=self.C, blue=self.D, green=self.E))
        with self.assertRaisesMessage(RuntimeError, f"more than 4 seizure types: [{five.pk}]"):
            self.migrate(self.AFTER)
        self.assertEqual(Case.objects.get(pk=one.pk).seizure_type_colors, colors(black=self.A))
        five.delete()
