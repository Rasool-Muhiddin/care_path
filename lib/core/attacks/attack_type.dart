import 'package:flutter/material.dart';

import '../../features/doctor/models/case_model.dart';
import '../../features/doctor/models/seizure_type.dart';
import 'attack_models.dart';
import 'severity_color.dart';

export 'severity_color.dart';

/// Fill of a session day in every calendar (doctor, engineer, patient; the PDF
/// has the same in cases/pdf_export.py). Opaque and much paler than
/// [SeverityColor.green], the badge of a green seizure type, which can sit on
/// it. Text on it is [onSessionColor].
const Color sessionColor = Color(0xFFBBF7D0);
const Color onSessionColor = Color(0xFF111827);

/// The line and the points without attacks in the current chart. A neutral
/// light slate: no seizure type has it, and it is much lighter than the grey
/// of attacks without a type.
const Color currentLineColor = Color(0xFFCBD5E1);

/// What an attack is shown as. [severityColor]: null = grey.
@immutable
class AttackType {
  const AttackType(this.label, this.severityColor);
  const AttackType.grey(this.label) : severityColor = null;

  final String label;
  final SeverityColor? severityColor;

  Color get color => severityColor?.color ?? const Color(0xFF8B95A5);
  Color get textColor => severityColor?.textColor ?? const Color(0xFF111827);
  String get colorLabel => severityColor?.label ?? 'Grey';

  @override
  bool operator ==(Object other) =>
      other is AttackType && other.severityColor == severityColor && other.label == label;

  @override
  int get hashCode => Object.hash(severityColor, label);
}

/// The attack types of one case. The patient picks a color when logging an
/// attack and the attack stores the type's code, so an attack always has the
/// CURRENT color of its type.
class AttackTypes {
  factory AttackTypes.of(CaseModel c) => c.diagnosisType == DiagnosisType.epilepsy
      ? AttackTypes.colored(c.seizureColors)
      : AttackTypes._(const {}, const AttackType.grey('Attacks'), hasTypes: false);

  factory AttackTypes.colored(Map<SeizureType, SeverityColor> colors) {
    final byCode = {
      for (final MapEntry(key: type, value: color) in bySeverity(colors).entries)
        type.apiValue: AttackType(type.label, color),
    };
    // One of the seizure types is itself called "Unclassified"
    final taken = byCode.containsKey(SeizureType.unclassified.apiValue);
    return AttackTypes._(
      byCode,
      AttackType.grey(taken ? 'Unclassified (no type recorded)' : 'Unclassified'),
      hasTypes: true,
    );
  }

  AttackTypes._(this._byCode, this.unclassified, {required this.hasTypes});

  final Map<String, AttackType> _byCode;

  /// False for migraine: attacks are only counted, in [unclassified] grey.
  final bool hasTypes;

  /// Logged without a type
  final AttackType unclassified;

  /// Logged with a type the doctor has since removed from the case
  static const AttackType removed = AttackType.grey('Removed type');

  /// Most severe first
  List<AttackType> get assigned => _byCode.values.toList();

  AttackType of(AttackEventModel attack) =>
      attack.seizureType == null || !hasTypes ? unclassified : _byCode[attack.seizureType] ?? removed;

  /// The types a table lists: the case's own, "Unclassified", and "Removed
  /// type" only when one of [attacks] has it. Empty for migraine.
  List<AttackType> shownFor(Iterable<AttackEventModel> attacks) => [
        if (hasTypes) ...[...assigned, unclassified, if (attacks.any((a) => of(a) == removed)) removed],
      ];

  int countOf(AttackType type, Iterable<AttackEventModel> attacks) => attacks.where((a) => of(a) == type).length;

  /// A calendar day: the types that occurred, by severity, then one grey count of
  /// all attacks without a current type.
  List<(AttackType, int)> dayCounts(Iterable<AttackEventModel> attacks) => [
        for (final t in assigned)
          if (countOf(t, attacks) case final n when n > 0) (t, n),
        if (attacks.where((a) => of(a).severityColor == null).length case final n when n > 0) (unclassified, n),
      ];

  /// Legend: the case's types, then what grey means for [attacks].
  List<AttackType> legendFor(Iterable<AttackEventModel> attacks) => [
        ...assigned,
        AttackType.grey(
          attacks.any((a) => of(a) == removed) ? '${unclassified.label} / removed type' : unclassified.label,
        ),
      ];
}
