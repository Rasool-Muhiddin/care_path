import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import '../../features/patient/models/stimulation_current.dart';
import '../attacks/attack_stats.dart';
import '../attacks/current_stats.dart';
import '../theme/app_theme.dart';

/// Stimulation current (line, one point per session, left axis in µA)
/// against the attacks per week or month (bars, right axis). The milder
/// attacks are the green lower part of a bar. Chips show or hide each series.
///
/// fl_chart has neither a second Y axis nor bars and lines in one chart, so
/// the bars are filled steps of the line chart, scaled so that the top of
/// the right axis ([attackAxis]) is the top of the chart, and the right axis
/// is drawn next to the chart with the real attack numbers.
///
/// Axis labels follow the Weekly / Monthly / Yearly selection of the
/// statistics screen and are thinned to ~6, so years of daily sessions stay
/// readable: the chart always fits the width, and point markers are hidden
/// once there are many points.
class CurrentVsAttacksChart extends StatefulWidget {
  const CurrentVsAttacksChart({
    super.key,
    required this.series,
    required this.periods,
    required this.granularity,
  });

  final CurrentSeries series;

  /// One bar each, oldest first: the periods of [barGranularity].
  final List<PeriodStats> periods;

  /// The selected grouping (axis labels).
  final StatsGranularity granularity;

  /// Attacks are counted per week for Weekly, per month for Monthly and Yearly.
  static StatsGranularity barGranularity(StatsGranularity g) =>
      g == StatsGranularity.weekly ? StatsGranularity.weekly : StatsGranularity.monthly;

  static const Color currentColor = AppAccent.doctor;

  // Darker than the accents used elsewhere, so the line stands out on them
  static const Color attackColor = Color(0xFFC0392B);
  static const Color milderColor = Color(0xFF1E8E4E);

  static const int _maxLabels = 6;
  static const int _maxDots = 40;
  static const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

  static String _two(int n) => n.toString().padLeft(2, '0');

  /// X positions (days since [start]) of the axis labels: period starts of
  /// [g] inside the range, every n-th so at most [_maxLabels].
  static Map<int, String> axisLabels(DateTime start, DateTime end, StatsGranularity g) {
    final starts = <DateTime>[];
    for (var p = periodStartOf(start, g); p.isBefore(end); p = nextPeriodStart(p, g)) {
      if (!p.isBefore(start)) starts.add(p);
    }
    if (starts.isEmpty) starts.add(start);
    final step = (starts.length / _maxLabels).ceil().clamp(1, starts.length);
    final labels = <int, String>{};
    int? lastYear;
    for (var i = 0; i < starts.length; i += step) {
      final d = starts[i];
      final newYear = lastYear != d.year;
      lastYear = d.year;
      labels[d.difference(start).inDays] = switch (g) {
        StatsGranularity.weekly => '${_two(d.month)}/${_two(d.day)}${newYear && i == 0 ? '\n${d.year}' : ''}',
        StatsGranularity.monthly => '${_months[d.month - 1]}${newYear ? '\n${d.year}' : ''}',
        StatsGranularity.yearly => '${d.year}',
      };
    }
    return labels;
  }

  /// Right axis for bars up to [highest]: its top value and the step between
  /// labels, whole numbers with at most 5 steps (3 -> 0,1,2,3; 23 -> 0,5,…,25).
  static ({int top, int step}) attackAxis(int highest) {
    if (highest < 1) return (top: 1, step: 1);
    var step = 1;
    for (var unit = 1; highest > step * 5; unit *= 10) {
      step = [unit, 2 * unit, 5 * unit].firstWhere((s) => highest <= s * 5, orElse: () => 5 * unit);
    }
    return (top: (highest / step).ceil() * step, step: step);
  }

  /// Left-axis tick: no decimals from 100 µA up (ticks there are whole-ish
  /// steps and the label must stay short).
  static String axisValueLabel(double value) =>
      value.abs() >= 100 ? value.toStringAsFixed(0) : formatStimulationCurrent(value);

  /// "2026/12/05 – 12/11" or "Dec 2026", the average current and the counts.
  static String tooltipText(PeriodStats p, CurrentSeries series, StatsGranularity bars) {
    final last = p.end.subtract(const Duration(days: 1));
    final title = bars == StatsGranularity.weekly
        ? '${p.start.year}/${_two(p.start.month)}/${_two(p.start.day)} – ${_two(last.month)}/${_two(last.day)}'
        : '${_months[p.start.month - 1]} ${p.start.year}';
    return '$title\n'
        'Average current: ${formatStimulationCurrentWithUnit(series.averageIn(p.start, p.end))}\n'
        'Attacks: ${p.attackCount}\n'
        'Milder: ${p.milderCount}';
  }

  @override
  State<CurrentVsAttacksChart> createState() => _CurrentVsAttacksChartState();
}

class _CurrentVsAttacksChartState extends State<CurrentVsAttacksChart> {
  static const double _height = 220;
  static const double _bottomReserved = 40;

  bool _showCurrent = true;
  bool _showAttacks = true;
  bool _showMilder = true;

  @override
  Widget build(BuildContext context) {
    const current = CurrentVsAttacksChart.currentColor;
    const attack = CurrentVsAttacksChart.attackColor;
    const milder = CurrentVsAttacksChart.milderColor;
    final noCurrent = widget.series.isEmpty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            _SeriesChip(
              label: 'Current',
              color: current,
              selected: _showCurrent,
              onTap: () => setState(() => _showCurrent = !_showCurrent),
            ),
            _SeriesChip(
              label: 'Attacks',
              color: attack,
              selected: _showAttacks,
              onTap: () => setState(() => _showAttacks = !_showAttacks),
            ),
            _SeriesChip(
              label: 'Milder attacks',
              color: milder,
              selected: _showMilder,
              onTap: () => setState(() => _showMilder = !_showMilder),
            ),
          ],
        ),
        if (noCurrent) ...[
          const SizedBox(height: 10),
          const Text(
            'No stimulation current recorded in this period.',
            style: TextStyle(color: Colors.white, fontSize: 12),
          ),
        ],
        const SizedBox(height: 14),
        SizedBox(height: _height, child: _chart()),
        const SizedBox(height: 8),
        Wrap(
          spacing: 14,
          runSpacing: 4,
          children: [
            if (_showCurrent)
              const _LegendItem(color: current, isLine: true, label: 'Stimulation current ($stimulationCurrentUnit)'),
            if (_showAttacks)
              _LegendItem(
                color: attack,
                label: CurrentVsAttacksChart.barGranularity(widget.granularity) == StatsGranularity.weekly
                    ? 'Attacks per week'
                    : 'Attacks per month',
              ),
            if (_showMilder)
              const _LegendItem(color: milder, label: 'Milder attacks'),
          ],
        ),
      ],
    );
  }

  Widget _chart() {
    final series = widget.series;
    final periods = widget.periods;
    final showLine = _showCurrent && !series.isEmpty;
    final showBars = (_showAttacks || _showMilder) && periods.isNotEmpty;
    if (!showLine && !showBars) {
      return const Center(
        child: Text('Nothing to show. Select a series above.', style: TextStyle(color: Colors.white60, fontSize: 12)),
      );
    }

    // Whole periods, so every bar has its full width; x = days since the start
    final start = periods.isEmpty ? series.start : periods.first.start;
    final end = periods.isEmpty ? series.end : periods.last.end;
    double x(DateTime day) => day.difference(start).inDays.toDouble();
    final days = end.difference(start).inDays;

    // Right axis (attacks)
    var highest = 0;
    for (final p in periods) {
      final n = _showAttacks ? p.attackCount : p.milderCount;
      if (n > highest) highest = n;
    }
    final axis = CurrentVsAttacksChart.attackAxis(highest);

    // The chart's own Y scale: the current, or the attacks without it
    var minY = 0.0;
    var maxY = axis.top.toDouble();
    if (showLine) {
      final top = series.max!;
      final bottom = series.min!;
      // A little room above and below; a flat series still gets a visible band
      final pad = (top - bottom) < 0.2 ? 0.5 : (top - bottom) * 0.15;
      minY = (bottom - pad) < 0 ? 0.0 : bottom - pad;
      maxY = top + pad;
    }
    double barY(int count) => minY + count / axis.top * (maxY - minY);

    LineChartBarData? bars(Color color, int Function(PeriodStats) count) {
      final spots = <FlSpot>[];
      for (final p in periods) {
        final n = count(p);
        if (n == 0) continue;
        final from = x(p.start) - 0.5;
        final width = p.end.difference(p.start).inDays;
        if (spots.isNotEmpty) spots.add(FlSpot.nullSpot);
        spots
          ..add(FlSpot(from + width * 0.15, barY(n)))
          ..add(FlSpot(from + width * 0.85, barY(n)));
      }
      if (spots.isEmpty) return null;
      return LineChartBarData(
        spots: spots,
        color: Colors.transparent,
        barWidth: 0,
        dotData: const FlDotData(show: false),
        belowBarData: BarAreaData(show: true, color: color),
      );
    }

    final lines = [
      if (_showAttacks) bars(CurrentVsAttacksChart.attackColor, (p) => p.attackCount),
      if (_showMilder) bars(CurrentVsAttacksChart.milderColor, (p) => p.milderCount),
      if (showLine)
        LineChartBarData(
          spots: [for (final p in series.points) FlSpot(x(p.day), p.value)],
          color: CurrentVsAttacksChart.currentColor,
          barWidth: series.points.length <= 200 ? 2 : 1.2,
          shadow: const Shadow(color: Colors.black54, blurRadius: 3),
          isCurved: false,
          dotData: FlDotData(
            show: series.points.length <= CurrentVsAttacksChart._maxDots,
            getDotPainter: (spot, percent, bar, index) =>
                FlDotCirclePainter(radius: 2.5, color: CurrentVsAttacksChart.currentColor, strokeWidth: 0),
          ),
        ),
    ].nonNulls.toList();
    // Invisible, one point per day: a tap anywhere finds the period of that day
    final touchIndex = lines.length;
    lines.add(
      LineChartBarData(
        spots: [for (var d = 0; d < days; d++) FlSpot(d.toDouble(), minY + (maxY - minY) * 0.6)],
        color: Colors.transparent,
        barWidth: 0,
        dotData: const FlDotData(show: false),
      ),
    );

    final chart = LineChart(
      duration: Duration.zero, // bars and line don't morph into each other
      LineChartData(
        minX: -0.5,
        maxX: days - 0.5,
        minY: minY,
        maxY: maxY,
        clipData: const FlClipData.none(),
        gridData: FlGridData(
          show: true,
          drawVerticalLine: false,
          horizontalInterval: showLine ? null : axis.step.toDouble(),
        ),
        borderData: FlBorderData(show: false),
        lineTouchData: _touch(touchIndex, start),
        titlesData: _titles(showLine: showLine, maxY: maxY, start: start, end: end),
        lineBarsData: lines,
      ),
    );
    if (!showBars) return chart;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(child: chart),
        _AttackAxis(top: axis.top, step: axis.step, plotHeight: _height - _bottomReserved),
      ],
    );
  }

  LineTouchData _touch(int touchIndex, DateTime start) {
    return LineTouchData(
      touchSpotThreshold: double.infinity,
      getTouchedSpotIndicator: (bar, indexes) => [
        for (final _ in indexes)
          identical(bar.color, Colors.transparent) && !bar.belowBarData.show
              ? const TouchedSpotIndicatorData(
                  FlLine(color: Colors.white38, strokeWidth: 1),
                  FlDotData(show: false),
                )
              : null,
      ],
      touchTooltipData: LineTouchTooltipData(
        getTooltipColor: (_) => const Color(0xFF1E2A4A),
        fitInsideHorizontally: true,
        fitInsideVertically: true,
        maxContentWidth: 200,
        getTooltipItems: (touched) => [
          for (final t in touched)
            if (t.barIndex != touchIndex)
              null
            else
              _tooltipItem(start.add(Duration(days: t.x.toInt()))),
        ],
      ),
    );
  }

  LineTooltipItem? _tooltipItem(DateTime day) {
    for (final p in widget.periods) {
      if (!day.isBefore(p.start) && day.isBefore(p.end)) {
        return LineTooltipItem(
          CurrentVsAttacksChart.tooltipText(
            p,
            widget.series,
            CurrentVsAttacksChart.barGranularity(widget.granularity),
          ),
          const TextStyle(color: Colors.white, fontSize: 12, height: 1.35),
          textAlign: TextAlign.start,
        );
      }
    }
    return null;
  }

  FlTitlesData _titles({
    required bool showLine,
    required double maxY,
    required DateTime start,
    required DateTime end,
  }) {
    // Labels sit under the middle of their bar; a year label under its start
    final shift = switch (widget.granularity) {
      StatsGranularity.weekly => 3,
      StatsGranularity.monthly => 14,
      StatsGranularity.yearly => 0,
    };
    final labels = {
      for (final e in CurrentVsAttacksChart.axisLabels(start, end, widget.granularity).entries)
        e.key + shift: e.value,
    };
    // Wide enough for the longest tick label ("12346" for large currents,
    // "1.25" for small ones)
    final leftReserved = (CurrentVsAttacksChart.axisValueLabel(maxY).length * 7.0 + 10).clamp(36.0, 64.0);
    const hidden = AxisTitles(sideTitles: SideTitles(showTitles: false));

    return FlTitlesData(
      rightTitles: hidden, // _AttackAxis
      topTitles: hidden,
      leftTitles: !showLine
          ? hidden
          : AxisTitles(
              axisNameWidget: const Text(
                stimulationCurrentUnit,
                style: TextStyle(color: Colors.white70, fontSize: 11),
              ),
              axisNameSize: 16,
              sideTitles: SideTitles(
                showTitles: true,
                reservedSize: leftReserved,
                getTitlesWidget: (value, meta) {
                  // fl_chart adds the axis ends too; skip them when they crowd a tick
                  if ((value == meta.min || value == meta.max) && value != value.roundToDouble()) {
                    return const SizedBox.shrink();
                  }
                  return Text(
                    CurrentVsAttacksChart.axisValueLabel(value),
                    maxLines: 1,
                    softWrap: false,
                    style: const TextStyle(color: Colors.white, fontSize: 11),
                  );
                },
              ),
            ),
      bottomTitles: AxisTitles(
        sideTitles: SideTitles(
          showTitles: true,
          reservedSize: _bottomReserved,
          interval: 1,
          getTitlesWidget: (value, meta) {
            final label = value == value.roundToDouble() ? labels[value.toInt()] : null;
            if (label == null) return const SizedBox.shrink();
            return Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                label,
                textAlign: TextAlign.center,
                maxLines: 2,
                softWrap: false,
                style: const TextStyle(color: Colors.white, fontSize: 11, height: 1.25),
              ),
            );
          },
        ),
      ),
    );
  }
}

/// The right axis: attack numbers next to the plot area of the chart.
class _AttackAxis extends StatelessWidget {
  const _AttackAxis({required this.top, required this.step, required this.plotHeight});
  final int top;
  final int step;
  final double plotHeight;

  static const double _labelHeight = 14;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 12.0 + '$top'.length * 7 + 16,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          for (var v = 0; v <= top; v += step)
            Positioned(
              left: 6,
              top: plotHeight * (1 - v / top) - _labelHeight / 2,
              height: _labelHeight,
              child: Text(
                '$v',
                maxLines: 1,
                softWrap: false,
                style: const TextStyle(color: Colors.white, fontSize: 11, height: 1.2),
              ),
            ),
          Positioned(
            right: 0,
            top: 0,
            height: plotHeight,
            width: 14,
            child: const RotatedBox(
              quarterTurns: 1,
              child: Text(
                'Attacks',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.white70, fontSize: 11, height: 1.2),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Small on/off chip of one series.
class _SeriesChip extends StatelessWidget {
  const _SeriesChip({required this.label, required this.color, required this.selected, required this.onTap});
  final String label;
  final Color color;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final shape = BorderRadius.circular(16);
    return Semantics(
      button: true,
      toggled: selected,
      child: Material(
        color: selected ? color.withValues(alpha: 0.45) : Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: shape,
          side: BorderSide(color: selected ? color : Colors.white30),
        ),
        child: InkWell(
          borderRadius: shape,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(selected ? Icons.check : Icons.visibility_off_outlined,
                    size: 13, color: selected ? Colors.white : Colors.white54),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    label,
                    style: TextStyle(color: selected ? Colors.white : Colors.white60, fontSize: 12),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _LegendItem extends StatelessWidget {
  const _LegendItem({required this.color, required this.label, this.isLine = false});
  final Color color;
  final String label;
  final bool isLine;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: isLine ? 14 : 9,
          height: isLine ? 2 : 9,
          decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(isLine ? 0 : 2)),
        ),
        const SizedBox(width: 5),
        Flexible(child: Text(label, style: const TextStyle(color: Colors.white, fontSize: 11.5))),
      ],
    );
  }
}
