String _two(int n) => n.toString().padLeft(2, '0');

/// "2026/05/01"
String formatVisitDate(DateTime d) => '${d.year}/${_two(d.month)}/${_two(d.day)}';

/// "2026-05-01", as the API reads and writes it
String visitDateToApi(DateTime d) => '${d.year}-${_two(d.month)}-${_two(d.day)}';

/// The four free texts of a visit, in display order.
enum VisitField {
  currentMedications('current_medications', 'Current Medications'),
  newSymptoms('new_symptoms', 'New Symptoms'),
  medicalConditionChanges('medical_condition_changes', 'Changes in Medical Condition'),
  sideEffects('side_effects', 'Side Effects');

  const VisitField(this.apiName, this.label);
  final String apiName;
  final String label;
}

/// One clinic visit of a case, as recorded by the doctor.
class CaseVisitModel {
  const CaseVisitModel({
    required this.id,
    required this.visitNumber,
    required this.visitDate,
    required this.texts,
    required this.doctorName,
    required this.canEdit,
  });

  final int id;

  /// 1, 2, 3... within the case, never reused
  final int visitNumber;

  /// Calendar day (no time), as a UTC midnight
  final DateTime visitDate;
  final Map<VisitField, String> texts;
  final String doctorName;

  /// The signed-in user is the doctor who created this visit
  final bool canEdit;

  factory CaseVisitModel.fromJson(Map<String, dynamic> json) {
    final day = DateTime.parse(json['visit_date'] as String);
    return CaseVisitModel(
      id: json['id'] as int,
      visitNumber: json['visit_number'] as int,
      visitDate: DateTime.utc(day.year, day.month, day.day),
      texts: {for (final f in VisitField.values) f: json[f.apiName] as String? ?? ''},
      doctorName: json['created_by_name'] as String? ?? '',
      canEdit: json['can_edit'] as bool? ?? false,
    );
  }
}

/// Body of a create or update request.
class VisitPayload {
  const VisitPayload({required this.visitDate, required this.texts});
  final DateTime visitDate;
  final Map<VisitField, String> texts;

  Map<String, dynamic> toJson() => {
        'visit_date': visitDateToApi(visitDate),
        for (final MapEntry(:key, :value) in texts.entries) key.apiName: value,
      };
}
