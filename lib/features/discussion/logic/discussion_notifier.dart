import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_state.dart';
import '../../../core/notifications/fcm_service.dart';
import '../../chat/logic/message_merge.dart';
import '../data/discussion_message_model.dart';
import '../data/discussion_repository.dart';

class DiscussionState {
  const DiscussionState({
    this.messages = const [],
    this.isLoading = false,
    this.hasOlder = false,
    this.isLoadingOlder = false,
    this.loadFailed = false,
  });

  final List<DiscussionMessageModel> messages;
  final bool isLoading;
  final bool hasOlder;
  final bool isLoadingOlder;

  /// The first load failed (nothing to show yet)
  final bool loadFailed;

  DiscussionState copyWith({
    List<DiscussionMessageModel>? messages,
    bool? isLoading,
    bool? hasOlder,
    bool? isLoadingOlder,
    bool? loadFailed,
  }) =>
      DiscussionState(
        messages: messages ?? this.messages,
        isLoading: isLoading ?? this.isLoading,
        hasOlder: hasOlder ?? this.hasOlder,
        isLoadingOlder: isLoadingOlder ?? this.isLoadingOlder,
        loadFailed: loadFailed ?? this.loadFailed,
      );

  /// [messages] by identity: the list is replaced only when it changes
  @override
  bool operator ==(Object other) =>
      other is DiscussionState &&
      identical(other.messages, messages) &&
      other.isLoading == isLoading &&
      other.hasOlder == hasOlder &&
      other.isLoadingOlder == isLoadingOlder &&
      other.loadFailed == loadFailed;

  @override
  int get hashCode => Object.hash(identityHashCode(messages), isLoading, hasOlder, isLoadingOlder, loadFailed);
}

/// The discussion room screen's messages: opens at the newest page, polls
/// with ?after_id (and since when, for messages edited or deleted by others),
/// loads older pages with ?before_id. Same pattern as ChatNotifier.
class DiscussionNotifier extends StateNotifier<DiscussionState> {
  DiscussionNotifier(this._repo, Stream<void> incoming) : super(const DiscussionState()) {
    _load();
    _pollTimer = Timer.periodic(_pollInterval, (_) => _load(silent: true));
    // Push for the room while the app is open: refresh now, not at the next tick
    _incomingSubscription = incoming.listen((_) => _load(silent: true));
  }

  final DiscussionRepository _repo;
  Timer? _pollTimer;
  StreamSubscription<void>? _incomingSubscription;

  /// Newest id the server returned to a poll (not our own sends, so a message
  /// from someone else saved just before ours is never skipped).
  int? _lastPolledId;
  String? _serverTime;

  /// Oldest id loaded so far, also when that message has since been deleted
  int? _oldestId;
  bool _isLoading = false;
  bool _reloadQueued = false;

  static const _pollInterval = Duration(seconds: 8);

  /// A poll without news (every 8 s) does not rebuild the screen
  @override
  bool updateShouldNotify(DiscussionState old, DiscussionState current) => old != current;

  Future<void> _load({bool silent = false}) async {
    if (_isLoading) {
      _reloadQueued = true;
      return;
    }
    _isLoading = true;
    if (!silent) state = state.copyWith(isLoading: true, loadFailed: false);
    try {
      final afterId = _lastPolledId;
      final page = await _repo.getMessages(
        // An empty room has no id yet: keep asking for the newest page
        afterId: afterId,
        since: _serverTime,
      );
      if (!mounted) return;
      for (final message in page.messages) {
        if (_lastPolledId == null || message.id > _lastPolledId!) _lastPolledId = message.id;
      }
      // A poll may also have edited messages that are not loaded yet
      if (afterId == null && page.messages.isNotEmpty) _oldestId = page.messages.first.id;
      _serverTime = page.serverTime ?? _serverTime;
      state = state.copyWith(
        messages: mergeLoaded(_without(state.messages, page.deletedIds), page.messages, afterId: afterId),
        isLoading: false,
        loadFailed: false,
        hasOlder: afterId == null ? page.hasOlder : null,
      );
    } catch (_) {
      if (!silent && mounted) state = state.copyWith(isLoading: false, loadFailed: true);
    } finally {
      _isLoading = false;
      if (_reloadQueued && mounted) {
        _reloadQueued = false;
        _load(silent: true);
      }
    }
  }

  static List<DiscussionMessageModel> _without(List<DiscussionMessageModel> messages, List<int> ids) {
    if (ids.isEmpty) return messages;
    final gone = ids.toSet();
    if (!messages.any((m) => gone.contains(m.id))) return messages;
    return messages.where((m) => !gone.contains(m.id)).toList();
  }

  Future<void> loadOlder() async {
    final before = _oldestId;
    if (!state.hasOlder || state.isLoadingOlder || before == null) return;
    state = state.copyWith(isLoadingOlder: true);
    try {
      final page = await _repo.getMessages(beforeId: before);
      if (!mounted) return;
      if (page.messages.isNotEmpty) _oldestId = page.messages.first.id;
      state = state.copyWith(
        messages: addNew(state.messages, page.messages),
        hasOlder: page.hasOlder,
        isLoadingOlder: false,
      );
    } catch (_) {
      if (mounted) state = state.copyWith(isLoadingOlder: false);
    }
  }

  void retry() => _load();

  /// Throws on failure so the screen keeps the text and shows the error.
  Future<void> sendText(String text) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;
    final sent = await _repo.sendText(trimmed);
    if (!mounted) return;
    state = state.copyWith(messages: addNew(state.messages, [sent]));
  }

  /// Throws on failure so the edit dialog shows why.
  Future<void> edit(int messageId, String text) async {
    final edited = await _repo.edit(messageId, text);
    if (!mounted) return;
    state = state.copyWith(messages: replaceEdited(state.messages, [edited]));
  }

  Future<void> sendVoice(String recording) async {
    final sent = await _repo.sendVoice(recording);
    if (!mounted) return;
    state = state.copyWith(messages: addNew(state.messages, [sent]));
  }

  /// Throws on failure (e.g. 403) so the screen can show why.
  Future<void> delete(int messageId) async {
    await _repo.delete(messageId);
    if (!mounted) return;
    state = state.copyWith(messages: _without(state.messages, [messageId]));
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _incomingSubscription?.cancel();
    super.dispose();
  }
}

/// autoDispose: polling stops as soon as the room screen closes.
final discussionProvider =
    StateNotifierProvider.autoDispose<DiscussionNotifier, DiscussionState>((ref) {
  ref.watch(authStateProvider);
  return DiscussionNotifier(ref.watch(discussionRepositoryProvider), FcmService.instance.roomMessages);
});

/// Unread messages in the room (home screen badge). Polls every 30 s, and at
/// once when a room push arrives; stops when nobody listens or on logout.
final roomUnreadProvider = StreamProvider.autoDispose<int>((ref) async* {
  final auth = ref.watch(authStateProvider);
  if (auth is! AuthAuthenticated || auth.user.role.discussionRoute == null) return;
  final repo = ref.watch(discussionRepositoryProvider);

  var active = true;
  Completer<void>? wake;
  final incoming = FcmService.instance.roomMessages.listen((_) {
    final pending = wake;
    if (pending != null && !pending.isCompleted) pending.complete();
  });
  ref.onDispose(() {
    active = false;
    incoming.cancel();
  });

  while (active) {
    try {
      yield await repo.unreadCount();
    } catch (_) {
      yield 0;
    }
    final next = Completer<void>();
    wake = next;
    await Future.any([Future<void>.delayed(const Duration(seconds: 30)), next.future]);
  }
});
