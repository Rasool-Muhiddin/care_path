import 'package:flutter/material.dart';

import '../attacks/attack_type.dart';

/// The color of an attack type with a count (calendar cell), or without text
/// ('') as the swatch of a list or legend. The light outline keeps black
/// visible on the dark background; on a pale session day ([onLight]) it is
/// dark, so that yellow and green stand out there.
class AttackTypeBadge extends StatelessWidget {
  const AttackTypeBadge(this.type, this.text, {super.key, this.fontSize = 12, this.minWidth = 0, this.compact = false, this.onLight = false});

  final AttackType type;
  final String text;
  final double fontSize;
  final double minWidth;

  /// Less padding, for a calendar cell with several counts
  final bool compact;
  final bool onLight;

  @override
  Widget build(BuildContext context) => Container(
        constraints: BoxConstraints(minWidth: minWidth),
        padding: EdgeInsets.symmetric(horizontal: fontSize * (compact ? 0.18 : 0.33)),
        decoration: BoxDecoration(
          color: type.color,
          borderRadius: BorderRadius.circular(fontSize * 0.4),
          border: Border.all(color: onLight ? onSessionColor : Colors.white70, width: 0.8),
        ),
        child: Text(
          text,
          maxLines: 1,
          textAlign: TextAlign.center,
          style: TextStyle(color: type.textColor, fontSize: fontSize, fontWeight: FontWeight.w700, height: 1.25),
        ),
      );
}

/// "[red] Focal with impaired consciousness": swatch and full name, which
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
          Semantics(label: type.colorLabel, child: AttackTypeBadge(type, '', minWidth: 22)),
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
