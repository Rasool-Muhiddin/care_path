import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../models/pnp_details.dart';

/// 1-10 with the chosen number beside it. Follows the writing direction.
class SeveritySlider extends StatelessWidget {
  const SeveritySlider({super.key, required this.label, required this.value, required this.onChanged});

  /// For screen readers
  final String label;
  final int value;
  final ValueChanged<int>? onChanged;

  @override
  Widget build(BuildContext context) => Row(
        children: [
          Expanded(
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                activeTrackColor: AppAccent.caseC,
                inactiveTrackColor: Colors.white24,
                thumbColor: Colors.white,
                overlayColor: Colors.white24,
                activeTickMarkColor: Colors.black38,
                inactiveTickMarkColor: Colors.white60,
                trackHeight: 5,
              ),
              child: Semantics(
                label: label,
                child: Slider(
                  value: value.toDouble(),
                  min: 1,
                  max: maxSeverity.toDouble(),
                  divisions: maxSeverity - 1,
                  onChanged: onChanged == null ? null : (v) => onChanged!(v.round()),
                ),
              ),
            ),
          ),
          SizedBox(
            width: 34,
            child: Text(
              '$value',
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      );
}
