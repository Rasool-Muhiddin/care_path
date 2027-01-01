import '../../features/doctor/models/case_model.dart';
import '../../features/patient/models/session_model.dart';
import '../time/baghdad_time.dart';
import 'attack_models.dart';

/// Frequency Improvement Rate (FIR) of one calendar month:
///
///     FIR = (F before - F after) / F before x 100
///
/// F before: attacks per month before treatment (Case.monthly_episode_count).
/// F after: attacks logged in the month, all types together; normalized to 30
/// days where the case covers only a part of the month. Negative = more
/// attacks than before.
///
/// Mirrors cases/fir.py (Excel and PDF); both are tested against
/// cases/testdata/fir.json.
class MonthFir {
  const MonthFir({
    required this.before,
    required this.attacks,
    required this.days,
    required this.partial,
    required this.soFar,
  });

  /// Null for a month outside [firstDay, lastDay], the Baghdad days the case
  /// covers; [lastDay] is today while it is [ongoing].
  static MonthFir? of({
    required int? before,
    required Iterable<DateTime> attackDays,
    required DateTime month,
    required DateTime firstDay,
    required DateTime lastDay,
    bool ongoing = true,
  }) {
    final start = DateTime.utc(month.year, month.month);
    final end = DateTime.utc(month.year, month.month + 1, 0);
    if (end.isBefore(firstDay) || start.isAfter(lastDay)) return null;
    final from = firstDay.isAfter(start) ? firstDay : start;
    final to = lastDay.isBefore(end) ? lastDay : end;
    final days = to.difference(from).inDays + 1;
    return MonthFir(
      before: before,
      attacks: attackDays.where((d) => !d.isBefore(start) && !d.isAfter(end)).length,
      days: days,
      partial: days < end.day,
      soFar: ongoing && lastDay.isBefore(end),
    );
  }

  /// With fewer days of the month, one attack would decide the rate
  static const int minDays = 7;

  final int? before;
  final int attacks;

  /// Days of the month that the case covers
  final int days;
  final bool partial;

  /// Partial because the month is not over
  final bool soFar;

  double get after => partial ? attacks / days * 30 : attacks.toDouble();

  bool get tooEarly => (before ?? 0) > 0 && days < minDays;

  /// In percent with one decimal (5 rounded away from zero); null when
  /// [before] is missing or 0, and when [tooEarly].
  double? get value {
    final b = before;
    if (b == null || b <= 0 || tooEarly) return null;
    return ((b - after) / b * 100 * 10).round() / 10;
  }

  /// "62.5%", "−12.5%"
  String? get percent => value == null ? null : '${value!.toStringAsFixed(1)}%'.replaceFirst('-', '−');
}

/// The FIR of any month of one case.
class CaseFir {
  factory CaseFir(CaseModel c, List<SessionModel> sessions, List<AttackEventModel> attacks) {
    final attackDays = [for (final a in attacks) baghdadDayOf(a.occurredAt)];
    final days = [baghdadDayOf(c.createdAt), ...attackDays, for (final s in sessions) baghdadDayOf(s.sessionDate)]..sort();
    final ongoing = c.status != CaseStatus.closed;
    // A closed case: up to its last activity, as in the reports
    return CaseFir._(c.monthlyEpisodeCount, attackDays, days.first, ongoing ? baghdadToday() : days.last, ongoing);
  }

  CaseFir._(this._before, this._attackDays, this._firstDay, this._lastDay, this._ongoing);

  final int? _before;
  final List<DateTime> _attackDays;
  final DateTime _firstDay;
  final DateTime _lastDay;
  final bool _ongoing;

  MonthFir? month(DateTime month) => MonthFir.of(
        before: _before, attackDays: _attackDays, month: month,
        firstDay: _firstDay, lastDay: _lastDay, ongoing: _ongoing,
      );
}
