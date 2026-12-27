import 'package:flutter/material.dart';

import '../../../core/attacks/attack_type.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/attack_type_badge.dart';
import '../../../core/widgets/glass_container.dart';
import '../../../core/widgets/ltr_scope.dart';
import '../models/seizure_type.dart';

/// "Seizure Type" field (epilepsy cases only), used in New Case and Edit Case:
/// [showSeizureTypeDialog] selects the types, then the doctor orders them with
/// the arrows, most severe first. The rank gives each type its fixed color,
/// which is what the patient sees when logging an attack.
class SeizureTypeField extends StatelessWidget {
  const SeizureTypeField({
    super.key,
    required this.selected,
    required this.onChanged,
    this.enabled = true,
  });

  /// Most severe first
  final List<SeizureType> selected;
  final ValueChanged<List<SeizureType>> onChanged;
  final bool enabled;

  Future<void> _open(BuildContext context) async {
    final result = await showSeizureTypeDialog(context, selected);
    if (result != null) onChanged(result);
  }

  void _move(int from, int to) {
    final types = [...selected];
    types.insert(to, types.removeAt(from));
    onChanged(types);
  }

  @override
  Widget build(BuildContext context) {
    const hint = TextStyle(color: Colors.white60, fontSize: 12);
    final ranked = AttackTypes.ranked(selected).ranked;

    Widget arrow(IconData icon, String tooltip, int from, int to) => IconButton(
          tooltip: tooltip,
          visualDensity: VisualDensity.compact,
          icon: Icon(icon),
          color: Colors.white,
          disabledColor: Colors.white24,
          onPressed: enabled && to >= 0 && to < selected.length ? () => _move(from, to) : null,
        );

    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white.withValues(alpha: enabled ? 0.2 : 0.1)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (ranked.isNotEmpty) ...[
            const Text(
              'Order them with the arrows: 1 = most severe. The patient sees only the colors.',
              style: hint,
            ),
            const SizedBox(height: 4),
            for (final (i, t) in ranked.indexed)
              AttackTypeRow(
                t,
                key: ValueKey(selected[i]),
                style: const TextStyle(color: Colors.white, fontSize: 13),
                trailing: [
                  arrow(Icons.arrow_upward, 'More severe', i, i - 1),
                  arrow(Icons.arrow_downward, 'Less severe', i, i + 1),
                ],
              ),
          ],
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton.icon(
              onPressed: enabled ? () => _open(context) : null,
              style: TextButton.styleFrom(foregroundColor: Colors.white, padding: EdgeInsets.zero),
              icon: Icon(selected.isEmpty ? Icons.add : Icons.edit_outlined, size: 18),
              label: Text(selected.isEmpty ? 'Select seizure types (optional)' : 'Change types'),
            ),
          ),
        ],
      ),
    );
  }
}

/// Multi-select dialog with every [SeizureType], at most [maxSeizureTypes].
/// Resolves on OK to the types that were already ranked, in their order, then
/// the newly ticked ones; null on Cancel / dismiss (no change).
Future<List<SeizureType>?> showSeizureTypeDialog(BuildContext context, List<SeizureType> current) {
  return showDialog<List<SeizureType>>(
    context: context,
    builder: (context) => LtrScope(child: _SeizureTypeDialog(initial: current)),
  );
}

class _SeizureTypeDialog extends StatefulWidget {
  const _SeizureTypeDialog({required this.initial});
  final List<SeizureType> initial;

  @override
  State<_SeizureTypeDialog> createState() => _SeizureTypeDialogState();
}

class _SeizureTypeDialogState extends State<_SeizureTypeDialog> {
  // Keeps the insertion order = the ranking so far
  late final Set<SeizureType> _checked = {...widget.initial};

  bool get _full => _checked.length >= maxSeizureTypes;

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
          Text('${_checked.length} of $maxSeizureTypes', style: const TextStyle(color: Colors.white54, fontSize: 12)),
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
                title: Text(
                  type.label,
                  style: TextStyle(
                    color: _full && !_checked.contains(type) ? Colors.white38 : Colors.white,
                    fontSize: 13.5,
                  ),
                ),
                onChanged: _full && !_checked.contains(type)
                    ? null
                    : (on) => setState(() => on == true ? _checked.add(type) : _checked.remove(type)),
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
          onPressed: _checked.length > maxSeizureTypes ? null : () => Navigator.of(context).pop(_checked.toList()),
          child: const Text('OK'),
        ),
      ],
    );
  }
}
