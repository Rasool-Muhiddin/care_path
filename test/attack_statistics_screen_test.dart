import 'package:axon/core/attacks/attack_models.dart';
import 'package:axon/core/attacks/attack_repository.dart';
import 'package:axon/core/attacks/attack_stats.dart';
import 'package:axon/core/attacks/attack_type.dart';
import 'package:axon/core/time/baghdad_time.dart';
import 'package:axon/core/widgets/attack_type_badge.dart';
import 'package:axon/core/widgets/sessions_vs_attacks_chart.dart';
import 'package:axon/features/attack_stats/attack_statistics_screen.dart';
import 'package:axon/features/doctor/models/case_model.dart';
import 'package:axon/features/doctor/models/seizure_type.dart';
import 'package:axon/features/patient/models/session_model.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

final _now = DateTime.now();
final _today = baghdadToday();
DateTime _daysAgo(int days, [int hour = 12]) {
  final d = _today.subtract(Duration(days: days));
  return fromBaghdadWallTime(d.year, d.month, d.day, hour);
}

final _case = CaseModel(
  id: 7,
  patientId: 1,
  patientName: 'Sara',
  deviceSetupParameters: const {},
  diagnosisType: DiagnosisType.migraine,
  status: CaseStatus.inTreatment,
  monthlyEpisodeCount: 8,
  episodeDurationMinutes: 240,
  initialEvaluation: '',
  treatmentPlan: '',
  createdAt: _daysAgo(150),
  updatedAt: _now,
);

final _epilepsy = CaseModel(
  id: 7,
  patientId: 1,
  patientName: 'Sara',
  deviceSetupParameters: const {},
  diagnosisType: DiagnosisType.epilepsy,
  status: CaseStatus.inTreatment,
  monthlyEpisodeCount: 8,
  episodeDurationMinutes: 240,
  initialEvaluation: '',
  treatmentPlan: '',
  createdAt: _daysAgo(150),
  updatedAt: _now,
  seizureColors: const {SeizureType.generalizedTc: SeverityColor.black, SeizureType.typicalAbsence: SeverityColor.green},
);

final _sessions = [
  for (final d in [40, 39, 38])
    SessionModel(
      id: d,
      caseId: 7,
      performedByName: '',
      sessionDate: _daysAgo(d),
      deviceParameters: const {},
      doctorNotes: '',
      createdAt: _daysAgo(d),
    ),
];

AttackEventModel _attack(int id, int daysAgo, {int severity = 6, bool medication = false}) => AttackEventModel(
      id: id,
      caseId: 7,
      occurredAt: _daysAgo(daysAgo),
      timeIsApproximate: false,
      durationSeconds: 3 * 3600,
      severity: severity,
      tookMedication: medication,
      createdAt: _daysAgo(daysAgo, 15),
    );

final _testSessionsProvider = FutureProvider.autoDispose<List<SessionModel>>((ref) async => _sessions);

Widget _app(Widget child) => ProviderScope(
      overrides: [
        caseAttacksProvider(7).overrideWith((ref) async => [
              _attack(1, 120), // outside the default 3-month window
              _attack(2, 2, severity: 4, medication: true),
              _attack(3, 1, severity: 8),
            ]),
        caseAttackConfirmationsProvider(7).overrideWith((ref) async => const <AttackLogConfirmationModel>[]),
      ],
      child: MaterialApp(home: Scaffold(body: child)),
    );

void main() {
  testWidgets('statistics screen defaults to the last 3 months and has no lists', (tester) async {
    tester.view.physicalSize = const Size(1080, 4000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(_app(
      AttackStatisticsScreen(caseModel: _case, sessionsProvider: _testSessionsProvider),
    ));
    await tester.pumpAndSettle();

    // Last 3 months: only the 2 recent attacks.
    expect(find.text('Last 3 months'), findsOneWidget);
    expect(find.text('Attacks'), findsWidgets);
    expect(find.text('Sessions vs attacks'), findsOneWidget);
    expect(find.text('1 of 2 attacks'), findsOneWidget);
    expect(find.textContaining('Attacks by seizure type'), findsNothing); // migraine
    expect(find.textContaining('nclassified'), findsNothing);
    expect(find.text('Current vs attacks'), findsOneWidget);
    expect(find.text('6.0 / 10'), findsOneWidget);
    expect(find.text('Attack log'), findsNothing);
    // Baseline 8 / month, shown per selected period (weekly = 8 × 12 / 52).
    expect(find.text('Baseline (before treatment): 1.85 / week'), findsOneWidget);
    await tester.tap(find.text('Monthly'));
    await tester.pumpAndSettle();
    expect(find.text('Baseline (before treatment): 8 / month'), findsOneWidget);

    await tester.tap(find.text('All time'));
    await tester.pumpAndSettle();
    expect(find.text('1 of 3 attacks'), findsOneWidget);
    await tester.tap(find.text('Yearly'));
    await tester.pumpAndSettle();
    expect(find.text('Baseline (before treatment): 96 / year'), findsOneWidget);
  });

  test('baseline converts the monthly rate per period and is hidden when unknown', () {
    expect(SessionsVsAttacksChart.baselineFor(4, StatsGranularity.weekly), closeTo(0.923, 0.001));
    expect(SessionsVsAttacksChart.baselineFor(4, StatsGranularity.monthly), 4);
    expect(SessionsVsAttacksChart.baselineFor(4, StatsGranularity.yearly), 48);
    expect(SessionsVsAttacksChart.baselineFor(null, StatsGranularity.monthly), isNull);
    expect(SessionsVsAttacksChart.baselineFor(0, StatsGranularity.monthly), isNull);
  });

  test('monthly/weekly axis labels put the year on a second line only when it changes', () {
    final analysis = AttackAnalysis(
      caseCreatedAt: DateTime.utc(2025, 11, 1),
      sessions: const [],
      attacks: const [],
      confirmations: const [],
      today: DateTime.utc(2026, 3, 15),
    );
    final months = analysis.periods(DateTime.utc(2025, 11, 1), DateTime.utc(2026, 3, 16), StatsGranularity.monthly);
    expect(
      [for (var i = 0; i < months.length; i++) SessionsVsAttacksChart.periodLabel(months, i, StatsGranularity.monthly)],
      ['Nov\n2025', 'Dec', 'Jan\n2026', 'Feb', 'Mar'],
    );
    final weeks = analysis.periods(DateTime.utc(2025, 12, 20), DateTime.utc(2026, 1, 10), StatsGranularity.weekly);
    final weekLabels = [
      for (var i = 0; i < weeks.length; i++) SessionsVsAttacksChart.periodLabel(weeks, i, StatsGranularity.weekly),
    ];
    expect(weekLabels.first, endsWith('\n2025'));
    expect(weekLabels.where((l) => l.contains('\n2026')), hasLength(1));
  });

  testWidgets('no baseline line or legend when the case has no before-treatment count', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SessionsVsAttacksChart(
          periods: AttackAnalysis(
            caseCreatedAt: DateTime.utc(2026, 1, 1),
            sessions: const [],
            attacks: const [],
            confirmations: const [],
            today: DateTime.utc(2026, 3, 15),
          ).periods(DateTime.utc(2026, 1, 1), DateTime.utc(2026, 3, 16), StatsGranularity.monthly),
          granularity: StatsGranularity.monthly,
          types: AttackTypes.of(_case),
        ),
      ),
    ));
    expect(find.textContaining('Baseline'), findsNothing);
  });

  group('sessions vs attacks bars', () {
    AttackEventModel attack(int month, [SeizureType? type]) => AttackEventModel(
          id: 1,
          caseId: 7,
          occurredAt: DateTime.utc(2026, month, 10, 9),
          timeIsApproximate: false,
          durationSeconds: 60,
          tookMedication: false,
          seizureType: type?.apiValue,
          createdAt: DateTime.utc(2026, month, 10, 9),
        );
    final attacks = [
      attack(2),
      attack(2, SeizureType.typicalAbsence),
      attack(2, SeizureType.generalizedTc),
      attack(2, SeizureType.generalizedTc),
      attack(2, SeizureType.generalizedTonic), // not a type of the case
      attack(3, SeizureType.typicalAbsence),
    ];

    Future<List<BarChartRodData>> pump(WidgetTester tester, CaseModel c) async {
      tester.view.physicalSize = const Size(360, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final end = DateTime.utc(2026, 4);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: SessionsVsAttacksChart(
              periods: AttackAnalysis(
                caseCreatedAt: DateTime.utc(2026),
                sessions: const [],
                attacks: attacks,
                confirmations: const [],
                today: DateTime.utc(2026, 3, 31),
              ).periods(DateTime.utc(2026), end, StatsGranularity.monthly),
              granularity: StatsGranularity.monthly,
              types: AttackTypes.of(c),
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      return [for (final g in tester.widget<BarChart>(find.byType(BarChart)).data.barGroups) g.barRods[1]];
    }

    testWidgets('epilepsy: one segment per type in its color, grey on top; legend and tapped period', (tester) async {
      final bars = await pump(tester, _epilepsy);
      final grey = AttackTypes.removed.color;
      expect([for (final b in bars) b.toY], [0, 5, 1]);
      expect([
        for (final b in bars) [for (final s in b.rodStackItems) (s.fromY, s.toY, s.color)],
      ], [
        <Object>[],
        [
          (0.0, 2.0, SeverityColor.black.color),
          (2.0, 3.0, SeverityColor.green.color),
          (3.0, 5.0, grey),
        ],
        [(0.0, 1.0, SeverityColor.green.color)],
      ]);
      expect(bars[1].rodStackItems.first.borderSide.width, greaterThan(0));
      expect(find.text('Attacks'), findsNothing);
      for (final label in ['Sessions', 'Generalized tonic clonic seizure', 'Typical absence seizure', 'Unclassified / removed type']) {
        expect(find.text(label), findsOneWidget, reason: label);
      }

      await tester.tapAt(tester.getCenter(find.byType(BarChart)) + const Offset(14, 0)); // February
      await tester.pump();
      expect(find.text('Feb 2026'), findsOneWidget);
      expect(find.text('Sessions: 0'), findsOneWidget);
      expect(find.text('Attacks: 5'), findsOneWidget);
      expect([
        for (final r in tester.widgetList<AttackTypeRow>(find.byType(AttackTypeRow)))
          (r.type.colorLabel, r.type.label, (r.trailing.last as Text).data),
      ], [
        ('Black', 'Generalized tonic clonic seizure', '2'),
        ('Green', 'Typical absence seizure', '1'),
        ('Grey', 'Unclassified / removed type', '2'),
      ]);
      await tester.tapAt(tester.getCenter(find.byType(BarChart)) + const Offset(14, 0));
      await tester.pump();
      expect(find.text('Attacks: 5'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('migraine: one color, no types', (tester) async {
      final bars = await pump(tester, _case);
      expect([for (final b in bars) b.toY], [0, 5, 1]);
      expect(bars.expand((b) => b.rodStackItems), isEmpty);
      expect(find.text('Attacks'), findsOneWidget);
      expect(find.textContaining('nclassified'), findsNothing);
    });
  });

  testWidgets('statistics screen lays out at phone size without overflow', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(_app(
      AttackStatisticsScreen(caseModel: _case, sessionsProvider: _testSessionsProvider),
    ));
    await tester.pumpAndSettle();
    for (final period in ['This year', 'All time', 'Last 3 months']) {
      await tester.tap(find.text(period));
      await tester.pumpAndSettle();
      for (final view in ['Weekly', 'Monthly', 'Yearly']) {
        await tester.scrollUntilVisible(find.text(view), 200, scrollable: find.byType(Scrollable).first);
        await tester.pumpAndSettle();
        await tester.tap(find.text(view), warnIfMissed: false); // disabled segments ignore the tap
        await tester.pumpAndSettle();
      }
      await tester.drag(find.byType(ListView).first, const Offset(0, 3000));
      await tester.pumpAndSettle();
    }
    await tester.drag(find.byType(ListView).first, const Offset(0, -3000));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('summary card splits each month by seizure type', (tester) async {
    DateTime monthsAgo(int n) => fromBaghdadWallTime(_today.year, _today.month - n, 1, 0, 1);
    AttackEventModel attack(int id, DateTime when, [SeizureType? type]) => AttackEventModel(
          id: id,
          caseId: 7,
          occurredAt: when,
          timeIsApproximate: false,
          durationSeconds: 60,
          tookMedication: false,
          seizureType: type?.apiValue,
          createdAt: when,
        );
    await tester.pumpWidget(ProviderScope(
      overrides: [
        caseAttacksProvider(7).overrideWith((ref) async => [
              for (var i = 0; i < 4; i++) attack(i, monthsAgo(0)),
              for (var i = 0; i < 3; i++) attack(i, monthsAgo(0), SeizureType.typicalAbsence),
              attack(9, monthsAgo(0), SeizureType.generalizedTonic),
              for (var i = 0; i < 5; i++) attack(i, monthsAgo(1), SeizureType.generalizedTc),
            ]),
      ],
      child: MaterialApp(
        home: Scaffold(body: AttackSummaryCard(caseModel: _epilepsy, sessionsProvider: _testSessionsProvider)),
      ),
    ));
    await tester.pumpAndSettle();
    final badges = tester.widgetList<AttackTypeRow>(find.byType(AttackTypeRow));
    expect([
      for (final r in badges)
        (r.type.colorLabel, r.type.label, [for (final t in r.trailing) ((t as SizedBox).child as Text).data].join('/')),
    ], [
      ('Black', 'Generalized tonic clonic seizure', '0/5'),
      ('Green', 'Typical absence seizure', '3/0'),
      ('Grey', 'Unclassified', '4/0'),
      ('Grey', 'Removed type', '1/0'),
    ]);
    expect(find.text('8'), findsOneWidget); // totals
    expect(find.text('5'), findsNWidgets(2));
    expect(find.text('3 more than last month so far'), findsOneWidget);
  });

  testWidgets('statistics screen: attacks of the period by seizure type', (tester) async {
    tester.view.physicalSize = const Size(1080, 4000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_app(
      AttackStatisticsScreen(caseModel: _epilepsy, sessionsProvider: _testSessionsProvider),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Attacks by seizure type (most severe first)'), findsOneWidget);
    expect(find.text('0 (0%)'), findsNWidgets(2)); // both types of the case
    expect(find.text('2 (100%)'), findsOneWidget); // unclassified
  });

  testWidgets('summary card shows this month vs last month and opens the screen', (tester) async {
    await tester.pumpWidget(_app(
      SingleChildScrollView(child: AttackSummaryCard(caseModel: _case, sessionsProvider: _testSessionsProvider)),
    ));
    await tester.pumpAndSettle();
    expect(find.text('This month'), findsOneWidget);
    expect(find.text('Last month'), findsOneWidget);

    await tester.tap(find.text('View detailed statistics'));
    await tester.pumpAndSettle();
    expect(find.byType(AttackStatisticsScreen), findsOneWidget);
  });
}
