import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/glass_container.dart';
import '../models/seizure_type.dart';

/// "Seizure Type" field (epilepsy cases only): shows the selected types as
/// chips; tapping it opens [showSeizureTypeDialog]. Used in New Case and
/// Edit Case.
class SeizureTypeField extends StatelessWidget {
  const SeizureTypeField({
    super.key,
    required this.selected,
    required this.onChanged,
    this.enabled = true,
  });

  final List<SeizureType> selected;
  final ValueChanged<List<SeizureType>> onChanged;
  final bool enabled;

  Future<void> _open(BuildContext context) async {
    final result = await showSeizureTypeDialog(context, selected);
    if (result != null) onChanged(result);
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: enabled ? () => _open(context) : null,
        child: InputDecorator(
          isEmpty: selected.isEmpty,
          decoration: InputDecoration(
            hintText: 'Select seizure types (optional)',
            hintStyle: const TextStyle(color: Colors.white54, fontSize: 12),
            filled: true,
            fillColor: Colors.white.withValues(alpha: 0.06),
            contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
            suffixIcon: const Icon(Icons.arrow_drop_down, color: Colors.white70),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.2)),
            ),
            disabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.1)),
            ),
          ),
          child: selected.isEmpty
              ? null
              : Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [for (final t in selected) SeizureTypeChip(label: t.label)],
                ),
        ),
      ),
    );
  }
}

/// A read-only chip for one seizure type (field and case details).
class SeizureTypeChip extends StatelessWidget {
  const SeizureTypeChip({super.key, required this.label});
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: AppAccent.caseC.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppAccent.caseC.withValues(alpha: 0.45)),
      ),
      child: Text(label, style: const TextStyle(color: Colors.white, fontSize: 12)),
    );
  }
}

/// Multi-select dialog with every [SeizureType] (backend order). Resolves to
/// the new selection on OK, or null on Cancel / dismiss (no change).
Future<List<SeizureType>?> showSeizureTypeDialog(BuildContext context, List<SeizureType> current) {
  return showDialog<List<SeizureType>>(
    context: context,
    builder: (context) => _SeizureTypeDialog(initial: current),
  );
}

class _SeizureTypeDialog extends StatefulWidget {
  const _SeizureTypeDialog({required this.initial});
  final List<SeizureType> initial;

  @override
  State<_SeizureTypeDialog> createState() => _SeizureTypeDialogState();
}

class _SeizureTypeDialogState extends State<_SeizureTypeDialog> {
  late final Set<SeizureType> _checked = {...widget.initial};

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: AppGlassColors.baseDark,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      titlePadding: const EdgeInsets.fromLTRB(20, 18, 20, 4),
      contentPadding: const EdgeInsets.symmetric(vertical: 4),
      title: Row(
        children: [
          const Expanded(
            child: Text('Seizure Type', style: TextStyle(color: Colors.white, fontSize: 17)),
          ),
          Text('${_checked.length} selected', style: const TextStyle(color: Colors.white54, fontSize: 12)),
        ],
      ),
      // Scrolls inside the dialog; the dialog itself never exceeds the screen
      content: SizedBox(
        width: double.maxFinite,
        child: ListView(
          shrinkWrap: true,
          children: [
            for (final type in SeizureType.values)
              CheckboxListTile(
                value: _checked.contains(type),
                dense: true,
                controlAffinity: ListTileControlAffinity.leading,
                activeColor: AppAccent.caseC,
                checkColor: Colors.black,
                side: const BorderSide(color: Colors.white54),
                title: Text(type.label, style: const TextStyle(color: Colors.white, fontSize: 13.5)),
                onChanged: (on) => setState(() => on == true ? _checked.add(type) : _checked.remove(type)),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel', style: TextStyle(color: Colors.white70)),
        ),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: Colors.white.withValues(alpha: 0.18)),
          // Backend order, whatever order they were ticked in
          onPressed: () => Navigator.of(context).pop(SeizureType.values.where(_checked.contains).toList()),
          child: const Text('OK'),
        ),
      ],
    );
  }
}
