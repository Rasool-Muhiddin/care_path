import 'package:axon/core/attacks/attack_models.dart';
import 'package:axon/core/attacks/attack_repository.dart';
import 'package:axon/core/auth/auth_state.dart';
import 'package:axon/core/auth/user_model.dart';
import 'package:axon/core/network/api_client.dart';
import 'package:axon/core/permissions/user_role.dart';
import 'package:axon/core/time/baghdad_time.dart';
import 'package:axon/features/attack_stats/attack_statistics_screen.dart';
import 'package:axon/features/auth/login_screen.dart';
import 'package:axon/features/chat/data/chat_repository.dart';
import 'package:axon/features/chat/data/engineer_conversation_model.dart';
import 'package:axon/features/chat/logic/chat_notifier.dart';
import 'package:axon/features/doctor/doctor_providers.dart' as doctor;
import 'package:axon/features/doctor/models/case_model.dart';
import 'package:axon/features/doctor/models/device_model.dart';
import 'package:axon/features/doctor/models/patient_model.dart';
import 'package:axon/features/doctor/models/seizure_type.dart';
import 'package:axon/features/doctor/screens/add_case_screen.dart';
import 'package:axon/features/doctor/screens/add_patient_dialog.dart';
import 'package:axon/features/doctor/screens/case_details_screen.dart';
import 'package:axon/features/doctor/screens/doctor_home_screen.dart';
import 'package:axon/features/doctor/widgets/seizure_type_field.dart';
import 'package:axon/features/engineer/engineer_providers.dart' as engineer;
import 'package:axon/features/engineer/models/case_summary_model.dart';
import 'package:axon/features/engineer/models/clinic_model.dart';
import 'package:axon/features/engineer/models/device_type_model.dart';
import 'package:axon/features/engineer/models/doctor_model.dart';
import 'package:axon/features/engineer/models/engineer_device_model.dart';
import 'package:axon/features/engineer/models/engineer_model.dart';
import 'package:axon/features/engineer/screens/add_clinic_dialog.dart';
import 'package:axon/features/engineer/screens/add_device_screen.dart';
import 'package:axon/features/engineer/screens/add_device_type_dialog.dart';
import 'package:axon/features/engineer/screens/device_details_screen.dart';
import 'package:axon/features/engineer/screens/engineer_home_screen.dart';
import 'package:axon/features/engineer/screens/engineer_patient_details_screen.dart';
import 'package:axon/features/engineer/screens/new_message_screen.dart';
import 'package:axon/features/patient/models/session_model.dart';
import 'package:axon/features/patient/patient_providers.dart';
import 'package:axon/features/patient/screens/log_attack_dialog.dart';
import 'package:axon/features/patient/screens/patient_home_screen.dart';
import 'package:axon/features/patient/screens/yesterday_session_dialog.dart';
import 'package:axon/features/settings/info_pages.dart';
import 'package:axon/features/settings/settings_screen.dart';
import 'package:axon/features/visits/case_visit_model.dart';
import 'package:axon/features/visits/visit_form_screen.dart';
import 'package:axon/features/visits/visit_repository.dart';
import 'package:axon/features/visits/visits_screen.dart';
import 'package:axon/features/diagnoses/patient_home_gate.dart';
import 'package:axon/features/pnp/models/pnp_details.dart';
import 'package:axon/features/pnp/pnp_repository.dart';
import 'package:axon/features/pnp/screens/session_dialogs.dart';
import 'package:axon/features/pnp/widgets/severity_slider.dart';
import 'package:axon/features/pnp/widgets/toggle_chip.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/layout_audit.dart';
import 'support/pnp_data.dart';
import 'support/seizure_colors.dart';

// ---------------------------------------------------------------- fixtures

final _now = DateTime.now();
DateTime _daysAgo(int d, [int hour = 12]) {
  final day = baghdadToday().subtract(Duration(days: d));
  return fromBaghdadWallTime(day.year, day.month, day.day, hour);
}

/// The four types with the longest names
final _longTypes = ([...SeizureType.values]..sort((a, b) => b.label.length - a.label.length)).take(4).toList();

/// 200 characters, the maximum
final _longDescription = 'رجفة قوية في الذراعين والساقين مع فقدان الوعي لدقيقة أو أكثر. ' * 4;

CaseModel _case(DiagnosisType diagnosis, {CaseStatus status = CaseStatus.inTreatment}) => CaseModel(
      id: 7,
      patientId: 1,
      patientName: 'Abdulrahman Mohammed Al-Husseini',
      doctorName: 'Dr. Zainab Abdulkareem',
      engineerNames: _engineerNames,
      age: 34,
      gender: Gender.female,
      deviceId: 'dev-1',
      deviceTypeName: 'Neurostimulator Model A',
      deviceSerialNumber: 'SN-2026-000042',
      clinicName: 'Al-Kindy Teaching Hospital Neurology Clinic',
      deviceSetupParameters: const {},
      diagnosisType: diagnosis,
      diseaseType: diagnosis == DiagnosisType.migraine ? 'with_aura' : 'combined',
      seizureColors: diagnosis == DiagnosisType.migraine ? const {} : inColorOrder(_longTypes),
      seizureDescriptions: {for (final t in _longTypes.take(4)) t: _longDescription.substring(0, 200)},
      status: status,
      monthlyEpisodeCount: 12,
      episodeDurationMinutes: 300,
      symptoms: 'Throbbing headache, nausea, sensitivity to light',
      currentMedications: 'Topiramate 50 mg, Sumatriptan as needed',
      totalSessionsPlanned: 30,
      completedSessionsCount: 12,
      remainingSessionsCount: 18,
      initialEvaluation: 'Frequent attacks for three years',
      treatmentPlan: 'Daily 20-minute sessions for six weeks',
      createdAt: _daysAgo(60),
      updatedAt: _now,
    );

// Large current values (1000, 12345.67: no upper limit) and an old session
// without one (null), so the calendar cells, the current chart and its
// summary figures are audited at 360 px.
final _sessions = [
  for (final (d, current) in [(40, 1.5), (30, 3.0), (20, null), (10, 0.75), (3, 1000.0), (2, null), (1, 12345.67)])
    SessionModel(
      id: d,
      caseId: 7,
      performedByName: '',
      sessionDate: _daysAgo(d, 9),
      durationMinutes: 20,
      deviceParameters: const {},
      doctorNotes: '',
      stimulationCurrent: current,
      createdAt: _daysAgo(d, 9),
    ),
];

List<AttackEventModel> _attacks(bool migraine) => [
      for (final (i, d) in [50, 25, 12, 9, 2, 1].indexed)
        AttackEventModel(
          id: i + 1,
          caseId: 7,
          occurredAt: _daysAgo(d, 8 + i),
          timeIsApproximate: i.isEven,
          durationSeconds: migraine ? (2 + i) * 3600 + 20 * 60 : 60 + i * 15,
          severity: migraine ? 3 + i : null,
          tookMedication: i.isOdd,
          seizureType: migraine || i == 0 ? null : _longTypes[i - 1].apiValue,
          createdAt: _daysAgo(d - (i == 3 ? 2 : 0), 20),
        ),
    ];

final _confirmations = [
  AttackLogConfirmationModel(id: 1, caseId: 7, hadUnlogged: false, confirmedAt: _daysAgo(8)),
  AttackLogConfirmationModel(id: 2, caseId: 7, hadUnlogged: true, confirmedAt: _daysAgo(1)),
];

const _engineerNames = ['Mustafa Kareem', 'Abdulrahman Mohammed Al-Husseini', 'Zainab Abdulkareem'];

final _visit = CaseVisitModel(
  id: 1,
  visitNumber: 12,
  visitDate: baghdadToday(),
  texts: const {
    VisitField.currentMedications: 'Topiramate 50 mg twice daily, Sumatriptan as needed',
    VisitField.newSymptoms: 'دوخة خفيفة بعد الجلسة، تزول خلال ساعة.',
    VisitField.medicalConditionChanges: 'Fewer attacks than at the previous visit',
    VisitField.sideEffects: '',
  },
  doctorName: 'Dr. Zainab Abdulkareem',
  canEdit: true,
);

final _deviceJson = {
  'id': 'dev-1',
  'serial_number': 'SN-2026-000042',
  'device_type': 1,
  'device_type_name': 'Neurostimulator Model A',
  'clinic': 1,
  'clinic_name': 'Al-Kindy Teaching Hospital Neurology Clinic',
  'status': 'active',
  'installed_at': '2026-01-15',
  'last_maintenance_at': '2026-09-01',
  'created_at': '2026-01-10T10:00:00Z',
  'updated_at': '2026-09-01T10:00:00Z',
};

final _clinic = ClinicModel.fromJson({
  'id': 1,
  'name': 'Al-Kindy Teaching Hospital Neurology Clinic',
  'address': 'Baghdad, Al-Mansour district',
  'phone_number': '07701234567',
  'contact_person': 'Dr. Haider Al-Saadi',
  'responsible_engineers': [3, 4, 5],
  'responsible_engineer_names': _engineerNames,
  'responsible_engineer': 3,
});

final _deviceType = DeviceTypeModel.fromJson({
  'id': 1,
  'name': 'Neurostimulator Model A',
  'description': 'Transcutaneous stimulation device for migraine and epilepsy',
  'setup_schema': <String, dynamic>{},
  'is_active': true,
});

final _conversation = EngineerConversationModel.fromJson({
  'case': 7,
  'patient_name': 'Abdulrahman Mohammed Al-Husseini',
  'device_serial': 'SN-2026-000042',
  'clinic_name': 'Al-Kindy Teaching Hospital Neurology Clinic',
  'responsible_engineer_names': _engineerNames,
  'case_status': 'in_treatment',
  'last_message_text': 'The device stopped after five minutes, what should I do?',
  'last_message_at': _now.toUtc().toIso8601String(),
  'unread_count': 3,
  'can_reply': true,
});

class _FakeAuth extends AuthNotifier {
  _FakeAuth(this._status);
  final AuthStatus _status;
  @override
  AuthStatus build() => _status;
}

AuthStatus _signedIn(UserRole role) => AuthAuthenticated(
      UserModel(id: 1, username: 'ahmed.kareem88', email: 'x@example.com', role: role),
    );

class _FakeChatRepository extends ChatRepository {
  _FakeChatRepository() : super(ApiClient(onSessionExpired: () {}));
  @override
  Future<InboxPage> getEngineerInbox({required int page, required bool mine}) async =>
      InboxPage([_conversation], false);
  @override
  Future<ReplyRights> getReplyRights(int caseId) async => const ReplyRights(canReply: true);
  @override
  Future<List<LinkedPatientModel>> getLinkedPatients() async => const [
        LinkedPatientModel(
          caseId: 7,
          patientName: 'Abdulrahman Mohammed Al-Husseini',
          clinicName: 'Al-Kindy Teaching Hospital Neurology Clinic',
          deviceSerial: 'SN-2026-000042',
          deviceTypeName: 'Neurostimulator Model A',
        ),
      ];
}

List<Override> _common(UserRole role, CaseModel c, {bool migraine = true}) => [
      authStateProvider.overrideWith(() => _FakeAuth(_signedIn(role))),
      unreadByCaseProvider.overrideWith((ref) => Stream.value({7: 2})),
      caseVisitsProvider.overrideWith((ref, query) async => VisitPage(12, query.number == null ? [_visit] : const [])),
      caseAttacksProvider.overrideWith((ref, id) async => _attacks(migraine)),
      caseAttackConfirmationsProvider.overrideWith((ref, id) async => _confirmations),
      // doctor
      doctor.myCasesProvider.overrideWith((ref) async => [c]),
      doctor.caseSessionsProvider.overrideWith((ref, id) async => _sessions),
      doctor.patientsListProvider.overrideWith((ref) async => [
            PatientModel.fromJson({'id': 1, 'username': 'patient_one', 'full_name': c.patientName}),
          ]),
      doctor.devicesListProvider.overrideWith((ref, _) async => [
            DeviceModel.fromJson({..._deviceJson, 'is_available': true}),
          ]),
      // engineer
      engineer.engineerCaseSessionsProvider.overrideWith((ref, id) async => _sessions),
      engineer.allCasesProvider.overrideWith((ref) async => [c]),
      engineer.allPatientsProvider.overrideWith((ref) async => [
            PatientModel.fromJson({'id': 1, 'username': 'patient_one', 'full_name': c.patientName}),
          ]),
      engineer.doctorsListProvider.overrideWith((ref) async => [
            DoctorModel.fromJson({'id': 2, 'username': 'dr_zainab', 'full_name': 'Dr. Zainab Abdulkareem', 'specialty': 'Neurology'}),
          ]),
      engineer.engineersListProvider.overrideWith((ref) async => [
            for (final (i, name) in _engineerNames.indexed)
              EngineerModel.fromJson({'id': 3 + i, 'username': 'eng_$i', 'full_name': name}),
          ]),
      engineer.clinicsListProvider.overrideWith((ref) async => [_clinic]),
      engineer.deviceTypesListProvider.overrideWith((ref) async => [_deviceType]),
      engineer.devicesListProvider.overrideWith((ref) async => [EngineerDeviceModel.fromJson(_deviceJson)]),
      engineer.casesForDeviceProvider.overrideWith((ref, id) async => [
            CaseSummaryModel.fromJson({
              'id': 7,
              'patient_name': c.patientName,
              'doctor_name': c.doctorName,
              'diagnosis_type': c.diagnosisType.apiValue,
              'status': 'in_treatment',
              'completed_sessions_count': 12,
              'created_at': '2026-08-01T10:00:00Z',
            }),
          ]),
      chatRepositoryProvider.overrideWithValue(_FakeChatRepository()),
      // patient
      myCaseProvider.overrideWith((ref) async => c),
      mySessionsProvider.overrideWith((ref) async => _sessions),
      // settings
      appVersionProvider.overrideWith((ref) async => '0.1.4 (5)'),
    ];

/// A screen whose only content is a button that opens a dialog.
Widget _opener(Future<void> Function(BuildContext context, WidgetRef ref) open) => Consumer(
      builder: (context, ref, _) => Scaffold(
        body: Center(child: TextButton(onPressed: () => open(context, ref), child: const Text('open'))),
      ),
    );

Future<void> _tapOpen(WidgetTester tester) => tester.tap(find.text('open'));

// ---------------------------------------------------------------- audit

final _found = <String, List<LayoutProblem>>{};

Future<void> _audit(
  WidgetTester tester,
  String name,
  Widget screen,
  List<Override> overrides, {
  Future<void> Function(WidgetTester tester)? interact,
  bool arabic = false,
  Set<String> allow = const {},
  double height = 4000,
}) async {
  await loadAuditFonts();
  if (arabic && !arabicFontAvailable) {
    markTestSkipped('No Arabic-capable font found for "$name"');
    return;
  }
  final problems = await auditScreen(tester, screen, overrides: overrides, interact: interact, allow: allow, height: height);
  _found[name] = problems;
  expect(problems, isEmpty, reason: '$name at ${phoneWidth.toInt()} dp, text x$textScale:\n  ${problems.join('\n  ')}');
}

void main() {
  final migraine = _case(DiagnosisType.migraine);
  final epilepsy = _case(DiagnosisType.epilepsy);

  group('patient (Arabic)', () {
    testWidgets('home', (t) => _audit(t, 'patient home', const PatientHomeScreen(),
        _common(UserRole.patient, migraine), arabic: true));
    testWidgets('home — calendar month picker', (t) => _audit(t, 'patient calendar picker',
        const PatientHomeScreen(), _common(UserRole.patient, migraine),
        interact: (t) async {
          final title = find.byIcon(Icons.arrow_drop_down);
          await t.ensureVisible(title);
          await t.tap(title);
          await t.pumpAndSettle();
          expect(find.text('تشرين الثاني'), findsOneWidget, reason: 'month picker did not open');
        }, arabic: true));
    testWidgets('log attack — migraine', (t) => _audit(t, 'log attack migraine',
        _opener((context, ref) => showLogAttackDialog(context, migraine)), _common(UserRole.patient, migraine),
        interact: (t) async {
          await _tapOpen(t);
          await t.pumpAndSettle();
          await t.tap(find.text('وقت تقريبي'));
        }, arabic: true));
    testWidgets('log attack — epilepsy', (t) => _audit(t, 'log attack epilepsy',
        _opener((context, ref) => showLogAttackDialog(context, epilepsy)), _common(UserRole.patient, epilepsy),
        interact: _tapOpen, arabic: true));
    testWidgets('log attack — form after the color', (t) => _audit(t, 'log attack form',
        _opener((context, ref) => showLogAttackDialog(context, epilepsy)), _common(UserRole.patient, epilepsy),
        interact: (t) async {
          await _tapOpen(t);
          await t.pumpAndSettle();
          await t.tap(find.text('أحمر'));
          await t.pump();
          await t.tap(find.text('التالي'));
        }, arabic: true));
    testWidgets('yesterday\'s session', (t) => _audit(t, 'yesterday session',
        _opener((context, ref) => showYesterdaySessionDialog(context)), _common(UserRole.patient, epilepsy),
        interact: _tapOpen, arabic: true));
    testWidgets('settings', (t) => _audit(t, 'patient settings',
        SettingsScreen(strings: SettingsStrings.ar), _common(UserRole.patient, migraine), arabic: true));
    testWidgets('about us', (t) => _audit(t, 'patient about us',
        const AboutUsScreen(title: 'من نحن', direction: TextDirection.rtl), _common(UserRole.patient, migraine),
        arabic: true));
    testWidgets('contact', (t) => _audit(t, 'patient contact',
        const ContactScreen(title: 'التواصل والدعم', direction: TextDirection.rtl), _common(UserRole.patient, migraine),
        arabic: true));
  });

  group('doctor', () {
    testWidgets('login', (t) => _audit(t, 'login', const LoginScreen(),
        [authStateProvider.overrideWith(() => _FakeAuth(const AuthUnauthenticated()))], arabic: true));
    testWidgets('home', (t) => _audit(t, 'doctor home', const DoctorHomeScreen(), _common(UserRole.doctor, migraine)));
    testWidgets('case details', (t) => _audit(t, 'case details', CaseDetailsScreen(caseModel: migraine),
        _common(UserRole.doctor, migraine)));
    testWidgets('case details — calendar month picker', (t) => _audit(t, 'doctor calendar picker',
        CaseDetailsScreen(caseModel: migraine), _common(UserRole.doctor, migraine),
        interact: (t) async {
          final title = find.byIcon(Icons.arrow_drop_down).last;
          await t.ensureVisible(title);
          await t.tap(title);
          await t.pumpAndSettle();
          expect(find.text('September'), findsOneWidget, reason: 'month picker did not open');
        }));
    final epilepsyData = _common(UserRole.doctor, epilepsy, migraine: false);
    testWidgets('case details — four seizure types', (t) => _audit(t, 'case details epilepsy',
        CaseDetailsScreen(caseModel: epilepsy), epilepsyData));
    testWidgets('attack statistics — four seizure types', (t) => _audit(t, 'attack statistics epilepsy',
        AttackStatisticsScreen(caseModel: epilepsy, sessionsProvider: doctor.caseSessionsProvider(7)), epilepsyData));
    testWidgets('edit case sheet — colors', (t) => _audit(t, 'edit case colors',
        CaseDetailsScreen(caseModel: epilepsy), epilepsyData,
        interact: (t) async {
          await t.tap(find.byTooltip('Edit case'));
          await t.pumpAndSettle();
          await t.ensureVisible(find.byType(SeizureTypeField));
        }));
    testWidgets('seizure type dialog', (t) => _audit(t, 'seizure type dialog',
        _opener((context, ref) => showSeizureTypeDialog(context, _longTypes)), epilepsyData, interact: _tapOpen));
    testWidgets('visits', (t) => _audit(t, 'visits', VisitsScreen(caseModel: migraine, canCreate: true),
        _common(UserRole.doctor, migraine)));
    testWidgets('visits — not found', (t) => _audit(t, 'visits not found',
        VisitsScreen(caseModel: migraine, canCreate: true), _common(UserRole.doctor, migraine),
        interact: (t) async {
          await t.enterText(find.byType(TextField), '99');
          await t.pump(const Duration(milliseconds: 500));
          await t.pumpAndSettle();
          expect(find.text('No visit found'), findsOneWidget);
        }));
    testWidgets('visit form', (t) => _audit(t, 'visit form', VisitFormScreen(caseId: 7, visit: _visit),
        _common(UserRole.doctor, migraine)));
    testWidgets('add case', (t) => _audit(t, 'add case', const AddCaseScreen(), _common(UserRole.doctor, migraine)));
    testWidgets('add patient dialog', (t) => _audit(t, 'add patient dialog',
        _opener((context, ref) => showAddPatientDialog(context, ref)), _common(UserRole.doctor, migraine),
        interact: _tapOpen));
    for (final g in ['Weekly', 'Monthly', 'Yearly']) {
      testWidgets('attack statistics — $g', (t) => _audit(t, 'attack statistics $g',
          AttackStatisticsScreen(caseModel: migraine, sessionsProvider: doctor.caseSessionsProvider(7)),
          _common(UserRole.doctor, migraine), interact: (t) async {
            await t.ensureVisible(find.text(g));
            await t.pumpAndSettle();
            await t.tap(find.text(g));
          }));
    }
    testWidgets('attack statistics — all time', (t) => _audit(t, 'attack statistics all time',
        AttackStatisticsScreen(caseModel: migraine, sessionsProvider: doctor.caseSessionsProvider(7)),
        _common(UserRole.doctor, migraine), interact: (t) => t.tap(find.text('All time'))));
    testWidgets('case details — edit case sheet', (t) => _audit(t, 'doctor edit case sheet',
        CaseDetailsScreen(caseModel: migraine), _common(UserRole.doctor, migraine),
        interact: (t) async {
          await t.tap(find.byTooltip('Edit case'));
          await t.pumpAndSettle();
          expect(find.text('Save Changes'), findsOneWidget, reason: 'edit sheet did not open');
        }));
  });

  group('peripheral neuropathy', () {
    List<Override> data(UserRole role, CaseModel c, {DateTime? startedAt}) => [
          ..._common(role, c),
          mySessionsProvider.overrideWith((ref) async => pnpSessions),
          doctor.caseSessionsProvider.overrideWith((ref, id) async => pnpSessions),
          engineer.engineerCaseSessionsProvider.overrideWith((ref, id) async => pnpSessions),
          symptomCheckInsProvider.overrideWith((ref, id) async => pnpCheckIns),
          sessionTimerStoreProvider.overrideWithValue(FakeTimerStore(startedAt)),
        ];
    final c = pnpCase();
    testWidgets('patient home', (t) => _audit(t, 'pnp patient home', const PatientHomeGate(),
        data(UserRole.patient, c), arabic: true));
    testWidgets('patient home — completed', (t) => _audit(t, 'pnp patient completed', const PatientHomeGate(),
        data(UserRole.patient, pnpCase(planned: 3)), arabic: true));
    testWidgets('symptom check-in', (t) => _audit(t, 'pnp check-in',
        _opener((context, ref) => showSymptomCheckIn(context,
            history: SymptomHistory(c.pnp!, pnpSessions, pnpCheckIns), sessionId: 1)),
        data(UserRole.patient, c), interact: _tapOpen, arabic: true));
    testWidgets('yesterday dialog', (t) => _audit(t, 'pnp yesterday',
        _opener((context, ref) => askYesterdayMinutes(context, 30)), data(UserRole.patient, c),
        interact: _tapOpen, arabic: true));
    testWidgets('case details', (t) => _audit(t, 'pnp case details', CaseDetailsScreen(caseModel: c),
        data(UserRole.doctor, c)));
    testWidgets('case details — completed', (t) => _audit(t, 'pnp case completed',
        CaseDetailsScreen(caseModel: pnpCase(planned: 3, type: 'cipn')), data(UserRole.doctor, c)));
    testWidgets('engineer patient details', (t) => _audit(t, 'pnp engineer details',
        EngineerPatientDetailsScreen(caseModel: pnpCase(type: 'uremic')), data(UserRole.engineer, c)));
    testWidgets('edit case', (t) => _audit(t, 'pnp edit case', CaseDetailsScreen(caseModel: c),
        data(UserRole.doctor, c), interact: (t) => t.tap(find.byTooltip('Edit case'))));
    testWidgets('new case with every problem shown', (t) => _audit(t, 'pnp new case', const AddCaseScreen(),
        data(UserRole.doctor, c), height: 6000, interact: (t) async {
          await t.tap(find.byWidgetPredicate((w) => w is DropdownButtonFormField<DiagnosisType>));
          await t.pumpAndSettle();
          await t.tap(find.text('Peripheral Neuropathy (PNP)').last);
          await t.pumpAndSettle();
          for (final chip in find.byType(ToggleChip).evaluate().toList()) {
            (chip.widget as ToggleChip).onTap!();
          }
          await t.pumpAndSettle();
          expect(find.byType(SeveritySlider), findsNWidgets(PnpSymptom.values.length));
        }));
  });

  group('engineer', () {
    // tab label -> a text only that tab shows (proves the tab really opened)
    const tabs = {
      'Overview': 'Unlinked devices',
      'Messages': 'The device stopped after five minutes, what should I do?',
      'Devices': 'SN-2026-000042',
      'Clinics': 'Dr. Haider Al-Saadi',
      'Device Types': 'Transcutaneous stimulation device for migraine and epilepsy',
    };
    for (final MapEntry(key: tab, value: marker) in tabs.entries) {
      testWidgets('home — $tab', (t) => _audit(t, 'engineer $tab', const EngineerHomeScreen(),
          _common(UserRole.engineer, migraine),
          // The inbox shows the last message as a deliberate 2-line preview;
          // the full text is in the chat.
          allow: {'The device stopped after five minutes, what should I do?'},
          interact: (t) async {
            final tabLabel = find.descendant(of: find.byType(TabBar), matching: find.text(tab));
            await t.ensureVisible(tabLabel);
            await t.tap(tabLabel);
            await t.pumpAndSettle();
            expect(find.textContaining(marker), findsWidgets, reason: 'tab "$tab" did not open');
          }));
    }
    testWidgets('new message', (t) => _audit(t, 'engineer new message', const NewMessageScreen(),
        _common(UserRole.engineer, migraine)));
    testWidgets('patient details', (t) => _audit(t, 'engineer patient details',
        EngineerPatientDetailsScreen(caseModel: epilepsy), _common(UserRole.engineer, epilepsy, migraine: false)));
    testWidgets('device details', (t) => _audit(t, 'device details',
        DeviceDetailsScreen(device: EngineerDeviceModel.fromJson(_deviceJson)), _common(UserRole.engineer, migraine)));
    testWidgets('add device', (t) => _audit(t, 'add device', const AddDeviceScreen(), _common(UserRole.engineer, migraine)));
    testWidgets('add clinic dialog', (t) => _audit(t, 'add clinic dialog',
        _opener((context, ref) => showAddClinicDialog(context)), _common(UserRole.engineer, migraine),
        interact: _tapOpen));
    testWidgets('add device type dialog', (t) => _audit(t, 'add device type dialog',
        _opener((context, ref) => showAddDeviceTypeDialog(context)), _common(UserRole.engineer, migraine),
        interact: _tapOpen));
    testWidgets('settings', (t) => _audit(t, 'engineer settings',
        SettingsScreen(strings: SettingsStrings.en), _common(UserRole.engineer, migraine)));
    testWidgets('about us', (t) => _audit(t, 'engineer about us',
        const AboutUsScreen(title: 'About us', direction: TextDirection.ltr), _common(UserRole.engineer, migraine)));
    testWidgets('contact', (t) => _audit(t, 'engineer contact',
        const ContactScreen(title: 'Contact & support', direction: TextDirection.ltr),
        _common(UserRole.engineer, migraine)));
    testWidgets('privacy policy', (t) => _audit(t, 'engineer privacy policy',
        const PrivacyPolicyScreen(title: 'Privacy policy', direction: TextDirection.ltr),
        _common(UserRole.engineer, migraine), arabic: true));
  });
}
