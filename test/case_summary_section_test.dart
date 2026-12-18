import 'package:axon/core/attacks/attack_models.dart';
import 'package:axon/core/attacks/attack_repository.dart';
import 'package:axon/core/time/baghdad_time.dart';
import 'package:axon/features/case_summary/case_summary_section.dart';
import 'package:axon/features/doctor/models/case_model.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

CaseModel _case(DiagnosisType diagnosis, {int? age, Gender? gender}) => CaseModel(
      id: 7,
      patientId: 1,
      patientName: 'Sara',
      doctorName: 'Dr. Ali',
      deviceTypeName: 'Type A',
      deviceSerialNumber: 'SN-42',
      clinicName: 'Baghdad Clinic',
      deviceSetupParameters: const {},
      age: age,
      gender: gender,
      diagnosisType: diagnosis,
      status: CaseStatus.inTreatment,
      monthlyEpisodeCount: 8,
      episodeDurationMinutes: 240,
      symptoms: 'Aura, nausea',
      currentMedications: 'Topiramate',
      totalSessionsPlanned: 20,
      completedSessionsCount: 5,
      remainingSessionsCount: 15,
      initialEvaluation: '',
      treatmentPlan: 'Daily 20 min',
      createdAt: fromBaghdadWallTime(2026, 9, 1, 10),
      updatedAt: fromBaghdadWallTime(2026, 10, 1, 10),
    );

Future<void> _pump(WidgetTester tester, CaseModel c, List<AttackEventModel> attacks) async {
  tester.view.physicalSize = const Size(360, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ProviderScope(
    overrides: [caseAttacksProvider(7).overrideWith((ref) async => attacks)],
    child: MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(child: CaseSummarySection(caseModel: c)),
      ),
    ),
  ));
  await tester.pumpAndSettle();
}

AttackEventModel _attackToday({int? severity, int seconds = 2 * 3600}) => AttackEventModel(
      id: 1,
      caseId: 7,
      occurredAt: DateTime.now().subtract(const Duration(minutes: 5)),
      timeIsApproximate: false,
      durationSeconds: seconds,
      severity: severity,
      tookMedication: false,
      createdAt: DateTime.now(),
    );

void main() {
  testWidgets('migraine: before-treatment and current parts with Average labels', (tester) async {
    await _pump(tester, _case(DiagnosisType.migraine), [_attackToday(severity: 7)]);

    expect(find.text('Before treatment'), findsOneWidget);
    expect(find.text('Current'), findsOneWidget);
    expect(find.text('Average attacks / month'), findsOneWidget);
    expect(find.text('Average attack duration'), findsNWidgets(2)); // baseline + this month
    expect(find.text('4 h'), findsOneWidget);
    expect(find.text('Average severity'), findsOneWidget);
    expect(find.text('7.0 / 10'), findsOneWidget);
    expect(find.text('Topiramate'), findsOneWidget);
    // Registered + treatment start: both the case creation day.
    expect(find.text('2026/09/01'), findsNWidgets(2));
    expect(find.text('5 of 20 (15 remaining)'), findsOneWidget);
    expect(find.text('SN-42'), findsOneWidget);
    expect(find.text('Baghdad Clinic'), findsOneWidget);
    expect(find.text('Guarantor'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('age and gender, "—" on older cases', (tester) async {
    Finder inRow(String label, String value) =>
        find.descendant(of: find.ancestor(of: find.text(label), matching: find.byType(Row)).first, matching: find.text(value));

    await _pump(tester, _case(DiagnosisType.migraine, age: 34, gender: Gender.female), []);
    expect(inRow('Age', '34'), findsOneWidget);
    expect(inRow('Gender', 'Female'), findsOneWidget);

    await _pump(tester, _case(DiagnosisType.migraine), []);
    expect(inRow('Age', '—'), findsOneWidget);
    expect(inRow('Gender', '—'), findsOneWidget);
  });

  testWidgets('epilepsy: no severity row', (tester) async {
    await _pump(tester, _case(DiagnosisType.epilepsy), [_attackToday(seconds: 90)]);
    expect(find.text('Average severity'), findsNothing);
    expect(find.text('1 min 30 s'), findsOneWidget);
  });
}
