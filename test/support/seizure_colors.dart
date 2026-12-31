import 'package:axon/core/attacks/severity_color.dart';
import 'package:axon/features/doctor/models/seizure_type.dart';

/// [types] with the colors in order: red, yellow, blue, green.
Map<SeizureType, SeverityColor> inColorOrder(List<SeizureType> types) =>
    {for (final (i, t) in types.indexed) t: SeverityColor.values[i]};
