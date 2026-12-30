import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shiori/data/bangumi/bangumi_client.dart';
import 'package:shiori/data/bangumi_bridge.dart';
import 'package:shiori/data/title_index.dart';

typedef BangumiWeek = Map<int, List<BangumiSubject>>;
typedef BangumiRecord = ({
  BangumiSubject subject,
  List<BangumiEpisode> episodes,
});
typedef SuggestedShows = ({List<String> tags, List<BangumiSubject> items});

/// Small, disposable copies of public content only. No cookies, watch URLs,
/// comments, account details, or token-protected responses are persisted here.
class PublicCatalogCache {
  PublicCatalogCache({Future<Directory> Function()? root})
    : _root = root ?? getApplicationCacheDirectory;
  final Future<Directory> Function() _root;
  late Future<void> _writing = Future.value();

  /// Let cold-start tests close a cache directory only after the last rename.
  @visibleForTesting
  Future<void> get pendingWrites => _writing;

  static const _limit = 768 * 1024;
  Future<Directory> get _dir async =>
      Directory('${(await _root()).path}/shiori_bgm_v1');

  Future<Map<String, dynamic>?> read(int id) async {
    try {
      final path = File('${(await _dir).path}/$id.json');
      if (await path.length() > _limit) return null;
      return jsonDecode(await path.readAsString()) as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }

  Future<void> write(int id, Map<String, dynamic> data) {
    return _writing = _writing.then((_) async {
      try {
        final payload = utf8.encode(jsonEncode(data));
        if (payload.length > _limit) return;
        final dir = await _dir;
        await dir.create(recursive: true);
        final file = File('${dir.path}/$id.json');
        final temp = File('${file.path}.part');
        await temp.writeAsBytes(payload);
        await temp.rename(file.path);
        final entries = <(File, FileStat)>[];
        await for (final f in dir.list(followLinks: false)) {
          if (f is File &&
              RegExp(r'^[1-9]\d*\.json$').hasMatch(f.uri.pathSegments.last)) {
            entries.add((f, await f.stat()));
          }
        }
        entries.sort((a, b) => b.$2.modified.compareTo(a.$2.modified));
        int kept = 0, bytes = 0;
        for (final (f, stat) in entries) {
          if (++kept > 40 || (bytes += stat.size) > 4 * 1024 * 1024) {
            await f.delete();
          }
        }
      } catch (_) {
        // The cache is strictly optional. Read-only and full disks are valid.
      }
    });
  }
}

List<BangumiSubject> _shows(Object? v) => v is List
    ? v
          .whereType<BangumiJson>()
          .map(BangumiSubject.fromJson)
          .where(
            (s) =>
                s.id > 0 &&
                s.type == 2 &&
                !s.nsfw &&
                !s.locked &&
                s.title.isNotEmpty,
          )
          .toList()
    : [];

class BangumiCatalog extends ChangeNotifier {
  BangumiCatalog(this.client, {TitleIndex? index, PublicCatalogCache? cache})
    : index = index ?? TitleIndex(),
      cache = cache ?? PublicCatalogCache();
  final BangumiClient client;
  final TitleIndex index;
  final PublicCatalogCache cache;

  BangumiWeek _week = const {}, _local = const {};
  BangumiWeek get calendar => _week.isEmpty ? _local : _week;
  bool get bundledWeek => _week.isEmpty && _local.isNotEmpty;
  List<BangumiSubject> trending = const [];
  bool weekLoading = false, trendingLoading = false;
  bool get loading => weekLoading || trendingLoading;
  bool weekOffline = false, trendingOffline = false;
  bool get offline => weekOffline || trendingOffline;
  bool get empty => trending.isEmpty && calendar.values.every((v) => v.isEmpty);
  bool _disposed = false;
  DateTime? lastUpdated;
  Future<void>? _refreshing;
  bool _readHome = false;
  Timer? _previewTimer;
  bool _pendingSave = false;
  final _subjects = <int, BangumiSubject>{};
  final _episodes = <int, List<BangumiEpisode>>{};
  final _fetched = <int, DateTime>{};
  final _checkedMissing = <int, DateTime>{};
  final _pending = <int, Future<BangumiRecord>>{};

  // Episode checks must not rebuild Home and the calendar for every show.
  final _recordVersion = ValueNotifier(0);
  Listenable get recordChanges => _recordVersion;

  @override
  void dispose() {
    _disposed = true;
    _previewTimer?.cancel();
    _recordVersion.dispose();
    super.dispose();
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  Future<void> prepareTitles() async {
    await index.prepare();
    _changed();
  }

  Future<void> refresh() {
    if (_disposed) return Future.value();
    if (_refreshing case final pending?) return pending;
    weekLoading = trendingLoading = true;
    final pending = _refreshing = _load().whenComplete(
      () => _refreshing = null,
    );
    _changed();
    return pending;
  }

  Future<void> _load() async {
    final restored = _readHome ? Future<void>.value() : _restoreHome();
    _readHome = true;
    await Future.wait([_loadWeek(restored), _loadTrending(restored)]);
  }

  // A disk snapshot can fill a gap but must never hold up either request
  // or replace data that has already arrived from Bangumi.
  Future<void> _restoreHome() async {
    try {
      final v = await cache.read(0).timeout(const Duration(seconds: 1));
      if (_disposed || v == null) return;
      final days = v['days'];
      if (_week.isEmpty && days is Map) {
        final saved = {
          for (var i = 1; i <= 7; i++)
            if (days['$i'] is List) i: _shows(days['$i']),
        };
        if (saved.values.any((d) => d.isNotEmpty)) _week = saved;
      }
      if (trending.isEmpty) trending = _shows(v['top']);
      lastUpdated = DateTime.tryParse(v['at'] as String? ?? '');
      if (!empty) _changed();
    } catch (_) {
      // A missing or incompatible snapshot is optional.
    }
  }

  // Save each successful section with its last known counterpart. Never
  // freeze a date-dependent bundled schedule into the public snapshot.
  Future<void> _saveHome(Future<void> restored) async {
    _pendingSave = true;
    await restored;
    if (_disposed || !_pendingSave) return;
    _pendingSave = false;
    if (!loading && !offline) lastUpdated = DateTime.now();
    unawaited(
      cache.write(0, {
        'days': {
          for (final e in _week.entries)
            '${e.key}': [for (final s in e.value) s.toJson()],
        },
        'top': [for (final s in trending) s.toJson()],
        'at': lastUpdated?.toIso8601String(),
      }),
    );
  }

  Future<void> _previewWeek() async {
    try {
      final days = await index.week(DateTime.now());
      if (_disposed || _week.isNotEmpty) return;
      _local = days;
      _changed();
    } catch (_) {
      // A missing local index must not interfere with online results.
    }
  }

  Future<void> _loadWeek(Future<void> restored) async {
    // Only unpack the title index on slow or failed cold starts.
    late final preview = _previewWeek();
    if (_week.isEmpty) {
      _previewTimer = Timer(const Duration(milliseconds: 500), () {
        if (_week.isEmpty && !_disposed) unawaited(preview);
      });
    }
    try {
      final days = await client.calendar();
      if (days.values.every((d) => d.isEmpty)) throw StateError('Empty week');
      _week = days;
      _local = const {};
      weekOffline = false;
    } catch (_) {
      weekOffline = true;
      await restored;
      if (_week.isEmpty && !_disposed) await preview;
    } finally {
      _previewTimer?.cancel();
      weekLoading = false;
      _changed();
    }
    if (!weekOffline) await _saveHome(restored);
  }

  Future<void> _loadTrending(Future<void> restored) async {
    try {
      final data = await client.trending();
      if (data.items.isEmpty) throw StateError('Empty chart');
      trending = data.items;
      trendingOffline = false;
    } catch (_) {
      trendingOffline = true;
    }
    trendingLoading = false;
    _changed();
    if (!trendingOffline) await _saveHome(restored);
  }

  BangumiRecord? memory(int id) {
    final value = _subjects[id];
    return value == null
        ? null
        : (subject: value, episodes: _episodes[id] ?? const []);
  }

  Future<BangumiRecord?> cached(int id) async {
    if (memory(id) case final BangumiRecord hit) return hit;
    final v = await cache.read(id);
    try {
      if (v == null) return null;
      final s = BangumiSubject.fromJson(v['subject'] as BangumiJson);
      if (s.id != id ||
          (!client.allowNsfw && s.nsfw) ||
          s.locked ||
          s.title.isEmpty) {
        return null;
      }
      final e = (v['episodes'] as List)
          .whereType<BangumiJson>()
          .map((m) => BangumiEpisode.fromJson(m))
          .where((e) => e.id > 0 && e.subjectId == id)
          .toList();
      return memory(id) ?? (subject: s, episodes: e);
    } catch (_) {
      return null;
    }
  }

  Future<BangumiRecord> fetch(
    int id, {
    bool force = false,
    ValueChanged<BangumiSubject>? onSubject,
  }) async {
    final recent = _fetched[id], hit = memory(id);
    if (!force &&
        recent != null &&
        hit != null &&
        DateTime.now().difference(recent) < const Duration(minutes: 4)) {
      return hit;
    }
    return _pending[id] ??= _fetch(id, onSubject).whenComplete(() {
      _pending.remove(id);
    });
  }

  Future<BangumiRecord> _fetch(
    int id,
    ValueChanged<BangumiSubject>? onSubject,
  ) async {
    // A manual Up next refresh may finish while an older detail request
    // is pending. Keep its complete record, including on a late failure.
    final previous = _episodes[id];
    BangumiRecord? refreshed() =>
        identical(previous, _episodes[id]) ? null : memory(id);
    final subject = await client.subject(id);
    if (refreshed() case final current?) return current;
    onSubject?.call(subject);
    try {
      final episodes = subject.type == 2
          ? await client.episodes(id)
          : const <BangumiEpisode>[];
      return refreshed() ?? remember(subject, episodes);
    } catch (_) {
      // A large episode list may fail after the metadata is already usable.
      // Retain the previous complete episode list for offline playback.
      final local = await cached(id);
      if (refreshed() case final current?) return current;
      _remember(subject);
      _fetched.remove(id);
      if (local != null) _episodes[id] = local.episodes;
      rethrow;
    }
  }

  void _remember(BangumiSubject subject) {
    _subjects.remove(subject.id);
    _subjects[subject.id] = subject;
    while (_subjects.length > 12) {
      final key = _subjects.keys.first;
      _subjects.remove(key);
      _episodes.remove(key);
      _fetched.remove(key);
      _checkedMissing.remove(key);
    }
  }

  BangumiRecord remember(
    BangumiSubject subject,
    List<BangumiEpisode> episodes,
  ) {
    final id = subject.id;
    _remember(subject);
    _episodes[id] = List.unmodifiable(episodes);
    _fetched[id] = DateTime.now();
    if (!subject.nsfw && !subject.locked) {
      unawaited(
        cache.write(id, {
          'subject': subject.toJson(),
          'episodes': [for (final e in episodes) e.toJson()],
        }),
      );
    }
    if (!_disposed) _recordVersion.value++;
    return (subject: subject, episodes: _episodes[id]!);
  }

  /// Metadata for discussion and tracking is refreshed independently of
  /// playback. A locally saved file never has to wait for this lookup.
  Future<BangumiRecord?> playbackInfo(int id, {int number = 0}) async {
    final local = await cached(id);
    final now = DateTime.now();
    final checked = _checkedMissing[id];
    // A new episode can appear during the normal four-minute cache window.
    // Coalesce player and detail requests and bound misses to once a minute.
    final checkMissing =
        number > 0 &&
        local != null &&
        (checked == null ||
            now.difference(checked) >= const Duration(minutes: 1)) &&
        !playbackEpisodes(id, local.episodes).containsKey(number);
    if (checkMissing) {
      _checkedMissing[id] = now;
      if (_checkedMissing.length > 12) {
        _checkedMissing.remove(_checkedMissing.keys.first);
      }
    }
    try {
      return await (_pending[id] ?? fetch(id, force: checkMissing));
    } catch (_) {
      return memory(id) ?? local;
    }
  }

  Future<BangumiEpisode?> exactEpisode(int id, int number, String url) async {
    if (bangumiWatch(url)?.episode == 0) return null;
    return linkedEpisode(
      id,
      (await playbackInfo(id, number: number))?.episodes ?? const [],
      number,
      url,
    );
  }

  static final _broadTag = RegExp(
    r'^\d{4}|[,，]|^(TV|剧场版|日本|动画|OVA|原创|漫画改|轻小说改|小说改|游戏改|漫改|日漫|日本动画)$',
    caseSensitive: false,
  );

  Future<SuggestedShows> similar(
    BangumiSubject subject, {
    bool loadMissingTags = false,
    Set<int> exclude = const {},
  }) async {
    const empty = (tags: <String>[], items: <BangumiSubject>[]);
    if (subject.id <= 0 || subject.nsfw || subject.locked) return empty;
    // The exclusions stay on this device. A full shelf of already collected
    // titles should still allow a tag lookup when finding new shows.
    List<BangumiSubject> candidates(List<BangumiSubject> rows) {
      final seen = {subject.id};
      return rows
          .where(
            (s) =>
                s.type == subject.type &&
                s.id > 0 &&
                !s.nsfw &&
                !s.locked &&
                !exclude.contains(s.id) &&
                seen.add(s.id),
          )
          .take(12)
          .toList();
    }

    Object? error;
    try {
      final items = candidates(await client.recommendations(subject));
      if (items.isNotEmpty) return (tags: const <String>[], items: items);
    } catch (e) {
      if (e is BangumiError && const {401, 403, 429}.contains(e.status)) {
        rethrow;
      }
      error = e;
    }

    // Compact collection rows may have no public tags. Only expand a selected
    // title when public results have no new matches. Never use personal tags or
    // start a second episode lookup in the player.
    var source = subject;
    if (loadMissingTags && subject.tags.isEmpty && error == null) {
      source =
          (await cached(subject.id))?.subject ??
          await client.subject(subject.id);
      if (source.id != subject.id ||
          source.type != subject.type ||
          source.locked ||
          source.nsfw) {
        return empty;
      }
    }

    final tags = source.tags
        .map((value) => value.trim())
        .where((t) => t.isNotEmpty && t.length <= 32 && !_broadTag.hasMatch(t))
        .toSet()
        .take(2)
        .toList();
    if (tags.isEmpty && error != null) throw error;

    // Two specific tags narrow very broad hit lists. Relax only an empty
    // result, including the case where the sole match is the subject itself.
    for (var n = tags.length; n > 0; n--) {
      final filter = tags.take(n).toList();
      final data = await client.search(
        '',
        type: subject.type,
        tags: filter,
        sort: 'heat',
      );
      final items = candidates(data.items);
      if (items.isNotEmpty) return (tags: filter, items: items);
    }
    return empty;
  }
}
