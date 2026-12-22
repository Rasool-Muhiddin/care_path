import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/glass_container.dart';

/// The patient's answer to "was this attack like your usual ones?".
/// [note]: why it was milder ('' = skipped, always '' when not milder).
class MilderAnswer {
  const MilderAnswer({required this.isMilder, this.note = ''});
  final bool isMilder;
  final String note;
}

/// Longest note the server accepts (MILDER_NOTE_MAX_LENGTH in cases/models.py)
const int milderNoteMaxLength = 1000;

/// Asks whether the attack was milder than the usual ones and, if it was,
/// for an optional description. Both dialogs close only with their buttons
/// (not by tapping outside or going back), so an answer always comes back;
/// null only if the screen itself is removed (e.g. signed out).
///
/// Nothing is saved here: the caller sends the attack once, with the answer.
Future<MilderAnswer?> askIfMilderAttack(BuildContext context) async {
  final isMilder = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (_) => const PopScope(canPop: false, child: _MilderQuestion()),
  );
  if (isMilder == null) return null;
  if (!isMilder) return const MilderAnswer(isMilder: false);
  if (!context.mounted) return null;
  final note = await showDialog<String>(
    context: context,
    barrierDismissible: false,
    builder: (_) => const PopScope(canPop: false, child: _MilderNote()),
  );
  return note == null ? null : MilderAnswer(isMilder: true, note: note);
}

class _MilderQuestion extends StatelessWidget {
  const _MilderQuestion();

  @override
  Widget build(BuildContext context) {
    final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(14));
    const padding = EdgeInsets.symmetric(horizontal: 14, vertical: 14);
    return GlassDialog(
      title: 'هل شدة هذه النوبة مثل نوباتك المعتادة؟',
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            OutlinedButton(
              style: OutlinedButton.styleFrom(
                foregroundColor: Colors.white70,
                side: BorderSide(color: Colors.white.withValues(alpha: 0.4)),
                padding: padding,
                shape: shape,
              ),
              onPressed: () => Navigator.of(context).pop(false),
              // Styled here, not in styleFrom: a textStyle there drops the app font
              child: const Text(
                'نعم، نفس النوبات المعتادة',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w400),
              ),
            ),
            const SizedBox(height: 12),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: AppAccent.patient,
                foregroundColor: AppGlassColors.baseDark,
                padding: padding,
                shape: shape,
              ),
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text(
                'لا، هذه النوبة أخف',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
              ),
            ),
          ],
        ),
      ),
      actions: const [],
    );
  }
}

class _MilderNote extends StatefulWidget {
  const _MilderNote();

  @override
  State<_MilderNote> createState() => _MilderNoteState();
}

class _MilderNoteState extends State<_MilderNote> {
  final _note = TextEditingController();

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return GlassDialog(
      title: 'لماذا كانت هذه النوبة أخف؟',
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'صف كيف كانت هذه النوبة أخف من النوبات السابقة (اختياري).',
              style: TextStyle(color: Colors.white),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _note,
              minLines: 3,
              maxLines: 6,
              maxLength: milderNoteMaxLength,
              textCapitalization: TextCapitalization.sentences,
              style: const TextStyle(color: Colors.white),
              cursorColor: Colors.white,
              decoration: glassInputDecoration('ملاحظتك').copyWith(
                alignLabelWithHint: true,
                counterStyle: const TextStyle(color: Colors.white54, fontSize: 11),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(''),
          style: TextButton.styleFrom(foregroundColor: Colors.white70),
          child: const Text('تخطي'),
        ),
        const SizedBox(width: 8),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: AppAccent.patient,
            foregroundColor: AppGlassColors.baseDark,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
          onPressed: () => Navigator.of(context).pop(_note.text.trim()),
          child: const Text('حفظ'),
        ),
      ],
    );
  }
}
