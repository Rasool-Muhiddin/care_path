"""Doctors & engineers discussion room: access, paging/polling, unread,
deletion rights, voice messages and push recipients."""

from datetime import timedelta
from unittest import mock

from django.utils import timezone
from rest_framework import status
from rest_framework.test import APITestCase

from config.testing import CareWorldMixin

from .models import DiscussionMessage
from .notifications import notify_room_message
from .room_views import ROOM_PAGE_SIZE
from .test_voice import VoiceStorageMixin, voice_file

ROOM = "/api/chat/room/messages/"
UNREAD = "/api/chat/room/unread-count/"


def message_url(message):
    return f"{ROOM}{message.pk}/"


def audio_url(message):
    return f"{ROOM}{message.pk}/audio/"


class RoomTestMixin(CareWorldMixin):
    def post(self, user, text):
        return self.client_for(user).post(ROOM, {"text": text}, format="json")

    def say(self, user, text="hello"):
        return DiscussionMessage.objects.create(sender=user, text=text)

    def unread(self, user):
        response = self.client_for(user).get(UNREAD)
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        return response.data["unread"]


class RoomAccessTests(RoomTestMixin, APITestCase):
    def test_doctor_and_engineer_can_post_and_read(self):
        self.assertEqual(self.post(self.doctor_a, "Question on tDCS").status_code, status.HTTP_201_CREATED)
        self.assertEqual(self.post(self.engineer, "Answer").status_code, status.HTTP_201_CREATED)
        response = self.client_for(self.doctor_b).get(ROOM)
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        rows = response.data["messages"]
        self.assertEqual([m["text"] for m in rows], ["Question on tDCS", "Answer"])
        self.assertEqual([m["sender_role"] for m in rows], ["doctor", "engineer"])
        self.assertEqual(rows[0]["sender_name"], "doctor_a")

    def test_patient_has_no_access_at_all(self):
        message = self.say(self.doctor_a)
        client = self.client_for(self.patient_1)
        for response in (
            client.get(ROOM),
            client.post(ROOM, {"text": "hi"}, format="json"),
            client.delete(message_url(message)),
            client.get(audio_url(message)),
            client.get(UNREAD),
        ):
            self.assertEqual(response.status_code, status.HTTP_403_FORBIDDEN)
        self.assertEqual(DiscussionMessage.objects.count(), 1)

    def test_anonymous_rejected(self):
        self.assertEqual(self.client.get(ROOM).status_code, status.HTTP_401_UNAUTHORIZED)

    def test_superuser_can_read(self):
        self.assertEqual(self.client_for(self.no_role).get(ROOM).status_code, status.HTTP_200_OK)

    def test_empty_and_blank_text_rejected(self):
        self.assertEqual(self.post(self.doctor_a, "   ").status_code, status.HTTP_400_BAD_REQUEST)


class RoomPagingTests(RoomTestMixin, APITestCase):
    def test_opens_at_newest_page_then_before_id_and_after_id(self):
        messages = [self.say(self.doctor_a, f"m{i}") for i in range(ROOM_PAGE_SIZE + 5)]
        client = self.client_for(self.engineer)

        first = client.get(ROOM).data["messages"]
        self.assertEqual(len(first), ROOM_PAGE_SIZE)
        self.assertEqual(first[-1]["id"], messages[-1].pk)

        older = client.get(ROOM, {"before_id": first[0]["id"]}).data["messages"]
        self.assertEqual([m["id"] for m in older], [m.pk for m in messages[:5]])

        new = self.say(self.doctor_b, "new")
        polled = client.get(ROOM, {"after_id": messages[-1].pk}).data["messages"]
        self.assertEqual([m["id"] for m in polled], [new.pk])

    def test_page_size_and_has_older(self):
        messages = [self.say(self.doctor_a, f"m{i}") for i in range(30)]
        client = self.client_for(self.engineer)
        first = client.get(ROOM, {"page_size": 10}).data
        self.assertEqual([m["id"] for m in first["messages"]], [m.pk for m in messages[-10:]])
        self.assertIs(first["has_older"], True)
        self.assertEqual(self.unread(self.engineer), 0)  # the whole room, not one page

        older = client.get(ROOM, {"page_size": 20, "before_id": messages[20].pk}).data
        self.assertEqual([m["id"] for m in older["messages"]], [m.pk for m in messages[:20]])
        self.assertIs(older["has_older"], False)

        poll = client.get(ROOM, {"after_id": messages[5].pk, "page_size": 10}).data
        self.assertEqual(len(poll["messages"]), 24)
        self.assertIsNone(poll["has_older"])

    def test_deleted_messages_hidden_and_reported_to_pollers(self):
        keep, gone = self.say(self.doctor_a, "keep"), self.say(self.doctor_a, "gone")
        client = self.client_for(self.engineer)
        since = client.get(ROOM).data["server_time"]

        self.assertEqual(self.client_for(self.doctor_a).delete(message_url(gone)).status_code, 204)

        response = client.get(ROOM, {"after_id": gone.pk, "deleted_since": since})
        self.assertEqual(response.data["messages"], [])
        self.assertEqual(response.data["deleted_ids"], [gone.pk])
        self.assertEqual([m["id"] for m in client.get(ROOM).data["messages"]], [keep.pk])


class RoomUnreadTests(RoomTestMixin, APITestCase):
    def test_unread_counts_others_messages_until_room_opened(self):
        self.say(self.doctor_a)
        self.say(self.engineer)
        self.assertEqual(self.unread(self.doctor_b), 2)
        self.assertEqual(self.unread(self.doctor_a), 1)  # own message not counted

        self.client_for(self.doctor_b).get(ROOM)
        self.assertEqual(self.unread(self.doctor_b), 0)

        self.say(self.manager)
        self.assertEqual(self.unread(self.doctor_b), 1)

    def test_loading_older_page_does_not_mark_read(self):
        old = self.say(self.doctor_a)
        self.client_for(self.engineer).get(ROOM, {"before_id": old.pk + 1})
        self.assertEqual(self.unread(self.engineer), 1)

    def test_deleted_message_leaves_the_count(self):
        message = self.say(self.doctor_a)
        self.client_for(self.doctor_a).delete(message_url(message))
        self.assertEqual(self.unread(self.engineer), 0)

    def test_own_post_marks_room_read(self):
        self.say(self.engineer)
        self.post(self.doctor_a, "reply")
        self.assertEqual(self.unread(self.doctor_a), 0)


class RoomDeleteTests(RoomTestMixin, APITestCase):
    def test_sender_deletes_own_message(self):
        message = self.say(self.doctor_a)
        response = self.client_for(self.doctor_a).delete(message_url(message))
        self.assertEqual(response.status_code, status.HTTP_204_NO_CONTENT)
        message.refresh_from_db()
        self.assertIsNotNone(message.deleted_at)
        self.assertEqual(message.text, "")

    def test_others_cannot_delete(self):
        message = self.say(self.doctor_a)
        for user in (self.doctor_b, self.engineer):
            response = self.client_for(user).delete(message_url(message))
            self.assertEqual(response.status_code, status.HTTP_403_FORBIDDEN)
        message.refresh_from_db()
        self.assertIsNone(message.deleted_at)

    def test_manager_and_superuser_delete_any(self):
        for user in (self.manager, self.no_role):
            message = self.say(self.doctor_a)
            response = self.client_for(user).delete(message_url(message))
            self.assertEqual(response.status_code, status.HTTP_204_NO_CONTENT)

    def test_can_delete_flag(self):
        self.say(self.doctor_a)
        mine = self.client_for(self.doctor_a).get(ROOM).data["messages"][0]
        theirs = self.client_for(self.engineer).get(ROOM).data["messages"][0]
        managed = self.client_for(self.manager).get(ROOM).data["messages"][0]
        self.assertEqual((mine["can_delete"], theirs["can_delete"], managed["can_delete"]), (True, False, True))

    def test_deleting_twice_is_404(self):
        message = self.say(self.doctor_a)
        self.client_for(self.doctor_a).delete(message_url(message))
        self.assertEqual(self.client_for(self.doctor_a).delete(message_url(message)).status_code, 404)


class RoomVoiceTests(VoiceStorageMixin, RoomTestMixin, APITestCase):
    def test_voice_upload_download_and_delete_removes_file(self):
        response = self.client_for(self.engineer).post(ROOM, {"audio": voice_file(4)}, format="multipart")
        self.assertEqual(response.status_code, status.HTTP_201_CREATED, response.data)
        self.assertEqual(response.data["kind"], "voice")
        self.assertEqual(response.data["duration_seconds"], 4)
        message = DiscussionMessage.objects.get(pk=response.data["id"])
        path = self.voice_root / message.audio.name
        self.assertTrue(path.exists())

        audio = self.client_for(self.doctor_a).get(response.data["audio_url"])
        self.assertEqual(audio.status_code, status.HTTP_200_OK)
        self.assertEqual(audio["Cache-Control"], "private, no-store")
        audio.close()  # FileResponse keeps the file open (Windows can't delete it otherwise)

        with self.captureOnCommitCallbacks(execute=True):
            self.client_for(self.engineer).delete(message_url(message))
        self.assertFalse(path.exists())
        self.assertEqual(self.client_for(self.doctor_a).get(audio_url(message)).status_code, 404)

    def test_text_and_voice_together_rejected(self):
        response = self.client_for(self.engineer).post(
            ROOM, {"audio": voice_file(4), "text": "both"}, format="multipart"
        )
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)


class RoomPushTests(RoomTestMixin, APITestCase):
    def test_push_goes_to_all_staff_except_sender_with_generic_text(self):
        message = self.say(self.doctor_a, "secret clinical detail")
        with mock.patch("notifications.services.send_push_to_users") as send:
            notify_room_message(message)
        recipients = {u.pk for u in send.call_args.args[0]}
        self.assertEqual(recipients, {self.doctor_b.pk, self.engineer.pk, self.manager.pk})
        kwargs = send.call_args.kwargs
        self.assertNotIn("secret", kwargs["title"] + kwargs["body"])
        self.assertEqual(kwargs["data"], {"type": "room_message"})

    def test_post_schedules_push_after_commit(self):
        with mock.patch("chat.room_views.notify_room_in_background") as notify:
            with self.captureOnCommitCallbacks(execute=True):
                response = self.post(self.doctor_a, "hi")
        notify.assert_called_once_with(response.data["id"])


class RoomDeletedSenderTests(RoomTestMixin, APITestCase):
    def test_message_survives_sender_deletion(self):
        message = self.say(self.doctor_a)
        DiscussionMessage.objects.filter(pk=message.pk).update(created_at=timezone.now() - timedelta(days=1))
        self.doctor_a.delete()
        row = self.client_for(self.engineer).get(ROOM).data["messages"][0]
        self.assertEqual((row["sender_name"], row["sender_role"]), ("Deleted user", None))
