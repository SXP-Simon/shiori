import 'dart:async';
import 'dart:convert';
import 'dart:io' show HttpDate;

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

/// Structured volume/chapter cutoff extracted from a MangaUpdates `anime.end`
/// string only when the value is unambiguous.
class AdaptationCutoffRange {
  const AdaptationCutoffRange({
    this.volume,
    this.chapter,
    this.suggestedNextVolume,
    this.suggestedNextChapter,
  });

  final int? volume;
  final int? chapter;
  final int? suggestedNextVolume;
  final int? suggestedNextChapter;

  bool get hasStructured => volume != null || chapter != null;
}

/// Parses an anime adaptation boundary string such as `"Vol 6, Chap 60"`,
/// `"Vol. 4"`, or `"Ch. 45"`.
///
/// Any range, decimal, list, qualifier (`~`, `?`, `partial`, `out of order`,
/// `skipped`, `original`, `;`, etc.) yields all `null` fields so callers
/// display the raw human text verbatim instead of guessing numbers.
AdaptationCutoffRange parseAdaptationCutoff(String raw) {
  final text = raw.trim();
  if (text.isEmpty) return const AdaptationCutoffRange();
  final lower = text.toLowerCase();
  if (_ambiguousNote.hasMatch(lower)) return const AdaptationCutoffRange();

  final full = _volAndChapPattern.firstMatch(text);
  if (full != null) {
    final vol = _positiveBoundedInt(full.group(1));
    final chap = _positiveBoundedInt(full.group(2));
    if (vol == null || chap == null) return const AdaptationCutoffRange();
    return AdaptationCutoffRange(
      volume: vol,
      chapter: chap,
      suggestedNextVolume: vol + 1,
      suggestedNextChapter: chap + 1,
    );
  }

  final rev = _chapAndVolPattern.firstMatch(text);
  if (rev != null) {
    final chap = _positiveBoundedInt(rev.group(1));
    final vol = _positiveBoundedInt(rev.group(2));
    if (vol == null || chap == null) return const AdaptationCutoffRange();
    return AdaptationCutoffRange(
      volume: vol,
      chapter: chap,
      suggestedNextVolume: vol + 1,
      suggestedNextChapter: chap + 1,
    );
  }

  final volOnly = _volOnlyPattern.firstMatch(text);
  if (volOnly != null) {
    final vol = _positiveBoundedInt(volOnly.group(1));
    if (vol == null) return const AdaptationCutoffRange();
    return AdaptationCutoffRange(volume: vol, suggestedNextVolume: vol + 1);
  }

  final chapOnly = _chapOnlyPattern.firstMatch(text);
  if (chapOnly != null) {
    final chap = _positiveBoundedInt(chapOnly.group(1));
    if (chap == null) return const AdaptationCutoffRange();
    return AdaptationCutoffRange(chapter: chap, suggestedNextChapter: chap + 1);
  }

  return const AdaptationCutoffRange();
}

final _ambiguousNote = RegExp(
  r'(out\s+of\s+order|partial|skip|omit|original|mix|etc|approx|around|'
  r'roughly|varies|various|plus|unknown|n/?a|tba|ongoing|ova|movie|special|'
  r'recap|filler|extra|bonus|epilogue|prologue|side|half|\band\b|\bor\b|\bto\b|'
  r'[-–—~/;?]|(?:\d\.\d))',
);

final _volAndChapPattern = RegExp(
  r'^\s*(?:vol(?:ume)?\.?\s*|v\s*)(\d+)\s*(?:,|\s)+\s*(?:chap(?:ter)?\.?\s*|ch\.?\s*|c\s*)(\d+)\s*$',
  caseSensitive: false,
);

final _chapAndVolPattern = RegExp(
  r'^\s*(?:chap(?:ter)?\.?\s*|ch\.?\s*|c\s*)(\d+)\s*(?:,|\s)+\s*(?:vol(?:ume)?\.?\s*|v\s*)(\d+)\s*$',
  caseSensitive: false,
);

final _volOnlyPattern = RegExp(
  r'^\s*(?:vol(?:ume)?\.?\s*|v\s*)(\d+)\s*$',
  caseSensitive: false,
);

final _chapOnlyPattern = RegExp(
  r'^\s*(?:chap(?:ter)?\.?\s*|ch\.?\s*|c\s*)(\d+)\s*$',
  caseSensitive: false,
);

int? _positiveBoundedInt(String? raw) {
  if (raw == null || raw.isEmpty) return null;
  final value = int.tryParse(raw);
  if (value == null || value <= 0 || value > 99999) return null;
  return value;
}

const _blockedGenres = <String>{'hentai', 'adult', 'smut'};
const _blockedContentRatings = <String>{
  'hentai',
  'adult',
  'smut',
  'erotica',
  '18+',
  'r18',
  'r-18',
  'rx',
};

/// Returns true if a MangaUpdates series record carries explicit adult/hentai
/// signals in its genres, type, content rating, or boolean flags.
///
/// Note: MangaUpdates `bayesian_rating` is a community review score (0..10),
/// not an age rating, so it is never used to classify adult content.
bool isAdultMangaUpdatesRecord(Map<String, dynamic> record) {
  for (final key in const ['adult', 'is_adult', 'isAdult', 'nsfw', 'r18']) {
    if (record[key] == true) return true;
  }

  final type = record['type']?.toString().trim().toLowerCase() ?? '';
  if (_blockedContentRatings.contains(type)) return true;

  for (final key in const ['content_rating', 'age_rating', 'rating_label']) {
    final value = record[key]?.toString().trim().toLowerCase() ?? '';
    if (_blockedContentRatings.contains(value)) return true;
  }

  final genres = record['genres'];
  if (genres is List) {
    for (final entry in genres) {
      final label = switch (entry) {
        String s => s,
        Map m => m['genre']?.toString() ?? m['name']?.toString() ?? '',
        _ => '',
      };
      if (_blockedGenres.contains(label.trim().toLowerCase())) return true;
    }
  }
  return false;
}

List<String> _extractGenres(Object? raw) {
  if (raw is! List) return const [];
  final out = <String>[];
  for (final item in raw) {
    final name = switch (item) {
      String s => s.trim(),
      Map m => (m['genre'] ?? m['name'] ?? '').toString().trim(),
      _ => '',
    };
    if (name.isNotEmpty) out.add(name);
  }
  return List.unmodifiable(out);
}

String _sanitizeMangaUpdatesUrl(Object? raw) {
  final text = raw?.toString().trim() ?? '';
  if (text.isEmpty) return '';
  final uri = Uri.tryParse(text);
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.userInfo.isNotEmpty ||
      (uri.host != 'www.mangaupdates.com' && uri.host != 'mangaupdates.com')) {
    return '';
  }
  return uri.toString();
}

double? _extractBayesianRating(Object? raw) {
  final value = switch (raw) {
    num n => n.toDouble(),
    String s => double.tryParse(s.trim()),
    _ => null,
  };
  if (value == null || !value.isFinite || value < 0 || value > 10) {
    return null;
  }
  return value;
}

/// One non-adult MangaUpdates source work entry with optional anime cutoff.
class AdaptationCutoffCandidate {
  const AdaptationCutoffCandidate({
    required this.seriesId,
    required this.title,
    this.url = '',
    this.type = '',
    this.year = '',
    this.bayesianRating,
    this.genres = const [],
    this.rawStart = '',
    this.rawEnd = '',
    this.endVolume,
    this.endChapter,
    this.suggestedNextVolume,
    this.suggestedNextChapter,
    this.fromCache = false,
    this.fetchedAt,
  });

  final int seriesId;
  final String title;
  final String url;
  final String type;
  final String year;
  final double? bayesianRating;
  final List<String> genres;
  final String rawStart;
  final String rawEnd;
  final int? endVolume;
  final int? endChapter;
  final int? suggestedNextVolume;
  final int? suggestedNextChapter;
  final bool fromCache;
  final DateTime? fetchedAt;

  bool get isLightNovel {
    final lower = type.toLowerCase();
    return lower.contains('novel');
  }

  bool get isManga {
    final lower = type.toLowerCase();
    return lower.contains('manga') ||
        lower.contains('manhwa') ||
        lower.contains('manhua');
  }

  bool get hasAnimeRange => rawStart.isNotEmpty || rawEnd.isNotEmpty;
  bool get hasStructuredEnd => endVolume != null || endChapter != null;

  AdaptationCutoffCandidate copyWith({bool? fromCache}) =>
      AdaptationCutoffCandidate(
        seriesId: seriesId,
        title: title,
        url: url,
        type: type,
        year: year,
        bayesianRating: bayesianRating,
        genres: genres,
        rawStart: rawStart,
        rawEnd: rawEnd,
        endVolume: endVolume,
        endChapter: endChapter,
        suggestedNextVolume: suggestedNextVolume,
        suggestedNextChapter: suggestedNextChapter,
        fromCache: fromCache ?? this.fromCache,
        fetchedAt: fetchedAt,
      );

  Map<String, dynamic> toJson() => {
    'series_id': seriesId,
    'title': title,
    if (url.isNotEmpty) 'url': url,
    if (type.isNotEmpty) 'type': type,
    if (year.isNotEmpty) 'year': year,
    if (bayesianRating != null) 'bayesian_rating': bayesianRating,
    if (genres.isNotEmpty) 'genres': genres,
    if (rawStart.isNotEmpty) 'raw_start': rawStart,
    if (rawEnd.isNotEmpty) 'raw_end': rawEnd,
    if (endVolume != null) 'end_volume': endVolume,
    if (endChapter != null) 'end_chapter': endChapter,
    if (suggestedNextVolume != null)
      'suggested_next_volume': suggestedNextVolume,
    if (suggestedNextChapter != null)
      'suggested_next_chapter': suggestedNextChapter,
    if (fetchedAt != null) 'fetched_at': fetchedAt!.toUtc().toIso8601String(),
  };

  static AdaptationCutoffCandidate? fromSeriesJson(
    Map<String, dynamic> json, {
    DateTime? fetchedAt,
    bool fromCache = false,
  }) {
    if (isAdultMangaUpdatesRecord(json)) return null;
    final rawId = json['series_id'];
    final seriesId = switch (rawId) {
      int n => n,
      String s => int.tryParse(s.trim()) ?? 0,
      _ => 0,
    };
    final title = (json['title'] ?? '').toString().trim();
    if (seriesId <= 0 || title.isEmpty) return null;

    final animeMap = json['anime'] is Map
        ? Map<String, dynamic>.from(json['anime'] as Map)
        : const <String, dynamic>{};
    final rawStart = (animeMap['start'] ?? json['raw_start'] ?? '')
        .toString()
        .trim();
    final rawEnd = (animeMap['end'] ?? json['raw_end'] ?? '').toString().trim();
    final parsedEnd = parseAdaptationCutoff(rawEnd);

    final parsedFetchedAt = fetchedAt ?? _parseDate(json['fetched_at']);
    return AdaptationCutoffCandidate(
      seriesId: seriesId,
      title: title,
      url: _sanitizeMangaUpdatesUrl(json['url']),
      type: (json['type'] ?? '').toString().trim(),
      year: (json['year'] ?? '').toString().trim(),
      bayesianRating: _extractBayesianRating(json['bayesian_rating']),
      genres: _extractGenres(json['genres']),
      rawStart: rawStart,
      rawEnd: rawEnd,
      endVolume: parsedEnd.volume,
      endChapter: parsedEnd.chapter,
      suggestedNextVolume: parsedEnd.suggestedNextVolume,
      suggestedNextChapter: parsedEnd.suggestedNextChapter,
      fromCache: fromCache,
      fetchedAt: parsedFetchedAt,
    );
  }
}

DateTime? _parseDate(Object? raw) {
  if (raw is! String || raw.trim().isEmpty) return null;
  return DateTime.tryParse(raw.trim())?.toUtc();
}

/// Result of an explicit on-demand MangaUpdates adaptation cutoff lookup.
class AdaptationCutoffResult {
  const AdaptationCutoffResult({
    required this.query,
    required this.candidates,
    required this.fetchedAt,
    this.fromCache = false,
  });

  final String query;
  final List<AdaptationCutoffCandidate> candidates;
  final DateTime fetchedAt;
  final bool fromCache;

  bool get isEmpty => candidates.isEmpty;
  AdaptationCutoffCandidate? get primary =>
      candidates.isEmpty ? null : candidates.first;

  String get rawStart => primary?.rawStart ?? '';
  String get rawEnd => primary?.rawEnd ?? '';
  int? get endVolume => primary?.endVolume;
  int? get endChapter => primary?.endChapter;
  int? get suggestedNextVolume => primary?.suggestedNextVolume;
  int? get suggestedNextChapter => primary?.suggestedNextChapter;

  Map<String, dynamic> toJson() => {
    'query': query,
    'fetched_at': fetchedAt.toUtc().toIso8601String(),
    'candidates': [for (final c in candidates) c.toJson()],
  };

  static AdaptationCutoffResult? fromCacheJson(Map<String, dynamic> json) {
    final query = (json['query'] ?? '').toString().trim();
    final fetchedAt = _parseDate(json['fetched_at']);
    final rawCandidates = json['candidates'];
    if (query.isEmpty || fetchedAt == null || rawCandidates is! List) {
      return null;
    }
    final candidates = <AdaptationCutoffCandidate>[];
    for (final item in rawCandidates) {
      if (item is! Map) continue;
      final parsed = AdaptationCutoffCandidate.fromSeriesJson(
        Map<String, dynamic>.from(item),
        fetchedAt: fetchedAt,
        fromCache: true,
      );
      if (parsed != null) candidates.add(parsed);
    }
    return AdaptationCutoffResult(
      query: query,
      candidates: List.unmodifiable(candidates),
      fetchedAt: fetchedAt,
      fromCache: true,
    );
  }
}

enum AdaptationCutoffErrorKind { rateLimited, network, invalidResponse }

class AdaptationCutoffException implements Exception {
  const AdaptationCutoffException(
    this.kind, {
    this.statusCode,
    this.retryAfter,
  });

  final AdaptationCutoffErrorKind kind;
  final int? statusCode;
  final DateTime? retryAfter;

  Duration? remainingCooldown(DateTime now) {
    final target = retryAfter;
    if (target == null) return null;
    final diff = target.difference(now);
    return diff.isNegative ? Duration.zero : diff;
  }

  @override
  String toString() =>
      'AdaptationCutoffException($kind, status=$statusCode, retryAfter=$retryAfter)';
}

/// On-demand MangaUpdates v1 client with adult filtering, HTTP 429 cooldown
/// handling, and a bounded 48-entry `SharedPreferences` cache.
///
/// This client never runs automatically; callers invoke [lookup] only after an
/// explicit user action.
class AdaptationCutoffClient {
  AdaptationCutoffClient({
    http.Client? client,
    Future<SharedPreferences> Function()? preferences,
    DateTime Function()? clock,
    this.timeout = const Duration(seconds: 12),
  }) : _client = client,
       _preferences = preferences ?? SharedPreferences.getInstance,
       _clock = clock ?? DateTime.now;

  static const String baseUrl = 'https://api.mangaupdates.com/v1';
  static const String cachePrefsKey = 'reading.adaptation_cutoff.v1';
  static const int maxCacheEntries = 48;
  static const int maxDetailFetches = 3;
  static const Duration defaultCooldown = Duration(seconds: 30);
  static const Duration maxCooldown = Duration(minutes: 15);
  static const String userAgent =
      'Shiori/0.0.9 (+https://github.com/SXP-Simon/shiori)';

  static final AdaptationCutoffClient shared = AdaptationCutoffClient();

  final http.Client? _client;
  final Future<SharedPreferences> Function() _preferences;
  final DateTime Function() _clock;
  final Duration timeout;

  DateTime? _cooldownUntil;

  DateTime get now => _clock().toUtc();

  /// Remaining rate-limit cooldown duration, or `null` when requests are open.
  Duration? get activeCooldown {
    final until = _cooldownUntil;
    if (until == null) return null;
    final diff = until.difference(now);
    if (diff <= Duration.zero) {
      _cooldownUntil = null;
      return null;
    }
    return diff;
  }

  static String normalizeQueryKey(String query) =>
      query.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

  Future<AdaptationCutoffResult?> readCached(String query) async {
    final key = normalizeQueryKey(query);
    if (key.isEmpty) return null;
    final map = await _loadCache();
    final raw = map[key];
    if (raw == null) return null;
    return AdaptationCutoffResult.fromCacheJson(raw);
  }

  /// Searches MangaUpdates v1 for [query], filters out adult/hentai entries,
  /// fetches details for up to [maxDetailFetches] candidates, and stores the
  /// result in the bounded local cache.
  Future<AdaptationCutoffResult> lookup(
    String query, {
    bool forceRefresh = false,
  }) async {
    final trimmed = query.trim();
    final key = normalizeQueryKey(trimmed);
    if (key.isEmpty) {
      return AdaptationCutoffResult(
        query: '',
        candidates: const [],
        fetchedAt: now,
      );
    }

    final cache = await _loadCache();
    if (!forceRefresh) {
      final hit = cache[key];
      final cached = hit == null
          ? null
          : AdaptationCutoffResult.fromCacheJson(hit);
      if (cached != null) {
        await _touchCache(cache, key, hit!);
        return cached;
      }
    }

    _ensureNotCoolingDown();

    final owned = _client == null;
    final httpClient = _client ?? http.Client();
    try {
      final searchResponse = await _send(
        () => httpClient.post(
          Uri.parse('$baseUrl/series/search'),
          headers: const {
            'Content-Type': 'application/json',
            'Accept': 'application/json',
            'User-Agent': userAgent,
          },
          body: jsonEncode({
            'search': trimmed,
            'perpage': 6,
            'exclude_genre': ['Hentai', 'Adult', 'Smut'],
          }),
        ),
      );
      _throwForStatus(searchResponse);
      final decodedSearch = _decodeJsonMap(searchResponse.body);
      final rawResults = decodedSearch['results'];
      final shortlisted = <Map<String, dynamic>>[];
      final seenIds = <int>{};
      if (rawResults is List) {
        for (final entry in rawResults) {
          if (entry is! Map) continue;
          final recordRaw = entry['record'];
          if (recordRaw is! Map) continue;
          final record = Map<String, dynamic>.from(recordRaw);
          if (isAdultMangaUpdatesRecord(record)) continue;
          final parsed = AdaptationCutoffCandidate.fromSeriesJson(record);
          if (parsed == null || !seenIds.add(parsed.seriesId)) continue;
          shortlisted.add(record);
          if (shortlisted.length >= maxDetailFetches) break;
        }
      }

      final fetchedAt = now;
      final candidates = <AdaptationCutoffCandidate>[];
      for (final record in shortlisted) {
        final rawId = record['series_id'];
        final id = rawId is int
            ? rawId
            : int.tryParse(rawId?.toString() ?? '') ?? 0;
        if (id <= 0) continue;

        final detailResponse = await _send(
          () => httpClient.get(
            Uri.parse('$baseUrl/series/$id'),
            headers: const {
              'Accept': 'application/json',
              'User-Agent': userAgent,
            },
          ),
        );
        if (detailResponse.statusCode == 404) continue;
        _throwForStatus(detailResponse);
        final detailJson = _decodeJsonMap(detailResponse.body);
        final candidate = AdaptationCutoffCandidate.fromSeriesJson(
          detailJson,
          fetchedAt: fetchedAt,
          fromCache: false,
        );
        if (candidate != null) candidates.add(candidate);
      }

      final result = AdaptationCutoffResult(
        query: trimmed,
        candidates: List.unmodifiable(candidates),
        fetchedAt: fetchedAt,
        fromCache: false,
      );
      cache.remove(key);
      cache[key] = result.toJson();
      await _persistCache(cache);
      return result;
    } finally {
      if (owned) httpClient.close();
    }
  }

  void _ensureNotCoolingDown() {
    final remaining = activeCooldown;
    if (remaining != null) {
      throw AdaptationCutoffException(
        AdaptationCutoffErrorKind.rateLimited,
        statusCode: 429,
        retryAfter: _cooldownUntil,
      );
    }
  }

  Future<http.Response> _send(Future<http.Response> Function() request) async {
    try {
      return await request().timeout(timeout);
    } on AdaptationCutoffException {
      rethrow;
    } catch (_) {
      throw const AdaptationCutoffException(AdaptationCutoffErrorKind.network);
    }
  }

  void _throwForStatus(http.Response response) {
    final code = response.statusCode;
    if (code >= 200 && code < 300) return;
    if (code == 429 ||
        (code == 503 &&
            _headerValue(response.headers, 'retry-after') != null)) {
      final delay = _parseRetryAfter(
        _headerValue(response.headers, 'retry-after'),
      );
      final until = now.add(delay);
      _cooldownUntil = until;
      throw AdaptationCutoffException(
        AdaptationCutoffErrorKind.rateLimited,
        statusCode: code,
        retryAfter: until,
      );
    }
    throw AdaptationCutoffException(
      AdaptationCutoffErrorKind.network,
      statusCode: code,
    );
  }

  String? _headerValue(Map<String, String> headers, String target) {
    for (final entry in headers.entries) {
      if (entry.key.toLowerCase() == target) return entry.value;
    }
    return null;
  }

  Duration _parseRetryAfter(String? raw) {
    if (raw == null || raw.trim().isEmpty) return defaultCooldown;
    final trimmed = raw.trim();
    final seconds = int.tryParse(trimmed);
    if (seconds != null) {
      if (seconds <= 0) return const Duration(seconds: 1);
      final d = Duration(seconds: seconds);
      return d > maxCooldown ? maxCooldown : d;
    }
    try {
      final target = HttpDate.parse(trimmed).toUtc();
      final diff = target.difference(now);
      if (diff <= Duration.zero) return const Duration(seconds: 1);
      return diff > maxCooldown ? maxCooldown : diff;
    } catch (_) {
      return defaultCooldown;
    }
  }

  Map<String, dynamic> _decodeJsonMap(String body) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map<String, dynamic>) return decoded;
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (_) {
      // Handled below as invalidResponse.
    }
    throw const AdaptationCutoffException(
      AdaptationCutoffErrorKind.invalidResponse,
    );
  }

  Future<Map<String, Map<String, dynamic>>> _loadCache() async {
    final prefs = await _preferences();
    final raw = prefs.getString(cachePrefsKey);
    if (raw == null || raw.isEmpty) return {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return {};
      final out = <String, Map<String, dynamic>>{};
      for (final entry in decoded.entries) {
        final key = entry.key.toString();
        final value = entry.value;
        if (key.isEmpty || value is! Map) continue;
        out[key] = Map<String, dynamic>.from(value);
      }
      return out;
    } catch (_) {
      return {};
    }
  }

  Future<void> _touchCache(
    Map<String, Map<String, dynamic>> cache,
    String key,
    Map<String, dynamic> value,
  ) async {
    cache.remove(key);
    cache[key] = value;
    await _persistCache(cache);
  }

  Future<void> _persistCache(Map<String, Map<String, dynamic>> cache) async {
    while (cache.length > maxCacheEntries) {
      cache.remove(cache.keys.first);
    }
    final prefs = await _preferences();
    await prefs.setString(cachePrefsKey, jsonEncode(cache));
  }
}
