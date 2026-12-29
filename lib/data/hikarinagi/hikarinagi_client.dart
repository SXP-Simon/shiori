import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shiori/data/hikarinagi/hikarinagi_models.dart';

/// Client for the Hikarinagi Open API v4 (`https://api.hikarinagi.org`).
///
/// Guarantees:
/// - `followRedirects = false` on every request carrying `Authorization`.
/// - Unwraps `{"success": true, "data": ...}` envelopes.
/// - Follows `404 WIKI_RESOURCE_MERGED` with `details.merged_into` at most once.
/// - Uses single-flight refresh only for expired tokens; stops immediately on
///   `401 AUTH_TOKEN_INVALID` or revoked tokens without retrying in a loop.
/// - Parses `429 COMMON_RATE_LIMITED` + `Retry-After` + `X-RateLimit-*`.
/// - Filters `nsfw == true` entries and exposes only conservativesafe image URLs.
class HikarinagiClient {
  HikarinagiClient({
    http.Client? httpClient,
    Uri? baseUri,
    this.tokenProvider,
    this.onRefreshToken,
    this.onAuthInvalid,
    DateTime Function()? clock,
  }) : _http = httpClient ?? http.Client(),
       _ownsClient = httpClient == null,
       baseUri = baseUri ?? Uri.parse('https://api.hikarinagi.org'),
       _clock = clock ?? DateTime.now;

  final http.Client _http;
  final bool _ownsClient;
  final Uri baseUri;
  final DateTime Function() _clock;

  Future<String?> Function()? tokenProvider;
  Future<String?> Function(String failedToken)? onRefreshToken;
  VoidCallback? onAuthInvalid;

  HikarinagiRateLimit? _lastRateLimit;
  HikarinagiRateLimit? get lastRateLimit => _lastRateLimit;

  Future<String?>? _refreshFlight;

  Future<String?> _refreshSingleFlight(String failedToken) {
    final active = _refreshFlight;
    if (active != null) return active;
    final callback = onRefreshToken;
    if (callback == null) return Future.value(null);
    late final Future<String?> created;
    created = callback(failedToken).whenComplete(() {
      if (identical(_refreshFlight, created)) {
        _refreshFlight = null;
      }
    });
    _refreshFlight = created;
    return created;
  }

  /// Finds entries by external site ID (`BANGUMI`, `ISBN`, etc.).
  Future<CatalogLookupDto> lookup({
    required HikarinagiLookupSite site,
    required List<String> values,
    HikarinagiEntryType? type,
  }) async {
    final cleaned = [
      for (final v in values)
        if (v.trim().isNotEmpty) v.trim(),
    ];
    if (cleaned.isEmpty) return const CatalogLookupDto();
    final batch = cleaned.length > 50 ? cleaned.sublist(0, 50) : cleaned;
    final data = await sendJson(
      'GET',
      '/v4/lookup',
      query: {
        'site': site.apiValue,
        'values': batch.join(','),
        if (type != null) 'type': type.apiValue,
      },
    );
    return CatalogLookupDto.fromJson(data);
  }

  /// Keyword search across catalog entries. Automatically strips `nsfw == true`.
  Future<CatalogSearchPageDto> search({
    required String query,
    List<HikarinagiEntryType>? types,
    int page = 1,
    int pageSize = 20,
  }) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const CatalogSearchPageDto();
    final data = await sendJson(
      'GET',
      '/v4/search',
      query: {
        'q': trimmed.length > 100 ? trimmed.substring(0, 100) : trimmed,
        if (types != null && types.isNotEmpty)
          'types': types.map((t) => t.apiValue).join(','),
        'page': '${page < 1 ? 1 : page}',
        'page_size': '${pageSize.clamp(1, 100)}',
      },
    );
    return CatalogSearchPageDto.fromJson(data);
  }

  Future<CatalogLightNovelDto> lightNovel(int id) async {
    final data = await _getWorkWithMerge('/v4/light-novels', id);
    final dto = CatalogLightNovelDto.fromJson(data);
    _assertSafeWork(dto.nsfw);
    return dto;
  }

  Future<List<CatalogVolumeItemDto>> lightNovelVolumes(int id) async {
    final data = await _getWorkWithMerge(
      '/v4/light-novels',
      id,
      suffix: '/volumes',
    );
    return _parseVolumes(data);
  }

  Future<CatalogMangaDto> manga(int id) async {
    final data = await _getWorkWithMerge('/v4/mangas', id);
    final dto = CatalogMangaDto.fromJson(data);
    _assertSafeWork(dto.nsfw);
    return dto;
  }

  Future<List<CatalogVolumeItemDto>> mangaVolumes(int id) async {
    final data = await _getWorkWithMerge('/v4/mangas', id, suffix: '/volumes');
    return _parseVolumes(data);
  }

  Future<CatalogGalgameDto> galgame(int id) async {
    final data = await _getWorkWithMerge('/v4/galgames', id);
    final dto = CatalogGalgameDto.fromJson(data);
    _assertSafeWork(dto.nsfw);
    return dto;
  }

  Future<CatalogVolumeDto> volume(HikarinagiEntryType type, int id) async {
    assert(type.isVolume);
    final basePath = '/v4/${type.routeSegment}';
    final data = await _getWorkWithMerge(basePath, id);
    final dto = CatalogVolumeDto.fromJson(data);
    if (dto.series?.nsfw == true) _assertSafeWork(true);
    return dto;
  }

  Future<HikarinagiWorkDetail> work(HikarinagiEntryType type, int id) async {
    return switch (type) {
      HikarinagiEntryType.lightNovel => lightNovel(id),
      HikarinagiEntryType.manga => manga(id),
      HikarinagiEntryType.galgame => galgame(id),
      _ => throw ArgumentError.value(type, 'type', 'Expected a work type'),
    };
  }

  void _assertSafeWork(bool nsfw) {
    if (nsfw) {
      throw const HikarinagiApiError(
        statusCode: 451,
        code: 'SHIORI_NSFW_FILTERED',
        message: 'NSFW content is filtered by Shiori.',
      );
    }
  }

  List<CatalogVolumeItemDto> _parseVolumes(Object? data) {
    final items = data is Map ? data['items'] : null;
    if (items is! List) return const [];
    return CatalogVolumeItemDto.sortVolumes([
      for (final raw in items) CatalogVolumeItemDto.fromJson(raw),
    ]);
  }

  Future<Object?> _getWorkWithMerge(
    String prefix,
    int id, {
    String suffix = '',
    bool allowMergeFollow = true,
  }) async {
    try {
      return await sendJson('GET', '$prefix/$id$suffix');
    } on HikarinagiApiError catch (error) {
      if (allowMergeFollow &&
          error.isMerged &&
          error.mergedIntoId != null &&
          error.mergedIntoId != id) {
        return _getWorkWithMerge(
          prefix,
          error.mergedIntoId!,
          suffix: suffix,
          allowMergeFollow: false,
        );
      }
      rethrow;
    }
  }

  /// Sends an authenticated JSON request with `followRedirects = false` and
  /// unwraps the v4 `{"success": ..., "data": ...}` envelope.
  Future<Object?> sendJson(
    String method,
    String path, {
    Map<String, String>? query,
    Map<String, Object?>? body,
    bool allowRefresh = true,
    String? overrideToken,
  }) async {
    final uri = baseUri.replace(
      path: path,
      queryParameters: (query != null && query.isNotEmpty) ? query : null,
    );
    final token = overrideToken ?? await tokenProvider?.call();
    final request = http.Request(method, uri)..followRedirects = false;
    request.headers['Accept'] = 'application/json';
    if (token != null && token.isNotEmpty) {
      request.headers['Authorization'] = 'Bearer $token';
    }
    if (body != null) {
      request.headers['Content-Type'] = 'application/json; charset=utf-8';
      request.body = jsonEncode(body);
    }

    final streamed = await _http.send(request);
    final response = await http.Response.fromStream(streamed);
    final rateLimit = HikarinagiRateLimit.fromHeaders(
      response.headers,
      now: _clock(),
    );
    if (rateLimit != null) _lastRateLimit = rateLimit;

    if (response.statusCode == 204) return null;

    Object? decoded;
    if (response.body.isNotEmpty) {
      try {
        decoded = jsonDecode(response.body);
      } catch (_) {
        decoded = null;
      }
    }

    if (response.statusCode >= 200 && response.statusCode < 300) {
      if (decoded is Map) {
        final success = decoded['success'];
        if (success == true) {
          return decoded['data'];
        }
        if (success == false) {
          throw HikarinagiApiError.fromResponse(
            statusCode: response.statusCode,
            decodedBody: decoded,
            rateLimit: rateLimit,
          );
        }
      }
      return decoded;
    }

    final error = HikarinagiApiError.fromResponse(
      statusCode: response.statusCode,
      decodedBody: decoded,
      rateLimit: rateLimit,
    );

    if (response.statusCode == 401) {
      if (error.isTokenExpired &&
          allowRefresh &&
          token != null &&
          token.isNotEmpty &&
          onRefreshToken != null) {
        final refreshed = await _refreshSingleFlight(token);
        if (refreshed != null && refreshed.isNotEmpty) {
          return sendJson(
            method,
            path,
            query: query,
            body: body,
            allowRefresh: false,
            overrideToken: refreshed,
          );
        }
      }
      // Never loop on AUTH_TOKEN_INVALID, revoked tokens, or failed refresh.
      onAuthInvalid?.call();
    }

    throw error;
  }

  void dispose() {
    if (_ownsClient) _http.close();
  }
}
