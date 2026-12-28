import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/app_widgets.dart';
import '../../../core/widgets/auto_direction.dart';
import '../../../core/widgets/glass_container.dart';
import '../../../core/widgets/ltr_scope.dart';
import '../../../core/widgets/skeleton.dart';
import '../../chat/data/engineer_conversation_model.dart';
import '../../chat/logic/engineer_inbox_notifier.dart';

/// "New message": the patients this engineer can write to, searchable by
/// name, clinic or device. Pops the chosen [LinkedPatientModel].
class NewMessageScreen extends ConsumerStatefulWidget {
  const NewMessageScreen({super.key});

  @override
  ConsumerState<NewMessageScreen> createState() => _NewMessageScreenState();
}

class _NewMessageScreenState extends ConsumerState<NewMessageScreen> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    return LtrScope(
      child: Scaffold(
        extendBodyBehindAppBar: true,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          elevation: 0,
          foregroundColor: Colors.white,
          title: const Text('New message', style: TextStyle(color: Colors.white)),
        ),
        body: AppGradientBackground(
          child: SafeArea(
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                  child: TextField(
                    onChanged: (text) => setState(() => _query = text.trim()),
                    textInputAction: TextInputAction.search,
                    style: const TextStyle(color: Colors.white),
                    cursorColor: Colors.white,
                    decoration: glassInputDecoration('Search patients')
                        .copyWith(prefixIcon: const Icon(Icons.search, color: Colors.white70)),
                  ),
                ),
                Expanded(
                  child: ref.watch(linkedPatientsProvider).when(
                        loading: () => const SkeletonPage.list(
                          header: false,
                          separate: true,
                          padding: EdgeInsets.symmetric(horizontal: 16),
                        ),
                        error: (e, _) => ErrorView(
                          message: 'Failed to load patients: $e',
                          onRetry: () => ref.invalidate(linkedPatientsProvider),
                        ),
                        data: _list,
                      ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _list(List<LinkedPatientModel> patients) {
    if (patients.isEmpty) {
      return const EmptyView(
        icon: Icons.people_outline,
        color: AppAccent.clinic,
        message: 'No active patients in your clinics',
      );
    }
    final found = patients.where((p) => p.matches(_query)).toList();
    if (found.isEmpty) {
      return const EmptyView(icon: Icons.search_off, color: AppAccent.caseC, message: 'No patient found');
    }
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      itemCount: found.length,
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (_, i) => _PatientTile(patient: found[i]),
    );
  }
}

class _PatientTile extends StatelessWidget {
  const _PatientTile({required this.patient});
  final LinkedPatientModel patient;

  @override
  Widget build(BuildContext context) {
    final p = patient;
    final device = [p.deviceTypeName, p.deviceSerial].nonNulls.join(' • ');
    return GlassContainer(
      child: ListTile(
        leading: const IconBadge(icon: Icons.person_outline, color: AppAccent.patient),
        title: Text(
          p.patientName,
          textDirection: directionOf(p.patientName),
          textAlign: TextAlign.left,
          style: AppText.tileTitle,
        ),
        subtitle: Text(
          '${p.clinicName ?? 'No clinic'}\n${device.isEmpty ? 'No device' : device}',
          style: AppText.tileSubtitle,
        ),
        onTap: () => Navigator.of(context).pop(p),
      ),
    );
  }
}
