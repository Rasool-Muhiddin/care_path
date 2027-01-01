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
/// light slate: no attack has it.
const Color currentLineColor = Color(0xFFCBD5E1);

/// What an attack is shown as. [severityColor]: null = an epilepsy attack
/// without a current type, in white.
@immutable
class AttackType {
  const AttackType(this.label, this.severityColor);

  /// Should not exist: the server requires a type and keeps the types that
  /// have attacks. If it does, it is listed rather than hidden.
  static const AttackType notSet = AttackType('Type not set', null);

  /// Migraine attacks have no types and are all red.
  static const AttackType migraine = AttackType('Attacks', SeverityColor.red);

  final String label;
  final SeverityColor? severityColor;

  Color get color => severityColor?.color ?? Colors.white;
  Color get textColor => severityColor?.textColor ?? const Color(0xFF111827);
  String get colorLabel => severityColor?.label ?? 'White';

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
      : AttackTypes._(const {}, AttackType.migraine, hasTypes: false);

  factory AttackTypes.colored(Map<SeizureType, SeverityColor> colors) => AttackTypes._(
        {
          for (final MapEntry(key: type, value: color) in bySeverity(colors).entries)
            type.apiValue: AttackType(type.label, color),
        },
        AttackType.notSet,
        hasTypes: true,
      );

  AttackTypes._(this._byCode, this.other, {required this.hasTypes});

  final Map<String, AttackType> _byCode;

  /// False for migraine: attacks are only counted, all in red.
  final bool hasTypes;

  /// [AttackType.migraine] or [AttackType.notSet]
  final AttackType other;

  /// Most severe first
  List<AttackType> get assigned => _byCode.values.toList();

  AttackType of(AttackEventModel attack) => _byCode[attack.seizureType] ?? other;

  /// The types a table lists: the case's own, and "Type not set" only when one
  /// of [attacks] has none. Empty for migraine.
  List<AttackType> shownFor(Iterable<AttackEventModel> attacks) => hasTypes ? legendFor(attacks) : const [];

  int countOf(AttackType type, Iterable<AttackEventModel> attacks) => attacks.where((a) => of(a) == type).length;

  /// A calendar day: the types that occurred, by severity.
  List<(AttackType, int)> dayCounts(Iterable<AttackEventModel> attacks) => [
        for (final t in [...assigned, other])
          if (countOf(t, attacks) case final n when n > 0) (t, n),
      ];

  /// The colors [attacks] are drawn in, most severe first.
  List<AttackType> legendFor(Iterable<AttackEventModel> attacks) => [
        ...assigned,
        if (!hasTypes || attacks.any((a) => of(a) == other)) other,
      ];
}
