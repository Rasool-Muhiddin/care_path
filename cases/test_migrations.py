from django.db import connection
from django.db.migrations.executor import MigrationExecutor
from django.test import TransactionTestCase

from .test_attack_types import colors


class SeizureTypeColorsMigrationTests(TransactionTestCase):
    """0026: the colors by rank become explicit colors, and back."""

    BEFORE, AFTER = [("cases", "0025_attack_seizure_type")], [("cases", "0026_seizure_type_colors")]

    def migrate(self, target):
        executor = MigrationExecutor(connection)
        executor.migrate(target)
        loader = MigrationExecutor(connection).loader
        others = [node for node in loader.graph.leaf_nodes() if node[0] != "cases"]
        return loader.project_state(others + target).apps.get_model("cases", "Case")

    def tearDown(self):
        executor = MigrationExecutor(connection)
        executor.migrate(executor.loader.graph.leaf_nodes())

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
