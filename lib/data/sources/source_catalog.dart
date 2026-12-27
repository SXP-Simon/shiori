import 'dart:convert';
import 'dart:math' as math;

import 'package:dio/dio.dart';

import 'source_directories.dart' show sourceFileName;
import 'source_http.dart';
import 'source_models.dart';
import 'source_spec.dart';

/// A directory is fetched only by an explicit user action. No background
/// indexing and no implied trust in new endpoints when a source is updated.
class SourcePreview {
  SourcePreview._(
    this.origin,
    List<SourceEntry> rules,
    Map<String, SourceFailure> rejected,
  ) : entries = List.unmodifiable(rules),
      skipped = Map.unmodifiable(rejected);

  final Uri? origin;
  final List<SourceEntry> entries;
  final Map<String, SourceFailure> skipped;
}

/// Accept a JSON link, raw repository directory, or GitHub repository page.
/// An index can only name files under its own directory, never arbitrary URLs.
Uri sourceDirectoryUri(String raw) {
  final uri = publicSourceUri(raw.trim());
  final github = uri.host == 'github.com';
  if (raw.contains('#') ||
      uri.hasQuery &&
          !(github && const {'raw=true', 'raw=1'}.contains(uri.query))) {
    throw badRule;
  }
  final path = uri.pathSegments.where((part) => part.isNotEmpty).toList();
  if (github) {
    if (path.length < 2 ||
        path.any(
          (part) => part.contains('/') || part.contains('\\') || part == '..',
        ) ||
        path.length > 2 &&
            (path.length < 4 ||
                !const ['tree', 'blob', 'raw'].contains(path[2]))) {
      throw badRule;
    }
    final repo = path[1].replaceFirst(RegExp(r'\.git$'), '');
    if (repo.isEmpty || repo == '.' || repo == '..') throw badRule;
    final headRef = path.length >= 6 && path[3] == 'refs' && path[4] == 'heads';
    final parts = [
      path.first,
      repo,
      if (path.length == 2) 'main' else ...path.skip(headRef ? 5 : 3),
    ];
    if (parts.first.toLowerCase() == 'creamycake-anime' &&
        repo.toLowerCase() == 'animeko-subs' &&
        !parts.last.toLowerCase().endsWith('.json')) {
      return Uri.parse(animekoSubsDirectory);
    }
    return Uri.https('raw.githubusercontent.com', '').replace(
      pathSegments: [
        ...parts,
        if (!parts.last.toLowerCase().endsWith('.json')) 'index.json',
      ],
    );
  }
  final file = uri.path.endsWith('/') || uri.path.isEmpty
      ? uri.resolve('index.json')
      : uri;
  if (file.toString() ==
      kazumiDirectory.replaceFirst('/main/', '/refs/heads/main/')) {
    return Uri.parse(kazumiDirectory);
  }
  return file;
}

String _label(JsonMap raw, int position) {
  try {
    final clean = cleanSourceLabel(
      field(raw['name'] ?? asMap(raw['arguments'])['name']),
    );
    if (clean.isNotEmpty) return clean;
  } catch (_) {}
  return '#${position + 1}';
}

Future<SourcePreview> loadSourceCatalog(
  String input,
  SourceReader reader,
  CancelToken cancel, {
  void Function(int completed, int total)? progress,
}) async {
  String raw = input.trim();
  Uri? origin;
  if (raw.isEmpty || raw.length > 1024 * 1024) throw badRule;
  if (!raw.startsWith('[') && !raw.startsWith('{')) {
    origin = sourceDirectoryUri(raw);
    raw = (await reader.read(
      SourceRequest.catalog(origin, byteLimit: 1024 * 1024),
      cancel,
    )).text;
  }
  if (cancel.isCancelled) throw const SourceFailure(SourceIssue.cancelled);
  if (raw.length > 1024 * 1024) throw badRule;
  final decoded = jsonDecode(raw);
  final Object? rules;
  if (decoded is JsonMap) {
    if ((int.tryParse(field(decoded['schemaVersion'], '1')) ?? 99) > 2) {
      throw unsupportedRule;
    }
    rules =
        decoded['mediaSources'] ??
        asMap(decoded['exportedMediaSourceDataList'])['mediaSources'] ??
        decoded['rules'] ??
        [decoded];
  } else {
    rules = decoded;
  }
  if (rules is! List || rules.isEmpty || rules.length > 96) throw badRule;
  final rows = rules;
  final entries = List<SourceEntry?>.filled(rows.length, null);
  final problems = <String, SourceFailure>{};
  final names = <String>{};
  int next = 0, complete = 0;
  Future<void> worker() async {
    while (!cancel.isCancelled && next < rows.length) {
      final i = next++;
      var label = '#${i + 1}';
      try {
        var config = asMap(rows[i]);
        label = _label(config, i);
        final isIndex =
            config.containsKey('name') &&
            !config.containsKey('factoryId') &&
            !config.containsKey('baseURL');
        if (isIndex) {
          if (origin == null ||
              !sourceFileName.hasMatch(label) ||
              !names.add(label.toLowerCase())) {
            throw badRule;
          }
          final link = origin.resolve('${Uri.encodeComponent(label)}.json');
          final file = await reader.read(
            SourceRequest.catalog(link, byteLimit: 32768),
            cancel,
          );
          if (file.text.length > 32768) throw badRule;
          final rule = asMap(jsonDecode(file.text));
          if (rule['name'] != label ||
              config['version'] != null &&
                  field(config['version']) != field(rule['version'])) {
            throw badRule;
          }
          config = rule;
        }
        entries[i] = SourceEntry.parse(config, directory: origin);
      } catch (error) {
        problems[problems.containsKey(label) ? '$label (#${i + 1})' : label] =
            sourceFailure(error);
      }
      if (!cancel.isCancelled) progress?.call(++complete, rows.length);
    }
  }

  await Future.wait(List.generate(math.min(4, rows.length), (_) => worker()));
  if (cancel.isCancelled) throw const SourceFailure(SourceIssue.cancelled);
  final seen = <String>{};
  final unique = <SourceEntry>[];
  for (final entry in entries.whereType<SourceEntry>()) {
    if (seen.add(entry.slot)) {
      unique.add(entry);
    } else {
      problems[entry.name] = badRule;
    }
  }
  if (unique.isEmpty && rows.length == 1) throw problems.values.first;
  return SourcePreview._(origin, unique, problems);
}
