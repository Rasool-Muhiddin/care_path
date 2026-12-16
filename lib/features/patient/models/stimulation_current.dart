import 'package:flutter/services.dart';

/// Unit of the stimulation current (milliamps), shown with every value.
const String stimulationCurrentUnit = 'mA';

/// Stimulation current per session, in mA — same bounds as the backend
/// (treatments.models.STIMULATION_CURRENT_MIN / _MAX): > 0, at most 2
/// decimals, at most 50.
const double stimulationCurrentMax = 50;
const int stimulationCurrentDecimals = 2;

/// Arabic-Indic (٠-٩) and Extended/Persian (۰-۹) digits to ASCII, and the
/// Arabic decimal separator (٫), comma and Arabic comma (،) to ".".
String normalizeDecimalInput(String input) {
  final out = StringBuffer();
  for (final rune in input.runes) {
    if (rune >= 0x0660 && rune <= 0x0669) {
      out.writeCharCode(0x30 + rune - 0x0660);
    } else if (rune >= 0x06F0 && rune <= 0x06F9) {
      out.writeCharCode(0x30 + rune - 0x06F0);
    } else if (rune == 0x066B || rune == 0x2C || rune == 0x060C) {
      out.write('.');
    } else {
      out.writeCharCode(rune);
    }
  }
  return out.toString();
}

final _partial = RegExp(r'^\d{0,2}(\.\d{0,2})?$');
final _complete = RegExp(r'^\d{1,2}(\.\d{1,2})?$|^\.\d{1,2}$');

/// Keeps the field to digits and one decimal point, at most 2 decimals and
/// 2 whole digits; converts Arabic digits and separators as they are typed.
class StimulationCurrentInputFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    final text = normalizeDecimalInput(newValue.text).replaceAll(' ', '');
    if (!_partial.hasMatch(text)) return oldValue;
    if (text == newValue.text) return newValue;
    // Same length (one char per char), so the cursor can stay where it was
    return TextEditingValue(text: text, selection: newValue.selection, composing: TextRange.empty);
  }
}

/// Result of validating the typed current: [value] when valid, otherwise an
/// Arabic [error] for the patient (null error on an empty field = nothing
/// to say yet, but still invalid).
class StimulationCurrentInput {
  const StimulationCurrentInput._(this.value, this.error);
  final double? value;
  final String? error;
  bool get isValid => value != null;

  /// The value as sent to the API ("1.5", "12.25")
  String get apiValue => formatStimulationCurrent(value);

  static StimulationCurrentInput parse(String raw) {
    final text = normalizeDecimalInput(raw.trim());
    if (text.isEmpty) return const StimulationCurrentInput._(null, null);
    if (text.startsWith('-')) {
      return const StimulationCurrentInput._(null, 'يجب أن تكون القيمة أكبر من صفر');
    }
    if (!_complete.hasMatch(text)) {
      return const StimulationCurrentInput._(null, 'أدخل رقماً صحيحاً، مثل 1.5 (رقمان عشريان كحد أقصى)');
    }
    final value = double.parse(text.startsWith('.') ? '0$text' : text);
    if (value <= 0) {
      return const StimulationCurrentInput._(null, 'يجب أن تكون القيمة أكبر من صفر');
    }
    if (value > stimulationCurrentMax) {
      return const StimulationCurrentInput._(null, 'القيمة يجب ألا تتجاوز 50 mA');
    }
    return StimulationCurrentInput._(value, null);
  }
}

/// "1.5", "0.75", "12.25", "2" (no trailing zeros); "—" for null.
String formatStimulationCurrent(double? value) {
  if (value == null) return '—';
  var s = value.toStringAsFixed(stimulationCurrentDecimals);
  if (s.contains('.')) s = s.replaceFirst(RegExp(r'\.?0+$'), '');
  return s;
}

/// "1.5 mA"; "—" for null (no unit on a missing value).
String formatStimulationCurrentWithUnit(double? value) =>
    value == null ? '—' : '${formatStimulationCurrent(value)} $stimulationCurrentUnit';

/// The API returns a decimal string ("1.50"); accept numbers too.
double? parseApiDecimal(Object? json) {
  if (json == null) return null;
  if (json is num) return json.toDouble();
  return double.tryParse('$json');
}
