import 'package:axon/core/attacks/severity_color.dart';
import 'package:axon/features/doctor/models/seizure_type.dart';
import 'package:axon/features/doctor/widgets/seizure_type_field.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const tc = SeizureType.generalizedTc, absence = SeizureType.typicalAbsence, focal = SeizureType.focalPreserved;

  final descriptions = <SeizureType, String>{};
  setUp(descriptions.clear);

  Future<Map<SeizureType, SeverityColor?> Function()> pump(
      WidgetTester tester, Map<SeizureType, SeverityColor?> initial) async {
    tester.view.physicalSize = const Size(360, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var types = initial;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: StatefulBuilder(
          builder: (_, setState) => SingleChildScrollView(
            child: SeizureTypeField(
              selected: types,
              onChanged: (v) => setState(() => types = v),
              descriptions: descriptions,
              onDescriptionChanged: (type, text) => descriptions[type] = text,
            ),
          ),
        ),
      ),
    ));
    return () => types;
  }

  Finder dot(SeizureType t, SeverityColor c) => find.byKey(ValueKey((t, c)));

  testWidgets('a used color is disabled; the chosen one can be freed and given to another type', (tester) async {
    final types = await pump(tester, {tc: SeverityColor.red, absence: null});
    expect(find.byIcon(Icons.arrow_upward), findsNothing);
    expect(seizureTypesError(types()), 'Choose a color for every seizure type.');
    expect(seizureTypesError(const {}), 'Select at least one seizure type.');
    expect(find.text('Choose a color'), findsOneWidget);
    Finder usedIn(SeizureType t, SeverityColor c) =>
        find.descendant(of: dot(t, c), matching: find.byIcon(Icons.close_rounded));
    expect(usedIn(absence, SeverityColor.red), findsOneWidget);
    expect(find.byIcon(Icons.close_rounded), findsOneWidget);

    await tester.tap(dot(absence, SeverityColor.red)); // used: nothing happens
    await tester.pump();
    expect(types(), {tc: SeverityColor.red, absence: null});

    await tester.tap(dot(absence, SeverityColor.green));
    await tester.pump();
    expect(types(), {tc: SeverityColor.red, absence: SeverityColor.green});
    expect(seizureTypesError(types()), isNull);
    expect(find.text('Choose a color'), findsNothing);
    expect(usedIn(tc, SeverityColor.green), findsOneWidget);

    await tester.tap(dot(tc, SeverityColor.red)); // free it again
    await tester.pump();
    expect(types(), {tc: null, absence: SeverityColor.green});
    await tester.tap(dot(absence, SeverityColor.red));
    await tester.pump();
    expect(types(), {tc: null, absence: SeverityColor.red});
    expect(types().keys, [tc, absence]); // the rows stay in place
  });

  testWidgets('four colors, most severe first; no black', (tester) async {
    await pump(tester, {tc: null});
    expect(SeverityColor.values.map((c) => c.label), ['Red', 'Yellow', 'Blue', 'Green']);
    for (final c in SeverityColor.values) {
      expect(dot(tc, c), findsOneWidget);
    }
    expect(find.byTooltip('Black'), findsNothing);
    expect(find.textContaining('red = most severe, green = least severe'), findsOneWidget);
  });

  testWidgets('a description per type: follows the text direction, limited like on the server', (tester) async {
    descriptions[absence] = 'شرود لثوانٍ';
    await pump(tester, {tc: SeverityColor.red, absence: SeverityColor.green});
    Finder field(SeizureType t) =>
        find.descendant(of: find.byKey(ValueKey((t, 'description'))), matching: find.byType(TextField));
    TextField widget(SeizureType t) => tester.widget<TextField>(field(t));
    expect(widget(absence).controller!.text, 'شرود لثوانٍ');
    expect((widget(absence).textDirection, widget(tc).textDirection), (TextDirection.rtl, TextDirection.ltr));

    await tester.enterText(field(tc), 'رجفة قوية\nفي الذراعين.');
    await tester.pump();
    expect(widget(tc).textDirection, TextDirection.rtl);
    expect(descriptions[tc], 'رجفة قوية\nفي الذراعين.');

    // An Arabic letter with a vowel mark is two characters on the server
    await tester.enterText(field(tc), 'نَ' * 150);
    await tester.pump();
    expect(descriptions[tc]!.runes.length, 200);
    expect(find.text('200 / 200'), findsOneWidget);
  });

  testWidgets('selecting types keeps the colors, new ones have none yet, at most four', (tester) async {
    final types = await pump(tester, {tc: SeverityColor.yellow, focal: SeverityColor.green});
    await tester.tap(find.text('Change types'));
    await tester.pumpAndSettle();
    expect(find.text('2 of 4'), findsOneWidget);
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
    expect(find.text('4 of 4'), findsOneWidget);
    await tick(SeizureType.focalToBilateralTc); // a fifth: disabled
    expect(find.text('4 of 4'), findsOneWidget);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(types(), {
      tc: SeverityColor.yellow,
      focal: SeverityColor.green,
      SeizureType.myoclonicTc: null,
      SeizureType.focalImpaired: null,
    });
  });
}
