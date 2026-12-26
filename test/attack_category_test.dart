import 'dart:convert';
import 'dart:io';

import 'package:axon/core/attacks/attack_category.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// cases/test_attack_categories.py checks the backend against the same file.
void main() {
  final shared = jsonDecode(File('cases/testdata/attack_categories.json').readAsStringSync()) as Map<String, dynamic>;
  String hex(Color c) => c.toARGB32().toRadixString(16).substring(2).toUpperCase();

  test('same definition as the shared file', () {
    expect(shortAttackSeconds, shared['short_below_seconds']);
    expect([
      for (final c in AttackCategory.values)
        {'key': c.name, 'label': c.label, 'color': hex(c.color), 'text_color': hex(c.textColor)},
    ], shared['categories']);
  });

  test('shared cases', () {
    for (final Map<String, dynamic> c in (shared['cases'] as List).cast()) {
      final category = AttackCategory.of(
        isMilder: c['is_milder'] as bool?,
        durationSeconds: c['duration_seconds'] as int?,
      );
      expect(category.name, c['category'], reason: '$c');
    }
  });

  test('numbers are readable on every category color (WCAG 4.5:1)', () {
    for (final c in AttackCategory.values) {
      final a = c.color.computeLuminance() + 0.05;
      final b = c.textColor.computeLuminance() + 0.05;
      expect(a > b ? a / b : b / a, greaterThanOrEqualTo(4.5), reason: c.label);
    }
  });
}
