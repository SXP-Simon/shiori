import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/data/reading/mangaupdates_client.dart';
import 'package:shiori/data/reading/reading_title.dart';

/// Persisted pointer to the last MangaUpdates series a reader opened for a book.
class MangaUpdatesInspection {
  const MangaUpdatesInspection({
    required this.seriesId,
    required this.title,
    this.type = '',
    this.year = '',
    required this.updatedAtMs,
  });

  final int seriesId;
  final String title;
  final String type;
  final String year;
  final int updatedAtMs;

  Map<String, dynamic> toJson() => {
    'seriesId': seriesId,
    'title': title,
    if (type.isNotEmpty) 'type': type,
    if (year.isNotEmpty) 'year': year,
    'updatedAtMs': updatedAtMs,
  };

  static MangaUpdatesInspection? fromJson(Object? raw) {
    if (raw is! Map<String, dynamic>) return null;
    final id = raw['seriesId'];
    final title = raw['title'];
    final updated = raw['updatedAtMs'];
    if (id is! int || id <= 0) return null;
    if (title is! String || title.trim().isEmpty) return null;
    if (updated is! int || updated < 0) return null;
    final type = raw['type'];
    final year = raw['year'];
    return MangaUpdatesInspection(
      seriesId: id,
      title: _clip(title, 240),
      type: type is String ? _clip(type, 80) : '',
      year: year is String ? _clip(year, 32) : '',
      updatedAtMs: updated,
    );
  }

  static String _clip(String value, int maxLength) {
    final trimmed = value.trim();
    return trimmed.length <= maxLength
        ? trimmed
        : trimmed.substring(0, maxLength);
  }
}

/// Bounded local cache of last-inspected MangaUpdates series IDs per book key.
class MangaUpdatesHistory {
  MangaUpdatesHistory({DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  static const String storageKey = 'shiori.reading.mangaupdates_history.v1';
  static const int maxEntries = 32;

  final DateTime Function() _clock;

  /// Stable, non-sensitive local lookup key for a [ReadingTitle].
  static String bookKeyFor(ReadingTitle title) {
    final prefix = title.animeHint ? 'anime' : 'book';
    if (title.bangumiId != null && title.bangumiId! > 0) {
      return '$prefix:bgm:${title.bangumiId}';
    }
    if (title.aniListId != null && title.aniListId! > 0) {
      return '$prefix:al:${title.aniListId}';
    }
    if (title.malId != null && title.malId! > 0) {
      return '$prefix:mal:${title.malId}';
    }
    final normalized = title.names.isEmpty
        ? title.name.trim().toLowerCase()
        : title.names.first.trim().toLowerCase();
    final digest = sha256.convert(utf8.encode(normalized)).toString();
    return '$prefix:t:${digest.substring(0, 16)}';
  }

  Future<Map<String, MangaUpdatesInspection>> loadAll() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(storageKey);
    if (raw == null || raw.isEmpty) return const {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return const {};
      final entries = <String, MangaUpdatesInspection>{};
      for (final pair in decoded.entries) {
        if (pair.key.isEmpty || pair.key.length > 80) continue;
        final item = MangaUpdatesInspection.fromJson(pair.value);
        if (item != null) entries[pair.key] = item;
      }
      return _capped(entries);
    } on FormatException {
      return const {};
    }
  }

  Future<MangaUpdatesInspection?> lookup(String bookKey) async {
    if (bookKey.isEmpty) return null;
    final all = await loadAll();
    return all[bookKey];
  }

  Future<void> record(String bookKey, MangaUpdatesSeries series) async {
    if (bookKey.isEmpty || bookKey.length > 80 || series.seriesId <= 0) return;
    final current = Map<String, MangaUpdatesInspection>.from(await loadAll());
    current[bookKey] = MangaUpdatesInspection(
      seriesId: series.seriesId,
      title: series.title,
      type: series.type,
      year: series.year,
      updatedAtMs: _clock().millisecondsSinceEpoch,
    );
    await _save(current);
  }

  Future<void> remove(String bookKey) async {
    if (bookKey.isEmpty) return;
    final current = Map<String, MangaUpdatesInspection>.from(await loadAll());
    if (current.remove(bookKey) == null) return;
    await _save(current);
  }

  Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(storageKey);
  }

  Future<void> _save(Map<String, MangaUpdatesInspection> map) async {
    final prefs = await SharedPreferences.getInstance();
    final trimmed = _capped(map);
    if (trimmed.isEmpty) {
      await prefs.remove(storageKey);
      return;
    }
    await prefs.setString(
      storageKey,
      jsonEncode({
        for (final entry in trimmed.entries) entry.key: entry.value.toJson(),
      }),
    );
  }

  Map<String, MangaUpdatesInspection> _capped(
    Map<String, MangaUpdatesInspection> map,
  ) {
    final sorted = map.entries.toList()
      ..sort((a, b) => b.value.updatedAtMs.compareTo(a.value.updatedAtMs));
    return {
      for (final entry in sorted.take(maxEntries)) entry.key: entry.value,
    };
  }
}
