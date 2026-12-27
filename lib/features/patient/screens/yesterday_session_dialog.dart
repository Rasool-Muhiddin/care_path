import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/glass_container.dart';

/// Asks about yesterday's unrecorded session. True = record it, false = there
/// was none, null = closed with the back button (asked again on the next open).
Future<bool?> showYesterdaySessionDialog(BuildContext context) {
  final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(14));
  const padding = EdgeInsets.symmetric(horizontal: 14, vertical: 14);
  return showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (dialogContext) => GlassDialog(
      title: 'لم تقم بتسجيل جلسة يوم أمس',
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'هل قمت بجلسة يوم أمس ولم تسجلها؟',
              style: TextStyle(color: Colors.white, fontSize: 15),
            ),
            const SizedBox(height: 18),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: AppAccent.patient,
                foregroundColor: AppGlassColors.baseDark,
                padding: padding,
                shape: shape,
              ),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              // Styled here, not in styleFrom: a textStyle there drops the app font
              child: const Text(
                'نعم، سجّلها بتاريخ أمس',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
              ),
            ),
            const SizedBox(height: 12),
            OutlinedButton(
              style: OutlinedButton.styleFrom(
                foregroundColor: Colors.white,
                side: BorderSide(color: Colors.white.withValues(alpha: 0.4)),
                padding: padding,
                shape: shape,
              ),
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text(
                'لا، لم أقم بجلسة أمس',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 15),
              ),
            ),
          ],
        ),
      ),
      actions: const [],
    ),
  );
}
