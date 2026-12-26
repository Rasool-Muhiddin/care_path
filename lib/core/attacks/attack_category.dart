import 'package:flutter/material.dart';

/// An attack shorter than this is [AttackCategory.short].
const int shortAttackSeconds = 10;

/// The category of an attack, the only definition in the app.
///
/// Every attack is in exactly one category:
/// - short: under [shortAttackSeconds], whether or not the patient called it
///   milder.
/// - milder: the patient called it milder than usual, and it is not short.
/// - normal: everything else, also attacks logged before the milder question
///   existed (isMilder == null).
/// Without a recorded duration only the patient's answer counts.
///
/// The backend has the same rule in cases/attack_categories.py. Both are
/// tested against cases/testdata/attack_categories.json.
///
/// In display order. [color] is a fill; [textColor] is readable on it.
enum AttackCategory {
  normal('Normal', Color(0xFFC62828), Colors.white),
  milder('Milder', Color(0xFFF97316), Color(0xFF111827)),
  short('Short', Color(0xFFFDD835), Color(0xFF111827));

  const AttackCategory(this.label, this.color, this.textColor);
  final String label;
  final Color color;
  final Color textColor;

  static AttackCategory of({required bool? isMilder, required int? durationSeconds}) {
    if (durationSeconds != null && durationSeconds < shortAttackSeconds) return short;
    return isMilder == true ? milder : normal;
  }
}
