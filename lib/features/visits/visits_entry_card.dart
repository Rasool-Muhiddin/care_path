import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../core/widgets/app_widgets.dart';
import '../../core/widgets/glass_container.dart';
import '../../core/widgets/skeleton.dart';
import '../doctor/models/case_model.dart';
import 'case_visit_model.dart';
import 'visit_repository.dart';
import 'visits_screen.dart';

/// "Visits" at the top of the case screen: how many visits the case has and
/// the date of the latest one. Opens [VisitsScreen].
class VisitsEntryCard extends ConsumerWidget {
  const VisitsEntryCard({super.key, required this.caseModel, required this.canCreate});

  final CaseModel caseModel;

  /// True for the case's doctor; engineers only read
  final bool canCreate;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final summary = ref.watch(caseVisitsProvider(latestVisitQuery(caseModel.id))).when(
          loading: () => null,
          error: (_, __) => 'Could not load the visits',
          data: (page) => page.visits.isEmpty
              ? 'No visits recorded yet'
              : '${page.total} ${page.total == 1 ? 'visit' : 'visits'} • '
                  'Latest: ${formatVisitDate(page.visits.first.visitDate)}',
        );
    return GlassContainer(
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => VisitsScreen(caseModel: caseModel, canCreate: canCreate)),
        ),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              const IconBadge(icon: Icons.medical_information_outlined, color: AppAccent.doctor),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Visits', style: AppText.sectionTitle),
                    const SizedBox(height: 2),
                    if (summary == null)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 4),
                        child: Skeleton(child: Bone(width: 170, height: 10)),
                      )
                    else
                      Text(summary, style: AppText.sectionSubtitle),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              const Icon(Icons.chevron_right, color: Colors.white70),
            ],
          ),
        ),
      ),
    );
  }
}
