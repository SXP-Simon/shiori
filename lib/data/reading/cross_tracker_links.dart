import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A user-confirmed 1:1 pairing between a Bangumi book subject (`type == 1`)
/// and an AniList manga/light-novel media entry (`AniListKind.manga`).
///
/// Anime pairings stay in `TitleIndex` (`bangumi-data`) and must never be
/// stored here.
class CrossTrackerBookLink {
  const CrossTrackerBookLink({
    required this.bangumiBookId,
    required this.aniListMangaId,
    this.bangumiTitle = '',
    this.aniListTitle = '',
    required this.updatedAt,
  });

  final int bangumiBookId;
  final int aniListMangaId;
  final String bangumiTitle;
  final String aniListTitle;
  final DateTime updatedAt;

  Map<String, dynamic> toJson() => {
    'bangumi_book_id': bangumiBookId,
    'anilist_manga_id': aniListMangaId,
    if (bangumiTitle.isNotEmpty) 'bangumi_title': bangumiTitle,
    if (aniListTitle.isNotEmpty) 'anilist_title': aniListTitle,
    'updated_at': updatedAt.toUtc().toIso8601String(),
  };

  static CrossTrackerBookLink? fromJson(Map<String, dynamic> json) {
    final bgmId = _asPositiveInt(json['bangumi_book_id']);
    final alId = _asPositiveInt(json['anilist_manga_id']);
    final rawDate = json['updated_at'];
    final updatedAt = rawDate is String
        ? DateTime.tryParse(rawDate.trim())?.toUtc()
        : null;
    if (bgmId == null || alId == null || updatedAt == null) return null;
    return CrossTrackerBookLink(
      bangumiBookId: bgmId,
      aniListMangaId: alId,
      bangumiTitle: (json['bangumi_title'] ?? '').toString().trim(),
      aniListTitle: (json['anilist_title'] ?? '').toString().trim(),
      updatedAt: updatedAt,
    );
  }
}

int? _asPositiveInt(Object? raw) {
  final value = switch (raw) {
    int n => n,
    String s => int.tryParse(s.trim()),
    _ => null,
  };
  if (value == null || value <= 0 || value > 0x7fffffff) return null;
  return value;
}

/// Parses a strictly valid book subject ID from raw digits (ASCII or fullwidth)
/// or a matching Bangumi / AniList book URL.
///
/// Rejects anime AniList URLs (`/anime/...`), decimals, separators, newlines,
/// and extra trailing text so book pairings never accidentally link an anime.
int? parseCrossTrackerBookId(String input, {required bool isBangumi}) {
  final raw = input.trim();
  if (raw.isEmpty || raw.contains('\n') || raw.contains('\r')) return null;

  // Direct nonnegative digits (accepting ASCII 0-9 and fullwidth ０-９).
  var allDigits = true;
  var numeric = 0;
  for (var i = 0; i < raw.length; i++) {
    final code = raw.codeUnitAt(i);
    final digit = code - (code >= 0xff10 ? 0xff10 : 0x30);
    if (digit < 0 || digit > 9) {
      allDigits = false;
      break;
    }
    numeric = numeric * 10 + digit;
    if (numeric > 0x7fffffff) return null;
  }
  if (allDigits) return numeric > 0 ? numeric : null;

  final uri = Uri.tryParse(raw);
  if (uri == null ||
      (uri.scheme != 'https' && uri.scheme != 'http') ||
      uri.userInfo.isNotEmpty) {
    return null;
  }
  final host = uri.host.toLowerCase();
  final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
  if (isBangumi) {
    if (host != 'bgm.tv' &&
        host != 'bangumi.tv' &&
        host != 'chii.in' &&
        host != 'www.bgm.tv' &&
        host != 'www.bangumi.tv') {
      return null;
    }
    if (segments.length >= 2 && segments[0] == 'subject') {
      return _asPositiveInt(segments[1]);
    }
    return null;
  }

  if (host != 'anilist.co' && host != 'www.anilist.co') return null;
  // Strictly accept /manga/{id}; never treat /anime/{id} as a book link.
  if (segments.length >= 2 && segments[0] == 'manga') {
    return _asPositiveInt(segments[1]);
  }
  return null;
}

/// Bounded `SharedPreferences` store (`sync.cross_tracker_book_links.v1`,
/// max 256 pairs) mapping `bangumiBookId <-> aniListMangaId`.
class CrossTrackerBookLinks extends ChangeNotifier {
  CrossTrackerBookLinks({
    Future<SharedPreferences> Function()? preferences,
    DateTime Function()? clock,
  }) : _preferences = preferences ?? SharedPreferences.getInstance,
       _clock = clock ?? DateTime.now;

  static const String prefsKey = 'sync.cross_tracker_book_links.v1';
  static const int maxPairs = 256;

  static final CrossTrackerBookLinks shared = CrossTrackerBookLinks();

  final Future<SharedPreferences> Function() _preferences;
  final DateTime Function() _clock;

  Future<List<CrossTrackerBookLink>> all() async =>
      List.unmodifiable(await _load());

  Future<CrossTrackerBookLink?> findByBangumi(int bangumiBookId) async {
    if (bangumiBookId <= 0) return null;
    final items = await _load();
    for (final item in items.reversed) {
      if (item.bangumiBookId == bangumiBookId) return item;
    }
    return null;
  }

  Future<CrossTrackerBookLink?> findByAniList(int aniListMangaId) async {
    if (aniListMangaId <= 0) return null;
    final items = await _load();
    for (final item in items.reversed) {
      if (item.aniListMangaId == aniListMangaId) return item;
    }
    return null;
  }

  /// Stores a strict 1:1 link between [bangumiBookId] and [aniListMangaId],
  /// replacing any conflicting older mapping for either ID and evicting the
  /// oldest pairs beyond [maxPairs].
  Future<CrossTrackerBookLink> pair({
    required int bangumiBookId,
    required int aniListMangaId,
    String bangumiTitle = '',
    String aniListTitle = '',
  }) async {
    if (bangumiBookId <= 0 || aniListMangaId <= 0) {
      throw ArgumentError('Both book IDs must be positive integers.');
    }
    final items = await _load();
    items.removeWhere(
      (link) =>
          link.bangumiBookId == bangumiBookId ||
          link.aniListMangaId == aniListMangaId,
    );
    final created = CrossTrackerBookLink(
      bangumiBookId: bangumiBookId,
      aniListMangaId: aniListMangaId,
      bangumiTitle: bangumiTitle.trim(),
      aniListTitle: aniListTitle.trim(),
      updatedAt: _clock().toUtc(),
    );
    items.add(created);
    await _save(items);
    notifyListeners();
    return created;
  }

  Future<void> unpairByBangumi(int bangumiBookId) async {
    if (bangumiBookId <= 0) return;
    final items = await _load();
    final before = items.length;
    items.removeWhere((link) => link.bangumiBookId == bangumiBookId);
    if (items.length == before) return;
    await _save(items);
    notifyListeners();
  }

  Future<void> unpairByAniList(int aniListMangaId) async {
    if (aniListMangaId <= 0) return;
    final items = await _load();
    final before = items.length;
    items.removeWhere((link) => link.aniListMangaId == aniListMangaId);
    if (items.length == before) return;
    await _save(items);
    notifyListeners();
  }

  Future<List<CrossTrackerBookLink>> _load() async {
    final prefs = await _preferences();
    final raw = prefs.getString(prefsKey);
    if (raw == null || raw.isEmpty) return [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return [];
      final out = <CrossTrackerBookLink>[];
      final usedBgm = <int>{};
      final usedAl = <int>{};
      // Read newest-first so any duplicate legacy rows keep the latest entry.
      for (final item in decoded.reversed) {
        if (item is! Map) continue;
        final parsed = CrossTrackerBookLink.fromJson(
          Map<String, dynamic>.from(item),
        );
        if (parsed == null) continue;
        if (usedBgm.contains(parsed.bangumiBookId) ||
            usedAl.contains(parsed.aniListMangaId)) {
          continue;
        }
        usedBgm.add(parsed.bangumiBookId);
        usedAl.add(parsed.aniListMangaId);
        out.add(parsed);
        if (out.length >= maxPairs) break;
      }
      return out.reversed.toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> _save(List<CrossTrackerBookLink> items) async {
    final bounded = items.length <= maxPairs
        ? items
        : items.sublist(items.length - maxPairs);
    final prefs = await _preferences();
    await prefs.setString(
      prefsKey,
      jsonEncode([for (final item in bounded) item.toJson()]),
    );
  }
}
