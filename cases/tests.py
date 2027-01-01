from datetime import timedelta
from unittest import mock

from django.db import IntegrityError, transaction
from django.utils import timezone
from rest_framework import status
from rest_framework.test import APITestCase

from config.testing import CareWorldMixin, make_clinic, make_user, results
from devices.models import Clinic, Device
from treatments.models import TreatmentSession

from .models import AttackEvent, Case, CaseStatus, SeizureType
from .serializers import CaseSerializer
from .test_attack_types import colors
from .test_export import log_attack

CASES = "/api/cases/"


def case_url(case):
    return f"{CASES}{case.pk}/"


class PatientCaseReadOnlyTests(CareWorldMixin, APITestCase):
    """C1: المريض يقرأ حالته فقط — لا تعديل ولا حذف ولا رؤية حالات غيره."""

    def test_patient_lists_only_own_case(self):
        response = self.client_for(self.patient_1).get(CASES)
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual([c["id"] for c in results(response)], [self.case_1.pk])

    def test_patient_cannot_retrieve_other_patients_case(self):
        response = self.client_for(self.patient_1).get(case_url(self.case_2))
        self.assertEqual(response.status_code, status.HTTP_404_NOT_FOUND)

    def test_patient_cannot_reassign_case_to_another_patient(self):
        response = self.client_for(self.patient_1).patch(
            case_url(self.case_1), {"patient": self.patient_2.pk}, format="json"
        )
        self.assertEqual(response.status_code, status.HTTP_403_FORBIDDEN)
        self.case_1.refresh_from_db()
        self.assertEqual(self.case_1.patient, self.patient_1)

    def test_patient_cannot_change_diagnosis(self):
        response = self.client_for(self.patient_1).patch(
            case_url(self.case_1), {"diagnosis_type": "epilepsy"}, format="json"
        )
        self.assertEqual(response.status_code, status.HTTP_403_FORBIDDEN)
        self.case_1.refresh_from_db()
        self.assertEqual(self.case_1.diagnosis_type, "migraine")

    def test_patient_cannot_delete_own_case(self):
        response = self.client_for(self.patient_1).delete(case_url(self.case_1))
        self.assertEqual(response.status_code, status.HTTP_403_FORBIDDEN)
        self.assertTrue(Case.objects.filter(pk=self.case_1.pk).exists())

    def test_doctor_cannot_delete_case(self):
        response = self.client_for(self.doctor_a).delete(case_url(self.case_1))
        self.assertEqual(response.status_code, status.HTTP_403_FORBIDDEN)
        self.assertTrue(Case.objects.filter(pk=self.case_1.pk).exists())

    def test_manager_can_delete_case(self):
        response = self.client_for(self.manager).delete(case_url(self.orphan_case))
        self.assertEqual(response.status_code, status.HTTP_204_NO_CONTENT)


class CaseBusinessRuleTests(CareWorldMixin, APITestCase):
    """C4: قواعد العمل مطبّقة في السيرفر وليس في الواجهة فقط."""

    def test_doctor_cannot_link_device_already_on_another_case(self):
        response = self.client_for(self.doctor_a).post(
            CASES,
            {"patient": self.patient_4.pk, "diagnosis_type": "migraine", "device": str(self.device_1.pk)},
            format="json",
        )
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertIn("device", response.data)
        self.assertEqual(Case.objects.filter(device=self.device_1).count(), 1)

    def test_doctor_can_link_free_device(self):
        response = self.client_for(self.doctor_a).post(
            CASES,
            {"patient": self.patient_4.pk, "diagnosis_type": "migraine", "device": str(self.device_free.pk)},
            format="json",
        )
        self.assertEqual(response.status_code, status.HTTP_201_CREATED)

    def test_manager_cannot_move_device_onto_case_when_linked_elsewhere(self):
        response = self.client_for(self.manager).patch(
            case_url(self.orphan_case), {"device": str(self.device_2.pk)}, format="json"
        )
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)

    def test_editing_case_keeps_its_own_device(self):
        response = self.client_for(self.doctor_a).patch(
            case_url(self.case_1), {"device": str(self.device_1.pk), "treatment_plan": "x"}, format="json"
        )
        self.assertEqual(response.status_code, status.HTTP_200_OK)

    def test_doctor_cannot_create_case_for_another_doctor(self):
        response = self.client_for(self.doctor_a).post(
            CASES,
            {"patient": self.patient_4.pk, "doctor": self.doctor_b.pk, "diagnosis_type": "migraine"},
            format="json",
        )
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertIn("doctor", response.data)
        self.assertFalse(Case.objects.filter(patient=self.patient_4).exists())

    def test_doctor_created_case_is_assigned_to_that_doctor(self):
        response = self.client_for(self.doctor_a).post(
            CASES, {"patient": self.patient_4.pk, "diagnosis_type": "migraine"}, format="json"
        )
        self.assertEqual(response.status_code, status.HTTP_201_CREATED)
        self.assertEqual(response.data["doctor"], self.doctor_a.pk)

    def test_new_case_starts_in_treatment(self):
        response = self.client_for(self.doctor_a).post(
            CASES, {"patient": self.patient_4.pk, "diagnosis_type": "migraine"}, format="json"
        )
        self.assertEqual(response.status_code, status.HTTP_201_CREATED)
        self.assertEqual(response.data["status"], CaseStatus.IN_TREATMENT)

    def test_only_two_statuses_accepted(self):
        self.assertEqual(set(CaseStatus.values), {"in_treatment", "closed"})
        for old in ("new", "under_evaluation"):
            response = self.client_for(self.doctor_a).patch(case_url(self.case_1), {"status": old}, format="json")
            self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)

    def test_status_migration_maps_non_closed_to_in_treatment(self):
        from importlib import import_module

        from django.apps import apps

        migration = import_module("cases.migrations.0018_case_status_two_values")
        Case.objects.filter(pk=self.case_1.pk).update(status="new")
        Case.objects.filter(pk=self.case_2.pk).update(status="under_evaluation")
        Case.objects.filter(pk=self.orphan_case.pk).update(status=CaseStatus.CLOSED)
        migration.to_two_statuses(apps, None)
        statuses = dict(Case.objects.values_list("pk", "status"))
        self.assertEqual(statuses[self.case_1.pk], CaseStatus.IN_TREATMENT)
        self.assertEqual(statuses[self.case_2.pk], CaseStatus.IN_TREATMENT)
        self.assertEqual(statuses[self.orphan_case.pk], CaseStatus.CLOSED)

    def test_doctor_cannot_reassign_existing_case_to_another_doctor(self):
        response = self.client_for(self.doctor_a).patch(
            case_url(self.case_1), {"doctor": self.doctor_b.pk}, format="json"
        )
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
        self.case_1.refresh_from_db()
        self.assertEqual(self.case_1.doctor, self.doctor_a)

    def test_manager_can_assign_doctor(self):
        response = self.client_for(self.manager).patch(
            case_url(self.orphan_case), {"doctor": self.doctor_b.pk}, format="json"
        )
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(response.data["doctor"], self.doctor_b.pk)

    def test_cannot_create_second_active_case_for_patient(self):
        response = self.client_for(self.doctor_a).post(
            CASES, {"patient": self.patient_1.pk, "diagnosis_type": "epilepsy"}, format="json"
        )
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)

    def test_cannot_reopen_closed_case_while_another_is_active(self):
        Case.objects.filter(pk=self.case_1.pk).update(status=CaseStatus.CLOSED)
        Case.objects.create(patient=self.patient_1, doctor=self.doctor_a, diagnosis_type="migraine")

        response = self.client_for(self.doctor_a).patch(
            case_url(self.case_1), {"status": CaseStatus.IN_TREATMENT}, format="json"
        )
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertEqual(
            Case.objects.filter(patient=self.patient_1).exclude(status=CaseStatus.CLOSED).count(), 1
        )

    def test_staff_cannot_move_case_to_another_patient(self):
        for user in (self.doctor_a, self.manager):
            response = self.client_for(user).patch(
                case_url(self.case_1), {"patient": self.patient_4.pk}, format="json"
            )
            self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
        self.case_1.refresh_from_db()
        self.assertEqual(self.case_1.patient, self.patient_1)


class DeviceReuseTests(CareWorldMixin, APITestCase):
    """
    إرجاع الجهاز: تُغلق الحالة فيصبح الجهاز متاحاً لأي مريض، وتبقى بيانات
    المريض السابق مرتبطة بحالته الأصلية.
    """

    def close_case_1(self):
        Case.objects.filter(pk=self.case_1.pk).update(status=CaseStatus.CLOSED)

    def test_freed_device_can_be_linked_to_new_patient(self):
        attack = AttackEvent.objects.create(case=self.case_1, occurred_at=timezone.now(),
                                            duration_seconds=600, severity=5, took_medication=False)
        self.close_case_1()

        response = self.client_for(self.doctor_a).post(
            CASES,
            {"patient": self.patient_4.pk, "diagnosis_type": "migraine", "device": str(self.device_1.pk)},
            format="json",
        )
        self.assertEqual(response.status_code, status.HTTP_201_CREATED)

        # سجل المريض السابق لم يُمس: حالته المغلقة ما زالت على نفس الجهاز
        self.case_1.refresh_from_db()
        self.session_1.refresh_from_db()
        self.assertEqual(self.case_1.device, self.device_1)
        self.assertEqual(self.case_1.status, CaseStatus.CLOSED)
        self.assertEqual(self.session_1.case, self.case_1)
        self.assertEqual(self.session_1.device, self.device_1)
        self.assertTrue(AttackEvent.objects.filter(pk=attack.pk, case=self.case_1).exists())
        self.assertEqual(Case.objects.filter(device=self.device_1).count(), 2)

    def test_device_in_active_case_rejected_for_another_patient(self):
        response = self.client_for(self.doctor_a).post(
            CASES,
            {"patient": self.patient_4.pk, "diagnosis_type": "migraine", "device": str(self.device_2.pk)},
            format="json",
        )
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertIn("device", response.data)

    def test_reopening_closed_case_with_taken_device_is_rejected(self):
        self.close_case_1()
        Case.objects.create(patient=self.patient_4, doctor=self.doctor_a, device=self.device_1,
                            diagnosis_type="migraine")

        response = self.client_for(self.doctor_a).patch(
            case_url(self.case_1), {"status": CaseStatus.IN_TREATMENT}, format="json"
        )
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertIn("إعادة فتح", str(response.data["device"]))
        self.case_1.refresh_from_db()
        self.assertEqual(self.case_1.status, CaseStatus.CLOSED)

    def test_reopening_without_device_is_allowed_when_device_taken(self):
        self.close_case_1()
        Case.objects.create(patient=self.patient_4, doctor=self.doctor_a, device=self.device_1,
                            diagnosis_type="migraine")

        response = self.client_for(self.doctor_a).patch(
            case_url(self.case_1), {"status": CaseStatus.IN_TREATMENT, "device": None}, format="json"
        )
        self.assertEqual(response.status_code, status.HTTP_200_OK)

    def test_reopening_closed_case_with_free_device_is_allowed(self):
        self.close_case_1()
        response = self.client_for(self.doctor_a).patch(
            case_url(self.case_1), {"status": CaseStatus.IN_TREATMENT}, format="json"
        )
        self.assertEqual(response.status_code, status.HTTP_200_OK)

    def test_db_allows_freed_device_but_not_two_active_cases(self):
        self.close_case_1()
        Case.objects.create(patient=self.patient_4, device=self.device_1, diagnosis_type="migraine")
        with self.assertRaises(IntegrityError), transaction.atomic():
            Case.objects.filter(pk=self.case_1.pk).update(status=CaseStatus.IN_TREATMENT)


class CaseConstraintTests(CareWorldMixin, APITestCase):
    """C4 + H9: القيود في قاعدة البيانات، وتحويل IntegrityError إلى 400."""

    def test_db_rejects_second_active_case(self):
        with self.assertRaises(IntegrityError), transaction.atomic():
            Case.objects.create(patient=self.patient_1, diagnosis_type="migraine")

    def test_db_allows_new_case_after_closing(self):
        Case.objects.filter(pk=self.case_1.pk).update(status=CaseStatus.CLOSED)
        Case.objects.create(patient=self.patient_1, diagnosis_type="migraine")

    def test_db_rejects_device_on_two_cases(self):
        with self.assertRaises(IntegrityError), transaction.atomic():
            Case.objects.create(patient=self.patient_4, device=self.device_1, diagnosis_type="migraine")

    def test_concurrent_active_case_returns_400_not_500(self):
        # نحاكي طلباً متزامناً تجاوز فحص الـ serializer: القيد يلتقطه
        with mock.patch.object(CaseSerializer, "validate", lambda self, attrs: attrs):
            response = self.client_for(self.manager).post(
                CASES, {"patient": self.patient_1.pk, "diagnosis_type": "migraine"}, format="json"
            )
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertIn("حالة نشطة", response.data["detail"])

    def test_concurrent_device_link_returns_400_not_500(self):
        with mock.patch.object(CaseSerializer, "validate", lambda self, attrs: attrs):
            response = self.client_for(self.manager).post(
                CASES,
                {"patient": self.patient_4.pk, "diagnosis_type": "migraine", "device": str(self.device_1.pk)},
                format="json",
            )
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertIn("الجهاز", response.data["detail"])


class DefaultDenyTests(CareWorldMixin, APITestCase):
    """H1: أي دور غير patient/doctor/engineer لا يرى شيئاً."""

    def setUp(self):
        AttackEvent.objects.create(
            case=self.case_1, occurred_at=timezone.now(), duration_seconds=60,
            severity=3, took_medication=False,
        )

    def test_unknown_role_sees_nothing(self):
        client = self.client_for(self.no_role)
        for url in (CASES, "/api/attack-events/", "/api/attack-log-confirmations/"):
            response = client.get(url)
            self.assertEqual(response.status_code, status.HTTP_200_OK, url)
            self.assertEqual(results(response), [], url)

    def test_unknown_role_cannot_create_case(self):
        response = self.client_for(self.no_role).post(
            CASES, {"patient": self.patient_4.pk, "diagnosis_type": "migraine"}, format="json"
        )
        self.assertEqual(response.status_code, status.HTTP_403_FORBIDDEN)

    def test_engineer_still_sees_everything(self):
        response = self.client_for(self.engineer).get(CASES)
        self.assertEqual(len(results(response)), 3)


class CaseListQueryCountTests(CareWorldMixin, APITestCase):
    """P1: عدد استعلامات قائمة الحالات ثابت مهما زادت الحالات (لا N+1)."""

    # count (الترقيم) + الحالات مع JOIN وعدد الجلسات
    EXPECTED_QUERIES = 2

    def add_cases(self, n):
        for i in range(n):
            patient = make_user(f"extra_patient_{i}", "patient")
            case = Case.objects.create(patient=patient, doctor=self.doctor_a, diagnosis_type="migraine")
            TreatmentSession.objects.create(case=case, session_date=timezone.now())

    def test_case_list_query_count_is_constant(self):
        client = self.client_for(self.engineer)
        with self.assertNumQueries(self.EXPECTED_QUERIES):
            client.get(CASES)
        self.add_cases(5)
        with self.assertNumQueries(self.EXPECTED_QUERIES):
            response = client.get(CASES)
        self.assertEqual(response.data["count"], 8)

    def test_query_count_is_constant_with_clinic_engineers(self):
        client = self.client_for(self.engineer)
        Device.objects.filter(pk=self.device_1.pk).update(clinic=make_clinic("First", self.engineer))
        with self.assertNumQueries(self.EXPECTED_QUERIES + 1):  # + the clinics' engineers
            client.get(CASES)
        for i in range(5):
            engineer = make_user(f"clinic_engineer_{i}", "engineer")
            clinic = make_clinic(f"Clinic {i}", engineer, self.engineer)
            device = Device.objects.create(serial_number=f"SN-E{i}", clinic=clinic)
            patient = make_user(f"engineer_patient_{i}", "patient")
            Case.objects.create(patient=patient, doctor=self.doctor_a, device=device, diagnosis_type="migraine")
        with self.assertNumQueries(self.EXPECTED_QUERIES + 1):
            response = client.get(CASES)
        self.assertEqual(response.data["count"], 8)

    def test_responsible_engineer_name(self):
        self.engineer.first_name, self.engineer.last_name = "Omar", "Saleh"
        self.engineer.save()
        self.device_1.clinic = make_clinic("Assigned", self.engineer, self.manager)
        self.device_1.save()
        self.device_2.clinic = Clinic.objects.create(name="No engineer")
        self.device_2.save()
        data = {c["id"]: c for c in results(self.client_for(self.engineer).get(CASES))}
        self.assertEqual(data[self.case_1.pk]["responsible_engineer_name"], "Omar Saleh")
        self.assertEqual(data[self.case_1.pk]["responsible_engineer_names"], ["Omar Saleh", "manager"])
        self.assertEqual(data[self.case_2.pk]["responsible_engineer_names"], [])
        self.assertEqual(data[self.orphan_case.pk]["responsible_engineer_names"], [])
        self.assertIsNone(data[self.case_2.pk]["responsible_engineer_name"])  # clinic without engineer
        self.assertIsNone(data[self.orphan_case.pk]["responsible_engineer_name"])  # no device

    def test_session_counts_are_still_correct(self):
        TreatmentSession.objects.create(case=self.case_1, session_date=timezone.now())
        Case.objects.filter(pk=self.case_1.pk).update(total_sessions_planned=10)
        data = {c["id"]: c for c in results(self.client_for(self.engineer).get(CASES))}
        self.assertEqual(data[self.case_1.pk]["completed_sessions_count"], 2)
        self.assertEqual(data[self.case_1.pk]["remaining_sessions_count"], 8)
        self.assertEqual(data[self.case_2.pk]["completed_sessions_count"], 1)


class PaginationTests(CareWorldMixin, APITestCase):
    """P4: القوائم مرقّمة، والحد الأقصى للصفحة 200."""

    def test_list_is_paginated(self):
        response = self.client_for(self.engineer).get(CASES, {"page_size": 2})
        self.assertEqual(response.data["count"], 3)
        self.assertEqual(len(response.data["results"]), 2)
        self.assertIsNotNone(response.data["next"])

    def test_page_size_is_capped(self):
        for i in range(205):
            make_user(f"bulk_{i}", "patient")
        response = self.client_for(self.engineer).get("/api/patients/", {"page_size": 1000})
        self.assertEqual(len(response.data["results"]), 200)


class InvalidQueryParamTests(CareWorldMixin, APITestCase):
    """Q13: معاملات فلترة غير صالحة ترجع 400 وليس 500."""

    def test_invalid_filters_return_400(self):
        client = self.client_for(self.engineer)
        for url, params in (
            (CASES, {"device": "abc"}),
            ("/api/attack-events/", {"case": "abc"}),
            ("/api/attack-log-confirmations/", {"case": "abc"}),
            ("/api/sessions/", {"case": "abc"}),
            ("/api/sessions/", {"case": "-1"}),
            ("/api/devices/", {"exclude_case": "abc"}),
            ("/api/devices/", {"available": "true", "exclude_case": "1.5"}),
        ):
            response = client.get(url, params)
            self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST, (url, params))

    def test_valid_filters_still_work(self):
        client = self.client_for(self.engineer)
        response = client.get(CASES, {"device": str(self.device_1.pk)})
        self.assertEqual([c["id"] for c in results(response)], [self.case_1.pk])
        response = client.get("/api/sessions/", {"case": self.case_2.pk})
        self.assertEqual([s["id"] for s in results(response)], [self.session_2.pk])



class RelatedNameQueryCountTests(CareWorldMixin, APITestCase):
    """Related 1: أسماء الكاتب/المنفّذ تُجلب بـ JOIN، لا استعلام لكل صف."""

    # count (الترقيم) + القائمة مع JOIN على المستخدم
    EXPECTED_QUERIES = 2

    def assert_constant(self, url, add_rows):
        # صف واحد على الأقل قبل القياس الأول: مع قائمة فارغة يكتفي DRF باستعلام العدّ
        add_rows(1)
        client = self.client_for(self.engineer)
        with self.assertNumQueries(self.EXPECTED_QUERIES):
            client.get(url)
        add_rows(5)
        with self.assertNumQueries(self.EXPECTED_QUERIES):
            response = client.get(url)
        self.assertGreaterEqual(response.data["count"], 5)

    def test_sessions(self):
        def add_rows(n):
            for _ in range(n):
                performer = make_user(f"performer_{TreatmentSession.objects.count()}", "doctor")
                TreatmentSession.objects.create(
                    case=self.case_1, performed_by=performer, session_date=timezone.now()
                )
        self.assert_constant("/api/sessions/", add_rows)


class OrderingTiebreakerTests(CareWorldMixin, APITestCase):
    """Related 2: صفوف بنفس قيمة الترتيب لا تتكرر ولا تختفي بين الصفحات."""

    def walk_pages(self, url):
        client = self.client_for(self.engineer)
        ids, page = [], 1
        while True:
            response = client.get(url, {"page": page, "page_size": 1})
            ids += [row["id"] for row in results(response)]
            if response.data["next"] is None:
                return ids
            page += 1

    def test_cases_with_same_created_at(self):
        Case.objects.update(created_at=timezone.now())
        ids = self.walk_pages(CASES)
        self.assertEqual(ids, sorted(ids, reverse=True))  # -created_at ثم -id
        self.assertEqual(len(ids), len(set(ids)))

    def test_sessions_with_same_session_date(self):
        same = timezone.now()
        for _ in range(3):
            TreatmentSession.objects.create(case=self.case_1, session_date=same)
        TreatmentSession.objects.update(session_date=same)
        ids = self.walk_pages("/api/sessions/")
        self.assertEqual(ids, sorted(ids, reverse=True))
        self.assertEqual(set(ids), set(TreatmentSession.objects.values_list("id", flat=True)))


class CaseDeviceDetailsTests(CareWorldMixin, APITestCase):
    """ملخص الحالة يعرض رقم الجهاز وعيادته — بدون استعلام إضافي لكل حالة."""

    def test_serial_number_and_clinic_name(self):
        clinic = Clinic.objects.create(name="Baghdad Clinic")
        self.device_1.clinic = clinic
        self.device_1.save()
        data = {c["id"]: c for c in results(self.client_for(self.engineer).get(CASES))}
        self.assertEqual(data[self.case_1.pk]["device_serial_number"], "SN-1")
        self.assertEqual(data[self.case_1.pk]["clinic_name"], "Baghdad Clinic")
        self.assertIsNone(data[self.case_2.pk]["clinic_name"])
        self.assertIsNone(data[self.orphan_case.pk]["device_serial_number"])


class ManagerOnlyCaseWriteTests(CareWorldMixin, APITestCase):
    """إنشاء/تعديل/حذف الحالات عبر الـ API: الطبيب لحالاته، والمدير لكل الحالات،
    والمهندس العادي قراءة فقط."""

    def test_regular_engineer_reads_but_cannot_write(self):
        client = self.client_for(self.engineer)
        self.assertEqual(client.get(case_url(self.case_1)).status_code, status.HTTP_200_OK)
        response = client.post(CASES, {"patient": self.patient_4.pk, "diagnosis_type": "migraine"}, format="json")
        self.assertEqual(response.status_code, status.HTTP_403_FORBIDDEN)
        response = client.patch(case_url(self.case_1), {"treatment_plan": "x"}, format="json")
        self.assertEqual(response.status_code, status.HTTP_403_FORBIDDEN)
        self.assertEqual(client.delete(case_url(self.orphan_case)).status_code, status.HTTP_403_FORBIDDEN)
        self.assertTrue(Case.objects.filter(pk=self.orphan_case.pk).exists())
        self.assertFalse(Case.objects.filter(patient=self.patient_4).exists())

    def test_manager_creates_edits_and_deletes(self):
        client = self.client_for(self.manager)
        response = client.post(CASES, {"patient": self.patient_4.pk, "diagnosis_type": "migraine"}, format="json")
        self.assertEqual(response.status_code, status.HTTP_201_CREATED)
        response = client.patch(case_url(self.case_1), {"treatment_plan": "x"}, format="json")
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(client.delete(case_url(self.orphan_case)).status_code, status.HTTP_204_NO_CONTENT)


class CaseSearchTests(CareWorldMixin, APITestCase):
    """?search= on /api/cases/: patient name/username, partial, case-insensitive,
    and always inside the caller's scope (a doctor only finds their own patients)."""

    @classmethod
    def setUpTestData(cls):
        super().setUpTestData()
        cls.patient_1.first_name, cls.patient_1.last_name = "Ali", "Hassan"
        cls.patient_1.save()
        cls.patient_2.first_name, cls.patient_2.last_name = "Ali", "Kareem"
        cls.patient_2.save()

    def search(self, user, text):
        response = self.client_for(user).get(CASES, {"search": text})
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        return [c["id"] for c in results(response)]

    def test_partial_case_insensitive_first_or_last_name(self):
        self.assertEqual(self.search(self.doctor_a, "has"), [self.case_1.pk])
        self.assertEqual(self.search(self.doctor_a, "ALI"), [self.case_1.pk])

    def test_full_name_matches_across_fields(self):
        self.assertEqual(self.search(self.doctor_a, "ali hassan"), [self.case_1.pk])
        self.assertEqual(self.search(self.doctor_a, "ali kareem"), [])

    def test_matches_username(self):
        self.assertEqual(self.search(self.doctor_a, "patient_1"), [self.case_1.pk])

    def test_doctor_never_finds_other_doctors_patients(self):
        # patient_2 (doctor_b) is also called Ali
        self.assertEqual(self.search(self.doctor_a, "kareem"), [])
        self.assertEqual(self.search(self.doctor_b, "ali"), [self.case_2.pk])

    def test_patient_search_stays_in_own_scope(self):
        self.assertEqual(self.search(self.patient_1, "patient"), [self.case_1.pk])

    def test_blank_search_returns_normal_list(self):
        self.assertEqual(self.search(self.doctor_a, "   "), [self.case_1.pk])


class SeizureTypeTests(CareWorldMixin, APITestCase):
    """Case.seizure_type_colors: epilepsy only, allowed codes and colors, none
    of them twice, at least one; most severe color first."""

    THREE = colors(red="generalized_tc", yellow="focal_impaired", green="typical_absence")

    def create(self, **fields):
        payload = {"patient": self.patient_4.pk, "diagnosis_type": "epilepsy", **fields}
        return self.client_for(self.doctor_a).post(CASES, payload, format="json")

    def created(self, **fields):
        response = self.create(**fields)
        self.assertEqual(response.status_code, status.HTTP_201_CREATED, response.data)
        return Case.objects.get(pk=response.data["id"])

    def patch(self, case, **fields):
        return self.client_for(self.doctor_a).patch(case_url(case), fields, format="json")

    def assert_rejected(self, response, field):
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST, response.data)
        self.assertIn(field, response.data)

    def test_create_returns_them_by_severity(self):
        response = self.create(seizure_type_colors=self.THREE[::-1])
        self.assertEqual(response.status_code, status.HTTP_201_CREATED, response.data)
        self.assertEqual(response.data["seizure_type_colors"], self.THREE)
        # The same order without the colors, for older apps
        self.assertEqual(response.data["seizure_types"], ["generalized_tc", "focal_impaired", "typical_absence"])
        self.assertEqual(response.data["seizure_type_labels"], [
            "Generalized tonic clonic seizure", "Focal with impaired consciousness", "Typical absence seizure",
        ])
        case = Case.objects.get(pk=response.data["id"])
        self.assertEqual((case.seizure_type_colors, case.seizure_types), (self.THREE, response.data["seizure_types"]))

    def test_edit_the_colors(self):
        case = self.created(seizure_type_colors=self.THREE)
        new = colors(red="typical_absence", blue="generalized_tc")
        response = self.patch(case, seizure_type_colors=new)
        self.assertEqual((response.status_code, response.data["seizure_type_colors"]), (200, new))
        case.refresh_from_db()
        self.assertEqual((case.seizure_type_colors, case.seizure_types), (new, ["typical_absence", "generalized_tc"]))
        # Other edits leave them alone
        self.assertEqual(self.patch(case, treatment_plan="x").data["seizure_type_colors"], new)

    def test_at_least_one(self):
        for sent in ({}, {"seizure_type_colors": []}, {"seizure_types": []}):
            self.assert_rejected(self.create(**sent), "seizure_type_colors")
        case = self.created(seizure_type_colors=self.THREE)
        for sent in ({"seizure_type_colors": []}, {"seizure_types": []}):
            self.assert_rejected(self.patch(case, **sent), "seizure_type_colors")
        self.assert_rejected(self.patch(self.case_1, diagnosis_type="epilepsy"), "seizure_type_colors")  # migraine
        # An older case without any: everything else can still be changed
        Case.objects.filter(pk=case.pk).update(seizure_type_colors=[])
        self.assertEqual(self.patch(case, treatment_plan="x").status_code, 200)
        self.assert_rejected(self.patch(case, seizure_type_colors=[], treatment_plan="x"), "seizure_type_colors")

    def test_a_type_with_attacks_cannot_be_removed(self):
        from django.core.exceptions import ValidationError

        from .test_attack_types import colors as c

        case = self.created(seizure_type_colors=self.THREE)
        log_attack(case, timezone.now(), "generalized_tc")
        without = c(yellow="focal_impaired", green="typical_absence")
        for sent in ({"seizure_type_colors": without}, {"seizure_types": ["typical_absence"]}):
            response = self.patch(case, **sent)
            self.assert_rejected(response, "seizure_type_colors")
            self.assertIn(
                '"Generalized tonic clonic seizure" already has recorded attacks, so it cannot be removed. '
                "Change its color instead.", str(response.data["seizure_type_colors"]),
            )
        case.refresh_from_db()
        self.assertEqual(case.seizure_type_colors, self.THREE)
        case.seizure_type_colors = without
        with self.assertRaisesMessage(ValidationError, "Change its color instead."):
            case.clean()
        # Another color for it, and removing a type without attacks
        new = c(yellow="typical_absence", blue="generalized_tc")
        self.assertEqual(self.patch(case, seizure_type_colors=new).data["seizure_type_colors"], new)
        # A type missing from before does not block other changes
        log_attack(case, timezone.now(), "myoclonic_tc")
        self.assertEqual(self.patch(case, seizure_type_colors=self.THREE).status_code, 200)

    def test_back_to_epilepsy_needs_the_types_of_its_attacks(self):
        case = self.created(seizure_type_colors=self.THREE)
        log_attack(case, timezone.now(), "generalized_tc")
        self.assertEqual(self.patch(case, diagnosis_type="migraine").status_code, 200)
        self.assert_rejected(
            self.patch(case, diagnosis_type="epilepsy", seizure_type_colors=self.THREE[1:]), "seizure_type_colors",
        )
        self.assertEqual(self.patch(case, diagnosis_type="epilepsy", seizure_type_colors=self.THREE).status_code, 200)

    def test_four_types_one_per_color(self):
        four = colors(red="generalized_tc", yellow="focal_impaired", blue="typical_absence", green="focal_preserved")
        case = self.created(seizure_type_colors=four)
        self.assertEqual(case.seizure_type_colors, four)
        self.assert_rejected(
            self.patch(case, seizure_type_colors=[*four, {"code": "unclassified", "color": "red"}]), "seizure_type_colors",
        )

    # --- App versions up to 0.1.19 still offer black ---

    def test_black_is_rejected_with_a_clear_message(self):
        from .models import BLACK_REMOVED

        case = self.created(seizure_type_colors=self.THREE)
        four = colors(black="generalized_tc", red="focal_impaired", yellow="typical_absence", blue="focal_preserved")
        for sent in (
            colors(black="generalized_tc"), four, [*four, *colors(green="generalized_atonic")],
            [*colors(black="generalized_tc"), "x"], [{"color": "black"}], colors(black="x", purple="y"),
            [{"code": ["x"], "color": "black"}],
            colors(black="myoclonic_tc", red="generalized_tc", yellow="focal_impaired", green="typical_absence"),
        ):
            with self.subTest(sent):
                response = self.patch(case, seizure_type_colors=sent, treatment_plan="x")
                self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
                # A flat list: the app shows its first text
                self.assertEqual(response.data, {"seizure_type_colors": [BLACK_REMOVED]})
        case.refresh_from_db()
        self.assertEqual((case.seizure_type_colors, case.treatment_plan), (self.THREE, ""))
        self.patient_4.cases_as_patient.all().delete()
        self.assertEqual(self.create(seizure_type_colors=four).data, {"seizure_type_colors": [BLACK_REMOVED]})

    def test_screen_open_since_before_the_migration(self):
        """It sends the old colors back: accepted, the case keeps the new ones."""
        stored = self.described(colors(red="generalized_tc", yellow="unclassified"), red="A")
        case = self.created(seizure_type_colors=stored)
        old = colors(blue="unclassified", black="generalized_tc")
        response = self.patch(case, seizure_type_colors=old, treatment_plan="new")
        self.assertEqual(response.status_code, status.HTTP_200_OK, response.data)
        self.assertEqual((response.data["seizure_type_colors"], response.data["treatment_plan"]), (stored, "new"))
        # Other colors than the case had: a real change
        self.assertEqual(self.patch(case, seizure_type_colors=colors(
            black="unclassified", blue="generalized_tc")).status_code, status.HTTP_400_BAD_REQUEST)

    def test_invalid(self):
        for bad in (
            colors(red="made_up"),
            colors(purple="generalized_tc"),
            colors(red="generalized_tc", yellow="generalized_tc"),  # type twice
            [*colors(red="generalized_tc"), *colors(red="focal_impaired")],  # color twice
            [{"code": "generalized_tc"}],
            [{"code": "generalized_tc", "color": None}],
            ["generalized_tc"],
            "generalized_tc",
        ):
            with self.subTest(bad):
                self.assert_rejected(self.create(seizure_type_colors=bad), "seizure_type_colors")

    def test_epilepsy_only(self):
        self.assert_rejected(
            self.create(diagnosis_type="migraine", seizure_type_colors=self.THREE), "seizure_type_colors",
        )
        self.assert_rejected(self.patch(self.case_1, seizure_type_colors=self.THREE), "seizure_type_colors")
        self.assert_rejected(self.create(diagnosis_type="migraine", seizure_types=["generalized_tc"]), "seizure_types")
        self.assertEqual(self.create(diagnosis_type="migraine", seizure_types=[]).status_code, 201)

    def test_switching_to_migraine_clears_them(self):
        case = self.created(seizure_type_colors=self.THREE)
        self.assertEqual(self.patch(case, diagnosis_type="migraine").status_code, 200)
        case.refresh_from_db()
        self.assertEqual((case.seizure_type_colors, case.seizure_types), ([], []))

    def test_engineer_reads_them(self):
        case = self.created(seizure_type_colors=self.THREE)
        self.assertEqual(self.client_for(self.engineer).get(case_url(case)).data["seizure_type_colors"], self.THREE)

    # --- The description for the patient ---

    @staticmethod
    def described(types, **texts):
        return [{**t, **({"patient_description": texts[t["color"]]} if texts.get(t["color"]) else {})} for t in types]

    def test_description_is_stored_per_type_and_read_by_everyone_on_the_case(self):
        text = "رجفة قوية\nفي الذراعين (أقل من دقيقة)."
        case = self.created(seizure_type_colors=self.described(self.THREE, red=f"  {text}\x0b "))
        expected = self.described(self.THREE, red=text)
        self.assertEqual(case.seizure_type_colors, expected)
        for user in (self.patient_4, self.doctor_a, self.engineer):
            self.assertEqual(self.client_for(user).get(case_url(case)).data["seizure_type_colors"], expected)

    def test_app_0_1_18_keeps_the_descriptions(self):
        case = self.created(seizure_type_colors=self.described(self.THREE, red="A", green="C"))
        # Sent as 0.1.18 does: codes and colors only. The text follows the type, not the color
        recolored = colors(red="typical_absence", yellow="focal_impaired", blue="generalized_tc", green="myoclonic_tc")
        response = self.patch(case, seizure_type_colors=recolored, treatment_plan="x")
        self.assertEqual(response.data["seizure_type_colors"], self.described(recolored, red="C", blue="A"))
        # And up to 0.1.16: codes only
        response = self.patch(case, seizure_types=["generalized_tc"])
        self.assertEqual(response.data["seizure_type_colors"], self.described(colors(blue="generalized_tc"), blue="A"))
        self.assertEqual(self.patch(case, treatment_plan="y").data["seizure_type_colors"], response.data["seizure_type_colors"])

    def test_change_and_remove_a_description(self):
        case = self.created(seizure_type_colors=self.described(self.THREE, red="A", yellow="B", green="C"))
        sent = [dict(t) for t in self.THREE]
        sent[0]["patient_description"], sent[1]["patient_description"] = "new", ""
        self.assertEqual(
            self.patch(case, seizure_type_colors=sent).data["seizure_type_colors"],
            self.described(self.THREE, red="new", green="C"),
        )

    def test_description_length(self):
        self.created(seizure_type_colors=self.described(self.THREE, red="ن" * 200))
        self.patient_4.cases_as_patient.all().delete()
        self.assert_rejected(self.create(seizure_type_colors=self.described(self.THREE, red="ن" * 201)), "seizure_type_colors")
        bad = [{**self.THREE[0], "patient_description": ["x"]}]
        self.assert_rejected(self.create(seizure_type_colors=bad), "seizure_type_colors")

    # --- App versions up to 0.1.16 send only a list of codes ---

    def test_older_app_creates_a_case(self):
        case = self.created(seizure_types=["typical_absence", "generalized_tc"], seizure_types_ranked=True)
        self.assertEqual(case.seizure_type_colors, colors(red="typical_absence", yellow="generalized_tc"))

    def test_older_app_edits_a_case(self):
        case = self.created(seizure_type_colors=self.THREE)

        def send(*codes, **extra):
            response = self.patch(case, seizure_types=list(codes), treatment_plan="x", **extra)
            self.assertEqual(response.status_code, status.HTTP_200_OK, response.data)
            return response.data["seizure_type_colors"]

        # Unchanged or in another order: the colors stay
        self.assertEqual(send("typical_absence", "focal_impaired", "generalized_tc"), self.THREE)
        self.assertEqual(send("typical_absence", "generalized_tc", "focal_impaired", seizure_types_ranked=True), self.THREE)
        # New types: the first free color
        self.assertEqual(
            send("generalized_tc", "focal_impaired", "typical_absence", "generalized_tonic"),
            colors(red="generalized_tc", yellow="focal_impaired", blue="generalized_tonic", green="typical_absence"),
        )
        self.assertEqual(send("typical_absence"), colors(green="typical_absence"))

    def test_older_app_errors(self):
        five = ["generalized_tc", "focal_impaired", "typical_absence", "focal_preserved", "generalized_atonic"]
        for bad in (["made_up"], ["generalized_tc", "generalized_tc"], five):
            self.assert_rejected(self.create(seizure_types=bad), "seizure_types")

    def test_model_clean_for_admin(self):
        from django.core.exceptions import ValidationError

        self.case_1.seizure_type_colors = self.THREE  # case_1 is migraine
        with self.assertRaises(ValidationError):
            self.case_1.clean()
        self.case_1.diagnosis_type = "epilepsy"
        self.case_1.clean()
        for bad in (["nope"], colors(red="nope"), colors(black="unclassified"), colors(red="unclassified", yellow="unclassified"),
                    self.described(self.THREE, red="x" * 201), [{**self.THREE[0], "patient_description": 5}]):
            self.case_1.seizure_type_colors = bad
            with self.assertRaises(ValidationError):
                self.case_1.clean()

    def test_flutter_list_matches_backend(self):
        """lib/features/doctor/models/seizure_type.dart mirrors SeizureType:
        same codes, labels and order."""
        import re
        from pathlib import Path

        from django.conf import settings

        dart = (Path(settings.BASE_DIR) / "lib/features/doctor/models/seizure_type.dart").read_text("utf-8")
        pairs = re.findall(r"^\s+\w+\('([a-z_]+)', '([^']+)'\)[,;]$", dart, re.M)
        self.assertEqual(pairs, list(SeizureType.choices))


class AgeGenderTests(CareWorldMixin, APITestCase):
    """Optional in the API (older apps don't send them), validated when sent."""

    def create(self, **extra):
        return self.client_for(self.doctor_a).post(
            "/api/cases/", {"patient": self.patient_4.pk, "diagnosis_type": "migraine", **extra}, format="json"
        )

    def patch(self, **data):
        return self.client_for(self.doctor_a).patch(f"/api/cases/{self.case_1.pk}/", data, format="json")

    def test_edit_the_attacks_before_treatment(self):
        for value in (12, 0, None):
            response = self.patch(monthly_episode_count=value)
            self.assertEqual((response.status_code, response.data["monthly_episode_count"]), (200, value))
        for bad in (-1, "x", 2.5):
            response = self.patch(monthly_episode_count=bad)
            self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
            self.assertIn("monthly_episode_count", response.data)

    def test_old_app_creates_a_case_without_them(self):
        response = self.create()
        self.assertEqual(response.status_code, status.HTTP_201_CREATED)
        self.assertIsNone(response.data["age"])
        self.assertIsNone(response.data["gender"])

    def test_created_with_both_and_read_by_engineer(self):
        response = self.create(age=34, gender="female")
        self.assertEqual(response.status_code, status.HTTP_201_CREATED)
        data = self.client_for(self.engineer).get(f"/api/cases/{response.data['id']}/").data
        self.assertEqual((data["age"], data["gender"]), (34, "female"))

    def test_age_range(self):
        for age in (0, 120):
            self.assertEqual(self.patch(age=age).data["age"], age)
        for age in (-1, 121, 40000, 12.5, "abc"):
            response = self.patch(age=age)
            self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST, age)
            self.assertIn("age", response.data)

    def test_gender_choices(self):
        for gender in ("male", "female"):
            self.assertEqual(self.patch(gender=gender).data["gender"], gender)
        for gender in ("other", "Male", "m"):
            response = self.patch(gender=gender)
            self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST, gender)
            self.assertIn("gender", response.data)

    def test_empty_gender_is_stored_as_null(self):
        self.assertEqual(self.patch(gender="").status_code, status.HTTP_200_OK)
        self.case_1.refresh_from_db()
        self.assertIsNone(self.case_1.gender)

    def test_old_app_edit_keeps_them(self):
        self.patch(age=50, gender="male")
        self.patch(treatment_plan="New plan")
        self.case_1.refresh_from_db()
        self.assertEqual((self.case_1.age, self.case_1.gender), (50, "male"))
