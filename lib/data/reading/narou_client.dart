import 'dart:async';
import 'dart:convert';
import 'dart:io' show HttpDate, HttpException;
import 'dart:typed_data' show BytesBuilder, Uint8List;

import 'package:http/http.dart' as http;

/// Public all-ages Shōsetsuka ni Narō metadata only. Never queries novel18api.
enum NarouFailure implements Exception { network, limited, invalidResponse }

class NarouWork {
  const NarouWork({
    required this.ncode,
    required this.title,
    required this.writer,
    required this.story,
    required this.firstUp,
    required this.lastUp,
    required this.novelType,
    required this.end,
    required this.totalEpisodes,
    required this.isLongStop,
    required this.isR15,
  });

  final String ncode;
  final String title;
  final String writer;
  final String story;
  final String firstUp;
  final String lastUp;

  /// `1` = serialized, `2` = short story.
  final int novelType;

  /// `0` = completed, `1` = ongoing serialized.
  final int end;
  final int totalEpisodes;
  final bool isLongStop;
  final bool isR15;

  bool get isShortStory => novelType == 2;
  bool get isCompleted => !isShortStory && end == 0;
  bool get isOngoing => !isShortStory && end == 1 && !isLongStop;

  bool canOpenEpisode(int episode) =>
      !isShortStory && episode >= 1 && episode <= totalEpisodes;

  /// Always reconstruct URLs from the validated lowercase N-code; never follow
  /// arbitrary links embedded in upstream descriptions.
  Uri get workUrl => Uri.https('ncode.syosetu.com', '/$ncode/');

  Uri episodeUrl(int episode) {
    if (isShortStory) return workUrl;
    if (!canOpenEpisode(episode)) {
      throw RangeError.range(episode, 1, totalEpisodes, 'episode');
    }
    return Uri.https('ncode.syosetu.com', '/$ncode/$episode/');
  }

  static NarouWork? _parse(Object? raw) {
    if (raw is! Map) return null;
    final ncode = NarouClient.normalizeNcode(raw['ncode']);
    final title = _cleanText(raw['title'], maxLength: 320);
    final novelType = raw['novel_type'];
    final end = raw['end'];
    final total = raw['general_all_no'];
    if (ncode == null ||
        title.isEmpty ||
        (novelType != 1 && novelType != 2) ||
        (end != 0 && end != 1) ||
        total is! int ||
        total < 0 ||
        total > NarouClient.maxEpisodes) {
      return null;
    }
    final writer = _cleanText(raw['writer'], maxLength: 160);
    final story = _cleanText(raw['story'], maxLength: 2400, keepNewlines: true);
    return NarouWork(
      ncode: ncode,
      title: title,
      writer: writer,
      story: story,
      firstUp: _dateOnly(raw['general_firstup']),
      lastUp: _dateOnly(raw['general_lastup']),
      novelType: novelType as int,
      end: end as int,
      totalEpisodes: total,
      isLongStop: raw['isstop'] == 1,
      isR15: raw['isr15'] == 1,
    );
  }
}

class NarouSearchResult {
  const NarouSearchResult({required this.allCount, required this.works});

  final int allCount;
  final List<NarouWork> works;

  factory NarouSearchResult.decode(Uint8List bytes) {
    final Object? decoded;
    try {
      decoded = jsonDecode(utf8.decode(bytes));
    } on FormatException {
      throw NarouFailure.invalidResponse;
    }
    if (decoded is! List || decoded.isEmpty) {
      throw NarouFailure.invalidResponse;
    }
    final meta = decoded.first;
    final allCount = meta is Map ? meta['allcount'] : null;
    if (allCount is! int || allCount < 0) {
      throw NarouFailure.invalidResponse;
    }
    final seen = <String>{};
    final works = <NarouWork>[];
    for (final row in decoded.skip(1)) {
      final work = NarouWork._parse(row);
      if (work != null && seen.add(work.ncode)) {
        works.add(work);
      }
    }
    return NarouSearchResult(
      allCount: allCount,
      works: List.unmodifiable(works),
    );
  }
}

/// Client for the public all-ages Shōsetsuka ni Narō API:
/// `https://api.syosetu.com/novelapi/api/` (never `novel18api`).
class NarouClient {
  NarouClient({http.Client Function()? clientFactory, DateTime Function()? now})
    : _clientFactory = clientFactory ?? http.Client.new,
      _now = now ?? DateTime.now;

  static const maxResponseBytes = 512 << 10; // 512 KiB
  static const maxEpisodes = 100000;
  static const _timeout = Duration(seconds: 20);
  static const _cacheTtl = Duration(minutes: 15);
  static const _maxCacheEntries = 24;

  static final _ncodePattern = RegExp(r'^[nN][0-9]{4}[a-zA-Z]{1,2}$');
  static final _ncodeUrlPattern = RegExp(
    r'^https?://ncode\.syosetu\.com/([nN][0-9]{4}[a-zA-Z]{1,2})/?$',
  );

  static String? normalizeNcode(Object? raw) {
    if (raw is! String) return null;
    final trimmed = raw.trim();
    if (!_ncodePattern.hasMatch(trimmed)) return null;
    return trimmed.toLowerCase();
  }

  static String? extractNcodeFromUrl(String? raw) {
    if (raw == null) return null;
    final match = _ncodeUrlPattern.firstMatch(raw.trim());
    return match?[1]?.toLowerCase();
  }

  final http.Client Function() _clientFactory;
  final DateTime Function() _now;
  DateTime? _retryAt;
  final _cache = <String, ({NarouSearchResult result, DateTime fetched})>{};
  final _pending = <String, Future<NarouSearchResult>>{};

  /// Searches by keyword or exact N-code (automatically detects N-code input).
  Future<NarouSearchResult> search(String input, {bool refresh = false}) {
    final trimmed = input.trim();
    final ncode = normalizeNcode(trimmed);
    if (ncode != null) return lookupNcode(ncode, refresh: refresh);
    if (trimmed.isEmpty || trimmed.length > 160) {
      return Future.value(const NarouSearchResult(allCount: 0, works: []));
    }
    return _fetch(
      cacheKey: 'word:${trimmed.toLowerCase()}',
      query: {'out': 'json', 'lim': '10', 'word': trimmed},
      refresh: refresh,
    );
  }

  /// Looks up a single work by a validated N-code.
  Future<NarouSearchResult> lookupNcode(String raw, {bool refresh = false}) {
    final ncode = normalizeNcode(raw);
    if (ncode == null) {
      return Future.value(const NarouSearchResult(allCount: 0, works: []));
    }
    return _fetch(
      cacheKey: 'ncode:$ncode',
      query: {'out': 'json', 'ncode': ncode},
      refresh: refresh,
    );
  }

  Future<NarouSearchResult> _fetch({
    required String cacheKey,
    required Map<String, String> query,
    required bool refresh,
  }) {
    final pending = _pending[cacheKey];
    if (pending != null) return pending;
    if (!refresh) {
      final cached = _cache[cacheKey];
      if (cached != null) {
        final age = _now().difference(cached.fetched);
        if (!age.isNegative && age < _cacheTtl) {
          return Future.value(cached.result);
        }
      }
    }
    final future = _load(cacheKey, query).whenComplete(() {
      _pending.remove(cacheKey);
    });
    return _pending[cacheKey] = future;
  }

  Future<NarouSearchResult> _load(
    String cacheKey,
    Map<String, String> query,
  ) async {
    if (_retryAt?.isAfter(_now()) == true) throw NarouFailure.limited;
    final client = _clientFactory();
    try {
      final bytes = await _read(client, query).timeout(_timeout);
      final result = NarouSearchResult.decode(bytes);
      _cache.remove(cacheKey);
      _cache[cacheKey] = (result: result, fetched: _now());
      if (_cache.length > _maxCacheEntries) {
        _cache.remove(_cache.keys.first);
      }
      return result;
    } on NarouFailure {
      rethrow;
    } catch (_) {
      throw NarouFailure.network;
    } finally {
      client.close();
    }
  }

  Future<Uint8List> _read(http.Client client, Map<String, String> query) async {
    final uri = Uri.https('api.syosetu.com', '/novelapi/api/', query);
    final request = http.Request('GET', uri)
      ..followRedirects = false
      ..headers.addAll(const {
        'Accept': 'application/json',
        'User-Agent': 'Shiori (https://github.com/SXP-Simon/shiori)',
      });
    final response = await client.send(request);
    final status = response.statusCode;
    final retry = response.headers['retry-after'];
    if (status == 429 || (status == 503 && retry != null)) {
      final until = _retryAfter(retry);
      if (_retryAt == null || until.isAfter(_retryAt!)) _retryAt = until;
      throw NarouFailure.limited;
    }
    if (status != 200 || response.isRedirect) {
      throw NarouFailure.network;
    }
    if ((response.contentLength ?? 0) > maxResponseBytes) {
      throw NarouFailure.invalidResponse;
    }
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response.stream) {
      if (bytes.length + chunk.length > maxResponseBytes) {
        throw NarouFailure.invalidResponse;
      }
      bytes.add(chunk);
    }
    return bytes.takeBytes();
  }

  ({DateTime until, Duration delay})? get retryWindow {
    final until = _retryAt;
    if (until == null) return null;
    final delay = until.difference(_now());
    return delay > Duration.zero ? (until: until, delay: delay) : null;
  }

  DateTime _retryAfter(String? value) {
    final now = _now();
    if (value != null) {
      final seconds = int.tryParse(value);
      if (seconds != null && seconds > 0 && seconds <= Duration.secondsPerDay) {
        return now.add(Duration(seconds: seconds));
      }
      try {
        final date = HttpDate.parse(value);
        if (date.isAfter(now) &&
            date.difference(now) <= const Duration(days: 1)) {
          return date;
        }
      } on HttpException {
        // Fall back to default cooldown for malformed headers.
      }
    }
    return now.add(const Duration(minutes: 1));
  }
}

final _controls = RegExp(
  r'[\x00-\x08\x0b\x0c\x0e-\x1f\x7f-\x9f\u202a-\u202e\u2066-\u2069]',
);
final _allControls = RegExp(r'[\x00-\x1f\x7f-\x9f\u202a-\u202e\u2066-\u2069]');
final _datePattern = RegExp(r'^(\d{4}-\d{2}-\d{2})');

String _cleanText(
  Object? raw, {
  required int maxLength,
  bool keepNewlines = false,
}) {
  if (raw is! String) return '';
  final cleaned = raw
      .replaceAll('\r\n', '\n')
      .replaceAll('\r', '\n')
      .replaceAll(keepNewlines ? _controls : _allControls, ' ')
      .trim();
  if (cleaned.length <= maxLength) return cleaned;
  return cleaned.substring(0, maxLength).trimRight();
}

String _dateOnly(Object? raw) {
  if (raw is! String) return '';
  return _datePattern.firstMatch(raw.trim())?[1] ?? '';
}
