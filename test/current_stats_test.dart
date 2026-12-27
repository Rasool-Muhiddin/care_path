import 'package:axon/core/attacks/attack_models.dart';
import 'package:axon/core/attacks/attack_type.dart';
import 'package:axon/core/attacks/current_stats.dart';
import 'package:axon/features/doctor/models/seizure_type.dart';
import 'package:axon/features/patient/models/session_model.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/seizure_colors.dart';

SessionModel _session(DateTime utc, double? current) => SessionModel(
      id: 1,
      caseId: 1,
      performedByName: '',
      sessionDate: utc,
      deviceParameters: const {},
      doctorNotes: '',
      stimulationCurrent: current,
      createdAt: utc,
    );

AttackEventModel _attack(DateTime utc, [SeizureType? type]) => AttackEventModel(
      id: 1,
      caseId: 1,
      occurredAt: utc,
      timeIsApproximate: false,
      durationSeconds: 60,
      tookMedication: false,
      seizureType: type?.apiValue,
      createdAt: utc,
    );

final _types = AttackTypes.colored(inColorOrder(const [SeizureType.generalizedTc, SeizureType.typicalAbsence]));

void main() {
  final end = DateTime.utc(2026, 4, 1); // last day shown: 31 March
  final longAgo = DateTime.utc(2025);

  DailyCurrentSeries series({
    List<SessionModel> sessions = const [],
    List<AttackEventModel> attacks = const [],
    DateTime? treatmentStart,
  }) =>
      DailyCurrentSeries.of(
          sessions: sessions, attacks: attacks, types: _types, treatmentStart: treatmentStart ?? longAgo, end: end);

  test('exactly the 30 days before the end, one entry per day', () {
    final days = series().days;
    expect(days, hasLength(30));
    expect((days.first.day, days.last.day), (DateTime.utc(2026, 3, 2), DateTime.utc(2026, 3, 31)));
  });

  test('no days before the treatment started', () {
    final days = series(treatmentStart: DateTime.utc(2026, 3, 29)).days;
    expect(days.map((d) => d.day.day), [29, 30, 31]);
  });

  test('groups by Baghdad day; the latest session of a day gives the current', () {
    final s = series(
      sessions: [
        _session(DateTime.utc(2026, 3, 20, 15), 1500), // latest of the 20th
        _session(DateTime.utc(2026, 3, 20, 6), 900),
        _session(DateTime.utc(2026, 3, 21, 22), 2100), // 01:00 on the 22nd
        _session(DateTime.utc(2026, 3, 25, 9), null),
        _session(DateTime.utc(2026, 2, 20, 9), 9999), // outside
      ],
      attacks: [
        _attack(DateTime.utc(2026, 3, 20, 7)),
        _attack(DateTime.utc(2026, 3, 20, 9), SeizureType.typicalAbsence),
        _attack(DateTime.utc(2026, 3, 20, 8), SeizureType.focalImpaired), // not a type of the case
        _attack(DateTime.utc(2026, 3, 20, 10), SeizureType.generalizedTc),
        _attack(DateTime.utc(2026, 3, 23, 22)), // 01:00 on the 24th
      ],
    );
    CurrentDay on(int day) => s.days.singleWhere((d) => d.day.day == day);
    expect(on(20).current, 1500);
    expect(on(20).attacks, [..._types.assigned, AttackTypes.removed, _types.unclassified]);
    expect((on(21).hasSession, on(21).current), (false, null));
    expect(on(22).current, 2100);
    expect((on(23).attacks.length, on(24).attacks.length), (0, 1));
    expect((on(25).hasSession, on(25).current), (true, null));
    expect((s.min, s.max), (1500, 2100));
  });

  test('no recorded current: empty, without min or max', () {
    final s = series(sessions: [_session(DateTime.utc(2026, 3, 5), null)]);
    expect((s.isEmpty, s.min, s.max), (true, null, null));
  });
}
