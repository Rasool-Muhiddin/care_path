import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/time/baghdad_time.dart';
import '../../../core/widgets/glass_container.dart';
import '../../../core/widgets/ltr_scope.dart';
import '../../chat/data/chat_repository.dart';
import '../../chat/presentation/voice_message_widgets.dart';
import '../data/discussion_message_model.dart';
import '../logic/discussion_notifier.dart';

/// Shared discussion room for all doctors and engineers: scientific
/// discussion, questions and answers. Text and voice messages; each message
/// shows the sender's name, role and time. Long-press (or the menu) on a
/// message you may delete to remove it.
class DiscussionRoomScreen extends ConsumerStatefulWidget {
  const DiscussionRoomScreen({super.key});

  @override
  ConsumerState<DiscussionRoomScreen> createState() => _DiscussionRoomScreenState();
}

class _DiscussionRoomScreenState extends ConsumerState<DiscussionRoomScreen> {
  final _controller = TextEditingController();
  final _scrollController = ScrollController();
  final _recorder = VoiceRecorderController();
  bool _isSending = false;
  bool _hasText = false;
  int? _lastMessageId;

  VoicePlaybackController? _playbackInstance;
  VoicePlaybackController get _playback =>
      _playbackInstance ??= VoicePlaybackController(ref.read(chatRepositoryProvider));

  @override
  void initState() {
    super.initState();
    _controller.addListener(() {
      final hasText = _controller.text.trim().isNotEmpty;
      if (hasText != _hasText) setState(() => _hasText = hasText);
    });
  }

  /// Jump to the newest message when one arrives (the list is reversed, so
  /// the bottom is offset 0) unless the user scrolled up to read history.
  void _followNewest(DiscussionState state) {
    final newest = state.messages.isEmpty ? null : state.messages.last.id;
    if (newest == null || newest == _lastMessageId) return;
    _lastMessageId = newest;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scrollController.hasClients) return;
      if (_scrollController.offset < 200) {
        _scrollController.animateTo(0, duration: const Duration(milliseconds: 200), curve: Curves.easeOut);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(discussionProvider);
    _followNewest(state);

    return LtrScope(
      child: Scaffold(
        extendBodyBehindAppBar: true,
        backgroundColor: AppGlassColors.baseDark,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          elevation: 0,
          foregroundColor: Colors.white,
          title: const Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Discussions', style: TextStyle(color: Colors.white, fontSize: 18)),
              Text('Doctors & engineers', style: TextStyle(color: Colors.white60, fontSize: 12)),
            ],
          ),
        ),
        body: AppGradientBackground(
          child: SafeArea(
            child: Column(
              children: [
                Expanded(child: _buildMessages(state)),
                Padding(
                  padding: const EdgeInsets.all(8),
                  child: ListenableBuilder(
                    listenable: _recorder,
                    builder: (context, _) => _recorder.isActive
                        ? VoiceRecordingBar(
                            recorder: _recorder,
                            isStaff: true,
                            isSending: _isSending,
                            onCancel: _recorder.discard,
                            onSend: _sendVoice,
                          )
                        : _buildComposer(),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildMessages(DiscussionState state) {
    if (state.isLoading && state.messages.isEmpty) {
      return const Center(child: CircularProgressIndicator(color: Colors.white));
    }
    if (state.loadFailed && state.messages.isEmpty) {
      return Center(
        child: TextButton.icon(
          onPressed: ref.read(discussionProvider.notifier).retry,
          icon: const Icon(Icons.refresh, color: Colors.white70),
          label: const Text("Couldn't load messages — retry", style: TextStyle(color: Colors.white70)),
        ),
      );
    }
    if (state.messages.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text(
            'No messages yet. Start a discussion or ask a question.',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.white60),
          ),
        ),
      );
    }
    final messages = state.messages;
    final extra = state.hasOlder ? 1 : 0;
    return NotificationListener<ScrollUpdateNotification>(
      // Reversed list: reaching the top means near maxScrollExtent
      onNotification: (n) {
        if (n.metrics.extentAfter < 80) ref.read(discussionProvider.notifier).loadOlder();
        return false;
      },
      child: ListView.builder(
        controller: _scrollController,
        reverse: true,
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: const EdgeInsets.all(12),
        itemCount: messages.length + extra,
        itemBuilder: (context, index) {
          if (index == messages.length) {
            return Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Center(
                child: state.isLoadingOlder
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white70),
                      )
                    : TextButton.icon(
                        onPressed: ref.read(discussionProvider.notifier).loadOlder,
                        icon: const Icon(Icons.history, size: 16, color: Colors.white70),
                        label: const Text('Load earlier messages', style: TextStyle(color: Colors.white70)),
                      ),
              ),
            );
          }
          final message = messages[messages.length - 1 - index];
          return _MessageBubble(
            message: message,
            playback: _playback,
            onPlaybackError: _showPlaybackError,
            onDelete: message.canDelete ? () => _confirmDelete(message) : null,
          );
        },
      ),
    );
  }

  Widget _buildComposer() {
    return GlassContainer(
      borderRadius: 24,
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              controller: _controller,
              minLines: 1,
              maxLines: 5,
              textCapitalization: TextCapitalization.sentences,
              style: const TextStyle(color: Colors.white),
              cursorColor: Colors.white,
              decoration: const InputDecoration(
                hintText: 'Write to doctors & engineers...',
                hintStyle: TextStyle(color: Colors.white54),
                border: InputBorder.none,
                contentPadding: EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              ),
            ),
          ),
          if (_hasText)
            IconButton(
              icon: const Icon(Icons.send, color: Colors.white),
              tooltip: 'Send',
              onPressed: _isSending ? null : _send,
            )
          else
            IconButton(
              icon: const Icon(Icons.mic, color: Colors.white),
              tooltip: 'Record a voice message',
              onPressed: _isSending ? null : _startRecording,
            ),
        ],
      ),
    );
  }

  Future<void> _send() async {
    final text = _controller.text;
    if (_isSending || text.trim().isEmpty) return;
    setState(() => _isSending = true);
    try {
      await ref.read(discussionProvider.notifier).sendText(text);
      if (mounted && _controller.text == text) _controller.clear();
    } catch (e) {
      _showError("Couldn't send the message", e);
    } finally {
      if (mounted) setState(() => _isSending = false);
    }
  }

  Future<void> _startRecording() async {
    await _playbackInstance?.stopAll();
    final result = await _recorder.start();
    if (!mounted) return;
    final message = switch (result) {
      VoiceStartResult.started => null,
      VoiceStartResult.permissionDenied =>
        'Microphone permission is needed to record. Allow it in the device settings and try again.',
      VoiceStartResult.failed => "Couldn't start recording, try again.",
    };
    if (message != null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
    }
  }

  Future<void> _sendVoice() async {
    if (_isSending) return;
    await _recorder.stop();
    if (!mounted) return;
    final path = _recorder.path;
    if (path == null || _recorder.isTooShort) {
      await _recorder.discard();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Recording too short.')));
      }
      return;
    }
    setState(() => _isSending = true);
    try {
      await ref.read(discussionProvider.notifier).sendVoice(path);
      await _recorder.discard();
    } catch (e) {
      _showError("Couldn't send the voice message", e);
    } finally {
      if (mounted) setState(() => _isSending = false);
    }
  }

  Future<void> _confirmDelete(DiscussionMessageModel message) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: AppGlassColors.baseDark,
        title: const Text('Delete message?', style: TextStyle(color: Colors.white)),
        content: Text(
          message.isMine
              ? 'It will be removed for everyone.'
              : "You're deleting ${message.senderName}'s message for everyone.",
          style: const TextStyle(color: Colors.white70),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete', style: TextStyle(color: AppAccent.unlinked)),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    if (_playback.isCurrent(message.id)) await _playback.stopAll();
    try {
      await ref.read(discussionProvider.notifier).delete(message.id);
    } catch (e) {
      _showError("Couldn't delete the message", e);
    }
  }

  void _showPlaybackError(Object e) => _showError("Couldn't play the voice message", e);

  void _showError(String what, Object e) {
    if (!mounted) return;
    final reason = e is ApiException ? e.message : 'Unexpected error';
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$what: $reason')));
  }

  @override
  void dispose() {
    _controller.dispose();
    _scrollController.dispose();
    _recorder.dispose();
    _playbackInstance?.dispose();
    super.dispose();
  }
}

class _MessageBubble extends StatelessWidget {
  const _MessageBubble({
    required this.message,
    required this.playback,
    required this.onPlaybackError,
    required this.onDelete,
  });

  final DiscussionMessageModel message;
  final VoicePlaybackController playback;
  final ValueChanged<Object> onPlaybackError;

  /// null = the user can't delete this message
  final VoidCallback? onDelete;

  Color get _roleColor => switch (message.senderRole) {
        'doctor' => AppAccent.doctor,
        'engineer' => AppAccent.clinic,
        _ => Colors.white60,
      };

  @override
  Widget build(BuildContext context) {
    final mine = message.isMine;
    final role = message.roleLabel;
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.8),
        child: GestureDetector(
          onLongPress: onDelete,
          child: Container(
            margin: const EdgeInsets.symmetric(vertical: 4),
            child: GlassContainer(
              borderRadius: 14,
              opacity: mine ? 0.22 : 0.10,
              padding: const EdgeInsets.fromLTRB(12, 8, 4, 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Text(
                          mine ? 'You' : message.senderName,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold),
                        ),
                      ),
                      if (role.isNotEmpty) ...[
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                          decoration: BoxDecoration(
                            color: _roleColor.withValues(alpha: 0.18),
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: _roleColor.withValues(alpha: 0.5)),
                          ),
                          child: Text(role, style: TextStyle(color: _roleColor, fontSize: 10, fontWeight: FontWeight.w700)),
                        ),
                      ],
                      if (onDelete != null)
                        SizedBox(
                          width: 28,
                          height: 24,
                          child: PopupMenuButton<String>(
                            padding: EdgeInsets.zero,
                            iconSize: 16,
                            tooltip: 'Message options',
                            icon: const Icon(Icons.more_vert, color: Colors.white54),
                            color: AppGlassColors.baseDark,
                            onSelected: (_) => onDelete!(),
                            itemBuilder: (context) => const [
                              PopupMenuItem(
                                value: 'delete',
                                child: Text('Delete', style: TextStyle(color: AppAccent.unlinked)),
                              ),
                            ],
                          ),
                        )
                      else
                        const SizedBox(width: 8),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: message.isVoice
                        ? VoiceMessageContent(message: message, playback: playback, onError: onPlaybackError)
                        : SelectableText(message.text, style: const TextStyle(color: Colors.white, fontSize: 14)),
                  ),
                  const SizedBox(height: 2),
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: Text(
                      formatRoomTime(message.createdAt),
                      style: const TextStyle(color: Colors.white54, fontSize: 10.5),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// Baghdad time: "14:05" today, "12 Dec 14:05" this year, else with the year.
String formatRoomTime(DateTime t) {
  final b = toBaghdad(t);
  final hm = '${b.hour.toString().padLeft(2, '0')}:${b.minute.toString().padLeft(2, '0')}';
  if (isBaghdadToday(t)) return hm;
  final day = '${b.day} ${_months[b.month - 1]}';
  return b.year == toBaghdad(DateTime.now()).year ? '$day $hm' : '$day ${b.year} $hm';
}
