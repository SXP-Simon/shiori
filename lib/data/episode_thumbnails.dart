import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:ech_http/ech_http.dart';
import 'package:http/http.dart' as http;

import 'package:shiori/models/episode_thumbnail_settings.dart';

export 'package:shiori/models/episode_thumbnail_settings.dart';

/// Configurable episode thumbnail resolver that always prioritizes AniList
/// `streamingEpisodes` first, then optionally fills missing episodes from a
/// user-selected third-party service (`api.ani.zip` or user-supplied TMDB API).
///
/// When [EpisodeThumbnailSettings.enabled] is `false`, zero network requests
/// are issued and an empty map is returned immediately.
///
/// `api.ani.zip` sits behind Cloudflare and natively advertises ECH (`HTTPS`
/// DNS records). When direct HTTPS fails and no mock client is injected, the
/// resolver automatically falls back to an ECH handshake via AliDNS DoH.
///
/// Only positive integer main episode keys and `https://` URLs are accepted.
class EpisodeThumbnailService {
  EpisodeThumbnailService({
    Dio? aniZipDio,
    Dio? tmdbDio,
    Future<Map<String, dynamic>?> Function(Uri uri)? aniZipEchGet,
  }) : _aniZipDio =
           aniZipDio ??
           Dio(
             BaseOptions(
               baseUrl: 'https://api.ani.zip',
               connectTimeout: const Duration(seconds: 6),
               receiveTimeout: const Duration(seconds: 8),
               headers: const {'User-Agent': 'SXP-Simon/shiori'},
             ),
           ),
       _tmdbDio =
           tmdbDio ??
           Dio(
             BaseOptions(
               baseUrl: 'https://api.themoviedb.org/3',
               connectTimeout: const Duration(seconds: 6),
               receiveTimeout: const Duration(seconds: 8),
               headers: const {'User-Agent': 'SXP-Simon/shiori'},
             ),
           ),
       _aniZipEchGet = aniZipEchGet,
       _allowDefaultEch = aniZipDio == null;

  final Dio _aniZipDio;
  final Dio _tmdbDio;
  final Future<Map<String, dynamic>?> Function(Uri uri)? _aniZipEchGet;
  final bool _allowDefaultEch;
  http.Client? _echClient;

  static final EpisodeThumbnailService shared = EpisodeThumbnailService();

  final Map<String, Map<int, String>> _cache = {};
  final Map<String, Future<Map<int, String>>> _inflight = {};

  /// Clears all cached thumbnail lookups (call when user changes provider or
  /// disables episode stills).
  void clearCache() {
    _cache.clear();
  }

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

  /// Parses `episodes` JSON returned by TMDB `GET /tv/{id}/season/{season}`.
  static Map<int, String> parseTmdbSeasonEpisodes(Object? raw) {
    if (raw is! List) return const {};
    final out = <int, String>{};
    for (final entry in raw) {
      if (entry is! Map) continue;
      final numRaw = entry['episode_number'];
      final number = numRaw is int ? numRaw : int.tryParse('${numRaw ?? ''}');
      if (number == null || number <= 0) continue;
      final path = (entry['still_path'] ?? '').toString().trim();
      if (!path.startsWith('/')) continue;
      out[number] = 'https://image.tmdb.org/t/p/w500$path';
    }
    return out.isEmpty ? const {} : Map.unmodifiable(out);
  }

  /// Picks the best TV series result from TMDB `/search/tv` for an anime.
  static int? pickBestTmdbTvId(Object? results, {int? year}) {
    if (results is! List || results.isEmpty) return null;
    int? bestId;
    var bestScore = -1;
    for (final item in results) {
      if (item is! Map) continue;
      final idRaw = item['id'];
      final id = idRaw is int ? idRaw : int.tryParse('${idRaw ?? ''}');
      if (id == null || id <= 0) continue;
      var score = 0;
      final genres = item['genre_ids'];
      if (genres is List && genres.contains(16)) score += 40;
      final lang = (item['original_language'] ?? '').toString().toLowerCase();
      if (lang == 'ja') score += 30;
      if (year != null && year > 1900) {
        final date = (item['first_air_date'] ?? '').toString();
        final match = RegExp(r'^(\d{4})').firstMatch(date);
        final itemYear = match == null ? null : int.tryParse(match.group(1)!);
        if (itemYear == year) {
          score += 25;
        } else if (itemYear != null && (itemYear - year).abs() <= 1) {
          score += 10;
        }
      }
      if (score > bestScore) {
        bestScore = score;
        bestId = id;
      }
    }
    return bestId;
  }

  /// Returns `true` if [apiKey] looks like a TMDB v4 Bearer JWT token.
  static bool isBearerToken(String apiKey) {
    final trimmed = apiKey.trim();
    return trimmed.startsWith('eyJ') && trimmed.contains('.');
  }

  /// Verifies a user-supplied TMDB v3 API key or v4 Read Access Token via
  /// `GET /3/configuration`.
  Future<bool> testTmdbKey(String apiKey) async {
    final key = apiKey.trim();
    if (key.isEmpty) return false;
    try {
      final resp = await _tmdbDio.get<Map<String, dynamic>>(
        '/configuration',
        queryParameters: isBearerToken(key) ? null : {'api_key': key},
        options: isBearerToken(key)
            ? Options(headers: {'Authorization': 'Bearer $key'})
            : null,
      );
      return (resp.statusCode ?? 0) >= 200 && (resp.statusCode ?? 0) < 300;
    } catch (_) {
      return false;
    }
  }

  /// Resolves episode thumbnails with **AniList first** priority:
  /// 1. If `!settings.enabled`, returns `const {}` with zero network calls.
  /// 2. Starts from [existing] (e.g. AniList `streamingEpisodes` already loaded).
  /// 3. Queries [fetchAniList] FIRST when [existing] is empty (or incomplete).
  /// 4. Only if [settings.usesThirdParty] and episodes are still missing,
  ///    queries the configured third-party provider (`aniZip` or `tmdb`) and
  ///    merges **without overwriting** any AniList entries.
  Future<Map<int, String>> fetch({
    EpisodeThumbnailSettings settings = const EpisodeThumbnailSettings(),
    int? aniListId,
    int? malId,
    String? title,
    int? year,
    int? expectedEpisodes,
    Map<int, String> existing = const {},
    Future<Map<int, String>> Function()? fetchAniList,
  }) {
    if (!settings.enabled) return Future.value(const {});

    final validAl = (aniListId != null && aniListId > 0) ? aniListId : null;
    final validMal = (malId != null && malId > 0) ? malId : null;
    final cleanTitle = title?.trim() ?? '';

    final key =
        '${settings.cacheKey}|al:${validAl ?? 0}|mal:${validMal ?? 0}'
        '|t:${cleanTitle.toLowerCase()}|y:${year ?? 0}';
    final cached = _cache[key];
    if (cached != null) {
      return Future.value(_merge(existing, cached));
    }

    return _inflight.putIfAbsent(key, () async {
      try {
        // 1. AniList FIRST.
        var merged = Map<int, String>.from(existing);
        if (merged.isEmpty && fetchAniList != null && validAl != null) {
          try {
            merged = Map<int, String>.from(
              _merge(merged, await fetchAniList()),
            );
          } catch (_) {
            // Optional enrichment only.
          }
        }

        // Check whether a third-party fallback is actually needed.
        final needsMore =
            merged.isEmpty ||
            expectedEpisodes == null ||
            merged.length < expectedEpisodes;

        // 2. Third-party fallback (never overwrites AniList entries).
        if (needsMore && settings.usesThirdParty) {
          Map<int, String> extra = const {};
          switch (settings.provider) {
            case EpisodeThumbnailProvider.none:
              extra = const {};
            case EpisodeThumbnailProvider.aniZip:
              if (validAl != null || validMal != null) {
                extra = await _fetchAniZip(
                  aniListId: validAl,
                  malId: validMal,
                );
              }
            case EpisodeThumbnailProvider.tmdb:
              if (cleanTitle.isNotEmpty && settings.hasTmdbKey) {
                extra = await _fetchTmdb(
                  title: cleanTitle,
                  year: year,
                  apiKey: settings.tmdbApiKey.trim(),
                );
              }
          }
          merged = Map<int, String>.from(_merge(merged, extra));
        }

        final result = merged.isEmpty
            ? const <int, String>{}
            : Map<int, String>.unmodifiable(merged);
        if (result.isNotEmpty) {
          if (_cache.length >= 250) {
            _cache.remove(_cache.keys.first);
          }
          _cache[key] = result;
        }
        return result;
      } finally {
        _inflight.remove(key);
      }
    });
  }

  Future<Map<int, String>> _fetchAniZip({int? aniListId, int? malId}) async {
    final query = <String, dynamic>{
      if (aniListId != null) 'anilist_id': aniListId else 'mal_id': malId,
    };
    try {
      final resp = await _aniZipDio.get<Map<String, dynamic>>(
        '/mappings',
        queryParameters: query,
      );
      final data = resp.data;
      if (data != null) {
        return parseAniZipEpisodes(data['episodes']);
      }
    } catch (_) {
      // Direct fetch failed — try Cloudflare ECH fallback for api.ani.zip.
      final uri = Uri.https(
        'api.ani.zip',
        '/mappings',
        query.map((k, v) => MapEntry(k, '$v')),
      );
      final data = await _fetchAniZipViaEch(uri);
      if (data != null) {
        return parseAniZipEpisodes(data['episodes']);
      }
    }
    return const {};
  }

  Future<Map<String, dynamic>?> _fetchAniZipViaEch(Uri uri) async {
    if (_aniZipEchGet != null) {
      try {
        return await _aniZipEchGet(uri);
      } catch (_) {
        return null;
      }
    }
    if (!_allowDefaultEch || Platform.environment.containsKey('FLUTTER_TEST')) {
      return null;
    }
    try {
      final client = _echClient ??= EchClient(
        connectTimeout: const Duration(milliseconds: 2500),
        timeout: const Duration(seconds: 10),
        maxConcurrentRequests: 6,
        resolver: DohEchResolver(
          client: http.Client(),
          endpoint: Uri.https('dns.alidns.com', '/resolve'),
          hosts: const {'api.ani.zip'},
        ),
      );
      final resp = await client.get(
        uri,
        headers: const {'User-Agent': 'SXP-Simon/shiori'},
      );
      if (resp.statusCode >= 200 && resp.statusCode < 300) {
        final decoded = jsonDecode(resp.body);
        if (decoded is Map<String, dynamic>) return decoded;
      }
    } catch (_) {
      // Optional enrichment only; silently ignore if ECH is unavailable.
    }
    return null;
  }

  Future<Map<int, String>> _fetchTmdb({
    required String title,
    int? year,
    required String apiKey,
  }) async {
    final bearer = isBearerToken(apiKey);
    final options = bearer
        ? Options(headers: {'Authorization': 'Bearer $apiKey'})
        : null;
    try {
      final searchResp = await _tmdbDio.get<Map<String, dynamic>>(
        '/search/tv',
        queryParameters: {
          if (!bearer) 'api_key': apiKey,
          'query': title,
          if (year != null && year > 1900) 'first_air_date_year': year,
          'include_adult': false,
        },
        options: options,
      );
      var tvId = pickBestTmdbTvId(searchResp.data?['results'], year: year);
      if (tvId == null && year != null) {
        final retryResp = await _tmdbDio.get<Map<String, dynamic>>(
          '/search/tv',
          queryParameters: {
            if (!bearer) 'api_key': apiKey,
            'query': title,
            'include_adult': false,
          },
          options: options,
        );
        tvId = pickBestTmdbTvId(retryResp.data?['results'], year: year);
      }
      if (tvId == null) return const {};

      final seasonResp = await _tmdbDio.get<Map<String, dynamic>>(
        '/tv/$tvId/season/1',
        queryParameters: {if (!bearer) 'api_key': apiKey},
        options: options,
      );
      return parseTmdbSeasonEpisodes(seasonResp.data?['episodes']);
    } catch (_) {
      // Optional enrichment only; invalid keys or rate limits stay silent.
    }
    return const {};
  }

  /// Merges [extra] into [base] while guaranteeing entries in [base] (AniList)
  /// always win on episode number collisions.
  static Map<int, String> _merge(
    Map<int, String> base,
    Map<int, String> extra,
  ) {
    if (base.isEmpty) return extra;
    if (extra.isEmpty) return base;
    return Map.unmodifiable({...extra, ...base});
  }
}
