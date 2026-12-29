enum InquiryType {
  technical,
  medical;

  String get apiValue => name;

  String get arabicLabel => switch (this) {
        InquiryType.technical => 'استفسار تقني يخص الجهاز',
        InquiryType.medical => 'استفسار طبي يخص الحالة',
      };

  static InquiryType fromApiValue(String? value) =>
      value == InquiryType.technical.apiValue
          ? InquiryType.technical
          : InquiryType.medical;
}

/// A message that may carry a voice note: what the voice widgets
/// (VoicePlaybackController, VoiceMessageContent) and VoiceCache need.
/// Implemented by case chat messages and discussion room messages.
abstract interface class VoiceNote {
  int get id;

  /// Server path of the audio file (relative, needs the login token); null for text
  String? get audioUrl;
  int? get durationSeconds;

  /// VoiceCache key: unique across case chat and the discussion room, whose
  /// message ids overlap.
  String get voiceCacheKey;
}

/// What merging edits into an open chat needs (logic/message_merge.dart).
abstract interface class EditableMessage {
  int get id;

  /// The sender's last edit of the text; null = never edited
  DateTime? get editedAt;
}

class ChatMessageModel implements VoiceNote, EditableMessage {
  @override
  final int id;
  final int caseId;
  /// null = the sender's account was deleted (shown as "Deleted user").
  final int? senderId;
  final String senderName;
  final String? senderRole;
  final InquiryType inquiryType;
  /// فارغ في الرسالة الصوتية
  final String text;

  /// مسار ملف الرسالة الصوتية في الخادم (نسبي، يتطلب توكن الدخول)؛ null للنص
  @override
  final String? audioUrl;
  @override
  final int? durationSeconds;
  final DateTime createdAt;
  @override
  final DateTime? editedAt;
  final bool isRead;
  final bool isMine;

  ChatMessageModel({
    required this.id,
    required this.caseId,
    required this.senderId,
    required this.senderName,
    this.senderRole,
    required this.inquiryType,
    required this.text,
    this.audioUrl,
    this.durationSeconds,
    required this.createdAt,
    this.editedAt,
    required this.isRead,
    required this.isMine,
  });

  bool get isVoice => audioUrl != null;

  // Same file name as before the discussion room, so cached files stay valid
  @override
  String get voiceCacheKey => '$id';

  factory ChatMessageModel.fromJson(Map<String, dynamic> json) => ChatMessageModel(
        id: json['id'],
        caseId: json['case'],
        senderId: json['sender'],
        senderName: json['sender_name'] ?? '',
        senderRole: json['sender_role'],
        inquiryType: InquiryType.fromApiValue(json['inquiry_type'] as String?),
        text: json['text'] ?? '',
        audioUrl: json['kind'] == 'voice' ? json['audio_url'] as String? : null,
        durationSeconds: json['duration_seconds'] as int?,
        createdAt: DateTime.parse(json['created_at']).toLocal(),
        editedAt: DateTime.tryParse(json['edited_at'] as String? ?? ''),
        isRead: json['is_read'] ?? false,
        isMine: json['is_mine'] ?? false,
      );
}
