import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/attacks/attack_models.dart';
import '../../core/attacks/attack_repository.dart';
import '../../core/attacks/attack_stats.dart';
import '../../core/attacks/attack_type.dart';
import '../../core/attacks/current_stats.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/app_widgets.dart';
import '../../core/widgets/attack_type_badge.dart';
import '../../core/widgets/current_vs_attacks_chart.dart';
import '../../core/widgets/glass_container.dart';
import '../../core/widgets/ltr_scope.dart';
import '../../core/widgets/sessions_vs_attacks_chart.dart';
import '../../core/widgets/skeleton.dart';
import '../doctor/models/case_model.dart';
import '../patient/models/session_model.dart';
import '../patient/models/stimulation_current.dart';

String _two(int n) => n.toString().padLeft(2, '0');
String _date(DateTime d) => '${d.year}/${_two(d.month)}/${_two(d.day)}';

class _Txt {
  static const label = TextStyle(color: Colors.white60, fontSize: 12.5);
  static const value = TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.bold);
  static const hint = TextStyle(color: Colors.white54, fontSize: 12);
}

/// The period the statistics screen covers. Defaults to [last3Months] so a
/// case with years of data opens on recent, readable numbers.
enum StatsPeriod {
  last3Months('Last 3 months'),
  thisYear('This year'),
  allTime('All time'),
  custom('Custom');

  const StatsPeriod(this.label);
  final String label;
}

/// Detailed attack statistics for one case — shared by the doctor and the
/// engineer (English, LTR; the patient doesn't get this screen).
///
/// Top to bottom: period selector, summary cards for that period, the
/// sessions-vs-attacks chart grouped weekly/monthly/yearly, and the daily
/// stimulation current with the attacks of each day. Nothing here grows with
/// the size of the history: the first chart is capped at [maxChartPeriods]
/// bars, the second at [DailyCurrentSeries.maxDays] days, and there are no
/// per-attack or per-period lists.
class AttackStatisticsScreen extends ConsumerStatefulWidget {
  const AttackStatisticsScreen({
    super.key,
    required this.caseModel,
    required this.sessionsProvider,
  });

  final CaseModel caseModel;

  /// The role's own provider for this case's sessions (doctor/engineer).
  final AutoDisposeFutureProvider<List<SessionModel>> sessionsProvider;

  @override
  ConsumerState<AttackStatisticsScreen> createState() => _AttackStatisticsScreenState();
}

class _AttackStatisticsScreenState extends ConsumerState<AttackStatisticsScreen> {
  StatsPeriod _period = StatsPeriod.last3Months;

  /// Baghdad days [start, end) of a custom range; null until one is picked.
  (DateTime, DateTime)? _customRange;

  /// Null = follow [autoGranularity] for the current range.
  StatsGranularity? _granularity;

  Future<void> _refresh() async {
    final id = widget.caseModel.id;
    ref.invalidate(widget.sessionsProvider);
    ref.invalidate(caseAttacksProvider(id));
    ref.invalidate(caseAttackConfirmationsProvider(id));
    await Future.wait([
      ref.read(widget.sessionsProvider.future),
      ref.read(caseAttacksProvider(id).future),
      ref.read(caseAttackConfirmationsProvider(id).future),
    ]);
  }

  /// Baghdad days [start, end) of the selected period, never starting
  /// before the case (= treatment) start.
  (DateTime, DateTime) _rangeFor(AttackAnalysis a) {
    final today = a.today;
    final end = today.add(const Duration(days: 1));
    final (start, rangeEnd) = switch (_period) {
      StatsPeriod.last3Months => (_monthsBefore(today, 3), end),
      StatsPeriod.thisYear => (DateTime.utc(today.year), end),
      StatsPeriod.allTime => (a.treatmentStartDay, end),
      StatsPeriod.custom => _customRange ?? (_monthsBefore(today, 3), end),
    };
    final from = start.isBefore(a.treatmentStartDay) ? a.treatmentStartDay : start;
    return (from.isBefore(rangeEnd) ? from : today, rangeEnd);
  }

  /// Same day [months] calendar months earlier, clamped to that month's
  /// last day (May 31 -> Feb 28).
  static DateTime _monthsBefore(DateTime day, int months) {
    final firstOfMonth = DateTime.utc(day.year, day.month - months);
    final lastDay = DateTime.utc(firstOfMonth.year, firstOfMonth.month + 1, 0).day;
    return DateTime.utc(firstOfMonth.year, firstOfMonth.month, day.day > lastDay ? lastDay : day.day);
  }

  Future<void> _selectPeriod(StatsPeriod period, AttackAnalysis a) async {
    if (period != StatsPeriod.custom) {
      setState(() {
        _period = period;
        _granularity = null;
      });
      return;
    }
    // The picker works on local date-only values; Baghdad days are UTC dates.
    DateTime local(DateTime d) => DateTime(d.year, d.month, d.day);
    final (start, end) = _rangeFor(a);
    final picked = await showDateRangePicker(
      context: context,
      firstDate: local(a.treatmentStartDay),
      lastDate: local(a.today),
      initialDateRange: DateTimeRange(
        start: local(start),
        end: local(end.subtract(const Duration(days: 1))),
      ),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _period = StatsPeriod.custom;
      _customRange = (
        DateTime.utc(picked.start.year, picked.start.month, picked.start.day),
        DateTime.utc(picked.end.year, picked.end.month, picked.end.day + 1),
      );
      _granularity = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.caseModel;
    final sessions = ref.watch(widget.sessionsProvider);
    final attacks = ref.watch(caseAttacksProvider(c.id));
    final confirmations = ref.watch(caseAttackConfirmationsProvider(c.id));

    Widget body;
    final error = sessions.error ?? attacks.error ?? confirmations.error;
    if (error != null) {
      body = ErrorView(message: error.toString(), onRetry: _refresh);
    } else if (!sessions.hasValue || !attacks.hasValue || !confirmations.hasValue) {
      body = const SkeletonPage(
        padding: EdgeInsets.fromLTRB(16, 12, 16, 0),
        children: [
          SkeletonHeader(),
          Bone(height: 44, radius: 14),
          SizedBox(height: 28),
          SkeletonStats(count: 4),
          SizedBox(height: 24),
          SkeletonChart(),
          SizedBox(height: 24),
          SkeletonChart(),
        ],
      );
    } else {
      final analysis = AttackAnalysis(
        caseCreatedAt: c.createdAt,
        sessions: sessions.value!,
        attacks: attacks.value!,
        confirmations: confirmations.value!,
      );
      body = RefreshIndicator(
        onRefresh: _refresh,
        color: Colors.white,
        backgroundColor: AppGlassColors.baseDark,
        child: _content(c, analysis, sessions.value!, attacks.value!),
      );
    }

    return LtrScope(
      child: Scaffold(
        extendBodyBehindAppBar: true,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          elevation: 0,
          foregroundColor: Colors.white,
          title: const Text('Attack Statistics', style: TextStyle(color: Colors.white)),
        ),
        body: AppGradientBackground(child: SafeArea(child: body)),
      ),
    );
  }

  Widget _content(
    CaseModel c,
    AttackAnalysis analysis,
    List<SessionModel> sessions,
    List<AttackEventModel> attacks,
  ) {
    final isMigraine = c.diagnosisType == DiagnosisType.migraine;
    final (start, end) = _rangeFor(analysis);
    final summary = analysis.summarize(start, end);
    final types = AttackTypes.of(c);

    // Only offer groupings that keep the chart readable for this range.
    bool allowed(StatsGranularity g) =>
        g == StatsGranularity.yearly || periodCountIn(start, end, g) <= maxChartPeriods;
    final requested = _granularity ?? autoGranularity(start, end);
    final granularity = allowed(requested) ? requested : StatsGranularity.yearly;
    final periods = analysis.periods(start, end, granularity);
    final current = DailyCurrentSeries.of(
      sessions: sessions,
      attacks: attacks,
      types: types,
      treatmentStart: analysis.treatmentStartDay,
      end: end,
    );

    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      children: [
        // Full patient name here (wraps) — the AppBar title is one line only.
        Text(c.patientName.isNotEmpty ? c.patientName : 'Patient #${c.patientId}', style: AppText.headline),
        const SizedBox(height: 12),

        // --- Period selector ---
        GlassSegmentedControl<StatsPeriod>(
          segments: [
            for (final p in StatsPeriod.values)
              GlassSegment(
                value: p,
                label: p.label,
                icon: p == StatsPeriod.custom ? Icons.date_range_outlined : null,
              ),
          ],
          selected: _period,
          onSelected: (p) {
            // Re-tapping "Custom" reopens the date picker; other periods are no-ops.
            if (p != _period || p == StatsPeriod.custom) _selectPeriod(p, analysis);
          },
        ),
        const SizedBox(height: 8),
        Text(
          '${_date(start)} – ${_date(end.subtract(const Duration(days: 1)))}  ·  '
          'Treatment started ${_date(analysis.treatmentStartDay)}',
          style: _Txt.hint,
        ),
        const SizedBox(height: 16),

        // --- Summary for the selected period ---
        _SummaryGrid(summary: summary, isMigraine: isMigraine, types: types),
        if (summary.pastDays > 0) ...[
          const SizedBox(height: 8),
          Text(
            'The patient confirmed "no unlogged attacks" for ${summary.confirmedDays} of '
            '${summary.pastDays} past days in this period.',
            style: _Txt.hint,
          ),
        ],
        const SizedBox(height: 24),

        // --- Sessions vs attacks chart ---
        const SectionHeader(
          icon: Icons.bar_chart_outlined,
          color: AppAccent.patient,
          title: 'Sessions vs attacks',
        ),
        const SizedBox(height: 10),
        GlassSegmentedControl<StatsGranularity>(
          segments: [
            GlassSegment(
              value: StatsGranularity.weekly,
              label: 'Weekly',
              enabled: allowed(StatsGranularity.weekly),
            ),
            GlassSegment(
              value: StatsGranularity.monthly,
              label: 'Monthly',
              enabled: allowed(StatsGranularity.monthly),
            ),
            const GlassSegment(value: StatsGranularity.yearly, label: 'Yearly'),
          ],
          selected: granularity,
          onSelected: (g) => setState(() => _granularity = g),
        ),
        const SizedBox(height: 10),
        GlassContainer(
          padding: const EdgeInsets.all(12),
          child: SessionsVsAttacksChart(
            periods: periods,
            granularity: granularity,
            types: types,
            baselinePerMonth: c.monthlyEpisodeCount,
          ),
        ),
        const SizedBox(height: 24),

        // --- Daily current: up to 30 days, ending with the selected period ---
        SectionHeader(
          icon: Icons.electric_bolt_outlined,
          color: AppAccent.doctor,
          title: 'Current vs attacks',
          subtitleText: 'Day by day, ${_date(current.days.first.day)} – ${_date(current.days.last.day)} '
              '(at most ${DailyCurrentSeries.maxDays} days). Scroll back for earlier days, tap a day for details.',
        ),
        const SizedBox(height: 10),
        GlassContainer(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _CurrentSummary(series: current),
              const SizedBox(height: 12),
              CurrentVsAttacksChart(series: current, legend: types.legendFor(attacks)),
            ],
          ),
        ),
      ],
    );
  }
}

/// Max and min stimulation current of the days in the chart.
class _CurrentSummary extends StatelessWidget {
  const _CurrentSummary({required this.series});
  final DailyCurrentSeries series;

  @override
  Widget build(BuildContext context) {
    final figures = [
      _Figure('Max current', formatStimulationCurrentWithUnit(series.max), small: true),
      _Figure('Min current', formatStimulationCurrentWithUnit(series.min), small: true),
    ];
    return Row(
      children: [
        for (final f in figures) Expanded(child: FittedBox(fit: BoxFit.scaleDown, child: f)),
      ],
    );
  }
}

/// Compact figures for the selected period, two per row.
class _SummaryGrid extends StatelessWidget {
  const _SummaryGrid({required this.summary, required this.isMigraine, required this.types});
  final PeriodStats summary;
  final bool isMigraine;
  final AttackTypes types;

  @override
  Widget build(BuildContext context) {
    final s = summary;
    final hasAttacks = s.attackCount > 0;
    final tiles = [
      _SummaryTile(icon: Icons.bolt_outlined, color: AppAccent.unlinked, label: 'Attacks', value: '${s.attackCount}'),
      _SummaryTile(
        icon: Icons.event_note_outlined,
        color: AppAccent.patient,
        label: 'Sessions',
        value: '${s.sessions}',
      ),
      _SummaryTile(
        icon: Icons.timer_outlined,
        color: AppAccent.doctor,
        label: 'Average duration',
        value: hasAttacks ? formatAttackDuration(s.avgDurationSeconds!) : '—',
        detail: hasAttacks
            ? 'Range ${formatAttackDuration(s.minDurationSeconds!)} – ${formatAttackDuration(s.maxDurationSeconds!)}'
            : null,
      ),
      if (isMigraine)
        _SummaryTile(
          icon: Icons.speed_outlined,
          color: AppAccent.caseC,
          label: 'Average severity',
          value: s.avgSeverity != null ? '${s.avgSeverity!.toStringAsFixed(1)} / 10' : '—',
        ),
      _SummaryTile(
        icon: Icons.medication_outlined,
        color: AppAccent.device,
        label: 'With medication',
        value: hasAttacks ? '${(s.medicatedShare! * 100).round()}%' : '—',
        detail: hasAttacks ? '${s.medicatedCount} of ${s.attackCount} attacks' : null,
      ),
    ];

    return LayoutBuilder(
      builder: (context, constraints) {
        const gap = 10.0;
        final width = (constraints.maxWidth - gap) / 2;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final t in tiles) SizedBox(width: width, child: t),
            if (types.hasTypes) SizedBox(width: constraints.maxWidth, child: _TypesTile(stats: s, types: types)),
          ],
        );
      },
    );
  }
}

/// The period's attacks per seizure type: count and share of all attacks.
class _TypesTile extends StatelessWidget {
  const _TypesTile({required this.stats, required this.types});
  final PeriodStats stats;
  final AttackTypes types;

  @override
  Widget build(BuildContext context) => GlassContainer(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('Attacks by seizure type (most severe first)', style: _Txt.label),
            for (final t in types.shownFor(stats.attacks))
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: AttackTypeRow(
                  t,
                  style: _Txt.hint.copyWith(color: Colors.white),
                  trailing: [
                    const SizedBox(width: 8),
                    Text(
                      stats.shareLabel(types.countOf(t, stats.attacks)),
                      style: _Txt.value.copyWith(fontSize: 16),
                    ),
                  ],
                ),
              ),
          ],
        ),
      );
}

class _SummaryTile extends StatelessWidget {
  const _SummaryTile({
    required this.icon,
    required this.color,
    required this.label,
    required this.value,
    this.detail,
  });
  final IconData icon;
  final Color color;
  final String label;
  final String value;
  final String? detail;

  @override
  Widget build(BuildContext context) {
    return GlassContainer(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 16, color: color),
              const SizedBox(width: 6),
              Expanded(child: Text(label, style: _Txt.label)),
            ],
          ),
          const SizedBox(height: 6),
          Text(value, style: _Txt.value),
          if (detail != null) ...[
            const SizedBox(height: 2),
            Text(detail!, style: _Txt.hint),
          ],
        ],
      ),
    );
  }
}

/// Compact attack summary for the doctor's/engineer's case screen: attacks
/// this month vs last month, in total and per seizure type, and a button to the
/// detailed statistics screen.
class AttackSummaryCard extends ConsumerWidget {
  const AttackSummaryCard({
    super.key,
    required this.caseModel,
    required this.sessionsProvider,
  });

  final CaseModel caseModel;
  final AutoDisposeFutureProvider<List<SessionModel>> sessionsProvider;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = caseModel;
    final attacksAsync = ref.watch(caseAttacksProvider(c.id));
    Widget stats = attacksAsync.when(
      loading: () => const SkeletonStats(),
      error: (e, _) => Text('Failed to load attacks: $e', style: AppText.error),
      data: (attacks) {
        final analysis = AttackAnalysis(
          caseCreatedAt: c.createdAt,
          sessions: const [],
          attacks: attacks,
          confirmations: const <AttackLogConfirmationModel>[],
        );
        final thisMonth = analysis.calendarMonth(0);
        final lastMonth = analysis.calendarMonth(1);
        final diff = thisMonth.attackCount - lastMonth.attackCount;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _MonthsByType(thisMonth: thisMonth, lastMonth: lastMonth, types: AttackTypes.of(c)),
            const SizedBox(height: 10),
            Text(
              diff == 0
                  ? 'Same number of attacks as last month'
                  : '${diff.abs()} ${diff > 0 ? 'more' : 'fewer'} than last month so far',
              style: _Txt.hint.copyWith(color: diff > 0 ? AppAccent.unlinked : (diff < 0 ? AppAccent.patient : null)),
              textAlign: TextAlign.center,
            ),
          ],
        );
      },
    );

    return GlassContainer(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          stats,
          const SizedBox(height: 12),
          FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: Colors.white.withValues(alpha: 0.14),
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
                side: BorderSide(color: Colors.white.withValues(alpha: 0.25)),
              ),
            ),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => AttackStatisticsScreen(caseModel: c, sessionsProvider: sessionsProvider),
              ),
            ),
            icon: const Icon(Icons.insights_outlined),
            label: const Text('View detailed statistics'),
          ),
        ],
      ),
    );
  }
}

/// This and last month side by side: all attacks, then a line per seizure type.
class _MonthsByType extends StatelessWidget {
  const _MonthsByType({required this.thisMonth, required this.lastMonth, required this.types});
  final PeriodStats thisMonth;
  final PeriodStats lastMonth;
  final AttackTypes types;

  static const double _column = 64;

  @override
  Widget build(BuildContext context) {
    Widget number(PeriodStats month, AttackType t) => SizedBox(
          width: _column,
          child: Text(
            '${types.countOf(t, month.attacks)}',
            textAlign: TextAlign.center,
            style: _Txt.value.copyWith(fontSize: 15),
          ),
        );
    Widget figure(String title, PeriodStats month) => Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: _Figure(title, '${month.attackCount}'),
        );
    final shown = types.shownFor([...thisMonth.attacks, ...lastMonth.attacks]);
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (shown.isEmpty)
            Row(
              children: [
                Expanded(child: figure('This month', thisMonth)),
                Expanded(child: figure('Last month', lastMonth)),
              ],
            )
          else
            Row(
              children: [
                const Expanded(child: Text('All attacks', style: _Txt.label)),
                SizedBox(width: _column, child: figure('This month', thisMonth)),
                SizedBox(width: _column, child: figure('Last month', lastMonth)),
              ],
            ),
          for (final t in shown)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: AttackTypeRow(
                t,
                style: _Txt.label.copyWith(color: Colors.white),
                trailing: [number(thisMonth, t), number(lastMonth, t)],
              ),
            ),
        ],
      ),
    );
  }
}

class _Figure extends StatelessWidget {
  const _Figure(this.label, this.value, {this.small = false});
  final String label;
  final String value;
  final bool small;

  @override
  Widget build(BuildContext context) => Column(
        children: [
          Text(
            value,
            style: TextStyle(color: Colors.white, fontSize: small ? 13 : 22, fontWeight: FontWeight.bold),
          ),
          SizedBox(height: small ? 0 : 2),
          Text(label, style: small ? _Txt.hint.copyWith(fontSize: 11) : _Txt.hint, textAlign: TextAlign.center),
        ],
      );
}
