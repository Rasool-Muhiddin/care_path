import 'package:flutter/material.dart';

/// The colors a seizure type can have, most severe first: the only definition
/// in the app. The doctor gives each type of an epilepsy case its own color.
///
/// The backend has the same list in cases/attack_types.py. Both are tested
/// against cases/testdata/seizure_colors.json. [name] is the key in the API.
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

/// One type per color
final int maxSeizureTypes = SeverityColor.values.length;
