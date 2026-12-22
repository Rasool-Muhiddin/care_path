import 'package:axon/core/attacks/attack_models.dart';
import 'package:axon/core/attacks/attack_stats.dart';
import 'package:axon/core/attacks/current_stats.dart';
import 'package:axon/core/widgets/current_vs_attacks_chart.dart';
import 'package:axon/features/patient/models/session_model.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

// 09:00 UTC = 12:00 Baghdad, same calendar day
SessionModel _session(DateTime day, double current) => SessionModel(
      id: 1,
      caseId: 1,
      performedByName: '',
      sessionDate: day.add(const Duration(hours: 9)),
      deviceParameters: const {},
      doctorNotes: '',
      stimulationCurrent: current,
      createdAt: day,
    );

AttackEventModel _attack(DateTime day, {bool? milder}) => AttackEventModel(
      id: 1,
      caseId: 1,
      occurredAt: day.add(const Duration(hours: 9)),
      timeIsApproximate: false,
      durationSeconds: 60,
      tookMedication: false,
      isMilder: milder,
      createdAt: day,
    );

/// The chart for [start, end) exactly as the statistics screen builds it.
Widget _chart(
  StatsGranularity g, {
  required DateTime start,
  required DateTime end,
  required List<SessionModel> sessions,
  required List<AttackEventModel> attacks,
}) {
  final analysis = AttackAnalysis(
    caseCreatedAt: start,
    sessions: sessions,
    attacks: attacks,
    confirmations: const [],
    today: end.subtract(const Duration(days: 1)),
  );
  return MaterialApp(
    home: Scaffold(
      body: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: 304, // 360 px phone minus the paddings
          child: CurrentVsAttacksChart(
            series: CurrentSeries.of(sessions, start, end),
            periods: analysis.periods(start, end, CurrentVsAttacksChart.barGranularity(g)),
            granularity: g,
          ),
        ),
      ),
    ),
  );
}

LineChartData _data(WidgetTester t) => t.widget<LineChart>(find.byType(LineChart)).data;

LineChartBarData? _bars(WidgetTester t, Color color) =>
    _data(t).lineBarsData.where((b) => b.belowBarData.show && b.belowBarData.color == color).firstOrNull;

/// Bar heights as real attack numbers, read back from the scaled chart.
List<double> _heights(WidgetTester t, Color color, int axisTop) {
  final d = _data(t);
  final spots = _bars(t, color)?.spots.where((s) => !s.isNull()).toList() ?? [];
  return [
    for (var i = 0; i < spots.length; i += 2) (spots[i].y - d.minY) / (d.maxY - d.minY) * axisTop,
  ];
}

void main() {
  const red = CurrentVsAttacksChart.attackColor;
  const green = CurrentVsAttacksChart.milderColor;

  // Saturday; two whole weeks
  final start = DateTime.utc(2026, 3, 7);
  final end = DateTime.utc(2026, 3, 21);
  Widget twoWeeks() => _chart(
        StatsGranularity.weekly,
        start: start,
        end: end,
        sessions: [
          _session(DateTime.utc(2026, 3, 8), 1000),
          _session(DateTime.utc(2026, 3, 9), 2000),
          _session(DateTime.utc(2026, 3, 16), 2500),
        ],
        attacks: [
          _attack(DateTime.utc(2026, 3, 7)),
          _attack(DateTime.utc(2026, 3, 10), milder: true),
          _attack(DateTime.utc(2026, 3, 13), milder: false),
          _attack(DateTime.utc(2026, 3, 14), milder: true),
        ],
      );

  test('attack axis has whole-number steps, at most 5, and covers the highest bar', () {
    expect(CurrentVsAttacksChart.attackAxis(0), (top: 1, step: 1));
    expect(CurrentVsAttacksChart.attackAxis(3), (top: 3, step: 1));
    expect(CurrentVsAttacksChart.attackAxis(6), (top: 6, step: 2));
    expect(CurrentVsAttacksChart.attackAxis(23), (top: 25, step: 5));
    for (var n = 1; n < 2000; n++) {
      final a = CurrentVsAttacksChart.attackAxis(n);
      expect(a.top >= n && a.top % a.step == 0 && a.top ~/ a.step <= 5, isTrue, reason: '$n -> $a');
    }
  });

  test('bars are weekly for Weekly and monthly for Monthly and Yearly', () {
    expect(StatsGranularity.values.map(CurrentVsAttacksChart.barGranularity),
        [StatsGranularity.weekly, StatsGranularity.monthly, StatsGranularity.monthly]);
  });

  testWidgets('bars are scaled to the right axis, milder attacks inside the same bar', (t) async {
    await t.pumpWidget(twoWeeks());
    expect(_heights(t, red, 3), [closeTo(3, 1e-9), closeTo(1, 1e-9)]);
    expect(_heights(t, green, 3), [closeTo(1, 1e-9), closeTo(1, 1e-9)]);
    // Same place and width; the green part is painted after the red one
    final d = _data(t);
    expect(_bars(t, green)!.spots.first.x, _bars(t, red)!.spots.first.x);
    expect(d.lineBarsData.indexOf(_bars(t, green)!), greaterThan(d.lineBarsData.indexOf(_bars(t, red)!)));
    // Real numbers on the right, µA on the left
    for (final n in ['0', '1', '2', '3']) {
      expect(find.text(n), findsOneWidget);
    }
    expect(d.titlesData.leftTitles.sideTitles.showTitles, isTrue);
    expect(t.takeException(), isNull);
  });

  testWidgets('chips hide a series and the axis nobody uses', (t) async {
    await t.pumpWidget(twoWeeks());
    bool leftAxis() => _data(t).titlesData.leftTitles.sideTitles.showTitles;
    Finder rightAxis() => find.descendant(of: find.byType(RotatedBox), matching: find.text('Attacks'));
    final chips = find.byType(InkWell);
    Future<void> tap(int i) async {
      await t.tap(chips.at(i));
      await t.pumpAndSettle();
    }

    await tap(1); // attacks off: milder only, on its own scale
    expect(_bars(t, red), isNull);
    expect(_heights(t, green, 1), [1, 1]);
    expect(leftAxis(), isTrue);
    expect(rightAxis(), findsOneWidget);

    await tap(2); // milder off too: only the current
    expect(_bars(t, green), isNull);
    expect(rightAxis(), findsNothing);
    expect(leftAxis(), isTrue);

    await tap(0); // nothing left
    expect(find.byType(LineChart), findsNothing);
    expect(find.text('Nothing to show. Select a series above.'), findsOneWidget);

    await tap(1); // only the attacks
    expect(_heights(t, red, 3), [3, 1]);
    expect(leftAxis(), isFalse);
    expect(rightAxis(), findsOneWidget);
  });

  testWidgets('a tap anywhere in a period shows its average current and counts', (t) async {
    await t.pumpWidget(twoWeeks());
    final d = _data(t);
    final touch = d.lineTouchData;
    final hit = d.lineBarsData.last; // one invisible point per day
    expect(hit.spots, hasLength(14));
    List<LineTooltipItem?> tooltip(int day) => touch.touchTooltipData.getTooltipItems([
          for (final (i, b) in d.lineBarsData.indexed) LineBarSpot(b, i, i == d.lineBarsData.length - 1 ? hit.spots[day] : b.spots.first),
        ]);
    final first = tooltip(6);
    expect(first.nonNulls.single.text,
        '2026/03/07 – 03/13\nAverage current: 1500 \u00B5A\nAttacks: 3\nMilder: 1');
    expect(tooltip(7).nonNulls.single.text,
        '2026/03/14 – 03/20\nAverage current: 2500 \u00B5A\nAttacks: 1\nMilder: 1');

    // The real gesture paints it without errors
    final gesture = await t.startGesture(t.getCenter(find.byType(LineChart)));
    await t.pump(const Duration(milliseconds: 100));
    await gesture.up();
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  });

  testWidgets('attacks still show when no current was recorded', (t) async {
    await t.pumpWidget(_chart(
      StatsGranularity.weekly,
      start: start,
      end: end,
      sessions: const [],
      attacks: [_attack(DateTime.utc(2026, 3, 10))],
    ));
    expect(find.text('No stimulation current recorded in this period.'), findsOneWidget);
    expect(_heights(t, red, 1), [1]);
    expect(_data(t).titlesData.leftTitles.sideTitles.showTitles, isFalse);
  });

  testWidgets('years of data: one bar per month, at most 6 date labels, no overflow', (t) async {
    final from = DateTime.utc(2020, 1, 1);
    final to = DateTime.utc(2026, 12, 1);
    final days = [for (var d = from; d.isBefore(to); d = d.add(const Duration(days: 1))) d];
    await t.pumpWidget(_chart(
      StatsGranularity.yearly,
      start: from,
      end: to,
      sessions: [for (final (i, d) in days.indexed) _session(d, 1000.0 + i)],
      attacks: [for (final (i, d) in days.indexed) if (i % 3 == 0) _attack(d, milder: i.isEven)],
    ));
    expect(_bars(t, red)!.spots.where((s) => !s.isNull()).length ~/ 2, 83);
    expect(find.textContaining(RegExp(r'^20\d\d$')).evaluate().length, inInclusiveRange(2, 6));
    expect(t.takeException(), isNull);
  });
}
