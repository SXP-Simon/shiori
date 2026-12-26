import 'dart:convert';
import 'dart:io';

import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/date_time_patterns.dart';

void main() {
  final symbols = dateTimeSymbolMap();
  final patterns = dateTimePatternMap();
  final source = StringBuffer('''
// Generated from package:intl. Regenerate with dart tool/generate_date_formats.dart.
// Copyright (c) 2014, the Dart project authors. See the BSD-style license for intl.
import 'package:intl/date_symbol_data_custom.dart';
import 'package:intl/date_symbols.dart';

void registerAppDates() {
''');
  for (final locale in ['en', 'zh']) {
    source.writeln(
      "initializeDateFormattingCustom(locale: '$locale', symbols: DateSymbols(",
    );
    for (final entry in symbols[locale]!.serializeToMap().entries) {
      final value = entry.value;
      if (value == null) continue;
      final prefix = value is List ? 'const ' : '';
      source.writeln('${entry.key}: $prefix${jsonEncode(value)},');
    }
    source.writeln('), patterns: const ${jsonEncode(patterns[locale]!)},);');
  }
  source.writeln('}');
  final file = File('lib/l10n/date_formats.g.dart')
    ..writeAsStringSync(source.toString());
  exitCode = Process.runSync(Platform.resolvedExecutable, [
    'format',
    file.path,
  ]).exitCode;
}
