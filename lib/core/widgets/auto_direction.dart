import 'package:flutter/widgets.dart';

final _firstLetter = RegExp(r'[A-Za-z\u00C0-\u024F\u0590-\u08FF\uFB1D-\uFDFF\uFE70-\uFEFF]');

/// Writing direction of [text] from its first letter: RTL for Arabic, LTR
/// otherwise. Arabic names and notes on the English (LTR) screens need it:
/// in an LTR paragraph their dots and punctuation land on the wrong side.
TextDirection directionOf(String text) {
  final letter = _firstLetter.stringMatch(text);
  return letter != null && letter.codeUnitAt(0) >= 0x0590 ? TextDirection.rtl : TextDirection.ltr;
}
