import 'dart:convert';
import 'dart:io';

import 'package:axon/core/attacks/attack_models.dart';
import 'package:axon/core/attacks/attack_type.dart';
import 'package:axon/features/doctor/models/case_model.dart';
import 'package:axon/features/doctor/models/seizure_type.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

AttackEventModel attack([String? type]) => AttackEventModel(
      id: 1,
      caseId: 1,
      occurredAt: DateTime.utc(2026, 10, 5),
      timeIsApproximate: false,
      durationSeconds: 60,
      tookMedication: false,
      seizureType: type,
      createdAt: DateTime.utc(2026, 10, 5),
    );

/// cases/test_attack_types.py checks the backend against the same file.
void main() {
  final shared = jsonDecode(File('cases/testdata/seizure_colors.json').readAsStringSync()) as Map<String, dynamic>;
  String hex(Color c) => c.toARGB32().toRadixString(16).substring(2).toUpperCase();
  const tc = SeizureType.generalizedTc, absence = SeizureType.typicalAbsence;

  test('same colors and labels as the shared file', () {
    expect([
      for (final c in SeverityColor.values) {'label': c.label, 'color': hex(c.color), 'text_color': hex(c.textColor)},
    ], shared['ranks']);
    final plain = AttackTypes.ranked(const []);
    expect({'color': hex(plain.unclassified.color), 'text_color': hex(plain.unclassified.textColor)}, shared['grey']);
    expect({
      'unclassified': plain.unclassified.label,
      'unclassified_when_ranked': AttackTypes.ranked(const [SeizureType.unclassified]).unclassified.label,
      'removed': AttackTypes.removed.label,
    }, shared['labels']);
    expect(maxSeizureTypes, 5);
  });

  test('numbers are readable on every color (WCAG 4.5:1)', () {
    double contrast(Color x, Color y) {
      final a = x.computeLuminance() + 0.05, b = y.computeLuminance() + 0.05;
      return a > b ? a / b : b / a;
    }

    for (final t in [...AttackTypes.ranked(SeizureType.values.take(5).toList()).ranked, AttackTypes.removed]) {
      expect(contrast(t.color, t.textColor), greaterThanOrEqualTo(4.5), reason: t.label);
    }
  });

  test('colors follow the current ranking; removed and missing types are grey', () {
    final a = attack(tc.apiValue);
    expect(AttackTypes.ranked([tc, absence]).of(a).color, SeverityColor.black.color);
    final types = AttackTypes.ranked([absence, tc]);
    expect((types.of(a).rank, types.of(a).color, types.of(a).label), (2, SeverityColor.red.color, tc.label));
    final onlyAbsence = AttackTypes.ranked([absence]);
    expect(onlyAbsence.of(a), AttackTypes.removed);
    expect(onlyAbsence.of(attack()).label, 'Unclassified');
    expect(onlyAbsence.shownFor([attack()]).map((t) => t.label), [absence.label, 'Unclassified']);
    expect(onlyAbsence.shownFor([a]).last, AttackTypes.removed);
  });

  test('a calendar day: by rank, one grey count for the rest', () {
    final types = AttackTypes.ranked([tc, absence]);
    final day = [attack(), attack(absence.apiValue), attack('focal_preserved'), attack(tc.apiValue), attack(tc.apiValue)];
    expect(types.dayCounts(day).map((c) => (c.$1.rank, c.$2)), [(1, 2), (2, 1), (null, 2)]);
    expect(types.legendFor(day).last.label, 'Unclassified / removed type');
    expect(types.legendFor(const []).last.label, 'Unclassified');
  });

  test('the ranking is read and sent in the order of the doctor', () {
    expect(SeizureType.listFromJson(['typical_absence', 'nope', 'focal_preserved']),
        [absence, SeizureType.focalPreserved]);
    const update = CaseUpdatePayload(
      status: CaseStatus.inTreatment, treatmentPlan: '', initialEvaluation: '', seizureTypes: [absence, tc],
    );
    expect(update.toJson()['seizure_types'], ['typical_absence', 'generalized_tc']);
    expect(update.toJson()['seizure_types_ranked'], isTrue);
  });

  test('older servers do not send a type', () {
    final json = {
      'id': 1, 'case': 7, 'occurred_at': '2026-10-01T09:00:00Z', 'duration_seconds': 60,
      'took_medication': false, 'created_at': '2026-10-01T10:00:00Z',
    };
    expect(AttackEventModel.fromJson(json).seizureType, isNull);
    expect(AttackEventModel.fromJson({...json, 'seizure_type': 'x'}).seizureType, 'x');
  });
}
