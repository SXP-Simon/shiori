import 'package:flutter/widgets.dart';

// Parse the whole field without rewriting pasted text or IME composition.
// Filtering out punctuation turns a chapter such as 12.5 into 125.
extension EntryNumberInput on TextEditingController {
  int? get wholeNumber {
    final raw = text.trim();
    if (raw.isEmpty) return null;
    // Accept ASCII and full-width digits, within a signed 32-bit field.
    var n = 0;
    for (var i = 0; i < raw.length; i++) {
      final code = raw.codeUnitAt(i);
      final digit = code - (code >= 0xff10 ? 0xff10 : 0x30);
      if (digit < 0 || digit > 9) return null;
      n = n * 10 + digit;
      if (n > 0x7fffffff) return null;
    }
    return n;
  }

  // Step buttons can start at zero. Saving still needs an explicit value.
  int? get counterValue => text.trim().isEmpty ? 0 : wholeNumber;
}
