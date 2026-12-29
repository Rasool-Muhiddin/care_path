from django.urls import path
from .room_views import RoomMessageDetailView, RoomMessagesView, RoomUnreadCountView, RoomVoiceNoteView
from .views import (
    CaseMessageDetailView,
    CaseMessagesView,
    CaseReplyRightsView,
    EngineerInboxView,
    LinkedPatientsView,
    UnreadCountView,
    VoiceNoteView,
)

urlpatterns = [
    path('cases/<int:case_id>/messages/', CaseMessagesView.as_view(), name='case-messages'),
    path('cases/<int:case_id>/reply-rights/', CaseReplyRightsView.as_view(), name='case-reply-rights'),
    path('messages/<int:message_id>/', CaseMessageDetailView.as_view(), name='chat-message'),
    path('messages/<int:message_id>/audio/', VoiceNoteView.as_view(), name='chat-voice-note'),
    path('unread-count/', UnreadCountView.as_view(), name='chat-unread-count'),
    path('engineer/inbox/', EngineerInboxView.as_view(), name='engineer-inbox'),
    path('engineer/patients/', LinkedPatientsView.as_view(), name='engineer-linked-patients'),
    # Doctors & engineers discussion room
    path('room/messages/', RoomMessagesView.as_view(), name='room-messages'),
    path('room/messages/<int:message_id>/', RoomMessageDetailView.as_view(), name='room-message'),
    path('room/messages/<int:message_id>/audio/', RoomVoiceNoteView.as_view(), name='room-voice-note'),
    path('room/unread-count/', RoomUnreadCountView.as_view(), name='room-unread-count'),
]
