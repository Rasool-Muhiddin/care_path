import 'package:flutter/material.dart';

import '../../features/doctor/models/case_model.dart';
import '../../features/doctor/models/seizure_type.dart';
import 'attack_models.dart';

/// Rank of a seizure type -> color, the only definition in the app. Rank 1
/// (first) is the most severe type.
///
/// The doctor ranks the seizure types of an epilepsy case (at most
/// [maxSeizureTypes]); the patient picks a color when logging an attack and
/// the attack stores the type's code, so colors always follow the case's
/// CURRENT ranking.
///
/// The backend has the same rule in cases/attack_types.py. Both are tested
/// against cases/testdata/seizure_colors.json.
///
/// [color] is a fill; [textColor] is readable on it.
enum SeverityColor {
  black('Black', 'أسود', Color(0xFF111111), Colors.white),
  red('Red', 'أحمر', Color(0xFFD32F2F), Colors.white),
  yellow('Yellow', 'أصفر', Color(0xFFFDD835), Color(0xFF111827)),
  blue('Blue', 'أزرق', Color(0xFF2563EB), Colors.white),
  green('Green', 'أخضر', Color(0xFF22C55E), Color(0xFF111827));

  const SeverityColor(this.label, this.arabicLabel, this.color, this.textColor);
  final String label;
  final String arabicLabel;
  final Color color;
  final Color textColor;
}

final int maxSeizureTypes = SeverityColor.values.length;

/// Session days and the current line on staff screens. Neutral: green, blue
/// and the rest are seizure types there.
const Color sessionColor = Color(0xFFCBD5E1);

/// What an attack is shown as. [rank]: 1 = most severe, null = grey.
@immutable
class AttackType {
  const AttackType(this.label, this.rank, this.color, this.textColor);
  const AttackType.grey(String label) : this(label, null, const Color(0xFF8B95A5), const Color(0xFF111827));

  final String label;
  final int? rank;
  final Color color;
  final Color textColor;

  /// "1" ... "5", or "–" without a rank
  String get rankText => rank?.toString() ?? '–';

  @override
  bool operator ==(Object other) => other is AttackType && other.rank == rank && other.label == label;

  @override
  int get hashCode => Object.hash(rank, label);
}

/// The attack types of one case, from its current ranking.
class AttackTypes {
  factory AttackTypes.of(CaseModel c) => c.diagnosisType == DiagnosisType.epilepsy
      ? AttackTypes.ranked(c.seizureTypes)
      : AttackTypes._(const {}, const AttackType.grey('Attacks'), hasTypes: false);

  factory AttackTypes.ranked(List<SeizureType> ranking) {
    final byCode = {
      for (final (i, t) in ranking.take(maxSeizureTypes).indexed)
        t.apiValue: AttackType(t.label, i + 1, SeverityColor.values[i].color, SeverityColor.values[i].textColor),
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
  List<AttackType> get ranked => _byCode.values.toList();

  AttackType of(AttackEventModel attack) =>
      attack.seizureType == null || !hasTypes ? unclassified : _byCode[attack.seizureType] ?? removed;

  /// The types a table lists: the ranked ones, "Unclassified", and "Removed
  /// type" only when one of [attacks] has it. Empty for migraine.
  List<AttackType> shownFor(Iterable<AttackEventModel> attacks) => [
        if (hasTypes) ...[...ranked, unclassified, if (attacks.any((a) => of(a) == removed)) removed],
      ];

  int countOf(AttackType type, Iterable<AttackEventModel> attacks) => attacks.where((a) => of(a) == type).length;

  /// A calendar day: the types that occurred, by rank, then one grey count of
  /// all attacks without a current type.
  List<(AttackType, int)> dayCounts(Iterable<AttackEventModel> attacks) => [
        for (final t in ranked)
          if (countOf(t, attacks) case final n when n > 0) (t, n),
        if (attacks.where((a) => of(a).rank == null).length case final n when n > 0) (unclassified, n),
      ];

  /// Legend: the ranked types, then what grey means for [attacks].
  List<AttackType> legendFor(Iterable<AttackEventModel> attacks) => [
        ...ranked,
        AttackType.grey(
          attacks.any((a) => of(a) == removed) ? '${unclassified.label} / removed type' : unclassified.label,
        ),
      ];
}
