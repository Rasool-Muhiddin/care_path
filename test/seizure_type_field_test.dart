import 'package:axon/core/widgets/attack_type_badge.dart';
import 'package:axon/features/doctor/models/seizure_type.dart';
import 'package:axon/features/doctor/widgets/seizure_type_field.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const tc = SeizureType.generalizedTc, absence = SeizureType.typicalAbsence, focal = SeizureType.focalPreserved;

  Future<List<SeizureType> Function()> pump(WidgetTester tester, List<SeizureType> initial) async {
    tester.view.physicalSize = const Size(360, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var types = initial;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: StatefulBuilder(
          builder: (_, setState) => SingleChildScrollView(
            child: SeizureTypeField(selected: types, onChanged: (v) => setState(() => types = v)),
          ),
        ),
      ),
    ));
    return () => types;
  }

  List<String> ranks(WidgetTester tester) =>
      [for (final r in tester.widgetList<AttackTypeRow>(find.byType(AttackTypeRow))) '${r.type.rankText} ${r.type.label}'];

  testWidgets('the arrows change the order, numbers and colors follow', (tester) async {
    final types = await pump(tester, [focal, tc, absence]);
    final up = find.byTooltip('More severe'), down = find.byTooltip('Less severe');
    await tester.tap(up.at(1));
    await tester.pump();
    expect(types(), [tc, focal, absence]);
    expect(ranks(tester), ['1 ${tc.label}', '2 ${focal.label}', '3 ${absence.label}']);
    await tester.tap(down.at(1));
    await tester.pump();
    expect(types(), [tc, absence, focal]);
    // The ends cannot be moved further
    await tester.tap(up.first);
    await tester.tap(down.last);
    await tester.pump();
    expect(types(), [tc, absence, focal]);
  });

  testWidgets('selecting keeps the ranking and adds new types last, at most five', (tester) async {
    final types = await pump(tester, [tc, focal]);
    await tester.tap(find.text('Change types'));
    await tester.pumpAndSettle();
    expect(find.text('2 of 5'), findsOneWidget);
    Future<void> tick(SeizureType t) async {
      final tile = find.widgetWithText(CheckboxListTile, t.label);
      final list = find.descendant(of: find.byType(AlertDialog), matching: find.byType(Scrollable)).first;
      await tester.drag(list, const Offset(0, 2000));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(tile, 60, scrollable: list);
      await tester.pumpAndSettle();
      await tester.tap(tile);
      await tester.pump();
    }

    await tick(SeizureType.myoclonicTc);
    await tick(SeizureType.focalImpaired);
    await tick(SeizureType.absenceToTc);
    expect(find.text('5 of 5'), findsOneWidget);
    await tick(SeizureType.focalToBilateralTc); // a sixth: disabled
    expect(find.text('5 of 5'), findsOneWidget);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(types(), [tc, focal, SeizureType.myoclonicTc, SeizureType.focalImpaired, SeizureType.absenceToTc]);
  });
}
