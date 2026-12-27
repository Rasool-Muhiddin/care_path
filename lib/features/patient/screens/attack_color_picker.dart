import 'package:flutter/material.dart';

import '../../../core/attacks/attack_type.dart';

/// The patient's choice of attack type: one large circle per type the doctor
/// ranked, most severe first. Only colors, never the names of the types.
class AttackColorPicker extends StatelessWidget {
  const AttackColorPicker({super.key, required this.count, required this.selected, required this.onSelected});

  final int count;
  final int? selected;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) => Center(
        child: Wrap(
          alignment: WrapAlignment.center,
          spacing: 14,
          runSpacing: 14,
          children: [
            for (final (i, color) in SeverityColor.values.take(count).indexed)
              Semantics(
                button: true,
                selected: selected == i,
                label: color.arabicLabel,
                excludeSemantics: true,
                onTap: () => onSelected(i),
                child: GestureDetector(
                  key: ValueKey(color),
                  behavior: HitTestBehavior.opaque,
                  onTap: () => onSelected(i),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      AttackColorCircle(color, size: 68, selected: selected == i),
                      const SizedBox(height: 4),
                      Text(
                        color.arabicLabel,
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 14,
                          fontWeight: selected == i ? FontWeight.w800 : FontWeight.w400,
                        ),
                      ),
                    ],
                  ),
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
