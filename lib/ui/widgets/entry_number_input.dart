import 'package:flutter/widgets.dart';

/// Reads a complete nonnegative integer without changing pasted text, the
/// selection or an in-progress IME composition. Dropping punctuation can turn
/// `12.5` into `125`.
extension EntryNumberInput on TextEditingController {
  /// Accepts ASCII and full-width digits in the nonnegative 32-bit Int range.
  int? get wholeNumber {
    final raw = text.trim();
    if (raw.isEmpty) return null;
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

  /// Step buttons can start at zero. Saving still needs an explicit value.
  int? get counterValue => text.trim().isEmpty ? 0 : wholeNumber;
}
