import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../doctor/models/case_model.dart';
import '../patient/models/session_model.dart';
import '../pnp/pnp_module.dart';

/// Everything the shared screens need from a diagnosis with its own fields and
/// screens (the app's side of cases/diagnoses.py). To add one: a folder in
/// features/, its subclass of this, and a line in [moduleOf]. Epilepsy and
/// migraine have no module; they are what the shared screens show without one.
abstract class DiagnosisModule {
  const DiagnosisModule();

  /// The patient's home screen (Arabic)
  Widget patientHome();

  /// The case of the doctor and the engineer below its name and visits.
  /// [onChanged]: the doctor's, with the saved case; null = read-only.
  Widget staffDetails(
    CaseModel caseModel, {
    required ProviderListenable<AsyncValue<List<SessionModel>>> sessions,
    ValueChanged<CaseModel>? onChanged,
  });

  /// The fields of New Case ([stored] null) and Edit Case
  DiagnosisForm newForm([CaseModel? stored]);
}

/// The fields of one diagnosis while the doctor fills them in. Notifies on
/// every change; the screen that created it disposes it.
abstract class DiagnosisForm extends ChangeNotifier {
  Widget build(BuildContext context, {required bool enabled});

  /// What is missing or wrong, or null; from then on also next to each field.
  String? validate();

  /// The keys to add to the case sent to the server
  Map<String, dynamic> toJson();
}

DiagnosisModule? moduleOf(DiagnosisType? diagnosis) => switch (diagnosis) {
      DiagnosisType.pnp => const PnpModule(),
      _ => null,
    };
