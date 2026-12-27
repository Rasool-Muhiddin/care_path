import 'package:flutter/material.dart';

import '../../../core/widgets/glass_container.dart';
import '../models/stimulation_current.dart';

/// "End Session": asks for the stimulation current used in this session.
/// Mandatory: no tap-outside or back dismissal, no skip; the confirm button
/// is enabled only for a valid value, and a very low one asks for a second
/// confirmation. "إلغاء" doesn't end the session at all
/// (nothing is saved). Resolves to the value for the API, or null if
/// cancelled. [yesterday]: the wording for yesterday's session.
Future<String?> showStimulationCurrentDialog(BuildContext context, {bool yesterday = false}) {
  return showDialog<String>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _StimulationCurrentDialog(yesterday: yesterday),
  );
}

class _StimulationCurrentDialog extends StatefulWidget {
  const _StimulationCurrentDialog({required this.yesterday});
  final bool yesterday;

  @override
  State<_StimulationCurrentDialog> createState() => _StimulationCurrentDialogState();
}

class _StimulationCurrentDialogState extends State<_StimulationCurrentDialog> {
  final _controller = TextEditingController();
  final _focusNode = FocusNode();
  StimulationCurrentInput _input = StimulationCurrentInput.parse('');

  @override
  void dispose() {
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  Future<void> _confirm() async {
    final input = _input;
    if (!input.isValid) return;
    if (input.isSuspiciouslyLow) {
      final correct = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _LowCurrentDialog(value: input.apiValue),
      );
      if (!mounted) return;
      if (correct != true) {
        _focusNode.requestFocus();
        return;
      }
    }
    Navigator.of(context).pop(input.apiValue);
  }

  @override
  Widget build(BuildContext context) {
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.25)),
    );
    // Back button / gesture does nothing: the value is mandatory
    return PopScope(
      canPop: false,
      child: GlassDialog(
        title: 'تيار التحفيز المستخدم في هذه الجلسة ($stimulationCurrentUnit)',
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                widget.yesterday
                    ? 'أدخل قيمة التيار بالميكرو أمبير ($stimulationCurrentUnit) التي استخدمتها في جلسة يوم أمس لحفظها.'
                    : 'أدخل قيمة التيار بالميكرو أمبير ($stimulationCurrentUnit) التي استخدمتها في جلسة اليوم لإنهاء الجلسة.',
                style: const TextStyle(color: Colors.white70, fontSize: 13),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _controller,
                focusNode: _focusNode,
                autofocus: true,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                inputFormatters: [StimulationCurrentInputFormatter()],
                textAlign: TextAlign.center,
                textDirection: TextDirection.ltr,
                style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w600),
                cursorColor: Colors.white,
                onChanged: (text) => setState(() => _input = StimulationCurrentInput.parse(text)),
                onSubmitted: (_) => _confirm(),
                decoration: InputDecoration(
                  hintText: 'مثال: 2100',
                  suffixText: stimulationCurrentUnit,
                  suffixStyle: const TextStyle(color: Colors.white70, fontSize: 16),
                  hintStyle: const TextStyle(color: Colors.white38, fontSize: 16),
                  errorText: _input.error,
                  errorMaxLines: 2,
                  filled: true,
                  fillColor: Colors.white.withValues(alpha: 0.06),
                  enabledBorder: border,
                  focusedBorder: border.copyWith(borderSide: const BorderSide(color: Colors.white, width: 1.4)),
                  errorBorder: border.copyWith(borderSide: const BorderSide(color: Colors.redAccent)),
                  focusedErrorBorder: border.copyWith(borderSide: const BorderSide(color: Colors.redAccent, width: 1.4)),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            style: TextButton.styleFrom(foregroundColor: Colors.white70),
            child: const Text('إلغاء'),
          ),
          const SizedBox(width: 8),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Colors.white.withValues(alpha: 0.18),
              disabledBackgroundColor: Colors.white.withValues(alpha: 0.05),
              foregroundColor: Colors.white,
              disabledForegroundColor: Colors.white38,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: BorderSide(color: Colors.white.withValues(alpha: 0.3)),
              ),
            ),
            onPressed: _input.isValid ? _confirm : null,
            child: Text(widget.yesterday ? 'حفظ جلسة أمس' : 'إنهاء الجلسة'),
          ),
        ],
      ),
    );
  }
}

/// Soft check for a value under [stimulationCurrentLowWarning]. Resolves to
/// true for "yes, correct"; false or null (back button) returns to editing.
class _LowCurrentDialog extends StatelessWidget {
  const _LowCurrentDialog({required this.value});
  final String value;

  @override
  Widget build(BuildContext context) {
    return GlassDialog(
      title: 'تأكيد القيمة',
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '$value $stimulationCurrentUnit',
              textAlign: TextAlign.center,
              textDirection: TextDirection.ltr,
              style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 12),
            const Text(
              'القيمة المدخلة صغيرة جداً. تيار التحفيز يُكتب بالمايكرو أمبير، مثل 2100. هل القيمة صحيحة؟',
              style: TextStyle(color: Colors.white70, fontSize: 14),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(true),
          style: TextButton.styleFrom(foregroundColor: Colors.white70),
          child: const Text('نعم، صحيحة'),
        ),
        const SizedBox(width: 8),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: Colors.white.withValues(alpha: 0.18),
            foregroundColor: Colors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(color: Colors.white.withValues(alpha: 0.3)),
            ),
          ),
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('تعديل'),
        ),
      ],
    );
  }
}
