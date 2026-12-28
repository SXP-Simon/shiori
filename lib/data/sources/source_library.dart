import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/core/rules/kazumi_rule.dart';
import 'package:shiori/models/anime_models.dart';

import 'source_catalog.dart';
import 'source_http.dart';
import 'source_matching.dart';
import 'source_media.dart';
import 'source_models.dart';
import 'source_search.dart';
import 'source_spec.dart';

export 'source_catalog.dart' show SourcePreview;
export 'source_export.dart'
    show SourceExportFormat, SourceExportResult, exportSources;
export 'source_models.dart';
export 'source_spec.dart'
    show
        SourceEntry,
        SourceFormat,
        SourceUserAgentMode,
        defaultFallbackTier,
        demotedChannelTier,
        formatSourceTier,
        recommendedSourceTier,
        kazumiDirectory,
        kazumiCdnDirectory,
        kazumiFastlyDirectory,
        animekoSubsDirectory;

const _cancelled = SourceFailure(SourceIssue.cancelled);
const _missing = SourceFailure(SourceIssue.missing);

/// User-approved local subscriptions. Query results, video URLs and automatic
/// playback history are never persisted by this store.
class SourceLibrary extends ChangeNotifier {
  SourceLibrary({
    SourceReader? reader,
    this.searchBudget = const Duration(seconds: 11),
    this.resolveBudget = const Duration(seconds: 8),
  }) : _reader = reader ?? PublicSourceReader();

  static const _key = 'shiori_subscriptions_v1';
  static const maxSources = 64;
  final SourceReader _reader;
  final Duration searchBudget;
  final Duration resolveBudget;

  List<SourceEntry> _entries = const [];
  List<SourceEntry> get entries => _entries;
  int get enabledCount => _entries.where((e) => e.enabled).length;
  int _revision = 0;
  int get revision => _revision;
  bool isEnabled(String sourceId) =>
      _entries.any((e) => e.id == sourceId && e.enabled);
  final _requestAt = <String, DateTime>{};
  final _jobs = <CancelToken, String?>{};
  bool _closed = false;
  Map<String, _Binding> _bindings = {};
  late Future<void> _writes = Future.value();
  Future<void>? _opening;
  List<KazumiRule> _legacy = const [];
  List<KazumiRule> get legacyRules => _legacy;

  /// Restoration is local only. The original 9anime rule editor is separate;
  /// existing custom rules require explicit consent before joining searches.
  Future<void> restore({Iterable<KazumiRule> legacyRules = const []}) {
    updateLegacyRules(legacyRules);
    return _opening ??= _restore();
  }

  /// Updating the separate rule editor never reloads a subscription store.
  void updateLegacyRules(Iterable<KazumiRule> legacyRules) {
    _legacy = legacyRules.where((e) => !e.builtIn).toList(growable: false);
  }

  Future<void> _restore() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString(_key);
      if (saved == null || saved.length > 2 * 1024 * 1024 || _closed) return;
      final data = asMap(jsonDecode(saved));
      final entries = <SourceEntry>[];
      final seen = <String>{};
      final pins = data['bindings'];
      final boundIds = <String>{
        if (pins is JsonMap)
          for (final pin in pins.values.take(400).whereType<JsonMap>())
            if (pin['id'] case final String id) id,
      };
      for (final record in (data['sources'] as List).take(maxSources)) {
        // A damaged rule must not keep the app or remaining sources offline.
        try {
          final entry = SourceEntry.restore(asMap(record), boundIds: boundIds);
          if (seen.add(entry.slot)) entries.add(entry);
        } catch (_) {}
      }
      _entries = List.unmodifiable(entries);
      if (pins is JsonMap) {
        for (final entry in pins.entries.take(400)) {
          try {
            final binding = _Binding.restore(asMap(entry.value));
            if (entries.any((source) => source.id == binding.sourceId)) {
              _bindings[entry.key] = binding;
            }
          } catch (_) {}
        }
      }
      _revision++;
      notifyListeners();
    } catch (_) {
      // Corrupt preferences or unavailable storage cannot block app startup.
    }
  }

  Future<T> _run<T>(
    CancelToken? parent,
    Duration budget,
    Future<T> Function(CancelToken token) body, {
    String? sourceId,
  }) async {
    if (_closed || parent?.isCancelled == true) throw _cancelled;
    final token = CancelToken();
    _jobs[token] = sourceId;
    if (parent != null) {
      unawaited(parent.whenCancel.then((_) => token.cancel()));
    }
    try {
      return await Future.any<T>([
        body(token),
        token.whenCancel.then<T>((_) => throw _cancelled),
      ]).timeout(budget);
    } catch (error) {
      throw sourceFailure(error);
    } finally {
      _jobs.remove(token);
      token.cancel();
    }
  }

  Future<SourcePreview> preview(
    String input, {
    CancelToken? cancelToken,
    void Function(int completed, int total)? progress,
  }) => _run(
    cancelToken,
    const Duration(seconds: 45),
    (token) => loadSourceCatalog(input, _reader, token, progress: progress),
  );

  /// Serialize read-modify-write operations. A failed write cannot update
  /// the visible switches or poison later mutations.
  Future<void> _edit(
    void Function(List<SourceEntry>, Map<String, _Binding>) edit,
  ) {
    final next = _writes.then((_) async {
      await (_opening ?? restore());
      if (_closed) throw _cancelled;
      final records = [...entries];
      final pins = {..._bindings};
      edit(records, pins);
      if (records.length > maxSources) throw badRule;
      final keep = records.map((e) => e.id).toSet();
      pins.removeWhere((_, pin) => !keep.contains(pin.sourceId));
      while (pins.length > 400) {
        pins.remove(pins.keys.first);
      }
      final payload = jsonEncode({
        'sources': records.map((e) => e.toStorage()).toList(),
        'bindings': pins.map((key, value) => MapEntry(key, value.save())),
      });
      if (payload.length > 2 * 1024 * 1024) throw badRule;
      final prefs = await SharedPreferences.getInstance();
      if (!await prefs.setString(_key, payload)) {
        throw const SourceFailure(SourceIssue.unavailable);
      }
      if (_closed) return;
      _entries = List.unmodifiable(records);
      _bindings = pins;
      _requestAt.removeWhere((key, _) => !keep.contains(key));
      _revision++;
      for (final job in _jobs.entries) {
        if (job.value != null && !isEnabled(job.value!)) job.key.cancel();
      }
      notifyListeners();
    });
    _writes = next.catchError((_) {});
    return next;
  }

  /// A refresh updates only explicitly selected entries. Retain user-defined
  /// order and switches; a new subscription cannot overwrite a different one.
  Future<void> install(
    Iterable<SourceEntry> selection, {
    bool enableNew = true,
  }) => _edit((records, _) {
    for (final e in selection) {
      final i = records.indexWhere((old) => old.slot == e.slot);
      if (i < 0) {
        records.add(e.withEnabled(enableNew));
      } else if (records[i].revision != e.revision ||
          records[i].directory != e.directory) {
        records[i] = e
            .withEnabled(records[i].enabled)
            .withUserAgentMode(records[i].userAgentMode);
      }
    }
  });

  Future<void> remove(String sourceId) =>
      _edit((records, _) => records.removeWhere((e) => e.id == sourceId));

  Future<void> setEnabled(String sourceId, bool enabled) => _edit((records, _) {
    final i = records.indexWhere((e) => e.id == sourceId);
    if (i >= 0) records[i] = records[i].withEnabled(enabled);
  });

  Future<void> setUserAgentMode(String sourceId, SourceUserAgentMode mode) =>
      _edit((records, _) {
        final i = records.indexWhere((e) => e.id == sourceId);
        if (i >= 0) records[i] = records[i].withUserAgentMode(mode);
      });

  Future<void> move(String sourceId, int index) => _edit((records, _) {
    final from = records.indexWhere((e) => e.id == sourceId);
    if (from >= 0 && from != index) {
      records.insert(
        index.clamp(0, records.length - 1),
        records.removeAt(from),
      );
    }
  });

  /// Stably orders installed sources by unified T0–T6 effective tier while
  /// keeping enabled/disabled toggles and manual bindings intact.
  Future<void> sortByTier() => _edit((records, _) {
    if (records.length < 2) return;
    final indexed = records.indexed.toList()
      ..sort((a, b) {
        final cmp = a.$2.effectiveTier.compareTo(b.$2.effectiveTier);
        return cmp != 0 ? cmp : a.$1.compareTo(b.$1);
      });
    records
      ..clear()
      ..addAll(indexed.map((e) => e.$2));
  });

  SourceEntry _active(String id) =>
      entries.where((entry) => entry.id == id && entry.enabled).firstOrNull ??
      (throw _cancelled);

  String _keyFor(String sourceId, String subjectKey) =>
      sourceDigest([sourceId, subjectKey]);
  String? matchFor(String sourceId, String subjectKey) =>
      _bindings[_keyFor(sourceId, subjectKey)]?.title;

  Future<void> clearMatch(String sourceId, String subjectKey) =>
      _edit((_, pins) {
        pins.remove(_keyFor(sourceId, subjectKey));
      });

  Future<void> match(String subjectKey, String keyword, SourceHit hit) =>
      _edit((_, pins) {
        _active(hit.sourceId);
        if (keyword.trim().isEmpty ||
            keyword.length > 180 ||
            subjectKey.isEmpty) {
          throw badRule;
        }
        pins[_keyFor(hit.sourceId, subjectKey)] = _Binding(
          hit.sourceId,
          keyword.trim(),
          hit.title,
          hit.identity,
        );
      });

  /// JSON API rules share an interval across search, detail and playback.
  /// Other source types retain their existing search-only interval.
  Future<void> _waitForRequest(
    SourceEntry entry,
    CancelToken token,
    Duration budget,
  ) async {
    final interval = Duration(
      milliseconds: entry.data['interval'] as int? ?? 450,
    );
    while (!token.isCancelled && isEnabled(entry.id)) {
      final now = DateTime.now();
      final earliest = _requestAt[entry.id]?.add(interval);
      if (earliest == null || !earliest.isAfter(now)) {
        _requestAt[entry.id] = now;
        return;
      }
      final delay = earliest.difference(now);
      if (delay >= budget) throw const SourceFailure(SourceIssue.limited);
      // Recheck after waking. Another request may have started first, and
      // cancelled requests must not reserve future slots.
      await Future<void>.delayed(delay);
    }
    throw _cancelled;
  }

  Future<List<SourceHit>> _lookup(
    SourceEntry entry,
    String keyword,
    CancelToken token,
  ) async {
    await _waitForRequest(entry, token, searchBudget);
    return searchSource(_reader, entry, keyword, token);
  }

  Future<List<SourceRoad>> _readRoads(
    SourceEntry entry,
    SourceHit hit,
    int priority,
    CancelToken token,
  ) async {
    if (entry.format == SourceFormat.jsonApi) {
      await _waitForRequest(entry, token, searchBudget);
    }
    return readSourceRoads(_reader, entry, hit, priority, token);
  }

  /// The manual picker shows unfiltered search results for one enabled site.
  /// They never enter automatic playback until the user selects one.
  Future<List<SourceHit>> lookup(
    String sourceId,
    String keyword, {
    CancelToken? cancelToken,
  }) => _run(
    cancelToken,
    searchBudget,
    (token) => _lookup(_active(sourceId), keyword, token),
    sourceId: sourceId,
  );

  Future<List<SourceRoad>> inspect(SourceHit hit, {CancelToken? cancelToken}) =>
      _run(
        cancelToken,
        searchBudget,
        (token) => _readRoads(
          _active(hit.sourceId),
          hit,
          entries.indexWhere((e) => e.id == hit.sourceId),
          token,
        ),
        sourceId: hit.sourceId,
      );

  Future<List<SourceRoad>> _find(
    SourceEntry entry,
    int priority,
    List<String> titles,
    String? subjectKey,
    CancelToken token,
  ) async {
    final pin = subjectKey == null
        ? null
        : _bindings[_keyFor(entry.id, subjectKey)];
    final keywords = pin == null ? buildSourceQueries(titles) : [pin.keyword];
    for (final query in keywords) {
      final hits = await _lookup(entry, query, token);
      final selected = pin == null
          ? matchSourceTitle(titles, hits)
          : hits
                .where(
                  (hit) =>
                      hit.identity == pin.identity && hit.title == pin.title,
                )
                .toList();
      if (selected.length > 1) throw _missing;
      if (selected.isEmpty) continue;
      if (token.isCancelled || !isEnabled(entry.id)) throw _cancelled;
      final roads = await _readRoads(entry, selected.single, priority, token);
      if (roads.isEmpty) throw _missing;
      return roads;
    }
    throw _missing;
  }

  /// One bounded fan-out per subject. A fast source is immediately usable;
  /// slower or broken sites cannot block other results. Cancelling the stream
  /// also aborts requests in flight, including before the first result.
  Stream<SourceBatch> search(
    List<String> titles, {
    String? subjectKey,
    String? preferredSourceId,
    CancelToken? cancelToken,
  }) {
    final aliases = titles
        .map(cleanSourceLabel)
        .where((e) => e.isNotEmpty)
        .toSet()
        .toList();
    final token = CancelToken();
    late final StreamController<SourceBatch> out;
    Future<void> produce() async {
      final queue = entries.indexed.where((item) => item.$2.enabled).toList();
      final preferred = queue.indexWhere((v) => v.$2.id == preferredSourceId);
      if (preferred > 0) queue.insert(0, queue.removeAt(preferred));
      int cursor = 0;
      Future<void> worker() async {
        while (!_closed && !token.isCancelled && cursor < queue.length) {
          final (priority, entry) = queue[cursor++];
          if (!isEnabled(entry.id)) continue;
          List<SourceRoad> roads = const [];
          SourceFailure? failure;
          try {
            roads = await _run(
              token,
              searchBudget,
              (child) => _find(entry, priority, aliases, subjectKey, child),
              sourceId: entry.id,
            );
          } on SourceFailure catch (error) {
            failure = error;
          }
          if (_closed || token.isCancelled || out.isClosed) return;
          if (!isEnabled(entry.id)) continue;
          out.add(
            SourceBatch(
              sourceId: entry.id,
              sourceName: entry.name,
              priority: priority,
              roads: roads,
              failure: failure,
            ),
          );
          if (failure?.issue == SourceIssue.offline) {
            token.cancel();
            return;
          }
        }
      }

      if (cancelToken != null) {
        if (cancelToken.isCancelled) token.cancel();
        unawaited(cancelToken.whenCancel.then((_) => token.cancel()));
      }
      if (aliases.isNotEmpty) {
        await Future.wait(
          List.generate(math.min(4, queue.length), (_) => worker()),
        );
      }
      token.cancel();
      if (!out.isClosed) await out.close();
    }

    out = StreamController<SourceBatch>(
      onListen: () => unawaited(produce()),
      onCancel: () => token.cancel(),
    );
    return out.stream;
  }

  Uri? pageFor(SourceRoad road, int episode) {
    final raw = road.episodes[episode];
    if (_closed || raw == null || !isEnabled(road.sourceId)) return null;
    try {
      final entry = _active(road.sourceId);
      if (entry.format == SourceFormat.jsonApi) return null;
      final uri = publicSourceUri(raw);
      if (isMediaUri(uri) || !entry.domains.contains(uri.host)) {
        return null;
      }
      return uri;
    } on SourceFailure {
      return null;
    }
  }

  /// Keep tracks on the same isolated transport as subscribed pages. A bad
  /// optional track cannot stop playback or cause a fallback to the app API.
  Future<String?> subtitle(
    String sourceId,
    String url, {
    CancelToken? cancelToken,
  }) async {
    try {
      return await _run<String?>(cancelToken, resolveBudget, (token) async {
        final entry = _active(sourceId);
        final uri = publicSourceUri(url);
        if (!entry.domains.contains(uri.host) ||
            !uri.path.toLowerCase().endsWith('.vtt')) {
          return null;
        }
        final response = await _reader.read(
          SourceRequest(
            uri,
            headers: {
              'User-Agent': entry.agent,
              'Referer': entry.referer.isEmpty
                  ? '${entry.base.origin}/'
                  : entry.referer,
            },
          ),
          token,
        );
        final text = response.text.trimLeft();
        if (token.isCancelled ||
            !isEnabled(sourceId) ||
            response.uri.origin != uri.origin ||
            text.length > PublicSourceReader.maxBytes ||
            !RegExp(r'^WEBVTT(?:\s|$)').hasMatch(text)) {
          return null;
        }
        return text;
      }, sourceId: sourceId);
    } on SourceFailure {
      return null;
    }
  }

  /// Only interactive playback opts into a dynamic page. Keep this second
  /// attempt in the same cancellation scope as other work for this source.
  Future<HlsStreamSource> resolveForPlayback(
    SourceRoad road,
    int episode, {
    CancelToken? cancelToken,
    Future<String?> Function(Uri page, String agent, CancelToken cancel)?
    inspectPage,
  }) async {
    try {
      return await resolve(road, episode, cancelToken: cancelToken);
    } on SourceFailure catch (error) {
      if (inspectPage == null || error.issue != SourceIssue.unsupported) {
        rethrow;
      }
      final page = pageFor(road, episode);
      if (page == null) rethrow;
      final entry = _active(road.sourceId);
      if (!entry.isWebPage || entry.data['useNativePlayer'] == false) rethrow;
      return _run(cancelToken, resolveBudget, (token) async {
        final raw = await inspectPage(page, entry.agent, token);
        if (token.isCancelled || !isEnabled(entry.id)) throw _cancelled;
        if (raw == null || raw.isEmpty) throw unsupportedRule;
        final uri = publicSourceUri(raw, base: page);
        if (!isMediaUri(uri) ||
            RegExp(r'\.(?:mpd|ts)$', caseSensitive: false).hasMatch(uri.path)) {
          throw unsupportedRule;
        }
        await _reader.checkMedia(uri, token);
        return HlsStreamSource(
          id: road.id,
          name: '${entry.name} · ${road.name}',
          m3u8Url: uri.toString(),
          headers: {'User-Agent': entry.agent, 'Referer': '${page.origin}/'},
        );
      }, sourceId: entry.id);
    }
  }

  Future<HlsStreamSource> resolve(
    SourceRoad road,
    int episode, {
    CancelToken? cancelToken,
    bool hlsOnly = false,
  }) => _run(cancelToken, resolveBudget, (token) async {
    final entry = _active(road.sourceId);
    var url = road.episodes[episode];
    if (url == null) throw _missing;
    if (entry.format == SourceFormat.jsonApi) {
      await _waitForRequest(entry, token, resolveBudget);
      final media = await resolveJsonApiMedia(
        _reader,
        entry,
        road,
        url,
        token,
        hlsOnly: hlsOnly,
      );
      if (!isEnabled(road.sourceId)) throw _cancelled;
      return media;
    }
    if (url == freshLink) {
      final refreshed = await readSourceRoads(
        _reader,
        entry,
        SourceHit(
          sourceId: entry.id,
          title: road.title,
          reference: road.detailUrl,
        ),
        road.priority,
        token,
        refresh: true,
      );
      url = refreshed
          .where((r) => r.id == road.id)
          .firstOrNull
          ?.episodes[episode];
    }
    if (url == null) throw _missing;
    final media = await resolveSourceMedia(
      _reader,
      entry,
      road,
      publicSourceUri(url),
      token,
      hlsOnly: hlsOnly,
    );
    if (!isEnabled(road.sourceId)) throw _cancelled;
    return media;
  }, sourceId: road.sourceId);

  @override
  void dispose() {
    _closed = true;
    for (final token in _jobs.keys) {
      token.cancel();
    }
    _reader.close();
    super.dispose();
  }
}

class _Binding {
  const _Binding(this.sourceId, this.keyword, this.title, this.identity);
  final String sourceId, keyword, title, identity;
  factory _Binding.restore(JsonMap data) => _Binding(
    field(data['id']),
    field(data['keyword']),
    field(data['title']),
    field(data['item']),
  );
  JsonMap save() => {
    'id': sourceId,
    'keyword': keyword,
    'title': title,
    'item': identity,
  };
}
