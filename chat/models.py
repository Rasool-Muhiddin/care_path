from django.db import models
from django.db.models import Q
from django.conf import settings
from cases.models import Case

from .voice import voice_storage, voice_upload_to


class InquiryType(models.TextChoices):
    TECHNICAL = "technical", "Technical inquiry"
    MEDICAL = "medical", "Medical inquiry"


class ChatMessage(models.Model):
    case = models.ForeignKey(Case, on_delete=models.CASCADE, related_name='messages')
    # SET_NULL: رسائل الطبيب/المهندس تبقى بعد حذف حسابه ("Deleted user").
    # رسائل المريض تُحذف مع حالاته (accounts/deletion.py).
    sender = models.ForeignKey(
        settings.AUTH_USER_MODEL, on_delete=models.SET_NULL, null=True, related_name='sent_messages'
    )
    inquiry_type = models.CharField(
        max_length=20,
        choices=InquiryType.choices,
        default=InquiryType.MEDICAL,
        help_text="القناة التي تنتمي إليها الرسالة؛ التقنية للمهندس، والطبية للطبيب والمهندس.",
    )
    # الرسالة إما نص أو صوت، لا الاثنان ولا لا شيء (القيد chat_message_text_xor_voice)
    text = models.TextField(blank=True, default='')
    # ملف m4a (AAC) في تخزين خاص خارج MEDIA_ROOT؛ يُقدَّم عبر chat-voice-note فقط
    audio = models.FileField(upload_to=voice_upload_to, storage=voice_storage, blank=True, max_length=100)
    # مقروءة من الملف نفسه في الخادم (chat.voice.validate_voice_note)
    duration_seconds = models.PositiveSmallIntegerField(null=True, blank=True)
    created_at = models.DateTimeField(auto_now_add=True)
    is_read = models.BooleanField(default=False)

    class Meta:
        ordering = ['created_at', 'id']
        indexes = [
            # الـ polling وعدّاد غير المقروء: رسائل حالة معيّنة بقناة معيّنة وحالة قراءة
            models.Index(fields=['case', 'inquiry_type', 'is_read'], name='chat_case_type_read_idx'),
        ]
        constraints = [
            models.CheckConstraint(
                condition=(
                    (~Q(text='') & Q(audio='') & Q(duration_seconds__isnull=True))
                    | (Q(text='') & ~Q(audio='') & Q(duration_seconds__isnull=False))
                ),
                name='chat_message_text_xor_voice',
            ),
        ]

    @property
    def is_voice(self):
        return bool(self.audio)

    def __str__(self):
        body = f"[voice {self.duration_seconds}s]" if self.is_voice else self.text[:30]
        return f"{self.sender} -> case #{self.case_id}: {body}"


class DiscussionMessage(models.Model):
    """Shared discussion room for all doctors and all engineers (patients have
    no access; chat.permissions.IsRoomMember). Scientific discussion, Q&A.

    Text xor voice like ChatMessage (same private voice storage). Deleting is a
    soft delete (deleted_at set, text and audio cleared, file removed) so that
    clients polling with ?after_id also learn which loaded messages to drop
    (?deleted_since in RoomMessagesView).
    """

    # SET_NULL: messages stay after the sender's account is deleted ("Deleted user")
    sender = models.ForeignKey(
        settings.AUTH_USER_MODEL, on_delete=models.SET_NULL, null=True, related_name='room_messages'
    )
    text = models.TextField(blank=True, default='')
    audio = models.FileField(upload_to=voice_upload_to, storage=voice_storage, blank=True, max_length=100)
    duration_seconds = models.PositiveSmallIntegerField(null=True, blank=True)
    created_at = models.DateTimeField(auto_now_add=True)
    deleted_at = models.DateTimeField(null=True, blank=True, db_index=True)
    # Hidden from the Django admin ("Soft-delete"): the removed text / voice
    # file name / duration, so the admin can restore it. Never sent to the
    # app. Null for messages deleted by their sender (gone for good).
    moderation_backup = models.JSONField(null=True, blank=True, editable=False)

    class Meta:
        ordering = ['created_at', 'id']
        constraints = [
            models.CheckConstraint(
                condition=(
                    Q(deleted_at__isnull=False, text='', audio='', duration_seconds__isnull=True)
                    | Q(deleted_at__isnull=True)
                    & (
                        (~Q(text='') & Q(audio='') & Q(duration_seconds__isnull=True))
                        | (Q(text='') & ~Q(audio='') & Q(duration_seconds__isnull=False))
                    )
                ),
                name='discussion_message_text_xor_voice',
            ),
        ]

    @property
    def is_voice(self):
        return bool(self.audio)

    @property
    def is_deleted(self):
        return self.deleted_at is not None

    def __str__(self):
        if self.is_deleted:
            body = '[deleted]'
        else:
            body = f"[voice {self.duration_seconds}s]" if self.is_voice else self.text[:30]
        return f"{self.sender} -> room: {body}"


class DiscussionReadState(models.Model):
    """How far each user has read the discussion room: unread = messages with a
    higher id, not sent by the user and not deleted."""

    user = models.OneToOneField(
        settings.AUTH_USER_MODEL, on_delete=models.CASCADE, related_name='room_read_state'
    )
    last_read_id = models.PositiveBigIntegerField(default=0)

    def __str__(self):
        return f"{self.user} read room up to #{self.last_read_id}"
