import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/attacks/severity_color.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/auto_direction.dart';
import '../../../core/widgets/glass_container.dart';
import '../../../core/widgets/ltr_scope.dart';
import '../models/seizure_type.dart';

/// What is missing in the seizure types of an epilepsy case, or null. That a
/// type with recorded attacks stays is checked by the server.
String? seizureTypesError(Map<SeizureType, SeverityColor?> types) => types.isEmpty
    ? 'Select at least one seizure type.'
    : types.containsValue(null)
        ? 'Choose a color for every seizure type.'
        : null;

/// "Seizure Type" field (epilepsy cases only), used in New Case and Edit Case:
/// [showSeizureTypeDialog] selects the types, then the doctor gives each one a
/// color and, optionally, a description for the patient. A color can be used
/// once; the patient sees the color and the description when logging an
/// attack, never the type. The rows keep their place while colors are changed.
class SeizureTypeField extends StatelessWidget {
  const SeizureTypeField({
    super.key,
    required this.selected,
    required this.onChanged,
    required this.descriptions,
    required this.onDescriptionChanged,
    this.enabled = true,
  });

  /// null = no color chosen yet
  final Map<SeizureType, SeverityColor?> selected;
  final ValueChanged<Map<SeizureType, SeverityColor?>> onChanged;

  /// Read when a type's row appears; its text field keeps the text after that.
  /// May have types that are not [selected] (their text comes back with them).
  final Map<SeizureType, String> descriptions;
  final void Function(SeizureType type, String text) onDescriptionChanged;
  final bool enabled;

  Future<void> _open(BuildContext context) async {
    final types = await showSeizureTypeDialog(context, selected.keys.toList());
    if (types != null) onChanged({for (final t in types) t: selected[t]});
  }

  @override
  Widget build(BuildContext context) {
    const hint = TextStyle(color: Colors.white60, fontSize: 12);
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white.withValues(alpha: enabled ? 0.2 : 0.1)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (selected.isNotEmpty)
            const Text(
              'Choose a color for each type: red = most severe, green = least severe. '
              'Each color can be used once; tap a chosen color again to free it. '
              'The patient sees only the color and your description, never the name of the type.',
              style: hint,
            ),
          for (final MapEntry(key: type, value: color) in selected.entries)
            Padding(
              key: ValueKey(type),
              padding: const EdgeInsets.only(top: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(type.label, style: const TextStyle(color: Colors.white, fontSize: 13)),
                  Wrap(
                    children: [for (final c in SeverityColor.values) _dot(type, c, color)],
                  ),
                  if (color == null)
                    const Text('Choose a color', style: TextStyle(color: AppAccent.caseC, fontSize: 12)),
                  const SizedBox(height: 6),
                  _DescriptionField(
                    key: ValueKey((type, 'description')),
                    initial: descriptions[type] ?? '',
                    enabled: enabled,
                    onChanged: (text) => onDescriptionChanged(type, text),
                  ),
                ],
              ),
            ),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton.icon(
              onPressed: enabled ? () => _open(context) : null,
              style: TextButton.styleFrom(foregroundColor: Colors.white, padding: EdgeInsets.zero),
              icon: Icon(selected.isEmpty ? Icons.add : Icons.edit_outlined, size: 18),
              label: Text(selected.isEmpty ? 'Select seizure types' : 'Change types'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _dot(SeizureType type, SeverityColor c, SeverityColor? current) => _ColorDot(
        key: ValueKey((type, c)),
        color: c,
        selected: c == current,
        usedByAnother: c != current && selected.containsValue(c),
        onTap: enabled ? () => onChanged({...selected, type: c == current ? null : c}) : null,
      );
}

/// "Description for patient" of one type. The writing direction follows the
/// text, so Arabic reads correctly on this English screen.
class _DescriptionField extends StatefulWidget {
  const _DescriptionField({super.key, required this.initial, required this.enabled, required this.onChanged});

  final String initial;
  final bool enabled;
  final ValueChanged<String> onChanged;

  @override
  State<_DescriptionField> createState() => _DescriptionFieldState();
}

class _DescriptionFieldState extends State<_DescriptionField> {
  late final _controller = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TextField(
        controller: _controller,
        enabled: widget.enabled,
        minLines: 2,
        maxLines: 5,
        keyboardType: TextInputType.multiline,
        inputFormatters: [_CodePointLimit(maxPatientDescription)],
        textDirection: directionOf(_controller.text),
        style: const TextStyle(color: Colors.white, fontSize: 13.5),
        cursorColor: Colors.white,
        decoration: glassInputDecoration('Description for patient (optional)').copyWith(
          isDense: true,
          floatingLabelBehavior: FloatingLabelBehavior.always,
          hintText: 'Shown to the patient next to this color',
          hintTextDirection: TextDirection.ltr,
          hintStyle: const TextStyle(color: Colors.white38, fontSize: 12.5),
          counterText: '${_controller.text.runes.length} / $maxPatientDescription',
          counterStyle: const TextStyle(color: Colors.white54, fontSize: 11),
        ),
        onChanged: (text) {
          setState(() {}); // direction and counter
          widget.onChanged(text);
        },
      );
}

/// Like TextField.maxLength, but counts code points as the server does:
/// maxLength counts an Arabic letter and its vowel marks as one.
class _CodePointLimit extends TextInputFormatter {
  _CodePointLimit(this.max);
  final int max;

  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    if (newValue.text.runes.length <= max) return newValue;
    if (oldValue.text.runes.length >= max) return oldValue;
    // A long paste: keep what fits
    final text = String.fromCharCodes(newValue.text.runes.take(max));
    return TextEditingValue(text: text, selection: TextSelection.collapsed(offset: text.length));
  }
}

/// A color to choose. Selected = white ring and check mark; used by another
/// type = faded, crossed out and not tappable.
class _ColorDot extends StatelessWidget {
  const _ColorDot({super.key, required this.color, required this.selected, required this.usedByAnother, this.onTap});

  final SeverityColor color;
  final bool selected;
  final bool usedByAnother;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Tooltip(
        message: usedByAnother ? '${color.label} (already used)' : color.label,
        excludeFromSemantics: true,
        child: Semantics(
          button: true,
          enabled: !usedByAnother && onTap != null,
          selected: selected,
          label: usedByAnother ? '${color.label}, already used' : color.label,
          child: InkResponse(
            onTap: usedByAnother ? null : onTap,
            radius: 24,
            child: Container(
              width: 40,
              height: 40,
              margin: const EdgeInsets.all(2),
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: selected ? Colors.white : Colors.transparent, width: 2.5),
              ),
              child: Opacity(
                opacity: usedByAnother ? 0.3 : 1,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: color.color,
                    // Stands out on the dark background
                    border: Border.all(color: Colors.white70, width: 1.2),
                  ),
                  child: selected || usedByAnother
                      ? Icon(selected ? Icons.check_rounded : Icons.close_rounded, size: 20, color: color.textColor)
                      : null,
                ),
              ),
            ),
          ),
        ),
      );
}

/// Multi-select dialog with every [SeizureType], at most [maxSeizureTypes].
/// Resolves on OK to the types that were already selected, in their order,
/// then the newly ticked ones; null on Cancel / dismiss (no change).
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
  // Keeps the insertion order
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
