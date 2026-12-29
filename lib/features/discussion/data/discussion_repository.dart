import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_state.dart';
import '../../../core/network/api_client.dart';
import '../../../core/network/api_endpoints.dart';
import '../../chat/data/chat_repository.dart';
import '../../chat/data/voice_platform.dart';
import 'discussion_message_model.dart';

/// One response of GET room/messages/: messages oldest to newest, the ids
/// deleted since the last poll, and the server time to send back with the
/// next one ([DiscussionRepository.getMessages] since).
class RoomPage {
  const RoomPage(this.messages, this.deletedIds, this.serverTime, {this.hasOlder = false});
  final List<DiscussionMessageModel> messages;
  final List<int> deletedIds;
  final String? serverTime;

  /// Messages older than this page exist (meaningless for a poll)
  final bool hasOlder;
}

class DiscussionRepository {
  DiscussionRepository(this._client);
  final ApiClient _client;

  /// No params: the newest [ChatRepository.firstPageSize] messages. [afterId]:
  /// every newer message (polling). [beforeId]: the
  /// [ChatRepository.olderPageSize] older ones.
  /// [since]: server_time of the previous response. A poll also returns the
  /// messages edited and the ids deleted since then.
  Future<RoomPage> getMessages({int? afterId, int? beforeId, String? since}) async {
    final pageSize = beforeId == null ? ChatRepository.firstPageSize : ChatRepository.olderPageSize;
    try {
      final response = await _client.raw.get(
        ApiEndpoints.roomMessages,
        queryParameters: {
          if (afterId != null) 'after_id': afterId,
          if (beforeId != null) 'before_id': beforeId,
          if (afterId == null) 'page_size': pageSize,
          if (since != null) 'deleted_since': since,
          if (since != null && afterId != null) 'edited_since': since,
        },
      );
      final data = response.data as Map<String, dynamic>;
      final messages = (data['messages'] as List)
          .map((e) => DiscussionMessageModel.fromJson(e as Map<String, dynamic>))
          .toList();
      return RoomPage(
        messages,
        (data['deleted_ids'] as List? ?? const []).cast<int>(),
        data['server_time'] as String?,
        // An older server does not say: a full page probably has more before it
        hasOlder: data['has_older'] as bool? ?? messages.length >= pageSize,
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

  /// The user's own text messages only (the server refuses others).
  Future<DiscussionMessageModel> edit(int messageId, String text) async {
    try {
      final response = await _client.raw.patch(ApiEndpoints.roomMessage(messageId), data: {'text': text});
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
