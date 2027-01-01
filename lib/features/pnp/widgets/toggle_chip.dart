import 'package:flutter/material.dart';

/// An on/off choice on the dark glass surfaces. [dot]: the color of what it
/// stands for in a chart.
class ToggleChip extends StatelessWidget {
  const ToggleChip({super.key, required this.label, required this.selected, required this.onTap, this.dot});

  final String label;
  final bool selected;
  final VoidCallback? onTap;
  final Color? dot;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        selected: selected,
        child: Material(
          color: Colors.white.withValues(alpha: selected ? 0.22 : 0.05),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(color: Colors.white.withValues(alpha: selected ? 0.7 : 0.2)),
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (dot == null)
                    Icon(selected ? Icons.check_box_outlined : Icons.check_box_outline_blank,
                        size: 17, color: selected ? Colors.white : Colors.white54)
                  else
                    Container(
                      width: 12,
                      height: 12,
                      decoration: BoxDecoration(
                        color: selected ? dot : Colors.transparent,
                        shape: BoxShape.circle,
                        border: Border.all(color: dot!, width: 2),
                      ),
                    ),
                  const SizedBox(width: 7),
                  Flexible(
                    child: Text(label, style: TextStyle(color: selected ? Colors.white : Colors.white70, fontSize: 13)),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
}
