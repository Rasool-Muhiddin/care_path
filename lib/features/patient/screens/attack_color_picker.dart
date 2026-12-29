import 'package:flutter/material.dart';

import '../../../core/attacks/attack_type.dart';
import '../../../core/widgets/auto_direction.dart';

/// The patient's choice of attack type: one circle per color the doctor
/// assigned, most severe first, with the doctor's description of it if there
/// is one. Never the names of the types.
///
/// Without any description: large circles side by side. With one: a list, so
/// that long texts have the width of the dialog to wrap in.
class AttackColorPicker extends StatelessWidget {
  const AttackColorPicker({
    super.key,
    required this.colors,
    required this.selected,
    required this.onSelected,
    this.descriptions = const {},
  });

  final List<SeverityColor> colors;
  final SeverityColor? selected;
  final ValueChanged<SeverityColor> onSelected;
  final Map<SeverityColor, String> descriptions;

  @override
  Widget build(BuildContext context) => descriptions.isEmpty
      ? Center(
          child: Wrap(
            alignment: WrapAlignment.center,
            spacing: 14,
            runSpacing: 14,
            children: [
              for (final color in colors)
                _choice(
                  color,
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      AttackColorCircle(color, size: 68, selected: selected == color),
                      const SizedBox(height: 4),
                      _name(color),
                    ],
                  ),
                ),
            ],
          ),
        )
      : Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final color in colors)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: _choice(color, _row(color, descriptions[color])),
              ),
          ],
        );

  Widget _choice(SeverityColor color, Widget child) => Semantics(
        button: true,
        selected: selected == color,
        label: [color.arabicLabel, if (descriptions[color] case final text?) text].join('، '),
        excludeSemantics: true,
        onTap: () => onSelected(color),
        child: GestureDetector(
          key: ValueKey(color),
          behavior: HitTestBehavior.opaque,
          onTap: () => onSelected(color),
          child: child,
        ),
      );

  Widget _name(SeverityColor color) => Text(
        color.arabicLabel,
        style: TextStyle(
          color: Colors.white,
          fontSize: 14,
          fontWeight: selected == color ? FontWeight.w800 : FontWeight.w400,
        ),
      );

  Widget _row(SeverityColor color, String? description) => Container(
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: selected == color ? 0.18 : 0.06),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: selected == color ? Colors.white : Colors.white24),
        ),
        child: Row(
          children: [
            AttackColorCircle(color, size: 44, selected: selected == color),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _name(color),
                  if (description != null)
                    Text(
                      description,
                      textDirection: directionOf(description),
                      style: const TextStyle(color: Colors.white, fontSize: 15, height: 1.35),
                    ),
                ],
              ),
            ),
          ],
        ),
      );
}

/// A circle in a type's color. The outline keeps black visible on the dark
/// dialog; selected = a gap, a thick white ring and a check mark.
class AttackColorCircle extends StatelessWidget {
  const AttackColorCircle(this.color, {super.key, required this.size, this.selected = false});

  final SeverityColor color;
  final double size;
  final bool selected;

  @override
  Widget build(BuildContext context) => Container(
        width: size + 16,
        height: size + 16,
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: selected ? Colors.white : Colors.transparent, width: 4),
        ),
        child: DecoratedBox(
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: color.color,
            border: Border.all(color: Colors.white70, width: 1.5),
          ),
          child: selected ? Icon(Icons.check_rounded, color: color.textColor, size: size * 0.6) : null,
        ),
      );
}
