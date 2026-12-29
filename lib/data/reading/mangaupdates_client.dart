import 'dart:async';
import 'dart:convert';
import 'dart:io' show HttpDate;
import 'dart:typed_data';

import 'package:html/parser.dart' as html;
import 'package:http/http.dart' as http;
import 'package:shiori/data/reading/reading_title.dart';

enum MangaUpdatesErrorKind {
  invalidQuery,
  rateLimited,
  tooLarge,
  notFound,
  restricted,
  network,
  badResponse,
}

class MangaUpdatesError implements Exception {
  const MangaUpdatesError(
    this.kind,
    this.zhMessage,
    this.enMessage, {
    this.retryAfterSeconds,
    this.statusCode,
  });

  final MangaUpdatesErrorKind kind;
  final String zhMessage;
  final String enMessage;
  final int? retryAfterSeconds;
  final int? statusCode;

  String localized(bool isChinese) => isChinese ? zhMessage : enMessage;

  @override
  String toString() => enMessage;
}

class MangaUpdatesAnimeRange {
  const MangaUpdatesAnimeRange({this.start = '', this.end = ''});

  final String start;
  final String end;

  bool get isEmpty => start.isEmpty && end.isEmpty;
  bool get isNotEmpty => !isEmpty;
}

class MangaUpdatesPublisher {
  const MangaUpdatesPublisher({
    required this.name,
    this.type = '',
    this.url = '',
  });

  final String name;
  final String type;
  final String url;
}

class MangaUpdatesSearchResult {
  const MangaUpdatesSearchResult({
    required this.seriesId,
    required this.title,
    this.url = '',
    this.type = '',
    this.year = '',
    this.description = '',
    this.genres = const [],
  });

  final int seriesId;
  final String title;
  final String url;
  final String type;
  final String year;
  final String description;
  final List<String> genres;
}

class MangaUpdatesSeries {
  const MangaUpdatesSeries({
    required this.seriesId,
    required this.title,
    this.url = '',
    this.type = '',
    this.year = '',
    this.status = '',
    this.latestChapter = '',
    this.anime = const MangaUpdatesAnimeRange(),
    this.genres = const [],
    this.associatedTitles = const [],
    this.publishers = const [],
    this.description = '',
  });

  final int seriesId;
  final String title;
  final String url;
  final String type;
  final String year;
  final String status;
  final String latestChapter;
  final MangaUpdatesAnimeRange anime;
  final List<String> genres;
  final List<String> associatedTitles;
  final List<MangaUpdatesPublisher> publishers;
  final String description;
}

class _CacheEntry<T> {
  const _CacheEntry(this.value, this.expiresAt);
  final T value;
  final DateTime expiresAt;
}

/// Public read-only client for MangaUpdates API v1.
///
/// Requests are sent only on explicit user demand, bounded to 1 MiB, never
/// follow redirects, never retry in the background, and filter adult genres
/// and unsafe URLs before returning results.
class MangaUpdatesClient {
  MangaUpdatesClient({
    http.Client? client,
    this.timeout = const Duration(seconds: 20),
    this.cacheTtl = const Duration(minutes: 5),
    DateTime Function()? clock,
  }) : _client = client ?? http.Client(),
       _ownsClient = client == null,
       _clock = clock ?? DateTime.now;

  static const String baseUrl = 'https://api.mangaupdates.com/v1';
  static const int maxResponseBytes = 1024 * 1024;
  static const int maxResults = 10;
  static const int maxCacheEntries = 48;
  static const int maxDescriptionLength = 2000;

  static const Set<String> _blockedGenres = {
    'adult',
    'hentai',
    'smut',
    'erotica',
    'doujinshi',
  };

  static const Set<String> _officialPublisherHosts = {
    'www.mangaupdates.com',
    'bookwalker.jp',
    'global.bookwalker.jp',
    'kodansha.us',
    'www.viz.com',
    'viz.com',
    'yenpress.com',
    'www.yenpress.com',
    'sevenseasentertainment.com',
    'www.sevenseasentertainment.com',
    'j-novel.club',
    'www.shueisha.co.jp',
    'mangaplus.shueisha.co.jp',
    'www.kadokawa.co.jp',
    'comic-walker.com',
    'www.square-enix.co.jp',
    'magazine.jp.square-enix.com',
    'www.shogakukan.co.jp',
    'www.hakusensha.co.jp',
    'www.akita-shoten.co.jp',
  };

  static final RegExp _seriesPathPattern = RegExp(
    r'^/series/[A-Za-z0-9_-]+(?:/[A-Za-z0-9_%-]+)?/?$',
  );
  static final RegExp _controlChars = RegExp(
    r'[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]',
  );
  static final RegExp _allControlChars = RegExp(r'[\x00-\x1f\x7f]');
  static final RegExp _breakTag = RegExp(r'<br\s*/?>', caseSensitive: false);
  static final RegExp _adultGenreHint = RegExp(
    r'(?:^|\b)(?:18\+|r-?18|nsfw|adult|hentai|smut|erotica|doujinshi)(?:\b|$)',
    caseSensitive: false,
  );

  final http.Client _client;
  final bool _ownsClient;
  final Duration timeout;
  final Duration cacheTtl;
  final DateTime Function() _clock;

  final Map<String, _CacheEntry<List<MangaUpdatesSearchResult>>> _searchCache =
      {};
  final Map<int, _CacheEntry<MangaUpdatesSeries>> _seriesCache = {};
  DateTime? _retryAt;
  bool _closed = false;

  /// Remaining cooldown seconds from a prior HTTP 429, or 0 if ready.
  int get retryAfterRemainingSeconds {
    final until = _retryAt;
    if (until == null) return 0;
    final wait = until.difference(_clock());
    if (wait <= Duration.zero) return 0;
    return (wait.inMicroseconds / Duration.microsecondsPerSecond).ceil();
  }

  /// Validates an external MangaUpdates series page link before displaying or
  /// opening it. Only clean HTTPS URLs on `www.mangaupdates.com/series/...`.
  static String safeSeriesUrl(Object? raw) {
    if (raw is! String) return '';
    final trimmed = raw.trim();
    if (trimmed.isEmpty || trimmed.contains('\\')) return '';
    final uri = Uri.tryParse(trimmed);
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.toLowerCase() != 'www.mangaupdates.com' ||
        uri.userInfo.isNotEmpty ||
        uri.hasPort ||
        !_seriesPathPattern.hasMatch(uri.path)) {
      return '';
    }
    return Uri.https('www.mangaupdates.com', uri.path).toString();
  }

  /// Validates an optional publisher link against an explicit HTTPS whitelist.
  /// Arbitrary links inside descriptions are never passed through here.
  static String safePublisherUrl(Object? raw) {
    if (raw is! String) return '';
    final trimmed = raw.trim();
    if (trimmed.isEmpty || trimmed.contains('\\')) return '';
    final uri = Uri.tryParse(trimmed);
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.userInfo.isNotEmpty ||
        uri.hasPort) {
      return '';
    }
    final host = uri.host.toLowerCase();
    if (!_officialPublisherHosts.contains(host)) return '';
    if (host == 'www.mangaupdates.com') return safeSeriesUrl(trimmed);
    return uri.replace(scheme: 'https').removeFragment().toString();
  }

  /// Returns true when any genre tag marks the title as adult or explicit.
  static bool isRestrictedGenres(Iterable<String> genres) {
    for (final raw in genres) {
      final genre = raw.trim().toLowerCase();
      if (_blockedGenres.contains(genre) || _adultGenreHint.hasMatch(genre)) {
        return true;
      }
    }
    return false;
  }

  Future<List<MangaUpdatesSearchResult>> searchSeries(String query) async {
    final clean = query.trim();
    if (!ReadingTitle.validQuery(clean)) {
      throw const MangaUpdatesError(
        MangaUpdatesErrorKind.invalidQuery,
        '请输入有效的书名关键词（不含链接或控制字符）',
        'Enter a valid title keyword without links or control characters.',
      );
    }

    final cacheKey = clean.toLowerCase();
    final cached = _readCache(_searchCache, cacheKey);
    if (cached != null) return cached;

    _checkCooldown();

    final uri = Uri.parse('$baseUrl/series/search');
    final request = http.Request('POST', uri)
      ..followRedirects = false
      ..headers['Accept'] = 'application/json'
      ..headers['Content-Type'] = 'application/json'
      ..body = jsonEncode({'search': clean, 'perpage': maxResults});

    final decoded = await _sendJson(request);
    final rawResults = decoded['results'];
    if (rawResults is! List) {
      throw const MangaUpdatesError(
        MangaUpdatesErrorKind.badResponse,
        'MangaUpdates 返回格式异常',
        'MangaUpdates returned an unexpected response format.',
      );
    }

    final items = <MangaUpdatesSearchResult>[];
    final seenIds = <int>{};
    for (final entry in rawResults) {
      if (entry is! Map<String, dynamic>) continue;
      final record = entry['record'];
      if (record is! Map<String, dynamic>) continue;
      final parsed = parseSearchRecord(record);
      if (parsed == null || !seenIds.add(parsed.seriesId)) continue;
      items.add(parsed);
      if (items.length >= maxResults) break;
    }

    final result = List<MangaUpdatesSearchResult>.unmodifiable(items);
    _writeCache(_searchCache, cacheKey, result);
    return result;
  }

  Future<MangaUpdatesSeries> fetchSeries(int seriesId) async {
    if (seriesId <= 0) {
      throw const MangaUpdatesError(
        MangaUpdatesErrorKind.notFound,
        '无效的 MangaUpdates 条目编号',
        'Invalid MangaUpdates series ID.',
      );
    }

    final cached = _readCache(_seriesCache, seriesId);
    if (cached != null) return cached;

    _checkCooldown();

    final uri = Uri.parse('$baseUrl/series/$seriesId');
    final request = http.Request('GET', uri)
      ..followRedirects = false
      ..headers['Accept'] = 'application/json';

    final decoded = await _sendJson(request);
    final parsed = parseSeries(decoded);
    _writeCache(_seriesCache, seriesId, parsed);
    return parsed;
  }

  /// Parses one record inside `POST /v1/series/search` -> `results[].record`.
  /// Returns null for invalid or adult-restricted records.
  static MangaUpdatesSearchResult? parseSearchRecord(
    Map<String, dynamic> record,
  ) {
    final id = _int(record['series_id']);
    final title = _line(record['title'], maxLength: 240);
    if (id <= 0 || title.isEmpty) return null;
    if (_bool(record['adult']) || _bool(record['mature'])) return null;
    final genres = _extractGenres(record['genres']);
    if (isRestrictedGenres(genres)) return null;

    return MangaUpdatesSearchResult(
      seriesId: id,
      title: title,
      url: safeSeriesUrl(record['url']),
      type: _line(record['type'], maxLength: 80),
      year: _stringValue(record['year'], maxLength: 32),
      description: _plainText(record['description'], maxLength: 400),
      genres: genres,
    );
  }

  /// Parses `GET /v1/series/{id}` JSON into an immutable model.
  /// Throws [MangaUpdatesError] with [MangaUpdatesErrorKind.restricted] when
  /// the series carries adult/explicit genres.
  static MangaUpdatesSeries parseSeries(Map<String, dynamic> json) {
    final id = _int(json['series_id']);
    final title = _line(json['title'], maxLength: 240);
    if (id <= 0 || title.isEmpty) {
      throw const MangaUpdatesError(
        MangaUpdatesErrorKind.badResponse,
        'MangaUpdates 条目信息不完整',
        'MangaUpdates returned incomplete series details.',
      );
    }

    final genres = _extractGenres(json['genres']);
    if (_bool(json['adult']) ||
        _bool(json['mature']) ||
        isRestrictedGenres(genres)) {
      throw const MangaUpdatesError(
        MangaUpdatesErrorKind.restricted,
        '该条目包含受限内容标签，已按安全策略隐藏',
        'This series is hidden because it carries restricted genre tags.',
      );
    }

    final rawAnime = json['anime'];
    final anime = rawAnime is Map<String, dynamic>
        ? MangaUpdatesAnimeRange(
            start: _plainText(rawAnime['start'], maxLength: 400),
            end: _plainText(rawAnime['end'], maxLength: 400),
          )
        : const MangaUpdatesAnimeRange();

    final seenTitles = <String>{title.toLowerCase()};
    final associated = <String>[];
    final rawAssociated = json['associated'];
    if (rawAssociated is List) {
      for (final row in rawAssociated) {
        if (row is! Map<String, dynamic>) continue;
        final name = _line(row['title'], maxLength: 240);
        if (name.isEmpty || !seenTitles.add(name.toLowerCase())) continue;
        associated.add(name);
        if (associated.length >= 16) break;
      }
    }

    final publishers = <MangaUpdatesPublisher>[];
    final rawPublishers = json['publishers'];
    if (rawPublishers is List) {
      for (final row in rawPublishers) {
        if (row is! Map<String, dynamic>) continue;
        final name = _line(
          row['publisher_name'] ?? row['name'],
          maxLength: 160,
        );
        if (name.isEmpty) continue;
        publishers.add(
          MangaUpdatesPublisher(
            name: name,
            type: _line(row['type'], maxLength: 60),
            url: safePublisherUrl(row['url']),
          ),
        );
        if (publishers.length >= 12) break;
      }
    }

    return MangaUpdatesSeries(
      seriesId: id,
      title: title,
      url: safeSeriesUrl(json['url']),
      type: _line(json['type'], maxLength: 80),
      year: _stringValue(json['year'], maxLength: 32),
      status: _plainText(json['status'], maxLength: 400),
      latestChapter: _chapterLabel(json['latest_chapter']),
      anime: anime,
      genres: genres,
      associatedTitles: List.unmodifiable(associated),
      publishers: List.unmodifiable(publishers),
      description: _plainText(
        json['description'],
        maxLength: maxDescriptionLength,
      ),
    );
  }

  void clearCache() {
    _searchCache.clear();
    _seriesCache.clear();
  }

  void close() {
    _closed = true;
    clearCache();
    if (_ownsClient) _client.close();
  }

  void _checkCooldown() {
    final seconds = retryAfterRemainingSeconds;
    if (seconds <= 0) return;
    throw MangaUpdatesError(
      MangaUpdatesErrorKind.rateLimited,
      'MangaUpdates 请求较多，请在 $seconds 秒后重试',
      'MangaUpdates is rate limited. Try again in ${seconds}s.',
      retryAfterSeconds: seconds,
      statusCode: 429,
    );
  }

  void _recordRateLimit(String? retryAfterHeader) {
    final now = _clock();
    final trimmed = retryAfterHeader?.trim();
    int? seconds = trimmed == null ? null : int.tryParse(trimmed);
    DateTime? until;
    if (seconds != null) {
      until = now.add(Duration(seconds: seconds.clamp(1, 86400)));
    } else if (trimmed != null && trimmed.isNotEmpty) {
      try {
        final parsed = HttpDate.parse(trimmed);
        final diff = parsed.difference(now);
        if (diff > Duration.zero && diff <= const Duration(days: 1)) {
          until = parsed;
        }
      } catch (_) {}
    }
    until ??= now.add(const Duration(seconds: 60));
    if (_retryAt == null || until.isAfter(_retryAt!)) {
      _retryAt = until;
    }
  }

  Future<Map<String, dynamic>> _sendJson(http.Request request) async {
    if (_closed) {
      throw const MangaUpdatesError(
        MangaUpdatesErrorKind.network,
        '请求已取消',
        'Request cancelled.',
      );
    }

    http.StreamedResponse response;
    try {
      response = await _client.send(request).timeout(timeout);
    } on TimeoutException {
      throw const MangaUpdatesError(
        MangaUpdatesErrorKind.network,
        '连接 MangaUpdates 超时，请稍后重试',
        'Connection to MangaUpdates timed out. Please try again.',
      );
    } on http.ClientException {
      throw const MangaUpdatesError(
        MangaUpdatesErrorKind.network,
        '暂时无法连接 MangaUpdates',
        'Could not reach MangaUpdates right now.',
      );
    } catch (_) {
      throw const MangaUpdatesError(
        MangaUpdatesErrorKind.network,
        '网络请求失败，请检查连接后重试',
        'Network request failed. Check your connection and try again.',
      );
    }

    final status = response.statusCode;
    if (status == 429) {
      await _drainBounded(response.stream, 4096);
      _recordRateLimit(response.headers['retry-after']);
      final wait = retryAfterRemainingSeconds.clamp(1, 86400);
      throw MangaUpdatesError(
        MangaUpdatesErrorKind.rateLimited,
        'MangaUpdates 请求较多，请在 $wait 秒后重试',
        'MangaUpdates is rate limited. Try again in ${wait}s.',
        retryAfterSeconds: wait,
        statusCode: 429,
      );
    }
    if (status == 404) {
      await _drainBounded(response.stream, 4096);
      throw const MangaUpdatesError(
        MangaUpdatesErrorKind.notFound,
        '未找到对应的 MangaUpdates 条目',
        'MangaUpdates series was not found.',
        statusCode: 404,
      );
    }
    if (status < 200 || status >= 300) {
      await _drainBounded(response.stream, 4096);
      throw MangaUpdatesError(
        MangaUpdatesErrorKind.network,
        'MangaUpdates 服务暂时不可用（HTTP $status）',
        'MangaUpdates is temporarily unavailable (HTTP $status).',
        statusCode: status,
      );
    }

    final declaredLength = response.contentLength;
    if (declaredLength != null && declaredLength > maxResponseBytes) {
      await _drainBounded(response.stream, 0);
      throw const MangaUpdatesError(
        MangaUpdatesErrorKind.tooLarge,
        'MangaUpdates 响应体积超出限制，已停止读取',
        'MangaUpdates response exceeded the size limit.',
      );
    }

    final bytes = await _readBounded(
      response.stream,
      maxResponseBytes,
      timeout,
    );
    final Object? decoded;
    try {
      decoded = jsonDecode(utf8.decode(bytes, allowMalformed: true));
    } on FormatException {
      throw const MangaUpdatesError(
        MangaUpdatesErrorKind.badResponse,
        'MangaUpdates 返回内容无法解析',
        'Could not parse the response from MangaUpdates.',
      );
    }
    if (decoded is! Map<String, dynamic>) {
      throw const MangaUpdatesError(
        MangaUpdatesErrorKind.badResponse,
        'MangaUpdates 返回格式异常',
        'MangaUpdates returned an unexpected response format.',
      );
    }
    return decoded;
  }

  Future<Uint8List> _readBounded(
    http.ByteStream stream,
    int limit,
    Duration timeout,
  ) async {
    final builder = BytesBuilder(copy: false);
    final completer = Completer<Uint8List>();
    late final StreamSubscription<List<int>> subscription;
    final timer = Timer(timeout, () {
      if (completer.isCompleted) return;
      subscription.cancel();
      completer.completeError(
        const MangaUpdatesError(
          MangaUpdatesErrorKind.network,
          '读取 MangaUpdates 响应超时',
          'Timed out reading MangaUpdates response.',
        ),
      );
    });
    subscription = stream.listen(
      (chunk) {
        if (builder.length + chunk.length > limit) {
          timer.cancel();
          subscription.cancel();
          if (!completer.isCompleted) {
            completer.completeError(
              const MangaUpdatesError(
                MangaUpdatesErrorKind.tooLarge,
                'MangaUpdates 响应体积超出限制，已停止读取',
                'MangaUpdates response exceeded the size limit.',
              ),
            );
          }
          return;
        }
        builder.add(chunk);
      },
      onError: (_) {
        timer.cancel();
        if (!completer.isCompleted) {
          completer.completeError(
            const MangaUpdatesError(
              MangaUpdatesErrorKind.network,
              '读取 MangaUpdates 响应失败',
              'Failed while reading the MangaUpdates response.',
            ),
          );
        }
      },
      onDone: () {
        timer.cancel();
        if (!completer.isCompleted) {
          completer.complete(builder.takeBytes());
        }
      },
      cancelOnError: true,
    );
    return completer.future;
  }

  Future<void> _drainBounded(http.ByteStream stream, int limit) async {
    if (limit <= 0) {
      final sub = stream.listen((_) {});
      await sub.cancel();
      return;
    }
    var seen = 0;
    final done = Completer<void>();
    late final StreamSubscription<List<int>> sub;
    sub = stream.listen(
      (chunk) {
        seen += chunk.length;
        if (seen >= limit && !done.isCompleted) {
          sub.cancel();
          done.complete();
        }
      },
      onError: (_) {
        if (!done.isCompleted) done.complete();
      },
      onDone: () {
        if (!done.isCompleted) done.complete();
      },
      cancelOnError: true,
    );
    await done.future.timeout(
      const Duration(seconds: 2),
      onTimeout: () async {
        await sub.cancel();
      },
    );
  }

  T? _readCache<K, T>(Map<K, _CacheEntry<T>> cache, K key) {
    final entry = cache[key];
    if (entry == null) return null;
    if (!_clock().isBefore(entry.expiresAt)) {
      cache.remove(key);
      return null;
    }
    return entry.value;
  }

  void _writeCache<K, T>(Map<K, _CacheEntry<T>> cache, K key, T value) {
    final now = _clock();
    cache.removeWhere((_, entry) => !now.isBefore(entry.expiresAt));
    if (cache.length >= maxCacheEntries && !cache.containsKey(key)) {
      cache.remove(cache.keys.first);
    }
    cache[key] = _CacheEntry(value, now.add(cacheTtl));
  }

  static int _int(Object? value) =>
      value is num && value.isFinite ? value.toInt() : 0;

  static bool _bool(Object? value) => value == true;

  static String _stringValue(Object? value, {required int maxLength}) {
    if (value is num && value.isFinite) {
      return _line('$value', maxLength: maxLength);
    }
    return _line(value, maxLength: maxLength);
  }

  static String _chapterLabel(Object? value) {
    if (value is num && value.isFinite && value >= 0) {
      if (value == value.roundToDouble()) return '${value.toInt()}';
      return value.toString();
    }
    return _line(value, maxLength: 60);
  }

  static String _line(Object? value, {required int maxLength}) {
    if (value is! String) return '';
    final cleaned = value.replaceAll(_allControlChars, ' ').trim();
    if (cleaned.length <= maxLength) return cleaned;
    return cleaned.substring(0, maxLength).trimRight();
  }

  static String _plainText(Object? value, {required int maxLength}) {
    if (value is! String) return '';
    final withBreaks = value.replaceAll(_breakTag, '\n');
    final stripped = (html.parseFragment(withBreaks).text ?? '')
        .replaceAll(_controlChars, '')
        .replaceAll('\r\n', '\n')
        .replaceAll('\r', '\n');
    final lines = stripped
        .split('\n')
        .map((line) => line.trimRight())
        .join('\n')
        .replaceAll(RegExp(r'\n{3,}'), '\n\n')
        .trim();
    if (lines.length <= maxLength) return lines;
    return '${lines.substring(0, maxLength - 1).trimRight()}…';
  }

  static List<String> _extractGenres(Object? raw) {
    if (raw is! List) return const [];
    final out = <String>[];
    final seen = <String>{};
    for (final entry in raw) {
      final value = entry is Map<String, dynamic> ? entry['genre'] : entry;
      final label = _line(value, maxLength: 60);
      if (label.isEmpty || !seen.add(label.toLowerCase())) continue;
      out.add(label);
      if (out.length >= 24) break;
    }
    return List.unmodifiable(out);
  }
}
