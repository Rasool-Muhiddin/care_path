import io
import zipfile
from datetime import timedelta

from django.apps import apps
from django.contrib import admin
from django.contrib.admin.helpers import ACTION_CHECKBOX_NAME
from django.test import TestCase
from django.urls import reverse
from django.utils import timezone
from openpyxl import load_workbook
from rest_framework_simplejwt.token_blacklist.models import BlacklistedToken
from rest_framework_simplejwt.tokens import RefreshToken

from accounts.models import User, UserRole
from app_updates.models import AppVersion
from cases.models import AttackEvent, AttackLogConfirmation, Case, CaseStatus, CaseVisit
from chat.models import ChatMessage, DiscussionMessage, DiscussionReadState, MessageEdit
from config.testing import CareWorldMixin, make_clinic, make_user
from devices.models import Clinic, DeviceType
from notifications.models import DeviceToken
from treatments.models import MissedSessionAnswer, TreatmentSession

PROJECT_APPS = ("accounts", "devices", "cases", "treatments", "chat", "app_updates", "notifications")


def changelist(model):
    return reverse(f"admin:{model._meta.app_label}_{model._meta.model_name}_changelist")


def change(obj):
    return reverse(f"admin:{obj._meta.app_label}_{obj._meta.model_name}_change", args=[obj.pk])


class AdminWorldMixin(CareWorldMixin):
    @classmethod
    def setUpTestData(cls):
        super().setUpTestData()
        cls.clinic = make_clinic("Clinic A", cls.engineer)
        cls.dtype = DeviceType.objects.create(name="Type A")
        cls.device_1.clinic, cls.device_1.device_type = cls.clinic, cls.dtype
        cls.device_1.save()
        cls.attack = AttackEvent.objects.create(
            case=cls.case_1, occurred_at=timezone.now() - timedelta(days=1), duration_seconds=3600,
            severity=5, took_medication=True,
        )
        cls.confirmation = AttackLogConfirmation.objects.create(case=cls.case_1, had_unlogged=False)
        cls.no_session = MissedSessionAnswer.objects.create(
            case=cls.case_1, day=timezone.localdate() - timedelta(days=1),
        )
        cls.visit = CaseVisit.objects.create(case=cls.case_1, created_by=cls.doctor_a, side_effects="None")
        cls.chat = ChatMessage.objects.create(case=cls.case_1, sender=cls.patient_1, text="hello doctor")
        cls.room = DiscussionMessage.objects.create(sender=cls.doctor_a, text="room text")
        cls.chat_edit = MessageEdit.objects.create(
            chat_message=cls.chat, previous_text="helo doctr", replaced_at=timezone.now(),
        )
        cls.room_edit = MessageEdit.objects.create(
            room_message=cls.room, previous_text="rom text", replaced_at=timezone.now(),
        )
        cls.read_state = DiscussionReadState.objects.create(user=cls.doctor_a, last_read_id=1)
        cls.version = AppVersion.objects.create(version_name="0.1.8", version_code=9)
        cls.push = DeviceToken.objects.create(user=cls.patient_1, token="secret-fcm-token", platform="android")

    def setUp(self):
        self.client.force_login(self.no_role)  # superuser

    def act(self, model, action, objs, **extra):
        data = {"action": action, ACTION_CHECKBOX_NAME: [str(o.pk) for o in objs], "index": 0, **extra}
        return self.client.post(changelist(model), data)


class RegistrationAndPagesTests(AdminWorldMixin, TestCase):
    def test_every_project_model_is_registered(self):
        missing = [
            m.__name__ for app in PROJECT_APPS for m in apps.get_app_config(app).get_models()
            if m not in admin.site._registry
        ]
        self.assertEqual(missing, [])

    def test_changelists_and_change_pages_load(self):
        objects = [
            self.patient_1, self.doctor_a, self.engineer, self.case_1, self.orphan_case, self.session_1,
            self.attack, self.confirmation, self.no_session, self.visit, self.visit.case.visit_counter, self.chat, self.room, self.chat_edit, self.read_state, self.version, self.push,
            self.clinic, self.dtype, self.device_1, self.device_free,
        ]
        for obj in objects:
            self.assertEqual(self.client.get(changelist(type(obj))).status_code, 200, type(obj).__name__)
            self.assertEqual(self.client.get(change(obj)).status_code, 200, repr(obj))

    def test_changelist_search_filters_and_dates(self):
        for model, query in (
            (Case, "?q=patient_1&status__exact=in_treatment&activity=inactive"),
            (Case, "?activity=active"),
            (TreatmentSession, f"?q=patient_1&session_date__year={timezone.now().year}"),
            (AttackEvent, "?q=patient_1"),
            (AttackEvent, "?is_milder__exact=1"),
            (AttackEvent, "?is_milder__isnull=True"),
            (User, "?role__exact=doctor&q=doctor"),
            (ChatMessage, "?q=hello"),
            (DiscussionMessage, "?deleted_at__isempty=1"),
            (type(self.device_1), "?link=free"),
            (type(self.device_1), "?link=linked"),
        ):
            self.assertEqual(self.client.get(changelist(model) + query).status_code, 200, (model, query))

    def test_message_edit_history_is_read_only_and_for_superusers(self):
        listing = self.client.get(changelist(MessageEdit))
        for text in ("helo doctr", "hello doctor", "rom text", "Discussion room"):
            self.assertContains(listing, text)
        by_case = self.client.get(changelist(MessageEdit) + f"?q={self.case_1.pk}")
        self.assertContains(by_case, "helo doctr")
        page = self.client.get(change(self.chat_edit))
        self.assertContains(page, "helo doctr")
        self.assertNotContains(page, 'name="_save"')
        self.assertNotContains(page, "deletelink")
        delete = reverse("admin:chat_messageedit_delete", args=[self.chat_edit.pk])
        self.assertEqual(self.client.post(delete, {"post": "yes"}).status_code, 403)
        self.assertEqual(self.client.post(change(self.chat_edit), {"previous_text": "x"}).status_code, 403)
        self.assertEqual(self.client.get(reverse("admin:chat_messageedit_add")).status_code, 403)

        # Staff with every permission, but not a superuser
        from django.contrib.auth.models import Permission

        staff = User.objects.create_user("staff", password="x", is_staff=True)
        staff.user_permissions.set(Permission.objects.all())
        self.client.force_login(staff)
        self.assertEqual(self.client.get(changelist(MessageEdit)).status_code, 403)
        self.assertNotContains(self.client.get(reverse("admin:index")), "edit history")

    def test_a_case_with_edited_messages_can_be_deleted(self):
        url = reverse("admin:cases_case_delete", args=[self.case_1.pk])
        self.assertEqual(self.client.post(url, {"post": "yes"}).status_code, 302)
        self.assertFalse(Case.objects.filter(pk=self.case_1.pk).exists())
        self.assertEqual(list(MessageEdit.objects.all()), [self.room_edit])

    def test_current_unit_label_is_microamps(self):
        response = self.client.get(change(self.session_1))
        self.assertContains(response, "Stimulation current (\u00b5A)")
        self.assertNotContains(response, "(mA)")
        listing = self.client.get(changelist(TreatmentSession))
        self.assertContains(listing, "\u00b5A")

    def test_milder_attacks_column_and_filter(self):
        AttackEvent.objects.filter(pk=self.attack.pk).update(is_milder=True, milder_note="felt lighter")
        listing = self.client.get(changelist(AttackEvent) + "?is_milder__exact=1")
        self.assertContains(listing, "felt lighter")
        self.assertNotContains(self.client.get(changelist(AttackEvent) + "?is_milder__exact=0"), "felt lighter")
        # History only: shown on the form, not editable
        page = self.client.get(change(self.attack))
        self.assertContains(page, "felt lighter")
        self.assertNotContains(page, 'name="is_milder"')
        self.assertNotContains(page, 'name="milder_note"')

    def test_seizure_type_of_an_attack(self):
        case = self.attack.case
        Case.objects.filter(pk=case.pk).update(
            diagnosis_type="epilepsy", seizure_type_colors=[{"code": "typical_absence", "color": "green"}],
        )
        AttackEvent.objects.filter(pk=self.attack.pk).update(seizure_type="typical_absence")
        self.assertContains(self.client.get(changelist(AttackEvent) + "?seizure_type__exact=typical_absence"), ">Green<")
        self.assertContains(self.client.get(change(self.attack)), 'name="seizure_type"')

    def test_add_pages_load(self):
        for model in (Case, CaseVisit, TreatmentSession, AttackEvent, User, Clinic, DeviceType, type(self.device_1), AppVersion):
            url = reverse(f"admin:{model._meta.app_label}_{model._meta.model_name}_add")
            self.assertEqual(self.client.get(url).status_code, 200, model.__name__)

    def test_password_change_form_never_shows_the_password(self):
        response = self.client.get(reverse("admin:auth_user_password_change", args=[self.patient_1.pk]))
        self.assertEqual(response.status_code, 200)
        self.assertNotContains(response, self.patient_1.password)
        page = self.client.get(change(self.patient_1))
        self.assertNotContains(page, self.patient_1.password)
        self.assertContains(page, "password/")  # link to the change-password form

    def test_admin_is_staff_only(self):
        self.client.logout()
        self.assertEqual(self.client.get("/admin/").status_code, 302)
        self.client.force_login(self.doctor_a)  # not staff
        self.assertEqual(self.client.get("/admin/").status_code, 302)


class DashboardTests(AdminWorldMixin, TestCase):
    def test_index_shows_figures(self):
        TreatmentSession.objects.filter(pk=self.session_2.pk).update(
            session_date=timezone.now() - timedelta(days=10)
        )
        response = self.client.get("/admin/")
        self.assertEqual(response.status_code, 200)
        for label in ("Patients", "Doctors", "Engineers", "Active cases", "Closed cases", "Free devices",
                      "Linked devices", "Sessions today", "Sessions this week", "Attacks this week",
                      "no session in 7 days", "not tracked by the server"):
            self.assertContains(response, label)

    def test_stats_values(self):
        from axon_admin.dashboard import dashboard_stats

        TreatmentSession.objects.filter(pk=self.session_2.pk).update(
            session_date=timezone.now() - timedelta(days=10)
        )
        TreatmentSession.objects.filter(pk=self.session_1.pk).update(session_date=timezone.now())
        d = dashboard_stats()
        self.assertEqual((d["patients"], d["doctors"], d["engineers"]), (4, 2, 2))
        self.assertEqual((d["active_cases"], d["closed_cases"]), (3, 0))
        self.assertEqual((d["devices_linked"], d["devices_free"]), (2, 1))
        self.assertEqual(d["sessions_today"], 1)
        # case_2 (last session 10 days ago) and orphan_case (none) are inactive
        self.assertEqual({c.pk for c in d["inactive_cases"]}, {self.case_2.pk, self.orphan_case.pk})
        self.assertGreaterEqual(d["attacks_week"], 0)


class CaseAdminTests(AdminWorldMixin, TestCase):
    def form_data(self, case, **changes):
        data = {
            "patient": case.patient_id, "doctor": case.doctor_id or "", "device": case.device_id or "",
            "status": case.status, "diagnosis_type": case.diagnosis_type, "disease_type": case.disease_type,
            "monthly_episode_count": "", "episode_duration_minutes": "",
            "symptoms": "", "current_medications": "", "total_sessions_planned": "",
            "initial_evaluation": "", "treatment_plan": "", "device_setup_parameters": "{}",
        }
        for prefix, rel in (("sessions", case.sessions.all()), ("attack_events", case.attack_events.all()),
                            ("attack_log_confirmations", case.attack_log_confirmations.all())):
            rel = list(rel)
            data.update({f"{prefix}-TOTAL_FORMS": len(rel), f"{prefix}-INITIAL_FORMS": len(rel),
                         f"{prefix}-MIN_NUM_FORMS": 0, f"{prefix}-MAX_NUM_FORMS": 1000})
            for i, obj in enumerate(rel):
                data[f"{prefix}-{i}-id"] = obj.pk
                data[f"{prefix}-{i}-case"] = case.pk
                if prefix == "sessions":
                    local = timezone.localtime(obj.session_date)
                    data.update({
                        f"{prefix}-{i}-session_date_0": local.strftime("%Y-%m-%d"),
                        f"{prefix}-{i}-session_date_1": local.strftime("%H:%M:%S"),
                        f"{prefix}-{i}-duration_minutes": obj.duration_minutes or "",
                        f"{prefix}-{i}-stimulation_current": obj.stimulation_current or "",
                        f"{prefix}-{i}-device": obj.device_id or "",
                        f"{prefix}-{i}-performed_by": obj.performed_by_id or "",
                        f"{prefix}-{i}-doctor_notes": obj.doctor_notes,
                    })
                elif prefix == "attack_events":
                    local = timezone.localtime(obj.occurred_at)
                    data.update({
                        f"{prefix}-{i}-occurred_at_0": local.strftime("%Y-%m-%d"),
                        f"{prefix}-{i}-occurred_at_1": local.strftime("%H:%M:%S"),
                        f"{prefix}-{i}-duration_seconds": obj.duration_seconds,
                        f"{prefix}-{i}-severity": obj.severity or "",
                        f"{prefix}-{i}-took_medication": "on" if obj.took_medication else "",
                    })
        data.update(changes)
        return data

    def test_change_device_doctor_and_correct_session_inline(self):
        data = self.form_data(self.case_1, device=self.device_free.pk, doctor=self.doctor_b.pk)
        data["sessions-0-stimulation_current"] = "12345.67"
        data["sessions-0-duration_minutes"] = "25"
        response = self.client.post(change(self.case_1), data)
        self.assertEqual(response.status_code, 302, getattr(response, "context", None) and response.context["errors"])
        self.case_1.refresh_from_db()
        self.session_1.refresh_from_db()
        self.assertEqual((self.case_1.device_id, self.case_1.doctor_id), (self.device_free.pk, self.doctor_b.pk))
        self.assertEqual(str(self.session_1.stimulation_current), "12345.67")
        self.assertEqual(self.session_1.duration_minutes, 25)

    def test_age_and_gender_edit_and_filter(self):
        response = self.client.post(change(self.case_1), self.form_data(self.case_1, age="130", gender="male"))
        self.assertEqual(response.status_code, 200)
        self.assertIn("age", response.context["adminform"].form.errors)
        response = self.client.post(change(self.case_1), self.form_data(self.case_1, age="42", gender="male"))
        self.assertEqual(response.status_code, 302)
        self.case_1.refresh_from_db()
        self.assertEqual((self.case_1.age, self.case_1.gender), (42, "male"))
        found = self.client.get(changelist(Case) + "?gender__exact=male").context["cl"].queryset
        self.assertEqual([c.pk for c in found], [self.case_1.pk])

    def types_data(self, *rows):
        """Rows of the seizure type table: (code, color, description[, remove])"""
        data = {}
        for i in range(5):
            code, color, text, *remove = rows[i] if i < len(rows) else ("", "", "")
            data.update({f"seizure_type_colors-{i}-code": code, f"seizure_type_colors-{i}-color": color,
                         f"seizure_type_colors-{i}-patient_description": text})
            if remove:
                data[f"seizure_type_colors-{i}-remove"] = "on"
        return data

    def make_epilepsy(self, *types):
        AttackEvent.objects.filter(case=self.case_1).delete()  # migraine attacks have a severity
        self.case_1.diagnosis_type, self.case_1.disease_type = "epilepsy", "focal"
        self.case_1.seizure_type_colors = list(types)
        self.case_1.save()

    def save_types(self, *rows, **changes):
        return self.client.post(change(self.case_1), self.form_data(self.case_1, **self.types_data(*rows), **changes))

    def stored_types(self):
        self.case_1.refresh_from_db()
        return self.case_1.seizure_type_colors

    def test_seizure_types_table(self):
        self.make_epilepsy()
        # Add; the order is by severity, line breaks are single characters
        self.assertEqual(self.save_types(
            ("typical_absence", "green", "شرود\r\nلثوانٍ"), ("generalized_tc", "black", ""),
        ).status_code, 302)
        self.assertEqual(self.stored_types(), [
            {"code": "generalized_tc", "color": "black"},
            {"code": "typical_absence", "color": "green", "patient_description": "شرود\nلثوانٍ"},
        ])
        self.assertEqual(self.case_1.seizure_types, ["generalized_tc", "typical_absence"])
        page = self.client.get(change(self.case_1))
        self.assertContains(page, '<option value="typical_absence" selected>', count=1)
        self.assertContains(page, "شرود\nلثوانٍ</textarea>")
        self.assertContains(page, 'dir="auto"', count=5)

        # Description added, type and color changed: at once in the patient's app
        self.save_types(("generalized_tonic", "red", "تصلّب"), ("typical_absence", "green", "شرود"))
        from rest_framework.test import APIClient

        api = APIClient()
        api.force_authenticate(self.patient_1)
        expected = [
            {"code": "generalized_tonic", "color": "red", "patient_description": "تصلّب"},
            {"code": "typical_absence", "color": "green", "patient_description": "شرود"},
        ]
        self.assertEqual(api.get(f"/api/cases/{self.case_1.pk}/").data["seizure_type_colors"], expected)

        # Remove by the check box, or by emptying the row
        self.save_types(("generalized_tonic", "red", "تصلّب", True), ("typical_absence", "green", "شرود"))
        self.assertEqual(self.stored_types(), expected[1:])
        self.assertEqual(self.save_types().status_code, 302)
        self.assertEqual(self.stored_types(), [])

    def test_seizure_types_table_errors(self):
        stored = {"code": "generalized_tc", "color": "black", "patient_description": "A"}
        self.make_epilepsy(stored)
        for rows, message in (
            ([("typical_absence", "green", ""), ("typical_absence", "red", "")], "selected only once"),
            ([("typical_absence", "green", ""), ("generalized_tc", "green", "")], "one seizure type only"),
            ([("typical_absence", "", "x")], "Row 1: choose a color for Typical absence seizure."),
            ([("", "red", "x")], "Row 1: choose a seizure type"),
            ([("made_up", "red", "")], "known seizure type and color"),
            ([("typical_absence", "purple", "")], "known seizure type and color"),
            ([("typical_absence", "red", "ن" * 201)], "at most 200 characters"),
        ):
            with self.subTest(rows):
                response = self.save_types(*rows)
                self.assertContains(response, message)
                self.assertContains(response, rows[0][2] + "</textarea>")  # the input is kept
                self.assertEqual(self.stored_types(), [stored])
        response = self.save_types(("typical_absence", "red", ""), diagnosis_type="migraine", disease_type="")
        self.assertContains(response, "only be set for epilepsy")

    def test_saving_a_form_without_the_table_keeps_the_types(self):
        types = [{"code": "generalized_tc", "color": "black", "patient_description": "A"}]
        self.make_epilepsy(*types)
        self.assertEqual(self.client.post(change(self.case_1), self.form_data(self.case_1)).status_code, 302)
        self.assertEqual(self.stored_types(), types)

    def test_missing_descriptions_column_and_filter(self):
        absence, tonic = {"code": "typical_absence", "color": "green"}, {"code": "generalized_tonic", "color": "red"}
        self.make_epilepsy({**absence, "patient_description": "x"}, tonic)
        self.case_2.diagnosis_type = "epilepsy"
        self.case_2.seizure_type_colors = [{**absence, "patient_description": "x"}]
        self.case_2.save()

        def listed(value):
            response = self.client.get(changelist(Case) + f"?descriptions={value}")
            return [c.pk for c in response.context["cl"].queryset]

        self.assertEqual(listed("missing"), [self.case_1.pk])
        self.assertEqual(listed("complete"), [self.case_2.pk])
        self.assertEqual(listed("no_types"), [self.orphan_case.pk])
        page = self.client.get(changelist(Case))
        for text in ("✗ 1 of 2", "✓ 1 of 1", "No types set", "Missing patient descriptions"):
            self.assertContains(page, text)

    def test_device_of_another_active_case_is_a_form_error(self):
        response = self.client.post(change(self.case_1), self.form_data(self.case_1, device=self.device_2.pk))
        self.assertEqual(response.status_code, 200)
        self.assertContains(response, "linked to active case")
        self.case_1.refresh_from_db()
        self.assertEqual(self.case_1.device_id, self.device_1.pk)

    def test_patient_with_active_case_is_a_form_error(self):
        response = self.client.post(change(self.case_1), self.form_data(self.case_1, patient=self.patient_2.pk))
        self.assertEqual(response.status_code, 200)
        self.assertContains(response, "already has an active case")

    def test_inline_attack_rules(self):
        data = self.form_data(self.case_1)
        data["attack_events-0-severity"] = ""  # migraine requires severity
        response = self.client.post(change(self.case_1), data)
        self.assertEqual(response.status_code, 200)
        self.assertContains(response, "Severity (1–10) is required")

    def test_wrong_disease_type_is_a_form_error(self):
        response = self.client.post(change(self.case_1), self.form_data(self.case_1, disease_type="focal"))
        self.assertEqual(response.status_code, 200)
        self.assertContains(response, "is not a type of Migraine")

    def test_constraint_race_shows_admin_error_not_500(self):
        # Simulate two edits racing past clean(): the DB constraint fires
        from unittest import mock

        with mock.patch.object(Case, "clean", lambda self: None), \
                mock.patch.object(Case, "validate_constraints", lambda self, exclude=None: None):
            response = self.client.post(
                change(self.case_1), self.form_data(self.case_1, device=self.device_2.pk), follow=True
            )
        self.assertEqual(response.status_code, 200)
        self.assertContains(response, "linked to another active case")
        self.case_1.refresh_from_db()
        self.assertEqual(self.case_1.device_id, self.device_1.pk)

    def test_close_cases_needs_confirmation(self):
        page = self.act(Case, "close_cases", [self.case_1])
        self.assertEqual(page.status_code, 200)
        self.assertContains(page, "Yes, close them")
        self.case_1.refresh_from_db()
        self.assertEqual(self.case_1.status, CaseStatus.IN_TREATMENT)

        done = self.act(Case, "close_cases", [self.case_1], confirmed="yes")
        self.assertEqual(done.status_code, 302)
        self.case_1.refresh_from_db()
        self.assertEqual(self.case_1.status, CaseStatus.CLOSED)
        # The device is free again: another patient's case can take it
        Case.objects.create(patient=self.patient_4, device=self.device_1, diagnosis_type="migraine")

    def test_export_case_excel_single_and_many(self):
        one = self.act(Case, "export_case_excel", [self.case_1])
        self.assertEqual(one.status_code, 200)
        self.assertIn("axon_patient_1_", one["Content-Disposition"])
        wb = load_workbook(io.BytesIO(one.content))
        self.assertEqual(wb.sheetnames, ["Patient & Case", "Sessions", "Attacks", "Daily Summary", "Visits", "Comparison"])

        many = self.act(Case, "export_case_excel", [self.case_1, self.case_2])
        self.assertEqual(many["Content-Type"], "application/zip")
        names = zipfile.ZipFile(io.BytesIO(many.content)).namelist()
        self.assertEqual(len(names), 2)


class ClinicEngineersAdminTests(AdminWorldMixin, TestCase):
    @classmethod
    def setUpTestData(cls):
        super().setUpTestData()
        cls.engineer_b = make_user("engineer_b", UserRole.ENGINEER, first_name="Bassam", last_name="Ali")

    def save(self, engineers):
        return self.client.post(change(self.clinic), {
            "name": "Clinic A", "address": "", "phone_number": "", "contact_person": "",
            "responsible_engineers": [e.pk for e in engineers],
            "devices-TOTAL_FORMS": 0, "devices-INITIAL_FORMS": 0,
        })

    def test_multi_select_engineers_only(self):
        self.assertEqual(self.save([self.engineer, self.engineer_b]).status_code, 302)
        self.assertEqual(self.clinic.engineers(), [self.engineer, self.engineer_b])
        response = self.save([self.engineer, self.doctor_a])
        self.assertEqual(response.status_code, 200)
        self.assertIn("responsible_engineers", response.context["adminform"].form.errors)
        self.assertEqual(self.clinic.engineers(), [self.engineer, self.engineer_b])

    def test_shown_filtered_and_exported(self):
        self.clinic.set_engineers([self.engineer, self.engineer_b])
        self.assertContains(self.client.get(changelist(Clinic)), "engineer, Bassam Ali")
        self.assertContains(self.client.get(change(self.case_1)), "Supervising engineers: engineer, Bassam Ali")
        for model, path, found in (
            (Clinic, "responsible_engineers", self.clinic),
            (Case, "device__clinic__responsible_engineers", self.case_1),
            (type(self.device_1), "clinic__responsible_engineers", self.device_1),
        ):
            for engineer, expected in ((self.engineer, [found]), (self.engineer_b, [found]), (self.manager, [])):
                response = self.client.get(f"{changelist(model)}?{path}__id__exact={engineer.pk}")
                self.assertEqual(response.status_code, 200)
                self.assertEqual(list(response.context["cl"].result_list), expected, (path, engineer.username))
        for action in ("export_selected_csv", "export_selected_xlsx"):
            self.assertEqual(self.act(Clinic, action, [self.clinic]).status_code, 200)
        csv_text = self.act(Clinic, "export_selected_csv", [self.clinic]).content.decode("utf-8-sig")
        self.assertIn("supervising engineers", csv_text)
        self.assertIn("Bassam Ali", csv_text)


class ExportActionTests(AdminWorldMixin, TestCase):
    def test_users_csv_and_excel_never_contain_passwords(self):
        csv_response = self.act(User, "export_selected_csv", [self.patient_1, self.doctor_a])
        self.assertEqual(csv_response.status_code, 200)
        body = csv_response.content.decode("utf-8-sig")
        self.assertIn("patient_1", body)
        self.assertNotIn(self.patient_1.password, body)
        self.assertNotIn("password", body.splitlines()[0].lower())

        xlsx = self.act(User, "export_selected_xlsx", [self.patient_1])
        ws = load_workbook(io.BytesIO(xlsx.content)).active
        headers = [c.value for c in ws[1]]
        self.assertNotIn("password", [h.lower() for h in headers])
        self.assertIn("patient_1", [c.value for c in ws[2]])

    def test_push_tokens_not_exported(self):
        body = self.act(DeviceToken, "export_selected_csv", [self.push]).content.decode("utf-8-sig")
        self.assertNotIn("secret-fcm-token", body)

    def test_every_model_exports(self):
        for obj in (self.case_1, self.session_1, self.attack, self.device_1, self.clinic, self.chat,
                    self.room, self.version):
            for action in ("export_selected_csv", "export_selected_xlsx"):
                response = self.act(type(obj), action, [obj])
                self.assertEqual(response.status_code, 200, (type(obj).__name__, action))


class UserActionTests(AdminWorldMixin, TestCase):
    def test_deactivate_confirms_skips_self_and_revokes_tokens(self):
        refresh = RefreshToken.for_user(self.patient_1)
        page = self.act(User, "deactivate_users", [self.patient_1, self.no_role])
        self.assertContains(page, "Yes, deactivate")
        self.act(User, "deactivate_users", [self.patient_1, self.no_role], confirmed="yes")
        self.patient_1.refresh_from_db()
        self.no_role.refresh_from_db()
        self.assertFalse(self.patient_1.is_active)
        self.assertTrue(self.no_role.is_active)
        self.assertTrue(BlacklistedToken.objects.filter(token__jti=refresh["jti"]).exists())

        self.act(User, "activate_users", [self.patient_1])
        self.patient_1.refresh_from_db()
        self.assertTrue(self.patient_1.is_active)

    def test_set_and_unset_manager(self):
        self.act(User, "set_manager", [self.engineer, self.doctor_a], confirmed="yes")
        self.engineer.refresh_from_db()
        self.doctor_a.refresh_from_db()
        self.assertTrue(self.engineer.is_manager)
        self.assertFalse(self.doctor_a.is_manager)
        self.act(User, "unset_manager", [self.engineer])
        self.engineer.refresh_from_db()
        self.assertFalse(self.engineer.is_manager)

    def test_role_change_blocked_for_patient_with_cases(self):
        user = self.patient_1
        response = self.client.post(change(user), {
            "username": user.username, "role": UserRole.DOCTOR, "is_active": "on",
            "date_joined_0": "2026-01-01", "date_joined_1": "00:00:00", "first_name": "", "last_name": "",
            "email": "", "phone_number": "", "specialty": "",
            "cases_as_patient-TOTAL_FORMS": 0, "cases_as_patient-INITIAL_FORMS": 0,
        })
        self.assertEqual(response.status_code, 200)
        self.assertContains(response, "role cannot be changed")


class AppVersionAndRoomActionTests(AdminWorldMixin, TestCase):
    def test_publish_unpublish(self):
        self.act(AppVersion, "publish", [self.version])
        self.version.refresh_from_db()
        self.assertTrue(self.version.is_published)
        self.act(AppVersion, "unpublish", [self.version])
        self.version.refresh_from_db()
        self.assertFalse(self.version.is_published)

    def test_soft_delete_and_restore(self):
        page = self.act(DiscussionMessage, "soft_delete", [self.room])
        self.assertContains(page, "Yes, hide them")
        self.act(DiscussionMessage, "soft_delete", [self.room], confirmed="yes")
        self.room.refresh_from_db()
        self.assertTrue(self.room.is_deleted)
        self.assertEqual(self.room.text, "")
        # Hidden from the app's room API
        from rest_framework.test import APIClient

        api = APIClient()
        api.force_authenticate(self.doctor_b)
        texts = [m.get("text") for m in api.get("/api/chat/room/messages/").data["messages"]]
        self.assertNotIn("room text", texts)

        self.act(DiscussionMessage, "restore", [self.room])
        self.room.refresh_from_db()
        self.assertFalse(self.room.is_deleted)
        self.assertEqual(self.room.text, "room text")
        self.assertIsNone(self.room.moderation_backup)

    def test_message_deleted_by_sender_cannot_be_restored(self):
        DiscussionMessage.objects.filter(pk=self.room.pk).update(text="", deleted_at=timezone.now())
        self.act(DiscussionMessage, "restore", [self.room])
        self.room.refresh_from_db()
        self.assertTrue(self.room.is_deleted)
