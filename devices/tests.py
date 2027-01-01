from django.db import connection
from django.db.migrations.executor import MigrationExecutor
from django.test import TransactionTestCase
from rest_framework import status
from rest_framework.test import APITestCase

from accounts.models import User, UserRole
from cases.models import Case, CaseStatus
from config.testing import CareWorldMixin, make_clinic, make_user, results

from .models import Clinic, Device, DeviceType

DEVICES = "/api/devices/"


class DeviceAvailabilityTests(CareWorldMixin, APITestCase):
    """الجهاز متاح ما لم يكن مرتبطاً بحالة غير مغلقة (الحالات المغلقة لا تُحتسب)."""

    def available_serials(self, **params):
        response = self.client_for(self.doctor_a).get(DEVICES, {"available": "true", **params})
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        return {d["serial_number"] for d in results(response)}

    def test_available_filter_excludes_devices_in_active_cases(self):
        self.assertEqual(self.available_serials(), {"SN-FREE"})

    def test_available_filter_returns_freed_device(self):
        Case.objects.filter(pk=self.case_1.pk).update(status=CaseStatus.CLOSED)
        self.assertEqual(self.available_serials(), {"SN-1", "SN-FREE"})

    def test_exclude_case_keeps_current_device_in_list(self):
        self.assertEqual(self.available_serials(exclude_case=self.case_1.pk), {"SN-1", "SN-FREE"})

    def test_is_available_flag_matches_case_status(self):
        Case.objects.filter(pk=self.case_1.pk).update(status=CaseStatus.CLOSED)
        response = self.client_for(self.engineer).get(DEVICES)
        flags = {d["serial_number"]: d["is_available"] for d in results(response)}
        self.assertEqual(flags, {"SN-1": True, "SN-2": False, "SN-FREE": True})



class DeviceListQueryCountTests(CareWorldMixin, APITestCase):
    """P2: is_available محسوبة داخل استعلام القائمة، لا استعلام لكل جهاز."""

    # count (الترقيم) + الأجهزة مع العيادة والنوع و EXISTS
    EXPECTED_QUERIES = 2

    def test_device_list_query_count_is_constant(self):
        client = self.client_for(self.doctor_a)
        with self.assertNumQueries(self.EXPECTED_QUERIES):
            client.get(DEVICES)
        clinic = Clinic.objects.create(name="Clinic")
        device_type = DeviceType.objects.create(name="Type A")
        for i in range(5):
            Device.objects.create(serial_number=f"SN-X{i}", clinic=clinic, device_type=device_type)
        # +1: the device types, for the diagnoses an older app does not know
        with self.assertNumQueries(self.EXPECTED_QUERIES + 1):
            response = client.get(DEVICES, {"available": "true"})
        self.assertEqual(response.data["count"], 6)


class ManagerOnlyDeviceAdminTests(CareWorldMixin, APITestCase):
    """المهندس العادي: يقرأ العيادات وأنواع الأجهزة، ويضيف ويعدّل الأجهزة.
    المدير وحده: حذف الأجهزة، وإنشاء/تعديل/حذف العيادات وأنواع الأجهزة."""

    @classmethod
    def setUpTestData(cls):
        super().setUpTestData()
        cls.clinic = Clinic.objects.create(name="Clinic")
        cls.device_type = DeviceType.objects.create(name="Type A")

    def test_regular_engineer_device_rights(self):
        client = self.client_for(self.engineer)
        response = client.post(DEVICES, {"serial_number": "SN-NEW"}, format="json")
        self.assertEqual(response.status_code, status.HTTP_201_CREATED)
        response = client.patch(f"{DEVICES}{self.device_free.pk}/", {"status": "maintenance"}, format="json")
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        response = client.delete(f"{DEVICES}{self.device_free.pk}/")
        self.assertEqual(response.status_code, status.HTTP_403_FORBIDDEN)
        self.assertTrue(Device.objects.filter(pk=self.device_free.pk).exists())

    def test_manager_deletes_device(self):
        response = self.client_for(self.manager).delete(f"{DEVICES}{self.device_free.pk}/")
        self.assertEqual(response.status_code, status.HTTP_204_NO_CONTENT)

    def _write_all(self, client, url, item_url, create, edit):
        return (
            client.post(url, create, format="json").status_code,
            client.patch(item_url, edit, format="json").status_code,
            client.delete(item_url).status_code,
        )

    def test_regular_engineer_reads_but_cannot_change_clinics_or_types(self):
        client = self.client_for(self.engineer)
        for url, item, create in (
            ("/api/clinics/", self.clinic, {"name": "New clinic"}),
            ("/api/device-types/", self.device_type, {"name": "Type B"}),
        ):
            self.assertEqual(client.get(url).status_code, status.HTTP_200_OK)
            codes = self._write_all(client, url, f"{url}{item.pk}/", create, {"name": "Renamed"})
            self.assertEqual(codes, (403, 403, 403))
        response = client.patch(
            f"/api/clinics/{self.clinic.pk}/", {"responsible_engineer": self.engineer.pk}, format="json"
        )
        self.assertEqual(response.status_code, status.HTTP_403_FORBIDDEN)
        self.clinic.refresh_from_db()
        self.assertEqual((self.clinic.name, self.clinic.engineers()), ("Clinic", []))
        self.assertFalse(Clinic.objects.filter(name="New clinic").exists())
        self.assertTrue(DeviceType.objects.filter(pk=self.device_type.pk, name="Type A").exists())

    def test_manager_manages_clinics_and_types(self):
        client = self.client_for(self.manager)
        response = client.patch(
            f"/api/clinics/{self.clinic.pk}/", {"responsible_engineer": self.engineer.pk}, format="json"
        )
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        for url, item, create in (
            ("/api/clinics/", self.clinic, {"name": "New clinic"}),
            ("/api/device-types/", self.device_type, {"name": "Type B"}),
        ):
            codes = self._write_all(client, url, f"{url}{item.pk}/", create, {"name": "Renamed"})
            self.assertEqual(codes, (201, 200, 204))

    def test_doctor_has_no_access(self):
        client = self.client_for(self.doctor_a)
        for url in ("/api/clinics/", "/api/device-types/"):
            self.assertEqual(client.get(url).status_code, status.HTTP_403_FORBIDDEN)
        self.assertEqual(client.delete(f"{DEVICES}{self.device_free.pk}/").status_code, 403)


class ClinicResponsibleEngineerNameTests(CareWorldMixin, APITestCase):
    """responsible_engineer_name للعرض فقط، بلا استعلام إضافي لكل عيادة."""

    # count (الترقيم) + العيادات + مهندسوها (prefetch)
    EXPECTED_QUERIES = 3

    def names(self):
        response = self.client_for(self.engineer).get("/api/clinics/")
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        return {c["name"]: c["responsible_engineer_name"] for c in results(response)}

    def test_full_name_username_fallback_and_unassigned(self):
        self.engineer.first_name, self.engineer.last_name = "Omar", "Saleh"
        self.engineer.save()
        make_clinic("Named", self.engineer)
        make_clinic("No name", self.manager)
        Clinic.objects.create(name="Unassigned")
        self.assertEqual(
            self.names(),
            {"Named": "Omar Saleh", "No name": self.manager.username, "Unassigned": None},
        )

    def test_read_only(self):
        clinic = make_clinic("C", self.engineer)
        response = self.client_for(self.manager).patch(
            f"/api/clinics/{clinic.pk}/", {"responsible_engineer_name": "X"}, format="json"
        )
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(response.data["responsible_engineer_name"], self.engineer.username)

    def test_query_count_is_constant(self):
        make_clinic("C0", self.engineer)
        client = self.client_for(self.engineer)
        with self.assertNumQueries(self.EXPECTED_QUERIES):
            client.get("/api/clinics/")
        for i in range(5):
            make_clinic(f"C{i + 1}", self.manager)
        with self.assertNumQueries(self.EXPECTED_QUERIES):
            response = client.get("/api/clinics/")
        self.assertEqual(response.data["count"], 6)


class ClinicEngineersApiTests(CareWorldMixin, APITestCase):
    """responsible_engineers (list) and the old single field of 0.1.9 apps."""

    @classmethod
    def setUpTestData(cls):
        super().setUpTestData()
        cls.engineer_b = make_user("engineer_b", UserRole.ENGINEER)
        cls.engineer_c = make_user("engineer_c", UserRole.ENGINEER)
        # Not in id order: the order of assignment is what counts
        cls.clinic = make_clinic("Clinic", cls.engineer_b, cls.engineer)

    def patch(self, **data):
        return self.client_for(self.manager).patch(f"/api/clinics/{self.clinic.pk}/", data, format="json")

    def ids(self):
        return [e.pk for e in Clinic.objects.get(pk=self.clinic.pk).engineers()]

    def test_read_list_and_old_single_fields(self):
        row = results(self.client_for(self.engineer).get("/api/clinics/"))[0]
        self.assertEqual(row["responsible_engineers"], [self.engineer_b.pk, self.engineer.pk])
        self.assertEqual(row["responsible_engineer_names"], ["engineer_b", "engineer"])
        self.assertEqual(row["responsible_engineer"], self.engineer_b.pk)
        self.assertEqual(row["responsible_engineer_name"], "engineer_b")

    def test_create_with_several_keeps_the_order(self):
        wanted = [self.engineer_c.pk, self.engineer.pk, self.engineer_b.pk]
        response = self.client_for(self.manager).post(
            "/api/clinics/", {"name": "New", "responsible_engineers": wanted}, format="json"
        )
        self.assertEqual(response.status_code, status.HTTP_201_CREATED)
        self.assertEqual(response.data["responsible_engineers"], wanted)
        self.assertEqual(response.data["responsible_engineer"], self.engineer_c.pk)

    def test_replace_and_clear_the_list(self):
        response = self.patch(responsible_engineers=[self.engineer_c.pk, self.engineer_b.pk, self.engineer_c.pk])
        self.assertEqual(response.data["responsible_engineers"], [self.engineer_c.pk, self.engineer_b.pk])
        self.assertEqual(self.patch(responsible_engineers=[]).data["responsible_engineer"], None)
        self.assertEqual(self.ids(), [])

    def test_only_engineers_accepted(self):
        for user in (self.doctor_a, self.patient_1, self.no_role):
            for data in ({"responsible_engineers": [self.engineer.pk, user.pk]}, {"responsible_engineer": user.pk}):
                self.assertEqual(self.patch(**data).status_code, status.HTTP_400_BAD_REQUEST, data)
        self.assertEqual(self.ids(), [self.engineer_b.pk, self.engineer.pk])

    def test_not_sent_is_unchanged(self):
        self.assertEqual(self.patch(name="Renamed").data["responsible_engineers"], self.ids())
        self.assertEqual(self.ids(), [self.engineer_b.pk, self.engineer.pk])

    def test_old_app_saving_the_same_engineer_keeps_the_others(self):
        # The 0.1.9 Edit Clinic dialog always sends the single engineer it shows
        self.patch(name="Renamed", responsible_engineer=self.engineer_b.pk)
        self.assertEqual(self.ids(), [self.engineer_b.pk, self.engineer.pk])

    def test_old_app_replaces_or_removes_only_the_first(self):
        response = self.patch(responsible_engineer=self.engineer_c.pk)
        self.assertEqual(response.data["responsible_engineer"], self.engineer_c.pk)
        self.assertEqual(self.ids(), [self.engineer_c.pk, self.engineer.pk])
        self.patch(responsible_engineer=None)
        self.assertEqual(self.ids(), [self.engineer.pk])

    def test_old_app_creates_with_one_engineer(self):
        response = self.client_for(self.manager).post(
            "/api/clinics/", {"name": "Old", "responsible_engineer": self.engineer.pk}, format="json"
        )
        self.assertEqual(response.status_code, status.HTTP_201_CREATED)
        self.assertEqual(response.data["responsible_engineers"], [self.engineer.pk])


class ClinicEngineersMigrationTests(TransactionTestCase):
    """0004-0006: every clinic keeps its engineer, forwards and backwards."""

    OLD = [("devices", "0003_remove_device_model_name_remove_device_notes")]
    NEW = [("devices", "0006_remove_clinic_responsible_engineer")]

    def migrate(self, target):
        executor = MigrationExecutor(connection)
        executor.migrate(target)
        return MigrationExecutor(connection).loader.project_state(target).apps.get_model("devices", "Clinic")

    def tearDown(self):
        executor = MigrationExecutor(connection)
        executor.migrate(executor.loader.graph.leaf_nodes())

    def test_engineers_are_copied(self):
        one = User.objects.create_user("eng_1", role=UserRole.ENGINEER)
        two = User.objects.create_user("eng_2", role=UserRole.ENGINEER)
        old = self.migrate(self.OLD)
        expected = {
            old.objects.create(name=name, responsible_engineer_id=pk).pk: pk
            for name, pk in (("A", one.pk), ("B", two.pk), ("C", one.pk), ("D", None))
        }
        self.migrate(self.NEW)
        for clinic in Clinic.objects.all():
            wanted = expected[clinic.pk]
            self.assertEqual([e.pk for e in clinic.engineers()], [wanted] if wanted else [], clinic.name)

        # Rollback: the first assigned engineer goes back to the old column
        Clinic.objects.get(name="A").responsible_engineers.add(two)
        old = self.migrate(self.OLD)
        self.assertEqual(dict(old.objects.values_list("pk", "responsible_engineer_id")), expected)
