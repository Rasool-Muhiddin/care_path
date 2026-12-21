import 'package:axon/features/patient/screens/stimulation_current_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/layout_audit.dart';

/// Holds what the dialog resolved to; [closed] tells null (cancel) from "still open".
class _Result {
  bool closed = false;
  String? value;
}

Widget _app(_Result result) => Builder(
      builder: (context) => Scaffold(
        body: TextButton(
          onPressed: () async {
            result.value = await showStimulationCurrentDialog(context);
            result.closed = true;
          },
          child: const Text('open'),
        ),
      ),
    );

void main() {
  final warning = find.textContaining('القيمة المدخلة صغيرة جداً');

  Future<_Result> open(WidgetTester tester) async {
    final result = _Result();
    await tester.pumpWidget(MaterialApp(
      home: _app(result),
      builder: (_, child) => Directionality(textDirection: TextDirection.rtl, child: child!),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    return result;
  }

  Future<void> submit(WidgetTester tester, String text) async {
    await tester.enterText(find.byType(TextField), text);
    await tester.pump();
    await tester.tap(find.text('إنهاء الجلسة'));
    await tester.pumpAndSettle();
  }

  testWidgets('hint is 2100, with no decimal example', (tester) async {
    await open(tester);
    expect(find.text('مثال: 2100'), findsOneWidget);
    expect(find.textContaining('1.5'), findsNothing);
  });

  testWidgets('100 and above saves without a question', (tester) async {
    for (final (typed, saved) in [('100', '100'), ('٢١٠٠', '2100'), ('12345.67', '12345.67')]) {
      final result = await open(tester);
      await submit(tester, typed);
      expect(warning, findsNothing, reason: typed);
      expect(result.value, saved);
    }
  });

  testWidgets('below 100: "تعديل" returns to the field with the value kept', (tester) async {
    final result = await open(tester);
    await submit(tester, '3,1');
    expect(warning, findsOneWidget);
    expect(find.text('3.1 µA'), findsOneWidget);
    expect(result.closed, isFalse);

    await tester.tap(find.text('تعديل'));
    await tester.pumpAndSettle();
    expect(warning, findsNothing);
    expect(result.closed, isFalse);
    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.controller!.text, '3.1');
    expect(field.focusNode!.hasFocus, isTrue);

    await submit(tester, '3100');
    expect(warning, findsNothing);
    expect(result.value, '3100');
  });

  testWidgets('below 100: "نعم، صحيحة" saves the value anyway', (tester) async {
    final result = await open(tester);
    await submit(tester, '99.99');
    expect(warning, findsOneWidget);
    await tester.tap(find.text('نعم، صحيحة'));
    await tester.pumpAndSettle();
    expect(result.closed, isTrue);
    expect(result.value, '99.99');
  });

  testWidgets('keyboard "done" goes through the same check', (tester) async {
    final result = await open(tester);
    await tester.enterText(find.byType(TextField), '2.2');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(warning, findsOneWidget);
    expect(result.closed, isFalse);
  });

  testWidgets('both dialogs fit a 360 px phone with large text', (tester) async {
    await loadAuditFonts();
    if (!arabicFontAvailable) {
      markTestSkipped('No Arabic-capable font found');
      return;
    }
    final problems = await auditScreen(tester, _app(_Result()), height: 640, interact: (t) async {
      await t.tap(find.text('open'));
      await t.pumpAndSettle();
      await submit(t, '3.1');
      expect(warning, findsOneWidget);
    });
    expect(problems, isEmpty);
  });
}
