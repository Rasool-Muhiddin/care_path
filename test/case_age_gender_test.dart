import 'package:axon/core/attacks/severity_color.dart';
import 'package:axon/core/auth/auth_state.dart';
import 'package:axon/core/auth/user_model.dart';
import 'package:axon/core/network/api_client.dart';
import 'package:axon/core/permissions/user_role.dart';
import 'package:axon/features/doctor/data/doctor_repository.dart';
import 'package:axon/features/doctor/doctor_providers.dart';
import 'package:axon/features/doctor/models/case_model.dart';
import 'package:axon/features/doctor/models/patient_model.dart';
import 'package:axon/features/doctor/models/seizure_type.dart';
import 'package:axon/features/doctor/screens/add_case_screen.dart';
import 'package:axon/features/doctor/screens/edit_case_sheet.dart';
import 'package:axon/features/doctor/widgets/age_gender_fields.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _json([Map<String, dynamic> extra = const {}]) => {
      'id': 7,
      'patient': 1,
      'patient_name': 'Sara',
      'diagnosis_type': 'migraine',
      'status': 'in_treatment',
      'created_at': '2026-09-01T10:00:00Z',
      'updated_at': '2026-09-01T10:00:00Z',
      ...extra,
    };

class _FakeAuth extends AuthNotifier {
  @override
  AuthStatus build() => const AuthAuthenticated(
        UserModel(id: 2, username: 'doc', email: '', role: UserRole.doctor),
      );
}

class _FakeRepository extends DoctorRepository {
  _FakeRepository() : super(ApiClient(onSessionExpired: () {}));
  final created = <Map<String, dynamic>>[];
  final updated = <Map<String, dynamic>>[];

  @override
  Future<CaseModel> createCase(NewCasePayload payload) async {
    created.add(payload.toJson());
    return CaseModel.fromJson(_json());
  }

  @override
  Future<CaseModel> updateCase(int caseId, CaseUpdatePayload payload) async {
    updated.add(payload.toJson());
    return CaseModel.fromJson(_json());
  }
}

Future<_FakeRepository> _pump(WidgetTester tester, Widget screen) async {
  // Wide: the default test font is much wider than the real one (the 360 dp
  // layout is checked with real fonts in layout_audit_test.dart)
  tester.view.physicalSize = const Size(800, 700);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final repository = _FakeRepository();
  await tester.pumpWidget(ProviderScope(
    overrides: [
      authStateProvider.overrideWith(_FakeAuth.new),
      doctorRepositoryProvider.overrideWithValue(repository),
      patientsListProvider.overrideWith((ref) async => [
            PatientModel.fromJson({'id': 1, 'username': 'sara', 'full_name': 'Sara Ali'}),
          ]),
      devicesListProvider.overrideWith((ref, _) async => []),
      myCasesProvider.overrideWith((ref) async => []),
    ],
    child: MaterialApp(home: screen),
  ));
  await tester.pumpAndSettle();
  return repository;
}

Finder get _ageInput => find.descendant(of: find.byType(AgeField), matching: find.byType(TextField));

Future<void> _choose(WidgetTester tester, Finder field, String option) async {
  await tester.ensureVisible(field);
  await tester.pumpAndSettle();
  await tester.tap(field);
  await tester.pumpAndSettle();
  await tester.tap(find.text(option).last);
  await tester.pumpAndSettle();
}

Future<void> _saveCase(WidgetTester tester) async {
  await tester.scrollUntilVisible(find.text('Save Case'), 300, scrollable: find.byType(Scrollable).first);
  await tester.tap(find.text('Save Case'));
  await tester.pumpAndSettle();
}

Widget _editOpener(CaseModel c) => Scaffold(
      body: Builder(
        builder: (context) =>
            TextButton(onPressed: () => showEditCaseSheet(context, c), child: const Text('open')),
      ),
    );

void main() {
  test('validateAge: whole numbers 0 to 120', () {
    for (final ok in ['0', '35', '120']) {
      expect(validateAge(ok), isNull, reason: ok);
    }
    for (final bad in ['121', '999', '-1', '3.5', 'abc']) {
      expect(validateAge(bad), contains('0 to 120'), reason: bad);
    }
    expect(validateAge(''), isNotNull);
    expect(validateAge('', required: false), isNull);
  });

  test('CaseModel reads age and gender; null on older cases', () {
    final c = CaseModel.fromJson(_json({'age': 34, 'gender': 'female'}));
    expect((c.age, c.gender), (34, Gender.female));
    final old = CaseModel.fromJson(_json());
    expect((old.age, old.gender), (null, null));
  });

  testWidgets('New Case: not saved until age and gender are filled', (tester) async {
    final repository = await _pump(tester, const AddCaseScreen());
    await _choose(tester, find.byType(DropdownButtonFormField<PatientModel>), 'Sara Ali');

    // Save is at the bottom, the fields are scrolled out of view
    await _saveCase(tester);
    expect(repository.created, isEmpty);
    expect(find.text('Please enter the age'), findsWidgets);
    expect(find.text('Please select the gender'), findsWidgets);

    await tester.enterText(_ageInput, '1a2b1');
    await tester.pumpAndSettle();
    expect(find.text('121'), findsOneWidget); // digits only
    expect(find.text('Age must be a whole number from 0 to 120'), findsOneWidget);
    await _choose(tester, find.byType(GenderField), 'Female');
    await _saveCase(tester);
    expect(repository.created, isEmpty);

    await tester.enterText(_ageInput, '34');
    await _saveCase(tester);
    expect(repository.created.single['age'], 34);
    expect(repository.created.single['gender'], 'female');
  });

  testWidgets('Edit Case: an older case can be saved without them, or completed', (tester) async {
    final repository = await _pump(tester, _editOpener(CaseModel.fromJson(_json())));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await _choose(tester, find.byType(GenderField), 'Male');
    await tester.ensureVisible(find.text('Save Changes'));
    await tester.tap(find.text('Save Changes'));
    await tester.pumpAndSettle();
    expect(repository.updated.single['gender'], 'male');
    expect(repository.updated.single.containsKey('age'), isFalse);
  });

  testWidgets('Edit Case: prefilled, range checked, not emptied', (tester) async {
    final c = CaseModel.fromJson(_json({'age': 34, 'gender': 'female'}));
    final repository = await _pump(tester, _editOpener(c));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('34'), findsOneWidget);
    expect(find.text('Female'), findsOneWidget);

    for (final bad in ['', '130']) {
      await tester.enterText(_ageInput, bad);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Save Changes'));
      await tester.tap(find.text('Save Changes'));
      await tester.pumpAndSettle();
      expect(repository.updated, isEmpty, reason: bad);
    }
    await tester.enterText(_ageInput, '35');
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Save Changes'));
    await tester.tap(find.text('Save Changes'));
    await tester.pumpAndSettle();
    expect(repository.updated.single['age'], 35);
    expect(repository.updated.single['gender'], 'female');
  });

  Finder dot(SeizureType t, SeverityColor c) => find.byKey(ValueKey((t, c)));

  Finder description(SeizureType t) =>
      find.descendant(of: find.byKey(ValueKey((t, 'description'))), matching: find.byType(TextField));

  testWidgets('Edit Case: attacks per month before treatment, sent only when changed', (tester) async {
    for (final (stored, typed, sent) in [(null, '12', true), (8, '', true), (8, '8', false)]) {
      final repository = await _pump(
          tester, _editOpener(CaseModel.fromJson(_json({'age': 34, 'gender': 'female', 'monthly_episode_count': stored}))));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      final field = find.descendant(
        of: find.ancestor(of: find.text('e.g. 8'), matching: find.byType(TextFormField)),
        matching: find.byType(TextField),
      );
      await tester.ensureVisible(field);
      expect(tester.widget<TextField>(field).controller!.text, stored?.toString() ?? '');
      await tester.enterText(field, '-1.2x');
      expect(tester.widget<TextField>(field).controller!.text, '12'); // digits only
      await tester.enterText(field, typed);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Save Changes'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save Changes'));
      await tester.pumpAndSettle();
      final body = repository.updated.single;
      expect(body.containsKey('monthly_episode_count'), sent, reason: '$stored -> $typed');
      expect(body['monthly_episode_count'], sent ? int.tryParse(typed) : null);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('Edit Case: every seizure type needs a color before saving', (tester) async {
    final repository = await _pump(tester, _editOpener(CaseModel.fromJson(_json({
      'diagnosis_type': 'epilepsy',
      'seizure_type_colors': [
        {'code': 'generalized_tc', 'color': 'red'},
        {'code': 'typical_absence', 'color': 'yellow', 'patient_description': 'old'},
      ],
    }))));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    Future<void> tap(Finder f) async {
      await tester.ensureVisible(f);
      await tester.pumpAndSettle();
      await tester.tap(f);
      await tester.pumpAndSettle();
    }

    await tap(dot(SeizureType.typicalAbsence, SeverityColor.yellow)); // freed
    await tap(find.text('Save Changes'));
    expect(repository.updated, isEmpty);
    expect(find.text('Choose a color for every seizure type.'), findsOneWidget);

    await tap(dot(SeizureType.typicalAbsence, SeverityColor.green));
    await tester.enterText(description(SeizureType.generalizedTc), 'رجفة');
    await tester.pumpAndSettle(); // the form scrolls to the focused field
    await tap(find.text('Save Changes'));
    // The unchanged description is not sent: the server keeps its own
    expect(repository.updated.single['seizure_type_colors'], [
      {'code': 'generalized_tc', 'color': 'red', 'patient_description': 'رجفة'},
      {'code': 'typical_absence', 'color': 'green'},
    ]);
  });

  testWidgets('New Case: every seizure type needs a color before saving', (tester) async {
    final repository = await _pump(tester, const AddCaseScreen());
    await _choose(tester, find.byType(DropdownButtonFormField<PatientModel>), 'Sara Ali');
    await tester.enterText(_ageInput, '34');
    await _choose(tester, find.byType(GenderField), 'Female');
    await _choose(tester, find.byType(DropdownButtonFormField<DiagnosisType>), 'Epilepsy');
    await _saveCase(tester);
    expect(repository.created, isEmpty);
    expect(find.text('Select at least one seizure type.'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5)); // the message goes away
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Select seizure types'), -300, scrollable: find.byType(Scrollable).first);
    await _choose(tester, find.text('Select seizure types'), SeizureType.focalPreserved.label);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    await _saveCase(tester);
    expect(repository.created, isEmpty);
    expect(find.text('Choose a color for every seizure type.'), findsOneWidget);

    final green = dot(SeizureType.focalPreserved, SeverityColor.green);
    await tester.scrollUntilVisible(green, -300, scrollable: find.byType(Scrollable).first);
    await tester.tap(green);
    await tester.pumpAndSettle();
    await tester.enterText(description(SeizureType.focalPreserved), 'خدر في اليد');
    await _saveCase(tester);
    expect(repository.created.single['seizure_type_colors'], [
      {'code': 'focal_preserved', 'color': 'green', 'patient_description': 'خدر في اليد'},
    ]);
  });
}
