import '../../../core/time/baghdad_time.dart';
import '../../patient/models/session_model.dart';

// The lists and limits of pnp/rules.py (pnp.tests compares them). The codes are
// stored on the server, so never rename one.

enum AffectedSite {
  toesFeet('toes_feet', 'Toes and feet'),
  legs('legs', 'Legs'),
  fingersHands('fingers_hands', 'Fingers and hands'),
  other('other', 'Others');

  const AffectedSite(this.apiValue, this.label);
  final String apiValue;
  final String label;
}

enum PnpSymptom {
  burning('burning', 'Burning', 'حرقان', 'شدة الحرقان الآن'),
  tingling('tingling', 'Tingling', 'تنميل', 'شدة التنميل الآن'),
  numbness('numbness', 'Numbness', 'خدر', 'شدة الخدر الآن'),
  reducedSensation('reduced_sensation', 'Reduced sensation to heat and cold', 'ضعف الإحساس بالحرارة والبرودة',
      'شدة ضعف الإحساس بالحرارة والبرودة الآن'),
  pain('pain', 'Pain', 'ألم', 'شدة الألم الآن'),
  muscleWeakness('muscle_weakness', 'Muscle weakness', 'ضعف العضلات', 'شدة ضعف العضلات الآن'),
  poorBalance('poor_balance', 'Poor balance', 'ضعف التوازن', 'شدة ضعف التوازن الآن'),
  ulcers('ulcers', 'Ulcers', 'تقرحات', 'شدة التقرحات الآن'),
  other('other', 'Others', 'أعراض أخرى', 'شدة الأعراض الأخرى الآن');

  const PnpSymptom(this.apiValue, this.label, this.labelAr, this.questionAr);
  final String apiValue;
  final String label;
  final String labelAr;

  /// Above its slider in the check-in after a session
  final String questionAr;
}

enum DiabetesType {
  type1('type_1', 'Type 1'),
  type2('type_2', 'Type 2'),
  notDiabetic('not_diabetic', 'Not diabetic');

  const DiabetesType(this.apiValue, this.label);
  final String apiValue;
  final String label;
}

enum NeuropathyMedication {
  duloxetine('duloxetine', 'Duloxetine'),
  pregabalin('pregabalin', 'Pregabalin'),
  gabapentin('gabapentin', 'Gabapentin'),
  biotin('biotin', 'Biotin (Vitamin B7)'),
  lacosamide('lacosamide', 'Lacosamide'),
  naftidrofuryl('naftidrofuryl', 'Naftidrofuryl'),
  other('other', 'Other');

  const NeuropathyMedication(this.apiValue, this.label);
  final String apiValue;
  final String label;
}

const maxSeverity = 10;
const maxSessionMinutes = 60;
const defaultSessionMinutes = 30;
const maxSessionsPlanned = 100;
const maxSessionsPerWeek = 7;
const diabetesYearsLimits = (0, 100);
const hba1cLimits = (3, 20);
const weightKgLimits = (20, 400);
const heightCmLimits = (50, 250);

String _two(int n) => n.toString().padLeft(2, '0');

/// "2027-01-02": the days of a course are dates without a time
String apiDay(DateTime day) => '${day.year}-${_two(day.month)}-${_two(day.day)}';
String dayLabel(DateTime? day) => day == null ? '—' : '${day.year}/${_two(day.month)}/${_two(day.day)}';

DateTime? _day(Object? json) => json == null ? null : DateTime.parse('${json}T00:00:00Z');

/// DRF sends decimals as text ("8.4"). Whole numbers without ".0".
double? _decimal(Object? json) => json == null ? null : double.tryParse('$json');
String numberLabel(double value) => value == value.roundToDouble() ? '${value.round()}' : '$value';

/// The day of the last session when they are spread evenly over the week, as
/// expected_end in pnp/rules.py (shown in the form before saving).
DateTime expectedEnd(DateTime start, int total, int perWeek) =>
    DateTime.utc(start.year, start.month, start.day + (total - 1) * 7 ~/ perWeek);

double bodyMassIndex(double weightKg, double heightCm) => weightKg / (heightCm * heightCm / 10000);

Map<PnpSymptom, int> severitiesFromJson(Object? json) {
  final map = json is Map ? json : const {};
  return {
    for (final s in PnpSymptom.values)
      if (map[s.apiValue] is int) s: map[s.apiValue] as int,
  };
}

Map<String, int> severitiesToJson(Map<PnpSymptom, int> severities) =>
    {for (final MapEntry(key: s, :value) in severities.entries) s.apiValue: value};

/// The "pnp" object of a case (PnpDetailsSerializer in pnp/serializers.py).
class PnpDetails {
  const PnpDetails({
    required this.affectedSites,
    this.affectedSitesOther = '',
    required this.symptoms,
    this.symptomsOther = '',
    this.sessionMinutes = defaultSessionMinutes,
    required this.sessionsPerWeek,
    required this.startDate,
    this.expectedEndDate,
    this.actualEndDate,
    this.diabetesType,
    this.diabetesYears,
    this.hba1c,
    this.weightKg,
    this.heightCm,
    this.bmi,
    this.medications = const {},
    this.medicationsOther = '',
    this.onDialysis,
    this.chemotherapyAgent = '',
  });

  final Set<AffectedSite> affectedSites;
  final String affectedSitesOther;

  /// Severity (1-10) before treatment
  final Map<PnpSymptom, int> symptoms;
  final String symptomsOther;
  final int sessionMinutes;
  final int sessionsPerWeek;
  final DateTime startDate;
  final DateTime? expectedEndDate;

  /// The day of the last planned session, once all of them are done
  final DateTime? actualEndDate;
  final DiabetesType? diabetesType;
  final int? diabetesYears;
  final double? hba1c;
  final double? weightKg;
  final double? heightCm;
  final double? bmi;
  final Set<NeuropathyMedication> medications;
  final String medicationsOther;
  final bool? onDialysis;
  final String chemotherapyAgent;

  factory PnpDetails.fromJson(Map<String, dynamic> json) {
    final sites = json['affected_sites'] as List? ?? const [];
    final medications = json['medications'] as List? ?? const [];
    return PnpDetails(
      affectedSites: {...AffectedSite.values.where((s) => sites.contains(s.apiValue))},
      affectedSitesOther: json['affected_sites_other'] as String? ?? '',
      symptoms: severitiesFromJson(json['symptoms']),
      symptomsOther: json['symptoms_other'] as String? ?? '',
      sessionMinutes: json['session_duration_minutes'] as int? ?? defaultSessionMinutes,
      sessionsPerWeek: json['sessions_per_week'] as int,
      startDate: _day(json['start_date'])!,
      expectedEndDate: _day(json['expected_end_date']),
      actualEndDate: _day(json['actual_end_date']),
      diabetesType: DiabetesType.values.where((t) => t.apiValue == json['diabetes_type']).firstOrNull,
      diabetesYears: json['diabetes_duration_years'] as int?,
      hba1c: _decimal(json['hba1c']),
      weightKg: _decimal(json['weight_kg']),
      heightCm: _decimal(json['height_cm']),
      bmi: _decimal(json['bmi']),
      medications: {...NeuropathyMedication.values.where((m) => medications.contains(m.apiValue))},
      medicationsOther: json['medications_other'] as String? ?? '',
      onDialysis: json['on_dialysis'] as bool?,
      chemotherapyAgent: json['chemotherapy_agent'] as String? ?? '',
    );
  }

  Map<String, dynamic> toJson() => {
        'affected_sites': [for (final s in affectedSites) s.apiValue],
        'affected_sites_other': affectedSitesOther,
        'symptoms': severitiesToJson(symptoms),
        'symptoms_other': symptomsOther,
        'session_duration_minutes': sessionMinutes,
        'sessions_per_week': sessionsPerWeek,
        'start_date': apiDay(startDate),
        'diabetes_type': diabetesType?.apiValue ?? '',
        'diabetes_duration_years': diabetesYears,
        'hba1c': hba1c == null ? null : numberLabel(hba1c!),
        'weight_kg': weightKg == null ? null : numberLabel(weightKg!),
        'height_cm': heightCm == null ? null : numberLabel(heightCm!),
        'medications': [for (final m in medications) m.apiValue],
        'medications_other': medicationsOther,
        'on_dialysis': onDialysis,
        'chemotherapy_agent': chemotherapyAgent,
      };

  /// "Others" is shown as what the doctor wrote
  String symptomLabel(PnpSymptom s, {bool arabic = false}) => s == PnpSymptom.other && symptomsOther.isNotEmpty
      ? symptomsOther
      : arabic
          ? s.labelAr
          : s.label;

  String symptomQuestionAr(PnpSymptom s) =>
      s == PnpSymptom.other && symptomsOther.isNotEmpty ? 'شدة «$symptomsOther» الآن' : s.questionAr;

  String get sitesLabel => [
        for (final s in affectedSites) s == AffectedSite.other && affectedSitesOther.isNotEmpty ? affectedSitesOther : s.label,
      ].join(', ');

  String get medicationsLabel => [
        for (final m in medications)
          m == NeuropathyMedication.other && medicationsOther.isNotEmpty ? medicationsOther : m.label,
      ].join(', ');
}

/// The patient's ratings after one session (SymptomCheckInSerializer).
class SymptomCheckIn {
  const SymptomCheckIn({required this.sessionId, required this.ratings});
  final int sessionId;
  final Map<PnpSymptom, int> ratings;

  factory SymptomCheckIn.fromJson(Map<String, dynamic> json) =>
      SymptomCheckIn(sessionId: json['session'] as int, ratings: severitiesFromJson(json['ratings']));
}

/// One session of a course with its number (1 = the first) and ratings
/// (empty = the patient skipped the check-in).
typedef CoursePoint = ({int number, SessionModel session, Map<PnpSymptom, int> ratings});

/// Before treatment and after every session: for the chart, the tables and
/// the patient's "my progress".
class SymptomHistory {
  SymptomHistory(this.details, List<SessionModel> sessions, List<SymptomCheckIn> checkIns)
      : points = _points(sessions, checkIns);

  final PnpDetails details;

  /// Oldest first
  final List<CoursePoint> points;

  static List<CoursePoint> _points(List<SessionModel> sessions, List<SymptomCheckIn> checkIns) {
    final ratings = {for (final c in checkIns) c.sessionId: c.ratings};
    final sorted = [...sessions]..sort((a, b) => a.sessionDate.compareTo(b.sessionDate));
    return [
      for (final (i, s) in sorted.indexed) (number: i + 1, session: s, ratings: ratings[s.id] ?? const {}),
    ];
  }

  /// Those of the doctor, and any rated earlier that the doctor removed since
  List<PnpSymptom> get symptoms => [
        for (final s in PnpSymptom.values)
          if (details.symptoms.containsKey(s) || points.any((p) => p.ratings.containsKey(s))) s,
      ];

  int? before(PnpSymptom s) => details.symptoms[s];

  int? latest(PnpSymptom s) {
    for (final p in points.reversed) {
      if (p.ratings[s] != null) return p.ratings[s];
    }
    return null;
  }

  int? change(PnpSymptom s) {
    final from = before(s), to = latest(s);
    return from == null || to == null ? null : to - from;
  }

  bool get hasRatings => points.any((p) => p.ratings.isNotEmpty);

  /// The session recorded today that still waits for its check-in (the server
  /// accepts one only on that day)
  SessionModel? get awaitingCheckIn => points.reversed
      .where((p) => p.ratings.isEmpty && isBaghdadToday(p.session.createdAt))
      .map((p) => p.session)
      .firstOrNull;
}
