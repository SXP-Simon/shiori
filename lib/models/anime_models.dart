import 'dart:convert';

import 'package:shiori/models/playback_sections.dart';

enum TitleLanguage { en, jp }

enum AudioTrack { sub, dub }

/// Catalogue and tracker are independent choices. A switch to the mainland
/// catalogue never destroys the user's English catalogue setting.
enum ViewingMode { english, mainland }

/// Chronological time bucket used to group watch history entries.
enum WatchHistoryBucket { today, yesterday, thisWeek, earlier }

List<String> _genres(Object? value) => value is List
    ? value
          .whereType<String>()
          .where((s) => s.isNotEmpty && s.length <= 36)
          .take(16)
          .toList()
    : const [];

class AnimeCardItem {
  const AnimeCardItem({
    required this.slug,
    required this.infoUrl,
    required this.enTitle,
    required this.jpTitle,
    required this.posterUrl,
    this.backdropUrl = '',
    this.latestEp = '',
    this.subCount = 0,
    this.dubCount = 0,
    this.meta = '',
    this.genres = const [],
    this.rank,
    this.directWatchUrl = '',
    this.ref = '',
    this.bangumiType,
  });

  final String slug;
  final String infoUrl;
  final String enTitle;
  final String jpTitle;
  final String posterUrl;
  final String backdropUrl;
  final String latestEp;
  final int subCount;
  final int dubCount;
  final String meta;
  final List<String> genres;
  final int? rank;
  final String directWatchUrl;
  final String ref;
  final int? bangumiType;

  String titleFor(TitleLanguage lang) =>
      lang == TitleLanguage.jp && jpTitle.isNotEmpty ? jpTitle : enTitle;

  String get bestArtworkUrl => backdropUrl.isNotEmpty ? backdropUrl : posterUrl;

  Map<String, dynamic> toJson() => {
    'slug': slug,
    'infoUrl': infoUrl,
    'enTitle': enTitle,
    'jpTitle': jpTitle,
    'posterUrl': posterUrl,
    'backdropUrl': backdropUrl,
    'latestEp': latestEp,
    'subCount': subCount,
    'dubCount': dubCount,
    'meta': meta,
    if (genres.isNotEmpty) 'genres': genres,
    'rank': rank,
    'directWatchUrl': directWatchUrl,
    'ref': ref,
    if (bangumiType != null) 'bangumiType': bangumiType,
  };

  factory AnimeCardItem.fromJson(Map<String, dynamic> json) => AnimeCardItem(
    slug: (json['slug'] ?? '').toString(),
    infoUrl: (json['infoUrl'] ?? '').toString(),
    enTitle: (json['enTitle'] ?? '').toString(),
    jpTitle: (json['jpTitle'] ?? '').toString(),
    posterUrl: (json['posterUrl'] ?? '').toString(),
    backdropUrl: (json['backdropUrl'] ?? '').toString(),
    latestEp: (json['latestEp'] ?? '').toString(),
    subCount: (json['subCount'] is int)
        ? json['subCount'] as int
        : int.tryParse('${json['subCount'] ?? 0}') ?? 0,
    dubCount: (json['dubCount'] is int)
        ? json['dubCount'] as int
        : int.tryParse('${json['dubCount'] ?? 0}') ?? 0,
    meta: (json['meta'] ?? '').toString(),
    genres: _genres(json['genres']),
    rank: json['rank'] is int ? json['rank'] as int : null,
    directWatchUrl: (json['directWatchUrl'] ?? '').toString(),
    ref: (json['ref'] ?? '').toString(),
    bangumiType: json['bangumiType'] is int ? json['bangumiType'] as int : null,
  );
}

class HomeFeed {
  const HomeFeed({
    required this.featured,
    required this.fresh,
    required this.topWeek,
    required this.topAll,
  });

  final List<AnimeCardItem> featured;
  final List<AnimeCardItem> fresh;
  final List<AnimeCardItem> topWeek;
  final List<AnimeCardItem> topAll;

  static final _localSlug = RegExp(r'^[A-Za-z0-9_-]{1,255}$');

  static bool validCard(AnimeCardItem c) =>
      c.slug.trim().isNotEmpty &&
      (c.infoUrl.trim().isNotEmpty || _localSlug.hasMatch(c.slug)) &&
      (c.enTitle.trim().isNotEmpty || c.jpTitle.trim().isNotEmpty);

  // A parsed page can contain links but no displayable card. Keep the
  // previous home in that case, and accept even one usable section.
  bool get isEmpty =>
      !featured.any(validCard) &&
      !fresh.any(validCard) &&
      !topWeek.any(validCard) &&
      !topAll.any(validCard);

  Map<String, dynamic> toJson() => {
    'featured': featured.map((e) => e.toJson()).toList(),
    'fresh': fresh.map((e) => e.toJson()).toList(),
    'topWeek': topWeek.map((e) => e.toJson()).toList(),
    'topAll': topAll.map((e) => e.toJson()).toList(),
  };

  factory HomeFeed.fromJson(Map<String, dynamic> json) => HomeFeed(
    featured: _decodeCardList(json['featured']),
    fresh: _decodeCardList(json['fresh']),
    topWeek: _decodeCardList(json['topWeek']),
    topAll: _decodeCardList(json['topAll']),
  );

  static List<AnimeCardItem> _decodeCardList(Object? raw) {
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((e) => AnimeCardItem.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }
}

class ScheduleEntry {
  const ScheduleEntry({
    required this.timeJst,
    required this.dateJst,
    required this.airingAtUtc,
    required this.enTitle,
    required this.jpTitle,
    required this.episode,
    required this.infoUrl,
    required this.posterUrl,
    this.ref = '',
  });

  final String timeJst;
  final String dateJst;
  final DateTime airingAtUtc;
  final String enTitle;
  final String jpTitle;
  final String episode;
  final String infoUrl;
  final String posterUrl;
  final String ref;

  String titleFor(TitleLanguage lang) =>
      lang == TitleLanguage.jp && jpTitle.isNotEmpty ? jpTitle : enTitle;

  String get slug {
    final uri = Uri.tryParse(infoUrl);
    if (uri == null || uri.pathSegments.isEmpty) return infoUrl;
    return uri.pathSegments.last;
  }

  String formattedTime({required bool local}) {
    if (!local) return timeJst;
    final dt = airingAtUtc.toLocal();
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    return '$hh:$mm';
  }
}

class BrowseFilter {
  const BrowseFilter({
    this.query = '',
    this.type = '',
    this.status = '',
    this.language = '',
    this.year = '',
    this.season = '',
    this.sort = '',
    this.genres = const <String>{},
    this.page = 1,
  });

  final String query;
  final String type;
  final String status;
  final String language;
  final String year;
  final String season;
  final String sort;
  final Set<String> genres;
  final int page;

  bool get hasActiveFilters =>
      type.isNotEmpty ||
      status.isNotEmpty ||
      language.isNotEmpty ||
      year.isNotEmpty ||
      season.isNotEmpty ||
      sort.isNotEmpty ||
      genres.isNotEmpty;

  BrowseFilter copyWith({
    String? query,
    String? type,
    String? status,
    String? language,
    String? year,
    String? season,
    String? sort,
    Set<String>? genres,
    int? page,
  }) => BrowseFilter(
    query: query ?? this.query,
    type: type ?? this.type,
    status: status ?? this.status,
    language: language ?? this.language,
    year: year ?? this.year,
    season: season ?? this.season,
    sort: sort ?? this.sort,
    genres: genres ?? this.genres,
    page: page ?? this.page,
  );
}

class EpisodeItem {
  const EpisodeItem({
    required this.number,
    required this.title,
    required this.watchUrl,
    this.hasSub = true,
    this.hasDub = false,
  });

  final int number;
  final String title;
  final String watchUrl;
  final bool hasSub;
  final bool hasDub;
}

class SeasonOrderItem {
  const SeasonOrderItem({
    required this.order,
    required this.title,
    required this.infoUrl,
    required this.posterUrl,
    this.type = '',
    this.year = '',
    this.episodes = '',
    this.isCurrent = false,
  });

  final int order;
  final String title;
  final String infoUrl;
  final String posterUrl;
  final String type;
  final String year;
  final String episodes;
  final bool isCurrent;
}

class AnimeDetail {
  const AnimeDetail({
    required this.slug,
    required this.infoUrl,
    required this.enTitle,
    required this.jpTitle,
    this.altTitle = '',
    this.aliases = const [],
    this.nativeTitle = '',
    this.romajiTitle = '',
    required this.posterUrl,
    this.backdropUrl = '',
    this.synopsis = '',
    this.type = '',
    this.year = '',
    this.aired = '',
    this.season = '',
    this.episodesCount = '',
    this.score = '',
    this.status = '',
    this.rated = '',
    this.duration = '',
    this.studios = const [],
    this.malUrl = '',
    this.malId,
    this.anilistUrl = '',
    this.anilistId,
    this.extraFacts = const <String, String>{},
    this.subCount = 0,
    this.dubCount = 0,
    this.genres = const [],
    this.episodes = const [],
    this.watchOrder = const [],
    this.similar = const [],
  });

  final String slug;
  final String infoUrl;
  final String enTitle;
  final String jpTitle;
  final String altTitle;
  final List<String> aliases;
  final String nativeTitle;
  final String romajiTitle;
  final String posterUrl;
  final String backdropUrl;
  final String synopsis;
  final String type;
  final String year;
  final String aired;
  final String season;
  final String episodesCount;
  final String score;
  final String status;
  final String rated;
  final String duration;
  final List<String> studios;
  final String malUrl;
  final int? malId;
  final String anilistUrl;
  final int? anilistId;
  final Map<String, String> extraFacts;
  final int subCount;
  final int dubCount;
  final List<String> genres;
  final List<EpisodeItem> episodes;
  final List<SeasonOrderItem> watchOrder;
  final List<AnimeCardItem> similar;

  String get displayJapaneseName {
    final parts = <String>[
      if (romajiTitle.isNotEmpty) romajiTitle,
      if (nativeTitle.isNotEmpty && nativeTitle != romajiTitle) nativeTitle,
    ];
    if (parts.isNotEmpty) return parts.join(' · ');
    if (altTitle.isNotEmpty) return altTitle;
    return '';
  }

  String titleFor(TitleLanguage lang) =>
      lang == TitleLanguage.jp && jpTitle.isNotEmpty ? jpTitle : enTitle;

  AnimeCardItem toCardItem() => AnimeCardItem(
    slug: slug,
    infoUrl: infoUrl,
    enTitle: enTitle,
    jpTitle: jpTitle,
    posterUrl: posterUrl,
    backdropUrl: backdropUrl,
    latestEp: episodes.isNotEmpty ? 'EP ${episodes.last.number}' : '',
    subCount: subCount,
    dubCount: dubCount,
    meta: [type, year].where((e) => e.isNotEmpty).join(' · '),
    genres: _genres(genres),
    directWatchUrl: episodes.isNotEmpty ? episodes.first.watchUrl : '',
  );
}

class SubtitleItem {
  const SubtitleItem({
    required this.label,
    required this.lang,
    required this.url,
    this.vttData,
    this.prefetched,
  });

  final String label;
  final String lang;
  final String url;
  final String? vttData;

  /// In-flight per episode. Opening video must not wait for a caption server.
  final Future<String?>? prefetched;

  // A completed prefetch is also authoritative when the server refused it.
  // Each mirror shares that result. A manual retry gets a fresh copy.
  Future<String?> loadVtt(Future<String?> Function(String) fetch) =>
      vttData != null ? Future.value(vttData) : prefetched ?? fetch(url);

  SubtitleItem copyWith({String? vttData}) => SubtitleItem(
    label: label,
    lang: lang,
    url: url,
    vttData: vttData ?? this.vttData,
  );
}

class HlsStreamSource {
  const HlsStreamSource({
    required this.id,
    required this.name,
    required this.m3u8Url,
    this.altOrigins = const [],
    this.headers = const {},
    this.subtitles = const [],
    this.durationSeconds,
    this.sections = const [],
  });

  final String id;
  final String name;
  final String m3u8Url;
  final List<String> altOrigins;
  final Map<String, String> headers;
  final List<SubtitleItem> subtitles;
  final double? durationSeconds;
  final List<PlaybackSection> sections;

  /// Only the exact signed URL or an origin announced by this same source.
  bool hasPlaylist(String url) =>
      url == m3u8Url ||
      altOrigins.asMap().keys.any((i) => alternateUrl(i) == url);

  HlsStreamSource withPlaylist(String url, {List<SubtitleItem>? captions}) {
    final origin = Uri.parse(url).origin;
    final previous = Uri.parse(m3u8Url).origin;
    return HlsStreamSource(
      id: id,
      name: name,
      m3u8Url: url,
      altOrigins: previous == origin
          ? altOrigins
          : [previous, ...altOrigins.where((item) => item != origin)],
      headers: headers,
      subtitles: captions ?? subtitles,
      sections: sections,
      durationSeconds: durationSeconds,
    );
  }

  /// Returns an alternate URL if an alternate proxy host is available.
  String? alternateUrl(int altIndex) {
    if (altIndex < 0 || altIndex >= altOrigins.length) return null;
    final current = Uri.tryParse(m3u8Url);
    final alt = Uri.tryParse(altOrigins[altIndex]);
    if (current == null || alt == null) return null;
    return current
        .replace(scheme: alt.scheme, host: alt.host, port: alt.port)
        .toString();
  }
}

class WatchSession {
  const WatchSession({
    required this.animeSlug,
    required this.watchUrl,
    required this.enTitle,
    required this.jpTitle,
    required this.episodeNumber,
    required this.episodeTitle,
    required this.lang,
    this.anilistId,
    this.prevWatchUrl = '',
    this.nextWatchUrl = '',
    this.nativeSources = const [],
    this.embedUrls = const {},
    this.pendingEmbeds,
    this.pendingUpdate,
  });

  final String animeSlug;
  final String watchUrl;
  final String enTitle;
  final String jpTitle;
  final int episodeNumber;
  final String episodeTitle;
  final AudioTrack lang;
  final int? anilistId;
  final String prevWatchUrl;
  final String nextWatchUrl;
  final List<HlsStreamSource> nativeSources;
  final Map<String, String> embedUrls;

  /// A trusted web mirror is ready while the main player is still resolving.
  /// Replace the whole snapshot on each update to retain late native tracks.
  final Future<WatchSession>? pendingUpdate;

  /// Late web mirrors after native discovery has settled.
  final Future<Map<String, String>>? pendingEmbeds;

  String titleFor(TitleLanguage language) =>
      language == TitleLanguage.jp && jpTitle.isNotEmpty ? jpTitle : enTitle;
}

class WatchProgress {
  const WatchProgress({
    required this.slug,
    required this.infoUrl,
    required this.enTitle,
    required this.jpTitle,
    required this.posterUrl,
    this.backdropUrl = '',
    required this.episodeNumber,
    required this.episodeWatchUrl,
    required this.positionSeconds,
    required this.durationSeconds,
    required this.audio,
    required this.updatedAtMs,
    this.watchedEpisodes = const <int>{},
    this.viewingMode,
    this.sourceName = '',
    this.watchedSeconds = 0,
    this.genres = const [],
  });

  final String slug;
  final String infoUrl;
  final String enTitle;
  final String jpTitle;
  final String posterUrl;
  final String backdropUrl;
  final int episodeNumber;
  final String episodeWatchUrl;
  final int positionSeconds;
  final int durationSeconds;
  final AudioTrack audio;
  final int updatedAtMs;
  final Set<int> watchedEpisodes;

  /// Explicit viewing mode recorded at playback time. Legacy records without
  /// this field fall back to inferring the mode from [slug] / URLs via
  /// [effectiveMode].
  final ViewingMode? viewingMode;

  /// Playback source or server name (e.g. a Mainland subscription source or
  /// English stream host) last used for this entry.
  final String sourceName;

  /// Cumulative real viewing time in seconds across sessions for this anime.
  final int watchedSeconds;
  final List<String> genres;

  /// Resolves whether this history item belongs to Mainland China mode or
  /// English catalog mode, gracefully inferring legacy entries saved before
  /// [viewingMode] existed.
  ViewingMode get effectiveMode {
    if (viewingMode != null) return viewingMode!;
    if (slug.startsWith('bgm:') ||
        episodeWatchUrl.startsWith('shiori://bangumi/')) {
      return ViewingMode.mainland;
    }
    final host = Uri.tryParse(infoUrl)?.host.toLowerCase() ?? '';
    if (host == 'bgm.tv' ||
        host.endsWith('.bgm.tv') ||
        host == 'bangumi.tv' ||
        host.endsWith('.bangumi.tv') ||
        host == 'chii.in' ||
        host.endsWith('.chii.in')) {
      return ViewingMode.mainland;
    }
    return ViewingMode.english;
  }

  bool get isMainland => effectiveMode == ViewingMode.mainland;

  double get progressRatio {
    if (durationSeconds <= 0) return 0;
    return (positionSeconds / durationSeconds).clamp(0.0, 1.0);
  }

  bool get isFinished => durationSeconds > 0 && progressRatio >= 0.92;

  String titleFor(TitleLanguage language) =>
      language == TitleLanguage.jp && jpTitle.isNotEmpty ? jpTitle : enTitle;

  static String formatClock(int seconds) {
    final s = seconds < 0 ? 0 : seconds;
    final h = s ~/ 3600;
    final m = (s % 3600) ~/ 60;
    final r = s % 60;
    final mm = m.toString().padLeft(2, '0');
    final ss = r.toString().padLeft(2, '0');
    return h > 0 ? '$h:$mm:$ss' : '$m:$ss';
  }

  String get formattedPosition => formatClock(positionSeconds);

  String get formattedDuration =>
      durationSeconds > 0 ? formatClock(durationSeconds) : '';

  String get formattedProgress => durationSeconds > 0
      ? '$formattedPosition / $formattedDuration'
      : formattedPosition;

  /// Formats cumulative watch duration cleanly (e.g. "1 小时 24 分" / "1h 24m").
  static String formatDurationCompact(int seconds, {required bool chinese}) {
    final s = seconds < 0 ? 0 : seconds;
    if (s <= 0) return '';
    if (s < 60) return chinese ? '不到 1 分钟' : '< 1m';
    final totalMinutes = s ~/ 60;
    final hours = totalMinutes ~/ 60;
    final minutes = totalMinutes % 60;
    if (hours <= 0) {
      return chinese ? '$minutes 分钟' : '${minutes}m';
    }
    if (minutes == 0) {
      return chinese ? '$hours 小时' : '${hours}h';
    }
    return chinese ? '$hours 小时 $minutes 分' : '${hours}h ${minutes}m';
  }

  DateTime? get watchedAt =>
      updatedAtMs > 0 ? DateTime.fromMillisecondsSinceEpoch(updatedAtMs) : null;

  // Compare local calendar dates on a fixed timeline. Local midnights can
  // be only 23 hours apart when daylight saving starts.
  static int _calendarDays(DateTime now, DateTime watched) {
    DateTime date(DateTime local) =>
        DateTime.utc(local.year, local.month, local.day);
    return date(now).difference(date(watched)).inDays;
  }

  WatchHistoryBucket historyBucket({DateTime? now}) {
    final stamp = watchedAt;
    if (stamp == null) return WatchHistoryBucket.earlier;
    final ref = now?.toLocal() ?? DateTime.now();
    final dayDiff = _calendarDays(ref, stamp);
    if (dayDiff <= 0) return WatchHistoryBucket.today;
    if (dayDiff == 1) return WatchHistoryBucket.yesterday;
    if (dayDiff < 7) return WatchHistoryBucket.thisWeek;
    return WatchHistoryBucket.earlier;
  }

  /// Human-readable last watched timestamp (Kazumi / Animeko style).
  String formatWatchedAt({required bool chinese, DateTime? now}) {
    final stamp = watchedAt;
    if (stamp == null) return '';
    final ref = now?.toLocal() ?? DateTime.now();
    final diff = ref.difference(stamp);
    final hh = stamp.hour.toString().padLeft(2, '0');
    final mm = stamp.minute.toString().padLeft(2, '0');
    final hm = '$hh:$mm';

    if (!diff.isNegative) {
      if (diff.inMinutes < 1) {
        return chinese ? '刚刚' : 'Just now';
      }
      if (diff.inMinutes < 60) {
        return chinese ? '${diff.inMinutes} 分钟前' : '${diff.inMinutes}m ago';
      }
    }

    final dayDiff = _calendarDays(ref, stamp);
    if (dayDiff == 0) {
      return chinese ? '今天 $hm' : 'Today $hm';
    }
    if (dayDiff == 1) {
      return chinese ? '昨天 $hm' : 'Yesterday $hm';
    }
    if (stamp.year == ref.year) {
      if (chinese) {
        return '${stamp.month}月${stamp.day}日 $hm';
      }
      const months = [
        'Jan',
        'Feb',
        'Mar',
        'Apr',
        'May',
        'Jun',
        'Jul',
        'Aug',
        'Sep',
        'Oct',
        'Nov',
        'Dec',
      ];
      return '${months[stamp.month - 1]} ${stamp.day}, $hm';
    }
    return chinese
        ? '${stamp.year}年${stamp.month}月${stamp.day}日'
        : '${stamp.year}-${stamp.month.toString().padLeft(2, '0')}-${stamp.day.toString().padLeft(2, '0')}';
  }

  WatchProgress copyWith({
    int? episodeNumber,
    String? episodeWatchUrl,
    int? positionSeconds,
    int? durationSeconds,
    AudioTrack? audio,
    int? updatedAtMs,
    Set<int>? watchedEpisodes,
    ViewingMode? viewingMode,
    String? sourceName,
    int? watchedSeconds,
    List<String>? genres,
  }) => WatchProgress(
    slug: slug,
    infoUrl: infoUrl,
    enTitle: enTitle,
    jpTitle: jpTitle,
    posterUrl: posterUrl,
    backdropUrl: backdropUrl,
    episodeNumber: episodeNumber ?? this.episodeNumber,
    episodeWatchUrl: episodeWatchUrl ?? this.episodeWatchUrl,
    positionSeconds: positionSeconds ?? this.positionSeconds,
    durationSeconds: durationSeconds ?? this.durationSeconds,
    audio: audio ?? this.audio,
    updatedAtMs: updatedAtMs ?? this.updatedAtMs,
    watchedEpisodes: watchedEpisodes ?? this.watchedEpisodes,
    viewingMode: viewingMode ?? this.viewingMode,
    sourceName: sourceName ?? this.sourceName,
    watchedSeconds: watchedSeconds ?? this.watchedSeconds,
    genres: genres ?? this.genres,
  );

  Map<String, dynamic> toJson() => {
    'slug': slug,
    'infoUrl': infoUrl,
    'enTitle': enTitle,
    'jpTitle': jpTitle,
    'posterUrl': posterUrl,
    'backdropUrl': backdropUrl,
    'episodeNumber': episodeNumber,
    'episodeWatchUrl': episodeWatchUrl,
    'positionSeconds': positionSeconds,
    'durationSeconds': durationSeconds,
    'audio': audio.name,
    'updatedAtMs': updatedAtMs,
    'watchedEpisodes': watchedEpisodes.toList()..sort(),
    if (viewingMode != null) 'viewingMode': viewingMode!.name,
    if (sourceName.isNotEmpty) 'sourceName': sourceName,
    if (watchedSeconds > 0) 'watchedSeconds': watchedSeconds,
    if (genres.isNotEmpty) 'genres': genres,
  };

  factory WatchProgress.fromJson(Map<String, dynamic> json) {
    final rawMode = json['viewingMode']?.toString();
    final mode = rawMode == ViewingMode.mainland.name
        ? ViewingMode.mainland
        : rawMode == ViewingMode.english.name
        ? ViewingMode.english
        : null;
    final rawWatchedSec = (json['watchedSeconds'] is int)
        ? json['watchedSeconds'] as int
        : int.tryParse('${json['watchedSeconds'] ?? 0}') ?? 0;
    return WatchProgress(
      slug: (json['slug'] ?? '').toString(),
      infoUrl: (json['infoUrl'] ?? '').toString(),
      enTitle: (json['enTitle'] ?? '').toString(),
      jpTitle: (json['jpTitle'] ?? '').toString(),
      posterUrl: (json['posterUrl'] ?? '').toString(),
      backdropUrl: (json['backdropUrl'] ?? '').toString(),
      episodeNumber: (json['episodeNumber'] is int)
          ? json['episodeNumber'] as int
          : int.tryParse('${json['episodeNumber'] ?? 1}') ?? 1,
      episodeWatchUrl: (json['episodeWatchUrl'] ?? '').toString(),
      positionSeconds: (json['positionSeconds'] is int)
          ? json['positionSeconds'] as int
          : int.tryParse('${json['positionSeconds'] ?? 0}') ?? 0,
      durationSeconds: (json['durationSeconds'] is int)
          ? json['durationSeconds'] as int
          : int.tryParse('${json['durationSeconds'] ?? 0}') ?? 0,
      audio: json['audio'] == 'dub' ? AudioTrack.dub : AudioTrack.sub,
      updatedAtMs: (json['updatedAtMs'] is int)
          ? json['updatedAtMs'] as int
          : int.tryParse('${json['updatedAtMs'] ?? 0}') ?? 0,
      watchedEpisodes: (json['watchedEpisodes'] is List)
          ? (json['watchedEpisodes'] as List)
                .map((e) => int.tryParse('$e'))
                .whereType<int>()
                .toSet()
          : const <int>{},
      viewingMode: mode,
      sourceName: (json['sourceName'] ?? '').toString().trim(),
      watchedSeconds: rawWatchedSec < 0 ? 0 : rawWatchedSec,
      genres: _genres(json['genres']),
    );
  }

  static String encodeMap(Map<String, WatchProgress> map) =>
      jsonEncode(map.map((k, v) => MapEntry(k, v.toJson())));
}
