import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/time/baghdad_time.dart';
import '../models/pnp_details.dart';
import 'toggle_chip.dart';

/// "−5", "+1", "0", "—"
String changeLabel(int? change) => change == null
    ? '—'
    : change < 0
        ? '−${-change}'
        : change > 0
            ? '+$change'
            : '0';

/// Lower is better
Color changeColor(int? change) => change == null || change == 0
    ? Colors.white70
    : change < 0
        ? AppAccent.patient
        : AppAccent.unlinked;

/// The severity of each symptom before treatment and after every session, one
/// line per symptom, shown and hidden with the chips above. Tapping a session
/// lists its numbers below. The line goes past a session without a check-in.
class SymptomProgressChart extends StatefulWidget {
  const SymptomProgressChart({super.key, required this.history});
  final SymptomHistory history;

  /// One per symptom, whatever is shown. Checked for color blindness and
  /// contrast on [surface]; "Others" is grey.
  static const colors = {
    PnpSymptom.burning: Color(0xFF338CED),
    PnpSymptom.tingling: Color(0xFFE76624),
    PnpSymptom.numbness: Color(0xFF00A888),
    PnpSymptom.reducedSensation: Color(0xFFD28E05),
    PnpSymptom.pain: Color(0xFFE24D8B),
    PnpSymptom.muscleWeakness: Color(0xFF0AAC23),
    PnpSymptom.poorBalance: Color(0xFF9887EF),
    PnpSymptom.ulcers: Color(0xFFEB6263),
    PnpSymptom.other: Color(0xFFC9CED6),
  };
  static const surface = Color(0xFF111C3B);

  /// More lines than this at once cannot be told apart on a phone
  static const initiallyShown = 5;

  @override
  State<SymptomProgressChart> createState() => _SymptomProgressChartState();
}

class _SymptomProgressChartState extends State<SymptomProgressChart> {
  static const _axisWidth = 24.0;
  static const _pointWidth = 44.0;
  static const _height = 230.0;
  static const _sessionLabels = 26.0;
  static const _maxY = maxSeverity + 0.5;

  late final Set<PnpSymptom> _hidden = {..._bySeverity.skip(SymptomProgressChart.initiallyShown)};

  static const _label = TextStyle(color: Colors.white70, fontSize: 11);

  /// 0 = before treatment
  int? _selected;

  List<PnpSymptom> get _bySeverity => [...widget.history.symptoms]
    ..sort((a, b) => (widget.history.before(b) ?? 0).compareTo(widget.history.before(a) ?? 0));

  Map<PnpSymptom, int> _values(int x) => x == 0 ? widget.history.details.symptoms : widget.history.points[x - 1].ratings;

  @override
  Widget build(BuildContext context) {
    final h = widget.history;
    final shown = [for (final s in h.symptoms) if (!_hidden.contains(s)) s];
    final last = h.points.length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final s in h.symptoms)
              ToggleChip(
                label: h.details.symptomLabel(s),
                dot: SymptomProgressChart.colors[s],
                selected: !_hidden.contains(s),
                onTap: () => setState(() => _hidden.contains(s) ? _hidden.remove(s) : _hidden.add(s)),
              ),
          ],
        ),
        const SizedBox(height: 10),
        Container(
          padding: const EdgeInsets.fromLTRB(4, 14, 8, 8),
          decoration: BoxDecoration(color: SymptomProgressChart.surface, borderRadius: BorderRadius.circular(12)),
          // The axis stays in view while a long course scrolls
          child: Row(
            children: [
              SizedBox(
                width: _axisWidth,
                height: _height,
                child: Stack(
                  children: [
                    for (var v = 0; v <= maxSeverity; v += 2)
                      Positioned(
                        top: (_height - _sessionLabels) * (1 - v / _maxY) - 8,
                        left: 0,
                        right: 6,
                        height: 16,
                        child: Text('$v', textAlign: TextAlign.right, style: _label, textScaler: TextScaler.noScaling),
                      ),
                  ],
                ),
              ),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, constraints) => SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    reverse: true, // the latest session first
                    child: SizedBox(
                      width: math.max(constraints.maxWidth, (last + 1) * _pointWidth),
                      height: _height,
                      child: _chart(shown, last),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        if (_selected case final x? when x <= last)
          _details(x, shown)
        else
          const Text(
            'Severity from 1 (mild) to 10 (worst). Tap a symptom to show or hide it, or a session for its numbers.',
            style: TextStyle(color: Colors.white60, fontSize: 12),
          ),
      ],
    );
  }

  Widget _chart(List<PnpSymptom> shown, int last) {
    return LineChart(
      LineChartData(
        minX: -0.5,
        maxX: last + 0.5,
        minY: 0,
        maxY: _maxY,
        borderData: FlBorderData(show: false),
        gridData: FlGridData(
          drawVerticalLine: false,
          horizontalInterval: 2,
          getDrawingHorizontalLine: (_) => const FlLine(color: Colors.white12, strokeWidth: 1),
        ),
        titlesData: FlTitlesData(
          topTitles: const AxisTitles(),
          rightTitles: const AxisTitles(),
          leftTitles: const AxisTitles(),
          bottomTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: _sessionLabels,
              interval: 1,
              getTitlesWidget: (v, _) => v != v.roundToDouble() || v < 0 || v > last
                  ? const SizedBox.shrink()
                  : Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(v == 0 ? 'Before' : '${v.toInt()}',
                          maxLines: 1, softWrap: false, style: _label, textScaler: TextScaler.noScaling),
                    ),
            ),
          ),
        ),
        extraLinesData: ExtraLinesData(verticalLines: [
          if (_selected != null) VerticalLine(x: _selected!.toDouble(), color: Colors.white38, strokeWidth: 1),
        ]),
        lineTouchData: LineTouchData(
          handleBuiltInTouches: false,
          touchSpotThreshold: _pointWidth / 2,
          touchCallback: (event, response) {
            final x = response?.lineBarSpots?.firstOrNull?.x.toInt();
            if (event is FlTapUpEvent) setState(() => _selected = x == _selected ? null : x);
          },
        ),
        lineBarsData: [
          for (final s in shown)
            LineChartBarData(
              color: SymptomProgressChart.colors[s],
              barWidth: 2,
              spots: [
                for (var x = 0; x <= last; x++)
                  if (_values(x)[s] case final v?) FlSpot(x.toDouble(), v.toDouble()),
              ],
              dotData: FlDotData(
                getDotPainter: (_, __, ___, ____) => FlDotCirclePainter(
                  radius: 4,
                  color: SymptomProgressChart.colors[s]!,
                  strokeWidth: 2,
                  strokeColor: SymptomProgressChart.surface,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _details(int x, List<PnpSymptom> shown) {
    final values = _values(x);
    const text = TextStyle(color: Colors.white, fontSize: 13);
    final session = x == 0 ? null : widget.history.points[x - 1].session;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(color: SymptomProgressChart.surface, borderRadius: BorderRadius.circular(10)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            session == null ? 'Before treatment' : 'Session $x · ${dayLabel(baghdadDayOf(session.sessionDate))}',
            style: text.copyWith(fontWeight: FontWeight.w700),
          ),
          if (values.isEmpty) const Text('The patient skipped the check-in.', style: text),
          for (final s in shown)
            if (values[s] case final v?)
              Padding(
                padding: const EdgeInsets.only(top: 5),
                child: Row(
                  children: [
                    Container(
                      width: 10,
                      height: 10,
                      decoration: BoxDecoration(color: SymptomProgressChart.colors[s], shape: BoxShape.circle),
                    ),
                    const SizedBox(width: 8),
                    Expanded(child: Text(widget.history.details.symptomLabel(s), style: text)),
                    Text('$v', style: text.copyWith(fontWeight: FontWeight.w700)),
                  ],
                ),
              ),
        ],
      ),
    );
  }
}

/// "Before → Latest" with the change per symptom.
class BeforeLatestTable extends StatelessWidget {
  const BeforeLatestTable({super.key, required this.history});
  final SymptomHistory history;

  @override
  Widget build(BuildContext context) {
    const head = TextStyle(color: Colors.white60, fontSize: 12);
    const cell = TextStyle(color: Colors.white, fontSize: 13.5);
    Widget pad(Widget child) => Padding(padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 3), child: child);
    Widget number(String text, TextStyle style) => pad(Text(text, textAlign: TextAlign.center, style: style));

    return Table(
      defaultVerticalAlignment: TableCellVerticalAlignment.middle,
      columnWidths: const {0: FlexColumnWidth(2.1), 1: FlexColumnWidth(), 2: FlexColumnWidth(), 3: FlexColumnWidth(1.25)},
      border: const TableBorder(horizontalInside: BorderSide(color: Colors.white12)),
      children: [
        TableRow(children: [
          pad(const Text('Symptom', style: head)),
          number('Before', head),
          number('Latest', head),
          number('Change', head),
        ]),
        for (final s in history.symptoms)
          TableRow(children: [
            pad(Text(history.details.symptomLabel(s), style: cell)),
            number('${history.before(s) ?? '—'}', cell),
            number('${history.latest(s) ?? '—'}', cell),
            number(
              changeLabel(history.change(s)),
              cell.copyWith(color: changeColor(history.change(s)), fontWeight: FontWeight.w700),
            ),
          ]),
      ],
    );
  }
}
