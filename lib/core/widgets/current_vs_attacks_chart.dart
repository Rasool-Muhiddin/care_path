import 'dart:math' as math;
import 'dart:ui' show PointerDeviceKind;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import '../../features/patient/models/stimulation_current.dart';
import '../attacks/attack_type.dart';
import '../attacks/current_stats.dart';

/// Stimulation current day by day, with the attacks of each day on its point.
///
/// - Session without attacks: a small light grey point at the current.
/// - Attacks: a pie with one segment per attack in its type's color, at the
///   current, or at 0 on a day without a recorded current.
/// - Neither: an empty ring at 0.
///
/// The line joins only days with a recorded current. Across days without one
/// it is dashed: it never drops to 0, which would read as a real current.
///
/// About 8 days are visible on a phone. The chart opens on the latest day
/// and scrolls back; the Y axis stays in place. Tapping a day shows its details.
class CurrentVsAttacksChart extends StatefulWidget {
  const CurrentVsAttacksChart({super.key, required this.series, required this.legend});

  final DailyCurrentSeries series;

  /// The colors of the case (AttackTypes.legendFor)
  final List<AttackType> legend;

  static const Color currentColor = currentLineColor;
  static const double pointRadius = 5;
  static const double pieRadius = 9;

  static const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

  /// Width of one day: 8 per [viewport] on a phone, no wider than 44, and
  /// wider only when all [days] fit anyway.
  static double dayWidth(double viewport, int days) =>
      math.max(math.min(viewport / 8, 44.0), viewport / math.max(days, 1));

  /// Top of the Y axis (from 0) and the step between its labels: 1, 2 or 5
  /// times a power of ten, at most 5 steps, with some room above [highest].
  static ({double top, double step}) currentAxis(double? highest) {
    if (highest == null || highest <= 0) return (top: 1, step: 1);
    final wanted = highest * 1.08;
    final unit = math.pow(10, (math.log(wanted / 5) / math.ln10).floor()).toDouble();
    final step = [1, 2, 5, 10].map((m) => m * unit).firstWhere((s) => wanted <= s * 5, orElse: () => 10 * unit);
    return (top: (wanted / step).ceil() * step, step: step);
  }

  /// "26", with the month below on the first day and on the 1st.
  static String dayLabel(DateTime day, {required bool first}) =>
      '${day.day}${first || day.day == 1 ? '\n${_months[day.month - 1]}' : ''}';

  static String dateText(DateTime d) => '${d.day} ${_months[d.month - 1]} ${d.year}';

  static String currentText(CurrentDay d) {
    if (d.current != null) return 'Current: ${formatStimulationCurrentWithUnit(d.current)}';
    return d.hasSession ? 'Session, current not recorded' : 'No session';
  }

  /// Runs of the line: solid between consecutive days, dashed where days
  /// without a current lie in between. Indexes into [days].
  static List<({List<int> days, bool dashed})> lineRuns(List<CurrentDay> days) {
    final runs = <({List<int> days, bool dashed})>[];
    int? previous;
    for (final (i, d) in days.indexed) {
      if (d.current == null) continue;
      if (previous == i - 1 && runs.isNotEmpty && !runs.last.dashed) {
        runs.last.days.add(i);
      } else {
        if (previous != null && previous != i - 1) runs.add((days: [previous, i], dashed: true));
        runs.add((days: [i], dashed: false));
      }
      previous = i;
    }
    return [for (final r in runs) if (r.days.length > 1) r];
  }

  @override
  State<CurrentVsAttacksChart> createState() => _CurrentVsAttacksChartState();
}

class _CurrentVsAttacksChartState extends State<CurrentVsAttacksChart> {
  static const double _height = 230;
  static const double _bottom = 36;
  static const double _top = 12;
  static const double _plot = _height - _bottom - _top;

  final _scroll = ScrollController();
  int? _selected;

  @override
  void didUpdateWidget(CurrentVsAttacksChart old) {
    super.didUpdateWidget(old);
    final before = old.series.days, now = widget.series.days;
    if (before.length != now.length || before.last.day != now.last.day) {
      _selected = null;
      if (_scroll.hasClients) _scroll.jumpTo(0); // reversed: 0 = latest day
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final axis = CurrentVsAttacksChart.currentAxis(widget.series.max);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.series.isEmpty) ...[
          const Text(
            'No stimulation current recorded in these days.',
            style: TextStyle(color: Colors.white, fontSize: 12),
          ),
          const SizedBox(height: 10),
        ],
        SizedBox(
          height: _height,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _YAxis(top: axis.top, step: axis.step, plotTop: _top, plotHeight: _plot, showValues: !widget.series.isEmpty),
              Expanded(child: LayoutBuilder(builder: (_, box) => _scrollingPlot(box.maxWidth, axis))),
            ],
          ),
        ),
        const SizedBox(height: 10),
        _Legend(types: widget.legend),
      ],
    );
  }

  Widget _scrollingPlot(double viewport, ({double top, double step}) axis) {
    final days = widget.series.days;
    final dayWidth = CurrentVsAttacksChart.dayWidth(viewport, days.length);
    final width = dayWidth * days.length;
    final selected = _selected;

    return Stack(
      children: [
        ScrollConfiguration(
          // Dragging with a mouse too (the web app on a computer)
          behavior: ScrollConfiguration.of(context).copyWith(dragDevices: PointerDeviceKind.values.toSet()),
          child: SingleChildScrollView(
            controller: _scroll,
            scrollDirection: Axis.horizontal,
            reverse: true, // opens on the latest day
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapUp: (details) {
                final i = (details.localPosition.dx / dayWidth).floor().clamp(0, days.length - 1);
                setState(() => _selected = _selected == i ? null : i);
              },
              child: Padding(
                padding: const EdgeInsets.only(top: _top),
                child: SizedBox(width: width, child: _plotChart(axis)),
              ),
            ),
          ),
        ),
        if (selected != null)
          // Follows the scroll position, but never leaves the visible part
          AnimatedBuilder(
            animation: _scroll,
            builder: (context, child) {
              final offset = _scroll.hasClients ? _scroll.offset : 0.0;
              final x = (selected + 0.5) * dayWidth - (width - viewport - offset);
              final y = _top + _plot * (1 - (days[selected].current ?? 0) / axis.top);
              const gap = CurrentVsAttacksChart.pieRadius + 6;
              final below = y < _height / 2;
              return Positioned.fill(
                child: IgnorePointer(
                  child: Opacity(
                    // Its day was scrolled out of view
                    opacity: x < 0 || x > viewport ? 0 : 1,
                    child: CustomSingleChildLayout(
                      delegate: _TooltipPosition(x: x, y: below ? y + gap : y - gap, below: below),
                      child: child,
                    ),
                  ),
                ),
              );
            },
            child: _Tooltip(day: days[selected]),
          ),
      ],
    );
  }

  Widget _plotChart(({double top, double step}) axis) {
    final days = widget.series.days;
    FlSpot spot(int i) => FlSpot(i.toDouble(), days[i].current ?? 0);

    return LineChart(
      duration: Duration.zero,
      LineChartData(
        minX: -0.5,
        maxX: days.length - 0.5,
        minY: 0,
        maxY: axis.top,
        clipData: const FlClipData.none(),
        borderData: FlBorderData(show: false),
        lineTouchData: const LineTouchData(enabled: false), // taps: _scrollingPlot
        gridData: FlGridData(
          drawVerticalLine: false,
          horizontalInterval: axis.step,
          getDrawingHorizontalLine: (_) => const FlLine(color: Colors.white12, strokeWidth: 1),
        ),
        // fl_chart leaves out the line at the bottom
        extraLinesData: ExtraLinesData(horizontalLines: [HorizontalLine(y: 0, color: Colors.white24, strokeWidth: 1)]),
        titlesData: FlTitlesData(
          topTitles: const AxisTitles(),
          leftTitles: const AxisTitles(),
          rightTitles: const AxisTitles(),
          bottomTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              interval: 1,
              reservedSize: _bottom,
              getTitlesWidget: (value, meta) {
                final i = value.round();
                if (i != value || i < 0 || i >= days.length) return const SizedBox.shrink();
                return Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: MediaQuery.withClampedTextScaling(
                    maxScaleFactor: 1,
                    child: Text(
                      CurrentVsAttacksChart.dayLabel(days[i].day, first: i == 0),
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white70, fontSize: 10.5, height: 1.1),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
        lineBarsData: [
          for (final run in CurrentVsAttacksChart.lineRuns(days))
            LineChartBarData(
              spots: [for (final i in run.days) spot(i)],
              color: run.dashed
                  ? CurrentVsAttacksChart.currentColor.withValues(alpha: 0.6)
                  : CurrentVsAttacksChart.currentColor,
              barWidth: run.dashed ? 1.5 : 2,
              dashArray: run.dashed ? [4, 4] : null,
              dotData: const FlDotData(show: false),
            ),
          // The points, above every line
          LineChartBarData(
            spots: [for (var i = 0; i < days.length; i++) spot(i)],
            color: Colors.transparent,
            barWidth: 0,
            dotData: FlDotData(
              getDotPainter: (spot, percent, bar, i) => CurrentDayPainter(
                hasCurrent: days[i].current != null,
                attacks: days[i].attacks,
                selected: i == _selected,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The point of one day; see [CurrentVsAttacksChart].
class CurrentDayPainter extends FlDotPainter {
  const CurrentDayPainter({required this.hasCurrent, required this.attacks, this.selected = false});

  final bool hasCurrent;
  final List<AttackType> attacks;
  final bool selected;

  double get radius => attacks.isEmpty ? CurrentVsAttacksChart.pointRadius : CurrentVsAttacksChart.pieRadius;

  @override
  void draw(Canvas canvas, FlSpot spot, Offset offsetInCanvas) => paintAt(canvas, offsetInCanvas);

  void paintAt(Canvas canvas, Offset center) {
    final white = Paint()..color = Colors.white;
    if (selected) canvas.drawCircle(center, radius + 5, Paint()..color = Colors.white30);

    if (attacks.isEmpty) {
      if (hasCurrent) {
        canvas.drawCircle(center, radius, Paint()..color = CurrentVsAttacksChart.currentColor);
      } else {
        canvas.drawCircle(
          center,
          radius,
          Paint()
            ..color = Colors.white38
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.2,
        );
      }
      return;
    }

    // White disc = the outer ring; the segments start at the top, clockwise
    canvas.drawCircle(center, radius + 1.5, white);
    final sweep = 2 * math.pi / attacks.length;
    final circle = Rect.fromCircle(center: center, radius: radius);
    for (final (i, type) in attacks.indexed) {
      canvas.drawArc(circle, -math.pi / 2 + i * sweep, sweep, true, Paint()..color = type.color);
    }
    if (attacks.length == 1) return;
    // Thinner with many attacks, so that the colors stay visible
    white.strokeWidth = math.min(1.8, radius * sweep * 0.3);
    for (var i = 0; i < attacks.length; i++) {
      canvas.drawLine(center, center + Offset.fromDirection(-math.pi / 2 + i * sweep, radius), white);
    }
  }

  @override
  Size getSize(FlSpot spot) => Size.fromRadius(radius + 1.5);

  @override
  Color get mainColor => attacks.isEmpty ? CurrentVsAttacksChart.currentColor : attacks.first.color;

  @override
  FlDotPainter lerp(FlDotPainter a, FlDotPainter b, double t) => b;

  @override
  List<Object?> get props => [hasCurrent, attacks, selected];
}

/// µA labels, outside the scrolling part so they are always visible.
class _YAxis extends StatelessWidget {
  const _YAxis({
    required this.top,
    required this.step,
    required this.plotTop,
    required this.plotHeight,
    required this.showValues,
  });

  final double top;
  final double step;
  final double plotTop;
  final double plotHeight;
  final bool showValues;

  @override
  Widget build(BuildContext context) {
    const style = TextStyle(color: Colors.white70, fontSize: 10.5, height: 1.2);
    const lineHeight = 14.0;
    return SizedBox(
      width: 40,
      child: Stack(
        children: [
          for (var i = 0; i <= (showValues ? (top / step).round() : 0); i++)
            Positioned(
              left: 0,
              right: 6,
              height: lineHeight,
              top: plotTop + plotHeight * (1 - i * step / top) - lineHeight / 2,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerRight,
                child: Text(formatStimulationCurrent(i * step), style: style),
              ),
            ),
          const Positioned(
            left: 0,
            right: 6,
            bottom: 8,
            height: lineHeight,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerRight,
              child: Text(stimulationCurrentUnit, style: style),
            ),
          ),
        ],
      ),
    );
  }
}

/// Centered on [x] and above or below [y], moved inside the visible part.
class _TooltipPosition extends SingleChildLayoutDelegate {
  const _TooltipPosition({required this.x, required this.y, required this.below});
  final double x;
  final double y;
  final bool below;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) => constraints.loosen();

  @override
  Offset getPositionForChild(Size size, Size child) => Offset(
        (x - child.width / 2).clamp(0.0, math.max(0.0, size.width - child.width)),
        (below ? y : y - child.height).clamp(0.0, math.max(0.0, size.height - child.height)),
      );

  @override
  bool shouldRelayout(_TooltipPosition old) => old.x != x || old.y != y || old.below != below;
}

class _Tooltip extends StatelessWidget {
  const _Tooltip({required this.day});
  final CurrentDay day;

  @override
  Widget build(BuildContext context) {
    const text = TextStyle(color: Colors.white, fontSize: 12, height: 1.3);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: const Color(0xFF1E2A4A),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.white24),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(CurrentVsAttacksChart.dateText(day.day), style: text.copyWith(fontWeight: FontWeight.w700)),
          Text(CurrentVsAttacksChart.currentText(day), style: text),
          if (day.attacks.isEmpty)
            const Text('No attacks', style: text)
          else
            for (final t in day.attacks.toSet())
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _Marker(attacks: [t]),
                  const SizedBox(width: 6),
                  Flexible(child: Text('${t.label}: ${day.countOf(t)}', style: text)),
                ],
              ),
        ],
      ),
    );
  }
}

/// A small copy of a chart point.
class _Marker extends StatelessWidget {
  const _Marker({this.hasCurrent = false, this.attacks = const []});
  final bool hasCurrent;
  final List<AttackType> attacks;

  @override
  Widget build(BuildContext context) => SizedBox.square(
        dimension: attacks.length > 1 ? 22 : 13,
        child: FittedBox(
          child: CustomPaint(
            size: Size.square(attacks.isEmpty ? 13 : 22),
            painter: _MarkerPainter(CurrentDayPainter(hasCurrent: hasCurrent, attacks: attacks)),
          ),
        ),
      );
}

class _MarkerPainter extends CustomPainter {
  const _MarkerPainter(this.point);
  final CurrentDayPainter point;

  @override
  void paint(Canvas canvas, Size size) => point.paintAt(canvas, size.center(Offset.zero));

  @override
  bool shouldRepaint(_MarkerPainter old) => old.point != point;
}

class _Legend extends StatelessWidget {
  const _Legend({required this.types});
  final List<AttackType> types;

  @override
  Widget build(BuildContext context) {
    Widget item(Widget marker, String label) => Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            marker,
            const SizedBox(width: 6),
            Flexible(child: Text(label, style: const TextStyle(color: Colors.white70, fontSize: 11.5))),
          ],
        );
    return Wrap(
      spacing: 14,
      runSpacing: 5,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        item(const _Marker(hasCurrent: true), 'Session, no attacks'),
        if (types.length > 1)
          item(_Marker(attacks: types), 'Attacks: one part each (at 0: no current)'),
        for (final t in types) item(_Marker(attacks: [t]), t.label),
        item(const _Marker(), 'No session, no attacks'),
        item(
          Row(mainAxisSize: MainAxisSize.min, children: [
            for (var i = 0; i < 3; i++)
              Container(width: 4, height: 1.5, margin: const EdgeInsets.only(right: 3), color: CurrentVsAttacksChart.currentColor),
          ]),
          'Days without a current',
        ),
      ],
    );
  }
}
