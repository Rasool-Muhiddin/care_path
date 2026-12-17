from django.contrib import admin, messages
from django.db import transaction
from django.utils import timezone

from axon_admin.actions import ExportActionsMixin, confirm_action

from .models import ChatMessage, DiscussionMessage, DiscussionReadState


def _kind(obj):
    if getattr(obj, 'is_deleted', False):
        return 'deleted'
    return 'voice' if obj.is_voice else 'text'


@admin.register(ChatMessage)
class ChatMessageAdmin(ExportActionsMixin, admin.ModelAdmin):
    """Patient chats (read-only: content is the patient's medical
    correspondence). Delete removes the message and its voice file."""

    list_display = ('id', 'case', 'sender', 'inquiry_type', 'kind', 'preview', 'is_read', 'created_at')
    list_filter = ('inquiry_type', 'is_read', 'sender__role')
    search_fields = ('=case__id', 'case__patient__username', 'sender__username', 'text')
    date_hierarchy = 'created_at'
    ordering = ('-created_at', '-id')
    list_select_related = ('case__patient', 'sender')
    readonly_fields = ('case', 'sender', 'inquiry_type', 'text', 'audio', 'duration_seconds', 'created_at')
    fields = readonly_fields + ('is_read',)
    export_exclude = ('audio',)

    @admin.display(description='kind')
    def kind(self, obj):
        return _kind(obj)

    @admin.display(description='text')
    def preview(self, obj):
        return (obj.text[:60] + '…') if len(obj.text) > 60 else obj.text

    def has_add_permission(self, request):
        return False


def soft_delete_message(message):
    """Hide a discussion message like the app's delete, but keep a backup
    (moderation_backup) so it can be restored from here."""
    message.moderation_backup = {
        'text': message.text,
        'audio': message.audio.name or '',
        'duration_seconds': message.duration_seconds,
    }
    message.text = ''
    message.audio = ''
    message.duration_seconds = None
    message.deleted_at = timezone.now()
    message.save(update_fields=['text', 'audio', 'duration_seconds', 'deleted_at', 'moderation_backup'])


def restore_message(message):
    backup = message.moderation_backup or {}
    message.text = backup.get('text') or ''
    message.audio = backup.get('audio') or ''
    message.duration_seconds = backup.get('duration_seconds')
    message.deleted_at = None
    message.moderation_backup = None
    message.save(update_fields=['text', 'audio', 'duration_seconds', 'deleted_at', 'moderation_backup'])


@admin.register(DiscussionMessage)
class DiscussionMessageAdmin(ExportActionsMixin, admin.ModelAdmin):
    """Moderation of the doctors & engineers discussion room.

    - "Soft-delete": hides the message in the app; restorable here.
    - "Restore": only for messages soft-deleted here (a message its sender
      deleted in the app has no content left).
    - Delete (standard): removes the row and its voice file for good.
    """

    list_display = ('id', 'sender', 'kind', 'preview', 'created_at', 'deleted_at', 'restorable')
    list_filter = (('deleted_at', admin.EmptyFieldListFilter), 'sender__role')
    search_fields = ('text', 'sender__username', 'sender__first_name', 'sender__last_name')
    date_hierarchy = 'created_at'
    ordering = ('-created_at', '-id')
    list_select_related = ('sender',)
    readonly_fields = ('sender', 'text', 'audio', 'duration_seconds', 'created_at', 'deleted_at')
    export_exclude = ('audio',)
    actions = ('soft_delete', 'restore')

    @admin.display(description='kind')
    def kind(self, obj):
        return _kind(obj)

    @admin.display(description='text')
    def preview(self, obj):
        if obj.is_deleted and obj.moderation_backup:
            text = obj.moderation_backup.get('text') or '[voice]'
            return f'[hidden] {text[:50]}'
        return (obj.text[:60] + '…') if len(obj.text) > 60 else obj.text

    @admin.display(description='restorable', boolean=True)
    def restorable(self, obj):
        return bool(obj.is_deleted and obj.moderation_backup)

    def has_add_permission(self, request):
        return False

    @admin.action(description='Soft-delete selected messages (hide in the app)')
    def soft_delete(self, request, queryset):
        page = confirm_action(
            self, request, queryset.filter(deleted_at__isnull=True), action='soft_delete',
            title='Soft-delete messages',
            message='The selected messages disappear from the discussion room. You can restore them here later.',
            button='Yes, hide them', danger=True,
        )
        if page is not None:
            return page
        with transaction.atomic():
            messages_ = list(queryset.select_for_update().filter(deleted_at__isnull=True))
            for message in messages_:
                soft_delete_message(message)
        self.message_user(request, f'{len(messages_)} message(s) hidden.', messages.SUCCESS)
        return None

    @admin.action(description='Restore selected messages (soft-deleted here)')
    def restore(self, request, queryset):
        restorable = [m for m in queryset.filter(deleted_at__isnull=False) if m.moderation_backup]
        with transaction.atomic():
            for message in restorable:
                restore_message(message)
        skipped = queryset.filter(deleted_at__isnull=False).count() - len(restorable)
        msg = f'{len(restorable)} message(s) restored.'
        if skipped:
            msg += f' {skipped} deleted by their sender in the app cannot be restored.'
        self.message_user(request, msg, messages.SUCCESS if restorable else messages.WARNING)


@admin.register(DiscussionReadState)
class DiscussionReadStateAdmin(admin.ModelAdmin):
    list_display = ('user', 'last_read_id')
    search_fields = ('user__username',)
    autocomplete_fields = ('user',)
