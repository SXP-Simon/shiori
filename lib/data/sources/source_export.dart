import 'dart:convert';

import 'source_spec.dart';

/// Target ecosystem format when exporting installed subscriptions.
enum SourceExportFormat { animeko, kazumi }

class SourceExportResult {
  const SourceExportResult({
    required this.format,
    required this.json,
    required this.exportedCount,
    required this.skippedCount,
    required this.filename,
  });

  final SourceExportFormat format;
  final String json;
  final int exportedCount;
  final int skippedCount;
  final String filename;

  bool get isEmpty => exportedCount == 0;
}

Map<String, dynamic> _cloneMap(Map<String, dynamic> source) =>
    jsonDecode(jsonEncode(source)) as Map<String, dynamic>;

/// Exports reviewed, credential-free source rules in a format directly
/// importable by Animeko (`schemaVersion: 2`) or Kazumi (rule JSON array).
///
/// Exported payloads never include local bindings, cookies, or tokens.
SourceExportResult exportSources(
  Iterable<SourceEntry> entries, {
  required SourceExportFormat format,
  bool enabledOnly = true,
  bool sortByTier = true,
  bool pretty = true,
}) {
  final filtered = entries
      .where((entry) => !enabledOnly || entry.enabled)
      .toList(growable: false);
  final ordered = sortByTier
      ? (filtered.indexed.toList()..sort((a, b) {
              final cmp = a.$2.effectiveTier.compareTo(b.$2.effectiveTier);
              return cmp != 0 ? cmp : a.$1.compareTo(b.$1);
            }))
            .map((item) => item.$2)
            .toList(growable: false)
      : filtered;

  final encoder = pretty
      ? const JsonEncoder.withIndent('  ')
      : const JsonEncoder();
  final suffix = enabledOnly ? 'enabled' : 'all';

  switch (format) {
    case SourceExportFormat.animeko:
      final mediaSources = <Map<String, dynamic>>[];
      var skipped = 0;
      for (final entry in ordered) {
        if (entry.format != SourceFormat.animeko &&
            entry.format != SourceFormat.jsonApi) {
          skipped++;
          continue;
        }
        final rule = _cloneMap(
          entry.toStorage()['rule'] as Map<String, dynamic>,
        );
        final args =
            (rule['arguments'] as Map<String, dynamic>?) ?? <String, dynamic>{};
        // Animeko schemaVersion 2 uses 0..4 for source-level tier.
        args['tier'] = entry.effectiveTier.clamp(0, 4);
        if (entry.channelTiers.isNotEmpty) {
          args['channelTiers'] = Map<String, int>.from(entry.channelTiers);
        }
        rule['arguments'] = args;
        mediaSources.add(rule);
      }
      final payload = <String, dynamic>{
        'schemaVersion': 2,
        'mediaSources': mediaSources,
        'exportedMediaSourceDataList': <String, dynamic>{
          'mediaSources': mediaSources,
        },
      };
      return SourceExportResult(
        format: format,
        json: encoder.convert(payload),
        exportedCount: mediaSources.length,
        skippedCount: skipped,
        filename: 'shiori-animeko-$suffix.json',
      );
    case SourceExportFormat.kazumi:
      final rules = <Map<String, dynamic>>[];
      var skipped = 0;
      for (final entry in ordered) {
        if (entry.format != SourceFormat.xpath &&
            entry.format != SourceFormat.api) {
          skipped++;
          continue;
        }
        rules.add(_cloneMap(entry.data));
      }
      return SourceExportResult(
        format: format,
        json: encoder.convert(rules),
        exportedCount: rules.length,
        skippedCount: skipped,
        filename: 'shiori-kazumi-$suffix.json',
      );
  }
}
