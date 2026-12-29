import 'package:flutter/material.dart';

import '../../../core/network/api_client.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/auto_direction.dart';
import '../../../core/widgets/glass_container.dart';

/// Editing a sent text message, in the case chats and the discussion room:
/// the menu of a long-pressed message, the edit dialog and the "edited" label.
/// English for the staff, Arabic for patients.

TextDirection _directionFor(bool isStaff) => isStaff ? TextDirection.ltr : TextDirection.rtl;

class MessageAction {
  const MessageAction(this.icon, this.label, this.onSelected, {this.color = Colors.white});
  const MessageAction.edit(VoidCallback onSelected, {required bool isStaff})
      : this(Icons.edit_outlined, isStaff ? 'Edit' : 'تعديل', onSelected);

  final IconData icon;
  final String label;
  final VoidCallback onSelected;
  final Color color;
}

Future<void> showMessageActions(BuildContext context, List<MessageAction> actions, {required bool isStaff}) async {
  final chosen = await showModalBottomSheet<MessageAction>(
    context: context,
    backgroundColor: AppGlassColors.baseDark,
    showDragHandle: true,
    builder: (context) => Directionality(
      textDirection: _directionFor(isStaff),
      child: SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final action in actions)
              ListTile(
                leading: Icon(action.icon, color: action.color),
                title: Text(action.label, style: TextStyle(color: action.color)),
                onTap: () => Navigator.pop(context, action),
              ),
          ],
        ),
      ),
    ),
  );
  chosen?.onSelected();
}

/// Small "edited" under the text of an edited message.
class EditedLabel extends StatelessWidget {
  const EditedLabel({super.key, required this.isStaff});
  final bool isStaff;

  @override
  Widget build(BuildContext context) => Text(
        isStaff ? 'edited' : 'معدّلة',
        style: const TextStyle(color: Colors.white60, fontSize: 10.5, fontStyle: FontStyle.italic),
      );
}

/// Edits [text]; closes when [onSave] succeeds. After an error the dialog
/// stays open with what was typed.
Future<void> showEditMessageDialog(
  BuildContext context, {
  required String text,
  required bool isStaff,
  required Future<void> Function(String text) onSave,
}) =>
    showDialog<void>(
      context: context,
      barrierDismissible: false, // a tap outside must not lose the text
      builder: (context) => Directionality(
        textDirection: _directionFor(isStaff),
        child: _EditMessageDialog(text: text, isStaff: isStaff, onSave: onSave),
      ),
    );

class _EditMessageDialog extends StatefulWidget {
  const _EditMessageDialog({required this.text, required this.isStaff, required this.onSave});

  final String text;
  final bool isStaff;
  final Future<void> Function(String text) onSave;

  @override
  State<_EditMessageDialog> createState() => _EditMessageDialogState();
}

class _EditMessageDialogState extends State<_EditMessageDialog> {
  late final _controller = TextEditingController(text: widget.text);
  bool _isSaving = false;
  String? _error;

  String _t(String english, String arabic) => widget.isStaff ? english : arabic;

  bool get _canSave {
    final text = _controller.text.trim();
    return !_isSaving && text.isNotEmpty && text != widget.text;
  }

  Future<void> _save() async {
    setState(() {
      _isSaving = true;
      _error = null;
    });
    try {
      await widget.onSave(_controller.text.trim());
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (!mounted) return;
      final reason = e is ApiException ? e.message : _t('Unexpected error', 'حدث خطأ غير متوقع');
      setState(() {
        _isSaving = false;
        _error = '${_t("Couldn't save the change", 'تعذّر حفظ التعديل')}: $reason';
      });
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        backgroundColor: AppGlassColors.baseDark,
        scrollable: true,
        title: Text(_t('Edit message', 'تعديل الرسالة'), style: const TextStyle(color: Colors.white, fontSize: 18)),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _controller,
                autofocus: true,
                enabled: !_isSaving,
                minLines: 1,
                maxLines: 6,
                keyboardType: TextInputType.multiline,
                textDirection: directionOf(_controller.text),
                style: const TextStyle(color: Colors.white),
                cursorColor: Colors.white,
                decoration: InputDecoration(
                  filled: true,
                  fillColor: Colors.white.withValues(alpha: 0.08),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                ),
                onChanged: (_) => setState(() {}),
              ),
              if (_error != null) ...[
                const SizedBox(height: 10),
                Text(_error!, style: AppText.error),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: _isSaving ? null : () => Navigator.of(context).pop(),
            child: Text(_t('Cancel', 'إلغاء')),
          ),
          FilledButton(
            onPressed: _canSave ? _save : null,
            child: _isSaving
                ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : Text(_t('Save', 'حفظ')),
          ),
        ],
      );
}
