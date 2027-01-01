import '../../../core/models/supervising_engineers.dart';
import '../../../core/attacks/severity_color.dart';
import '../../pnp/models/pnp_details.dart';
import 'seizure_type.dart';

/// Diagnosis types — matches DiagnosisType in cases/models.py
enum DiagnosisType {
  migraine('migraine', 'Migraine'),
  epilepsy('epilepsy', 'Epilepsy'),
  pnp('pnp', 'Peripheral Neuropathy (PNP)'),

  /// One this version does not know yet: the server sends such a case with
  /// "Please update the app" as its texts (cases/app_support.py)
  unsupported('', 'Update the app');

  const DiagnosisType(this.apiValue, this.label);
  final String apiValue;
  final String label;

  static DiagnosisType fromApiValue(String value) =>
      known.firstWhere((e) => e.apiValue == value, orElse: () => DiagnosisType.unsupported);

  static final List<DiagnosisType> known = [for (final d in values) if (d != unsupported) d];

  /// What this version can show, for the X-Axon-Diagnoses header
  static final String header = known.map((d) => d.apiValue).join(',');
}

/// Neuropathy type, matches NeuropathyType in cases/models.py.
enum NeuropathyType {
  diabetic('diabetic', 'Diabetic neuropathy'),
  uremic('uremic', 'Uremic neuropathy (due to kidney failure)'),
  cipn('cipn', 'Chemotherapy-induced peripheral neuropathy (CIPN)');

  const NeuropathyType(this.apiValue, this.label);
  final String apiValue;
  final String label;
}

/// Epilepsy sub-type — matches EpilepsyType in cases/models.py. Shown
/// only when the selected diagnosis is epilepsy.
enum EpilepsyType {
  focal('focal', 'Focal Epilepsy'),
  generalized('generalized', 'Generalized Epilepsy'),
  combined('combined', 'Combined Generalized and Focal Epilepsy'),
  unknown('unknown', 'Unknown Epilepsy');

  const EpilepsyType(this.apiValue, this.label);
  final String apiValue;
  final String label;
}

/// Migraine sub-type — matches MigraineType in cases/models.py. Shown
/// only when the selected diagnosis is migraine.
enum MigraineType {
  withoutAura('without_aura', 'Migraine without Aura'),
  withAura('with_aura', 'Migraine with Aura'),
  chronic('chronic', 'Chronic Migraine'),
  menstrual('menstrual', 'Menstrual Migraine'),
  vestibular('vestibular', 'Vestibular Migraine');

  const MigraineType(this.apiValue, this.label);
  final String apiValue;
  final String label;
}

/// Disease sub-type choices for the given diagnosis, as (apiValue, label)
/// pairs — matches DISEASE_TYPE_CHOICES_BY_DIAGNOSIS in cases/models.py.
List<(String, String)> diseaseTypeChoicesFor(DiagnosisType diagnosisType) {
  switch (diagnosisType) {
    case DiagnosisType.epilepsy:
      return EpilepsyType.values.map((e) => (e.apiValue, e.label)).toList();
    case DiagnosisType.migraine:
      return MigraineType.values.map((e) => (e.apiValue, e.label)).toList();
    case DiagnosisType.pnp:
      return NeuropathyType.values.map((e) => (e.apiValue, e.label)).toList();
    case DiagnosisType.unsupported:
      return const [];
  }
}

/// Human-readable label for a stored disease_type raw value, given the
/// case's diagnosis type (needed because the same raw value could mean
/// a different thing depending on diagnosis_type).
String diseaseTypeLabel(DiagnosisType diagnosisType, String? diseaseType) {
  if (diseaseType == null || diseaseType.isEmpty) return '—';
  final choices = diseaseTypeChoicesFor(diagnosisType);
  for (final c in choices) {
    if (c.$1 == diseaseType) return c.$2;
  }
  return diseaseType;
}

/// Patient gender — matches Gender in cases/models.py.
enum Gender {
  male('male', 'Male'),
  female('female', 'Female');

  const Gender(this.apiValue, this.label);
  final String apiValue;
  final String label;

  /// null for cases created before the field existed.
  static Gender? fromApiValue(String? value) =>
      Gender.values.where((e) => e.apiValue == value).firstOrNull;
}

/// Case status — matches CaseStatus in cases/models.py. A case is in
/// treatment from the moment it's created until the doctor closes it.
enum CaseStatus {
  inTreatment('in_treatment', 'In Treatment'),
  closed('closed', 'Closed');

  const CaseStatus(this.apiValue, this.label);
  final String apiValue;
  final String label;

  static CaseStatus fromApiValue(String value) =>
      CaseStatus.values.firstWhere((e) => e.apiValue == value, orElse: () => CaseStatus.inTreatment);
}

/// Case model — matches CaseSerializer in cases/serializers.py
class CaseModel {
  final int id;
  final int patientId;
  final String patientName;
  final int? doctorId;
  final String? doctorName;
  /// Supervising engineers of the clinic where the case's device is located;
  /// empty when the device has no clinic or the clinic has no engineer.
  final List<String> engineerNames;
  final String? deviceId;
  final String? deviceTypeName;
  final String? deviceSerialNumber;
  final String? clinicName;
  final Map<String, dynamic> deviceSetupParameters;

  /// Age (years) and gender at registration; null on older cases.
  final int? age;
  final Gender? gender;
  final DiagnosisType diagnosisType;
  final String? diseaseType;

  /// Epilepsy only (empty for migraine and when not known yet): each type with
  /// the color the doctor gave it, most severe color first.
  final Map<SeizureType, SeverityColor> seizureColors;

  /// What the patient reads next to the color of a type, where the doctor
  /// wrote something
  final Map<SeizureType, String> seizureDescriptions;
  final CaseStatus status;
  final int? monthlyEpisodeCount;
  final int? episodeDurationMinutes;
  final String symptoms;
  final String currentMedications;
  final int? totalSessionsPlanned;
  final int completedSessionsCount;
  final int? remainingSessionsCount;
  final String initialEvaluation;
  final String treatmentPlan;

  /// Peripheral neuropathy only
  final PnpDetails? pnp;
  final DateTime createdAt;
  final DateTime updatedAt;

  const CaseModel({
    required this.id,
    required this.patientId,
    required this.patientName,
    this.doctorId,
    this.doctorName,
    this.engineerNames = const [],
    this.deviceId,
    this.deviceTypeName,
    this.deviceSerialNumber,
    this.clinicName,
    required this.deviceSetupParameters,
    this.age,
    this.gender,
    required this.diagnosisType,
    this.diseaseType,
    this.seizureColors = const {},
    this.seizureDescriptions = const {},
    required this.status,
    this.monthlyEpisodeCount,
    this.episodeDurationMinutes,
    this.symptoms = '',
    this.currentMedications = '',
    this.totalSessionsPlanned,
    this.completedSessionsCount = 0,
    this.remainingSessionsCount,
    required this.initialEvaluation,
    required this.treatmentPlan,
    this.pnp,
    required this.createdAt,
    required this.updatedAt,
  });

  factory CaseModel.fromJson(Map<String, dynamic> json) {
    return CaseModel(
      id: json['id'] as int,
      patientId: json['patient'] as int,
      patientName: json['patient_name'] as String? ?? '',
      doctorId: json['doctor'] as int?,
      doctorName: json['doctor_name'] as String?,
      engineerNames: engineerNamesFromJson(json),
      deviceId: json['device'] as String?,
      deviceTypeName: json['device_type_name'] as String?,
      deviceSerialNumber: json['device_serial_number'] as String?,
      clinicName: json['clinic_name'] as String?,
      deviceSetupParameters:
          (json['device_setup_parameters'] as Map<String, dynamic>?) ?? const {},
      age: json['age'] as int?,
      gender: Gender.fromApiValue(json['gender'] as String?),
      diagnosisType: DiagnosisType.fromApiValue(json['diagnosis_type'] as String),
      diseaseType: (json['disease_type'] as String?)?.isNotEmpty == true
          ? json['disease_type'] as String?
          : null,
      seizureColors: seizureColorsFromJson(json['seizure_type_colors']),
      seizureDescriptions: seizureDescriptionsFromJson(json['seizure_type_colors']),
      status: CaseStatus.fromApiValue(json['status'] as String),
      monthlyEpisodeCount: json['monthly_episode_count'] as int?,
      episodeDurationMinutes: json['episode_duration_minutes'] as int?,
      symptoms: json['symptoms'] as String? ?? '',
      currentMedications: json['current_medications'] as String? ?? '',
      totalSessionsPlanned: json['total_sessions_planned'] as int?,
      completedSessionsCount: json['completed_sessions_count'] as int? ?? 0,
      remainingSessionsCount: json['remaining_sessions_count'] as int?,
      initialEvaluation: json['initial_evaluation'] as String? ?? '',
      treatmentPlan: json['treatment_plan'] as String? ?? '',
      pnp: json['pnp'] == null ? null : PnpDetails.fromJson(json['pnp'] as Map<String, dynamic>),
      // الخادم يرسل الأوقات مع الإزاحة؛ نحوّلها لتوقيت الجهاز قبل العرض
      createdAt: DateTime.parse(json['created_at'] as String).toLocal(),
      updatedAt: DateTime.parse(json['updated_at'] as String).toLocal(),
    );
  }
}

/// Payload for creating a new case — fields sent via POST /api/cases/
class NewCasePayload {
  final int patientId;
  final int doctorId;
  final String? deviceId;
  final Map<String, dynamic> deviceSetupParameters;
  final int age;
  final Gender gender;
  final DiagnosisType diagnosisType;
  final String? diseaseType;
  final Map<SeizureType, SeverityColor> seizureColors;
  final Map<SeizureType, String> seizureDescriptions;
  final int? monthlyEpisodeCount;
  final int? episodeDurationMinutes;
  final String symptoms;
  final String currentMedications;
  final int? totalSessionsPlanned;
  final String initialEvaluation;
  final String treatmentPlan;

  /// DiagnosisForm.toJson of a diagnosis with its own fields
  final Map<String, dynamic> diagnosisFields;

  const NewCasePayload({
    required this.patientId,
    required this.doctorId,
    this.deviceId,
    this.deviceSetupParameters = const {},
    required this.age,
    required this.gender,
    required this.diagnosisType,
    this.diseaseType,
    this.seizureColors = const {},
    this.seizureDescriptions = const {},
    this.monthlyEpisodeCount,
    this.episodeDurationMinutes,
    this.symptoms = '',
    this.currentMedications = '',
    this.totalSessionsPlanned,
    this.initialEvaluation = '',
    this.treatmentPlan = '',
    this.diagnosisFields = const {},
  });

  Map<String, dynamic> toJson() => {
        'patient': patientId,
        'doctor': doctorId,
        if (deviceId != null) 'device': deviceId,
        'device_setup_parameters': deviceSetupParameters,
        'age': age,
        'gender': gender.apiValue,
        'diagnosis_type': diagnosisType.apiValue,
        if (diseaseType != null) 'disease_type': diseaseType,
        // Epilepsy only (the server rejects seizure types for migraine)
        if (diagnosisType == DiagnosisType.epilepsy)
          'seizure_type_colors': seizureColorsToJson(seizureColors, seizureDescriptions),
        if (monthlyEpisodeCount != null) 'monthly_episode_count': monthlyEpisodeCount,
        if (episodeDurationMinutes != null) 'episode_duration_minutes': episodeDurationMinutes,
        'symptoms': symptoms,
        'current_medications': currentMedications,
        if (totalSessionsPlanned != null) 'total_sessions_planned': totalSessionsPlanned,
        'initial_evaluation': initialEvaluation,
        'treatment_plan': treatmentPlan,
        ...diagnosisFields,
      };
}

/// Payload for updating an existing case's status, treatment plan, and
/// initial evaluation — sent via PATCH /api/cases/{id}/.
class CaseUpdatePayload {
  final CaseStatus status;
  final String treatmentPlan;
  final String initialEvaluation;
  final int? totalSessionsPlanned;

  /// null = not sent (still not recorded on an older case)
  final int? age;
  final Gender? gender;

  /// Before treatment. null = not sent (unchanged); (null,) = emptied
  final (int?,)? monthlyEpisodeCount;

  /// null = not sent (the case isn't epilepsy)
  final Map<SeizureType, SeverityColor>? seizureColors;

  /// Only the changed ones (changedDescriptions)
  final Map<SeizureType, String> seizureDescriptions;

  /// DiagnosisForm.toJson of a diagnosis with its own fields
  final Map<String, dynamic> diagnosisFields;

  const CaseUpdatePayload({
    required this.status,
    required this.treatmentPlan,
    required this.initialEvaluation,
    this.totalSessionsPlanned,
    this.age,
    this.gender,
    this.monthlyEpisodeCount,
    this.seizureColors,
    this.seizureDescriptions = const {},
    this.diagnosisFields = const {},
  });

  Map<String, dynamic> toJson() => {
        'status': status.apiValue,
        'treatment_plan': treatmentPlan,
        'initial_evaluation': initialEvaluation,
        if (totalSessionsPlanned != null) 'total_sessions_planned': totalSessionsPlanned,
        if (age != null) 'age': age,
        if (gender != null) 'gender': gender!.apiValue,
        if (monthlyEpisodeCount != null) 'monthly_episode_count': monthlyEpisodeCount!.$1,
        if (seizureColors != null)
          'seizure_type_colors': seizureColorsToJson(seizureColors!, seizureDescriptions),
        ...diagnosisFields,
      };
}