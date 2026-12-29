import '../../chat/data/chat_message_model.dart';

/// A message in the doctors & engineers discussion room
/// (GET/POST /api/chat/room/messages/).
class DiscussionMessageModel implements VoiceNote, EditableMessage {
  DiscussionMessageModel({
    required this.id,
    required this.senderId,
    required this.senderName,
    required this.senderRole,
    required this.text,
    required this.audioUrl,
    required this.durationSeconds,
    required this.createdAt,
    this.editedAt,
    required this.isMine,
    required this.canDelete,
  });

  @override
  final int id;

  /// null = the sender's account was deleted ("Deleted user")
  final int? senderId;
  final String senderName;

  /// "doctor" / "engineer"; null for a deleted account or a role-less admin
  final String? senderRole;

  /// Empty for a voice message
  final String text;
  @override
  final String? audioUrl;
  @override
  final int? durationSeconds;
  final DateTime createdAt;
  @override
  final DateTime? editedAt;
  final bool isMine;

  /// The server's answer: own message, or the caller is the manager / an admin
  final bool canDelete;

  bool get isVoice => audioUrl != null;

  @override
  String get voiceCacheKey => 'room-$id';

  /// "Doctor" / "Engineer" / "Admin" (a role-less superuser) / "" (deleted account)
  String get roleLabel => switch (senderRole) {
        'doctor' => 'Doctor',
        'engineer' => 'Engineer',
        _ => senderId == null ? '' : 'Admin',
      };

  factory DiscussionMessageModel.fromJson(Map<String, dynamic> json) => DiscussionMessageModel(
        id: json['id'] as int,
        senderId: json['sender'] as int?,
        senderName: json['sender_name'] as String? ?? '',
        senderRole: json['sender_role'] as String?,
        text: json['text'] as String? ?? '',
        audioUrl: json['kind'] == 'voice' ? json['audio_url'] as String? : null,
        durationSeconds: json['duration_seconds'] as int?,
        createdAt: DateTime.parse(json['created_at'] as String).toLocal(),
        editedAt: DateTime.tryParse(json['edited_at'] as String? ?? ''),
        isMine: json['is_mine'] as bool? ?? false,
        canDelete: json['can_delete'] as bool? ?? false,
      );
}
