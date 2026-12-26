import 'package:flutter/material.dart';

import '../attacks/attack_category.dart';

/// A number or word on the color of an attack category: "2" in a calendar
/// cell, "Milder" next to an attack, or an empty swatch in a legend.
class AttackCategoryBadge extends StatelessWidget {
  const AttackCategoryBadge(this.category, this.text, {super.key, this.fontSize = 12, this.minWidth = 0, this.compact = false});

  final AttackCategory category;
  final String text;
  final double fontSize;
  final double minWidth;

  /// Less padding, for a calendar cell with several counts
  final bool compact;

  @override
  Widget build(BuildContext context) => Container(
        constraints: BoxConstraints(minWidth: minWidth),
        padding: EdgeInsets.symmetric(horizontal: fontSize * (compact ? 0.18 : 0.33)),
        decoration: BoxDecoration(color: category.color, borderRadius: BorderRadius.circular(fontSize * 0.4)),
        child: Text(
          text,
          maxLines: 1,
          textAlign: TextAlign.center,
          style: TextStyle(color: category.textColor, fontSize: fontSize, fontWeight: FontWeight.w700, height: 1.25),
        ),
      );
}
