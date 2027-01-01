import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../diagnoses/diagnosis_module.dart';
import '../doctor/models/case_model.dart';
import '../patient/models/session_model.dart';
import 'screens/pnp_patient_home_screen.dart';
import 'screens/pnp_staff_details.dart';
import 'widgets/pnp_form.dart';

/// Peripheral neuropathy treated with a HiToP device (the app's side of pnp/).
class PnpModule extends DiagnosisModule {
  const PnpModule();

  @override
  Widget patientHome() => const PnpPatientHomeScreen();

  @override
  Widget staffDetails(
    CaseModel caseModel, {
    required ProviderListenable<AsyncValue<List<SessionModel>>> sessions,
    ValueChanged<CaseModel>? onChanged,
  }) =>
      PnpStaffDetails(caseModel: caseModel, sessionsProvider: sessions, onChanged: onChanged);

  @override
  DiagnosisForm newForm([CaseModel? stored]) => PnpForm(stored);
}
