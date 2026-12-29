import 'dart:async';
import 'dart:convert';
import 'dart:io' show HttpDate, HttpException;
import 'dart:typed_data' show BytesBuilder, Uint8List;

import 'package:http/http.dart' as http;

/// Public RanobeDB series/volume metadata only. An ID match assists review and
/// never triggers automatic navigation or reading-progress sync.
enum RanobeDbFailure implements Exception {
  network,
  limited,
  unavailable,
  invalidResponse,
}

class RanobeSeriesSummary {
  const RanobeSeriesSummary({
    required this.id,
    required this.title,
    required this.titleOrig,
    required this.romajiOrig,
    required this.lang,
    required this.olang,
    required this.volumeCount,
    required this.startDate,
    required this.endDate,
    this.anilistId,
    this.malId,
  });

  final int id;
  final String title;
  final String titleOrig;
  final String romajiOrig;
  final String lang;
  final String olang;
  final int volumeCount;
  final String? startDate;
  final String? endDate;
  final int? anilistId;
  final int? malId;

  String get displayTitle => titleOrig.isNotEmpty
      ? titleOrig
      : title.isNotEmpty
      ? title
      : romajiOrig;

  Uri get seriesUrl => Uri.https('ranobedb.org', '/series/$id');

  bool matchesAniList(int? targetId) =>
      targetId != null && targetId > 0 && anilistId == targetId;

  bool matchesMal(int? targetId) =>
      targetId != null && targetId > 0 && malId == targetId;

  static RanobeSeriesSummary? _parse(Object? raw) {
    if (raw is! Map || !_isVisible(raw)) return null;
    final id = _positiveInt(raw['id']);
    if (id == null) return null;
    final title = _cleanText(raw['title'], maxLength: 320);
    final titleOrig = _cleanText(raw['title_orig'], maxLength: 320);
    final romajiOrig = _cleanText(raw['romaji_orig'], maxLength: 320);
    if (title.isEmpty && titleOrig.isEmpty && romajiOrig.isEmpty) return null;
    final volumes = raw['volumes'];
    final volCount =
        (volumes is Map ? _nonNegativeInt(volumes['count']) : null) ??
        _nonNegativeInt(raw['c_num_books']) ??
        0;
    return RanobeSeriesSummary(
      id: id,
      title: title,
      titleOrig: titleOrig,
      romajiOrig: romajiOrig,
      lang: _cleanText(raw['lang'], maxLength: 16),
      olang: _cleanText(raw['olang'], maxLength: 16),
      volumeCount: volCount,
      startDate: RanobeDbClient.formatDate(
        raw['c_start_date'] ?? raw['start_date'],
      ),
      endDate: RanobeDbClient.formatDate(raw['c_end_date'] ?? raw['end_date']),
      anilistId: _positiveInt(raw['anilist_id']),
      malId: _positiveInt(raw['mal_id']),
    );
  }
}

class RanobeBookVolume {
  const RanobeBookVolume({
    required this.id,
    required this.title,
    required this.titleOrig,
    required this.releaseDate,
    required this.lang,
    required this.edition,
    this.sortOrder,
  });

  final int id;
  final String title;
  final String titleOrig;
  final String? releaseDate;
  final String lang;
  final String edition;
  final num? sortOrder;

  String get displayTitle => titleOrig.isNotEmpty ? titleOrig : title;

  static RanobeBookVolume? _parse(Object? raw) {
    if (raw is! Map || !_isVisible(raw)) return null;
    final id = _positiveInt(raw['id']);
    if (id == null) return null;
    final title = _cleanText(raw['title'], maxLength: 320);
    final titleOrig = _cleanText(raw['title_orig'], maxLength: 320);
    if (title.isEmpty && titleOrig.isEmpty) return null;
    final order = raw['sort_order'];
    return RanobeBookVolume(
      id: id,
      title: title,
      titleOrig: titleOrig,
      releaseDate: RanobeDbClient.formatDate(
        raw['c_release_date'] ?? raw['release_date'],
      ),
      lang: _cleanText(raw['lang'], maxLength: 16),
      edition: _cleanText(raw['edition'], maxLength: 64),
      sortOrder: order is num && order.isFinite ? order : null,
    );
  }
}

class RanobeSeriesDetails {
  const RanobeSeriesDetails({
    required this.id,
    required this.title,
    required this.titleOrig,
    required this.romajiOrig,
    required this.publicationStatus,
    required this.startDate,
    required this.endDate,
    required this.books,
    this.bookwalkerId,
    this.anilistId,
    this.malId,
  });

  final int id;
  final String title;
  final String titleOrig;
  final String romajiOrig;
  final String publicationStatus;
  final String? startDate;
  final String? endDate;
  final int? bookwalkerId;
  final int? anilistId;
  final int? malId;
  final List<RanobeBookVolume> books;

  String get displayTitle => titleOrig.isNotEmpty
      ? titleOrig
      : title.isNotEmpty
      ? title
      : romajiOrig;

  Uri get seriesUrl => Uri.https('ranobedb.org', '/series/$id');

  Uri? get bookwalkerUrl => bookwalkerId == null
      ? null
      : Uri.https('bookwalker.jp', '/series/$bookwalkerId/list/');

  bool matchesAniList(int? targetId) =>
      targetId != null && targetId > 0 && anilistId == targetId;

  bool matchesMal(int? targetId) =>
      targetId != null && targetId > 0 && malId == targetId;

  static RanobeSeriesDetails decode(Uint8List bytes, int expectedId) {
    final Object? decoded;
    try {
      decoded = jsonDecode(utf8.decode(bytes));
    } on FormatException {
      throw RanobeDbFailure.invalidResponse;
    }
    final series = decoded is Map ? decoded['series'] : null;
    if (series is! Map) throw RanobeDbFailure.invalidResponse;
    if (!_isVisible(series)) throw RanobeDbFailure.unavailable;
    final id = _positiveInt(series['id']);
    if (id == null || id != expectedId) throw RanobeDbFailure.invalidResponse;
    final title = _cleanText(series['title'], maxLength: 320);
    final titleOrig = _cleanText(series['title_orig'], maxLength: 320);
    final romajiOrig = _cleanText(series['romaji_orig'], maxLength: 320);
    if (title.isEmpty && titleOrig.isEmpty && romajiOrig.isEmpty) {
      throw RanobeDbFailure.invalidResponse;
    }
    final seen = <int>{};
    final books = <RanobeBookVolume>[];
    final rawBooks = series['books'];
    if (rawBooks is List) {
      for (final row in rawBooks) {
        final book = RanobeBookVolume._parse(row);
        if (book != null && seen.add(book.id)) {
          books.add(book);
        }
      }
    }
    return RanobeSeriesDetails(
      id: id,
      title: title,
      titleOrig: titleOrig,
      romajiOrig: romajiOrig,
      publicationStatus: _cleanText(
        series['publication_status'],
        maxLength: 32,
      ).toLowerCase(),
      startDate: RanobeDbClient.formatDate(
        series['start_date'] ?? series['c_start_date'],
      ),
      endDate: RanobeDbClient.formatDate(
        series['end_date'] ?? series['c_end_date'],
      ),
      bookwalkerId: _positiveInt(series['bookwalker_id']),
      anilistId: _positiveInt(series['anilist_id']),
      malId: _positiveInt(series['mal_id']),
      books: List.unmodifiable(books),
    );
  }
}

/// Client for RanobeDB v0 public JSON API (`https://ranobedb.org/api/v0/`).
class RanobeDbClient {
  RanobeDbClient({
    http.Client Function()? clientFactory,
    DateTime Function()? now,
  }) : _clientFactory = clientFactory ?? http.Client.new,
       _now = now ?? DateTime.now;

  static const maxResponseBytes = 1 << 20; // 1 MiB
  static const _timeout = Duration(seconds: 20);
  static const _cacheTtl = Duration(minutes: 15);
  static const _maxCacheEntries = 24;

  /// Validates a `YYYYMMDD` integer/string date. Treats `0`, `99999999`, and
  /// impossible calendar dates as unknown (`null`).
  static String? formatDate(Object? raw) {
    final int value;
    if (raw is int) {
      value = raw;
    } else if (raw is String) {
      final parsed = int.tryParse(raw.trim());
      if (parsed == null) return null;
      value = parsed;
    } else {
      return null;
    }
    if (value <= 0 ||
        value == 99999999 ||
        value < 10000101 ||
        value > 99991231) {
      return null;
    }
    final year = value ~/ 10000;
    final month = (value ~/ 100) % 100;
    final day = value % 100;
    if (month < 1 || month > 12 || day < 1 || day > 31) return null;
    final check = DateTime.utc(year, month, day);
    if (check.year != year || check.month != month || check.day != day) {
      return null;
    }
    return '${year.toString().padLeft(4, '0')}-'
        '${month.toString().padLeft(2, '0')}-'
        '${day.toString().padLeft(2, '0')}';
  }

  static List<RanobeSeriesSummary> decodeSeriesList(Uint8List bytes) {
    final Object? decoded;
    try {
      decoded = jsonDecode(utf8.decode(bytes));
    } on FormatException {
      throw RanobeDbFailure.invalidResponse;
    }
    final rows = decoded is Map ? decoded['series'] : null;
    if (rows is! List) throw RanobeDbFailure.invalidResponse;
    final seen = <int>{};
    final list = <RanobeSeriesSummary>[];
    for (final row in rows) {
      final item = RanobeSeriesSummary._parse(row);
      if (item != null && seen.add(item.id)) list.add(item);
    }
    return List.unmodifiable(list);
  }

  final http.Client Function() _clientFactory;
  final DateTime Function() _now;
  DateTime? _retryAt;
  final _searchCache =
      <String, ({List<RanobeSeriesSummary> items, DateTime fetched})>{};
  final _detailCache =
      <int, ({RanobeSeriesDetails details, DateTime fetched})>{};
  final _pendingSearch = <String, Future<List<RanobeSeriesSummary>>>{};
  final _pendingDetail = <int, Future<RanobeSeriesDetails>>{};

  Future<List<RanobeSeriesSummary>> search(
    String query, {
    bool refresh = false,
  }) {
    final trimmed = query.trim();
    if (trimmed.isEmpty || trimmed.length > 160) {
      return Future.value(const []);
    }
    final key = trimmed.toLowerCase();
    final pending = _pendingSearch[key];
    if (pending != null) return pending;
    if (!refresh) {
      final cached = _searchCache[key];
      if (cached != null) {
        final age = _now().difference(cached.fetched);
        if (!age.isNegative && age < _cacheTtl) {
          return Future.value(cached.items);
        }
      }
    }
    final future = _loadSearch(key, trimmed).whenComplete(() {
      _pendingSearch.remove(key);
    });
    return _pendingSearch[key] = future;
  }

  Future<List<RanobeSeriesSummary>> _loadSearch(
    String cacheKey,
    String query,
  ) async {
    final bytes = await _get('/api/v0/series', {'q': query, 'limit': '10'});
    final list = decodeSeriesList(bytes);
    _searchCache.remove(cacheKey);
    _searchCache[cacheKey] = (items: list, fetched: _now());
    if (_searchCache.length > _maxCacheEntries) {
      _searchCache.remove(_searchCache.keys.first);
    }
    return list;
  }

  Future<RanobeSeriesDetails> details(int id, {bool refresh = false}) {
    if (_positiveInt(id) == null) {
      return Future.error(RanobeDbFailure.invalidResponse);
    }
    final pending = _pendingDetail[id];
    if (pending != null) return pending;
    if (!refresh) {
      final cached = _detailCache[id];
      if (cached != null) {
        final age = _now().difference(cached.fetched);
        if (!age.isNegative && age < _cacheTtl) {
          return Future.value(cached.details);
        }
      }
    }
    final future = _loadDetails(id).whenComplete(() {
      _pendingDetail.remove(id);
    });
    return _pendingDetail[id] = future;
  }

  Future<RanobeSeriesDetails> _loadDetails(int id) async {
    final bytes = await _get('/api/v0/series/$id', const {});
    final detail = RanobeSeriesDetails.decode(bytes, id);
    _detailCache.remove(id);
    _detailCache[id] = (details: detail, fetched: _now());
    if (_detailCache.length > _maxCacheEntries) {
      _detailCache.remove(_detailCache.keys.first);
    }
    return detail;
  }

  Future<Uint8List> _get(String path, Map<String, String> query) async {
    if (_retryAt?.isAfter(_now()) == true) throw RanobeDbFailure.limited;
    final client = _clientFactory();
    try {
      return await _read(client, path, query).timeout(_timeout);
    } on RanobeDbFailure {
      rethrow;
    } catch (_) {
      throw RanobeDbFailure.network;
    } finally {
      client.close();
    }
  }

  Future<Uint8List> _read(
    http.Client client,
    String path,
    Map<String, String> query,
  ) async {
    final uri = Uri.https('ranobedb.org', path, query.isEmpty ? null : query);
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
      throw RanobeDbFailure.limited;
    }
    if (status == 404 || status == 410) throw RanobeDbFailure.unavailable;
    if (status != 200 || response.isRedirect) throw RanobeDbFailure.network;
    if ((response.contentLength ?? 0) > maxResponseBytes) {
      throw RanobeDbFailure.invalidResponse;
    }
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response.stream) {
      if (bytes.length + chunk.length > maxResponseBytes) {
        throw RanobeDbFailure.invalidResponse;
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

bool _isVisible(Map row) {
  if (row['hidden'] == true || row['locked'] == true || row['nsfw'] == true) {
    return false;
  }
  final image = row['image'];
  if (image is Map && image['nsfw'] == true) return false;
  final book = row['book'];
  if (book is Map) {
    if (book['hidden'] == true ||
        book['locked'] == true ||
        book['nsfw'] == true) {
      return false;
    }
    final bookImage = book['image'];
    if (bookImage is Map && bookImage['nsfw'] == true) return false;
  }
  return true;
}

int? _positiveInt(Object? raw) =>
    raw is int && raw > 0 && raw <= 0x7fffffff ? raw : null;

int? _nonNegativeInt(Object? raw) =>
    raw is int && raw >= 0 && raw <= 0x7fffffff ? raw : null;

final _controls = RegExp(r'[\x00-\x1f\x7f-\x9f\u202a-\u202e\u2066-\u2069]');

String _cleanText(Object? raw, {required int maxLength}) {
  if (raw is! String) return '';
  final cleaned = raw.replaceAll(_controls, ' ').trim();
  if (cleaned.length <= maxLength) return cleaned;
  return cleaned.substring(0, maxLength).trimRight();
}
