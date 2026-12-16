import 'package:axon/features/patient/models/stimulation_current.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('StimulationCurrentInput.parse', () {
    test('accepts decimals up to 2 places', () {
      expect(StimulationCurrentInput.parse('1.5').value, 1.5);
      expect(StimulationCurrentInput.parse('0.9').value, 0.9);
      expect(StimulationCurrentInput.parse('12.25').value, 12.25);
      expect(StimulationCurrentInput.parse('.75').value, 0.75);
      expect(StimulationCurrentInput.parse('50').value, 50);
    });

    test('converts Arabic-Indic digits and separators', () {
      expect(StimulationCurrentInput.parse('١٫٥').value, 1.5);
      expect(StimulationCurrentInput.parse('٠,٩').value, 0.9);
      expect(StimulationCurrentInput.parse('۱۲.۲۵').value, 12.25);
      expect(StimulationCurrentInput.parse('١٢').apiValue, '12');
    });

    test('rejects empty, zero, negative, too big, too many decimals', () {
      final empty = StimulationCurrentInput.parse('');
      expect(empty.isValid, isFalse);
      expect(empty.error, isNull);
      for (final bad in ['0', '0.0', '٠', '-1', '50.01', '1.555', '1.2.3', '1.']) {
        final r = StimulationCurrentInput.parse(bad);
        expect(r.isValid, isFalse, reason: bad);
        expect(r.error, isNotNull, reason: bad);
      }
    });

    test('api value has no trailing zeros', () {
      expect(StimulationCurrentInput.parse('1.50').apiValue, '1.5');
      expect(StimulationCurrentInput.parse('2.00').apiValue, '2');
    });
  });

  group('StimulationCurrentInputFormatter', () {
    final formatter = StimulationCurrentInputFormatter();
    String type(String old, String next) => formatter
        .formatEditUpdate(
          TextEditingValue(text: old),
          TextEditingValue(text: next, selection: TextSelection.collapsed(offset: next.length)),
        )
        .text;

    test('converts Arabic input while typing', () {
      expect(type('', '١'), '1');
      expect(type('1', '1٫'), '1.');
      expect(type('1.', '1.٥'), '1.5');
    });

    test('blocks letters, a second point, a third decimal and 3 whole digits', () {
      expect(type('1', '1a'), '1');
      expect(type('1.5', '1.5.'), '1.5');
      expect(type('1.25', '1.255'), '1.25');
      expect(type('12', '123'), '12');
      expect(type('', '-'), '');
    });
  });

  test('formatStimulationCurrent', () {
    expect(formatStimulationCurrent(null), '—');
    expect(formatStimulationCurrent(0.75), '0.75');
    expect(formatStimulationCurrent(1.5), '1.5');
    expect(formatStimulationCurrent(2), '2');
    expect(formatStimulationCurrentWithUnit(1.5), '1.5 mA');
    expect(formatStimulationCurrentWithUnit(null), '—');
    expect(parseApiDecimal('1.50'), 1.5);
    expect(parseApiDecimal(null), isNull);
  });
}
