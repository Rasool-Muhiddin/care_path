/// Names of a clinic's supervising engineers (first assigned first) from a
/// clinic, case, inbox or reply-rights response — see engineer_fields in
/// devices/serializers.py. A server without the list field (before several
/// engineers per clinic) sends only the single name.
List<String> engineerNamesFromJson(Map<String, dynamic> json) {
  final names = json['responsible_engineer_names'] as List<dynamic>?;
  return [
    for (final name in names ?? [json['responsible_engineer_name']])
      if (name is String && name.trim().isNotEmpty) name.trim(),
  ];
}

/// "Supervising Engineer" / "Supervising Engineers"
String supervisingEngineersLabel(List<String> names) =>
    names.length > 1 ? 'Supervising Engineers' : 'Supervising Engineer';

/// "Ali Hassan, Sara Kareem", or "Not assigned"
String supervisingEngineersText(List<String> names) => names.isEmpty ? 'Not assigned' : names.join(', ');
