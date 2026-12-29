import 'dart:isolate' show IsolateSpawnException;

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show compute, kIsWeb;

import 'package:shiori/data/nine_anime/nine_anime_parser.dart';
import 'package:shiori/models/anime_models.dart';

/// HTTP client for scraping https://9anime.ms with mobile Chrome User-Agent,
/// 15s connect/receive timeouts, and 1 automatic retry on transient errors.
class NineAnimeClient {
  NineAnimeClient({Dio? dio, NineAnimeParser? parser})
    : _dio = dio ?? _createDefaultDio(),
      _customParser = parser;

  static const String baseUrl = NineAnimeParser.baseUrl;

  static const String mobileUserAgent =
      'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/124.0.0.0 Mobile Safari/537.36';

  final Dio _dio;
  final NineAnimeParser? _customParser;
  NineAnimeParser get _parser => _customParser ?? const NineAnimeParser();

  static Dio _createDefaultDio() {
    return Dio(
      BaseOptions(
        baseUrl: baseUrl,
        connectTimeout: const Duration(seconds: 15),
        receiveTimeout: const Duration(seconds: 15),
        responseType: ResponseType.plain,
        followRedirects: true,
        maxRedirects: 5,
        headers: const {
          'User-Agent': mobileUserAgent,
          'Accept':
              'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
          'Accept-Language': 'en-US,en;q=0.9',
        },
      ),
    );
  }

  Future<HomeFeed> fetchHome() async {
    final response = await _getWithRetry('$baseUrl/home');
    final html = response.data ?? '';
    // Avoid spawning an isolate for small responses. Injected parsers can
    // depend on state that must remain on the caller's isolate.
    if (_customParser != null || kIsWeb || html.length < 16 * 1024) {
      return _parser.parseHomeHtml(html);
    }
    try {
      return await compute(_parseHome, html, debugLabel: 'Shiori.parseHome');
    } on IsolateSpawnException {
      return _parser.parseHomeHtml(html);
    }
  }

  // Send only the HTML to the worker. Keep Dio and its native resources here.
  static HomeFeed _parseHome(String html) =>
      const NineAnimeParser().parseHomeHtml(html);

  Future<List<ScheduleEntry>> fetchSchedule(DateTime jstDate) async {
    final dateJst = _formatDate(jstDate);
    try {
      final response = await _getWithRetry(
        '$baseUrl/api/schedule',
        queryParameters: {'date': dateJst},
        headers: const {
          'X-Requested-With': 'XMLHttpRequest',
          'Accept': 'application/json, text/plain, */*',
          'Referer': '$baseUrl/schedule',
        },
      );
      final body = (response.data ?? '').trim();
      if (body.startsWith('[') || body.startsWith('{')) {
        return _parser.parseScheduleJson(body, dateJst);
      }
    } catch (_) {
      // Fall through to HTML schedule fallback.
    }

    final fallback = await _getWithRetry('$baseUrl/schedule');
    return _parser.parseScheduleHtml(fallback.data ?? '', dateJst);
  }

  Future<List<AnimeCardItem>> search(String query, {int page = 1}) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const [];
    final params = <String, dynamic>{'q': trimmed, if (page > 1) 'page': page};
    final response = await _getWithRetry(
      '$baseUrl/search',
      queryParameters: params,
    );
    return _parser.parseCardListHtml(response.data ?? '');
  }

  Future<List<AnimeCardItem>> browse(BrowseFilter filter) async {
    final queryPairs = <String>[];
    void addParam(String key, String value) {
      if (value.trim().isEmpty) return;
      queryPairs.add(
        '${Uri.encodeQueryComponent(key)}=${Uri.encodeQueryComponent(value.trim())}',
      );
    }

    addParam('q', filter.query);
    addParam('type', filter.type);
    addParam('status', filter.status);
    addParam('language', filter.language);
    addParam('year', filter.year);
    addParam('season', filter.season);
    addParam('sort', filter.sort);
    for (final g in filter.genres) {
      addParam('genres[]', g);
    }
    if (filter.page > 1) {
      addParam('page', '${filter.page}');
    }

    final url = queryPairs.isEmpty
        ? '$baseUrl/browse'
        : '$baseUrl/browse?${queryPairs.join('&')}';
    final response = await _getWithRetry(url);
    final html = response.data ?? '';
    if (_customParser != null || kIsWeb || html.length < 16 * 1024) {
      return _parser.parseCardListHtml(html);
    }
    try {
      return await compute(
        _parseBrowse,
        html,
        debugLabel: 'Shiori.parseBrowse',
      );
    } on IsolateSpawnException {
      return _parser.parseCardListHtml(html);
    }
  }

  static List<AnimeCardItem> _parseBrowse(String html) =>
      const NineAnimeParser().parseCardListHtml(html);

  Future<String> fetchRandomAnimeUrl() async {
    final response = await _getWithRetry('$baseUrl/random');
    final finalUri = response.realUri;
    if (finalUri.path.contains('/info/')) {
      return finalUri.toString();
    }
    // Check canonical or og:url fallback if redirect stayed on /random.
    final html = response.data ?? '';
    final canonical = RegExp(
      r'''<link[^>]+rel=["']canonical["'][^>]+href=["']([^"']+)["']''',
      caseSensitive: false,
    ).firstMatch(html);
    if (canonical != null) {
      return NineAnimeParser.resolveUrl(canonical.group(1)!);
    }
    return finalUri.toString();
  }

  Future<AnimeDetail> fetchDetail(String infoUrl) async {
    final resolved = NineAnimeParser.resolveUrl(infoUrl);
    final response = await _getWithRetry(resolved);
    return _parser.parseDetailHtml(response.data ?? '', resolved);
  }

  Future<Response<String>> _getWithRetry(
    String url, {
    Map<String, dynamic>? queryParameters,
    Map<String, String>? headers,
  }) async {
    Object? lastError;
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        return await _dio.get<String>(
          url,
          queryParameters: queryParameters,
          options: Options(
            responseType: ResponseType.plain,
            headers: {'User-Agent': mobileUserAgent, ...?headers},
          ),
        );
      } on DioException catch (e) {
        lastError = e;
        final isTransient =
            e.type == DioExceptionType.connectionTimeout ||
            e.type == DioExceptionType.receiveTimeout ||
            e.type == DioExceptionType.sendTimeout ||
            e.type == DioExceptionType.connectionError ||
            (e.response?.statusCode != null && e.response!.statusCode! >= 500);
        if (!isTransient || attempt == 1) rethrow;
        await Future<void>.delayed(const Duration(milliseconds: 450));
      }
    }
    throw lastError ?? StateError('Request failed for $url');
  }

  static String _formatDate(DateTime dt) {
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }
}
