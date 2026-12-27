import 'package:axon/core/attacks/attack_models.dart';
import 'package:axon/core/attacks/attack_repository.dart';
import 'package:axon/core/auth/auth_state.dart';
import 'package:axon/core/network/api_client.dart';
import 'package:axon/core/time/baghdad_time.dart';
import 'package:axon/features/chat/logic/chat_notifier.dart';
import 'package:axon/features/doctor/models/case_model.dart';
import 'package:axon/features/patient/data/patient_repository.dart';
import 'package:axon/features/patient/models/session_model.dart';
import 'package:axon/features/patient/patient_providers.dart';
import 'package:axon/features/patient/screens/patient_home_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeAuth extends AuthNotifier {
  @override
  AuthStatus build() => const AuthUnauthenticated();
}

class _FakePatientRepository extends PatientRepository {
  _FakePatientRepository(this.unrecorded) : super(ApiClient(onSessionExpired: () {}));
  final String? unrecorded;
  bool fails = false;
  final sent = <Map<String, dynamic>>[];
  final noAnswers = <String>[];

  final _case = CaseModel(
    id: 7,
    patientId: 1,
    patientName: 'p',
    deviceSetupParameters: const {},
    diagnosisType: DiagnosisType.epilepsy,
    status: CaseStatus.inTreatment,
    initialEvaluation: '',
    treatmentPlan: '',
    createdAt: DateTime.now().subtract(const Duration(days: 30)),
    updatedAt: DateTime.now(),
  );

  @override
  Future<CaseModel?> fetchMyCase() async => _case;
  @override
  Future<List<SessionModel>> fetchMySessions() async => const [];
  @override
  Future<String?> fetchUnrecordedYesterday(int caseId) async => fails ? throw Exception('offline') : unrecorded;
  @override
  Future<void> answerNoSession({required int caseId, required String day}) async => noAnswers.add(day);
  @override
  Future<SessionModel> createSession(NewSessionPayload payload) async {
    sent.add(payload.toJson());
    return SessionModel(
      id: 1,
      caseId: 7,
      performedByName: '',
      sessionDate: DateTime.now(),
      deviceParameters: const {},
      doctorNotes: '',
      createdAt: DateTime.now(),
    );
  }
}

const _title = 'لم تقم بتسجيل جلسة يوم أمس';
const _yes = 'نعم، سجّلها بتاريخ أمس';
const _no = 'لا، لم أقم بجلسة أمس';
const _weekly = 'سؤال أسبوعي';

Future<void> _open(WidgetTester tester, _FakePatientRepository repo, {bool confirmed = true}) async {
  await tester.pumpWidget(ProviderScope(
    overrides: [
      authStateProvider.overrideWith(_FakeAuth.new),
      patientRepositoryProvider.overrideWithValue(repo),
      unreadByCaseProvider.overrideWith((ref) => Stream.value(const {})),
      caseAttacksProvider.overrideWith((ref, id) async => const []),
      caseAttackConfirmationsProvider.overrideWith((ref, id) async => [
            if (confirmed)
              AttackLogConfirmationModel(id: 1, caseId: 7, hadUnlogged: false, confirmedAt: DateTime.now()),
          ]),
    ],
    child: const MaterialApp(
      home: Directionality(textDirection: TextDirection.rtl, child: PatientHomeScreen()),
    ),
  ));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  testWidgets('yes: the end-session dialog, saved for the day the server named', (tester) async {
    final repo = _FakePatientRepository('2026-12-26');
    await _open(tester, repo);
    expect(find.text(_title), findsOneWidget);
    expect(find.text('هل قمت بجلسة يوم أمس ولم تسجلها؟'), findsOneWidget);
    await tester.tap(find.text(_yes));
    await tester.pumpAndSettle();
    expect(find.textContaining('جلسة يوم أمس'), findsOneWidget);
    final save = find.widgetWithText(FilledButton, 'حفظ جلسة أمس');
    expect(tester.widget<FilledButton>(save).onPressed, isNull); // the current is mandatory
    await tester.enterText(find.byType(TextField), '2100');
    await tester.pump();
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(repo.sent.single['for_date'], '2026-12-26');
    expect(repo.sent.single['stimulation_current'], '2100');
    expect(repo.noAnswers, isEmpty);
    // Today's session is still open
    expect(find.text('إنهاء الجلسة اليومية'), findsOneWidget);
  });

  testWidgets('no: stored on the server, no session', (tester) async {
    final repo = _FakePatientRepository('2026-12-26');
    await _open(tester, repo);
    await tester.tapAt(const Offset(5, 5)); // tapping outside does not close it
    await tester.pumpAndSettle();
    await tester.tap(find.text(_no));
    await tester.pumpAndSettle();
    expect(repo.noAnswers, ['2026-12-26']);
    expect(repo.sent, isEmpty);
    expect(find.text(_title), findsNothing);
  });

  testWidgets('not asked when the server says so or cannot be reached', (tester) async {
    await _open(tester, _FakePatientRepository(null));
    expect(find.text(_title), findsNothing);
    await _open(tester, _FakePatientRepository('2026-12-26')..fails = true);
    expect(find.text(_title), findsNothing);
  });

  testWidgets('yesterday comes before the weekly question', (tester) async {
    await _open(tester, _FakePatientRepository('2026-12-26'), confirmed: false);
    expect(find.text(_title), findsOneWidget);
    expect(find.text(_weekly), findsNothing);
    await tester.tap(find.text(_no));
    await tester.pumpAndSettle();
    expect(find.text(_weekly), findsOneWidget);
  });

  testWidgets("today's session is sent without a date to save it on", (tester) async {
    final repo = _FakePatientRepository(null);
    await _open(tester, repo);
    await tester.tap(find.text('إنهاء الجلسة اليومية'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '2100');
    await tester.pump();
    await tester.tap(find.text('إنهاء الجلسة'));
    await tester.pumpAndSettle();
    expect(repo.sent.single.containsKey('for_date'), isFalse);
    expect(baghdadDayOf(DateTime.now()), baghdadToday());
  });
}
