import 'package:axon/core/attacks/attack_stats.dart';
import 'package:axon/core/attacks/current_stats.dart';
import 'package:axon/core/widgets/current_vs_attacks_chart.dart';
import 'package:axon/features/patient/models/session_model.dart';
import 'package:flutter_test/flutter_test.dart';

// 09:00 UTC = 12:00 Baghdad, same calendar day
SessionModel _s(int id, DateTime day, double? current) => SessionModel(
      id: id,
      caseId: 1,
      performedByName: '',
      sessionDate: day.add(const Duration(hours: 9)),
      deviceParameters: const {},
      doctorNotes: '',
      stimulationCurrent: current,
      createdAt: day,
    );

void main() {
  final start = DateTime.utc(2026, 3, 1);
  final end = DateTime.utc(2026, 4, 1);

  test('one point per session with a value, inside the range, oldest first', () {
    final series = CurrentSeries.of([
      _s(1, DateTime.utc(2026, 3, 20), 2.0),
      _s(2, DateTime.utc(2026, 3, 5), 1.0),
      _s(3, DateTime.utc(2026, 3, 10), null), // old session: skipped
      _s(4, DateTime.utc(2026, 2, 27), 9.0), // before the range
      _s(5, DateTime.utc(2026, 4, 1), 9.0), // end is exclusive
      _s(6, DateTime.utc(2026, 3, 31), 0.75),
    ], start, end);

    expect(series.points.map((p) => p.value), [1.0, 2.0, 0.75]);
    expect(series.last, 0.75);
    expect(series.min, 0.75);
    expect(series.max, 2.0);
    expect(series.average, closeTo(1.25, 1e-9));
    expect(series.averageIn(DateTime.utc(2026, 3, 1), DateTime.utc(2026, 3, 21)), 1.5);
    expect(series.averageIn(DateTime.utc(2026, 3, 6), DateTime.utc(2026, 3, 20)), isNull);
  });

  test('empty range has no summary values', () {
    final series = CurrentSeries.of([_s(1, DateTime.utc(2026, 3, 5), null)], start, end);
    expect(series.isEmpty, isTrue);
    expect(series.last, isNull);
    expect(series.average, isNull);
  });

  test('axis labels are thinned to at most 6 even for years of data', () {
    final from = DateTime.utc(2020, 1, 1);
    final to = DateTime.utc(2026, 12, 1);
    for (final g in StatsGranularity.values) {
      final labels = CurrentVsAttacksChart.axisLabels(from, to, g);
      expect(labels.length, inInclusiveRange(1, 6), reason: '$g');
      expect(labels.keys.every((x) => x >= 0 && x < to.difference(from).inDays), isTrue);
    }
    expect(CurrentVsAttacksChart.axisLabels(from, to, StatsGranularity.yearly).values.first, '2020');
  });
}
