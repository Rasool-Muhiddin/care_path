import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/glass_container.dart';
import '../models/pnp_details.dart';
import '../pnp_repository.dart';
import '../widgets/severity_slider.dart';

/// A question with two answers; null = closed without one.
Future<bool?> askPatient(
  BuildContext context, {
  required String title,
  required String text,
  required String yes,
  required String no,
}) =>
    showDialog<bool>(
      context: context,
      builder: (context) => GlassDialog(
        title: title,
        content: SingleChildScrollView(child: Text(text, style: const TextStyle(color: Colors.white, fontSize: 15))),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            style: TextButton.styleFrom(foregroundColor: Colors.white70),
            child: Text(no),
          ),
          const SizedBox(width: 8),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            style: TextButton.styleFrom(foregroundColor: AppAccent.caseC),
            child: Text(yes),
          ),
        ],
      ),
    );

/// The duration of yesterday's session (no timer ran); null = cancelled.
Future<int?> askYesterdayMinutes(BuildContext context, int planned) =>
    showDialog<int>(context: context, builder: (_) => _MinutesDialog(planned));

class _MinutesDialog extends StatefulWidget {
  const _MinutesDialog(this.planned);
  final int planned;

  @override
  State<_MinutesDialog> createState() => _MinutesDialogState();
}

class _MinutesDialogState extends State<_MinutesDialog> {
  late final _controller = TextEditingController(text: '${widget.planned}');
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final minutes = int.tryParse(_controller.text);
    if (minutes == null || minutes < 1 || minutes > maxSessionMinutes) {
      setState(() => _error = 'أدخل مدة من 1 إلى $maxSessionMinutes دقيقة');
      return;
    }
    Navigator.of(context).pop(minutes);
  }

  @override
  Widget build(BuildContext context) => GlassDialog(
        title: 'تسجيل جلسة يوم أمس',
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('كم دقيقة استمرت الجلسة؟', style: TextStyle(color: Colors.white, fontSize: 15)),
              const SizedBox(height: 12),
              TextField(
                controller: _controller,
                keyboardType: TextInputType.number,
                inputFormatters: [_ArabicDigits(), FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(2)],
                style: const TextStyle(color: Colors.white, fontSize: 18),
                cursorColor: Colors.white,
                decoration: glassInputDecoration('').copyWith(
                  floatingLabelBehavior: FloatingLabelBehavior.always,
                  suffixText: 'دقيقة',
                  suffixStyle: const TextStyle(color: Colors.white70),
                  errorText: _error,
                  errorMaxLines: 3,
                  errorStyle: AppText.error,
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
          TextButton(
            onPressed: _submit,
            style: TextButton.styleFrom(foregroundColor: AppAccent.patient),
            child: const Text('حفظ الجلسة'),
          ),
        ],
      );
}

/// ٣٠ from an Arabic keyboard as 30
class _ArabicDigits extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) => newValue.copyWith(
        text: newValue.text.replaceAllMapped(RegExp('[٠-٩]'), (m) => '${m[0]!.codeUnitAt(0) - 0x0660}'),
      );
}

/// The symptom check-in after a session: one slider for each symptom the
/// doctor selected, starting at its latest rating. True = saved.
Future<bool?> showSymptomCheckIn(
  BuildContext context, {
  required SymptomHistory history,
  required int sessionId,
}) =>
    showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _CheckInDialog(history: history, sessionId: sessionId),
    );

class _CheckInDialog extends ConsumerStatefulWidget {
  const _CheckInDialog({required this.history, required this.sessionId});
  final SymptomHistory history;
  final int sessionId;

  @override
  ConsumerState<_CheckInDialog> createState() => _CheckInDialogState();
}

class _CheckInDialogState extends ConsumerState<_CheckInDialog> {
  late final Map<PnpSymptom, int> _ratings = {
    for (final MapEntry(key: s, :value) in widget.history.details.symptoms.entries) s: widget.history.latest(s) ?? value,
  };
  bool _saving = false;
  String? _error;

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref.read(pnpRepositoryProvider).saveCheckIn(widget.sessionId, _ratings);
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = '$e';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final details = widget.history.details;
    return GlassDialog(
      title: 'كيف أعراضك الآن؟',
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'حرّك المؤشر لكل عرض: 1 = خفيف جداً، 10 = الأشد. المؤشر الآن على آخر تقييم لك.',
              style: TextStyle(color: Colors.white70, fontSize: 13),
            ),
            for (final MapEntry(key: s, :value) in _ratings.entries) ...[
              const SizedBox(height: 14),
              Text(details.symptomQuestionAr(s),
                  style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w600)),
              SeveritySlider(
                label: details.symptomQuestionAr(s),
                value: value,
                onChanged: _saving ? null : (v) => setState(() => _ratings[s] = v),
              ),
            ],
            if (_error != null) Text(_error!, style: AppText.error),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(false),
          style: TextButton.styleFrom(foregroundColor: Colors.white70),
          child: const Text('تخطّي'),
        ),
        const SizedBox(width: 8),
        FilledButton(
          onPressed: _saving ? null : _save,
          style: FilledButton.styleFrom(
            backgroundColor: AppAccent.patient,
            foregroundColor: AppGlassColors.baseDark,
            disabledBackgroundColor: Colors.white24,
          ),
          child: const Text('حفظ التقييم'),
        ),
      ],
    );
  }
}
