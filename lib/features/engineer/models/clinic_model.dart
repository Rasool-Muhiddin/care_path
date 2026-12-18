import '../../../core/models/supervising_engineers.dart';

/// Clinic model — matches ClinicSerializer in devices/serializers.py
class ClinicModel {
  final int id;
  final String name;
  final String address;
  final String phoneNumber;
  final String contactPerson;

  /// Supervising engineers, first assigned first (same order in both lists).
  final List<int> engineerIds;
  final List<String> engineerNames;

  const ClinicModel({
    required this.id,
    required this.name,
    required this.address,
    required this.phoneNumber,
    required this.contactPerson,
    this.engineerIds = const [],
    this.engineerNames = const [],
  });

  factory ClinicModel.fromJson(Map<String, dynamic> json) {
    return ClinicModel(
      id: json['id'] as int,
      name: json['name'] as String,
      address: json['address'] as String? ?? '',
      phoneNumber: json['phone_number'] as String? ?? '',
      contactPerson: json['contact_person'] as String? ?? '',
      engineerIds: ((json['responsible_engineers'] as List<dynamic>?) ?? [json['responsible_engineer']])
          .whereType<int>()
          .toList(),
      engineerNames: engineerNamesFromJson(json),
    );
  }
}

/// Payload for creating/editing a clinic
class ClinicPayload {
  final String name;
  final String address;
  final String phoneNumber;
  final String contactPerson;

  /// The whole new list (empty = no engineer); null = not sent, unchanged.
  final List<int>? engineerIds;

  const ClinicPayload({
    required this.name,
    this.address = '',
    this.phoneNumber = '',
    this.contactPerson = '',
    this.engineerIds,
  });

  Map<String, dynamic> toJson() => {
        'name': name,
        'address': address,
        'phone_number': phoneNumber,
        'contact_person': contactPerson,
        if (engineerIds != null) 'responsible_engineers': engineerIds,
      };
}