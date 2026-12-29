import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/time/baghdad_time.dart';
import '../../../core/widgets/glass_container.dart';
import '../../../core/widgets/ltr_scope.dart';
import '../../../core/widgets/skeleton.dart';
import '../../chat/data/chat_repository.dart';
import '../../chat/presentation/chat_message_list.dart';
import '../../chat/presentation/message_editing.dart';
import '../../chat/presentation/voice_message_widgets.dart';
import '../data/discussion_message_model.dart';
import '../logic/discussion_notifier.dart';

/// Shared discussion room for all doctors and engineers: scientific
/// discussion, questions and answers. Text and voice messages; each message
/// shows the sender's name, role and time. Long-press (or the menu) on a
/// message to edit your own text or to delete what you may delete.
class DiscussionRoomScreen extends ConsumerStatefulWidget {
  const DiscussionRoomScreen({super.key});

  @override
  ConsumerState<DiscussionRoomScreen> createState() => _DiscussionRoomScreenState();
}

class _DiscussionRoomScreenState extends ConsumerState<DiscussionRoomScreen> {
  final _controller = TextEditingController();
  final _recorder = VoiceRecorderController();

  // Not setState: typing and sending rebuild the composer only, not the messages
  final _isSending = ValueNotifier(false);
  final _hasText = ValueNotifier(false);

  VoicePlaybackController? _playbackInstance;
  VoicePlaybackController get _playback =>
      _playbackInstance ??= VoicePlaybackController(ref.read(chatRepositoryProvider));

  @override
  void initState() {
    super.initState();
    _controller.addListener(() => _hasText.value = _controller.text.trim().isNotEmpty);
  }

  @override
  Widget build(BuildContext context) {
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
                Expanded(child: Consumer(builder: (context, ref, _) => _buildMessages(ref))),
                Padding(
                  padding: const EdgeInsets.all(8),
                  child: ListenableBuilder(
                    listenable: Listenable.merge([_recorder, _isSending, _hasText]),
                    builder: (context, _) => _recorder.isActive
                        ? VoiceRecordingBar(
                            recorder: _recorder,
                            isStaff: true,
                            isSending: _isSending.value,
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

  Widget _buildMessages(WidgetRef ref) {
    final state = ref.watch(discussionProvider);
    if (state.isLoading && state.messages.isEmpty) {
      return const SkeletonChat();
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
    if (state.messages.isEmpty && !state.hasOlder) {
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
    return ChatMessageList<DiscussionMessageModel>(
      messages: state.messages,
      idOf: (m) => m.id,
      isMine: (m) => m.isMine,
      hasOlder: state.hasOlder,
      isLoadingOlder: state.isLoadingOlder,
      onLoadOlder: ref.read(discussionProvider.notifier).loadOlder,
      loadOlderLabel: 'Load earlier messages',
      itemBuilder: (context, message) => _MessageBubble(
        message: message,
        playback: _playback,
        onPlaybackError: _showPlaybackError,
        actions: [
          if (message.isMine && !message.isVoice) ...[
            MessageAction.edit(() => _edit(message), isStaff: true),
            MessageAction(Icons.copy, 'Copy', () => Clipboard.setData(ClipboardData(text: message.text))),
          ],
          if (message.canDelete)
            MessageAction(Icons.delete_outline, 'Delete', () => _confirmDelete(message), color: AppAccent.unlinked),
        ],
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
          if (_hasText.value)
            IconButton(
              icon: const Icon(Icons.send, color: Colors.white),
              tooltip: 'Send',
              onPressed: _isSending.value ? null : _send,
            )
          else
            IconButton(
              icon: const Icon(Icons.mic, color: Colors.white),
              tooltip: 'Record a voice message',
              onPressed: _isSending.value ? null : _startRecording,
            ),
        ],
      ),
    );
  }

  Future<void> _send() async {
    final text = _controller.text;
    if (_isSending.value || text.trim().isEmpty) return;
    _isSending.value = true;
    try {
      await ref.read(discussionProvider.notifier).sendText(text);
      if (mounted && _controller.text == text) _controller.clear();
    } catch (e) {
      _showError("Couldn't send the message", e);
    } finally {
      if (mounted) _isSending.value = false;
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
    if (_isSending.value) return;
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
    _isSending.value = true;
    try {
      await ref.read(discussionProvider.notifier).sendVoice(path);
      await _recorder.discard();
    } catch (e) {
      _showError("Couldn't send the voice message", e);
    } finally {
      if (mounted) _isSending.value = false;
    }
  }

  void _edit(DiscussionMessageModel message) {
    if (!mounted) return;
    showEditMessageDialog(
      context,
      text: message.text,
      isStaff: true,
      onSave: (text) => ref.read(discussionProvider.notifier).edit(message.id, text),
    );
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
    _isSending.dispose();
    _hasText.dispose();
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
    required this.actions,
  });

  final DiscussionMessageModel message;
  final VoicePlaybackController playback;
  final ValueChanged<Object> onPlaybackError;

  /// What the user can do with this message
  final List<MessageAction> actions;

  Color get _roleColor => switch (message.senderRole) {
        'doctor' => AppAccent.doctor,
        'engineer' => AppAccent.clinic,
        _ => Colors.white60,
      };

  @override
  Widget build(BuildContext context) {
    final mine = message.isMine;
    final role = message.roleLabel;
    return GestureDetector(
      onLongPress: actions.isEmpty ? null : () => showMessageActions(context, actions, isStaff: true),
      child: ChatBubble(
        isMine: mine,
        widthFactor: 0.8,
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
                if (actions.isNotEmpty)
                  SizedBox(
                    width: 28,
                    height: 24,
                    child: PopupMenuButton<MessageAction>(
                      padding: EdgeInsets.zero,
                      iconSize: 16,
                      tooltip: 'Message options',
                      icon: const Icon(Icons.more_vert, color: Colors.white54),
                      color: AppGlassColors.baseDark,
                      onSelected: (action) => action.onSelected(),
                      itemBuilder: (context) => [
                        for (final action in actions)
                          PopupMenuItem(
                            value: action,
                            child: Text(action.label, style: TextStyle(color: action.color)),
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
                  // Selecting would take the long press; an own text has "Copy" in its menu
                  : mine
                      ? Text(message.text, style: const TextStyle(color: Colors.white, fontSize: 14))
                      : SelectableText(message.text, style: const TextStyle(color: Colors.white, fontSize: 14)),
            ),
            const SizedBox(height: 2),
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    formatRoomTime(message.createdAt),
                    style: const TextStyle(color: Colors.white54, fontSize: 10.5),
                  ),
                  if (message.editedAt != null) ...[
                    const SizedBox(width: 6),
                    const EditedLabel(isStaff: true),
                  ],
                ],
              ),
            ),
          ],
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
