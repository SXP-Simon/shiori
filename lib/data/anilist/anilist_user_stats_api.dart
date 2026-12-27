part of 'anilist_client.dart';

mixin _UserStatsQueries on _AniListTransport {
  Future<AniListJson> _statUser(
    int userId,
    String query,
    String? token, {
    AniListStatMetric? metric,
  }) async {
    if (userId <= 0) {
      throw LocalizedArgumentError('无效的用户', 'Invalid user');
    }
    final data = await _query(
      query,
      token: token,
      variables: {
        'id': userId,
        if (metric != null) 'sort': [metric.sort],
      },
    );
    final user = _node(data['User']);
    if (user['id'] != userId) {
      throw LocalizedStateError('无法核对统计所属的用户', 'Could not verify the profile.');
    }
    return user;
  }

  String _rankingFields(AniListKind kind, AniListStatGroup group) {
    if (!kind.isMedia ||
        !group.ranked ||
        (group.animeOnly && kind != AniListKind.anime)) {
      throw LocalizedArgumentError('无效的统计类别', 'Invalid ranking');
    }
    final item = switch (group) {
      AniListStatGroup.tags => 'name isAdult isGeneralSpoiler',
      AniListStatGroup.studios => 'id name',
      _ => _personFields,
    };
    final progress = kind == AniListKind.anime
        ? 'minutesWatched'
        : 'chaptersRead';
    return '''
      ${group.name}(limit:20,sort:\$sort) {
        ${group.field} { $item } count meanScore $progress
      }
    ''';
  }

  /// One aggregate query for both lists, including the selected ranking on
  /// direct links. Omit mediaIds arrays, which can have thousands of entries.
  Future<Map<AniListKind, AniListListStats>> fetchUserStatistics({
    required int userId,
    AniListStatRanking? ranking,
    String? token,
  }) async {
    final extra = ranking == null
        ? ''
        : _rankingFields(ranking.kind, ranking.group);
    final sort = ranking == null ? '' : r',$sort:[UserStatisticsSort]';
    String fields(AniListKind kind) {
      final progress = kind == AniListKind.anime
          ? 'minutesWatched'
          : 'chaptersRead';
      return '''
      count meanScore $progress
      statuses { status count }
      genres { genre count meanScore $progress }
      formats { format count meanScore $progress }
      scores { score count meanScore $progress }
      countries { country count meanScore $progress }
      lengths { length count meanScore $progress }
      startYears { startYear count meanScore $progress }
      releaseYears { releaseYear count meanScore $progress }
      ${ranking?.kind == kind ? extra : ''}
    ''';
    }

    final query =
        '''
      query ProfileStats(\$id:Int!$sort) {
        User(id:\$id) {
          id statistics {
            anime { episodesWatched ${fields(AniListKind.anime)} }
            manga { volumesRead ${fields(AniListKind.manga)} }
          }
        }
      }
    ''';
    final user = await _statUser(userId, query, token, metric: ranking?.metric);
    final stats = _node(user['statistics']);
    return {
      for (final kind in [AniListKind.anime, AniListKind.manga])
        if (stats[kind.name] case final Map data)
          kind: AniListListStats.fromGraphQl(kind, _node(data)),
    };
  }

  /// Request only the ranking being viewed. The server orders the full data
  /// before applying the limit, e.g. top by time may differ from top by count.
  Future<List<AniListStatPoint>> fetchUserRanking({
    required int userId,
    required AniListKind kind,
    required AniListStatGroup group,
    required AniListStatMetric metric,
    String? token,
  }) async {
    final query =
        '''
      query ProfileRanking(\$id:Int!,\$sort:[UserStatisticsSort]) {
        User(id:\$id) {
          id statistics {
            ${kind.name} { ${_rankingFields(kind, group)} }
          }
        }
      }
    ''';
    final user = await _statUser(userId, query, token, metric: metric);
    final stats = _node(_node(user['statistics'])[kind.name]);
    return AniListStatPoint.parse(kind, group, stats[group.name]);
  }

  /// The six-month activity calendar still lives under the legacy stats
  /// field. Keep it opt-in and independent from the current statistics API.
  Future<Map<DateTime, int>> fetchUserActivityHistory({
    required int userId,
    String? token,
  }) async {
    const query = r'''
      query ProfileActivityHistory($id:Int!) {
        User(id:$id) { id stats { activityHistory { date amount } } }
      }
    ''';
    final user = await _statUser(userId, query, token);
    final days = <DateTime, int>{};
    final rows = _node(user['stats'])['activityHistory'];
    if (rows is! List) return days;
    for (final event in rows.whereType<Map>()) {
      final timestamp = event['date'];
      final amount = event['amount'];
      if (timestamp is! int ||
          timestamp <= 0 ||
          timestamp > 0x7fffffff ||
          amount is! int ||
          amount <= 0) {
        continue;
      }
      final date = DateTime.fromMillisecondsSinceEpoch(
        timestamp * 1000,
        isUtc: true,
      );
      days[DateTime.utc(date.year, date.month, date.day)] = amount;
    }
    return days;
  }
}
