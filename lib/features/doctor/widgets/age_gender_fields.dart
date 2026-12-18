import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/widgets/glass_container.dart';
import '../models/case_model.dart';

/// Same range as MAX_PATIENT_AGE in cases/models.py.
const int maxPatientAge = 120;

/// Error text for the "Age" field, or null when [text] is valid.
/// [required] is false only when editing an older case that has no age yet.
String? validateAge(String? text, {bool required = true}) {
  final value = text?.trim() ?? '';
  if (value.isEmpty) return required ? 'Please enter the age' : null;
  final age = int.tryParse(value);
  if (age == null || age < 0 || age > maxPatientAge) {
    return 'Age must be a whole number from 0 to $maxPatientAge';
  }
  return null;
}

/// Error text for the "Gender" field, or null when one is chosen.
String? validateGender(Gender? gender) => gender == null ? 'Please select the gender' : null;

/// Digits-only "Age" field, used in New Case and Edit Case.
class AgeField extends StatelessWidget {
  const AgeField({
    super.key,
    required this.controller,
    required this.decoration,
    this.required = true,
    this.enabled = true,
  });

  final TextEditingController controller;
  final InputDecoration decoration;
  final bool required;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return TextFormField(
      controller: controller,
      enabled: enabled,
      keyboardType: TextInputType.number,
      inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(3)],
      autovalidateMode: AutovalidateMode.onUserInteraction,
      style: const TextStyle(color: Colors.white, fontSize: 14),
      cursorColor: Colors.white,
      decoration: decoration.copyWith(hintText: 'Years, e.g. 35', errorMaxLines: 2),
      validator: (value) => validateAge(value, required: required),
    );
  }
}

/// "Gender" choice (Male / Female), used in New Case and Edit Case.
class GenderField extends StatelessWidget {
  const GenderField({
    super.key,
    required this.value,
    required this.onChanged,
    required this.decoration,
    this.required = true,
  });

  final Gender? value;
  final ValueChanged<Gender?>? onChanged;
  final InputDecoration decoration;
  final bool required;

  @override
  Widget build(BuildContext context) {
    return DropdownButtonFormField<Gender>(
      isExpanded: true,
      initialValue: value,
      decoration: decoration,
      dropdownColor: AppGlassColors.baseDark,
      style: const TextStyle(color: Colors.white, fontSize: 14),
      iconEnabledColor: Colors.white70,
      hint: const Text('Select gender', style: TextStyle(color: Colors.white54, fontSize: 12)),
      items: Gender.values.map((g) => DropdownMenuItem(value: g, child: Text(g.label))).toList(),
      onChanged: onChanged,
      validator: required ? validateGender : null,
    );
  }
}
