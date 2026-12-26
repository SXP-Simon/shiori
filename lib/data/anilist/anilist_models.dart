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
      avatarUrl:
          (avatar['large'] ?? avatar['medium'] ?? '').toString().trim(),
      bannerUrl: (map['bannerImage'] ?? '').toString().trim(),
      siteUrl: (map['siteUrl'] ??
              (name.isNotEmpty ? 'https://anilist.co/user/$name' : ''))
          .toString()
          .trim(),
      animeCount: _asInt(animeStats['count']),
      episodesWatched: _asInt(animeStats['episodesWatched']),
      minutesWatched: _asInt(animeStats['minutesWatched']),
      meanScore: _asDouble(animeStats['meanScore']),
    );
  }
}

class AniListMediaListEntry {
  const AniListMediaListEntry({
    required this.id,
    required this.mediaId,
    required this.status,
    required this.progress,
    this.score = 0,
    this.repeat = 0,
    this.isPrivate = false,
    this.notes = '',
    this.updatedAt = 0,
  });

  final int id;
  final int mediaId;
  final AniListMediaStatus status;
  final int progress;
  final double score;
  final int repeat;
  final bool isPrivate;
  final String notes;
  final int updatedAt;

  factory AniListMediaListEntry.fromGraphQl(Map<String, dynamic> map) {
    return AniListMediaListEntry(
      id: _asInt(map['id']),
      mediaId: _asInt(map['mediaId']),
      status: AniListMediaStatus.fromApi(map['status']?.toString()) ??
          AniListMediaStatus.current,
      progress: _asInt(map['progress']),
      score: _asDouble(map['score']),
      repeat: _asInt(map['repeat']),
      isPrivate: map['private'] == true,
      notes: (map['notes'] ?? '').toString(),
      updatedAt: _asInt(map['updatedAt']),
    );
  }
}

class AniListMediaInfo {
  const AniListMediaInfo({
    required this.id,
    this.idMal,
    required this.siteUrl,
    this.romajiTitle = '',
    this.englishTitle = '',
    this.nativeTitle = '',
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
  });

  final int id;
  final int? idMal;
  final String siteUrl;
  final String romajiTitle;
  final String englishTitle;
  final String nativeTitle;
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

  String get bestTitle => englishTitle.isNotEmpty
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
    AniListMediaListEntry? mediaListEntry,
  }) =>
      AniListMediaInfo(
        id: id,
        idMal: idMal,
        siteUrl: siteUrl,
        romajiTitle: romajiTitle,
        englishTitle: englishTitle,
        nativeTitle: nativeTitle,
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
        mediaListEntry: mediaListEntry ?? this.mediaListEntry,
        trailerSite: trailerSite,
        trailerId: trailerId,
      );

  factory AniListMediaInfo.fromGraphQl(Map<String, dynamic> map) {
    final title = map['title'] is Map ? map['title'] as Map : const {};
    final cover =
        map['coverImage'] is Map ? map['coverImage'] as Map : const {};
    final studiosRaw = map['studios'] is Map
        ? (map['studios'] as Map)['nodes']
        : const [];
    final studios = <String>[];
    if (studiosRaw is List) {
      for (final node in studiosRaw) {
        if (node is Map && node['name'] != null) {
          final name = node['name'].toString().trim();
          if (name.isNotEmpty && !studios.contains(name)) {
            studios.add(name);
          }
        }
      }
    }

    final genres = <String>[];
    if (map['genres'] is List) {
      for (final g in map['genres'] as List) {
        final s = g.toString().trim();
        if (s.isNotEmpty) genres.add(s);
      }
    }

    final tags = <String>[];
    if (map['tags'] is List) {
      for (final t in map['tags'] as List) {
        if (t is Map && t['isMediaSpoiler'] != true && t['name'] != null) {
          final s = t['name'].toString().trim();
          if (s.isNotEmpty) tags.add(s);
        }
      }
    }

    final nextAir = map['nextAiringEpisode'] is Map
        ? map['nextAiringEpisode'] as Map
        : null;
    final trailer = map['trailer'] is Map ? map['trailer'] as Map : const {};
    final entryMap = map['mediaListEntry'] is Map
        ? Map<String, dynamic>.from(map['mediaListEntry'] as Map)
        : null;

    final id = _asInt(map['id']);
    return AniListMediaInfo(
      id: id,
      idMal: map['idMal'] is int ? map['idMal'] as int : null,
      siteUrl: (map['siteUrl'] ?? 'https://anilist.co/anime/$id').toString(),
      romajiTitle: (title['romaji'] ?? '').toString().trim(),
      englishTitle: (title['english'] ?? '').toString().trim(),
      nativeTitle: (title['native'] ?? '').toString().trim(),
      coverUrl:
          (cover['large'] ?? cover['medium'] ?? '').toString().trim(),
      bannerUrl: (map['bannerImage'] ?? '').toString().trim(),
      format: (map['format'] ?? '').toString().trim(),
      status: (map['status'] ?? '').toString().trim(),
      season: (map['season'] ?? '').toString().trim(),
      seasonYear: map['seasonYear'] is int ? map['seasonYear'] as int : null,
      episodes: map['episodes'] is int ? map['episodes'] as int : null,
      duration: map['duration'] is int ? map['duration'] as int : null,
      averageScore:
          map['averageScore'] is int ? map['averageScore'] as int : null,
      meanScore: map['meanScore'] is int ? map['meanScore'] as int : null,
      popularity: map['popularity'] is int ? map['popularity'] as int : null,
      favourites: map['favourites'] is int ? map['favourites'] as int : null,
      source: (map['source'] ?? '').toString().trim(),
      studios: studios,
      genres: genres,
      tags: tags.take(6).toList(),
      isFavourite: map['isFavourite'] == true,
      nextAiringEpisode:
          nextAir != null && nextAir['episode'] is int ? nextAir['episode'] as int : null,
      nextAiringAt: nextAir != null && nextAir['airingAt'] is int
          ? nextAir['airingAt'] as int
          : null,
      mediaListEntry: entryMap != null
          ? AniListMediaListEntry.fromGraphQl(entryMap)
          : null,
      trailerSite: (trailer['site'] ?? '').toString().trim(),
      trailerId: (trailer['id'] ?? '').toString().trim(),
    );
  }
}

class AniListListItem {
  const AniListListItem({
    required this.entryId,
    required this.mediaId,
    required this.status,
    required this.progress,
    this.score = 0,
    required this.title,
    this.coverUrl = '',
    this.totalEpisodes,
    this.siteUrl = '',
    this.updatedAt = 0,
  });

  final int entryId;
  final int mediaId;
  final AniListMediaStatus status;
  final int progress;
  final double score;
  final String title;
  final String coverUrl;
  final int? totalEpisodes;
  final String siteUrl;
  final int updatedAt;
}

class AniListActivityItem {
  const AniListActivityItem({
    required this.id,
    required this.kind,
    required this.summary,
    this.mediaTitle = '',
    this.mediaCoverUrl = '',
    this.siteUrl = '',
    this.createdAt = 0,
  });

  final int id;
  final String kind; // 'list' | 'text'
  final String summary;
  final String mediaTitle;
  final String mediaCoverUrl;
  final String siteUrl;
  final int createdAt;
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
