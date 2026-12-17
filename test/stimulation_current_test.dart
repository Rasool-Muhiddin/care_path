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

    test('has no upper limit', () {
      expect(StimulationCurrentInput.parse('50.01').value, 50.01);
      expect(StimulationCurrentInput.parse('1000').apiValue, '1000');
      expect(StimulationCurrentInput.parse('12345.67').apiValue, '12345.67');
      expect(StimulationCurrentInput.parse('١٢٣٤٥٫٦٧').apiValue, '12345.67');
      expect(StimulationCurrentInput.parse('99999999.99').isValid, isTrue);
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
      for (final bad in ['0', '0.0', '٠', '-1', '1.555', '1.2.3', '1.', '1e3', 'abc', '123456789']) {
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

    test('blocks letters, a second point, a third decimal and a 9th whole digit', () {
      expect(type('1', '1a'), '1');
      expect(type('1.5', '1.5.'), '1.5');
      expect(type('1.25', '1.255'), '1.25');
      expect(type('12', '123'), '123');
      expect(type('1234', '12345.67'), '12345.67');
      expect(type('12345678', '123456789'), '12345678');
      expect(type('1', '1e'), '1');
      expect(type('', '-'), '');
    });
  });

  test('unit is microamps written with U+00B5 MICRO SIGN', () {
    // The web font (IBM Plex Sans Arabic) has U+00B5 but not Greek mu U+03BC
    expect(stimulationCurrentUnit.codeUnits, [0x00B5, 0x41]);
  });

  test('formatStimulationCurrent', () {
    expect(formatStimulationCurrent(null), '—');
    expect(formatStimulationCurrent(0.75), '0.75');
    expect(formatStimulationCurrent(1.5), '1.5');
    expect(formatStimulationCurrent(2), '2');
    expect(formatStimulationCurrentWithUnit(1.5), '1.5 µA');
    expect(formatStimulationCurrentWithUnit(null), '—');
    expect(parseApiDecimal('1.50'), 1.5);
    expect(parseApiDecimal(null), isNull);
  });
}
