import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import '../../features/patient/models/stimulation_current.dart';
import '../attacks/attack_stats.dart';
import '../attacks/current_stats.dart';
import '../theme/app_theme.dart';
import '../time/baghdad_time.dart';

/// Stimulation current per session over the selected range: x = session
/// date (continuous, so gaps between sessions show as distance), y = current.
/// Axis labels follow the Weekly / Monthly / Yearly selection of the
/// statistics screen and are thinned to ~6, so years of daily sessions stay
/// readable: the chart always fits the width, and point markers are hidden
/// once there are many points (tap the line for a point's date and value).
class StimulationCurrentChart extends StatelessWidget {
  const StimulationCurrentChart({super.key, required this.series, required this.granularity});

  final CurrentSeries series;
  final StatsGranularity granularity;

  static const Color lineColor = AppAccent.doctor;
  static const int _maxLabels = 6;
  static const int _maxDots = 40;
  static const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

  static String _two(int n) => n.toString().padLeft(2, '0');

  /// X positions (days since the range start) of the axis labels: period
  /// starts of [g] inside the range, every n-th so at most [_maxLabels].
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

  @override
  Widget build(BuildContext context) {
    if (series.isEmpty) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 16),
        child: Text(
          'No stimulation current recorded in this period.',
          style: TextStyle(color: Colors.white),
        ),
      );
    }
    final spots = [for (final p in series.points) FlSpot(series.xOf(p.day), p.value)];
    final maxX = series.xOf(series.end.subtract(const Duration(days: 1)));
    final top = series.max!;
    final bottom = series.min!;
    // A little room above and below; a flat series still gets a visible band
    final pad = (top - bottom) < 0.2 ? 0.5 : (top - bottom) * 0.15;
    final minY = (bottom - pad) < 0 ? 0.0 : bottom - pad;
    final maxY = top + pad;
    final labels = axisLabels(series.start, series.end, granularity);
    // Left axis wide enough for the longest tick label ("12346" for large
    // currents, "1.25" for small ones)
    final leftReserved = (axisValueLabel(maxY).length * 7.0 + 10).clamp(36.0, 64.0);

    return SizedBox(
      height: 220,
      child: LineChart(
        LineChartData(
          minX: 0,
          maxX: maxX <= 0 ? 1 : maxX,
          minY: minY,
          maxY: maxY,
          gridData: const FlGridData(show: true, drawVerticalLine: false),
          borderData: FlBorderData(show: false),
          lineTouchData: LineTouchData(
            touchTooltipData: LineTouchTooltipData(
              getTooltipColor: (_) => const Color(0xFF1E2A4A),
              getTooltipItems: (touched) => [
                for (final t in touched)
                  LineTooltipItem(
                    '${_tooltipDate(series.points[t.spotIndex].time)}\n${formatStimulationCurrentWithUnit(t.y)}',
                    const TextStyle(color: Colors.white, fontSize: 12),
                  ),
              ],
            ),
          ),
          titlesData: FlTitlesData(
            rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
            topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
            leftTitles: AxisTitles(
              axisNameWidget: const Text(stimulationCurrentUnit, style: TextStyle(color: Colors.white70, fontSize: 11)),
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
                    axisValueLabel(value),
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
                reservedSize: 40,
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
          ),
          lineBarsData: [
            LineChartBarData(
              spots: spots,
              color: lineColor,
              barWidth: 2,
              isCurved: false,
              dotData: FlDotData(show: spots.length <= _maxDots),
              belowBarData: BarAreaData(show: true, color: lineColor.withValues(alpha: 0.12)),
            ),
          ],
        ),
      ),
    );
  }

  /// Y-axis tick: no decimals from 100 mA up (ticks there are whole-ish
  /// steps and the label must stay short); the tooltip keeps full precision.
  static String axisValueLabel(double value) =>
      value.abs() >= 100 ? value.toStringAsFixed(0) : formatStimulationCurrent(value);

  static String _tooltipDate(DateTime t) {
    final b = toBaghdad(t);
    return '${b.year}/${_two(b.month)}/${_two(b.day)}';
  }
}
