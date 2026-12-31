import 'dart:convert';
import 'dart:io';

import 'package:axon/core/attacks/attack_models.dart';
import 'package:axon/core/attacks/attack_type.dart';
import 'package:axon/features/doctor/models/case_model.dart';
import 'package:axon/features/doctor/models/seizure_type.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/seizure_colors.dart';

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
      for (final c in SeverityColor.values) {'key': c.name, 'label': c.label, 'color': hex(c.color), 'text_color': hex(c.textColor)},
    ], shared['colors']);
    final plain = AttackTypes.colored(const {});
    expect({'color': hex(plain.unclassified.color), 'text_color': hex(plain.unclassified.textColor)}, shared['grey']);
    expect({
      'unclassified': plain.unclassified.label,
      'unclassified_when_selected':
          AttackTypes.colored(const {SeizureType.unclassified: SeverityColor.yellow}).unclassified.label,
      'removed': AttackTypes.removed.label,
    }, shared['labels']);
    expect(maxSeizureTypes, 4);
  });

  test('numbers are readable on every color (WCAG 4.5:1)', () {
    double contrast(Color x, Color y) {
      final a = x.computeLuminance() + 0.05, b = y.computeLuminance() + 0.05;
      return a > b ? a / b : b / a;
    }

    for (final t in [...AttackTypes.colored(inColorOrder(SeizureType.values.take(4).toList())).assigned, AttackTypes.removed]) {
      expect(contrast(t.color, t.textColor), greaterThanOrEqualTo(4.5), reason: t.label);
    }
  });

  test('the current color of the type, by severity; removed and missing types are grey', () {
    final a = attack(absence.apiValue);
    final types = AttackTypes.colored(
      {absence: SeverityColor.green, SeizureType.focalImpaired: SeverityColor.yellow, tc: SeverityColor.red},
    );
    expect(types.assigned.map((t) => t.severityColor), [SeverityColor.red, SeverityColor.yellow, SeverityColor.green]);
    expect((types.of(a).color, types.of(a).label), (SeverityColor.green.color, absence.label));
    final changed = AttackTypes.colored({absence: SeverityColor.blue});
    expect(changed.of(a).severityColor, SeverityColor.blue);
    expect(changed.of(attack(tc.apiValue)), AttackTypes.removed);
    expect(changed.of(attack()).label, 'Unclassified');
    expect(changed.shownFor([attack()]).map((t) => t.label), [absence.label, 'Unclassified']);
    expect(changed.shownFor([attack(tc.apiValue)]).last, AttackTypes.removed);
  });

  test('a calendar day: by severity, one grey count for the rest', () {
    final types = AttackTypes.colored({absence: SeverityColor.green, tc: SeverityColor.red});
    final day = [attack(), attack(absence.apiValue), attack('focal_preserved'), attack(tc.apiValue), attack(tc.apiValue)];
    expect(types.dayCounts(day).map((c) => (c.$1.severityColor, c.$2)),
        [(SeverityColor.red, 2), (SeverityColor.green, 1), (null, 2)]);
    expect(types.legendFor(day).last.label, 'Unclassified / removed type');
    expect(types.legendFor(const []).last.label, 'Unclassified');
  });

  test('types and colors are read and sent by severity', () {
    final read = seizureColorsFromJson([
      {'code': 'typical_absence', 'color': 'green'},
      {'code': 'nope', 'color': 'red'},
      {'code': 'focal_preserved', 'color': 'red'},
      {'code': 'generalized_tc', 'color': 'black'}, // removed: ignored
    ]);
    expect(read.entries.map((e) => (e.key, e.value)),
        [(SeizureType.focalPreserved, SeverityColor.red), (absence, SeverityColor.green)]);
    expect(seizureColorsFromJson(null), isEmpty);
    const update = CaseUpdatePayload(
      status: CaseStatus.inTreatment,
      treatmentPlan: '',
      initialEvaluation: '',
      seizureColors: {absence: SeverityColor.green, tc: SeverityColor.red},
    );
    expect(update.toJson()['seizure_type_colors'], [
      {'code': 'generalized_tc', 'color': 'red'},
      {'code': 'typical_absence', 'color': 'green'},
    ]);
    expect(update.toJson().containsKey('seizure_types'), isFalse);
  });

  test('descriptions: read per type; only the changed ones are sent', () {
    final json = [
      {'code': 'typical_absence', 'color': 'green', 'patient_description': 'شرود'},
      {'code': 'generalized_tc', 'color': 'red'},
    ];
    final stored = seizureDescriptionsFromJson(json);
    expect(stored, {absence: 'شرود'});
    expect(seizureDescriptionsFromJson(null), isEmpty);
    expect(changedDescriptions({absence: 'شرود ', tc: ''}, stored), isEmpty);
    expect(changedDescriptions({absence: '', tc: 'x'}, stored), {absence: '', tc: 'x'});
    expect(seizureColorsToJson(seizureColorsFromJson(json), {absence: '', SeizureType.focalImpaired: 'not selected'}), [
      {'code': 'generalized_tc', 'color': 'red'},
      {'code': 'typical_absence', 'color': 'green', 'patient_description': ''},
    ]);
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
