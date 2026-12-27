import '../../features/patient/models/session_model.dart';
import '../time/baghdad_time.dart';
import 'attack_models.dart';
import 'attack_type.dart';

/// One Baghdad day of the current chart: its session and its attacks.
class CurrentDay {
  const CurrentDay({required this.day, required this.hasSession, required this.current, required this.attacks});

  final DateTime day;
  final bool hasSession;

  /// Of the day's latest session, as in the calendar. Null = no session, or
  /// one without a recorded value (older sessions).
  final double? current;

  /// Types of the day's attacks, most severe first, grey ones last.
  final List<AttackType> attacks;

  int countOf(AttackType t) => attacks.where((a) => a == t).length;
}

/// The stimulation current day by day: the last [maxDays] days before [end],
/// whatever the length of the selected statistics period, but never days
/// before the treatment started. Oldest first, one entry per day.
class DailyCurrentSeries {
  DailyCurrentSeries._(this.days);

  static const int maxDays = 30;

  /// [end]: Baghdad day after the last one shown. [treatmentStart]: first
  /// Baghdad day of the case.
  factory DailyCurrentSeries.of({
    required List<SessionModel> sessions,
    required List<AttackEventModel> attacks,
    required AttackTypes types,
    required DateTime treatmentStart,
    required DateTime end,
  }) {
    final limit = end.subtract(const Duration(days: maxDays));
    final start = treatmentStart.isAfter(limit) && treatmentStart.isBefore(end) ? treatmentStart : limit;

    final latest = <DateTime, SessionModel>{};
    for (final s in sessions) {
      final day = baghdadDayOf(s.sessionDate);
      final other = latest[day];
      if (other == null || !s.sessionDate.isBefore(other.sessionDate)) latest[day] = s;
    }
    final typesOfDay = <DateTime, List<AttackType>>{};
    for (final a in attacks) {
      (typesOfDay[baghdadDayOf(a.occurredAt)] ??= []).add(types.of(a));
    }
    // Most severe first, grey ones last; equal ones side by side
    String order(AttackType t) => '${t.severityColor?.index ?? 9}${t.label}';
    return DailyCurrentSeries._([
      for (var d = start; d.isBefore(end); d = d.add(const Duration(days: 1)))
        CurrentDay(
          day: d,
          hasSession: latest.containsKey(d),
          current: latest[d]?.stimulationCurrent,
          attacks: (typesOfDay[d] ?? [])..sort((a, b) => order(a).compareTo(order(b))),
        ),
    ]);
  }

  final List<CurrentDay> days;

  Iterable<double> get _values => days.map((d) => d.current).nonNulls;
  bool get isEmpty => _values.isEmpty;
  double? get min => isEmpty ? null : _values.reduce((a, b) => a < b ? a : b);
  double? get max => isEmpty ? null : _values.reduce((a, b) => a > b ? a : b);
}
