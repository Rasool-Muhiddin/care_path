import 'package:flutter/material.dart';

import '../../../core/widgets/glass_container.dart';
import '../models/stimulation_current.dart';

/// "End Session": asks for the stimulation current used in this session.
/// Mandatory: no tap-outside or back dismissal, no skip; the confirm button
/// is enabled only for a valid value. "إلغاء" doesn't end the session at all
/// (nothing is saved). Resolves to the value for the API, or null if
/// cancelled.
Future<String?> showStimulationCurrentDialog(BuildContext context) {
  return showDialog<String>(
    context: context,
    barrierDismissible: false,
    builder: (_) => const _StimulationCurrentDialog(),
  );
}

class _StimulationCurrentDialog extends StatefulWidget {
  const _StimulationCurrentDialog();

  @override
  State<_StimulationCurrentDialog> createState() => _StimulationCurrentDialogState();
}

class _StimulationCurrentDialogState extends State<_StimulationCurrentDialog> {
  final _controller = TextEditingController();
  StimulationCurrentInput _input = StimulationCurrentInput.parse('');

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _confirm() {
    if (_input.isValid) Navigator.of(context).pop(_input.apiValue);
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
              const Text(
                'أدخل قيمة التيار بالميكرو أمبير ($stimulationCurrentUnit) التي استخدمتها في جلسة اليوم لإنهاء الجلسة.',
                style: TextStyle(color: Colors.white70, fontSize: 13),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _controller,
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
                  hintText: 'مثال: 1.5',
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
            child: const Text('إنهاء الجلسة'),
          ),
        ],
      ),
    );
  }
}
