import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../attacks/attack_repository.dart';
import '../../features/patient/models/session_model.dart';
import '../theme/app_theme.dart';
import 'session_calendar.dart';

/// The session calendar on the doctor's and engineer's case screens: session
/// days with their stimulation current, plus the number of attacks per day.
/// [empty] is shown when the case has neither sessions nor attacks.
class StaffSessionCalendar extends ConsumerWidget {
  const StaffSessionCalendar({
    super.key,
    required this.caseId,
    required this.sessions,
    required this.empty,
  });

  final int caseId;
  final List<SessionModel> sessions;
  final Widget empty;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final attacksAsync = ref.watch(caseAttacksProvider(caseId));
    final attacks = attacksAsync.valueOrNull;
    final calendar = sessions.isEmpty && (attacks ?? const []).isEmpty
        ? empty
        : SessionCalendar(
            sessions: sessions,
            attacks: attacks,
            strings: SessionCalendarStrings.en,
            showCurrent: true,
          );
    if (attacks != null || !attacksAsync.hasError) return calendar;
    // Without this line, missing counts would read as "no attacks"
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        calendar,
        const SizedBox(height: 8),
        const Text('Attacks could not be loaded, so they are not shown here.', style: AppText.error),
      ],
    );
  }
}
