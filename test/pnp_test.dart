import 'package:axon/core/auth/auth_state.dart';
import 'package:axon/core/auth/user_model.dart';
import 'package:axon/core/network/api_client.dart';
import 'package:axon/core/permissions/user_role.dart';
import 'package:axon/core/time/baghdad_time.dart';
import 'package:axon/core/widgets/session_calendar.dart';
import 'package:axon/features/chat/logic/chat_notifier.dart';
import 'package:axon/features/diagnoses/patient_home_gate.dart';
import 'package:axon/features/doctor/data/doctor_repository.dart';
import 'package:axon/features/doctor/doctor_providers.dart';
import 'package:axon/features/doctor/models/case_model.dart';
import 'package:axon/features/doctor/models/device_model.dart';
import 'package:axon/features/doctor/models/patient_model.dart';
import 'package:axon/features/doctor/screens/add_case_screen.dart';
import 'package:axon/features/doctor/screens/edit_case_sheet.dart';
import 'package:axon/features/patient/data/patient_repository.dart';
import 'package:axon/features/patient/models/session_model.dart';
import 'package:axon/features/patient/patient_providers.dart';
import 'package:axon/features/pnp/models/pnp_details.dart';
import 'package:axon/features/pnp/pnp_repository.dart';
import 'package:axon/features/pnp/screens/pnp_patient_home_screen.dart';
import 'package:axon/features/pnp/screens/pnp_staff_details.dart';
import 'package:axon/features/pnp/widgets/severity_slider.dart';
import 'package:axon/features/pnp/widgets/symptom_progress.dart';
import 'package:axon/features/pnp/widgets/toggle_chip.dart';
import 'package:dio/dio.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/pnp_data.dart';

final _client = ApiClient(onSessionExpired: () {});

class _FakeAuth extends AuthNotifier {
  _FakeAuth(this.role);
  final UserRole role;
  @override
  AuthStatus build() => AuthAuthenticated(UserModel(id: 2, username: 'user', email: '', role: role));
}

class _FakePatientRepository extends PatientRepository {
  _FakePatientRepository() : super(_client);
  final saved = <Map<String, dynamic>>[];
  bool fails = false;

  @override
  Future<SessionModel> createSession(NewSessionPayload payload) async {
    if (fails) throw ApiException('لا يوجد اتصال');
    saved.add(payload.toJson()..remove('session_date'));
    return pnpSession(0, minutes: payload.durationMinutes!);
  }
}

class _FakePnpRepository extends PnpRepository {
  _FakePnpRepository() : super(_client);
  final saved = <int, Map<PnpSymptom, int>>{};

  @override
  Future<void> saveCheckIn(int sessionId, Map<PnpSymptom, int> ratings) async => saved[sessionId] = {...ratings};
}

class _FakeDoctorRepository extends DoctorRepository {
  _FakeDoctorRepository() : super(_client);
  final created = <Map<String, dynamic>>[];
  final updated = <Map<String, dynamic>>[];

  @override
  Future<CaseModel> createCase(NewCasePayload payload) async {
    created.add(payload.toJson());
    return pnpCase();
  }

  @override
  Future<CaseModel> updateCase(int caseId, CaseUpdatePayload payload) async {
    updated.add(payload.toJson());
    return pnpCase(planned: payload.totalSessionsPlanned ?? 10, status: payload.status.apiValue);
  }
}

void _size(WidgetTester tester) {
  tester.view.physicalSize = const Size(900, 5000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

typedef _Patient = ({_FakePatientRepository sessions, _FakePnpRepository pnp, FakeTimerStore timer});

Future<_Patient> _pumpPatient(
  WidgetTester tester, {
  CaseModel? caseModel,
  List<SessionModel>? sessions,
  List<SymptomCheckIn>? checkIns,
  DateTime? startedAt,
}) async {
  _size(tester);
  final fakes = (sessions: _FakePatientRepository(), pnp: _FakePnpRepository(), timer: FakeTimerStore(startedAt));
  await tester.pumpWidget(ProviderScope(
    overrides: [
      authStateProvider.overrideWith(() => _FakeAuth(UserRole.patient)),
      myCaseProvider.overrideWith((ref) async => caseModel ?? pnpCase()),
      mySessionsProvider.overrideWith((ref) async => sessions ?? pnpSessions),
      symptomCheckInsProvider.overrideWith((ref, _) async => checkIns ?? pnpCheckIns),
      unreadByCaseProvider.overrideWith((ref) => Stream.value(const <int, int>{})),
      patientRepositoryProvider.overrideWithValue(fakes.sessions),
      pnpRepositoryProvider.overrideWithValue(fakes.pnp),
      sessionTimerStoreProvider.overrideWithValue(fakes.timer),
    ],
    child: const MaterialApp(
      home: Directionality(textDirection: TextDirection.rtl, child: PatientHomeGate()),
    ),
  ));
  await tester.pump();
  await tester.pump();
  await tester.pump();
  return fakes;
}

/// Not pumpAndSettle: the timer of a running session never settles
Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.tap(finder);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

Future<void> _removeScreen(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 10));
}

Future<_FakeDoctorRepository> _pumpDoctor(WidgetTester tester, Widget screen) async {
  _size(tester);
  final repository = _FakeDoctorRepository();
  Map<String, dynamic> device(String serial, List<String> treats) =>
      {'id': serial, 'serial_number': serial, 'device_type_name': 'T', 'status': 'active', 'treats': treats};
  await tester.pumpWidget(ProviderScope(
    overrides: [
      authStateProvider.overrideWith(() => _FakeAuth(UserRole.doctor)),
      doctorRepositoryProvider.overrideWithValue(repository),
      patientsListProvider.overrideWith((ref) async => [
            PatientModel.fromJson({'id': 1, 'username': 'sara', 'full_name': 'Sara Ali'}),
          ]),
      devicesListProvider.overrideWith((ref, _) async => [
            DeviceModel.fromJson(device('SN-1', ['migraine', 'epilepsy'])),
            DeviceModel.fromJson(device('HT-1', ['pnp'])),
          ]),
      myCasesProvider.overrideWith((ref) async => []),
      caseSessionsProvider.overrideWith((ref, _) async => pnpSessions),
      symptomCheckInsProvider.overrideWith((ref, _) async => pnpCheckIns),
    ],
    child: MaterialApp(home: screen),
  ));
  await tester.pumpAndSettle();
  return repository;
}

Future<void> _choose(WidgetTester tester, Finder field, String option) async {
  await tester.tap(field);
  await tester.pumpAndSettle();
  await tester.tap(find.text(option).last);
  await tester.pumpAndSettle();
}

Finder _dropdown<T>() => find.byWidgetPredicate((w) => w is DropdownButtonFormField<T>);
Finder _field(String hint) =>
    find.byWidgetPredicate((w) => w is TextField && w.decoration?.hintText == hint);

void main() {
  group('model', () {
    test('a case is read and written back', () {
      final json = pnpCaseJson();
      final d = CaseModel.fromJson(json).pnp!;
      expect(d.symptoms, {PnpSymptom.burning: 7, PnpSymptom.reducedSensation: 6, PnpSymptom.pain: 8, PnpSymptom.other: 4});
      expect(d.sitesLabel, 'Toes and feet, Lower back');
      expect((d.hba1c, d.weightKg, d.bmi), (8.4, 86, 29.1));
      final sent = Map.of(json['pnp'] as Map<String, dynamic>)
        ..removeWhere((k, _) => const {'bmi', 'expected_end_date', 'actual_end_date'}.contains(k));
      expect(d.toJson(), {...sent, 'weight_kg': '86', 'height_cm': '172'});
    });

    test('other diagnoses have none, and an unknown one is not taken for migraine', () {
      final c = CaseModel.fromJson({...pnpCaseJson(), 'diagnosis_type': 'migraine', 'pnp': null});
      expect(c.pnp, isNull);
      expect(DiagnosisType.fromApiValue('stroke'), DiagnosisType.unsupported);
      expect(DiagnosisType.header, 'migraine,epilepsy,pnp');
      expect(_client.raw.options.headers['X-Axon-Diagnoses'], DiagnosisType.header);
    });

    test('expected end, as in pnp/rules.py', () {
      final start = DateTime.utc(2027, 1, 2);
      for (final (total, perWeek, days) in [(1, 3, 0), (3, 3, 4), (4, 3, 7), (10, 3, 21), (10, 7, 9), (8, 1, 49)]) {
        expect(expectedEnd(start, total, perWeek), start.add(Duration(days: days)), reason: '$total at $perWeek');
      }
      expect(bodyMassIndex(80, 170).toStringAsFixed(1), '27.7');
    });

    test('before and latest', () {
      final h = SymptomHistory(pnpCase().pnp!, pnpSessions.reversed.toList(), pnpCheckIns);
      expect([for (final p in h.points) p.session.id], [109, 107, 104]);
      expect({for (final s in h.symptoms) s: h.change(s)},
          {PnpSymptom.burning: 0, PnpSymptom.reducedSensation: 0, PnpSymptom.pain: -5, PnpSymptom.other: 1});
      expect([changeLabel(-5), changeLabel(1), changeLabel(0), changeLabel(null)], ['−5', '+1', '0', '—']);
      expect(h.awaitingCheckIn, isNull);
    });

    test('the first message of a nested server error is shown', () {
      final options = RequestOptions();
      final error = DioException(
        requestOptions: options,
        response: Response(requestOptions: options, statusCode: 400, data: {
          'pnp': {'symptoms': ['Select at least one symptom.']},
        }),
      );
      expect(_client.mapError(error).message, 'Select at least one symptom.');
    });
  });

  group('patient', () {
    testWidgets('home: the course, my progress and a calendar, nothing about attacks or current', (tester) async {
      await _pumpPatient(tester);
      expect(find.byType(PnpPatientHomeScreen), findsOneWidget);
      expect(find.text('الجلسة 4 من 10'), findsOneWidget);
      expect(find.text('30%'), findsOneWidget);
      expect(find.text('تاريخ الانتهاء المتوقع: 2027/01/23'), findsOneWidget);
      expect(find.text('تحسّن بمقدار 5'), findsOneWidget); // pain 8 -> 3
      expect(find.text('ازداد بمقدار 1'), findsOneWidget);
      expect(find.byType(SessionCalendar), findsOneWidget);
      expect(find.textContaining('نوب'), findsNothing);
      expect(find.textContaining('تيار'), findsNothing);
      expect(find.byType(Dialog), findsNothing); // no question about yesterday
      await _removeScreen(tester);
    });

    testWidgets('start, end, check-in', (tester) async {
      final fakes = await _pumpPatient(tester, startedAt: DateTime.now().subtract(const Duration(minutes: 28)));
      expect(find.textContaining('28:'), findsOneWidget);
      await _tap(tester, find.text('إنهاء الجلسة'));
      expect(fakes.sessions.saved, [{'case': 7, 'duration_minutes': 28}]);
      expect(fakes.timer.startedAt, isNull);

      // One slider per symptom of this patient, at the latest rating
      final sliders = tester.widgetList<SeveritySlider>(find.byType(SeveritySlider));
      expect([for (final s in sliders) s.value], [7, 6, 3, 5]);
      expect(find.text('شدة الألم الآن'), findsOneWidget);
      expect(find.text('شدة «برودة مستمرة في القدمين» الآن'), findsOneWidget);
      expect(find.text('شدة الخدر الآن'), findsNothing);
      sliders.elementAt(2).onChanged!(2);
      await tester.pump();
      await _tap(tester, find.text('حفظ التقييم'));
      expect(fakes.pnp.saved, {
        100: {PnpSymptom.burning: 7, PnpSymptom.reducedSensation: 6, PnpSymptom.pain: 2, PnpSymptom.other: 5},
      });
      expect(find.byType(Dialog), findsNothing);
      await _removeScreen(tester);
    });

    testWidgets('a session under five minutes is confirmed first', (tester) async {
      final fakes = await _pumpPatient(tester);
      await _tap(tester, find.text('بدء الجلسة'));
      expect(fakes.timer.startedAt, isNotNull);
      await _tap(tester, find.text('إنهاء الجلسة'));
      expect(find.text('الجلسة قصيرة'), findsOneWidget);
      await _tap(tester, find.text('لا، متابعة'));
      expect(fakes.sessions.saved, isEmpty);
      expect(find.text('إنهاء الجلسة'), findsOneWidget); // still running
      await _tap(tester, find.text('إنهاء الجلسة'));
      await _tap(tester, find.text('نعم، إنهاء الجلسة'));
      expect(fakes.sessions.saved.single['duration_minutes'], 1);
      await _tap(tester, find.text('تخطّي'));
      expect(fakes.pnp.saved, isEmpty);
      await _removeScreen(tester);
    });

    testWidgets('cancelling saves nothing', (tester) async {
      final fakes = await _pumpPatient(tester, startedAt: DateTime.now().subtract(const Duration(minutes: 10)));
      await _tap(tester, find.text('إلغاء الجلسة'));
      await _tap(tester, find.text('نعم، إلغاء الجلسة'));
      expect(fakes.sessions.saved, isEmpty);
      expect(fakes.timer.startedAt, isNull);
      expect(find.text('بدء الجلسة'), findsOneWidget);
      await _removeScreen(tester);
    });

    testWidgets('after a network error the same duration is tried again', (tester) async {
      final fakes = await _pumpPatient(tester, startedAt: DateTime.now().subtract(const Duration(minutes: 20)));
      fakes.sessions.fails = true;
      await _tap(tester, find.text('إنهاء الجلسة'));
      expect(fakes.timer.startedAt, isNotNull);
      fakes.sessions.fails = false;
      await _tap(tester, find.text('إعادة محاولة الحفظ'));
      expect(fakes.sessions.saved.single['duration_minutes'], 20);
      await _tap(tester, find.text('تخطّي'));
      await _removeScreen(tester);
    });

    testWidgets('a timer forgotten yesterday is saved on that day with 60 minutes', (tester) async {
      final yesterday = baghdadToday().subtract(const Duration(days: 1));
      final fakes = await _pumpPatient(tester,
          startedAt: fromBaghdadWallTime(yesterday.year, yesterday.month, yesterday.day, 1));
      expect(find.text('60:00'), findsOneWidget);
      await _tap(tester, find.text('إنهاء الجلسة'));
      expect(fakes.sessions.saved, [{'case': 7, 'duration_minutes': 60, 'for_date': apiDay(yesterday)}]);
      await _tap(tester, find.text('تخطّي'));
      await _removeScreen(tester);
    });

    testWidgets('an older timer is dropped with a message', (tester) async {
      final fakes = await _pumpPatient(tester, startedAt: DateTime.now().subtract(const Duration(days: 3)));
      await tester.pump();
      expect(find.textContaining('لم تُحفظ جلسة'), findsOneWidget);
      expect(fakes.timer.startedAt, isNull);
      expect(find.text('بدء الجلسة'), findsOneWidget);
      await _removeScreen(tester);
    });

    testWidgets('yesterday, with its duration', (tester) async {
      final fakes = await _pumpPatient(tester);
      await _tap(tester, find.text('تسجيل جلسة أجريتها يوم أمس'));
      await tester.enterText(find.byType(TextField), '٧٠');
      await _tap(tester, find.text('حفظ الجلسة'));
      expect(find.textContaining('من 1 إلى 60'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '٤٥');
      await _tap(tester, find.text('حفظ الجلسة'));
      final yesterday = apiDay(baghdadToday().subtract(const Duration(days: 1)));
      expect(fakes.sessions.saved, [{'case': 7, 'duration_minutes': 45, 'for_date': yesterday}]);
      await _tap(tester, find.text('تخطّي'));
      await _removeScreen(tester);
    });

    testWidgets('not offered: yesterday when recorded or before registration, a second session today', (tester) async {
      await _pumpPatient(tester, sessions: [pnpSession(1), pnpSession(0)], checkIns: const []);
      expect(find.text('تسجيل جلسة أجريتها يوم أمس'), findsNothing);
      expect(find.text('بدء الجلسة'), findsNothing);
      expect(find.text('الجلسة 2 من 10'), findsOneWidget);
      // Skipped or closed by mistake: still possible today
      expect(find.text('تقييم الأعراض بعد الجلسة'), findsOneWidget);
      await _removeScreen(tester);

      await _pumpPatient(tester, caseModel: pnpCase(registeredDaysAgo: 0), sessions: const [], checkIns: const []);
      expect(find.text('تسجيل جلسة أجريتها يوم أمس'), findsNothing);
      expect(find.text('بدء الجلسة'), findsOneWidget);
      expect(find.textContaining('يظهر تقدّمك هنا'), findsOneWidget);
      await _removeScreen(tester);
    });

    testWidgets('no session after the planned ones or on a closed case', (tester) async {
      for (final (c, text) in [
        (pnpCase(planned: 3), 'أكملت كل الجلسات المقررة'),
        (pnpCase(status: 'closed'), 'تم إغلاق حالتك'),
      ]) {
        await _pumpPatient(tester, caseModel: c);
        expect(find.textContaining(text), findsOneWidget);
        expect(find.text('بدء الجلسة'), findsNothing);
        await _removeScreen(tester);
      }
    });
  });

  group('doctor', () {
    testWidgets('new PNP case: its fields and devices only, and what is sent', (tester) async {
      final repository = await _pumpDoctor(tester, const AddCaseScreen());
      await _choose(tester, _dropdown<PatientModel>(), 'Sara Ali');
      await tester.enterText(_field('Years, e.g. 35'), '58');
      await _choose(tester, _dropdown<Gender>(), 'Male');
      await _choose(tester, _dropdown<DeviceModel>(), 'SN-1 — T');

      expect(find.text('Average attacks / month'), findsOneWidget);
      expect(find.text('Affected Sites'), findsNothing);
      await _choose(tester, _dropdown<DiagnosisType>(), 'Peripheral Neuropathy (PNP)');
      for (final gone in ['Average attacks / month', 'Seizure Type', 'Current medications', 'Symptoms']) {
        expect(find.text(gone), findsNothing, reason: gone);
      }
      await tester.tap(_dropdown<DeviceModel>());
      await tester.pumpAndSettle();
      expect(find.text('SN-1 — T'), findsNothing); // also no longer selected
      await tester.tap(find.text('HT-1 — T').last);
      await tester.pumpAndSettle();

      await tester.tap(find.text('Save Case'));
      await tester.pumpAndSettle();
      expect(repository.created, isEmpty);
      expect(find.text('Please select at least one symptom'), findsOneWidget);

      await _choose(tester, _dropdown<NeuropathyType?>(), 'Chemotherapy-induced peripheral neuropathy (CIPN)');
      await tester.tap(find.widgetWithText(ToggleChip, 'Legs'));
      await tester.tap(find.widgetWithText(ToggleChip, 'Pain'));
      await tester.pumpAndSettle();
      tester.widget<SeveritySlider>(find.byType(SeveritySlider)).onChanged!(8);
      await tester.tap(find.widgetWithText(ToggleChip, 'Others').last);
      await tester.pumpAndSettle();
      await tester.enterText(_field('Describe the symptom'), 'Cold feet');
      await tester.enterText(_field('e.g. 10'), '10');
      await tester.enterText(_field('e.g. 3'), '3');
      await tester.enterText(_field('e.g. 80'), '61,5');
      await tester.enterText(_field('e.g. 170'), '160');
      await tester.enterText(_field('e.g. Paclitaxel'), 'Paclitaxel');
      await tester.pumpAndSettle();
      expect(find.text('24.0'), findsOneWidget); // BMI
      expect(find.text(dayLabel(expectedEnd(baghdadToday(), 10, 3))), findsOneWidget);
      expect(find.text('Kidney dialysis'), findsNothing);

      await tester.tap(find.text('Save Case'));
      await tester.pumpAndSettle();
      final sent = repository.created.single;
      expect(sent['diagnosis_type'], 'pnp');
      expect(sent['disease_type'], 'cipn');
      expect(sent['device'], 'HT-1');
      expect(sent['total_sessions_planned'], 10);
      expect(sent.keys, isNot(contains('seizure_type_colors')));
      expect(sent['symptoms'], '');
      expect(sent['pnp'], {
        'affected_sites': ['legs'],
        'affected_sites_other': '',
        'symptoms': {'pain': 8, 'other': 5},
        'symptoms_other': 'Cold feet',
        'session_duration_minutes': 30,
        'sessions_per_week': 3,
        'start_date': apiDay(baghdadToday()),
        'diabetes_type': '',
        'diabetes_duration_years': null,
        'hba1c': null,
        'weight_kg': '61.5',
        'height_cm': '160',
        'medications': <String>[],
        'medications_other': '',
        'on_dialysis': null,
        'chemotherapy_agent': 'Paclitaxel',
      });
    });

    testWidgets('edit keeps the stored values and sends the PNP fields', (tester) async {
      final repository = await _pumpDoctor(
        tester,
        Builder(
          builder: (context) => Scaffold(
            body: TextButton(onPressed: () => showEditCaseSheet(context, pnpCase()), child: const Text('open')),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.text('Seizure Type'), findsNothing);
      expect(tester.widget<FilledButton>(find.byType(FilledButton)).onPressed, isNull); // nothing changed yet
      await tester.enterText(_field('e.g. 10'), '12');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save Changes'));
      await tester.pumpAndSettle();
      final sent = repository.updated.single;
      expect(sent['total_sessions_planned'], 12);
      expect(sent['disease_type'], 'diabetic');
      expect(sent['pnp'], pnpCase().pnp!.toJson());
    });

    Widget details(CaseModel c, {ValueChanged<CaseModel>? onChanged}) => Scaffold(
          body: SingleChildScrollView(
            child: PnpStaffDetails(caseModel: c, sessionsProvider: caseSessionsProvider(7), onChanged: onChanged),
          ),
        );

    testWidgets('chart: a line per symptom, its toggle, the numbers of a tapped session', (tester) async {
      await _pumpDoctor(tester, details(pnpCase()));
      LineChartData chart() => tester.widget<LineChart>(find.byType(LineChart)).data;
      expect(chart().lineBarsData.length, 4);
      final pain = chart().lineBarsData[2];
      expect(pain.color, SymptomProgressChart.colors[PnpSymptom.pain]);
      expect([for (final s in pain.spots) (s.x, s.y)], [(0, 8), (1, 7), (3, 3)]); // 2: skipped

      await tester.tap(find.widgetWithText(ToggleChip, 'Burning'));
      await tester.pumpAndSettle();
      expect([for (final l in chart().lineBarsData) l.color], isNot(contains(SymptomProgressChart.colors[PnpSymptom.burning])));
      expect(chart().lineBarsData[1].color, pain.color); // the others keep their colors

      final box = tester.getRect(find.byType(LineChart));
      // The right end of the plot is the latest session: pain 3
      await tester.tapAt(Offset(box.right - box.width / 4 / 2, box.top + 150));
      await tester.pumpAndSettle();
      expect(find.textContaining('Session 3 · '), findsOneWidget);
      expect(find.text('−5'), findsOneWidget);
    });

    testWidgets('course completed: add sessions or close, for the doctor only', (tester) async {
      CaseModel? saved;
      final repository = await _pumpDoctor(tester, details(pnpCase(planned: 3), onChanged: (c) => saved = c));
      expect(find.text('Course completed'), findsOneWidget);
      await tester.tap(find.text('Add sessions'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '98');
      await tester.tap(find.text('Add'));
      await tester.pumpAndSettle();
      expect(find.text('Enter a number from 1 to 97'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '5');
      await tester.tap(find.text('Add'));
      await tester.pumpAndSettle();
      expect(repository.updated.single['total_sessions_planned'], 8);
      expect(saved!.totalSessionsPlanned, 8);

      await tester.tap(find.text('Close case'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Close case').last);
      await tester.pumpAndSettle();
      expect(repository.updated.last['status'], 'closed');

      await _pumpDoctor(tester, details(pnpCase(planned: 3))); // engineer
      expect(find.text('Course completed'), findsOneWidget);
      expect(find.text('Add sessions'), findsNothing);
    });

    testWidgets('sessions: durations in the list and on a day, no current', (tester) async {
      await _pumpDoctor(tester, details(pnpCase()));
      expect(find.text('27 min'), findsOneWidget);
      expect(find.text('3 of 10 planned'), findsOneWidget);
      expect(find.textContaining('urrent (µA)'), findsNothing);
      expect(find.textContaining('ttack'), findsNothing);
    });
  });
}
