import 'package:flutter/material.dart';

/// The messages of a chat (case chats and the discussion room), oldest first
/// in [messages], opened at the newest one. Only the bubbles on the screen
/// are built.
///
/// The list grows away from a fixed point, the newest message at opening:
/// older pages above it, new messages below it. So neither moves what the
/// user is reading. A new message is scrolled to only when the user is at the
/// bottom, or sent it.
class ChatMessageList<T> extends StatefulWidget {
  const ChatMessageList({
    super.key,
    required this.messages,
    required this.idOf,
    required this.isMine,
    required this.itemBuilder,
    required this.hasOlder,
    required this.isLoadingOlder,
    required this.onLoadOlder,
    required this.loadOlderLabel,
  });

  final List<T> messages;
  final int Function(T message) idOf;
  final bool Function(T message) isMine;
  final Widget Function(BuildContext context, T message) itemBuilder;

  /// Shows the [loadOlderLabel] button above the first message
  final bool hasOlder;
  final bool isLoadingOlder;
  final VoidCallback onLoadOlder;
  final String loadOlderLabel;

  @override
  State<ChatMessageList<T>> createState() => _ChatMessageListState<T>();
}

class _ChatMessageListState<T> extends State<ChatMessageList<T>> {
  static const _centerKey = ValueKey('older messages');
  static const _nearBottom = 80.0; // about one message

  final _scroll = ScrollController();

  /// The fixed point: messages up to this id are above it
  int? _anchorId;
  int? _newestId;

  int? get _lastId => widget.messages.isEmpty ? null : widget.idOf(widget.messages.last);

  @override
  void initState() {
    super.initState();
    _anchorId = _newestId = _lastId;
  }

  @override
  void didUpdateWidget(ChatMessageList<T> old) {
    super.didUpdateWidget(old);
    final newest = _lastId, before = _newestId;
    if (newest == null || newest == before) return;
    _newestId = newest;
    if (_anchorId == null) {
      _anchorId = newest;
    } else if (before != null && newest > before && _scroll.hasClients) {
      // The position is still the one before the new message
      final fromBottom = _scroll.position.pixels - _scroll.position.minScrollExtent;
      if (fromBottom < _nearBottom || widget.isMine(widget.messages.last)) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _toBottom());
      }
    }
  }

  Future<void> _toBottom() async {
    if (!mounted || !_scroll.hasClients) return;
    await _scroll.animateTo(
      _scroll.position.minScrollExtent,
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeOut,
    );
    // The bottom is an estimate until the last bubbles are laid out
    if (!mounted || !_scroll.hasClients) return;
    final position = _scroll.position;
    if (!position.isScrollingNotifier.value) _scroll.jumpTo(position.minScrollExtent);
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Widget _sliver(List<T> messages, {Key? key}) => SliverPadding(
        key: key,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        sliver: SliverList.builder(
          itemCount: messages.length,
          itemBuilder: (context, i) => KeyedSubtree(
            key: ValueKey(widget.idOf(messages[i])),
            child: widget.itemBuilder(context, messages[i]),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final anchor = _anchorId;
    final split = anchor == null
        ? widget.messages.length
        : widget.messages.lastIndexWhere((m) => widget.idOf(m) <= anchor) + 1;
    return CustomScrollView(
      controller: _scroll,
      reverse: true,
      center: _centerKey,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      slivers: [
        _sliver(widget.messages.sublist(split)),
        _sliver(widget.messages.sublist(0, split).reversed.toList(), key: _centerKey),
        SliverToBoxAdapter(
          child: widget.hasOlder
              ? _LoadOlderButton(
                  isLoading: widget.isLoadingOlder,
                  label: widget.loadOlderLabel,
                  onPressed: widget.onLoadOlder,
                )
              : const SizedBox(height: 12),
        ),
      ],
    );
  }
}

class _LoadOlderButton extends StatelessWidget {
  const _LoadOlderButton({required this.isLoading, required this.label, required this.onPressed});

  final bool isLoading;
  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Center(
          child: TextButton.icon(
            onPressed: isLoading ? null : onPressed,
            style: TextButton.styleFrom(
              foregroundColor: Colors.white,
              disabledForegroundColor: Colors.white70,
              backgroundColor: Colors.white.withValues(alpha: 0.10),
              minimumSize: const Size(0, 44),
              padding: const EdgeInsets.symmetric(horizontal: 18),
            ),
            icon: SizedBox.square(
              dimension: 16,
              child: isLoading
                  ? const CircularProgressIndicator(strokeWidth: 2, color: Colors.white70)
                  : const Icon(Icons.history, size: 16),
            ),
            label: Text(label, style: const TextStyle(fontSize: 13)),
          ),
        ),
      );
}

/// The background of a message: a translucent panel without GlassContainer's
/// blur and shadow, which the GPU recomputes for every bubble on every frame
/// of a scroll. The backgrounds behind chats are smooth, so it looks the same.
class ChatBubble extends StatelessWidget {
  const ChatBubble({
    super.key,
    required this.isMine,
    required this.child,
    this.widthFactor = 0.75,
    this.padding = const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
  });

  final bool isMine;
  final Widget child;
  final double widthFactor;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) => Align(
        alignment: isMine ? Alignment.centerRight : Alignment.centerLeft,
        child: Container(
          // sizeOf, not of(context): the keyboard sliding in must not rebuild every bubble
          constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * widthFactor),
          margin: const EdgeInsets.symmetric(vertical: 4),
          padding: padding,
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: isMine ? 0.22 : 0.10),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: Colors.white.withValues(alpha: 0.18)),
          ),
          child: child,
        ),
      );
}
