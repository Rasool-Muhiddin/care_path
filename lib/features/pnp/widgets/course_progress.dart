import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';

/// Completed sessions of a course as a bar with [title] above it.
class CourseProgress extends StatelessWidget {
  const CourseProgress({super.key, required this.title, required this.completed, required this.planned});

  final String title;
  final int completed;
  final int planned;

  static double share(int completed, int planned) => planned <= 0 ? 0 : (completed / planned).clamp(0, 1).toDouble();
  static int percent(int completed, int planned) => (100 * share(completed, planned)).round();

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: Text(title,
                    style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w700)),
              ),
              const SizedBox(width: 10),
              Text('${percent(completed, planned)}%',
                  style: const TextStyle(color: AppAccent.patient, fontSize: 16, fontWeight: FontWeight.w700)),
            ],
          ),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
              value: share(completed, planned),
              minHeight: 12,
              color: AppAccent.patient,
              backgroundColor: Colors.white.withValues(alpha: 0.16),
            ),
          ),
        ],
      );
}
