/// Seizure types of an epilepsy case (Case.seizure_types, several allowed).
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

  /// Known codes only, in this enum's (= the backend's) order.
  static List<SeizureType> listFromJson(Object? json) {
    if (json is! List) return const [];
    final codes = json.map((e) => '$e').toSet();
    return SeizureType.values.where((t) => codes.contains(t.apiValue)).toList();
  }
}
