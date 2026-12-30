part 'anilist_airing.dart';
part 'anilist_catalog.dart';
part 'anilist_community.dart';
part 'anilist_favourite_order.dart';
part 'anilist_preferences.dart';
part 'anilist_user_stats.dart';

final _bearerToken = RegExp(r'^[a-zA-Z0-9._~+/-]+=*$');

/// Apply the same input rules to new credentials and local migrations.
bool isAniListAccessToken(String token) =>
    token.length <= 16384 && _bearerToken.hasMatch(token);

enum AniListMediaStatus {
  current('CURRENT', '在看'),
  planning('PLANNING', '想看'),
  completed('COMPLETED', '看过'),
  paused('PAUSED', '搁置'),
  dropped('DROPPED', '弃番'),
  repeating('REPEATING', '重温');

  const AniListMediaStatus(this.apiValue, this.labelZh);

  final String apiValue;
  final String labelZh;

  String labelFor(AniListKind kind, {required bool chinese}) {
    if (!chinese) {
      final reading = kind == AniListKind.manga;
      return switch (this) {
        current => reading ? 'Reading' : 'Watching',
        planning => reading ? 'Plan to read' : 'Plan to watch',
        completed => 'Completed',
        paused => 'Paused',
        dropped => 'Dropped',
        repeating => reading ? 'Rereading' : 'Rewatching',
      };
    }
    return kind != AniListKind.manga
        ? labelZh
        : switch (this) {
            current => '在读',
            planning => '想读',
            completed => '读完',
            paused => '搁置',
            dropped => '弃读',
            repeating => '重读',
          };
  }

  static AniListMediaStatus? fromApi(String? raw) {
    if (raw == null) return null;
    final upper = raw.trim().toUpperCase();
    for (final v in values) {
      if (v.apiValue == upper) return v;
    }
    return null;
  }
}

class AniListUser {
  const AniListUser({
    required this.id,
    required this.name,
    this.avatarUrl = '',
    this.bannerUrl = '',
    this.siteUrl = '',
    this.animeCount = 0,
    this.episodesWatched = 0,
    this.minutesWatched = 0,
    this.meanScore = 0,
    this.unreadNotifications = 0,
    this.scoreFormat,
  });

  final int id;
  final String name;
  final String avatarUrl;
  final String bannerUrl;
  final String siteUrl;
  final int animeCount;
  final int episodesWatched;
  final int minutesWatched;
  final double meanScore;
  final int unreadNotifications;
  final String? scoreFormat;

  double get daysWatched => minutesWatched / 1440.0;

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'avatarUrl': avatarUrl,
    'bannerUrl': bannerUrl,
    'siteUrl': siteUrl,
    'animeCount': animeCount,
    'episodesWatched': episodesWatched,
    'minutesWatched': minutesWatched,
    'meanScore': meanScore,
    'unreadNotifications': unreadNotifications,
    'scoreFormat': ?scoreFormat,
  };

  factory AniListUser.fromJson(Map<String, dynamic> json) => AniListUser(
    id: _asInt(json['id']),
    name: (json['name'] ?? '').toString(),
    avatarUrl: (json['avatarUrl'] ?? '').toString(),
    bannerUrl: (json['bannerUrl'] ?? '').toString(),
    siteUrl: (json['siteUrl'] ?? '').toString(),
    animeCount: _asInt(json['animeCount']),
    episodesWatched: _asInt(json['episodesWatched']),
    minutesWatched: _asInt(json['minutesWatched']),
    meanScore: _asDouble(json['meanScore']),
    unreadNotifications: _asInt(json['unreadNotifications']),
    scoreFormat: json['scoreFormat'] as String?,
  );

  factory AniListUser.fromGraphQl(Map<String, dynamic> map) {
    final avatar = map['avatar'] is Map ? map['avatar'] as Map : const {};
    final stats = map['statistics'] is Map
        ? (map['statistics'] as Map)['anime']
        : null;
    final animeStats = stats is Map ? stats : const {};
    final name = (map['name'] ?? '').toString();
    return AniListUser(
      id: _asInt(map['id']),
      name: name,
      avatarUrl: (avatar['large'] ?? avatar['medium'] ?? '').toString().trim(),
      bannerUrl: (map['bannerImage'] ?? '').toString().trim(),
      siteUrl:
          (map['siteUrl'] ??
                  (name.isNotEmpty ? 'https://anilist.co/user/$name' : ''))
              .toString()
              .trim(),
      animeCount: _asInt(animeStats['count']),
      episodesWatched: _asInt(animeStats['episodesWatched']),
      minutesWatched: _asInt(animeStats['minutesWatched']),
      meanScore: _asDouble(animeStats['meanScore']),
      unreadNotifications: _asInt(map['unreadNotificationCount']),
      scoreFormat: _object(map['mediaListOptions'])['scoreFormat'] as String?,
    );
  }
}

class AniListMediaListEntry {
  const AniListMediaListEntry({
    required this.id,
    required this.mediaId,
    required this.status,
    required this.progress,
    this.progressVolumes = 0,
    this.score = 0,
    this.viewerScore,
    this.repeat = 0,
    this.priority = 0,
    this.startedAt = const AniListDate(),
    this.completedAt = const AniListDate(),
    this.hiddenFromStatusLists = false,
    this.customLists = const {},
    this.advancedScores = const {},
    this.isPrivate = false,
    this.notes = '',
    this.updatedAt = 0,
  });

  final int id;
  final int mediaId;
  final AniListMediaStatus status;
  final int progress;
  final int progressVolumes;

  /// Normalized to ten for sorting, even for users with stars or smileys.
  final double score;
  final double? viewerScore;
  final int repeat;
  final int priority;
  final AniListDate startedAt;
  final AniListDate completedAt;
  final bool hiddenFromStatusLists;
  final Set<String> customLists;
  final Map<String, double> advancedScores;
  final bool isPrivate;
  final String notes;
  final int updatedAt;

  /// Compare only the fields this user edited. A newer episode from playback
  /// should not prevent saving notes, nor should saving notes rewind it.
  bool conflictsWith(
    AniListMediaListEntry before,
    AniListMediaListEntry draft,
  ) {
    bool conflict(Object? old, Object? wanted, Object? remote) =>
        old != wanted && old != remote && wanted != remote;
    (int, int, int) date(AniListDate value) =>
        (value.year, value.month, value.day);
    return conflict(before.status, draft.status, status) ||
        conflict(before.progress, draft.progress, progress) ||
        conflict(
          before.progressVolumes,
          draft.progressVolumes,
          progressVolumes,
        ) ||
        conflict(before.repeat, draft.repeat, repeat) ||
        conflict(before.score, draft.score, score) ||
        conflict(before.viewerScore, draft.viewerScore, viewerScore) ||
        conflict(before.notes, draft.notes, notes) ||
        conflict(before.priority, draft.priority, priority) ||
        conflict(
          date(before.startedAt),
          date(draft.startedAt),
          date(startedAt),
        ) ||
        conflict(
          date(before.completedAt),
          date(draft.completedAt),
          date(completedAt),
        );
  }

  factory AniListMediaListEntry.fromGraphQl(Map<String, dynamic> map) {
    return AniListMediaListEntry(
      id: _asInt(map['id']),
      mediaId: _asInt(map['mediaId']),
      status:
          AniListMediaStatus.fromApi(map['status']?.toString()) ??
          AniListMediaStatus.current,
      progress: _asInt(map['progress']),
      progressVolumes: _asInt(map['progressVolumes']),
      score: _asDouble(map['score']),
      viewerScore: (map['viewerScore'] as num?)?.toDouble(),
      repeat: _asInt(map['repeat']),
      priority: _asInt(map['priority']),
      startedAt: map['startedAt'] == null
          ? const AniListDate()
          : AniListDate.fromGraphQl(map['startedAt']),
      completedAt: map['completedAt'] == null
          ? const AniListDate()
          : AniListDate.fromGraphQl(map['completedAt']),
      hiddenFromStatusLists: map['hiddenFromStatusLists'] == true,
      customLists: map['customLists'] == null
          ? const {}
          : {
              for (final item in _object(map['customLists']).entries)
                if (item.value == true) item.key,
            },
      advancedScores: map['advancedScores'] == null
          ? const {}
          : {
              for (final item in _object(map['advancedScores']).entries)
                if (item.value is num) item.key: (item.value as num).toDouble(),
            },
      isPrivate: map['private'] == true,
      notes: (map['notes'] ?? '').toString(),
      updatedAt: _asInt(map['updatedAt']),
    );
  }
}

class AniListRelatedItem {
  const AniListRelatedItem({
    required this.id,
    required this.title,
    this.coverUrl = '',
    this.relationType = '',
    this.kind = AniListKind.anime,
    this.rating,
    this.userRating = 'NO_RATING',
    this.format = '',
    this.year,
    this.averageScore,
  });

  final int id;
  final String title;
  final String coverUrl;
  final String relationType;
  final AniListKind kind;
  final int? rating;
  final String userRating;

  AniListRef get ref =>
      AniListRef(kind: kind, id: id, name: title, imageUrl: coverUrl);

  factory AniListRelatedItem.fromEdge(AniListJson edge) {
    final node = _object(edge['node'] ?? edge['mediaRecommendation']);
    final year = _asInt(
      node['seasonYear'] ?? _object(node['startDate'])['year'],
    );
    return AniListRelatedItem(
      id: _asInt(node['id']),
      kind: AniListKind.media(node['type']),
      title: _mediaTitle(node['title']),
      coverUrl: _imageUrl(node['coverImage']),
      relationType: _string(edge['relationType']),
      format: _string(node['format']),
      year: year > 0 ? year : null,
      averageScore: node['averageScore'] as int?,
      rating: edge['rating'] as int?,
      userRating: _string(edge['userRating'] ?? 'NO_RATING'),
    );
  }
  final String format;
  final int? year;
  final int? averageScore;
}

class AniListMediaInfo {
  const AniListMediaInfo({
    required this.id,
    this.idMal,
    this.kind = AniListKind.anime,
    this.details = const AniListMediaDetails(),
    this.isAdult = false,
    required this.siteUrl,
    this.romajiTitle = '',
    this.preferredTitle = '',
    this.englishTitle = '',
    this.nativeTitle = '',
    this.description = '',
    this.coverUrl = '',
    this.bannerUrl = '',
    this.format = '',
    this.status = '',
    this.season = '',
    this.seasonYear,
    this.episodes,
    this.duration,
    this.averageScore,
    this.meanScore,
    this.popularity,
    this.favourites,
    this.source = '',
    this.studios = const [],
    this.genres = const [],
    this.tags = const [],
    this.isFavourite = false,
    this.nextAiringEpisode,
    this.nextAiringAt,
    this.mediaListEntry,
    this.trailerSite = '',
    this.trailerId = '',
    this.characters = const [],
    this.relations = const [],
    this.recommendations = const [],
    this.episodeThumbnails = const {},
  });

  final int id;
  final int? idMal;
  final AniListKind kind;
  final AniListMediaDetails details;
  final bool isAdult;
  bool get isManga => kind == AniListKind.manga;
  int? get total => isManga ? details.chapters : episodes;
  AniListRef get ref => AniListRef(
    kind: kind,
    id: id,
    name: bestTitle,
    imageUrl: coverUrl,
    nativeName: nativeTitle,
    favourites: favourites,
    isFavourite: isFavourite,
    favouriteBlocked: details.favouriteBlocked,
  );
  final String siteUrl;
  final String romajiTitle;
  final String preferredTitle;
  final String englishTitle;
  final String nativeTitle;
  final String description;
  final String coverUrl;
  final String bannerUrl;
  final String format;
  final String status;
  final String season;
  final int? seasonYear;
  final int? episodes;
  final int? duration;
  final int? averageScore;
  final int? meanScore;
  final int? popularity;
  final int? favourites;
  final String source;
  final List<String> studios;
  final List<String> genres;
  final List<String> tags;
  final bool isFavourite;
  final int? nextAiringEpisode;
  final int? nextAiringAt;
  final AniListMediaListEntry? mediaListEntry;
  final String trailerSite;
  final String trailerId;
  final List<AniListCharacterItem> characters;
  final List<AniListRelatedItem> relations;
  final List<AniListRelatedItem> recommendations;

  /// Public episode still URLs keyed by 1-based episode number from AniList
  /// `streamingEpisodes` (when available).
  final Map<int, String> episodeThumbnails;

  /// High-confidence, non-spoiler tags suitable for local taste profiling.
  List<String> get recommendationTags => details.tags.isNotEmpty
      ? [
          for (final tag in details.tags)
            if (!tag.spoiler && (tag.rank == 0 || tag.rank >= 60)) tag.name,
        ]
      : tags;

  String get bestTitle => preferredTitle.isNotEmpty
      ? preferredTitle
      : englishTitle.isNotEmpty
      ? englishTitle
      : (romajiTitle.isNotEmpty ? romajiTitle : nativeTitle);

  String get trailerUrl {
    if (trailerId.isEmpty) return '';
    if (trailerSite.toLowerCase() == 'youtube') {
      return 'https://www.youtube.com/watch?v=$trailerId';
    }
    if (trailerSite.toLowerCase() == 'dailymotion') {
      return 'https://www.dailymotion.com/video/$trailerId';
    }
    return '';
  }

  AniListMediaInfo copyWith({
    bool? isFavourite,
    bool clearEntry = false,
    AniListMediaListEntry? mediaListEntry,
  }) => AniListMediaInfo(
    id: id,
    idMal: idMal,
    kind: kind,
    details: details,
    isAdult: isAdult,
    siteUrl: siteUrl,
    romajiTitle: romajiTitle,
    preferredTitle: preferredTitle,
    englishTitle: englishTitle,
    nativeTitle: nativeTitle,
    description: description,
    coverUrl: coverUrl,
    bannerUrl: bannerUrl,
    format: format,
    status: status,
    season: season,
    seasonYear: seasonYear,
    episodes: episodes,
    duration: duration,
    averageScore: averageScore,
    meanScore: meanScore,
    popularity: popularity,
    favourites: favourites,
    source: source,
    studios: studios,
    genres: genres,
    tags: tags,
    isFavourite: isFavourite ?? this.isFavourite,
    nextAiringEpisode: nextAiringEpisode,
    nextAiringAt: nextAiringAt,
    mediaListEntry: clearEntry ? null : mediaListEntry ?? this.mediaListEntry,
    trailerSite: trailerSite,
    trailerId: trailerId,
    characters: characters,
    relations: relations,
    recommendations: recommendations,
    episodeThumbnails: episodeThumbnails,
  );

  factory AniListMediaInfo.fromGraphQl(Map<String, dynamic> map) {
    final title = map['title'] is Map ? map['title'] as Map : const {};
    final cover = map['coverImage'] is Map
        ? map['coverImage'] as Map
        : const {};
    final details = AniListMediaDetails.fromGraphQl(map);
    final studios = <String>{
      for (final node in _objects(_object(map['studios'])['nodes']))
        if (_string(node['name']).isNotEmpty) _string(node['name']),
      for (final edge in _objects(_object(map['studios'])['edges']))
        if (edge['isMain'] == true &&
            _string(_object(edge['node'])['name']).isNotEmpty)
          _string(_object(edge['node'])['name']),
    }.toList();

    final genres = _strings(map['genres']);

    final tags = details.tags.where((t) => !t.spoiler).map((t) => t.name);
    final nextAir = map['nextAiringEpisode'] is Map
        ? map['nextAiringEpisode'] as Map
        : null;
    final trailer = map['trailer'] is Map ? map['trailer'] as Map : const {};
    final entryMap = map['mediaListEntry'] is Map
        ? Map<String, dynamic>.from(map['mediaListEntry'] as Map)
        : null;

    final characters = _objects(_object(map['characters'])['edges'])
        .where((edge) => _asInt(_object(edge['node'])['id']) > 0)
        .map(AniListCharacterItem.fromEdge)
        .toList();
    final id = _asInt(map['id']);
    List<AniListRelatedItem> related(Object? nodes, {bool series = false}) {
      final result = <AniListRelatedItem>[];
      final seen = <(int, String)>{};
      for (final edge in _objects(nodes)) {
        final node = _object(edge['node'] ?? edge['mediaRecommendation']);
        if (node['isAdult'] == true) continue;
        // A series shortcut must never guess a missing medium as anime.
        if (series && !const {'ANIME', 'MANGA'}.contains(node['type'])) {
          continue;
        }
        final item = AniListRelatedItem.fromEdge(edge);
        if (item.id <= 0 || item.title.isEmpty) continue;
        if (series &&
            (item.id == id || !seen.add((item.id, item.relationType)))) {
          continue;
        }
        result.add(item);
      }
      return result;
    }

    final relations = related(_object(map['relations'])['edges'], series: true);
    final recommendations = related(_object(map['recommendations'])['nodes']);

    final rawDesc = (map['description'] ?? '').toString();
    final cleanDesc = rawDesc
        .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
        .replaceAll(RegExp(r'<[^>]+>'), '')
        .replaceAll('&quot;', '"')
        .replaceAll('&amp;', '&')
        .replaceAll('&#039;', "'")
        .replaceAll('&apos;', "'")
        .replaceAll(RegExp(r'\n{3,}'), '\n\n')
        .trim();

    return AniListMediaInfo(
      id: id,
      kind: AniListKind.media(map['type']),
      details: details,
      isAdult: map['isAdult'] == true,
      idMal: map['idMal'] is int ? map['idMal'] as int : null,
      siteUrl:
          (map['siteUrl'] ??
                  'https://anilist.co/${AniListKind.media(map['type']).name}/$id')
              .toString(),
      romajiTitle: (title['romaji'] ?? '').toString().trim(),
      preferredTitle: _string(title['userPreferred']),
      englishTitle: (title['english'] ?? '').toString().trim(),
      nativeTitle: (title['native'] ?? '').toString().trim(),
      description: cleanDesc,
      coverUrl: (cover['large'] ?? cover['medium'] ?? '').toString().trim(),
      bannerUrl: (map['bannerImage'] ?? '').toString().trim(),
      format: (map['format'] ?? '').toString().trim(),
      status: (map['status'] ?? '').toString().trim(),
      season: (map['season'] ?? '').toString().trim(),
      seasonYear: map['seasonYear'] is int ? map['seasonYear'] as int : null,
      episodes: map['episodes'] is int ? map['episodes'] as int : null,
      duration: map['duration'] is int ? map['duration'] as int : null,
      averageScore: map['averageScore'] is int
          ? map['averageScore'] as int
          : null,
      meanScore: map['meanScore'] is int ? map['meanScore'] as int : null,
      popularity: map['popularity'] is int ? map['popularity'] as int : null,
      favourites: map['favourites'] is int ? map['favourites'] as int : null,
      source: (map['source'] ?? '').toString().trim(),
      studios: studios,
      genres: genres,
      tags: tags.take(6).toList(),
      isFavourite: map['isFavourite'] == true,
      nextAiringEpisode: nextAir != null && nextAir['episode'] is int
          ? nextAir['episode'] as int
          : null,
      nextAiringAt: nextAir != null && nextAir['airingAt'] is int
          ? nextAir['airingAt'] as int
          : null,
      mediaListEntry: entryMap != null
          ? AniListMediaListEntry.fromGraphQl(entryMap)
          : null,
      trailerSite: (trailer['site'] ?? '').toString().trim(),
      trailerId: (trailer['id'] ?? '').toString().trim(),
      characters: characters,
      relations: relations,
      recommendations: recommendations,
      episodeThumbnails: parseAniListStreamingThumbnails(
        map['streamingEpisodes'],
      ),
    );
  }
}

final _episodeTitleNumber = RegExp(
  r'^(?:episode|ep\.?)\s*(\d+)\b|^(\d+)\s*[.:：\-–—]',
  caseSensitive: false,
);

/// Extracts episode thumbnails keyed by episode number from AniList
/// `streamingEpisodes`. Only explicitly numbered titles over `https://` are
/// mapped so specials or recaps never shift onto the wrong episode.
Map<int, String> parseAniListStreamingThumbnails(Object? raw) {
  if (raw is! List) return const {};
  final result = <int, String>{};
  for (final item in raw) {
    if (item is! Map) continue;
    final title = (item['title'] ?? '').toString().trim();
    final thumb = (item['thumbnail'] ?? '').toString().trim();
    if (title.isEmpty || !thumb.startsWith('https://')) continue;
    final match = _episodeTitleNumber.firstMatch(title);
    final rawNum = match?.group(1) ?? match?.group(2);
    final number = rawNum == null ? null : int.tryParse(rawNum);
    if (number != null && number > 0 && !result.containsKey(number)) {
      result[number] = thumb;
    }
  }
  return result.isEmpty ? const {} : Map.unmodifiable(result);
}

class AniListListItem {
  const AniListListItem({
    required this.entryId,
    this.kind = AniListKind.anime,
    this.isPrivate = false,
    required this.mediaId,
    required this.status,
    required this.progress,
    this.progressVolumes = 0,
    this.totalVolumes,
    this.priority = 0,
    this.hiddenFromStatusLists = false,
    this.customLists = const {},
    this.score = 0,
    this.viewerScore,
    required this.title,
    this.titleAliases = const [],
    this.coverUrl = '',
    this.totalEpisodes,
    this.siteUrl = '',
    this.updatedAt = 0,
  });

  final int entryId;
  final AniListKind kind;
  final bool isPrivate;
  final int mediaId;
  final AniListMediaStatus status;
  final int progress;
  final int progressVolumes;
  final int? totalVolumes;
  final int priority;
  final bool hiddenFromStatusLists;
  final Set<String> customLists;
  final double score;
  final double? viewerScore;
  final String title;
  final List<String> titleAliases;
  final String coverUrl;
  final int? totalEpisodes;
  final String siteUrl;
  final int updatedAt;

  bool matchesTitle(String lowerCaseQuery) =>
      title.toLowerCase().contains(lowerCaseQuery) ||
      titleAliases.any((name) => name.toLowerCase().contains(lowerCaseQuery));
}

int _asInt(Object? v) {
  if (v is int) return v;
  if (v is num) return v.toInt();
  return int.tryParse('${v ?? 0}') ?? 0;
}

double _asDouble(Object? v) {
  if (v is double) return v;
  if (v is num) return v.toDouble();
  return double.tryParse('${v ?? 0}') ?? 0;
}
