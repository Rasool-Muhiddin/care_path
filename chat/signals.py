from django.db import transaction
from django.db.models.signals import post_delete
from django.dispatch import receiver

from .models import ChatMessage, DiscussionMessage


@receiver(post_delete, sender=ChatMessage)
@receiver(post_delete, sender=DiscussionMessage)
def delete_voice_file(sender, instance, **kwargs):
    """حذف الرسالة (حذف حساب المريض، حذف حالة، الأدمن) يحذف ملفها الصوتي من
    القرص. يعمل مع الحذف المتسلسل (CASCADE) أيضاً. رسالة تبقى بمرسل NULL
    ("Deleted user") لا تُحذف فيبقى ملفها.

    بعد نجاح المعاملة فقط: لو تراجعت المعاملة تبقى الرسالة وملفها معاً.
    """
    if instance.audio:
        name, storage = instance.audio.name, instance.audio.storage
        transaction.on_commit(lambda: storage.delete(name))
    # A message hidden from the admin keeps its voice file for "Restore"
    backup = getattr(instance, 'moderation_backup', None) or {}
    if backup.get('audio'):
        storage = instance.audio.storage
        transaction.on_commit(lambda: storage.delete(backup['audio']))
