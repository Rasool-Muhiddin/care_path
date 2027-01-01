import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/attacks/attack_repository.dart';
import '../../../core/export/case_export_button.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/time/baghdad_time.dart';
import '../../../core/widgets/glass_container.dart';
import '../../../core/widgets/ltr_scope.dart';
import '../../../core/widgets/skeleton.dart';
import '../../../core/widgets/staff_session_calendar.dart';
import '../../attack_stats/attack_statistics_screen.dart';
import '../../case_summary/case_summary_section.dart';
import '../../chat/logic/engineer_inbox_notifier.dart';
import '../../diagnoses/diagnosis_module.dart';
import '../../doctor/models/case_model.dart';
import '../../pnp/pnp_repository.dart';
import '../../visits/visit_repository.dart';
import '../../visits/visits_entry_card.dart';
import '../engineer_providers.dart';

/// Accent palette — mirrors the one used in OverviewTab so a patient's
/// stats/info read consistently with the rest of the engineer section.
class _Accent {
  static const days = Color(0xFF5AC8FA);
  static const sessions = Color(0xFF34D399);
  static const status = Color(0xFFFBBF24);
  static const chart = Color(0xFFA78BFA);
}

/// Shared text styles for this screen's glass surfaces (white-on-navy).
class _Txt {
  static const sectionTitle = TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w700);
  static const sectionSubtitle = TextStyle(color: Colors.white54, fontSize: 12);
  static const statValue = TextStyle(color: Colors.white, fontSize: 21, fontWeight: FontWeight.w800);
  static const statLabel = TextStyle(color: Colors.white60, fontSize: 11, fontWeight: FontWeight.w500);

  static List<Shadow> glow(Color color, {double blur = 14}) => [
        Shadow(color: color.withValues(alpha: 0.55), blurRadius: blur),
      ];
}

/// صفحة تفاصيل مريض عند المهندس (للقراءة فقط) — تُفتح بالضغط على المريض
/// في لوحة المتابعة، وتعرض ملخص حالته وتقويم أيام الجلسات وملخص النوبات.
class EngineerPatientDetailsScreen extends ConsumerWidget {
  const EngineerPatientDetailsScreen({super.key, required this.caseModel});

  final CaseModel caseModel;

  Future<void> _refresh(WidgetRef ref) async {
    ref.invalidate(engineerCaseSessionsProvider(caseModel.id));
    ref.invalidate(caseAttacksProvider(caseModel.id));
    ref.invalidate(symptomCheckInsProvider(caseModel.id));
    ref.invalidate(caseVisitsProvider);
    await Future.wait([
      ref.read(engineerCaseSessionsProvider(caseModel.id).future),
      ref.read(caseAttacksProvider(caseModel.id).future),
      ref.read(caseVisitsProvider(latestVisitQuery(caseModel.id)).future),
    ]);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = caseModel;
    final sessionsAsync = ref.watch(engineerCaseSessionsProvider(c.id));
    // Only for an engineer who may write to this patient (the server refuses others)
    final canMessage = c.status != CaseStatus.closed &&
        (ref.watch(replyRightsProvider(c.id)).valueOrNull?.canReply ?? false);

    return LtrScope(
      child: Scaffold(
        extendBodyBehindAppBar: true,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          elevation: 0,
          foregroundColor: Colors.white,
          title: const Text('Patient Details', style: TextStyle(color: Colors.white)),
          actions: [
            CaseExportButton(caseId: c.id, caseCreatedAt: c.createdAt),
            if (canMessage)
              IconButton(
                icon: const Icon(Icons.chat_bubble_outline, color: Colors.white),
                tooltip: 'Message patient',
                onPressed: () => context.push('/engineer/chat/${c.id}'),
              ),
          ],
        ),
        body: AppGradientBackground(
          child: SafeArea(
            child: RefreshIndicator(
              onRefresh: () => _refresh(ref),
              color: Colors.white,
              backgroundColor: AppGlassColors.baseDark,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                children: [
                  // Full patient name here (wraps) — the AppBar title is one line only.
                  Text(
                    c.patientName.isNotEmpty ? c.patientName : 'Patient #${c.patientId}',
                    style: AppText.headline,
                  ),
                  const SizedBox(height: 12),
                  VisitsEntryCard(caseModel: c, canCreate: false),
                  const SizedBox(height: 12),
                  if (moduleOf(c.diagnosisType) case final module?)
                    module.staffDetails(c, sessions: engineerCaseSessionsProvider(c.id))
                  else ...[
                    Row(
                      children: [
                        Expanded(
                          child: _StatBox(
                            icon: Icons.calendar_today_rounded,
                            accent: _Accent.days,
                            label: 'Required sessions',
                            value: '${baghdadToday().difference(baghdadDayOf(c.createdAt)).inDays + 1}',
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: _StatBox(
                            icon: Icons.event_note_rounded,
                            accent: _Accent.sessions,
                            label: 'Sessions recorded',
                            value: '${c.completedSessionsCount}',
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 20),
                    const _SectionHeader(
                      icon: Icons.badge_outlined,
                      accent: _Accent.status,
                      title: 'Case Summary',
                    ),
                    const SizedBox(height: 10),
                    CaseSummarySection(caseModel: c),
                    const SizedBox(height: 28),
                    _SectionHeader(
                      icon: Icons.history_rounded,
                      accent: _Accent.sessions,
                      title: 'Session History',
                      subtitle: sessionsAsync.hasValue ? '${sessionsAsync.value!.length} sessions logged' : null,
                    ),
                    const SizedBox(height: 10),
                    sessionsAsync.when(
                      loading: () => const SkeletonCalendar(staff: true),
                      error: (e, _) => GlassContainer(
                        padding: const EdgeInsets.all(14),
                        child: Text('Failed to load sessions: $e', style: AppText.error),
                      ),
                      data: (sessions) => StaffSessionCalendar(
                        caseModel: c,
                        sessions: sessions,
                        empty: const GlassContainer(
                          padding: EdgeInsets.all(14),
                          child: Text('No sessions logged yet for this case.', style: _Txt.sectionSubtitle),
                        ),
                      ),
                    ),
                    const SizedBox(height: 28),
                    const _SectionHeader(
                      icon: Icons.bolt_rounded,
                      accent: _Accent.chart,
                      title: 'Attacks',
                      subtitle: 'Attacks logged by the patient. The detailed statistics compare them '
                          'with sessions over any period.',
                    ),
                    const SizedBox(height: 10),
                    AttackSummaryCard(
                      caseModel: c,
                      sessionsProvider: engineerCaseSessionsProvider(c.id),
                    ),
                  ],
                  const SizedBox(height: 24),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A round icon badge tinted with [color] — mirrors OverviewTab's _IconBadge
/// so stat boxes and info rows carry the same category-color language.
class _IconBadge extends StatelessWidget {
  const _IconBadge({required this.icon, required this.color});
  final IconData icon;
  final Color color;
  static const double size = 34;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.18),
        shape: BoxShape.circle,
        border: Border.all(color: color.withValues(alpha: 0.4), width: 1),
      ),
      child: Icon(icon, color: color, size: size * 0.52),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.icon, required this.accent, required this.title, this.subtitle});
  final IconData icon;
  final Color accent;
  final String title;
  final String? subtitle;

  @override
  Widget build(BuildContext context) => Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 4,
            height: subtitle != null ? 36 : 22,
            margin: const EdgeInsets.only(top: 2, right: 10),
            decoration: BoxDecoration(
              color: accent,
              borderRadius: BorderRadius.circular(4),
              boxShadow: [BoxShadow(color: accent.withValues(alpha: 0.6), blurRadius: 8)],
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(icon, size: 16, color: accent),
                    const SizedBox(width: 6),
                    Flexible(child: Text(title, style: _Txt.sectionTitle)),
                  ],
                ),
                if (subtitle != null) ...[
                  const SizedBox(height: 2),
                  Text(subtitle!, style: _Txt.sectionSubtitle),
                ],
              ],
            ),
          ),
        ],
      );
}

class _StatBox extends StatelessWidget {
  const _StatBox({required this.icon, required this.accent, required this.label, required this.value});
  final IconData icon;
  final Color accent;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return GlassContainer(
      padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 12),
      child: Column(
        children: [
          _IconBadge(icon: icon, color: accent),
          const SizedBox(height: 8),
          Text(value, style: _Txt.statValue.copyWith(shadows: _Txt.glow(accent))),
          const SizedBox(height: 2),
          Text(label, textAlign: TextAlign.center, style: _Txt.statLabel),
        ],
      ),
    );
  }
}
