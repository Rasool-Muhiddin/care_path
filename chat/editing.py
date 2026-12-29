"""Editing a sent text message, in the case chats and the discussion room: the
sender's own text messages only. The replaced text is kept in MessageEdit. No
push notification; open chats pick the edit up with their next poll
(?edited_since=, edited_since_filter)."""

from datetime import timedelta

from django.db import transaction
from django.db.models import Q
from django.shortcuts import get_object_or_404
from django.utils import timezone
from rest_framework import serializers
from rest_framework.exceptions import PermissionDenied, ValidationError

from config.drf import int_query_param, since_query_param

from .models import ChatMessage, MessageEdit

# A poll repeats the edits of the last seconds before its ?edited_since=: an
# edit is stamped just before it is saved, so the previous poll may have run
# in between. Clients ignore an edit they already have (same edited_at).
EDIT_OVERLAP = timedelta(seconds=30)


class MessageTextSerializer(serializers.Serializer):
    """The body of an edit. trim_whitespace: a blank text is an error."""

    text = serializers.CharField()


def poll_filter(request):
    """Which messages a chat asks for with ?after_id=: the newer ones, and with
    ?edited_since=<server_time of the previous response> also the older ones
    edited since then (apps up to 0.1.18 do not send it). None: not a poll."""
    after_id = int_query_param(request, 'after_id')
    if after_id is None:
        return None
    wanted = Q(id__gt=after_id)
    since = since_query_param(request, 'edited_since')
    if since is not None:
        wanted |= Q(edited_at__gte=since - EDIT_OVERLAP)
    return wanted


def edit_message(request, queryset, message_id, check_allowed=None):
    """The message of [queryset] with the text of the request body.
    [check_allowed]: raises when the user may not write in the chat (anymore)."""
    with transaction.atomic():
        # Locked: two edits at once must both end up in the history
        message = get_object_or_404(queryset.select_for_update(), pk=message_id)
        if message.sender_id is None or message.sender_id != request.user.id:
            raise PermissionDenied('You can only edit your own messages.')
        if check_allowed is not None:
            check_allowed()
        if message.is_voice:
            raise ValidationError({'text': 'A voice message cannot be edited.'})
        body = MessageTextSerializer(data=request.data)
        body.is_valid(raise_exception=True)
        text = body.validated_data['text']
        if text != message.text:
            now = timezone.now()
            target = 'chat_message' if isinstance(message, ChatMessage) else 'room_message'
            MessageEdit.objects.create(**{target: message}, previous_text=message.text, replaced_at=now)
            message.text, message.edited_at = text, now
            message.save(update_fields=['text', 'edited_at'])
    return message
