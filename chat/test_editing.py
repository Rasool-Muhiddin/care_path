"""Editing sent text messages: who may, the history, how open chats learn of
an edit (?edited_since=), and what an edit must not change."""

from datetime import timedelta
from unittest import mock

from django.utils import timezone
from django.utils.dateparse import parse_datetime
from rest_framework import status
from rest_framework.test import APITestCase

from accounts.deletion import delete_account
from cases.models import CaseStatus
from config.testing import CareWorldMixin, make_clinic

from .models import ChatMessage, DiscussionMessage, MessageEdit
from .test_voice import VoiceStorageMixin, voice_file

ROOM = "/api/chat/room/messages/"


def case_url(case):
    return f"/api/chat/cases/{case.pk}/messages/"


def message_url(message):
    return f"{ROOM}{message.pk}/" if isinstance(message, DiscussionMessage) else f"/api/chat/messages/{message.pk}/"


class EditMixin(CareWorldMixin):
    def edit(self, user, message, text="new"):
        return self.client_for(user).patch(message_url(message), {"text": text}, format="json")

    def message(self, sender, text="old", inquiry_type="medical", case=None):
        return ChatMessage.objects.create(
            case=case or self.case_1, sender=sender, text=text, inquiry_type=inquiry_type,
        )

    def room_message(self, sender, text="old"):
        return DiscussionMessage.objects.create(sender=sender, text=text)

    def assert_unchanged(self, message):
        message.refresh_from_db()
        self.assertEqual((message.text, message.edited_at), ("old", None))
        self.assertFalse(MessageEdit.objects.exists())


class EditRightsTests(EditMixin, APITestCase):
    def test_everyone_edits_their_own_in_every_chat(self):
        for sender, message in (
            (self.patient_1, self.message(self.patient_1)),
            (self.doctor_a, self.message(self.doctor_a)),
            (self.patient_1, self.message(self.patient_1, inquiry_type="technical")),
            (self.engineer, self.message(self.engineer, inquiry_type="technical")),
            (self.doctor_a, self.room_message(self.doctor_a)),
            (self.engineer, self.room_message(self.engineer)),
        ):
            with self.subTest(message=str(message)):
                response = self.edit(sender, message, "  جديد\nnew ")
                self.assertEqual(response.status_code, status.HTTP_200_OK, response.data)
                self.assertEqual(
                    (response.data["text"], response.data["is_edited"], response.data["is_mine"]),
                    ("جديد\nnew", True, True),
                )
                message.refresh_from_db()
                self.assertEqual(message.text, "جديد\nnew")
                self.assertEqual(parse_datetime(response.data["edited_at"]), message.edited_at)

    def test_nobody_edits_the_message_of_someone_else(self):
        patients = self.message(self.patient_1)
        technical = self.message(self.patient_1, inquiry_type="technical")
        for user, message, expected in (
            (self.doctor_a, patients, 403),
            (self.manager, patients, 403),
            (self.patient_2, patients, 403),  # not on the case
            (self.doctor_b, patients, 403),
            (self.engineer, patients, 404),  # does not see the medical channel
            (self.doctor_a, technical, 404),
            (self.engineer, technical, 403),
            (self.no_role, patients, 403),  # superuser
        ):
            with self.subTest(user=user.username, message=str(message)):
                self.assertEqual(self.edit(user, message).status_code, expected)
        self.assertEqual(self.client_for().patch(message_url(patients), {"text": "x"}).status_code, 401)
        self.assert_unchanged(patients)

        room = self.room_message(self.doctor_a)
        for user in (self.doctor_b, self.manager, self.no_role, self.patient_1):
            with self.subTest(room=user.username):
                self.assertEqual(self.edit(user, room).status_code, 403)
        self.assertEqual(self.client_for().patch(message_url(room), {"text": "x"}).status_code, 401)
        self.assert_unchanged(room)

    def test_message_of_a_deleted_account(self):
        room = self.room_message(None)
        self.assertEqual(self.edit(self.doctor_a, room).status_code, 403)

    def test_only_who_may_still_send(self):
        message = self.message(self.patient_1)
        technical = self.message(self.engineer, inquiry_type="technical")
        self.case_1.status = CaseStatus.CLOSED
        self.case_1.save()
        self.assertEqual(self.edit(self.patient_1, message).status_code, 403)
        self.case_1.status = CaseStatus.IN_TREATMENT
        self.case_1.save()
        # The clinic moved to another engineer
        self.device_1.clinic = make_clinic("Other clinic", self.manager)
        self.device_1.save()
        self.assertEqual(self.edit(self.engineer, technical).status_code, 403)
        self.assert_unchanged(message)
        self.assert_unchanged(technical)

    def test_blank_and_missing_text(self):
        for user, message in ((self.patient_1, self.message(self.patient_1)), (self.doctor_a, self.room_message(self.doctor_a))):
            for body in ({"text": "  \n "}, {"text": None}, {}):
                response = self.client_for(user).patch(message_url(message), body, format="json")
                self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
            self.assert_unchanged(message)

    def test_only_the_text_changes(self):
        message = self.message(self.patient_1)
        body = {"text": "new", "inquiry_type": "technical", "sender": self.doctor_a.pk, "is_read": True}
        self.assertEqual(self.client_for(self.patient_1).patch(message_url(message), body, format="json").status_code, 200)
        message.refresh_from_db()
        self.assertEqual((message.inquiry_type, message.sender, message.is_read), ("medical", self.patient_1, False))


class EditVoiceAndDeletedTests(VoiceStorageMixin, EditMixin, APITestCase):
    def test_voice_messages(self):
        for message in (
            ChatMessage.objects.create(case=self.case_1, sender=self.patient_1, audio=voice_file(), duration_seconds=2),
            DiscussionMessage.objects.create(sender=self.doctor_a, audio=voice_file(), duration_seconds=2),
        ):
            self.assertEqual(self.edit(message.sender, message).status_code, status.HTTP_400_BAD_REQUEST)
            message.refresh_from_db()
            self.assertTrue(message.is_voice)
        self.assertFalse(MessageEdit.objects.exists())

    def test_deleted_room_message_and_its_history(self):
        message = self.room_message(self.doctor_a)
        self.assertEqual(self.edit(self.doctor_a, message).status_code, 200)
        self.assertEqual(self.client_for(self.doctor_a).delete(message_url(message)).status_code, 204)
        self.assertEqual(self.edit(self.doctor_a, message).status_code, status.HTTP_404_NOT_FOUND)
        self.assertFalse(MessageEdit.objects.exists())


class EditHistoryTests(EditMixin, APITestCase):
    def test_every_earlier_text_is_kept_and_not_in_the_api(self):
        for sender, message in ((self.patient_1, self.message(self.patient_1)), (self.doctor_a, self.room_message(self.doctor_a))):
            self.edit(sender, message, "draft two")
            self.edit(sender, message, "draft two")  # nothing changed: not an edit
            response = self.edit(sender, message, "third")
            self.assertEqual([e.previous_text for e in message.edits.all()], ["draft two", "old"])
            self.assertNotIn("draft two", str(response.data))
            self.assertNotIn("previous", str(response.data))

    def test_saving_the_same_text_does_not_mark_it(self):
        message = self.message(self.patient_1)
        response = self.edit(self.patient_1, message, "old")
        self.assertEqual((response.status_code, response.data["is_edited"]), (200, False))
        self.assert_unchanged(message)

    def test_patient_account_deletion_deletes_the_history(self):
        message = self.message(self.patient_1)
        self.edit(self.patient_1, message)
        delete_account(self.patient_1)
        self.assertFalse(MessageEdit.objects.exists())

    def test_no_push(self):
        with mock.patch("chat.views.notify_in_background") as case_push, \
                mock.patch("chat.room_views.notify_room_in_background") as room_push, \
                self.captureOnCommitCallbacks(execute=True):
            self.edit(self.patient_1, self.message(self.patient_1))
            self.edit(self.doctor_a, self.room_message(self.doctor_a))
        case_push.assert_not_called()
        room_push.assert_not_called()


class EditPollingTests(EditMixin, APITestCase):
    """Both chats: the first response gives the time for the next poll."""

    def rows(self, response):
        return response.data["messages"] if isinstance(response.data, dict) else response.data

    def chats(self):
        yield self.patient_1, self.doctor_a, case_url(self.case_1), lambda r: r["X-Server-Time"], self.message
        yield self.doctor_a, self.engineer, ROOM, lambda r: r.data["server_time"], self.room_message

    def test_a_poll_returns_what_was_edited_since_the_last_one(self):
        for sender, reader, url, server_time, make in self.chats():
            with self.subTest(url):
                old, edited, last = make(sender, "a"), make(sender, "b"), make(sender, "c")
                client = self.client_for(reader)
                since = server_time(client.get(url))
                self.edit(sender, edited, "b2")
                new = make(sender, "d")
                poll = client.get(url, {"after_id": last.pk, "edited_since": since})
                self.assertEqual([(m["id"], m["text"]) for m in self.rows(poll)], [(edited.pk, "b2"), (new.pk, "d")])
                # Apps up to 0.1.18 do not ask: only newer messages, as before
                self.assertEqual([m["id"] for m in self.rows(client.get(url, {"after_id": last.pk}))], [new.pk])
                # Long after the edit it is not sent again
                later = (timezone.now() + timedelta(minutes=5)).isoformat()
                self.assertEqual(self.rows(client.get(url, {"after_id": new.pk, "edited_since": later})), [])
                # Unreadable times are ignored
                for bad in ("x", "2026-13-45T00:00:00Z"):
                    response = client.get(url, {"after_id": new.pk, "edited_since": bad})
                    self.assertEqual((response.status_code, self.rows(response)), (200, []))
                self.assertIsNotNone(old)

    def test_edits_stay_in_their_channel(self):
        technical = self.message(self.patient_1, inquiry_type="technical")
        last = self.message(self.patient_1)
        self.edit(self.patient_1, technical)
        since = {"after_id": last.pk, "edited_since": timezone.now().isoformat()}
        self.assertEqual(self.client_for(self.doctor_a).get(case_url(self.case_1), since).data, [])
        patient = self.client_for(self.patient_1)
        self.assertEqual(patient.get(case_url(self.case_1), {**since, "inquiry_type": "medical"}).data, [])

    def test_paging_and_unread_counters_do_not_change(self):
        for sender, reader, url, _, make in self.chats():
            with self.subTest(url):
                unread_url = "/api/chat/room/unread-count/" if url == ROOM else "/api/chat/unread-count/"
                key = "unread" if url == ROOM else "total_unread"
                messages = [make(sender, f"m{i}") for i in range(5)]
                client = self.client_for(reader)

                def unread():
                    return client.get(unread_url).data[key]

                self.assertEqual(unread(), 5)
                self.edit(sender, messages[0], "edited")  # still unread, once
                self.assertEqual(unread(), 5)
                page = client.get(url, {"page_size": 2})
                self.assertEqual([m["id"] for m in self.rows(page)], [m.pk for m in messages[3:]])
                self.assertEqual(unread(), 0)
                self.edit(sender, messages[1], "edited")  # read stays read
                self.assertEqual(unread(), 0)
                older = client.get(url, {"page_size": 2, "before_id": messages[3].pk})
                self.assertEqual([m["text"] for m in self.rows(older)], ["edited", "m2"])

    def test_inbox_preview_shows_the_edited_text(self):
        message = self.message(self.patient_1, inquiry_type="technical")
        self.edit(self.patient_1, message, "corrected")
        rows = self.client_for(self.engineer).get("/api/chat/engineer/inbox/").data["results"]
        self.assertEqual([r["last_message_text"] for r in rows], ["corrected"])
