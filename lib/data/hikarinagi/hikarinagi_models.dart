import 'package:flutter/foundation.dart';
import 'package:shiori/data/bangumi_bridge.dart';

/// Entry kinds defined by the Hikarinagi OpenAPI v4 (`x-hikari-codes: entry`).
enum HikarinagiEntryType {
  galgame('GALGAME', 'galgames'),
  lightNovel('LIGHT_NOVEL', 'light-novels'),
  lightNovelVolume('LIGHT_NOVEL_VOLUME', 'light-novel-volumes'),
  manga('MANGA', 'mangas'),
  mangaVolume('MANGA_VOLUME', 'manga-volumes'),
  character('CHARACTER', 'characters'),
  person('PERSON', 'people'),
  producer('PRODUCER', 'producers'),
  release('RELEASE', 'releases');

  const HikarinagiEntryType(this.apiValue, this.routeSegment);
  final String apiValue;
  final String routeSegment;

  bool get isWork => this == galgame || this == lightNovel || this == manga;

  bool get isVolume => this == lightNovelVolume || this == mangaVolume;

  HikarinagiEntryType? get seriesType => switch (this) {
    lightNovelVolume => lightNovel,
    mangaVolume => manga,
    _ => isWork ? this : null,
  };

  static HikarinagiEntryType? fromApi(Object? raw) {
    if (raw is! String) return null;
    for (final value in values) {
      if (value.apiValue == raw) return value;
    }
    return null;
  }

  static HikarinagiEntryType? fromRouteSegment(String segment) {
    final lower = segment.toLowerCase();
    return switch (lower) {
      'light-novels' => lightNovel,
      'light-novel-volumes' => lightNovelVolume,
      'mangas' => manga,
      'manga-volumes' => mangaVolume,
      'galgames' => galgame,
      _ => null,
    };
  }
}

/// Supported external lookup sites for `GET /v4/lookup`.
enum HikarinagiLookupSite {
  vndb('VNDB'),
  bangumi('BANGUMI'),
  isbn('ISBN'),
  jan('JAN'),
  steam('STEAM'),
  dlsite('DLSITE'),
  googlePlay('GOOGLE_PLAY'),
  appStore('APP_STORE'),
  nintendoEshop('NINTENDO_ESHOP'),
  playstationStore('PLAYSTATION_STORE');

  const HikarinagiLookupSite(this.apiValue);
  final String apiValue;
}

/// User progress/rating status (`x-hikari-codes: rateStatus`).
enum HikarinagiRecordStatus {
  plan('PLAN'),
  going('GOING'),
  completed('COMPLETED'),
  onHold('ON_HOLD'),
  dropped('DROPPED');

  const HikarinagiRecordStatus(this.apiValue);
  final String apiValue;

  static HikarinagiRecordStatus? fromApi(Object? raw) {
    if (raw is! String) return null;
    for (final value in values) {
      if (value.apiValue == raw) return value;
    }
    return null;
  }
}

/// Book format (`x-hikari-codes: bookFormat`).
enum HikarinagiBookFormat {
  tankobon('TANKOBON'),
  bunko('BUNKO'),
  special('SPECIAL'),
  digital('DIGITAL'),
  revised('REVISED'),
  expanded('EXPANDED'),
  omnibus('OMNIBUS'),
  boxedSet('BOXED_SET'),
  translation('TRANSLATION');

  const HikarinagiBookFormat(this.apiValue);
  final String apiValue;

  static HikarinagiBookFormat? fromApi(Object? raw) {
    if (raw is! String) return null;
    for (final value in values) {
      if (value.apiValue == raw) return value;
    }
    return null;
  }
}

enum HikarinagiPublicationStatus {
  ongoing('ONGOING'),
  completed('COMPLETED'),
  hiatus('HIATUS');

  const HikarinagiPublicationStatus(this.apiValue);
  final String apiValue;

  static HikarinagiPublicationStatus? fromApi(Object? raw) {
    if (raw is! String) return null;
    for (final value in values) {
      if (value.apiValue == raw) return value;
    }
    return null;
  }
}

enum HikarinagiDatePrecision {
  year('YEAR'),
  month('MONTH'),
  day('DAY');

  const HikarinagiDatePrecision(this.apiValue);
  final String apiValue;

  static HikarinagiDatePrecision? fromApi(Object? raw) {
    if (raw is! String) return null;
    for (final value in values) {
      if (value.apiValue == raw) return value;
    }
    return null;
  }
}

enum HikarinagiAgeRating {
  allAges('ALL_AGES'),
  r15('R15'),
  r18('R18');

  const HikarinagiAgeRating(this.apiValue);
  final String apiValue;

  static HikarinagiAgeRating? fromApi(Object? raw) {
    if (raw is! String) return null;
    for (final value in values) {
      if (value.apiValue == raw) return value;
    }
    return null;
  }
}

typedef HikarinagiJson = Map<String, Object?>;

HikarinagiJson _map(Object? value) =>
    value is Map ? value.map((k, v) => MapEntry('$k', v)) : const {};

List<Object?> _list(Object? value) => value is List ? value : const [];

String _str(Object? value) => value is String ? value.trim() : '';

String? _strOrNull(Object? value) {
  if (value is! String) return null;
  final trimmed = value.trim();
  return trimmed.isEmpty ? null : trimmed;
}

int _int(Object? value, [int fallback = 0]) {
  if (value is int) return value;
  if (value is num && value.isFinite) return value.toInt();
  if (value is String) return int.tryParse(value.trim()) ?? fallback;
  return fallback;
}

int? _intOrNull(Object? value) {
  if (value == null) return null;
  if (value is int) return value;
  if (value is num && value.isFinite) return value.toInt();
  if (value is String) return int.tryParse(value.trim());
  return null;
}

double? _doubleOrNull(Object? value) {
  if (value == null) return null;
  if (value is num && value.isFinite) return value.toDouble();
  if (value is String) return double.tryParse(value.trim());
  return null;
}

bool _bool(Object? value, [bool fallback = false]) =>
    value is bool ? value : fallback;

DateTime? _dateTimeOrNull(Object? value) {
  if (value is! String || value.trim().isEmpty) return null;
  return DateTime.tryParse(value.trim());
}

String? _safeHttpUrl(Object? raw) {
  final value = _strOrNull(raw);
  if (value == null || value.length > 2048) return null;
  final uri = Uri.tryParse(value);
  if (uri == null ||
      (uri.scheme != 'https' && uri.scheme != 'http') ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty) {
    return null;
  }
  return uri.toString();
}

/// Rate limit metadata extracted from `X-RateLimit-*` and `Retry-After`.
@immutable
class HikarinagiRateLimit {
  const HikarinagiRateLimit({
    this.limit,
    this.remaining,
    this.resetAt,
    this.retryAfter,
  });

  final int? limit;
  final int? remaining;
  final DateTime? resetAt;
  final Duration? retryAfter;

  static HikarinagiRateLimit? fromHeaders(
    Map<String, String> headers, {
    DateTime? now,
  }) {
    final lower = {
      for (final e in headers.entries) e.key.toLowerCase(): e.value.trim(),
    };
    final limit = int.tryParse(lower['x-ratelimit-limit'] ?? '');
    final remaining = int.tryParse(lower['x-ratelimit-remaining'] ?? '');
    final resetRaw = lower['x-ratelimit-reset'];
    DateTime? resetAt;
    if (resetRaw != null && resetRaw.isNotEmpty) {
      final epoch = int.tryParse(resetRaw);
      if (epoch != null && epoch > 0) {
        final ms = epoch > 9999999999 ? epoch : epoch * 1000;
        resetAt = DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);
      } else {
        resetAt = DateTime.tryParse(resetRaw);
      }
    }
    Duration? retryAfter;
    final retryRaw = lower['retry-after'];
    if (retryRaw != null && retryRaw.isNotEmpty) {
      final seconds = int.tryParse(retryRaw);
      if (seconds != null && seconds >= 0) {
        retryAfter = Duration(seconds: seconds);
      } else {
        final when = _tryParseHttpDate(retryRaw);
        if (when != null) {
          final diff = when.difference((now ?? DateTime.now()).toUtc());
          retryAfter = diff.isNegative ? Duration.zero : diff;
        }
      }
    }
    if (limit == null &&
        remaining == null &&
        resetAt == null &&
        retryAfter == null) {
      return null;
    }
    return HikarinagiRateLimit(
      limit: limit,
      remaining: remaining,
      resetAt: resetAt,
      retryAfter: retryAfter,
    );
  }

  static DateTime? _tryParseHttpDate(String raw) {
    final iso = DateTime.tryParse(raw);
    if (iso != null) return iso.toUtc();
    // Minimal RFC 7231 IMF-fixdate parser without adding extra dependencies.
    final match = RegExp(
      r'^[A-Za-z]{3},\s+(\d{2})\s+([A-Za-z]{3})\s+(\d{4})\s+(\d{2}):(\d{2}):(\d{2})\s+GMT$',
    ).firstMatch(raw);
    if (match == null) return null;
    const months = {
      'jan': 1,
      'feb': 2,
      'mar': 3,
      'apr': 4,
      'may': 5,
      'jun': 6,
      'jul': 7,
      'aug': 8,
      'sep': 9,
      'oct': 10,
      'nov': 11,
      'dec': 12,
    };
    final month = months[match[2]!.toLowerCase()];
    if (month == null) return null;
    return DateTime.utc(
      int.parse(match[3]!),
      month,
      int.parse(match[1]!),
      int.parse(match[4]!),
      int.parse(match[5]!),
      int.parse(match[6]!),
    );
  }
}

/// Typed error parsed from the Hikarinagi OpenAPI v4 error envelope:
/// `{"success": false, "error": {"code": ..., "message": ..., "details": ...}}`.
@immutable
class HikarinagiApiError implements Exception {
  const HikarinagiApiError({
    required this.statusCode,
    required this.code,
    required this.message,
    this.mergedIntoId,
    this.mergedIntoType,
    this.rateLimit,
  });

  final int statusCode;
  final String code;
  final String message;
  final int? mergedIntoId;
  final HikarinagiEntryType? mergedIntoType;
  final HikarinagiRateLimit? rateLimit;

  Duration? get retryAfter => rateLimit?.retryAfter;

  bool get isMerged =>
      statusCode == 404 &&
      code == 'WIKI_RESOURCE_MERGED' &&
      mergedIntoId != null &&
      mergedIntoId! > 0;

  bool get isRateLimited => statusCode == 429 || code == 'COMMON_RATE_LIMITED';

  bool get isForbidden => statusCode == 403 || code == 'AUTH_FORBIDDEN';

  bool get isTokenInvalid =>
      statusCode == 401 &&
      (code == 'AUTH_TOKEN_INVALID' ||
          code.contains('REVOKED') ||
          code == 'AUTH_INVALID_TOKEN');

  bool get isTokenExpired =>
      statusCode == 401 &&
      (code == 'AUTH_TOKEN_EXPIRED' || code == 'TOKEN_EXPIRED');

  bool get isNsfwFiltered => code == 'SHIORI_NSFW_FILTERED';

  factory HikarinagiApiError.fromResponse({
    required int statusCode,
    Object? decodedBody,
    HikarinagiRateLimit? rateLimit,
  }) {
    final root = _map(decodedBody);
    final error = _map(root['error']);
    final code = _str(error['code']).isNotEmpty
        ? _str(error['code'])
        : 'HTTP_$statusCode';
    final message = _str(error['message']).isNotEmpty
        ? _str(error['message'])
        : 'Hikarinagi request failed ($statusCode)';
    final details = _map(error['details']);
    final mergedRaw = details['merged_into'];
    int? mergedId;
    HikarinagiEntryType? mergedType;
    if (mergedRaw is num || mergedRaw is String) {
      final candidate = _intOrNull(mergedRaw);
      if (candidate != null && candidate > 0) mergedId = candidate;
    } else if (mergedRaw is Map) {
      final mergedMap = _map(mergedRaw);
      final candidate = _intOrNull(mergedMap['id']);
      if (candidate != null && candidate > 0) mergedId = candidate;
      mergedType = HikarinagiEntryType.fromApi(mergedMap['type']);
    }
    return HikarinagiApiError(
      statusCode: statusCode,
      code: code,
      message: message,
      mergedIntoId: mergedId,
      mergedIntoType: mergedType,
      rateLimit: rateLimit,
    );
  }

  @override
  String toString() => 'HikarinagiApiError($statusCode, $code)';
}

/// Partial date matching `CatalogDateDto` and `CatalogReleaseDateDto`:
/// `YYYY`, `YYYY-MM`, or `YYYY-MM-DD`.
@immutable
class CatalogDateDto {
  const CatalogDateDto({this.date, this.precision, this.status});

  final String? date;
  final HikarinagiDatePrecision? precision;
  final String? status;

  String get displayText {
    final raw = date;
    if (raw == null || raw.isEmpty) return '';
    return switch (precision) {
      HikarinagiDatePrecision.year =>
        raw.length >= 4 ? raw.substring(0, 4) : raw,
      HikarinagiDatePrecision.month =>
        raw.length >= 7 ? raw.substring(0, 7) : raw,
      HikarinagiDatePrecision.day || null => raw,
    };
  }

  factory CatalogDateDto.fromJson(Object? raw) {
    final json = _map(raw);
    final value = _strOrNull(json['date']);
    final validDate =
        value != null &&
            RegExp(r'^\d{4}(?:-\d{2}(?:-\d{2})?)?$').hasMatch(value)
        ? value
        : null;
    return CatalogDateDto(
      date: validDate,
      precision: HikarinagiDatePrecision.fromApi(json['precision']),
      status: _strOrNull(json['status']),
    );
  }
}

/// Title DTO covering `CatalogReadNameDto`, `CatalogNameDto`, and
/// `CatalogGameTitleDto`.
@immutable
class CatalogReadNameDto {
  const CatalogReadNameDto({
    required this.original,
    this.chinese,
    this.reading,
    this.english,
  });

  final String original;
  final String? chinese;
  final String? reading;
  final String? english;

  String displayTitle({required bool preferChinese}) {
    if (preferChinese) {
      if (chinese != null && chinese!.isNotEmpty) return chinese!;
      if (original.isNotEmpty) return original;
      if (english != null && english!.isNotEmpty) return english!;
      return '';
    }
    if (english != null && english!.isNotEmpty) return english!;
    if (original.isNotEmpty) return original;
    if (chinese != null && chinese!.isNotEmpty) return chinese!;
    return '';
  }

  factory CatalogReadNameDto.fromJson(Object? raw) {
    final json = _map(raw);
    return CatalogReadNameDto(
      original: _str(json['original']),
      chinese: _strOrNull(json['chinese']),
      reading: _strOrNull(json['reading']),
      english: _strOrNull(json['english']),
    );
  }
}

/// Synopsis DTO matching `CatalogWorkIntroDto`.
@immutable
class CatalogWorkIntroDto {
  const CatalogWorkIntroDto({
    this.original,
    this.chinese,
    this.chineseMachineTranslated = false,
  });

  final String? original;
  final String? chinese;
  final bool chineseMachineTranslated;

  bool get showingMachineTranslatedChinese =>
      chineseMachineTranslated && chinese != null && chinese!.isNotEmpty;

  String displayText({required bool preferChinese}) {
    if (preferChinese) {
      if (chinese != null && chinese!.isNotEmpty) return chinese!;
      return original ?? '';
    }
    if (original != null && original!.isNotEmpty) return original!;
    return chinese ?? '';
  }

  factory CatalogWorkIntroDto.fromJson(Object? raw) {
    final json = _map(raw);
    return CatalogWorkIntroDto(
      original: _strOrNull(json['original']),
      chinese: _strOrNull(json['chinese']),
      chineseMachineTranslated: _bool(json['chinese_machine_translated']),
    );
  }
}

/// Plain image without safety ratings (`CatalogPlainImageDto`, e.g. avatars).
@immutable
class CatalogPlainImageDto {
  const CatalogPlainImageDto({
    required this.url,
    this.width,
    this.height,
    this.thumbHash,
  });

  final String url;
  final int? width;
  final int? height;
  final String? thumbHash;

  String? get safeUrl => _safeHttpUrl(url);

  static CatalogPlainImageDto? fromJsonOrNull(Object? raw) {
    if (raw is! Map) return null;
    final json = _map(raw);
    final url = _safeHttpUrl(json['url']);
    if (url == null) return null;
    return CatalogPlainImageDto(
      url: url,
      width: _intOrNull(json['width']),
      height: _intOrNull(json['height']),
      thumbHash: _strOrNull(json['thumb_hash']),
    );
  }
}

/// Rated catalog image (`CatalogImageDto` / `CatalogGameCoverDto`).
///
/// Conservative safety rule:
/// An image URL is exposed via [safeUrl] only when both ratings are explicitly
/// present and safe (`sexual == 0` and `violence` is `0` or `1`). Any image
/// with `sexual > 0`, `violence > 1`, or unrated (`null`) safety flags is
/// masked (`isSafeForDisplay == false`, `safeUrl == null`) so unrated or
/// explicit media is never rendered unexpectedly.
@immutable
class CatalogImageDto {
  const CatalogImageDto({
    required this.url,
    this.width,
    this.height,
    this.thumbHash,
    this.sexual,
    this.violence,
  });

  final String url;
  final int? width;
  final int? height;
  final String? thumbHash;
  final int? sexual;
  final int? violence;

  bool get isSafeForDisplay =>
      _safeHttpUrl(url) != null &&
      sexual != null &&
      sexual == 0 &&
      violence != null &&
      violence! >= 0 &&
      violence! <= 1;

  /// Returns `null` when masked by the conservative content-safety rule.
  String? get safeUrl => isSafeForDisplay ? _safeHttpUrl(url) : null;

  static CatalogImageDto? fromJsonOrNull(Object? raw) {
    if (raw is! Map) return null;
    final json = _map(raw);
    final url = _strOrNull(json['url']);
    if (url == null) return null;
    return CatalogImageDto(
      url: url,
      width: _intOrNull(json['width']),
      height: _intOrNull(json['height']),
      thumbHash: _strOrNull(json['thumb_hash']),
      sexual: _intOrNull(json['sexual']),
      violence: _intOrNull(json['violence']),
    );
  }
}

@immutable
class CatalogMakerDto {
  const CatalogMakerDto({required this.name, this.personId, this.producerId});

  final String name;
  final int? personId;
  final int? producerId;

  factory CatalogMakerDto.fromJson(Object? raw) {
    final json = _map(raw);
    return CatalogMakerDto(
      name: _str(json['name']),
      personId: _intOrNull(json['person_id']),
      producerId: _intOrNull(json['producer_id']),
    );
  }
}

@immutable
class CatalogTagDto {
  const CatalogTagDto({required this.id, required this.name, this.likes = 0});

  final int id;
  final String name;
  final int likes;

  factory CatalogTagDto.fromJson(Object? raw) {
    final json = _map(raw);
    return CatalogTagDto(
      id: _int(json['id']),
      name: _str(json['name']),
      likes: _int(json['likes']),
    );
  }
}

@immutable
class CatalogExternalIdDto {
  const CatalogExternalIdDto({
    required this.site,
    required this.value,
    required this.url,
  });

  final String site;
  final String value;
  final String url;

  factory CatalogExternalIdDto.fromJson(Object? raw) {
    final json = _map(raw);
    return CatalogExternalIdDto(
      site: _str(json['site']),
      value: _str(json['value']),
      url: _safeHttpUrl(json['url']) ?? '',
    );
  }
}

@immutable
class CatalogEditionDto {
  const CatalogEditionDto({required this.id, this.code, this.original = false});

  final int id;
  final String? code;
  final bool original;

  static CatalogEditionDto? fromJsonOrNull(Object? raw) {
    if (raw is! Map) return null;
    final json = _map(raw);
    return CatalogEditionDto(
      id: _int(json['id']),
      code: _strOrNull(json['code']),
      original: _bool(json['original']),
    );
  }
}

@immutable
class CatalogPriceDto {
  const CatalogPriceDto({
    required this.amount,
    this.currency,
    this.taxIncluded,
  });

  final String amount;
  final String? currency;
  final bool? taxIncluded;

  static CatalogPriceDto? fromJsonOrNull(Object? raw) {
    if (raw is! Map) return null;
    final json = _map(raw);
    final amount = _strOrNull(json['amount']);
    if (amount == null) return null;
    return CatalogPriceDto(
      amount: amount,
      currency: _strOrNull(json['currency']),
      taxIncluded: json['tax_included'] is bool
          ? json['tax_included']! as bool
          : null,
    );
  }
}

@immutable
class CatalogStatusCountsDto {
  const CatalogStatusCountsDto({
    this.plan = 0,
    this.going = 0,
    this.completed = 0,
    this.onHold = 0,
    this.dropped = 0,
  });

  final int plan;
  final int going;
  final int completed;
  final int onHold;
  final int dropped;

  factory CatalogStatusCountsDto.fromJson(Object? raw) {
    final json = _map(raw);
    return CatalogStatusCountsDto(
      plan: _int(json['PLAN']),
      going: _int(json['GOING']),
      completed: _int(json['COMPLETED']),
      onHold: _int(json['ON_HOLD']),
      dropped: _int(json['DROPPED']),
    );
  }
}

@immutable
class CatalogScoreCountDto {
  const CatalogScoreCountDto({required this.score, required this.count});

  final int score;
  final int count;

  factory CatalogScoreCountDto.fromJson(Object? raw) {
    final json = _map(raw);
    return CatalogScoreCountDto(
      score: _int(json['score']),
      count: _int(json['count']),
    );
  }
}

@immutable
class CatalogRatingDto {
  const CatalogRatingDto({
    this.average,
    this.count = 0,
    this.distribution = const [],
    this.statuses = const CatalogStatusCountsDto(),
  });

  final double? average;
  final int count;
  final List<CatalogScoreCountDto> distribution;
  final CatalogStatusCountsDto statuses;

  factory CatalogRatingDto.fromJson(Object? raw) {
    final json = _map(raw);
    return CatalogRatingDto(
      average: _doubleOrNull(json['average']),
      count: _int(json['count']),
      distribution: [
        for (final item in _list(json['distribution']))
          CatalogScoreCountDto.fromJson(item),
      ],
      statuses: CatalogStatusCountsDto.fromJson(json['statuses']),
    );
  }
}

@immutable
class CatalogTypedRefDto {
  const CatalogTypedRefDto({required this.type, required this.id});

  final HikarinagiEntryType type;
  final int id;

  static CatalogTypedRefDto? fromJsonOrNull(Object? raw) {
    if (raw is! Map) return null;
    final json = _map(raw);
    final type = HikarinagiEntryType.fromApi(json['type']);
    final id = _int(json['id']);
    if (type == null || id <= 0) return null;
    return CatalogTypedRefDto(type: type, id: id);
  }
}

@immutable
class CatalogLookupMatchDto {
  const CatalogLookupMatchDto({
    required this.type,
    required this.id,
    this.parents = const [],
  });

  final HikarinagiEntryType type;
  final int id;
  final List<CatalogTypedRefDto> parents;

  static CatalogLookupMatchDto? fromJsonOrNull(Object? raw) {
    if (raw is! Map) return null;
    final json = _map(raw);
    final type = HikarinagiEntryType.fromApi(json['type']);
    final id = _int(json['id']);
    if (type == null || id <= 0) return null;
    return CatalogLookupMatchDto(
      type: type,
      id: id,
      parents: [
        for (final parent in _list(json['parents']))
          ?CatalogTypedRefDto.fromJsonOrNull(parent),
      ],
    );
  }
}

@immutable
class CatalogLookupItemDto {
  const CatalogLookupItemDto({required this.value, this.matches = const []});

  final String value;
  final List<CatalogLookupMatchDto> matches;

  factory CatalogLookupItemDto.fromJson(Object? raw) {
    final json = _map(raw);
    return CatalogLookupItemDto(
      value: _str(json['value']),
      matches: [
        for (final item in _list(json['matches']))
          ?CatalogLookupMatchDto.fromJsonOrNull(item),
      ],
    );
  }
}

@immutable
class CatalogLookupDto {
  const CatalogLookupDto({this.items = const []});

  final List<CatalogLookupItemDto> items;

  factory CatalogLookupDto.fromJson(Object? raw) {
    final json = _map(raw);
    return CatalogLookupDto(
      items: [
        for (final item in _list(json['items']))
          CatalogLookupItemDto.fromJson(item),
      ],
    );
  }
}

@immutable
class CatalogWorkSummaryDto {
  const CatalogWorkSummaryDto({
    required this.type,
    required this.id,
    required this.title,
    required this.url,
    this.cover,
    this.date = const CatalogDateDto(),
    this.makers = const [],
    this.nsfw = false,
    this.otome = false,
  });

  final HikarinagiEntryType type;
  final int id;
  final CatalogReadNameDto title;
  final String url;
  final CatalogImageDto? cover;
  final CatalogDateDto date;
  final List<CatalogMakerDto> makers;
  final bool nsfw;
  final bool otome;

  static CatalogWorkSummaryDto? fromJsonOrNull(Object? raw) {
    if (raw is! Map) return null;
    final json = _map(raw);
    final type = HikarinagiEntryType.fromApi(json['type']);
    final id = _int(json['id']);
    if (type == null || !type.isWork || id <= 0) return null;
    return CatalogWorkSummaryDto(
      type: type,
      id: id,
      title: CatalogReadNameDto.fromJson(json['title']),
      url:
          _safeHttpUrl(json['url']) ??
          'https://www.hikarinagi.org/${type.routeSegment}/$id',
      cover: CatalogImageDto.fromJsonOrNull(json['cover']),
      date: CatalogDateDto.fromJson(json['date']),
      makers: [
        for (final m in _list(json['makers'])) CatalogMakerDto.fromJson(m),
      ],
      nsfw: _bool(json['nsfw']),
      otome: _bool(json['otome']),
    );
  }
}

/// Shared view interface for light novel, manga, and galgame details.
abstract interface class HikarinagiWorkDetail {
  HikarinagiEntryType get type;
  int get id;
  String get url;
  CatalogReadNameDto get title;
  List<String> get aliases;
  CatalogWorkIntroDto get intro;
  CatalogImageDto? get primaryCover;
  CatalogDateDto get startDate;
  List<CatalogExternalIdDto> get externalIds;
  bool get nsfw;
  bool get otome;
  List<CatalogTagDto> get tags;
  CatalogRatingDto get rating;
  String? get website;
}

@immutable
class CatalogLightNovelDto implements HikarinagiWorkDetail {
  const CatalogLightNovelDto({
    required this.id,
    required this.url,
    required this.title,
    this.aliases = const [],
    this.intro = const CatalogWorkIntroDto(),
    this.cover,
    this.publicationStatus,
    this.start = const CatalogDateDto(),
    this.volumeCount = 0,
    this.authors = const [],
    this.labels = const [],
    this.publishers = const [],
    this.website,
    this.externalIds = const [],
    this.nsfw = false,
    this.otome = false,
    this.tags = const [],
    this.rating = const CatalogRatingDto(),
    this.createdAt,
    this.revisedAt,
  });

  @override
  HikarinagiEntryType get type => HikarinagiEntryType.lightNovel;
  @override
  final int id;
  @override
  final String url;
  @override
  final CatalogReadNameDto title;
  @override
  final List<String> aliases;
  @override
  final CatalogWorkIntroDto intro;
  final CatalogImageDto? cover;
  @override
  CatalogImageDto? get primaryCover => cover;
  final HikarinagiPublicationStatus? publicationStatus;
  final CatalogDateDto start;
  @override
  CatalogDateDto get startDate => start;
  final int volumeCount;
  final List<CatalogMakerDto> authors;
  final List<CatalogMakerDto> labels;
  final List<CatalogMakerDto> publishers;
  @override
  final String? website;
  @override
  final List<CatalogExternalIdDto> externalIds;
  @override
  final bool nsfw;
  @override
  final bool otome;
  @override
  final List<CatalogTagDto> tags;
  @override
  final CatalogRatingDto rating;
  final DateTime? createdAt;
  final DateTime? revisedAt;

  factory CatalogLightNovelDto.fromJson(Object? raw) {
    final json = _map(raw);
    final id = _int(json['id']);
    return CatalogLightNovelDto(
      id: id,
      url:
          _safeHttpUrl(json['url']) ??
          'https://www.hikarinagi.org/light-novels/$id',
      title: CatalogReadNameDto.fromJson(json['title']),
      aliases: [
        for (final a in _list(json['aliases']))
          if (_str(a).isNotEmpty) _str(a),
      ],
      intro: CatalogWorkIntroDto.fromJson(json['intro']),
      cover: CatalogImageDto.fromJsonOrNull(json['cover']),
      publicationStatus: HikarinagiPublicationStatus.fromApi(
        json['publication_status'],
      ),
      start: CatalogDateDto.fromJson(json['start']),
      volumeCount: _int(json['volume_count']),
      authors: [
        for (final m in _list(json['authors'])) CatalogMakerDto.fromJson(m),
      ],
      labels: [
        for (final m in _list(json['labels'])) CatalogMakerDto.fromJson(m),
      ],
      publishers: [
        for (final m in _list(json['publishers'])) CatalogMakerDto.fromJson(m),
      ],
      website: _safeHttpUrl(json['website']),
      externalIds: [
        for (final e in _list(json['external_ids']))
          CatalogExternalIdDto.fromJson(e),
      ],
      nsfw: _bool(json['nsfw']),
      otome: _bool(json['otome']),
      tags: [for (final t in _list(json['tags'])) CatalogTagDto.fromJson(t)],
      rating: CatalogRatingDto.fromJson(json['rating']),
      createdAt: _dateTimeOrNull(json['created_at']),
      revisedAt: _dateTimeOrNull(json['revised_at']),
    );
  }
}

@immutable
class CatalogMangaDto implements HikarinagiWorkDetail {
  const CatalogMangaDto({
    required this.id,
    required this.url,
    required this.title,
    this.aliases = const [],
    this.intro = const CatalogWorkIntroDto(),
    this.cover,
    this.publicationStatus,
    this.start = const CatalogDateDto(),
    this.volumeCount = 0,
    this.authors = const [],
    this.labels = const [],
    this.publishers = const [],
    this.website,
    this.externalIds = const [],
    this.nsfw = false,
    this.otome = false,
    this.tags = const [],
    this.rating = const CatalogRatingDto(),
    this.audience,
    this.latestChapterAt,
    this.createdAt,
    this.revisedAt,
  });

  @override
  HikarinagiEntryType get type => HikarinagiEntryType.manga;
  @override
  final int id;
  @override
  final String url;
  @override
  final CatalogReadNameDto title;
  @override
  final List<String> aliases;
  @override
  final CatalogWorkIntroDto intro;
  final CatalogImageDto? cover;
  @override
  CatalogImageDto? get primaryCover => cover;
  final HikarinagiPublicationStatus? publicationStatus;
  final CatalogDateDto start;
  @override
  CatalogDateDto get startDate => start;
  final int volumeCount;
  final List<CatalogMakerDto> authors;
  final List<CatalogMakerDto> labels;
  final List<CatalogMakerDto> publishers;
  @override
  final String? website;
  @override
  final List<CatalogExternalIdDto> externalIds;
  @override
  final bool nsfw;
  @override
  final bool otome;
  @override
  final List<CatalogTagDto> tags;
  @override
  final CatalogRatingDto rating;
  final String? audience;
  final DateTime? latestChapterAt;
  final DateTime? createdAt;
  final DateTime? revisedAt;

  factory CatalogMangaDto.fromJson(Object? raw) {
    final json = _map(raw);
    final id = _int(json['id']);
    return CatalogMangaDto(
      id: id,
      url: _safeHttpUrl(json['url']) ?? 'https://www.hikarinagi.org/mangas/$id',
      title: CatalogReadNameDto.fromJson(json['title']),
      aliases: [
        for (final a in _list(json['aliases']))
          if (_str(a).isNotEmpty) _str(a),
      ],
      intro: CatalogWorkIntroDto.fromJson(json['intro']),
      cover: CatalogImageDto.fromJsonOrNull(json['cover']),
      publicationStatus: HikarinagiPublicationStatus.fromApi(
        json['publication_status'],
      ),
      start: CatalogDateDto.fromJson(json['start']),
      volumeCount: _int(json['volume_count']),
      authors: [
        for (final m in _list(json['authors'])) CatalogMakerDto.fromJson(m),
      ],
      labels: [
        for (final m in _list(json['labels'])) CatalogMakerDto.fromJson(m),
      ],
      publishers: [
        for (final m in _list(json['publishers'])) CatalogMakerDto.fromJson(m),
      ],
      website: _safeHttpUrl(json['website']),
      externalIds: [
        for (final e in _list(json['external_ids']))
          CatalogExternalIdDto.fromJson(e),
      ],
      nsfw: _bool(json['nsfw']),
      otome: _bool(json['otome']),
      tags: [for (final t in _list(json['tags'])) CatalogTagDto.fromJson(t)],
      rating: CatalogRatingDto.fromJson(json['rating']),
      audience: _strOrNull(json['audience']),
      latestChapterAt: _dateTimeOrNull(json['latest_chapter_at']),
      createdAt: _dateTimeOrNull(json['created_at']),
      revisedAt: _dateTimeOrNull(json['revised_at']),
    );
  }
}

@immutable
class CatalogGalgameDto implements HikarinagiWorkDetail {
  const CatalogGalgameDto({
    required this.id,
    required this.url,
    required this.title,
    this.aliases = const [],
    this.intro = const CatalogWorkIntroDto(),
    this.genre,
    this.release = const CatalogDateDto(),
    this.firstReleaseId,
    this.platforms = const [],
    this.originalLanguage,
    this.languages = const [],
    this.ageRating,
    this.nsfw = false,
    this.otome = false,
    this.developers = const [],
    this.publishers = const [],
    this.covers = const [],
    this.screenshots = const [],
    this.website,
    this.externalIds = const [],
    this.tags = const [],
    this.rating = const CatalogRatingDto(),
    this.createdAt,
    this.revisedAt,
  });

  @override
  HikarinagiEntryType get type => HikarinagiEntryType.galgame;
  @override
  final int id;
  @override
  final String url;
  @override
  final CatalogReadNameDto title;
  @override
  final List<String> aliases;
  @override
  final CatalogWorkIntroDto intro;
  final String? genre;
  final CatalogDateDto release;
  @override
  CatalogDateDto get startDate => release;
  final int? firstReleaseId;
  final List<String> platforms;
  final String? originalLanguage;
  final List<String> languages;
  final HikarinagiAgeRating? ageRating;
  @override
  final bool nsfw;
  @override
  final bool otome;
  final List<CatalogMakerDto> developers;
  final List<CatalogMakerDto> publishers;
  final List<CatalogImageDto> covers;
  final List<CatalogImageDto> screenshots;
  @override
  CatalogImageDto? get primaryCover =>
      covers.where((c) => c.isSafeForDisplay).firstOrNull ?? covers.firstOrNull;
  @override
  final String? website;
  @override
  final List<CatalogExternalIdDto> externalIds;
  @override
  final List<CatalogTagDto> tags;
  @override
  final CatalogRatingDto rating;
  final DateTime? createdAt;
  final DateTime? revisedAt;

  factory CatalogGalgameDto.fromJson(Object? raw) {
    final json = _map(raw);
    final id = _int(json['id']);
    return CatalogGalgameDto(
      id: id,
      url:
          _safeHttpUrl(json['url']) ??
          'https://www.hikarinagi.org/galgames/$id',
      title: CatalogReadNameDto.fromJson(json['title']),
      aliases: [
        for (final a in _list(json['aliases']))
          if (_str(a).isNotEmpty) _str(a),
      ],
      intro: CatalogWorkIntroDto.fromJson(json['intro']),
      genre: _strOrNull(json['genre']),
      release: CatalogDateDto.fromJson(json['release']),
      firstReleaseId: _intOrNull(json['first_release_id']),
      platforms: [
        for (final p in _list(json['platforms']))
          if (_str(p).isNotEmpty) _str(p),
      ],
      originalLanguage: _strOrNull(json['original_language']),
      languages: [
        for (final l in _list(json['languages']))
          if (_str(l).isNotEmpty) _str(l),
      ],
      ageRating: HikarinagiAgeRating.fromApi(json['age_rating']),
      nsfw: _bool(json['nsfw']),
      otome: _bool(json['otome']),
      developers: [
        for (final m in _list(json['developers'])) CatalogMakerDto.fromJson(m),
      ],
      publishers: [
        for (final m in _list(json['publishers'])) CatalogMakerDto.fromJson(m),
      ],
      covers: [
        for (final c in _list(json['covers']))
          ?CatalogImageDto.fromJsonOrNull(c),
      ],
      screenshots: [
        for (final s in _list(json['screenshots']))
          ?CatalogImageDto.fromJsonOrNull(s),
      ],
      website: _safeHttpUrl(json['website']),
      externalIds: [
        for (final e in _list(json['external_ids']))
          CatalogExternalIdDto.fromJson(e),
      ],
      tags: [for (final t in _list(json['tags'])) CatalogTagDto.fromJson(t)],
      rating: CatalogRatingDto.fromJson(json['rating']),
      createdAt: _dateTimeOrNull(json['created_at']),
      revisedAt: _dateTimeOrNull(json['revised_at']),
    );
  }
}

@immutable
class CatalogVolumeItemDto {
  const CatalogVolumeItemDto({
    required this.type,
    required this.id,
    required this.url,
    required this.title,
    this.number,
    this.position,
    this.edition,
    this.release = const CatalogDateDto(),
    this.isbn,
    this.price,
    this.pages,
    this.format,
    this.cover,
  });

  final HikarinagiEntryType type;
  final int id;
  final String url;
  final CatalogReadNameDto title;
  final String? number;
  final int? position;
  final CatalogEditionDto? edition;
  final CatalogDateDto release;
  final String? isbn;
  final CatalogPriceDto? price;
  final int? pages;
  final HikarinagiBookFormat? format;
  final CatalogImageDto? cover;

  /// Sorts volumes keeping original edition first, then by [position]
  /// (nulls last), then by [id]. Display should always use [number].
  static List<CatalogVolumeItemDto> sortVolumes(
    Iterable<CatalogVolumeItemDto> items,
  ) {
    final sorted = items.toList();
    sorted.sort((a, b) {
      final aOrig = a.edition?.original == true ? 0 : 1;
      final bOrig = b.edition?.original == true ? 0 : 1;
      if (aOrig != bOrig) return aOrig.compareTo(bOrig);
      final aEd = a.edition?.id ?? 0x7fffffff;
      final bEd = b.edition?.id ?? 0x7fffffff;
      if (aEd != bEd) return aEd.compareTo(bEd);
      final aPos = a.position ?? 0x7fffffff;
      final bPos = b.position ?? 0x7fffffff;
      if (aPos != bPos) return aPos.compareTo(bPos);
      return a.id.compareTo(b.id);
    });
    return sorted;
  }

  factory CatalogVolumeItemDto.fromJson(Object? raw) {
    final json = _map(raw);
    final type =
        HikarinagiEntryType.fromApi(json['type']) ??
        HikarinagiEntryType.lightNovelVolume;
    final id = _int(json['id']);
    return CatalogVolumeItemDto(
      type: type,
      id: id,
      url:
          _safeHttpUrl(json['url']) ??
          'https://www.hikarinagi.org/${type.routeSegment}/$id',
      title: CatalogReadNameDto.fromJson(json['title']),
      number: _strOrNull(json['number']),
      position: _intOrNull(json['position']),
      edition: CatalogEditionDto.fromJsonOrNull(json['edition']),
      release: CatalogDateDto.fromJson(json['release']),
      isbn: _strOrNull(json['isbn']),
      price: CatalogPriceDto.fromJsonOrNull(json['price']),
      pages: _intOrNull(json['pages']),
      format: HikarinagiBookFormat.fromApi(json['format']),
      cover: CatalogImageDto.fromJsonOrNull(json['cover']),
    );
  }
}

/// Full volume detail (`GET /v4/{light-novel-volumes|manga-volumes}/{id}`).
@immutable
class CatalogVolumeDto {
  const CatalogVolumeDto({
    required this.type,
    required this.id,
    required this.url,
    required this.title,
    this.number,
    this.position,
    this.isbn,
    this.format,
    this.release = const CatalogDateDto(),
    this.cover,
    this.series,
  });

  final HikarinagiEntryType type;
  final int id;
  final String url;
  final CatalogReadNameDto title;
  final String? number;
  final int? position;
  final String? isbn;
  final HikarinagiBookFormat? format;
  final CatalogDateDto release;
  final CatalogImageDto? cover;
  final CatalogWorkSummaryDto? series;

  factory CatalogVolumeDto.fromJson(Object? raw) {
    final json = _map(raw);
    final type =
        HikarinagiEntryType.fromApi(json['type']) ??
        HikarinagiEntryType.lightNovelVolume;
    final id = _int(json['id']);
    return CatalogVolumeDto(
      type: type,
      id: id,
      url:
          _safeHttpUrl(json['url']) ??
          'https://www.hikarinagi.org/${type.routeSegment}/$id',
      title: CatalogReadNameDto.fromJson(json['title']),
      number: _strOrNull(json['number']),
      position: _intOrNull(json['position']),
      isbn: _strOrNull(json['isbn']),
      format: HikarinagiBookFormat.fromApi(json['format']),
      release: CatalogDateDto.fromJson(json['release']),
      cover: CatalogImageDto.fromJsonOrNull(json['cover']),
      series: CatalogWorkSummaryDto.fromJsonOrNull(json['series']),
    );
  }
}

@immutable
class CatalogSearchPageDto {
  const CatalogSearchPageDto({
    this.items = const [],
    this.page = 1,
    this.pageSize = 10,
    this.totalItems = 0,
    this.totalPages = 0,
    this.filteredNsfwCount = 0,
  });

  final List<CatalogWorkSummaryDto> items;
  final int page;
  final int pageSize;
  final int totalItems;
  final int totalPages;
  final int filteredNsfwCount;

  bool get hasMore => page < totalPages;

  factory CatalogSearchPageDto.fromJson(Object? raw) {
    final json = _map(raw);
    final meta = _map(json['meta']);
    final items = <CatalogWorkSummaryDto>[];
    var filtered = 0;
    for (final entry in _list(json['items'])) {
      final work = CatalogWorkSummaryDto.fromJsonOrNull(entry);
      if (work == null) continue;
      if (work.nsfw) {
        filtered++;
        continue;
      }
      items.add(work);
    }
    return CatalogSearchPageDto(
      items: items,
      page: _int(meta['page'], 1),
      pageSize: _int(meta['page_size'], 10),
      totalItems: _int(meta['total_items']),
      totalPages: _int(meta['total_pages']),
      filteredNsfwCount: filtered,
    );
  }
}

@immutable
class CatalogUserDto {
  const CatalogUserDto({
    required this.id,
    required this.name,
    required this.url,
    this.nickname,
    this.avatar,
    this.headerImage,
    this.bio,
    this.signature,
    this.followingCount = 0,
    this.followerCount = 0,
  });

  final int id;
  final String name;
  final String url;
  final String? nickname;
  final CatalogPlainImageDto? avatar;
  final CatalogPlainImageDto? headerImage;
  final String? bio;
  final String? signature;
  final int followingCount;
  final int followerCount;

  String get displayName =>
      (nickname != null && nickname!.isNotEmpty) ? nickname! : name;

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'url': url,
    'nickname': nickname,
    if (avatar != null)
      'avatar': {
        'url': avatar!.url,
        'width': avatar!.width,
        'height': avatar!.height,
        'thumb_hash': avatar!.thumbHash,
      },
    if (headerImage != null)
      'header_image': {
        'url': headerImage!.url,
        'width': headerImage!.width,
        'height': headerImage!.height,
        'thumb_hash': headerImage!.thumbHash,
      },
    'bio': bio,
    'signature': signature,
    'following_count': followingCount,
    'follower_count': followerCount,
  };

  factory CatalogUserDto.fromJson(Object? raw) {
    final json = _map(raw);
    final id = _int(json['id']);
    final name = _str(json['name']);
    return CatalogUserDto(
      id: id,
      name: name,
      url: _safeHttpUrl(json['url']) ?? 'https://www.hikarinagi.org/users/$id',
      nickname: _strOrNull(json['nickname']),
      avatar: CatalogPlainImageDto.fromJsonOrNull(json['avatar']),
      headerImage: CatalogPlainImageDto.fromJsonOrNull(json['header_image']),
      bio: _strOrNull(json['bio']),
      signature: _strOrNull(json['signature']),
      followingCount: _int(json['following_count']),
      followerCount: _int(json['follower_count']),
    );
  }
}

@immutable
class CatalogReviewDto {
  const CatalogReviewDto({
    required this.text,
    this.spoiler = false,
    this.likeCount = 0,
    this.dislikeCount = 0,
  });

  final String text;
  final bool spoiler;
  final int likeCount;
  final int dislikeCount;

  static CatalogReviewDto? fromJsonOrNull(Object? raw) {
    if (raw is! Map) return null;
    final json = _map(raw);
    final text = _strOrNull(json['text']);
    if (text == null) return null;
    return CatalogReviewDto(
      text: text,
      spoiler: _bool(json['spoiler']),
      likeCount: _int(json['like_count']),
      dislikeCount: _int(json['dislike_count']),
    );
  }
}

/// Unified record base for light novel, manga, and galgame records.
@immutable
class CatalogWorkRecordDto {
  const CatalogWorkRecordDto({
    this.status,
    this.statusPrivate = false,
    this.statusChangedAt,
    this.score,
    this.review,
    this.scoredAt,
    this.createdAt,
    this.timeToFinishMinutes,
    this.aspectScores = const {},
  });

  final HikarinagiRecordStatus? status;
  final bool statusPrivate;
  final DateTime? statusChangedAt;
  final int? score;
  final CatalogReviewDto? review;
  final DateTime? scoredAt;
  final DateTime? createdAt;
  final int? timeToFinishMinutes;
  final Map<String, int?> aspectScores;

  factory CatalogWorkRecordDto.fromJson(Object? raw) {
    final json = _map(raw);
    final scores = _map(json['scores']);
    return CatalogWorkRecordDto(
      status: HikarinagiRecordStatus.fromApi(json['status']),
      statusPrivate: _bool(json['status_private']),
      statusChangedAt: _dateTimeOrNull(json['status_changed_at']),
      score: _intOrNull(json['score']),
      review: CatalogReviewDto.fromJsonOrNull(json['review']),
      scoredAt: _dateTimeOrNull(json['scored_at']),
      createdAt: _dateTimeOrNull(json['created_at']),
      timeToFinishMinutes: _intOrNull(json['time_to_finish_minutes']),
      aspectScores: {
        for (final entry in scores.entries) entry.key: _intOrNull(entry.value),
      },
    );
  }
}

/// Alias DTOs matching OpenAPI v4 names.
typedef CatalogNovelRecordDto = CatalogWorkRecordDto;
typedef CatalogMangaRecordDto = CatalogWorkRecordDto;
typedef CatalogGameRecordDto = CatalogWorkRecordDto;

@immutable
class CatalogItemCountsDto {
  const CatalogItemCountsDto({
    this.galgame = 0,
    this.lightNovel = 0,
    this.manga = 0,
  });

  final int galgame;
  final int lightNovel;
  final int manga;

  int get total => galgame + lightNovel + manga;

  factory CatalogItemCountsDto.fromJson(Object? raw) {
    final json = _map(raw);
    return CatalogItemCountsDto(
      galgame: _int(json['GALGAME']),
      lightNovel: _int(json['LIGHT_NOVEL']),
      manga: _int(json['MANGA']),
    );
  }
}

@immutable
class CatalogCollectionDto {
  const CatalogCollectionDto({
    required this.id,
    required this.name,
    this.description,
    this.isPrivate = false,
    this.isDefault = false,
    this.itemCounts = const CatalogItemCountsDto(),
  });

  final int id;
  final String name;
  final String? description;
  final bool isPrivate;
  final bool isDefault;
  final CatalogItemCountsDto itemCounts;

  factory CatalogCollectionDto.fromJson(Object? raw) {
    final json = _map(raw);
    return CatalogCollectionDto(
      id: _int(json['id']),
      name: _str(json['name']),
      description: _strOrNull(json['description']),
      isPrivate: _bool(json['is_private']),
      isDefault: _bool(json['is_default']),
      itemCounts: CatalogItemCountsDto.fromJson(json['item_counts']),
    );
  }
}

const _hikarinagiHosts = {'hikarinagi.org', 'www.hikarinagi.org'};

const _forbiddenQueryKeys = {
  'access_token',
  'refresh_token',
  'id_token',
  'oauth_token',
  'auth_token',
  'token',
  'token_type',
  'auth',
  'code',
  'code_verifier',
  'code_challenge',
  'client_secret',
  'secret',
  'state',
  'session',
  'sid',
  'password',
  'api_key',
  'apikey',
  'signature',
  'sig',
};

/// Validated canonical Hikarinagi catalog link:
/// `https://www.hikarinagi.org/{light-novels|light-novel-volumes|mangas|manga-volumes|galgames}/{id}`.
@immutable
class HikarinagiLink {
  const HikarinagiLink(this.entryType, this.id);

  final HikarinagiEntryType entryType;
  final int id;

  bool get isVolume => entryType.isVolume;
  HikarinagiEntryType? get seriesEntryType => entryType.seriesType;
  String get path => '/${entryType.routeSegment}/$id';
  String get siteUrl => 'https://www.hikarinagi.org$path';

  static final _bare = RegExp(
    r'^(?:www\.)?hikarinagi\.org/',
    caseSensitive: false,
  );
  static final _dotTraversal = RegExp(
    r'(?:^|/)(\.|%2e){1,2}(?:/|$)',
    caseSensitive: false,
  );
  static final _positiveId = RegExp(r'^[1-9]\d{0,9}$');

  static HikarinagiLink? parse(String raw, {bool relative = false}) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty ||
        trimmed.length > 2048 ||
        trimmed.contains(r'\') ||
        _dotTraversal.hasMatch(trimmed) ||
        BangumiLink.sensitive(trimmed)) {
      return null;
    }
    final normalized = _bare.hasMatch(trimmed) ? 'https://$trimmed' : trimmed;
    final uri = Uri.tryParse(normalized);
    if (uri == null || uri.userInfo.isNotEmpty || uri.hasPort) return null;

    if (uri.hasQuery) {
      for (final key in uri.queryParametersAll.keys) {
        final lower = key.toLowerCase();
        if (_forbiddenQueryKeys.contains(lower) ||
            lower.contains('token') ||
            lower.contains('secret') ||
            lower.contains('auth')) {
          return null;
        }
      }
    }
    if (uri.hasFragment && BangumiLink.sensitive(uri.fragment)) {
      return null;
    }

    final parts = uri.pathSegments.where((s) => s.isNotEmpty).toList();
    if (parts.isEmpty) return null;

    final isHttpsOrHttp =
        (uri.isScheme('https') || uri.isScheme('http')) &&
        _hikarinagiHosts.contains(uri.host.toLowerCase());
    final isShiori =
        uri.isScheme('shiori') && uri.host.toLowerCase() == 'hikarinagi';

    if (!isHttpsOrHttp && !isShiori) {
      if (!relative ||
          uri.hasScheme ||
          uri.hasAuthority ||
          parts.first.toLowerCase() != 'hikarinagi') {
        return null;
      }
      parts.removeAt(0);
    }

    if (parts.length != 2) return null;
    final entryType = HikarinagiEntryType.fromRouteSegment(parts[0]);
    if (entryType == null) return null;
    final rawId = parts[1];
    if (!_positiveId.hasMatch(rawId)) return null;
    final id = int.tryParse(rawId);
    if (id == null || id <= 0) return null;
    return HikarinagiLink(entryType, id);
  }

  @override
  bool operator ==(Object other) =>
      other is HikarinagiLink && other.entryType == entryType && other.id == id;

  @override
  int get hashCode => Object.hash(entryType, id);

  @override
  String toString() => 'HikarinagiLink(${entryType.apiValue}, $id)';
}

/// Extracts validated, deduplicated ISBN-13 codes from a Bangumi infobox map
/// (`BangumiSubject.info` or raw JSON infobox values). Converts valid ISBN-10
/// values to ISBN-13 automatically.
List<String> extractIsbn13FromInfobox(Map<String, Object?> info) {
  final out = <String>[];
  final seen = <String>{};

  void addCandidate(String raw) {
    for (final token in raw.split(RegExp(r'[\s、,，;；/|]+'))) {
      final compact = token
          .toUpperCase()
          .replaceAll(RegExp(r'[-‐‑‒–—]'), '')
          .replaceAll(RegExp(r'^ISBN(?:-?1[03])?:?'), '');
      String? isbn13;
      if (_isValidIsbn13(compact)) {
        isbn13 = compact;
      } else if (_isValidIsbn10(compact)) {
        isbn13 = _isbn10ToIsbn13(compact);
      }
      if (isbn13 != null && seen.add(isbn13)) {
        out.add(isbn13);
      }
    }
  }

  void walkValue(Object? value) {
    if (value is String) {
      addCandidate(value);
    } else if (value is List) {
      for (final item in value) {
        walkValue(item);
      }
    } else if (value is Map) {
      final inner = value['v'] ?? value['value'] ?? value['values'];
      if (inner != null) walkValue(inner);
    }
  }

  for (final entry in info.entries) {
    final key = entry.key.trim().toLowerCase();
    if (key.contains('isbn') || key == 'ean') {
      walkValue(entry.value);
    }
  }
  return out;
}

bool _isValidIsbn13(String digits) {
  if (!RegExp(r'^(?:978|979)\d{10}$').hasMatch(digits)) return false;
  var sum = 0;
  for (var i = 0; i < 12; i++) {
    final d = digits.codeUnitAt(i) - 0x30;
    sum += i.isEven ? d : d * 3;
  }
  final check = (10 - (sum % 10)) % 10;
  return check == digits.codeUnitAt(12) - 0x30;
}

bool _isValidIsbn10(String digits) {
  if (!RegExp(r'^\d{9}[\dX]$').hasMatch(digits)) return false;
  var sum = 0;
  for (var i = 0; i < 9; i++) {
    sum += (digits.codeUnitAt(i) - 0x30) * (10 - i);
  }
  final last = digits[9] == 'X' ? 10 : digits.codeUnitAt(9) - 0x30;
  return (sum + last) % 11 == 0;
}

String _isbn10ToIsbn13(String isbn10) {
  final stem = '978${isbn10.substring(0, 9)}';
  var sum = 0;
  for (var i = 0; i < 12; i++) {
    final d = stem.codeUnitAt(i) - 0x30;
    sum += i.isEven ? d : d * 3;
  }
  final check = (10 - (sum % 10)) % 10;
  return '$stem$check';
}
