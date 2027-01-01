import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../attacks/attack_repository.dart';
import '../attacks/attack_type.dart';
import '../attacks/fir.dart';
import '../../features/doctor/models/case_model.dart';
import '../../features/patient/models/session_model.dart';
import '../theme/app_theme.dart';
import 'fir_panel.dart';
import 'session_calendar.dart';
import 'skeleton.dart';

/// The session calendar on the doctor's and engineer's case screens: session
/// days with their stimulation current, plus the attacks per day by type and
/// the Frequency Improvement Rate of the month.
/// [empty] is shown when the case has neither sessions nor attacks.
class StaffSessionCalendar extends ConsumerWidget {
  const StaffSessionCalendar({
    super.key,
    required this.caseModel,
    required this.sessions,
    required this.empty,
  });

  final CaseModel caseModel;
  final List<SessionModel> sessions;
  final Widget empty;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final attacksAsync = ref.watch(caseAttacksProvider(caseModel.id));
    final attacks = attacksAsync.valueOrNull;
    // Attacks alone also fill the calendar: not "no sessions" until they are known
    if (sessions.isEmpty && attacksAsync.isLoading && attacks == null) return const SkeletonCalendar(staff: true);
    final fir = attacks == null ? null : CaseFir(caseModel, sessions, attacks);
    final calendar = sessions.isEmpty && (attacks ?? const []).isEmpty
        ? empty
        : SessionCalendar(
            sessions: sessions,
            attacks: attacks,
            types: AttackTypes.of(caseModel),
            strings: SessionCalendarStrings.en,
            showCurrent: true,
            monthInfo: fir == null ? null : (month) => FirPanel(fir.month(month)),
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
