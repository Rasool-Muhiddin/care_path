import '../../features/patient/models/session_model.dart';
import '../time/baghdad_time.dart';

/// One session with a recorded stimulation current, for the chart.
class CurrentPoint {
  const CurrentPoint(this.day, this.time, this.value);

  /// Baghdad calendar day of the session (UTC-flagged midnight)
  final DateTime day;

  /// The session's actual time (for the tooltip)
  final DateTime time;
  final double value;
}

/// Stimulation current over a Baghdad-day range [start, end): one point per
/// session that has a value (old sessions without one are skipped), oldest
/// first, plus last / average / min / max for the summary.
class CurrentSeries {
  CurrentSeries._(this.start, this.end, this.points);

  factory CurrentSeries.of(List<SessionModel> sessions, DateTime start, DateTime end) {
    final points = <CurrentPoint>[
      for (final s in sessions)
        if (s.stimulationCurrent != null)
          CurrentPoint(baghdadDayOf(s.sessionDate), s.sessionDate, s.stimulationCurrent!),
    ].where((p) => !p.day.isBefore(start) && p.day.isBefore(end)).toList()
      ..sort((a, b) => a.time.compareTo(b.time));
    return CurrentSeries._(start, end, points);
  }

  final DateTime start;
  final DateTime end;
  final List<CurrentPoint> points;

  bool get isEmpty => points.isEmpty;
  double? get last => points.isEmpty ? null : points.last.value;
  double? get min => points.isEmpty ? null : points.map((p) => p.value).reduce((a, b) => a < b ? a : b);
  double? get max => points.isEmpty ? null : points.map((p) => p.value).reduce((a, b) => a > b ? a : b);
  double? get average =>
      points.isEmpty ? null : points.fold<double>(0, (s, p) => s + p.value) / points.length;

  /// Average over the points of the Baghdad days [from, to); null without any.
  double? averageIn(DateTime from, DateTime to) {
    final values = [
      for (final p in points)
        if (!p.day.isBefore(from) && p.day.isBefore(to)) p.value,
    ];
    return values.isEmpty ? null : values.reduce((a, b) => a + b) / values.length;
  }
}
