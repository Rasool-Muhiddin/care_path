import 'package:axon/core/time/baghdad_time.dart';
import 'package:axon/features/doctor/models/case_model.dart';
import 'package:axon/features/patient/models/session_model.dart';
import 'package:axon/features/pnp/models/pnp_details.dart';
import 'package:axon/features/pnp/pnp_repository.dart';

final _today = baghdadToday();

/// Case 7 as the server sends it: diabetic neuropathy, [planned] sessions.
Map<String, dynamic> pnpCaseJson({
  int planned = 10,
  String type = 'diabetic',
  String status = 'in_treatment',
  int registeredDaysAgo = 20,
  Map<String, dynamic> pnp = const {},
}) =>
    {
      'id': 7,
      'patient': 1,
      'patient_name': 'Abdulrahman Mohammed Al-Husseini',
      'doctor': 2,
      'doctor_name': 'Dr. Zainab Abdulkareem',
      'device': 'dev-1',
      'device_type_name': 'HiToP PNP',
      'device_serial_number': 'HT-2027-000001',
      'clinic_name': 'Al-Kindy Teaching Hospital Neurology Clinic',
      'age': 58,
      'gender': 'male',
      'diagnosis_type': 'pnp',
      'disease_type': type,
      'status': status,
      'total_sessions_planned': planned,
      'initial_evaluation': 'Reduced vibration sense in both feet',
      'treatment_plan': 'Three sessions a week',
      'created_at': _today.subtract(Duration(days: registeredDaysAgo)).toIso8601String(),
      'updated_at': _today.toIso8601String(),
      'pnp': {
        'affected_sites': ['toes_feet', 'other'],
        'affected_sites_other': 'Lower back',
        'symptoms': {'burning': 7, 'reduced_sensation': 6, 'pain': 8, 'other': 4},
        'symptoms_other': 'برودة مستمرة في القدمين',
        'session_duration_minutes': 30,
        'sessions_per_week': 3,
        'start_date': '2027-01-02',
        'expected_end_date': '2027-01-23',
        'actual_end_date': null,
        'diabetes_type': 'type_2',
        'diabetes_duration_years': 12,
        'hba1c': '8.4',
        'weight_kg': '86.0',
        'height_cm': '172.0',
        'bmi': '29.1',
        'medications': ['pregabalin', 'biotin'],
        'medications_other': '',
        'on_dialysis': null,
        'chemotherapy_agent': '',
        ...pnp,
      },
    };

CaseModel pnpCase({int planned = 10, String type = 'diabetic', String status = 'in_treatment', int registeredDaysAgo = 20}) =>
    CaseModel.fromJson(
        pnpCaseJson(planned: planned, type: type, status: status, registeredDaysAgo: registeredDaysAgo));

SessionModel pnpSession(int daysAgo, {int minutes = 30, int? recordedDaysAgo}) => SessionModel(
      id: 100 + daysAgo,
      caseId: 7,
      performedByName: '',
      sessionDate: _today.subtract(Duration(days: daysAgo)).add(const Duration(hours: 9)),
      durationMinutes: minutes,
      deviceParameters: const {},
      doctorNotes: '',
      createdAt: _today.subtract(Duration(days: recordedDaysAgo ?? daysAgo)).add(const Duration(hours: 9)),
    );

final pnpSessions = [pnpSession(9), pnpSession(7, minutes: 27), pnpSession(4)];

/// After the first and the last session; the second check-in was skipped
final pnpCheckIns = [
  const SymptomCheckIn(
    sessionId: 109,
    ratings: {PnpSymptom.burning: 6, PnpSymptom.reducedSensation: 6, PnpSymptom.pain: 7, PnpSymptom.other: 5},
  ),
  const SymptomCheckIn(sessionId: 104, ratings: {PnpSymptom.burning: 7, PnpSymptom.pain: 3, PnpSymptom.other: 5}),
];

class FakeTimerStore implements SessionTimerStore {
  FakeTimerStore([this.startedAt]);
  DateTime? startedAt;

  @override
  Future<DateTime?> read(int caseId) async => startedAt;

  @override
  Future<void> write(int caseId, DateTime? value) async => startedAt = value;
}
