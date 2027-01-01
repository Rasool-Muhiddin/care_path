/// Device type model — matches DeviceTypeSerializer in devices/serializers.py
class DeviceTypeModel {
  final int id;
  final String name;
  final String description;
  final Map<String, dynamic> setupSchema;
  final bool isActive;

  /// The diagnoses it treats (DiagnosisType.apiValue); doctors can choose its
  /// devices only for these
  final List<String> treats;

  const DeviceTypeModel({
    required this.id,
    required this.name,
    required this.description,
    required this.setupSchema,
    required this.isActive,
    this.treats = const ['migraine', 'epilepsy'],
  });

  factory DeviceTypeModel.fromJson(Map<String, dynamic> json) {
    return DeviceTypeModel(
      id: json['id'] as int,
      name: json['name'] as String,
      description: json['description'] as String? ?? '',
      setupSchema: (json['setup_schema'] as Map<String, dynamic>?) ?? const {},
      isActive: json['is_active'] as bool? ?? true,
      treats: (json['treats'] as List?)?.cast<String>() ?? const ['migraine', 'epilepsy'],
    );
  }
}

/// Payload for creating/editing a device type
class DeviceTypePayload {
  final String name;
  final String description;
  final bool isActive;
  final List<String> treats;

  const DeviceTypePayload({
    required this.name,
    this.description = '',
    this.isActive = true,
    required this.treats,
  });

  Map<String, dynamic> toJson() => {
        'name': name,
        'description': description,
        'is_active': isActive,
        'treats': treats,
      };
}