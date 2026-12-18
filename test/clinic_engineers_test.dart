import 'package:axon/core/auth/auth_state.dart';
import 'package:axon/core/auth/user_model.dart';
import 'package:axon/core/network/api_client.dart';
import 'package:axon/core/permissions/user_role.dart';
import 'package:axon/features/chat/data/engineer_conversation_model.dart';
import 'package:axon/features/doctor/models/case_model.dart';
import 'package:axon/features/engineer/data/engineer_repository.dart';
import 'package:axon/features/engineer/engineer_providers.dart';
import 'package:axon/features/engineer/models/clinic_model.dart';
import 'package:axon/features/engineer/models/engineer_model.dart';
import 'package:axon/features/engineer/screens/clinics_tab.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeAuth extends AuthNotifier {
  @override
  AuthStatus build() => const AuthAuthenticated(
        UserModel(id: 1, username: 'eng', email: '', role: UserRole.engineer, isManager: true),
      );
}

class _FakeRepository extends EngineerRepository {
  _FakeRepository() : super(ApiClient(onSessionExpired: () {}));
  final sent = <Map<String, dynamic>>[];

  @override
  Future<ClinicModel> createClinic(ClinicPayload payload) => updateClinic(0, payload);

  @override
  Future<ClinicModel> updateClinic(int id, ClinicPayload payload) async {
    sent.add(payload.toJson());
    return _clinic;
  }
}

final _clinic = ClinicModel.fromJson({
  'id': 1,
  'name': 'Clinic A',
  // 99 is no longer an engineer (not in the team list)
  'responsible_engineers': [4, 99, 3],
  'responsible_engineer_names': ['Sara', 'Former', 'Ali'],
  'responsible_engineer': 4,
  'responsible_engineer_name': 'Sara',
});

Future<_FakeRepository> _pump(WidgetTester tester, {bool teamFails = false}) async {
  tester.view.physicalSize = const Size(800, 1200);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final repository = _FakeRepository();
  await tester.pumpWidget(ProviderScope(
    overrides: [
      authStateProvider.overrideWith(_FakeAuth.new),
      engineerRepositoryProvider.overrideWithValue(repository),
      clinicsListProvider.overrideWith((ref) async => [_clinic]),
      engineersListProvider.overrideWith((ref) async {
        if (teamFails) throw Exception('offline');
        return [
          for (final (id, name) in [(3, 'Ali'), (4, 'Sara'), (5, 'Omar')])
            EngineerModel(id: id, username: 'e$id', fullName: name),
        ];
      }),
    ],
    child: const MaterialApp(home: ClinicsTab()),
  ));
  await tester.pumpAndSettle();
  return repository;
}

void main() {
  test('engineer names: list field, and the single field of an older server', () {
    final caseJson = {
      'id': 7,
      'patient': 1,
      'diagnosis_type': 'migraine',
      'status': 'in_treatment',
      'created_at': '2026-09-01T10:00:00Z',
      'updated_at': '2026-09-01T10:00:00Z',
    };
    expect(CaseModel.fromJson({...caseJson, 'responsible_engineer_names': ['A', 'B']}).engineerNames, ['A', 'B']);
    expect(CaseModel.fromJson({...caseJson, 'responsible_engineer_name': 'A'}).engineerNames, ['A']);
    expect(CaseModel.fromJson({...caseJson, 'responsible_engineer_name': null}).engineerNames, isEmpty);
    expect(ReplyRights.fromJson({'can_reply': false, 'responsible_engineer_names': ['A', 'B']}).engineerNames,
        ['A', 'B']);
    expect(ClinicModel.fromJson({'id': 1, 'name': 'C', 'responsible_engineer': 3}).engineerIds, [3]);
    expect(ClinicModel.fromJson({'id': 1, 'name': 'C', 'responsible_engineer': null}).engineerIds, isEmpty);
  });

  testWidgets('clinic row lists every engineer', (tester) async {
    await _pump(tester);
    expect(find.text('Supervising Engineers: Sara, Former, Ali'), findsOneWidget);
  });

  testWidgets('edit: ticked engineers are prefilled and several can be chosen', (tester) async {
    final repository = await _pump(tester);
    await tester.tap(find.byTooltip('Edit'));
    await tester.pumpAndSettle();
    bool ticked(String name) =>
        tester.widget<CheckboxListTile>(find.widgetWithText(CheckboxListTile, name)).value!;
    expect((ticked('Ali'), ticked('Sara'), ticked('Omar')), (true, true, false));

    await tester.tap(find.widgetWithText(CheckboxListTile, 'Omar'));
    await tester.tap(find.widgetWithText(CheckboxListTile, 'Ali'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(repository.sent.single['responsible_engineers'], [4, 5]);
    expect(repository.sent.single.containsKey('responsible_engineer'), isFalse);
  });

  testWidgets('edit: engineers are not changed when the team list failed to load', (tester) async {
    final repository = await _pump(tester, teamFails: true);
    await tester.tap(find.byTooltip('Edit'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(repository.sent.single.containsKey('responsible_engineers'), isFalse);
  });

  testWidgets('new clinic without engineers', (tester) async {
    final repository = await _pump(tester);
    await tester.tap(find.text('New Clinic'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).first, 'Clinic B');
    await tester.tap(find.text('Create'));
    await tester.pumpAndSettle();
    expect(repository.sent.single['responsible_engineers'], isEmpty);
  });
}
