import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/supervising_engineers.dart';
import '../../../core/settings/project_credits.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/time/baghdad_time.dart';
import '../../../core/widgets/app_widgets.dart';
import '../../../core/widgets/glass_container.dart';
import '../../../core/widgets/ltr_scope.dart';
import '../../../core/widgets/session_calendar.dart';
import '../../../core/widgets/skeleton.dart';
import '../../case_summary/case_summary_section.dart';
import '../../doctor/doctor_providers.dart';
import '../../doctor/models/case_model.dart';
import '../../patient/models/session_model.dart';
import '../models/pnp_details.dart';
import '../pnp_repository.dart';
import '../widgets/course_progress.dart';
import '../widgets/symptom_progress.dart';

String _orDash(String? s) => (s == null || s.trim().isEmpty) ? '—' : s.trim();
String _unit(double? value, String unit) => value == null ? '—' : '${numberLabel(value)}$unit';

/// A PNP case for the doctor and the engineer: course, summary, symptom
/// progress and sessions. [onChanged] (doctor only) gives the saved case after
/// closing it or extending the course.
class PnpStaffDetails extends ConsumerWidget {
  const PnpStaffDetails({super.key, required this.caseModel, required this.sessionsProvider, this.onChanged});

  final CaseModel caseModel;
  final ProviderListenable<AsyncValue<List<SessionModel>>> sessionsProvider;
  final ValueChanged<CaseModel>? onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = caseModel;
    final d = c.pnp;
    if (d == null) return const SizedBox.shrink();
    final sessionsAsync = ref.watch(sessionsProvider);
    final checkInsAsync = ref.watch(symptomCheckInsProvider(c.id));
    final sessions = sessionsAsync.valueOrNull;
    final error = sessionsAsync.error ?? checkInsAsync.error;

    Widget failed(String what) => GlassContainer(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Failed to load $what: $error', style: AppText.error),
              if (checkInsAsync.hasError) ...[
                const SizedBox(height: 10),
                RetryButton(onPressed: () => ref.invalidate(symptomCheckInsProvider(c.id))),
              ],
            ],
          ),
        );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _CourseCard(caseModel: c, details: d, completed: sessions?.length ?? c.completedSessionsCount, onChanged: onChanged),
        const SizedBox(height: 24),
        const SectionHeader(icon: Icons.info_outline, color: AppAccent.caseC, title: 'Case Summary'),
        const SizedBox(height: 10),
        _Summary(caseModel: c, details: d),
        const SizedBox(height: 28),
        const SectionHeader(
          icon: Icons.trending_down,
          color: AppAccent.caseC,
          title: 'Symptom Progress',
          subtitleText: 'Before treatment, then the patient\'s rating after each session',
        ),
        const SizedBox(height: 10),
        if (sessions != null && checkInsAsync.hasValue)
          _progress(SymptomHistory(d, sessions, checkInsAsync.value!))
        else if (error != null)
          failed('the symptom ratings')
        else
          const SkeletonChart(),
        const SizedBox(height: 28),
        SectionHeader(
          icon: Icons.history_outlined,
          color: AppAccent.patient,
          title: 'Sessions',
          subtitleText: sessions == null ? null : '${sessions.length} of ${c.totalSessionsPlanned} planned',
        ),
        const SizedBox(height: 10),
        if (sessions != null) ...[
          SessionCalendar(sessions: sessions, strings: SessionCalendarStrings.en, hasCurrent: false),
          const SizedBox(height: 12),
          _SessionList(points: SymptomHistory(d, sessions, const []).points),
        ] else if (sessionsAsync.hasError)
          failed('the sessions')
        else
          const SkeletonCalendar(),
      ],
    );
  }

  Widget _progress(SymptomHistory history) => GlassContainer(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // New state when the symptoms change (Edit Case)
            SymptomProgressChart(key: ValueKey(history.symptoms.join()), history: history),
            const SizedBox(height: 16),
            const Text('Before → Latest', style: AppText.sectionTitle),
            const SizedBox(height: 4),
            BeforeLatestTable(history: history),
            if (!history.hasRatings) ...[
              const SizedBox(height: 8),
              const Text('No ratings yet: the patient gives them after each session.', style: AppText.tileSubtitle),
            ],
          ],
        ),
      );
}

class _CourseCard extends ConsumerStatefulWidget {
  const _CourseCard({required this.caseModel, required this.details, required this.completed, required this.onChanged});
  final CaseModel caseModel;
  final PnpDetails details;
  final int completed;
  final ValueChanged<CaseModel>? onChanged;

  @override
  ConsumerState<_CourseCard> createState() => _CourseCardState();
}

class _CourseCardState extends ConsumerState<_CourseCard> {
  bool _saving = false;

  Future<void> _save({CaseStatus? status, int? total}) async {
    final c = widget.caseModel;
    setState(() => _saving = true);
    try {
      final updated = await ref.read(doctorRepositoryProvider).updateCase(
            c.id,
            CaseUpdatePayload(
              status: status ?? c.status,
              treatmentPlan: c.treatmentPlan,
              initialEvaluation: c.initialEvaluation,
              totalSessionsPlanned: total ?? c.totalSessionsPlanned,
            ),
          );
      if (mounted) widget.onChanged!(updated);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _close() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => LtrScope(
        child: GlassDialog(
          title: 'Close this case?',
          content: const Text(
            'The patient can then no longer log sessions. You can open the case again in Edit Case.',
            style: TextStyle(color: Colors.white),
          ),
          actions: [
            _dialogButton(context, 'Cancel', false),
            _dialogButton(context, 'Close case', true),
          ],
        ),
      ),
    );
    if (ok == true) await _save(status: CaseStatus.closed);
  }

  Future<void> _extend() async {
    final more = await showDialog<int>(
      context: context,
      builder: (_) => _AddSessionsDialog(planned: widget.caseModel.totalSessionsPlanned ?? 0),
    );
    if (more != null) await _save(total: (widget.caseModel.totalSessionsPlanned ?? 0) + more);
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.caseModel, d = widget.details, done = widget.completed;
    final planned = c.totalSessionsPlanned ?? 0;
    final completed = planned > 0 && done >= planned;
    final closed = c.status == CaseStatus.closed;

    return GlassContainer(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          CourseProgress(title: '$done of $planned sessions', completed: done, planned: planned),
          const SizedBox(height: 10),
          SummaryRow('Remaining', '${(planned - done).clamp(0, planned)}'),
          SummaryRow('Expected end date', dayLabel(d.expectedEndDate)),
          SummaryRow('Actual end date', completed ? dayLabel(d.actualEndDate) : 'Not finished yet'),
          if (completed) ...[
            const SizedBox(height: 8),
            const Row(
              children: [
                Icon(Icons.check_circle, color: AppAccent.patient, size: 20),
                SizedBox(width: 8),
                Expanded(
                  child: Text('Course completed',
                      style: TextStyle(color: AppAccent.patient, fontSize: 16, fontWeight: FontWeight.w700)),
                ),
              ],
            ),
            if (widget.onChanged != null && !closed) ...[
              const SizedBox(height: 4),
              const Text(
                'The patient cannot log more sessions. Close the case, or add sessions to extend the course.',
                style: AppText.tileSubtitle,
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 10,
                runSpacing: 8,
                children: [
                  _action('Add sessions', Icons.add, _extend),
                  _action('Close case', Icons.task_alt, _close),
                ],
              ),
            ],
          ],
          if (closed) ...[
            const SizedBox(height: 8),
            const Text('This case is closed.', style: AppText.tileSubtitle),
          ],
        ],
      ),
    );
  }

  Widget _action(String label, IconData icon, VoidCallback onPressed) => OutlinedButton.icon(
        onPressed: _saving ? null : onPressed,
        style: OutlinedButton.styleFrom(
          foregroundColor: Colors.white,
          side: BorderSide(color: Colors.white.withValues(alpha: 0.4)),
        ),
        icon: Icon(icon, size: 18),
        label: Text(label),
      );
}

Widget _dialogButton(BuildContext context, String label, Object? result) => TextButton(
      onPressed: () => Navigator.of(context).pop(result),
      style: TextButton.styleFrom(foregroundColor: Colors.white),
      child: Text(label),
    );

class _AddSessionsDialog extends StatefulWidget {
  const _AddSessionsDialog({required this.planned});
  final int planned;

  @override
  State<_AddSessionsDialog> createState() => _AddSessionsDialogState();
}

class _AddSessionsDialogState extends State<_AddSessionsDialog> {
  final _controller = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final more = int.tryParse(_controller.text);
    final most = maxSessionsPlanned - widget.planned;
    if (more == null || more < 1 || more > most) {
      setState(() => _error = most < 1 ? 'A course has at most $maxSessionsPlanned sessions' : 'Enter a number from 1 to $most');
      return;
    }
    Navigator.of(context).pop(more);
  }

  @override
  Widget build(BuildContext context) => LtrScope(
        child: GlassDialog(
          title: 'Add sessions',
          content: TextField(
            controller: _controller,
            autofocus: true,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(3)],
            style: const TextStyle(color: Colors.white),
            cursorColor: Colors.white,
            decoration: glassInputDecoration('').copyWith(
              floatingLabelBehavior: FloatingLabelBehavior.always,
              hintText: 'How many more, e.g. 5',
              hintStyle: const TextStyle(color: Colors.white54),
              errorText: _error,
              errorMaxLines: 3,
              errorStyle: AppText.error,
            ),
            onSubmitted: (_) => _submit(),
          ),
          actions: [
            _dialogButton(context, 'Cancel', null),
            TextButton(
              onPressed: _submit,
              style: TextButton.styleFrom(foregroundColor: Colors.white),
              child: const Text('Add'),
            ),
          ],
        ),
      );
}

class _Summary extends StatelessWidget {
  const _Summary({required this.caseModel, required this.details});
  final CaseModel caseModel;
  final PnpDetails details;

  @override
  Widget build(BuildContext context) {
    final c = caseModel, d = details;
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
            SummaryRow('Neuropathy type', diseaseTypeLabel(c.diagnosisType, c.diseaseType)),
            SummaryRow('Affected sites', _orDash(d.sitesLabel)),
            SummaryRow('Symptoms (severity 1–10)',
                [for (final MapEntry(key: s, :value) in d.symptoms.entries) '${d.symptomLabel(s)}: $value'].join('\n')),
            SummaryRow('Initial evaluation', _orDash(c.initialEvaluation)),
            SummaryRow('Registered', dayLabel(baghdadDayOf(c.createdAt))),
          ],
        ),
        const SizedBox(height: 12),
        SummaryPart(
          icon: Icons.monitor_heart_outlined,
          color: AppAccent.doctor,
          title: 'Clinical values',
          caption: 'Optional',
          children: [
            SummaryRow('Diabetes type', d.diabetesType?.label ?? '—'),
            if (d.diabetesYears != null) SummaryRow('Diabetes duration', '${d.diabetesYears} years'),
            SummaryRow('Latest HbA1c', _unit(d.hba1c, '%')),
            SummaryRow('Weight', _unit(d.weightKg, ' kg')),
            SummaryRow('Height', _unit(d.heightCm, ' cm')),
            SummaryRow('BMI', _unit(d.bmi, '')),
            SummaryRow('Neuropathy medications', _orDash(d.medicationsLabel)),
            if (c.diseaseType == NeuropathyType.uremic.apiValue)
              SummaryRow('Kidney dialysis', d.onDialysis == null ? '—' : (d.onDialysis! ? 'Yes' : 'No')),
            if (c.diseaseType == NeuropathyType.cipn.apiValue)
              SummaryRow('Chemotherapy agent', _orDash(d.chemotherapyAgent)),
          ],
        ),
        const SizedBox(height: 12),
        SummaryPart(
          icon: Icons.event_repeat_outlined,
          color: AppAccent.patient,
          title: 'Course plan and general information',
          caption: 'Sessions are not daily',
          children: [
            SummaryRow('Sessions planned', '${c.totalSessionsPlanned ?? '—'}'),
            SummaryRow('Session duration', '${d.sessionMinutes} min'),
            SummaryRow('Sessions per week', '${d.sessionsPerWeek}'),
            SummaryRow('Planned start date', dayLabel(d.startDate)),
            SummaryRow('Treatment plan', _orDash(c.treatmentPlan)),
            const SummaryRow('Project Manager', projectManagerName),
            SummaryRow('Doctor', _orDash(c.doctorName)),
            SummaryRow('Status', c.status.label),
            SummaryRow(supervisingEngineersLabel(c.engineerNames), supervisingEngineersText(c.engineerNames)),
            SummaryRow('Device', _orDash(c.deviceTypeName)),
            SummaryRow('Device serial number', _orDash(c.deviceSerialNumber)),
            SummaryRow('Clinic', _orDash(c.clinicName)),
            SummaryRow('Last updated', dayLabel(baghdadDayOf(c.updatedAt))),
          ],
        ),
      ],
    );
  }
}

/// Every session with its number, day and duration, the latest first.
class _SessionList extends StatefulWidget {
  const _SessionList({required this.points});
  final List<CoursePoint> points;

  @override
  State<_SessionList> createState() => _SessionListState();
}

class _SessionListState extends State<_SessionList> {
  static const _limit = 5;
  bool _all = false;

  @override
  Widget build(BuildContext context) {
    final points = widget.points.reversed.toList();
    if (points.isEmpty) {
      return const GlassContainer(
        padding: EdgeInsets.all(14),
        child: Text('No sessions logged yet for this case.', style: AppText.tileSubtitle),
      );
    }
    return GlassContainer(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      child: Column(
        children: [
          for (final p in points.take(_all ? points.length : _limit))
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Session ${p.number}', style: AppText.tileTitle),
                        Text(
                          '${dayLabel(baghdadDayOf(p.session.sessionDate))}${p.session.loggedLate ? ' · logged late' : ''}',
                          style: AppText.tileSubtitle,
                        ),
                      ],
                    ),
                  ),
                  Text(
                    p.session.durationMinutes == null ? '—' : '${p.session.durationMinutes} min',
                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600),
                  ),
                ],
              ),
            ),
          if (points.length > _limit)
            TextButton(
              onPressed: () => setState(() => _all = !_all),
              style: TextButton.styleFrom(foregroundColor: Colors.white),
              child: Text(_all ? 'Show fewer' : 'Show all ${points.length}'),
            ),
        ],
      ),
    );
  }
}
