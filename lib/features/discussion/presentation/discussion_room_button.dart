import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/auth/auth_state.dart';
import '../../../core/theme/app_theme.dart';
import '../logic/discussion_notifier.dart';

/// AppBar entry to the doctors & engineers discussion room, with the unread
/// count. Shown on the doctor's and the engineer's home screens.
class DiscussionRoomButton extends ConsumerWidget {
  const DiscussionRoomButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final auth = ref.watch(authStateProvider);
    final route = auth is AuthAuthenticated ? auth.user.role.discussionRoute : null;
    if (route == null) return const SizedBox.shrink();
    final unread = ref.watch(roomUnreadProvider).valueOrNull ?? 0;

    return IconButton(
      tooltip: 'Discussions',
      onPressed: () async {
        await context.push(route);
        // The room marked itself read while open: refresh the badge now
        ref.invalidate(roomUnreadProvider);
      },
      icon: Badge(
        isLabelVisible: unread > 0,
        backgroundColor: AppAccent.unlinked,
        label: Text(unread > 99 ? '99+' : '$unread'),
        child: const Icon(Icons.groups_outlined, color: Colors.white),
      ),
    );
  }
}
