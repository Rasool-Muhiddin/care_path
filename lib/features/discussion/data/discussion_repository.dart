import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_state.dart';
import '../../../core/network/api_client.dart';
import '../../../core/network/api_endpoints.dart';
import '../../chat/data/voice_platform.dart';
import 'discussion_message_model.dart';

/// One response of GET room/messages/: messages oldest to newest, the ids
/// deleted since the last poll, and the server time to send back as
/// deleted_since next time.
class RoomPage {
  const RoomPage(this.messages, this.deletedIds, this.serverTime);
  final List<DiscussionMessageModel> messages;
  final List<int> deletedIds;
  final String? serverTime;
}

class DiscussionRepository {
  DiscussionRepository(this._client);
  final ApiClient _client;

  /// Server page size (chat.room_views.ROOM_PAGE_SIZE)
  static const pageSize = 50;

  /// No params: the newest [pageSize] messages. [afterId]: every newer
  /// message (polling). [beforeId]: the [pageSize] older ones (scroll up).
  /// [deletedSince]: server_time of the previous response.
  Future<RoomPage> getMessages({int? afterId, int? beforeId, String? deletedSince}) async {
    try {
      final response = await _client.raw.get(
        ApiEndpoints.roomMessages,
        queryParameters: {
          if (afterId != null) 'after_id': afterId,
          if (beforeId != null) 'before_id': beforeId,
          if (deletedSince != null) 'deleted_since': deletedSince,
        },
      );
      final data = response.data as Map<String, dynamic>;
      return RoomPage(
        (data['messages'] as List)
            .map((e) => DiscussionMessageModel.fromJson(e as Map<String, dynamic>))
            .toList(),
        (data['deleted_ids'] as List? ?? const []).cast<int>(),
        data['server_time'] as String?,
      );
    } on DioException catch (e) {
      throw _client.mapError(e);
    }
  }

  Future<DiscussionMessageModel> sendText(String text) async {
    try {
      final response = await _client.raw.post(ApiEndpoints.roomMessages, data: {'text': text});
      return DiscussionMessageModel.fromJson(response.data as Map<String, dynamic>);
    } on DioException catch (e) {
      throw _client.mapError(e);
    }
  }

  /// Same upload path as case chat voice notes (m4a file on Android/iOS, blob
  /// URL on web; the server transcodes with ffmpeg).
  Future<DiscussionMessageModel> sendVoice(String recording) async {
    try {
      final response = await _client.raw.post(
        ApiEndpoints.roomMessages,
        data: FormData.fromMap({'audio': await voiceUploadFile(recording)}),
        options: Options(sendTimeout: const Duration(seconds: 60)),
      );
      return DiscussionMessageModel.fromJson(response.data as Map<String, dynamic>);
    } on DioException catch (e) {
      throw _client.mapError(e);
    }
  }

  Future<void> delete(int messageId) async {
    try {
      await _client.raw.delete(ApiEndpoints.roomMessage(messageId));
    } on DioException catch (e) {
      throw _client.mapError(e);
    }
  }

  Future<int> unreadCount() async {
    try {
      final response = await _client.raw.get(ApiEndpoints.roomUnreadCount);
      return (response.data as Map<String, dynamic>)['unread'] as int? ?? 0;
    } on DioException catch (e) {
      throw _client.mapError(e);
    }
  }
}

final discussionRepositoryProvider = Provider<DiscussionRepository>((ref) {
  return DiscussionRepository(ref.watch(apiClientProvider));
});
