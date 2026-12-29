import '../../../core/attacks/severity_color.dart';

/// Characters of a description for the patient (MAX_PATIENT_DESCRIPTION in
/// cases/attack_types.py), counted like the server does: in code points.
const int maxPatientDescription = 200;

/// Seizure types of an epilepsy case (Case.seizure_type_colors).
///
/// Mirrors SeizureType in cases/models.py, which is the single source of the
/// codes and labels: same order, same wording. cases.tests.SeizureTypeTests
/// fails if this file and the backend drift apart. The server also returns
/// the labels (seizure_type_labels) for display.
enum SeizureType {
  focalPreserved('focal_preserved', 'Focal with preserved consciousness'),
  focalImpaired('focal_impaired', 'Focal with impaired consciousness'),
  focalToBilateralTc('focal_to_bilateral_tc', 'Focal with bilateral tonic clonic seizure'),
  generalizedTc('generalized_tc', 'Generalized tonic clonic seizure'),
  myoclonicTc('myoclonic_tc', 'Myoclonic tonic-clonic seizure'),
  absenceToTc('absence_to_tc', 'Absence to tonic-clonic seizure'),
  typicalAbsence('typical_absence', 'Typical absence seizure'),
  atypicalAbsence('atypical_absence', 'Atypical absence seizure'),
  myoclonicAbsence('myoclonic_absence', 'Myoclonic absence seizure'),
  eyelidMyoclonia('eyelid_myoclonia', 'Eyelid myoclonia with/without absence seizure'),
  generalizedMyoclonic('generalized_myoclonic', 'Generalized myoclonic seizure'),
  generalizedClonic('generalized_clonic', 'Generalized clonic seizure'),
  generalizedNegativeMyoclonic('generalized_negative_myoclonic', 'Generalized negative myoclonic seizure'),
  generalizedEpilepticSpasm('generalized_epileptic_spasm', 'Generalized epileptic spasm'),
  generalizedTonic('generalized_tonic', 'Generalized tonic seizure'),
  generalizedAtonic('generalized_atonic', 'Generalized atonic seizure'),
  generalizedMyoclonicAtonic('generalized_myoclonic_atonic', 'Generalized myoclonic atonic seizure'),
  unknownPreserved('unknown_preserved', 'Unknown whether focal or generalized-preserved consciousness'),
  unknownImpaired('unknown_impaired', 'Unknown whether focal or generalized-impaired consciousness'),
  unknownBilateralTc('unknown_bilateral_tc', 'Unknown whether focal or generalized-bilateral tonic clonic seizure'),
  unclassified('unclassified', 'Unclassified');

  const SeizureType(this.apiValue, this.label);
  final String apiValue;
  final String label;

  static SeizureType? fromApiValue(String value) {
    for (final t in SeizureType.values) {
      if (t.apiValue == value) return t;
    }
    return null;
  }
}

/// The types of a case and their colors, most severe color first.
Map<SeizureType, SeverityColor> bySeverity(Map<SeizureType, SeverityColor> colors) =>
    Map.fromEntries(colors.entries.toList()..sort((a, b) => a.value.index - b.value.index));

/// Case.seizure_type_colors: [{"code", "color", "patient_description"}]
Map<SeizureType, SeverityColor> seizureColorsFromJson(Object? json) => bySeverity({
      if (json is List)
        for (final item in json.cast<Map<String, dynamic>>())
          if ((SeizureType.fromApiValue('${item['code']}'), SeverityColor.values.asNameMap()[item['color']])
              case (final type?, final color?))
            type: color,
    });

/// What the patient reads next to the color of each type; types without a
/// description are left out.
Map<SeizureType, String> seizureDescriptionsFromJson(Object? json) => {
      if (json is List)
        for (final item in json.cast<Map<String, dynamic>>())
          if ((SeizureType.fromApiValue('${item['code']}'), item['patient_description'])
              case (final type?, final String text) when text.isNotEmpty)
            type: text,
    };

/// [descriptions]: only the ones to write ('' removes it). The server keeps the
/// stored description of every other type.
List<Map<String, String>> seizureColorsToJson(
  Map<SeizureType, SeverityColor> colors, [
  Map<SeizureType, String> descriptions = const {},
]) =>
    [
      for (final MapEntry(key: type, value: color) in bySeverity(colors).entries)
        {
          'code': type.apiValue,
          'color': color.name,
          if (descriptions[type] case final text?) 'patient_description': text.trim(),
        },
    ];

/// The descriptions in [edited] that differ from [stored]. Sending only these
/// keeps a description that was changed elsewhere (the Django admin) while
/// this case was open.
Map<SeizureType, String> changedDescriptions(Map<SeizureType, String> edited, Map<SeizureType, String> stored) => {
      for (final MapEntry(key: type, value: text) in edited.entries)
        if (text.trim() != (stored[type] ?? '')) type: text,
    };
