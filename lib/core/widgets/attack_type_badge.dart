import 'package:flutter/material.dart';

import '../attacks/attack_type.dart';

/// A number on the color of an attack type: a count in a calendar cell, the
/// rank in a list, or nothing ('') as a legend swatch. The light outline keeps
/// black visible on the dark background.
class AttackTypeBadge extends StatelessWidget {
  const AttackTypeBadge(this.type, this.text, {super.key, this.fontSize = 12, this.minWidth = 0, this.compact = false});

  final AttackType type;
  final String text;
  final double fontSize;
  final double minWidth;

  /// Less padding, for a calendar cell with several counts
  final bool compact;

  @override
  Widget build(BuildContext context) => Container(
        constraints: BoxConstraints(minWidth: minWidth),
        padding: EdgeInsets.symmetric(horizontal: fontSize * (compact ? 0.18 : 0.33)),
        decoration: BoxDecoration(
          color: type.color,
          borderRadius: BorderRadius.circular(fontSize * 0.4),
          border: Border.all(color: Colors.white70, width: 0.8),
        ),
        child: Text(
          text,
          maxLines: 1,
          textAlign: TextAlign.center,
          style: TextStyle(color: type.textColor, fontSize: fontSize, fontWeight: FontWeight.w700, height: 1.25),
        ),
      );
}

/// "[1] Focal with impaired consciousness": rank badge and full name, which
/// wraps. [trailing]: e.g. a count.
class AttackTypeRow extends StatelessWidget {
  const AttackTypeRow(this.type, {super.key, required this.style, this.trailing = const [], this.subtitle});

  final AttackType type;
  final TextStyle style;
  final List<Widget> trailing;
  final Widget? subtitle;

  @override
  Widget build(BuildContext context) => Row(
        crossAxisAlignment: subtitle == null ? CrossAxisAlignment.center : CrossAxisAlignment.start,
        children: [
          AttackTypeBadge(type, type.rankText, minWidth: 22),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [Text(type.label, style: style), if (subtitle != null) subtitle!],
            ),
          ),
          ...trailing,
        ],
      );
}
