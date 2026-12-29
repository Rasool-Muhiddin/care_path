from django.contrib import admin
from django.utils.text import Truncator

from .models import MessageEdit

# The chats themselves (ChatMessage, DiscussionMessage, DiscussionReadState)
# are deliberately not in the admin; they are read and moderated in the app.


@admin.register(MessageEdit)
class MessageEditAdmin(admin.ModelAdmin):
    """The earlier texts of edited messages: superusers only, read-only."""

    list_display = ('replaced_at', 'sender', 'chat', 'previous', 'current')
    list_filter = (('room_message', admin.EmptyFieldListFilter), 'chat_message__inquiry_type')
    search_fields = (
        '=chat_message__case__id', 'previous_text', 'chat_message__text', 'room_message__text',
        'chat_message__sender__username', 'room_message__sender__username',
    )
    search_help_text = 'Case number, sender username or text'
    date_hierarchy = 'replaced_at'
    list_select_related = ('chat_message__case__patient', 'chat_message__sender', 'room_message__sender')
    fields = readonly_fields = ('sender', 'chat', 'sent_at', 'replaced_at', 'previous_text', 'current_text')
    actions = None

    @admin.display(description='sender')
    def sender(self, obj):
        return obj.message.sender or 'Deleted user'

    @admin.display(description='chat')
    def chat(self, obj):
        if obj.chat_message is None:
            return 'Discussion room'
        return f'{obj.chat_message.case} – {obj.chat_message.get_inquiry_type_display()}'

    @admin.display(description='sent at')
    def sent_at(self, obj):
        return obj.message.created_at

    @admin.display(description='text now')
    def current_text(self, obj):
        return obj.message.text or '[deleted]'

    @admin.display(description='previous text')
    def previous(self, obj):
        return Truncator(obj.previous_text).chars(60)

    @admin.display(description='text now')
    def current(self, obj):
        return Truncator(self.current_text(obj)).chars(60)

    def has_module_permission(self, request):
        return request.user.is_superuser

    def has_view_permission(self, request, obj=None):
        return request.user.is_superuser

    def has_add_permission(self, request):
        return False

    def has_change_permission(self, request, obj=None):
        return False

    def has_delete_permission(self, request, obj=None):
        # Not from here. Elsewhere the admin asks this before it deletes a case
        # or an account, which takes the history of its messages along.
        match = request.resolver_match
        return request.user.is_superuser and not (match and (match.url_name or '').startswith('chat_messageedit_'))
