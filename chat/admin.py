from django.contrib import admin

from .models import DiscussionMessage


@admin.register(DiscussionMessage)
class DiscussionMessageAdmin(admin.ModelAdmin):
    """Moderation of the doctors & engineers discussion room. Deleting here
    removes the row and its voice file (chat.signals)."""

    list_display = ('id', 'sender', 'kind', 'created_at', 'deleted_at')
    list_filter = ('deleted_at',)
    search_fields = ('text', 'sender__username', 'sender__first_name', 'sender__last_name')
    readonly_fields = ('sender', 'text', 'audio', 'duration_seconds', 'created_at', 'deleted_at')

    @admin.display(description='kind')
    def kind(self, obj):
        if obj.is_deleted:
            return 'deleted'
        return 'voice' if obj.is_voice else 'text'

    def has_add_permission(self, request):
        return False
