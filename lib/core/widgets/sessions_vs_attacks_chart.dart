import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import '../attacks/attack_stats.dart';
import '../attacks/attack_type.dart';
import 'attack_type_badge.dart';

/// Grouped bar chart comparing sessions done vs attacks logged per period
/// (weekly / monthly / yearly — chosen by the parent, which caps the
/// number of periods at [maxChartPeriods]). Attack counts come from the
/// patient's individual attack records (AttackEvent).
///
/// Epilepsy: the attacks bar is stacked by seizure type in the colors of the
/// case, most severe at the bottom, attacks without a current type in grey on
/// top. Migraine: one color. Tapping a period shows its numbers below the
/// chart (up to six long type names do not fit in a floating tooltip).
///
/// [baselinePerMonth] (Case.monthly_episode_count — attacks per month before
/// treatment, entered by the doctor) is drawn as a dashed yellow line,
/// converted to the chart's period length; hidden when unknown or 0.
class SessionsVsAttacksChart extends StatefulWidget {
  const SessionsVsAttacksChart({
    super.key,
    required this.periods,
    required this.granularity,
    required this.types,
    this.baselinePerMonth,
  });

  /// Oldest first.
  final List<PeriodStats> periods;
  final StatsGranularity granularity;
  final AttackTypes types;
  final int? baselinePerMonth;

  /// لون بار الجلسات (رصاصي فاتح مائل للأبيض) — يُستخدم بالبار والـ legend
  static const Color _sessionsColor = Color(0xFFD9DCE1);

  /// خط الـ baseline (عدد النوبات قبل العلاج)
  static const Color baselineColor = Color(0xFFFACC15);

  /// The before-treatment monthly rate expressed per [g] period
  /// (weekly = monthly × 12 / 52, yearly = monthly × 12). Null = no line.
  static double? baselineFor(int? perMonth, StatsGranularity g) {
    if (perMonth == null || perMonth <= 0) return null;
    return switch (g) {
      StatsGranularity.weekly => perMonth * 12 / 52,
      StatsGranularity.monthly => perMonth.toDouble(),
      StatsGranularity.yearly => perMonth * 12.0,
    };
  }

  static String _formatRate(double v) =>
      v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(v < 10 ? 2 : 1);

  static const _periodUnit = {
    StatsGranularity.weekly: 'week',
    StatsGranularity.monthly: 'month',
    StatsGranularity.yearly: 'year',
  };

  /// عرض كل مجموعة أعمدة (جلسات + نوبات) — إذا عدد المجموعات كبير
  /// (مثلاً 5 شهور بالأسبوعي) الشارت يصير قابل للتمرير أفقياً.
  static const double _groupWidth = 44;

  static String _two(int n) => n.toString().padLeft(2, '0');

  static const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

  /// X-axis label of period [i]: the period on the first line and, for
  /// weekly/monthly, the year on a second line — only on the first label and
  /// where the year changes ("Mar" over "2026", then "Apr", "May", …).
  /// Keeps every label within one [_groupWidth] column so none overlap.
  static String periodLabel(List<PeriodStats> periods, int i, StatsGranularity g) {
    final start = periods[i].start;
    final newYear = i == 0 || periods[i - 1].start.year != start.year;
    final year = newYear ? '\n${start.year}' : '';
    return switch (g) {
      StatsGranularity.weekly => '${_two(start.month)}/${_two(start.day)}$year',
      StatsGranularity.monthly => '${_months[start.month - 1]}$year',
      StatsGranularity.yearly => '${start.year}',
    };
  }

  /// "3 Jan 2026 – 9 Jan 2026", "Mar 2026" or "2026"
  static String periodTitle(PeriodStats p, StatsGranularity g) {
    String day(DateTime d) => '${d.day} ${_months[d.month - 1]} ${d.year}';
    return switch (g) {
      StatsGranularity.weekly => '${day(p.start)} – ${day(p.end.subtract(const Duration(days: 1)))}',
      StatsGranularity.monthly => '${_months[p.start.month - 1]} ${p.start.year}',
      StatsGranularity.yearly => '${p.start.year}',
    };
  }

  /// The segments of an attacks bar from the bottom up, one per type.
  static List<BarChartRodStackItem> segments(AttackTypes types, PeriodStats p) {
    var from = 0.0;
    return [
      for (final (type, count) in types.dayCounts(p.attacks))
        BarChartRodStackItem(from, from += count, type.color, _outline),
    ];
  }

  /// Separates the segments, and keeps black visible on the dark card
  static const _outline = BorderSide(color: Colors.white, width: 0.8);

  static const double _axisWidth = 28;
  static const double _labelsHeight = 40;

  @override
  State<SessionsVsAttacksChart> createState() => _SessionsVsAttacksChartState();
}

class _SessionsVsAttacksChartState extends State<SessionsVsAttacksChart> {
  /// Start of the tapped period
  DateTime? _selected;

  @override
  void didUpdateWidget(SessionsVsAttacksChart old) {
    super.didUpdateWidget(old);
    if (old.granularity != widget.granularity) _selected = null;
  }

  @override
  Widget build(BuildContext context) {
    final SessionsVsAttacksChart(:periods, :granularity, :types) = widget;
    final attackColor = Theme.of(context).colorScheme.error;
    final baseline = SessionsVsAttacksChart.baselineFor(widget.baselinePerMonth, granularity);
    final selected = periods.indexWhere((p) => p.start == _selected);

    // maxY رقم صحيح دائماً (حتى ما يطلع 8.2 ويتداخل مع أرقام المحور)،
    // ويشمل الـ baseline حتى لا يُقص خطه
    var highest = baseline ?? 0.0;
    for (final p in periods) {
      if (p.sessions > highest) highest = p.sessions.toDouble();
      if (p.attackCount > highest) highest = p.attackCount.toDouble();
    }
    final maxY = periods.isEmpty ? 10.0 : (highest * 1.2).ceilToDouble() + 1;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 16,
          runSpacing: 6,
          children: [
            const _LegendDot(color: SessionsVsAttacksChart._sessionsColor, label: 'Sessions'),
            if (types.hasTypes)
              for (final t in types.legendFor(periods.expand((p) => p.attacks)))
                _LegendDot(color: t.color, label: t.label)
            else
              _LegendDot(color: attackColor, label: 'Attacks'),
            if (baseline != null)
              _LegendDash(
                color: SessionsVsAttacksChart.baselineColor,
                label: 'Baseline (before treatment): '
                    '${SessionsVsAttacksChart._formatRate(baseline)} / ${SessionsVsAttacksChart._periodUnit[granularity]}',
              ),
          ],
        ),
        const SizedBox(height: 12),
        if (periods.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 16),
            child: Text(
              'Not enough data yet for this view.',
              style: TextStyle(color: Colors.white),
            ),
          )
        else
          LayoutBuilder(
            builder: (context, constraints) {
              final neededWidth = periods.length * SessionsVsAttacksChart._groupWidth;
              final chartWidth =
                  neededWidth > constraints.maxWidth ? neededWidth : constraints.maxWidth;
              final periodWidth = (chartWidth - SessionsVsAttacksChart._axisWidth) / periods.length;
              return SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                // أحدث فترة ظاهرة أولاً
                reverse: true,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapUp: (details) {
                    final x = details.localPosition.dx - SessionsVsAttacksChart._axisWidth;
                    final start = periods[(x / periodWidth).floor().clamp(0, periods.length - 1)].start;
                    setState(() => _selected = _selected == start ? null : start);
                  },
                  child: SizedBox(
                    width: chartWidth,
                    height: 220,
                    child: Stack(
                      children: [
                        if (selected >= 0)
                          Positioned(
                            left: SessionsVsAttacksChart._axisWidth + selected * periodWidth,
                            width: periodWidth,
                            top: 0,
                            bottom: SessionsVsAttacksChart._labelsHeight,
                            child: const ColoredBox(color: Colors.white12),
                          ),
                        BarChart(
                          BarChartData(
                            barTouchData: BarTouchData(enabled: false), // taps: the GestureDetector
                            maxY: maxY,
                            extraLinesData: ExtraLinesData(
                              horizontalLines: [
                                if (baseline != null)
                                  HorizontalLine(
                                    y: baseline,
                                    color: SessionsVsAttacksChart.baselineColor,
                                    strokeWidth: 2,
                                    dashArray: const [6, 4],
                                  ),
                              ],
                            ),
                            alignment: BarChartAlignment.spaceAround,
                            gridData: const FlGridData(show: true, drawVerticalLine: false),
                            borderData: FlBorderData(show: false),
                            titlesData: FlTitlesData(
                              leftTitles: AxisTitles(
                                sideTitles: SideTitles(
                                  showTitles: true,
                                  reservedSize: SessionsVsAttacksChart._axisWidth,
                                  // أعداد صحيحة فقط (بمحور صغير قد تأتي قيم 0.5 فيتكرر "0")
                                  getTitlesWidget: (value, meta) => value != value.roundToDouble()
                                      ? const SizedBox.shrink()
                                      : Text(
                                          value.toInt().toString(),
                                          style: const TextStyle(color: Colors.white, fontSize: 11),
                                        ),
                                ),
                              ),
                              rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                              topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                              bottomTitles: AxisTitles(
                                sideTitles: SideTitles(
                                  showTitles: true,
                                  // سطران: الفترة ثم السنة تحتها
                                  reservedSize: SessionsVsAttacksChart._labelsHeight,
                                  getTitlesWidget: (value, meta) {
                                    final i = value.toInt();
                                    if (i < 0 || i >= periods.length) return const SizedBox.shrink();
                                    return Padding(
                                      padding: const EdgeInsets.only(top: 6),
                                      child: Text(
                                        SessionsVsAttacksChart.periodLabel(periods, i, granularity),
                                        textAlign: TextAlign.center,
                                        maxLines: 2,
                                        softWrap: false,
                                        style: const TextStyle(color: Colors.white, fontSize: 11, height: 1.25),
                                      ),
                                    );
                                  },
                                ),
                              ),
                            ),
                            barGroups: [
                              for (var i = 0; i < periods.length; i++)
                                BarChartGroupData(
                                  x: i,
                                  barRods: [
                                    BarChartRodData(
                                      toY: periods[i].sessions.toDouble(),
                                      color: SessionsVsAttacksChart._sessionsColor,
                                      borderSide: periods[i].sessions > 0 ? SessionsVsAttacksChart._outline : BorderSide.none,
                                      width: 10,
                                      borderRadius: BorderRadius.circular(2),
                                    ),
                                    BarChartRodData(
                                      toY: periods[i].attackCount.toDouble(),
                                      color: attackColor,
                                      rodStackItems:
                                          types.hasTypes ? SessionsVsAttacksChart.segments(types, periods[i]) : const [],
                                      width: 12,
                                      borderRadius: BorderRadius.circular(2),
                                    ),
                                  ],
                                  barsSpace: 4,
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        if (periods.isNotEmpty) ...[
          const SizedBox(height: 8),
          if (selected >= 0)
            _PeriodDetails(period: periods[selected], granularity: granularity, types: types)
          else
            const Text('Tap a period for its numbers.', style: TextStyle(color: Colors.white54, fontSize: 12)),
        ],
      ],
    );
  }
}

/// The numbers of the tapped period: sessions, and the attacks per type.
class _PeriodDetails extends StatelessWidget {
  const _PeriodDetails({required this.period, required this.granularity, required this.types});
  final PeriodStats period;
  final StatsGranularity granularity;
  final AttackTypes types;

  @override
  Widget build(BuildContext context) {
    const text = TextStyle(color: Colors.white, fontSize: 12.5, height: 1.3);
    final bold = text.copyWith(fontWeight: FontWeight.w700);
    final attacks = period.attacks;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: const Color(0xFF1E2A4A),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.white24),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(SessionsVsAttacksChart.periodTitle(period, granularity), style: bold),
          const SizedBox(height: 2),
          Text('Sessions: ${period.sessions}', style: text),
          Text('Attacks: ${attacks.length}', style: text),
          if (types.hasTypes)
            for (final (type, count) in types.dayCounts(attacks))
              Padding(
                padding: const EdgeInsets.only(top: 5),
                child: AttackTypeRow(
                  // Grey: what it stands for in this period
                  type.severityColor == null ? types.legendFor(attacks).last : type,
                  style: text,
                  trailing: [const SizedBox(width: 8), Text('$count', style: bold)],
                ),
              ),
        ],
      ),
    );
  }
}

class _LegendDot extends StatelessWidget {
  const _LegendDot({required this.color, required this.label});
  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(
            color: color,
            shape: BoxShape.circle,
            border: Border.all(color: Colors.white70, width: 0.8),
          ),
        ),
        const SizedBox(width: 4),
        Flexible(child: Text(label, style: const TextStyle(color: Colors.white, fontSize: 12))),
      ],
    );
  }
}

/// Legend entry for the dashed baseline line.
class _LegendDash extends StatelessWidget {
  const _LegendDash({required this.color, required this.label});
  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    Widget dash() => Container(width: 6, height: 2, color: color);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        dash(),
        const SizedBox(width: 3),
        dash(),
        const SizedBox(width: 4),
        Flexible(child: Text(label, style: const TextStyle(color: Colors.white, fontSize: 12))),
      ],
    );
  }
}
