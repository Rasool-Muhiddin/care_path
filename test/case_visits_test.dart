import 'dart:convert';

import 'package:axon/core/attacks/attack_repository.dart';
import 'package:axon/core/network/api_client.dart';
import 'package:axon/core/time/baghdad_time.dart';
import 'package:axon/core/widgets/auto_direction.dart';
import 'package:axon/features/chat/logic/chat_notifier.dart';
import 'package:axon/features/doctor/doctor_providers.dart';
import 'package:axon/features/doctor/models/case_model.dart';
import 'package:axon/features/doctor/screens/case_details_screen.dart';
import 'package:axon/features/engineer/engineer_providers.dart';
import 'package:axon/features/engineer/screens/engineer_patient_details_screen.dart';
import 'package:axon/features/visits/case_visit_model.dart';
import 'package:axon/features/visits/visit_repository.dart';
import 'package:axon/features/visits/visits_screen.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

final _case = CaseModel.fromJson({
  'id': 7,
  'patient': 1,
  'patient_name': 'Sara Ali',
  'diagnosis_type': 'migraine',
  'status': 'in_treatment',
  'created_at': '2026-01-01T10:00:00Z',
  'updated_at': '2026-01-01T10:00:00Z',
});

Map<String, dynamic> _json(int number, String date, {bool canEdit = true, String sideEffects = ''}) => {
      'id': 100 + number,
      'case': 7,
      'visit_number': number,
      'visit_date': date,
      'current_medications': 'Medication $number',
      'new_symptoms': '',
      'medical_condition_changes': '',
      'side_effects': sideEffects,
      'created_by': 2,
      'created_by_name': 'Dr. Zainab',
      'can_edit': canEdit,
    };

/// Answers like the server: newest date first, filtered by number / date.
class _FakeRepository extends VisitRepository {
  _FakeRepository(this.rows) : super(ApiClient(onSessionExpired: () {}));
  final List<Map<String, dynamic>> rows;
  final sent = <Map<String, dynamic>>[];
  Object? saveError;

  @override
  Future<VisitPage> fetchVisits(VisitQuery query) async {
    final all = rows.map(CaseVisitModel.fromJson).toList()
      ..sort((a, b) => b.visitDate.compareTo(a.visitDate) * 1000 + b.visitNumber.compareTo(a.visitNumber));
    if (query.number == null && query.date == null) return VisitPage(all.length, all.take(1).toList());
    final found = all
        .where((v) => query.number != null ? v.visitNumber == query.number : v.visitDate == query.date)
        .toList();
    return VisitPage(found.length, found);
  }

  @override
  Future<CaseVisitModel> createVisit(int caseId, VisitPayload payload) async {
    if (saveError != null) throw saveError!;
    sent.add({'case': caseId, ...payload.toJson()});
    rows.add({..._json(rows.length + 1, ''), ...payload.toJson()});
    return CaseVisitModel.fromJson(rows.last);
  }

  @override
  Future<CaseVisitModel> updateVisit(int visitId, VisitPayload payload) async {
    sent.add({'id': visitId, ...payload.toJson()});
    final i = rows.indexWhere((r) => r['id'] == visitId);
    rows[i] = {...rows[i], ...payload.toJson()};
    return CaseVisitModel.fromJson(rows[i]);
  }
}

List<Map<String, dynamic>> get _threeVisits => [
      _json(1, '2026-03-01'),
      _json(2, '2026-05-01', sideEffects: 'غثيان خفيف.'),
      _json(3, '2026-04-01', canEdit: false), // entered late for an earlier day
    ];

Future<_FakeRepository> _pump(WidgetTester tester, Widget screen, List<Map<String, dynamic>> rows) async {
  tester.view.physicalSize = const Size(800, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final repository = _FakeRepository(rows);
  await tester.pumpWidget(ProviderScope(
    overrides: [
      visitRepositoryProvider.overrideWithValue(repository),
      caseAttacksProvider.overrideWith((ref, id) async => []),
      caseSessionsProvider.overrideWith((ref, id) async => []),
      engineerCaseSessionsProvider.overrideWith((ref, id) async => []),
      unreadByCaseProvider.overrideWith((ref) => Stream.value({})),
    ],
    child: MaterialApp(
      locale: const Locale('ar'),
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: screen,
    ),
  ));
  await tester.pumpAndSettle();
  return repository;
}

Widget _doctorVisits() => VisitsScreen(caseModel: _case, canCreate: true);

Future<void> _searchNumber(WidgetTester tester, String text) async {
  await tester.enterText(find.byType(TextField), text);
  await tester.pump(const Duration(milliseconds: 500));
  await tester.pumpAndSettle();
}

Finder _input(VisitField field) => find.byKey(ValueKey(field));

/// Records the request and answers with a fixed page.
class _Adapter implements HttpClientAdapter {
  Uri? uri;
  @override
  Future<ResponseBody> fetch(RequestOptions options, _, __) async {
    uri = options.uri;
    return ResponseBody.fromString(
      jsonEncode({'count': 3, 'next': null, 'results': [_json(2, '2026-05-01')]}),
      200,
      headers: {Headers.contentTypeHeader: [Headers.jsonContentType]},
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  test('requests: latest visit, by number, by date', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final adapter = _Adapter();
    final client = ApiClient(onSessionExpired: () {})
      ..raw.interceptors.clear()
      ..raw.httpClientAdapter = adapter;
    final repository = VisitRepository(client);

    final page = await repository.fetchVisits(latestVisitQuery(7));
    expect(adapter.uri!.path, '/api/case-visits/');
    expect(adapter.uri!.queryParameters, {'case': '7', 'page_size': '1'});
    expect((page.total, page.visits.single.visitNumber), (3, 2));
    expect(page.visits.single.visitDate, DateTime.utc(2026, 5, 1));

    await repository.fetchVisits((caseId: 7, number: 4, date: null));
    expect(adapter.uri!.queryParameters['visit_number'], '4');
    await repository.fetchVisits((caseId: 7, number: null, date: DateTime.utc(2026, 5, 1)));
    expect(adapter.uri!.queryParameters['date'], '2026-05-01');
  });

  test('directionOf: first letter decides', () {
    expect(directionOf('أ.د. امير'), TextDirection.rtl);
    expect(directionOf('50 ملغم Topiramate'), TextDirection.rtl);
    expect(directionOf('Topiramate ملغم'), TextDirection.ltr);
    expect(directionOf('— 12'), TextDirection.ltr);
  });

  testWidgets('doctor case screen: entry shows count and latest date, opens visits', (tester) async {
    await _pump(tester, CaseDetailsScreen(caseModel: _case), _threeVisits);
    expect(find.text('3 visits • Latest: 2026/05/01'), findsOneWidget);
    expect(tester.getTopLeft(find.text('Visits')).dy, lessThan(tester.getTopLeft(find.text('Case Summary')).dy));
    await tester.tap(find.text('Visits'));
    await tester.pumpAndSettle();
    expect(find.text('Visit #2'), findsOneWidget);
    expect(find.text('New Visit'), findsOneWidget);
  });

  testWidgets('engineer: same screen, read-only', (tester) async {
    await _pump(tester, EngineerPatientDetailsScreen(caseModel: _case), [_json(1, '2026-03-01')]);
    expect(find.text('1 visit • Latest: 2026/03/01'), findsOneWidget);
    await tester.tap(find.text('Visits'));
    await tester.pumpAndSettle();
    expect(find.text('Visit #1'), findsOneWidget);
    expect(find.text('New Visit'), findsNothing);
    expect(find.byTooltip('Edit visit'), findsNothing);
  });

  testWidgets('only the latest visit is shown, with all details', (tester) async {
    await _pump(tester, _doctorVisits(), _threeVisits);
    expect(find.textContaining('Visit #'), findsOneWidget);
    for (final text in ['Latest visit', 'Visit #2', '2026/05/01', 'Dr. Zainab', 'Medication 2', 'غثيان خفيف.']) {
      expect(find.text(text), findsOneWidget, reason: text);
    }
    for (final field in VisitField.values) {
      expect(find.text(field.label), findsOneWidget);
    }
    expect(tester.widget<Text>(find.text('غثيان خفيف.')).textDirection, TextDirection.rtl);
  });

  testWidgets('search by number, not found, clear returns to the latest', (tester) async {
    await _pump(tester, _doctorVisits(), _threeVisits);
    await _searchNumber(tester, '1');
    expect(find.text('Visit #1'), findsOneWidget);
    expect(find.text('Visit #2'), findsNothing);
    expect(find.text('Latest visit'), findsNothing);
    await _searchNumber(tester, '9');
    expect(find.text('No visit found'), findsOneWidget);
    await tester.tap(find.byTooltip('Clear search'));
    await tester.pumpAndSettle();
    expect(find.text('Visit #2'), findsOneWidget);
    expect(find.text('Latest visit'), findsOneWidget);
  });

  testWidgets('search by date', (tester) async {
    final today = baghdadToday();
    await _pump(tester, _doctorVisits(), [..._threeVisits, _json(4, visitDateToApi(today)), _json(5, visitDateToApi(today))]);
    await tester.tap(find.byTooltip('Search by date'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK')); // today
    await tester.pumpAndSettle();
    expect(find.text('Visit #4'), findsOneWidget);
    expect(find.text('Visit #5'), findsOneWidget);
    await tester.tap(find.byTooltip('Clear search'));
    await tester.pumpAndSettle();
    expect(find.text('Visit #4'), findsNothing);
  });

  testWidgets('edit only on visits the doctor created', (tester) async {
    final repository = await _pump(tester, _doctorVisits(), _threeVisits);
    await _searchNumber(tester, '3');
    expect(find.byTooltip('Edit visit'), findsNothing);
    await _searchNumber(tester, '1');
    await tester.tap(find.byTooltip('Edit visit'));
    await tester.pumpAndSettle();
    expect(find.text('Edit Visit #1'), findsOneWidget);
    expect(find.text('2026/03/01'), findsOneWidget);
    await tester.enterText(_input(VisitField.newSymptoms), ' Dizziness ');
    await tester.pump();
    await tester.tap(find.text('Save Changes'));
    await tester.pumpAndSettle();
    expect(repository.sent.single, {
      'id': 101,
      'visit_date': '2026-03-01',
      'current_medications': 'Medication 1',
      'new_symptoms': 'Dizziness',
      'medical_condition_changes': '',
      'side_effects': '',
    });
    // Still showing the edited visit, although it is not the latest
    expect(find.text('Visit #1'), findsOneWidget);
    expect(find.text('Dizziness'), findsOneWidget);
  });

  testWidgets('empty state, then a new visit dated today', (tester) async {
    final repository = await _pump(tester, _doctorVisits(), []);
    expect(find.textContaining('No visits yet.'), findsOneWidget);
    await tester.tap(find.text('New Visit'));
    await tester.pumpAndSettle();
    expect(find.text(formatVisitDate(baghdadToday())), findsOneWidget);

    await tester.tap(find.text('Save Visit'));
    await tester.pumpAndSettle();
    expect(find.text('Fill in at least one of the four fields.'), findsOneWidget);
    expect(repository.sent, isEmpty);

    await tester.enterText(_input(VisitField.sideEffects), 'Mild headache');
    repository.saveError = ApiException('offline');
    await tester.tap(find.text('Save Visit'));
    await tester.pumpAndSettle();
    expect(find.text('offline'), findsOneWidget);
    expect(find.text('Mild headache'), findsOneWidget); // nothing typed is lost

    repository.saveError = null;
    await tester.tap(find.text('Save Visit'));
    await tester.pumpAndSettle();
    expect(repository.sent.single['case'], 7);
    expect(repository.sent.single['visit_date'], visitDateToApi(baghdadToday()));
    expect(repository.sent.single['side_effects'], 'Mild headache');
    expect(find.text('Visit #1'), findsOneWidget);
    expect(find.text('Latest visit'), findsOneWidget);
  });

  testWidgets('leaving the form with typed text asks first', (tester) async {
    await _pump(tester, _doctorVisits(), _threeVisits);
    await tester.tap(find.text('New Visit'));
    await tester.pumpAndSettle();
    await tester.enterText(_input(VisitField.newSymptoms), 'x');
    await tester.pump();
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.text('Discard changes?'), findsOneWidget);
    await tester.tap(find.text('Keep editing'));
    await tester.pumpAndSettle();
    expect(find.text('Save Visit'), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Discard'));
    await tester.pumpAndSettle();
    expect(find.text('Visit #2'), findsOneWidget);
  });
}
