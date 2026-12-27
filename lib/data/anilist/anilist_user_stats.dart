part of 'anilist_models.dart';

enum AniListStatGroup {
  genres('genre'),
  formats('format'),
  scores('score'),
  tags('tag'),
  studios('studio'),
  voiceActors('voiceActor'),
  staff('staff'),
  countries('country'),
  releaseYears('releaseYear'),
  startYears('startYear'),
  lengths('length');

  const AniListStatGroup(this.field);
  final String field;

  bool get ranked => switch (this) {
    tags || studios || voiceActors || staff => true,
    _ => false,
  };
  bool get animeOnly => this == studios || this == voiceActors;
  bool get hasSiteTab => ranked || this == genres;
}

/// A null kind is Shiori's cross-list calendar. A null group is the website's
/// overview. Never append a Shiori-only category to an AniList share URL.
typedef AniListStatsSelection = ({AniListKind? kind, AniListStatGroup? group});

extension AniListStatsPath on AniListStatsSelection {
  String get sitePath {
    final media = kind;
    if (media == null) return 'stats';
    final tab = group;
    return 'stats/${media.name}/${tab != null && tab.hasSiteTab ? tab.name : 'overview'}';
  }
}

typedef AniListStatRanking = ({
  AniListKind kind,
  AniListStatGroup group,
  AniListStatMetric metric,
});

enum AniListStatMetric {
  count('COUNT_DESC'),
  progress('PROGRESS_DESC'),
  mean('MEAN_SCORE_DESC');

  const AniListStatMetric(this.sort);
  final String sort;
}

/// Progress is measured in minutes for anime and in chapters for manga.
class AniListStatPoint {
  const AniListStatPoint(
    this.label,
    this.count, {
    this.progress = 0,
    this.mean = 0,
    this.credit,
  });

  final String label;
  final int count;
  final int progress;
  final double mean;
  final AniListRef? credit;

  num value(AniListStatMetric metric) => switch (metric) {
    AniListStatMetric.count => count,
    AniListStatMetric.progress => progress,
    AniListStatMetric.mean => mean,
  };

  static List<AniListStatPoint> parse(
    AniListKind kind,
    AniListStatGroup group,
    Object? data,
  ) {
    final points = <AniListStatPoint>[];
    for (final row in _objects(data)) {
      final count = _asInt(row['count']);
      final key = row[group.field];
      if (count <= 0 || key == null) continue;
      AniListRef? credit;
      String label;
      if (group.ranked) {
        final item = _object(key);
        if (group == AniListStatGroup.tags) {
          if (item['isAdult'] == true || item['isGeneralSpoiler'] == true) {
            continue;
          }
          label = _string(item['name']);
        } else {
          if (_asInt(item['id']) <= 0) continue;
          credit = AniListRef.fromGraphQl(
            group == AniListStatGroup.studios
                ? AniListKind.studio
                : AniListKind.staff,
            item,
          );
          label = credit.name;
        }
      } else {
        label = _string(key);
      }
      if (label.isEmpty) continue;
      points.add(
        AniListStatPoint(
          label,
          count,
          progress: _asInt(
            row[kind == AniListKind.anime ? 'minutesWatched' : 'chaptersRead'],
          ),
          mean: _meanScore(row['meanScore']),
          credit: credit,
        ),
      );
    }
    return points;
  }
}

double _meanScore(Object? value) {
  final mean = _asDouble(value);
  return mean > 0 && mean <= 100 ? mean : 0;
}

class AniListListStats {
  AniListListStats.fromGraphQl(AniListKind kind, AniListJson data)
    : count = _asInt(data['count']),
      mean = _meanScore(data['meanScore']),
      episodes = _asInt(data['episodesWatched']),
      minutes = _asInt(data['minutesWatched']),
      chapters = _asInt(data['chaptersRead']),
      volumes = _asInt(data['volumesRead']),
      statuses = {
        for (final row in _objects(data['statuses']))
          if (AniListMediaStatus.fromApi(_string(row['status']))
              case final status?)
            if (_asInt(row['count']) > 0) status: _asInt(row['count']),
      },
      groups = {
        for (final group in AniListStatGroup.values)
          if (data[group.name] is List)
            group: AniListStatPoint.parse(kind, group, data[group.name]),
      };

  final int count;
  final double mean;
  final int episodes;
  final int minutes;
  final int chapters;
  final int volumes;
  final Map<AniListMediaStatus, int> statuses;
  final Map<AniListStatGroup, List<AniListStatPoint>> groups;

  int? get ratedCount => groups[AniListStatGroup.scores]
      ?.where((point) => point.label != '0')
      .fold<int>(0, (sum, point) => sum + point.count);
}
