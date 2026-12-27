import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shiori/data/sources/source_library.dart';

/// Pass --dart-define=SHIORI_RULE_INDEX=https://example.org/index.json.
/// Metadata only. No lookup, episode, or player request to any listed site.
void main() {
  test(
    'fetch a public index and validate round-trip subscriptions',
    () async {
      const directory = String.fromEnvironment('SHIORI_RULE_INDEX');
      final library = SourceLibrary();
      addTearDown(library.dispose);
      final preview = await library.preview(directory);
      expect(preview.entries, isNotEmpty);
      expect(library.enabledCount, 0);
      for (final entry in preview.entries) {
        final data =
            jsonDecode(jsonEncode(entry.toStorage())) as Map<String, dynamic>;
        final restored = SourceEntry.restore(data);
        expect(restored.id, entry.id, reason: entry.name);
        expect(restored.domains, entry.domains);
      }
      final skipped = <String, int>{};
      for (final failure in preview.skipped.values) {
        skipped.update(failure.issue.name, (n) => n + 1, ifAbsent: () => 1);
      }
      // ignore: avoid_print
      print('${preview.entries.length} compatible · $skipped skipped');
    },
    skip: const String.fromEnvironment('SHIORI_RULE_INDEX').isEmpty,
    timeout: const Timeout(Duration(seconds: 55)),
  );
}
