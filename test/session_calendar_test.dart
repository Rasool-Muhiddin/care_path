import 'dart:io';

import 'package:axon/core/attacks/attack_models.dart';
import 'package:axon/core/attacks/attack_repository.dart';
import 'package:axon/core/attacks/attack_type.dart';
import 'package:axon/core/time/baghdad_time.dart';
import 'package:axon/core/widgets/attack_type_badge.dart';
import 'package:axon/core/widgets/fir_panel.dart';
import 'package:axon/core/widgets/session_calendar.dart';
import 'package:axon/core/widgets/staff_session_calendar.dart';
import 'package:axon/features/doctor/models/case_model.dart';
import 'package:axon/features/doctor/models/seizure_type.dart';
import 'package:axon/features/patient/models/session_model.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/layout_audit.dart';
import 'support/seizure_colors.dart';

SessionModel _session(int id, DateTime utc, {int? minutes}) => SessionModel(
      id: id,
      caseId: 1,
      performedByName: '',
      sessionDate: utc.toLocal(),
      durationMinutes: minutes,
      deviceParameters: const {},
      doctorNotes: '',
      createdAt: utc.toLocal(),
    );

Widget _host(List<SessionModel> sessions, SessionCalendarStrings strings, TextDirection dir) => MaterialApp(
      home: Directionality(
        textDirection: dir,
        child: Scaffold(
          body: SingleChildScrollView(child: SessionCalendar(sessions: sessions, strings: strings)),
        ),
      ),
    );

final _migraine = CaseModel(
  id: 1,
  patientId: 1,
  patientName: 'p',
  deviceSetupParameters: const {},
  diagnosisType: DiagnosisType.migraine,
  status: CaseStatus.inTreatment,
  initialEvaluation: '',
  treatmentPlan: '',
  createdAt: DateTime.utc(2026),
  updatedAt: DateTime.utc(2026),
);

void main() {
  setUpAll(loadAuditFonts); // real glyph widths, for the calendar cells
  final today = toBaghdad(DateTime.now());
  // 10th of the current Baghdad month, 22:30 UTC = 01:30 on the 11th in Baghdad.
  final lateNightUtc = DateTime.utc(today.year, today.month, 10, 22, 30);

  testWidgets('groups by Baghdad day, counts the month, shows details on tap', (tester) async {
    await tester.pumpWidget(_host(
      [
        _session(1, lateNightUtc, minutes: 20),
        _session(2, DateTime.utc(today.year, today.month, 3, 9), minutes: null),
        // Previous month — must not be counted.
        _session(3, DateTime.utc(today.year, today.month - 1, 15, 9)),
      ],
      SessionCalendarStrings.en,
      TextDirection.ltr,
    ));

    expect(find.text('2 sessions this month'), findsOneWidget);

    await tester.tap(find.text('11'));
    await tester.pump();
    expect(find.text('Time: 01:30'), findsOneWidget);
    expect(find.text('Duration: 20 min'), findsOneWidget);

    // The 10th has no session in Baghdad time, so tapping it shows nothing.
    await tester.tap(find.text('10'));
    await tester.pump();
    expect(find.textContaining('Time:'), findsOneWidget);

    // Session without a duration shows only the time.
    await tester.tap(find.text('3'));
    await tester.pump();
    expect(find.text('Time: 12:00'), findsOneWidget);
    expect(find.textContaining('Duration'), findsNothing);

    await tester.tap(find.byIcon(Icons.chevron_left));
    await tester.pump();
    expect(find.text('1 session this month'), findsOneWidget);
  });

  test('isBaghdadToday uses the Baghdad day, not the device day', () {
    final nowBaghdad = toBaghdad(DateTime.now());
    // Baghdad midnight starting today, expressed in UTC (21:00 UTC the day before).
    final startOfToday = DateTime.utc(nowBaghdad.year, nowBaghdad.month, nowBaghdad.day)
        .subtract(const Duration(hours: 3));
    expect(isBaghdadToday(startOfToday), isTrue);
    expect(isBaghdadToday(startOfToday.subtract(const Duration(minutes: 1))), isFalse);
    expect(isBaghdadToday(startOfToday.add(const Duration(hours: 23, minutes: 59))), isTrue);
    expect(isBaghdadToday(startOfToday.add(const Duration(hours: 24))), isFalse);
  });

  group('session green', () {
    double contrast(Color a, Color b) {
      final (la, lb) = (a.computeLuminance(), b.computeLuminance());
      return ((la > lb ? la : lb) + 0.05) / ((la > lb ? lb : la) + 0.05);
    }

    test('is pale, readable, and not the green of a seizure type', () {
      expect(contrast(sessionColor, onSessionColor), greaterThan(7)); // WCAG AAA
      final green = HSLColor.fromColor(SeverityColor.green.color);
      expect(HSLColor.fromColor(sessionColor).lightness - green.lightness, greaterThan(0.3));
      // Every badge stands out through its dark outline
      for (final c in SeverityColor.values) {
        expect(contrast(c.color, sessionColor) > 1.8 || contrast(onSessionColor, sessionColor) > 7, isTrue);
      }
    });

    test('the current chart does not use it: a green line would read as a seizure type', () {
      expect(currentLineColor, isNot(sessionColor));
      expect(HSLColor.fromColor(currentLineColor).saturation, lessThan(0.3));
    });

    test('is the same in the PDF calendar', () {
      final fill = RegExp(r'_SESSION_FILL = \((\d+), (\d+), (\d+)\)')
          .firstMatch(File('cases/pdf_export.py').readAsStringSync())!;
      expect(Color.fromARGB(255, int.parse(fill[1]!), int.parse(fill[2]!), int.parse(fill[3]!)), sessionColor);
    });
  });

  testWidgets('month/year picker jumps to another year', (tester) async {
    await tester.pumpWidget(_host(const [], SessionCalendarStrings.ar, TextDirection.rtl));
    expect(find.text('عدد الجلسات هذا الشهر: 0'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.arrow_drop_down));
    await tester.pump();
    await tester.tap(find.byIcon(Icons.chevron_left));
    await tester.pump();
    expect(find.text('${today.year - 1}'), findsOneWidget);

    await tester.tap(find.text('شباط'));
    await tester.pump();
    expect(find.text('شباط ${today.year - 1}'), findsOneWidget);
  });

  testWidgets('doctor/engineer cells show the current, fit 360 px, "—" for old sessions', (tester) async {
    tester.view.physicalSize = const Size(360, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SessionModel withCurrent(int id, int day, double? current) => SessionModel(
          id: id,
          caseId: 1,
          performedByName: '',
          sessionDate: DateTime.utc(today.year, today.month, day, 9).toLocal(),
          deviceParameters: const {},
          doctorNotes: '',
          stimulationCurrent: current,
          createdAt: DateTime.utc(today.year, today.month, day, 9).toLocal(),
        );
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: SessionCalendar(
              types: AttackTypes.colored(inColorOrder(const [])),
              sessions: [
                withCurrent(1, 3, 0.75),
                withCurrent(2, 4, 12.25),
                withCurrent(3, 5, null),
                withCurrent(4, 6, 1000),
                withCurrent(5, 7, 12345.67),
              ],
              strings: SessionCalendarStrings.en,
              showCurrent: true,
            ),
          ),
        ),
      ),
    ));
    expect(tester.takeException(), isNull);
    expect(find.text('0.75'), findsOneWidget);
    expect(find.text('12.25'), findsOneWidget);
    expect(find.text('—'), findsOneWidget);
    // Large currents shrink to fit their ~45 px cell instead of overflowing
    for (final label in ['1000', '12345.67']) {
      final text = find.text(label);
      expect(text, findsOneWidget);
      final fitted = tester.getRect(find.ancestor(of: text, matching: find.byType(FittedBox)).first);
      final cell = tester.getRect(find.ancestor(of: text, matching: find.byType(Container)).first);
      expect(fitted.left >= cell.left - 0.5 && fitted.right <= cell.right + 0.5, isTrue, reason: label);
    }

    await tester.tap(find.text('7'));
    await tester.pump();
    expect(find.text('Stimulation current: 12345.67 µA'), findsOneWidget);

    await tester.tap(find.text('4'));
    await tester.pump();
    expect(find.text('Stimulation current: 12.25 µA'), findsOneWidget);
    expect(find.text('Small bottom number: stimulation current (µA)'), findsOneWidget);
    await tester.tap(find.text('5'));
    await tester.pump();
    expect(find.text('Stimulation current: —'), findsOneWidget);
  });

  testWidgets('patient calendar keeps compact cells (no current under the day)', (tester) async {
    final s = SessionModel(
      id: 1,
      caseId: 1,
      performedByName: '',
      sessionDate: DateTime.utc(today.year, today.month, 3, 9).toLocal(),
      deviceParameters: const {},
      doctorNotes: '',
      stimulationCurrent: 1.5,
      createdAt: DateTime.utc(today.year, today.month, 3, 9).toLocal(),
    );
    await tester.pumpWidget(_host([s], SessionCalendarStrings.ar, TextDirection.rtl));
    expect(find.text('1.5'), findsNothing);
    await tester.tap(find.text('3'));
    await tester.pump();
    expect(find.text('تيار التحفيز: 1.5 µA'), findsOneWidget);
    expect(find.text(SessionCalendarStrings.ar.legendCurrent), findsNothing);
  });

  group('attacks in the doctor/engineer calendar', () {
    AttackEventModel attack(int id, DateTime utc, {int seconds = 8400, bool approx = false, DateTime? loggedAt, SeizureType? type}) =>
        AttackEventModel(
          id: id,
          caseId: 1,
          occurredAt: utc,
          timeIsApproximate: approx,
          durationSeconds: seconds,
          tookMedication: false,
          seizureType: type?.apiValue,
          createdAt: loggedAt ?? utc,
        );
    final types = AttackTypes.colored(inColorOrder(const [
      SeizureType.focalToBilateralTc, SeizureType.focalImpaired, SeizureType.focalPreserved, //
      SeizureType.unknownBilateralTc,
    ]));
    DateTime utc(int day, [int hour = 9]) => DateTime.utc(today.year, today.month, day, hour);
    SessionModel session(int id, int day, double? current) => SessionModel(
          id: id,
          caseId: 1,
          performedByName: '',
          sessionDate: utc(day),
          deviceParameters: const {},
          doctorNotes: '',
          stimulationCurrent: current,
          createdAt: utc(day),
        );

    Future<void> pump(WidgetTester tester, List<SessionModel> sessions, List<AttackEventModel>? attacks,
        {bool staff = true}) {
      tester.view.physicalSize = const Size(360, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      return tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: SessionCalendar(
              sessions: sessions,
              attacks: attacks,
              types: types,
              strings: SessionCalendarStrings.en,
              showCurrent: staff,
            ),
          ),
        ),
      ));
    }

    Finder badge([AttackType? t]) => find.byWidgetPredicate((w) =>
        w is AttackTypeBadge && (t == null || w.type == t) && int.tryParse(w.text) != null);

    // The day's cell: the decorated Container around the day number
    Finder cellOf(String day) => find.ancestor(of: find.text(day), matching: find.byType(Container)).first;
    Color? fillOf(WidgetTester tester, String day) =>
        (tester.widget<Container>(cellOf(day)).decoration as BoxDecoration).color;

    testWidgets('count above the day, current below and smaller', (tester) async {
      // 100 attacks on the 20th: a count no day number can be confused with
      await pump(tester, [session(1, 20, 2100)], [for (var i = 0; i < 100; i++) attack(i, utc(20))]);
      expect(tester.takeException(), isNull);
      final count = find.text('100');
      final current = find.text('2100');
      expect(badge(), findsOneWidget);
      expect(tester.getCenter(count).dy, lessThan(tester.getCenter(find.text('20')).dy));
      expect(tester.getCenter(current).dy, greaterThan(tester.getCenter(find.text('20')).dy));
      final countStyle = tester.widget<Text>(count).style!;
      final currentStyle = tester.widget<Text>(current).style!;
      expect(tester.widget<AttackTypeBadge>(badge()).type, AttackType.notSet);
      expect(currentStyle.fontSize, lessThan(countStyle.fontSize!));
      expect(currentStyle.fontSize, greaterThanOrEqualTo(10));
      final cell = tester.getRect(cellOf('20'));
      for (final f in [count, current]) {
        final r = tester.getRect(f);
        expect(r.left >= cell.left - 0.5 && r.right <= cell.right + 0.5, isTrue);
      }
      for (final line in [for (final t in types.assigned) t.label, 'Type not set']) {
        expect(find.text(line), findsOneWidget);
      }
    });

    for (final staff in [true, false]) {
      testWidgets('session days are pale green with dark text (${staff ? 'staff' : 'patient'})', (tester) async {
        await pump(tester, [session(1, 20, 2100)], [
          attack(1, utc(20), type: SeizureType.generalizedTonic), // green
          attack(2, utc(22), type: SeizureType.generalizedTonic),
        ], staff: staff);
        expect(fillOf(tester, '20'), sessionColor);
        expect(tester.widget<Text>(find.text('20')).style!.color, onSessionColor);
        expect(fillOf(tester, '22'), isNull);
        if (!staff) return;
        expect(tester.widget<Text>(find.text('2100')).style!.color, onSessionColor);
        AttackTypeBadge badgeOn(String day) =>
            tester.widget<AttackTypeBadge>(find.descendant(of: cellOf(day), matching: badge()));
        expect(badgeOn('20').onLight, isTrue);
        expect(badgeOn('22').onLight, isFalse);

        // Selected: a dark ring, a white one would not show on the pale fill
        await tester.tap(find.text('20'));
        await tester.pump();
        final border = (tester.widget<Container>(cellOf('20')).decoration as BoxDecoration).border! as Border;
        expect(border.top.color, onSessionColor);
      });
    }

    testWidgets('counted on the Baghdad day it happened, not the day it was logged', (tester) async {
      await pump(tester, const [], [
        // 22:30 UTC on the 10th = 01:30 on the 11th in Baghdad, logged on the 14th
        attack(1, lateNightUtc, approx: true, loggedAt: utc(14)),
      ]);
      expect(badge(), findsOneWidget);
      expect(find.descendant(of: cellOf('11'), matching: badge()), findsOneWidget);
      // Attacks only: no session highlight, and no "—" for the current
      expect(fillOf(tester, '11'), isNull);
      expect(find.text('—'), findsNothing);

      await tester.tap(find.text('11'));
      await tester.pump();
      expect(find.text('No session on this day'), findsOneWidget);
      expect(find.text('Attacks: 1'), findsOneWidget);
      expect(find.text('~01:30 · 2 h 20 min'), findsOneWidget);
      await tester.tap(find.text('14'));
      await tester.pump();
      expect(find.text('Attacks: 1'), findsOneWidget); // the 14th isn't tappable
    });

    testWidgets('a session day without attacks has no count; details list both', (tester) async {
      await pump(tester, [session(1, 20, 2100), session(2, 22, null)], [
        attack(2, utc(22, 15), seconds: 90),
        attack(1, utc(22, 5)),
      ]);
      expect(find.descendant(of: cellOf('20'), matching: badge()), findsNothing);
      expect(find.text('0'), findsNothing);
      expect(fillOf(tester, '22'), isNotNull);

      await tester.tap(find.text('22'));
      await tester.pump();
      expect(find.text('Stimulation current: —'), findsOneWidget);
      expect(find.text('Attacks: 2'), findsOneWidget);
      // Oldest first
      expect(tester.getTopLeft(find.text('08:00 · 2 h 20 min')).dy,
          lessThan(tester.getTopLeft(find.text('18:00 · 1 min 30 s')).dy));

      await tester.tap(find.text('20'));
      await tester.pump();
      expect(find.text('Attacks: 0'), findsOneWidget);
    });

    testWidgets('one count per type that occurred, by rank; details name each attack', (tester) async {
      final [red, yellow, blue, green] = types.assigned;
      await pump(tester, [session(1, 20, 12345.67), session(2, 22, 2100)], [
        for (var i = 0; i < 12; i++) attack(i, utc(20, 5)), // logged without a type
        attack(21, utc(20, 10), seconds: 9, type: SeizureType.focalImpaired),
        attack(22, utc(20, 10), type: SeizureType.focalToBilateralTc),
        attack(23, utc(20, 11), type: SeizureType.focalPreserved),
        attack(24, utc(20, 12), type: SeizureType.unknownBilateralTc),
        attack(25, utc(20, 13), type: SeizureType.typicalAbsence), // not in the case any more
        attack(26, utc(22, 5), type: SeizureType.focalImpaired),
        attack(27, utc(22, 6), type: SeizureType.focalImpaired),
      ]);
      expect(tester.takeException(), isNull);
      List<(AttackType, String)> counts(String day) => [
            for (final b in tester.widgetList<AttackTypeBadge>(find.descendant(of: cellOf(day), matching: badge())))
              (b.type, b.text),
          ];
      expect(counts('20'),
          [(red, '1'), (yellow, '1'), (blue, '1'), (green, '1'), (AttackType.notSet, '13')]);
      expect(counts('22'), [(yellow, '2')]);
      expect(counts('24'), isEmpty);
      // All five fit the ~45 px cell, in two rows of a readable size
      final cell = tester.getRect(cellOf('20'));
      for (final t in [...types.assigned, AttackType.notSet]) {
        final r = tester.getRect(find.descendant(of: cellOf('20'), matching: badge(t)));
        expect(cell.contains(r.topLeft) && cell.contains(r.bottomRight), isTrue, reason: t.label);
        expect(r.height, greaterThanOrEqualTo(11), reason: t.label);
      }

      Finder rows(String label) => find.descendant(of: find.byType(AttackTypeRow), matching: find.text(label));
      await tester.tap(find.text('20'));
      await tester.pump();
      expect(find.text('Attacks: 17'), findsOneWidget);
      expect(rows('Type not set'), findsNWidgets(13));
      expect(rows(yellow.label), findsOneWidget);
      expect(find.text('13:00 · 9 s'), findsOneWidget);
      expect(find.text('Type not set'), findsNWidgets(14)); // and the legend
    });

    testWidgets('a session logged a day late says so instead of a time', (tester) async {
      await pump(tester, [
        SessionModel(
          id: 1,
          caseId: 1,
          performedByName: '',
          sessionDate: utc(20),
          deviceParameters: const {},
          doctorNotes: '',
          stimulationCurrent: 2100,
          loggedLate: true,
          createdAt: utc(21, 6),
        ),
      ], const []);
      await tester.tap(find.text('20'));
      await tester.pump();
      final d = utc(21);
      expect(find.text('Logged late, on ${d.year}/${d.month.toString().padLeft(2, '0')}/21 09:00'), findsOneWidget);
      expect(find.textContaining('Time:'), findsNothing);
    });

    testWidgets('not shown without the staff cells (patient calendar)', (tester) async {
      await pump(tester, [session(1, 20, 2100)], [attack(1, utc(20)), attack(2, utc(22))], staff: false);
      expect(badge(), findsNothing);
      expect(tester.getSize(cellOf('20')).height, 36);
      await tester.tap(find.text('20'));
      await tester.pump();
      expect(find.textContaining('Attacks'), findsNothing);
    });

    Future<void> pumpStaff(WidgetTester tester, Future<List<AttackEventModel>> Function() load) async {
      await tester.pumpWidget(ProviderScope(
        overrides: [caseAttacksProvider.overrideWith((ref, id) => load())],
        child: MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: StaffSessionCalendar(caseModel: _migraine, sessions: const [], empty: const Text('EMPTY')),
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();
    }

    testWidgets('a case with attacks but no sessions still gets the calendar', (tester) async {
      await pumpStaff(tester, () async => [attack(1, utc(20))]);
      expect(badge(), findsOneWidget);
      expect(find.text('EMPTY'), findsNothing);
    });

    testWidgets('migraine attacks are red; the FIR follows the month shown', (tester) async {
      await pumpStaff(tester, () async => [attack(1, utc(20))]);
      expect(tester.widget<AttackTypeBadge>(badge()).type.color, SeverityColor.red.color);
      expect(find.text('Attacks'), findsOneWidget); // legend
      FirPanel panel() => tester.widget<FirPanel>(find.byType(FirPanel));
      expect(panel().fir!.attacks, 1);
      await tester.ensureVisible(find.byIcon(Icons.chevron_right));
      await tester.tap(find.byIcon(Icons.chevron_right));
      await tester.pump();
      expect(panel().fir, isNull); // after today
    });

    testWidgets('no sessions and no attacks: empty state', (tester) async {
      await pumpStaff(tester, () async => const []);
      expect(find.text('EMPTY'), findsOneWidget);
    });

    testWidgets('failed attack load is stated, not shown as zero attacks', (tester) async {
      await pumpStaff(tester, () async => throw Exception('offline'));
      expect(find.textContaining('Attacks could not be loaded'), findsOneWidget);
    });
  });
}
