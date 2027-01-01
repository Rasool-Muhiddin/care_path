import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../patient/patient_providers.dart';
import '../patient/screens/patient_home_screen.dart';
import 'diagnosis_module.dart';

/// The home screen for the patient's diagnosis. Until the case is known, and
/// without one, the screen of epilepsy and migraine (its loading state).
class PatientHomeGate extends ConsumerWidget {
  const PatientHomeGate({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final diagnosis = ref.watch(myCaseProvider.select((c) => c.valueOrNull?.diagnosisType));
    return moduleOf(diagnosis)?.patientHome() ?? const PatientHomeScreen();
  }
}
