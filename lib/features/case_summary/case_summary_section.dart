import 'package:flutter/material.dart';

import '../../core/attacks/attack_stats.dart';
import '../../core/attacks/attack_type.dart';
import '../../core/models/supervising_engineers.dart';
import '../../core/settings/project_credits.dart';
import '../../core/theme/app_theme.dart';
import '../../core/time/baghdad_time.dart';
import '../../core/widgets/app_widgets.dart';
import '../../core/widgets/attack_type_badge.dart';
import '../../core/widgets/auto_direction.dart';
import '../../core/widgets/glass_container.dart';
import '../doctor/models/case_model.dart';
import '../doctor/models/seizure_type.dart';

String _two(int n) => n.toString().padLeft(2, '0');
String _date(DateTime d) {
  final b = toBaghdad(d);
  return '${b.year}/${_two(b.month)}/${_two(b.day)}';
}

String _orDash(String? s) => (s == null || s.trim().isEmpty) ? '—' : s.trim();

class _Txt {
  static const label = TextStyle(color: Colors.white60, fontSize: 12.5);
  static const value = TextStyle(color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w500);
  static const caption = TextStyle(color: Colors.white54, fontSize: 12);
}

/// Full case information for the doctor and the engineer (English, LTR),
/// split into "Before treatment" (the patient's condition at registration
/// — the baseline) and "General Information" (project manager, treatment
/// and device). Every rate or duration field is labelled "Average". Logged attacks
/// are in the Attacks section of the case screen (AttackSummaryCard).
///
/// Treatment starts when the case is created (no separate start event).
class CaseSummarySection extends StatelessWidget {
  const CaseSummarySection({super.key, required this.caseModel});

  final CaseModel caseModel;

  @override
  Widget build(BuildContext context) {
    final c = caseModel;

    final sessionsValue = c.totalSessionsPlanned != null
        ? '${c.completedSessionsCount} of ${c.totalSessionsPlanned} '
            '(${c.remainingSessionsCount ?? 0} remaining)'
        : '${c.completedSessionsCount} (no total planned)';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SummaryPart(
          icon: Icons.history_toggle_off,
          color: AppAccent.caseC,
          title: 'Before treatment',
          caption: 'The patient\'s condition at registration',
          children: [
            SummaryRow('Age', c.age?.toString() ?? '—'),
            SummaryRow('Gender', c.gender?.label ?? '—'),
            SummaryRow('Diagnosis', c.diagnosisType.label),
            SummaryRow('${c.diagnosisType.label} type', diseaseTypeLabel(c.diagnosisType, c.diseaseType)),
            if (c.diagnosisType == DiagnosisType.epilepsy)
              if (c.seizureColors.isNotEmpty)
                _TypesRow(c)
              else
                const SummaryRow('Seizure types', '—'),
            SummaryRow('Average attacks / month', c.monthlyEpisodeCount?.toString() ?? '—'),
            SummaryRow(
              'Average attack duration',
              c.episodeDurationMinutes != null ? formatAttackDuration(c.episodeDurationMinutes! * 60) : '—',
            ),
            SummaryRow('Symptoms', _orDash(c.symptoms)),
            SummaryRow('Medications', _orDash(c.currentMedications)),
            SummaryRow('Initial evaluation', _orDash(c.initialEvaluation)),
            SummaryRow('Registered', _date(c.createdAt)),
          ],
        ),
        const SizedBox(height: 12),
        SummaryPart(
          icon: Icons.monitor_heart_outlined,
          color: AppAccent.patient,
          title: 'General Information',
          caption: 'Since the case was created — treatment starts on that day.',
          children: [
            const SummaryRow('Project Manager', projectManagerName),
            SummaryRow('Doctor', _orDash(c.doctorName)),
            SummaryRow('Status', c.status.label),
            SummaryRow(supervisingEngineersLabel(c.engineerNames), supervisingEngineersText(c.engineerNames)),
            SummaryRow('Treatment start', _date(c.createdAt)),
            SummaryRow('Sessions completed', sessionsValue),
            SummaryRow('Treatment plan', _orDash(c.treatmentPlan)),
            SummaryRow('Device', _orDash(c.deviceTypeName)),
            SummaryRow('Device serial number', _orDash(c.deviceSerialNumber)),
            SummaryRow('Clinic', _orDash(c.clinicName)),
            SummaryRow('Last updated', _date(c.updatedAt)),
          ],
        ),
      ],
    );
  }
}

class SummaryPart extends StatelessWidget {
  const SummaryPart({
    super.key,
    required this.icon,
    required this.color,
    required this.title,
    required this.caption,
    required this.children,
  });

  final IconData icon;
  final Color color;
  final String title;
  final String caption;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return GlassContainer(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              IconBadge(icon: icon, color: color, size: 30),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(color: color, fontSize: 15, fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(caption, style: _Txt.caption),
          const SizedBox(height: 8),
          ...children,
        ],
      ),
    );
  }
}

/// The seizure types with the colors the doctor chose, most severe first, and
/// under each what the patient reads next to its color.
class _TypesRow extends StatelessWidget {
  const _TypesRow(this.caseModel);
  final CaseModel caseModel;

  Widget? _description(SeizureType type) {
    final text = caseModel.seizureDescriptions[type];
    if (text == null) return null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 2),
        const Text('For the patient:', style: _Txt.caption),
        Text(
          text,
          textDirection: directionOf(text),
          textAlign: TextAlign.left,
          style: _Txt.value.copyWith(color: Colors.white70, fontWeight: FontWeight.w400),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Expanded(flex: 2, child: Text('Seizure types\n(most severe first)', style: _Txt.label)),
            const SizedBox(width: 10),
            Expanded(
              flex: 3,
              child: Column(
                children: [
                  for (final MapEntry(key: type, value: color) in caseModel.seizureColors.entries)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: AttackTypeRow(
                        AttackType(type.label, color),
                        style: _Txt.value,
                        subtitle: _description(type),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      );
}

/// Label + value side by side; both wrap (never truncated), the label
/// column takes 2/5 of the width so long labels like "Average attack
/// duration" fit on narrow phones and with large system fonts. An Arabic value
/// (names) is written right to left but stays in the value column's left edge.
class SummaryRow extends StatelessWidget {
  const SummaryRow(this.label, this.value, {super.key});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(flex: 2, child: Text(label, style: _Txt.label)),
          const SizedBox(width: 10),
          Expanded(
            flex: 3,
            child: Text(
              value,
              textDirection: directionOf(value),
              textAlign: TextAlign.left,
              style: _Txt.value,
            ),
          ),
        ],
      ),
    );
  }
}
