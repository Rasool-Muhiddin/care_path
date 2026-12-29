"""Doctors & engineers discussion room: one shared group chat.

Access: IsRoomMember (all doctors, all engineers, superuser; never patients).
Paging and polling follow CaseMessagesView:
- no params: the newest ROOM_PAGE_SIZE messages (screen opens at the bottom)
- ?before_id=<id>: the ROOM_PAGE_SIZE messages older than it (scroll up)
- ?page_size=<n>: a smaller page in both cases (ROOM_PAGE_SIZE is the maximum)
- ?after_id=<id>: every newer message (polling); with ?edited_since=<server_time
  of the previous poll> also the older ones edited since then (chat/editing.py)
Messages are always returned oldest to newest. The response is an object:
    {"messages": [...], "has_older": bool, "deleted_ids": [...], "server_time": "<iso>"}
has_older is null in a poll. deleted_ids lists messages deleted since
?deleted_since=<server_time of the previous poll>, so open screens drop them
too. Opening or polling the room (not ?before_id) marks it read up to the
newest message, also when only a part of the history was loaded.
"""

from functools import partial

from django.db import transaction
from django.db.models import Max
from django.shortcuts import get_object_or_404
from django.utils import timezone
from rest_framework import generics, permissions, status
from rest_framework.exceptions import PermissionDenied
from rest_framework.response import Response
from rest_framework.views import APIView

from config.drf import int_query_param, latest_page, since_query_param

from .editing import edit_message, poll_filter
from .models import DiscussionMessage, DiscussionReadState
from .notifications import notify_room_in_background
from .permissions import IsRoomMember, can_delete_room_message
from .serializers import DiscussionMessageSerializer
from .views import voice_file_response

ROOM_PAGE_SIZE = 50
# Upper bound on deleted_ids in one poll (a client away for long reloads anyway)
DELETED_IDS_LIMIT = 500


def live_room_messages():
    return DiscussionMessage.objects.filter(deleted_at__isnull=True)


def mark_room_read(user, up_to_id):
    if not up_to_id:
        return
    state, _ = DiscussionReadState.objects.get_or_create(user=user)
    if up_to_id > state.last_read_id:
        DiscussionReadState.objects.filter(pk=state.pk, last_read_id__lt=up_to_id).update(
            last_read_id=up_to_id
        )


def room_unread_count(user):
    state = DiscussionReadState.objects.filter(user=user).first()
    last_read = state.last_read_id if state else 0
    return live_room_messages().filter(id__gt=last_read).exclude(sender=user).count()


class RoomMessagesView(generics.ListCreateAPIView):
    serializer_class = DiscussionMessageSerializer
    permission_classes = [permissions.IsAuthenticated, IsRoomMember]
    pagination_class = None

    def get_queryset(self):
        queryset = live_room_messages().select_related('sender')
        wanted = poll_filter(self.request)
        if wanted is not None:
            queryset = queryset.filter(wanted)
        before_id = int_query_param(self.request, 'before_id')
        if before_id is not None:
            queryset = queryset.filter(id__lt=before_id)
        return queryset

    def perform_create(self, serializer):
        serializer.save(sender=self.request.user)
        # Own message counts as read (the sender's badge never shows it)
        mark_room_read(self.request.user, serializer.instance.pk)
        transaction.on_commit(partial(notify_room_in_background, serializer.instance.pk))

    def list(self, request, *args, **kwargs):
        server_time = timezone.now()
        queryset = self.get_queryset()
        is_poll = int_query_param(request, 'after_id') is not None
        if is_poll:
            messages, has_older = list(queryset.order_by('id')), None
        else:
            messages, has_older = latest_page(request, queryset, ROOM_PAGE_SIZE)

        deleted_ids = []
        deleted_since = since_query_param(request, 'deleted_since')
        if deleted_since is not None:
            deleted_ids = list(
                DiscussionMessage.objects.filter(deleted_at__gte=deleted_since)
                .order_by('-deleted_at')
                .values_list('id', flat=True)[:DELETED_IDS_LIMIT]
            )

        if int_query_param(request, 'before_id') is None:
            newest = DiscussionMessage.objects.aggregate(m=Max('id'))['m']
            mark_room_read(request.user, newest)

        return Response({
            'messages': self.get_serializer(messages, many=True).data,
            'has_older': has_older,
            'deleted_ids': deleted_ids,
            'server_time': server_time.isoformat(),
        })


class RoomMessageDetailView(APIView):
    """PATCH {"text": ...}: the sender edits their own text message.

    DELETE: the sender deletes their own message; the manager and a
    superuser delete any message. Soft delete: content and voice file go,
    the row stays as a tombstone so polling clients drop it too. The edit
    history goes with the content."""

    permission_classes = [permissions.IsAuthenticated, IsRoomMember]

    def patch(self, request, message_id):
        message = edit_message(request, live_room_messages(), message_id)
        return Response(DiscussionMessageSerializer(message, context={'request': request}).data)

    def delete(self, request, message_id):
        message = get_object_or_404(live_room_messages(), pk=message_id)
        if not can_delete_room_message(request.user, message):
            raise PermissionDenied('You can only delete your own messages.')
        with transaction.atomic():
            audio_name, storage = message.audio.name, message.audio.storage
            message.text = ''
            message.audio = ''
            message.duration_seconds = None
            message.deleted_at = timezone.now()
            message.save(update_fields=['text', 'audio', 'duration_seconds', 'deleted_at'])
            message.edits.all().delete()
            if audio_name:
                transaction.on_commit(lambda: storage.delete(audio_name))
        return Response(status=status.HTTP_204_NO_CONTENT)


class RoomVoiceNoteView(APIView):
    permission_classes = [permissions.IsAuthenticated, IsRoomMember]

    def perform_content_negotiation(self, request, force=False):
        # The response is audio, not JSON: don't reject a request whose Accept is audio/* only
        return super().perform_content_negotiation(request, force=True)

    def get(self, request, message_id):
        message = get_object_or_404(live_room_messages().exclude(audio=''), pk=message_id)
        return voice_file_response(message)


class RoomUnreadCountView(APIView):
    permission_classes = [permissions.IsAuthenticated, IsRoomMember]

    def get(self, request):
        return Response({'unread': room_unread_count(request.user)})
