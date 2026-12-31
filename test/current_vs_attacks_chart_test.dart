import 'package:axon/core/attacks/attack_models.dart';
import 'package:axon/core/attacks/attack_type.dart';
import 'package:axon/core/attacks/current_stats.dart';
import 'package:axon/core/widgets/current_vs_attacks_chart.dart';
import 'package:axon/features/doctor/models/seizure_type.dart';
import 'package:axon/features/patient/models/session_model.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/seizure_colors.dart';

final _end = DateTime.utc(2026, 4, 1); // days 2..31 March
DateTime _march(int day, [int hour = 9]) => DateTime.utc(2026, 3, day, hour);

SessionModel _session(int day, double? current) => SessionModel(
      id: day,
      caseId: 1,
      performedByName: '',
      sessionDate: _march(day),
      deviceParameters: const {},
      doctorNotes: '',
      stimulationCurrent: current,
      createdAt: _march(day),
    );

AttackEventModel _attack(int day, [SeizureType? type]) => AttackEventModel(
      id: 1,
      caseId: 1,
      occurredAt: _march(day),
      timeIsApproximate: false,
      durationSeconds: 60,
      tookMedication: false,
      seizureType: type?.apiValue,
      createdAt: _march(day),
    );

DailyCurrentSeries _series(List<SessionModel> sessions, [List<AttackEventModel> attacks = const []]) =>
    DailyCurrentSeries.of(sessions: sessions, attacks: attacks, types: _types, treatmentStart: DateTime.utc(2025), end: _end);

Widget _host(DailyCurrentSeries series, {double width = 304}) => MaterialApp(
      home: Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(width: width, child: CurrentVsAttacksChart(series: series, legend: _types.legendFor(const []))), // 304: 360 px minus paddings
        ),
      ),
    );

LineChartData _data(WidgetTester t) => t.widget<LineChart>(find.byType(LineChart)).data;
List<LineChartBarData> _lines(WidgetTester t) => _data(t).lineBarsData.where((b) => !b.dotData.show).toList();
LineChartBarData _points(WidgetTester t) => _data(t).lineBarsData.singleWhere((b) => b.dotData.show);
CurrentDayPainter _point(WidgetTester t, int marchDay) {
  final bar = _points(t);
  return bar.dotData.getDotPainter(bar.spots[marchDay - 2], 0, bar, marchDay - 2) as CurrentDayPainter;
}

final _types = AttackTypes.colored(inColorOrder(const [SeizureType.generalizedTc, SeizureType.typicalAbsence]));
final _all = [..._types.assigned, _types.unclassified];

void main() {
  test('session points and the line look like no attack type', () {
    final hsl = HSLColor.fromColor(CurrentVsAttacksChart.currentColor);
    expect(hsl.saturation, lessThan(0.3)); // neutral, unlike the ranks
    final grey = HSLColor.fromColor(_types.unclassified.color);
    expect(hsl.lightness - grey.lightness, greaterThan(0.2));
  });

  final series = _series(
    [_session(24, 1000), _session(25, 1100), _session(28, 1300), _session(29, 1400), _session(30, null)],
    [
      _attack(25), _attack(25, SeizureType.typicalAbsence), _attack(25, SeizureType.generalizedTc), //
      _attack(26, SeizureType.typicalAbsence),
    ],
  );

  testWidgets('one point per day: at the current, or at 0 without one', (t) async {
    await t.pumpWidget(_host(series));
    final spots = _points(t).spots;
    expect(spots, hasLength(30));
    double y(int day) => spots[day - 2].y;
    expect([y(24), y(25), y(26), y(27), y(28), y(30)], [1000, 1100, 0, 0, 1300, 0]);
    expect(_data(t).minY, 0);

    expect(_point(t, 24).hasCurrent, isTrue);
    expect(_point(t, 24).attacks, isEmpty);
    expect(_point(t, 25).attacks, _all);
    expect(_point(t, 26).hasCurrent, isFalse);
    expect(_point(t, 26).attacks, [_types.assigned[1]]);
    expect(_point(t, 27).hasCurrent, isFalse);
    expect(_point(t, 27).attacks, isEmpty);
    // One axis, no bars
    expect(_data(t).lineBarsData.any((b) => b.belowBarData.show), isFalse);
    expect(_data(t).titlesData.rightTitles.sideTitles.showTitles, isFalse);
  });

  testWidgets('the line skips days without a current (dashed) and never drops to 0', (t) async {
    await t.pumpWidget(_host(series));
    final lines = _lines(t);
    expect([for (final l in lines) [for (final s in l.spots) s.y]], [
      [1000, 1100],
      [1100, 1300],
      [1300, 1400],
    ]);
    expect([for (final l in lines) l.dashArray != null], [false, true, false]);
  });

  test('line runs: single days, gaps at the edges', () {
    List<(List<int>, bool)> runs(List<double?> values) => [
          for (final r in CurrentVsAttacksChart.lineRuns([
            for (final v in values) CurrentDay(day: _end, hasSession: v != null, current: v, attacks: const []),
          ]))
            (r.days, r.dashed),
        ];
    String text(List<double?> values) => runs(values).toString();
    expect(text([null, 1, null]), '[]');
    expect(text([1, null, 1, null, null, 1]), '[([0, 2], true), ([2, 5], true)]');
    expect(text([null, 1, 1, 1, null, 1, 1]), '[([1, 2, 3], false), ([3, 5], true), ([5, 6], false)]');
  });

  testWidgets('phone: about 8 days visible, opens on the latest, scrolls back to day 1', (t) async {
    await t.pumpWidget(_host(series));
    final viewport = t.getRect(find.byType(SingleChildScrollView));
    final dayWidth = t.getSize(find.byType(LineChart)).width / 30;
    expect(viewport.width / dayWidth, inInclusiveRange(7, 10));
    bool visible(String day) {
      final r = t.getRect(find.text(day));
      return r.left >= viewport.left - 1 && r.right <= viewport.right + 1;
    }

    expect((visible('31'), visible('2\nMar')), (true, false));
    await t.drag(find.byType(SingleChildScrollView), const Offset(2000, 0));
    await t.pumpAndSettle();
    expect((visible('31'), visible('2\nMar')), (false, true));
  });

  testWidgets('a wide screen shows all 30 days without scrolling', (t) async {
    t.view.physicalSize = const Size(1600, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(_host(series, width: 1500));
    expect(t.getSize(find.byType(LineChart)).width,
        closeTo(t.getSize(find.byType(SingleChildScrollView)).width, 0.01));
  });

  testWidgets('tapping a day shows its date, current and attacks by type', (t) async {
    await t.pumpWidget(_host(series));
    final plot = t.getRect(find.byType(LineChart));
    Future<void> tapDay(int day) async {
      await t.tapAt(Offset(plot.left + (day - 2 + 0.5) * plot.width / 30, plot.center.dy));
      await t.pump();
    }

    final viewport = t.getRect(find.byType(SingleChildScrollView));
    await tapDay(25);
    expect(find.text('25 Mar 2026'), findsOneWidget);
    expect(find.text('Current: 1100 \u00B5A'), findsOneWidget);
    for (final type in _all) {
      expect(find.text('${type.label}: 1'), findsOneWidget);
      expect(find.text(type.label), findsOneWidget); // legend
    }
    // Near the edge, still fully visible
    final tooltip = t.getRect(find.ancestor(of: find.text('25 Mar 2026'), matching: find.byType(Container)).first);
    expect(tooltip.left >= viewport.left && tooltip.right <= viewport.right, isTrue);

    await tapDay(26);
    expect(find.text('No session'), findsOneWidget);
    expect(find.text('Typical absence seizure: 1'), findsOneWidget);
    expect(find.text('Unclassified: 1'), findsNothing);
    await tapDay(27);
    expect(find.text('No attacks'), findsOneWidget);
    await tapDay(30);
    expect(find.text('Session, current not recorded'), findsOneWidget);
    await tapDay(30); // again: closes
    expect(find.text('30 Mar 2026'), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets('a period with another end goes back to its latest day', (t) async {
    await t.pumpWidget(_host(series));
    await t.drag(find.byType(SingleChildScrollView), const Offset(2000, 0));
    await t.pumpAndSettle();
    final earlier = DailyCurrentSeries.of(
        sessions: const [], attacks: const [], types: _types, treatmentStart: DateTime.utc(2025), end: _march(20, 0));
    await t.pumpWidget(_host(earlier));
    await t.pumpAndSettle();
    expect(t.getRect(find.text('19').last).right, lessThanOrEqualTo(t.getRect(find.byType(SingleChildScrollView)).right));
    expect(find.text('No stimulation current recorded in these days.'), findsOneWidget);
  });

  test('Y axis: starts at 0, round steps, room above the highest current', () {
    expect(CurrentVsAttacksChart.currentAxis(2100), (top: 2500, step: 500));
    expect(CurrentVsAttacksChart.currentAxis(null), (top: 1, step: 1));
    for (final v in [0.01, 0.75, 1.0, 9.99, 100.0, 999.0, 1000.0, 12345.67, 99999999.0]) {
      final a = CurrentVsAttacksChart.currentAxis(v);
      expect(a.top >= v * 1.07 && a.top / a.step <= 5.0001, isTrue, reason: '$v -> $a');
    }
  });

  testWidgets('pie: one segment per attack in its color, white separators', (t) async {
    // Three attacks: segments of 120° from the top, clockwise
    final painter = CurrentDayPainter(hasCurrent: true, attacks: _all);
    void paint(Canvas canvas) => painter.paintAt(canvas, const Offset(20, 20));
    expect(
      paint,
      paints
        ..circle(radius: CurrentVsAttacksChart.pieRadius + 1.5, color: Colors.white)
        ..arc(color: SeverityColor.red.color)
        ..arc(color: SeverityColor.yellow.color)
        ..arc(color: _types.unclassified.color)
        ..line(color: Colors.white)
        ..line(color: Colors.white)
        ..line(color: Colors.white),
    );
  });
}
