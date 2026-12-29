import 'package:axon/core/attacks/attack_models.dart';
import 'package:axon/core/attacks/attack_repository.dart';
import 'package:axon/core/attacks/attack_type.dart';
import 'package:axon/core/network/api_client.dart';
import 'package:axon/core/time/baghdad_time.dart';
import 'package:axon/features/doctor/models/case_model.dart';
import 'package:axon/features/doctor/models/seizure_type.dart';
import 'package:axon/features/patient/screens/attack_color_picker.dart';
import 'package:axon/features/patient/screens/attack_confirmation_prompt.dart';
import 'package:axon/features/patient/screens/log_attack_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeAttackRepository extends AttackRepository {
  _FakeAttackRepository() : super(ApiClient(onSessionExpired: () {}));
  final logged = <NewAttackEventPayload>[];
  int failures = 0;

  @override
  Future<AttackEventModel> logAttack(NewAttackEventPayload payload) async {
    if (failures > 0) {
      failures--;
      throw Exception('offline');
    }
    logged.add(payload);
    return AttackEventModel(
      id: logged.length,
      caseId: payload.caseId,
      occurredAt: payload.occurredAt,
      timeIsApproximate: payload.timeIsApproximate,
      durationSeconds: payload.durationSeconds,
      severity: payload.severity,
      tookMedication: payload.tookMedication,
      createdAt: DateTime.now(),
    );
  }

  @override
  Future<List<AttackEventModel>> fetchAttacks(int caseId) async => const [];
}

CaseModel _case(DiagnosisType diagnosis,
        {DateTime? createdAt, CaseStatus status = CaseStatus.inTreatment,
        Map<SeizureType, SeverityColor> types = const {},
        Map<SeizureType, String> descriptions = const {}}) =>
    CaseModel(
      id: 7,
      patientId: 1,
      patientName: 'p',
      deviceSetupParameters: const {},
      diagnosisType: diagnosis,
      seizureColors: types,
      seizureDescriptions: descriptions,
      status: status,
      initialEvaluation: '',
      treatmentPlan: '',
      createdAt: createdAt ?? DateTime.now().subtract(const Duration(days: 30)),
      updatedAt: DateTime.now(),
    );

AttackLogConfirmationModel _confirmed(DateTime at) =>
    AttackLogConfirmationModel(id: 1, caseId: 7, hadUnlogged: false, confirmedAt: at);

Future<_FakeAttackRepository> _openDialog(WidgetTester tester, CaseModel myCase) async {
  tester.view.physicalSize = const Size(360, 740);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final repo = _FakeAttackRepository();
  await tester.pumpWidget(ProviderScope(
    overrides: [attackRepositoryProvider.overrideWithValue(repo)],
    child: MaterialApp(
      home: Directionality(
        textDirection: TextDirection.rtl,
        child: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => showLogAttackDialog(context, myCase),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    ),
  ));
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  return repo;
}

void main() {
  setUp(() => WidgetController.hitTestWarningShouldBeFatal = true);

  group('shouldAskAttackConfirmation', () {
    // Both fixed: the _case default is relative to the real clock
    final today = DateTime.utc(2026, 10, 14);
    final monthOld = fromBaghdadWallTime(2026, 9, 14, 12);

    test('asks when never confirmed and case is at least a week old', () {
      final c = _case(DiagnosisType.migraine, createdAt: monthOld);
      expect(shouldAskAttackConfirmation(myCase: c, confirmations: const [], today: today),
          isTrue);
    });

    test('does not ask for a new or closed case', () {
      final newCase = _case(DiagnosisType.migraine, createdAt: fromBaghdadWallTime(2026, 10, 10, 12));
      expect(shouldAskAttackConfirmation(myCase: newCase, confirmations: const [], today: today), isFalse);
      final closed = _case(DiagnosisType.migraine, createdAt: monthOld, status: CaseStatus.closed);
      expect(shouldAskAttackConfirmation(myCase: closed, confirmations: const [], today: today), isFalse);
    });

    test('waits 7 days after a confirmation or a local dismissal', () {
      final c = _case(DiagnosisType.migraine, createdAt: monthOld);
      expect(
        shouldAskAttackConfirmation(
            myCase: c, confirmations: [_confirmed(fromBaghdadWallTime(2026, 10, 8, 9))], today: today),
        isFalse,
      );
      expect(
        shouldAskAttackConfirmation(
            myCase: c, confirmations: [_confirmed(fromBaghdadWallTime(2026, 10, 7, 9))], today: today),
        isTrue,
      );
      expect(
        shouldAskAttackConfirmation(
            myCase: c, confirmations: const [], dismissedDay: DateTime.utc(2026, 10, 12), today: today),
        isFalse,
      );
    });
  });

  testWidgets('migraine: approximate time, hours+minutes, severity and medication', (tester) async {
    final repo = await _openDialog(tester, _case(DiagnosisType.migraine));
    expect(find.text('ما شدة النوبة؟ (1 خفيفة – 10 شديدة جداً)'), findsOneWidget);

    await _tapText(tester, 'أمس');
    await _tapText(tester, 'وقت تقريبي');
    await tester.pump();
    await _tapText(tester, 'مساءً');
    await tester.enterText(find.widgetWithText(TextField, 'ساعات'), '3');
    await tester.enterText(find.widgetWithText(TextField, 'دقائق'), '30');
    await _tapText(tester, '7');
    await _tapText(tester, 'نعم');
    await _tapText(tester, 'حفظ');
    await tester.pumpAndSettle();

    expect(repo.logged, hasLength(1));
    final p = repo.logged.single;
    expect(p.durationSeconds, 3 * 3600 + 30 * 60);
    expect(p.severity, 7);
    expect(p.tookMedication, isTrue);
    expect(p.timeIsApproximate, isTrue);
    final yesterday = baghdadToday().subtract(const Duration(days: 1));
    expect(toBaghdad(p.occurredAt), DateTime.utc(yesterday.year, yesterday.month, yesterday.day, 18));
    expect(p.toJson().containsKey('severity'), isTrue);
    // No color step for migraine, and nothing about it (or "milder") is sent
    expect(p.toJson().keys, isNot(anyElement(anyOf('seizure_type', 'is_milder', 'milder_note'))));

    // "log another" resets the form for the next missed attack
    expect(find.text('تسجيل نوبة أخرى'), findsOneWidget);
    await _tapText(tester, 'تسجيل نوبة أخرى');
    await tester.pumpAndSettle();
    expect(find.text('حفظ'), findsOneWidget);
  });

  testWidgets('epilepsy: no severity question, minutes+seconds, severity never sent', (tester) async {
    final repo = await _openDialog(tester, _case(DiagnosisType.epilepsy));
    expect(find.textContaining('ما شدة النوبة'), findsNothing);

    await _tapText(tester, 'أمس');
    await _tapText(tester, 'وقت تقريبي');
    await tester.pump();
    await _tapText(tester, 'صباحاً');
    await tester.pump();
    expect(tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'صباحاً')).selected, isTrue);
    await tester.enterText(find.widgetWithText(TextField, 'دقائق'), '1');
    await tester.enterText(find.widgetWithText(TextField, 'ثوانٍ'), '45');
    await _tapText(tester, 'لا');
    await _tapText(tester, 'حفظ');
    await tester.pumpAndSettle();

    final p = repo.logged.single;
    expect(p.durationSeconds, 105);
    expect(p.severity, isNull);
    expect(p.tookMedication, isFalse);
    expect(p.toJson().containsKey('severity'), isFalse);
  });

  testWidgets('medication answer is required before saving', (tester) async {
    final repo = await _openDialog(tester, _case(DiagnosisType.epilepsy));
    await _tapText(tester, 'أمس');
    await _tapText(tester, 'وقت تقريبي');
    await tester.pump();
    await _tapText(tester, 'ظهراً');
    await tester.enterText(find.widgetWithText(TextField, 'ثوانٍ'), '50');
    await _tapText(tester, 'حفظ');
    await tester.pump();
    expect(repo.logged, isEmpty);
    expect(find.text('أجب: هل أخذت دواء للنوبة؟'), findsOneWidget);
  });

  group('attack type by color', () {
    // Not in the order of severity, and no yellow or blue
    const types = {
      SeizureType.typicalAbsence: SeverityColor.green,
      SeizureType.focalToBilateralTc: SeverityColor.black,
      SeizureType.focalImpaired: SeverityColor.red,
    };
    final next = find.widgetWithText(FilledButton, 'التالي');

    Future<void> fillForm(WidgetTester tester) async {
      await _tapText(tester, 'أمس');
      await _tapText(tester, 'وقت تقريبي');
      await tester.pump();
      await _tapText(tester, 'ظهراً');
      await tester.enterText(find.widgetWithText(TextField, 'ثوانٍ'), '50');
      await _tapText(tester, 'لا');
      await _tapText(tester, 'حفظ');
      await tester.pumpAndSettle();
    }

    testWidgets('only the assigned colors, by severity, no type names, one must be chosen', (tester) async {
      await _openDialog(tester, _case(DiagnosisType.epilepsy, types: types));
      expect(find.text(_question), findsOneWidget);
      final circles = tester.widgetList<AttackColorCircle>(find.byType(AttackColorCircle)).toList();
      expect(circles.map((c) => c.color), [SeverityColor.black, SeverityColor.red, SeverityColor.green]);
      expect(circles.every((c) => c.size >= 60), isTrue);
      for (final t in types.keys) {
        expect(find.textContaining(t.label), findsNothing);
      }
      expect(tester.widget<FilledButton>(next).onPressed, isNull);

      for (final color in [SeverityColor.black, SeverityColor.green]) {
        await tester.tap(find.byKey(ValueKey(color)));
        await tester.pump();
        expect(find.byIcon(Icons.check_rounded), findsOneWidget);
        expect(
          tester.widgetList<AttackColorCircle>(find.byType(AttackColorCircle)).singleWhere((c) => c.selected).color,
          color,
        );
      }
      await tester.tap(next);
      await tester.pumpAndSettle();
      expect(find.text(_question), findsNothing);
      expect(find.text('متى بدأت النوبة؟'), findsOneWidget);
    });

    testWidgets('shows the description next to its color, still no type names', (tester) async {
      final long = 'رجفة قوية في الذراعين والساقين مع فقدان الوعي لدقيقة أو أكثر. ' * 3;
      await _openDialog(
        tester,
        _case(DiagnosisType.epilepsy, types: types, descriptions: {
          SeizureType.focalToBilateralTc: long,
          SeizureType.typicalAbsence: 'شرود لثوانٍ',
        }),
      );
      expect(tester.takeException(), isNull);
      Finder inRow(SeverityColor c, String text) =>
          find.descendant(of: find.byKey(ValueKey(c)), matching: find.text(text));
      expect(inRow(SeverityColor.black, long), findsOneWidget);
      expect(inRow(SeverityColor.green, 'شرود لثوانٍ'), findsOneWidget);
      // Red has none: just the color
      expect(
        tester.widgetList<Text>(find.descendant(
          of: find.byKey(const ValueKey(SeverityColor.red)),
          matching: find.byType(Text),
        )).map((t) => t.data),
        [SeverityColor.red.arabicLabel],
      );
      for (final t in types.keys) {
        expect(find.textContaining(t.label), findsNothing);
      }
      await tester.ensureVisible(find.text('شرود لثوانٍ'));
      await tester.tap(find.text('شرود لثوانٍ')); // the text selects too
      await tester.pump();
      expect(
        tester.widgetList<AttackColorCircle>(find.byType(AttackColorCircle)).singleWhere((c) => c.selected).color,
        SeverityColor.green,
      );
    });

    testWidgets('sends the code of the color; can be changed; asked again for the next attack', (tester) async {
      final repo = await _openDialog(tester, _case(DiagnosisType.epilepsy, types: types));
      await tester.tap(find.byKey(const ValueKey(SeverityColor.black)));
      await tester.pump();
      await tester.tap(next);
      await tester.pumpAndSettle();
      await _tapText(tester, 'تغيير');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey(SeverityColor.green)));
      await tester.pump();
      await tester.tap(next);
      await tester.pumpAndSettle();

      repo.failures = 1; // a failed request keeps the answers
      await fillForm(tester);
      expect(find.textContaining('offline'), findsOneWidget);
      await _tapText(tester, 'حفظ');
      await tester.pumpAndSettle();
      expect(repo.logged.single.toJson()['seizure_type'], 'typical_absence');

      await _tapText(tester, 'تسجيل نوبة أخرى');
      await tester.pumpAndSettle();
      expect(find.text(_question), findsOneWidget);
      expect(tester.widget<FilledButton>(next).onPressed, isNull);
    });

    testWidgets('no types set by the doctor: no color step, saved without a type', (tester) async {
      final repo = await _openDialog(tester, _case(DiagnosisType.epilepsy));
      expect(find.text(_question), findsNothing);
      await fillForm(tester);
      expect(repo.logged.single.toJson().containsKey('seizure_type'), isFalse);
    });
  });
}

const _question = 'ما نوع النوبة التي تريد تسجيلها؟';

/// Scrolls the dialog to the widget first — chips can sit below the fold
/// on a phone-size screen.
Future<void> _tapText(WidgetTester tester, String text) async {
  await tester.ensureVisible(find.text(text));
  await tester.pump();
  await tester.tap(find.text(text));
}
