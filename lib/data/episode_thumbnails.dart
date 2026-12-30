import 'package:dio/dio.dart';

/// Public episode thumbnail resolver backed by `api.ani.zip` (aggregating
/// TheTVDB/TMDB/AniDB/MAL/AniList episode stills with no API key) with optional
/// AniList `streamingEpisodes` fallback for missing episodes.
///
/// Only anonymous catalogue IDs (`anilist_id` / `mal_id`) are sent, and only
/// `https://` image URLs for positive integer main episode keys are accepted.
class EpisodeThumbnailService {
  EpisodeThumbnailService({Dio? dio})
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              baseUrl: 'https://api.ani.zip',
              connectTimeout: const Duration(seconds: 6),
              receiveTimeout: const Duration(seconds: 8),
              headers: const {'User-Agent': 'SXP-Simon/shiori'},
            ),
          );

  final Dio _dio;
  static final EpisodeThumbnailService shared = EpisodeThumbnailService();

  static final Map<String, Map<int, String>> _cache = {};
  static final Map<String, Future<Map<int, String>>> _inflight = {};

  /// Parses `episodes` JSON returned by `https://api.ani.zip/mappings`.
  /// Strictly keeps positive integer keys (`"1"`, `"2"`, ...) and `https://`
  /// image URLs so specials like `"S1"` never shift onto main episodes.
  static Map<int, String> parseAniZipEpisodes(Object? raw) {
    if (raw is! Map) return const {};
    final out = <int, String>{};
    for (final entry in raw.entries) {
      final key = entry.key.toString().trim();
      final number = int.tryParse(key);
      if (number == null || number <= 0) continue;
      final value = entry.value;
      if (value is! Map) continue;
      final image = (value['image'] ?? '').toString().trim();
      if (image.startsWith('https://')) {
        out[number] = image;
      }
    }
    return out.isEmpty ? const {} : Map.unmodifiable(out);
  }

  /// Fetch episode thumbnails for an anime using `aniListId` and/or `malId`.
  /// Merges [fallback] results for any episode numbers not covered by ani.zip.
  Future<Map<int, String>> fetch({
    int? aniListId,
    int? malId,
    Map<int, String> existing = const {},
    Future<Map<int, String>> Function()? fallback,
  }) {
    final validAl = (aniListId != null && aniListId > 0) ? aniListId : null;
    final validMal = (malId != null && malId > 0) ? malId : null;
    if (validAl == null && validMal == null) {
      return fallback != null ? fallback() : Future.value(existing);
    }
    final key = 'al:${validAl ?? 0}|mal:${validMal ?? 0}';
    final cached = _cache[key];
    if (cached != null) {
      return Future.value(_merge(existing, cached));
    }
    return _inflight.putIfAbsent(key, () async {
      try {
        Map<int, String> primary = const {};
        try {
          final resp = await _dio.get<Map<String, dynamic>>(
            '/mappings',
            queryParameters: {
              if (validAl != null)
                'anilist_id': validAl
              else
                'mal_id': validMal,
            },
          );
          final data = resp.data;
          if (data != null) {
            primary = parseAniZipEpisodes(data['episodes']);
          }
        } catch (_) {
          // Silently fall back to AniList streamingEpisodes below.
        }

        var merged = _merge(existing, primary);
        if (merged.isEmpty && fallback != null) {
          try {
            merged = _merge(merged, await fallback());
          } catch (_) {
            // Optional enrichment only.
          }
        }
        if (merged.isNotEmpty) {
          if (_cache.length >= 250) {
            _cache.remove(_cache.keys.first);
          }
          _cache[key] = merged;
        }
        return merged;
      } finally {
        _inflight.remove(key);
      }
    });
  }

  static Map<int, String> _merge(
    Map<int, String> base,
    Map<int, String> extra,
  ) {
    if (base.isEmpty) return extra;
    if (extra.isEmpty) return base;
    return Map.unmodifiable({...extra, ...base});
  }
}
