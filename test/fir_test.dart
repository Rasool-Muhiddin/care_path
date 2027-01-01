import 'dart:convert';
import 'dart:io';

import 'package:axon/core/attacks/fir.dart';
import 'package:axon/core/widgets/fir_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// cases/test_fir.py checks the backend against the same file.
void main() {
  final shared = jsonDecode(File('cases/testdata/fir.json').readAsStringSync()) as Map<String, dynamic>;
  DateTime day(Object? s) => DateTime.parse('${s}T00:00:00Z');

  for (final c in (shared['cases'] as List).cast<Map<String, dynamic>>()) {
    test('shared: ${c['name']}', () {
      final fir = MonthFir.of(
        before: c['before'] as int?,
        attackDays: [for (final [d, n as int] in (c['attacks'] as List).cast<List>()) ...List.filled(n, day(d))],
        month: day(c['month']),
        firstDay: day(c['first']),
        lastDay: day(c['last']),
        ongoing: c['ongoing'] as bool,
      );
      final expected = c['expected'] as Map<String, dynamic>?;
      expect(
        fir == null
            ? null
            : {
                'attacks': fir.attacks, 'days': fir.days, 'partial': fir.partial, 'so_far': fir.soFar,
                'after': fir.after, 'value': fir.value,
              },
        expected,
      );
    });
  }

  Future<void> show(WidgetTester tester, MonthFir? fir) => tester.pumpWidget(MaterialApp(
        home: Scaffold(body: Center(child: SizedBox(width: 320, child: FirPanel(fir)))),
      ));

  testWidgets('the value, and what it comes from after a tap', (tester) async {
    await show(tester, const MonthFir(before: 8, attacks: 3, days: 31, partial: false, soFar: false));
    expect(find.text('62.5%'), findsOneWidget);
    expect(find.textContaining('so far'), findsNothing);
    expect(find.text('Before treatment: 8 attacks / month'), findsNothing);
    await tester.tap(find.byType(FirPanel));
    await tester.pump();
    for (final line in [
      'Before treatment: 8 attacks / month', 'This month: 3', 'FIR = (before − this month) ÷ before × 100',
      '(8 − 3) ÷ 8 × 100 = 62.5%',
    ]) {
      expect(find.text(line), findsOneWidget, reason: line);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('negative in a warning color; a partial month says so', (tester) async {
    await show(tester, const MonthFir(before: 10, attacks: 4, days: 10, partial: true, soFar: true));
    expect(tester.widget<Text>(find.text('−20.0%')).style!.color, FirPanel.warningColor);
    expect(find.text('so far'), findsOneWidget);
    await tester.tap(find.byType(FirPanel));
    await tester.pump();
    expect(find.text('This month so far: 4 in 10 days = 12 per 30 days'), findsOneWidget);
  });

  testWidgets('no percentage before 7 days of the month', (tester) async {
    await show(tester, const MonthFir(before: 10, attacks: 1, days: 6, partial: true, soFar: true));
    expect(find.text('—'), findsOneWidget);
    expect(find.textContaining('Not enough data yet'), findsOneWidget);
    expect(find.textContaining('%'), findsNothing);
  });

  testWidgets('without a count before treatment, and outside the treatment', (tester) async {
    for (final before in [null, 0]) {
      await show(tester, MonthFir(before: before, attacks: 1, days: 31, partial: false, soFar: false));
      expect(find.text('—'), findsOneWidget);
      expect(find.text('Before-treatment attack count not set'), findsOneWidget);
    }
    await show(tester, null);
    expect(find.text('—'), findsOneWidget);
    expect(find.text('This month is outside the treatment period'), findsOneWidget);
  });
}
