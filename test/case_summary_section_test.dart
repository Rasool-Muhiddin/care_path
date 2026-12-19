import 'package:axon/core/settings/project_credits.dart';
import 'package:axon/core/time/baghdad_time.dart';
import 'package:axon/features/case_summary/case_summary_section.dart';
import 'package:axon/features/doctor/models/case_model.dart';
import 'package:flutter/material.dart';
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

Future<void> _pump(WidgetTester tester, CaseModel c) async {
  tester.view.physicalSize = const Size(360, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(
      body: SingleChildScrollView(child: CaseSummarySection(caseModel: c)),
    ),
  ));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('migraine: before-treatment and general information parts with Average labels', (tester) async {
    await _pump(tester, _case(DiagnosisType.migraine));

    expect(find.text('Before treatment'), findsOneWidget);
    expect(find.text('General Information'), findsOneWidget);
    expect(find.text('Current'), findsNothing);
    expect(find.text('Average attacks / month'), findsOneWidget);
    expect(find.text('Average attack duration'), findsOneWidget); // baseline only
    expect(find.text('4 h'), findsOneWidget);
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

    await _pump(tester, _case(DiagnosisType.migraine, age: 34, gender: Gender.female));
    expect(inRow('Age', '34'), findsOneWidget);
    expect(inRow('Gender', 'Female'), findsOneWidget);

    await _pump(tester, _case(DiagnosisType.migraine));
    expect(inRow('Age', '—'), findsOneWidget);
    expect(inRow('Gender', '—'), findsOneWidget);
  });

  testWidgets('no attack rows in General Information', (tester) async {
    for (final diagnosis in DiagnosisType.values) {
      await _pump(tester, _case(diagnosis));
      for (final text in ['Attacks this month', 'Attacks', 'Average severity']) {
        expect(find.text(text), findsNothing, reason: '$diagnosis: $text');
      }
      expect(find.text('Last updated'), findsOneWidget);
    }
  });

  testWidgets('project manager on every case: Arabic right to left, aligned with the other values', (tester) async {
    for (final diagnosis in DiagnosisType.values) {
      await _pump(tester, _case(diagnosis));
      expect(find.text('App Developer'), findsNothing);
      final name = find.text(projectManagerName);
      final text = tester.widget<Text>(name);
      expect(text.textDirection, TextDirection.rtl);
      expect(text.textAlign, TextAlign.left);
      expect(tester.getTopLeft(name).dx, tester.getTopLeft(find.text('Baghdad Clinic')).dx);
    }
  });

  testWidgets('General Information: project manager first, then doctor, then the rest', (tester) async {
    await _pump(tester, _case(DiagnosisType.migraine));
    const labels = [
      'General Information', 'Project Manager', 'Doctor', 'Status', 'Supervising Engineer', 'Treatment start',
      'Sessions completed', 'Treatment plan', 'Device', 'Device serial number', 'Clinic', 'Last updated',
    ];
    final tops = [for (final label in labels) tester.getTopLeft(find.text(label)).dy];
    expect(tops, [...tops]..sort());
  });
}
