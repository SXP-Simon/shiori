part of 'anilist_client.dart';

const _castFields =
    '''
  role node { $_personFields }
  voiceActors(language:JAPANESE,sort:RELEVANCE) { $_personFields languageV2 }
''';
const _staffFields = 'role node { $_personFields }';
const _recommendationFields =
    'rating userRating mediaRecommendation { $_cardFields }';

String _entityName(AniListKind kind) => switch (kind) {
  AniListKind.character => 'Character',
  AniListKind.staff => 'Staff',
  AniListKind.studio => 'Studio',
  _ => throw LocalizedArgumentError('无效的人员或制作公司', 'Invalid person or studio'),
};

mixin _CatalogQueries on _AniListTransport {
  /// Enrich a whole season in one request. No title, bookmark or
  /// playback identifier is sent. Only a signed viewer can request
  /// their own recent, non-private list signals.
  Future<({List<AniListMediaInfo> season, List<AniListMediaInfo> recent})>
  homeMetadata({
    required int year,
    required String season,
    int? viewer,
    String? token,
  }) async {
    final signed =
        viewer != null && viewer > 0 && token?.trim().isNotEmpty == true;
    const query = r'''
      query HomeSeason($year:Int!, $season:MediaSeason!, $viewer:Int, $signed:Boolean!) {
        season:Page(perPage:50) {
          media(type:ANIME,seasonYear:$year,season:$season,sort:[POPULARITY_DESC],isAdult:false) {
            id idMal type seasonYear format genres averageScore bannerImage coverImage { large }
            isAdult isRecommendationBlocked
            studios(isMain:true) { nodes { name } }
            tags { name rank isMediaSpoiler isGeneralSpoiler isAdult }
            title { english romaji native }
          }
        }
        recent:Page(perPage:50) @include(if:$signed) {
          mediaList(userId:$viewer,type:ANIME,sort:[UPDATED_TIME_DESC]) {
            id mediaId status private score(format:POINT_10_DECIMAL)
            media {
              id type isAdult format seasonYear genres
              studios(isMain:true) { nodes { name } }
              tags { name rank isMediaSpoiler isGeneralSpoiler isAdult }
              title { english romaji native }
            }
          }
        }
      }
    ''';
    final data = await _query(
      query,
      token: signed ? token : null,
      variables: {
        'year': year,
        'season': season,
        'signed': signed,
        if (signed) 'viewer': viewer,
      },
    );
    List<AniListJson> rows(String page, String key) {
      final list = data[page] is Map ? data[page][key] : null;
      return list is List
          ? list.whereType<AniListJson>().take(50).toList()
          : [];
    }

    return (
      season: [
        for (final media in rows('season', 'media'))
          if (_publicMedia(media) &&
              media['type'] == 'ANIME' &&
              media['seasonYear'] == year &&
              media['isRecommendationBlocked'] != true)
            AniListMediaInfo.fromGraphQl(media),
      ],
      recent: [
        if (signed)
          for (final row in rows('recent', 'mediaList'))
            if (row['private'] == false &&
                row['media'] is AniListJson &&
                _publicMedia(row['media']) &&
                row['media']['type'] == 'ANIME' &&
                row['mediaId'] == row['media']['id'])
              AniListMediaInfo.fromGraphQl({
                ...row['media'] as AniListJson,
                'mediaListEntry': row,
              }),
      ],
    );
  }

  /// An AniList ID identifies anime and manga unambiguously. Source-site MAL
  /// IDs and free-text fallback are scoped to anime to avoid false matches.
  Future<AniListMediaInfo?> fetchMedia({
    int? id,
    int? malId,
    String? search,
    String? token,
    bool includeRichDetails = false,
    bool includeRecommendations = false,
  }) async {
    final vars = <String, dynamic>{};
    if (id != null && id > 0) {
      vars['id'] = id;
    } else if (malId != null && malId > 0) {
      vars['idMal'] = malId;
      vars['type'] = 'ANIME';
    } else if (search?.trim().isNotEmpty == true) {
      vars['search'] = search!.trim();
      vars['type'] = 'ANIME';
    } else {
      return null;
    }
    const richFields =
        '''
      description(asHtml:true) synonyms chapters volumes endDate { year month day }
      startDate { year month day }
      rankings { rank type year season allTime }
      studios { edges { isMain node { id name } } }
      externalLinks { site url language isDisabled }
      characters(sort:[ROLE, RELEVANCE], page:1, perPage:10) {
        pageInfo { hasNextPage } edges { $_castFields }
      }
      staff(sort:RELEVANCE, page:1, perPage:6) {
        pageInfo { hasNextPage } edges { $_staffFields }
      }
      relations { edges { relationType(version:2) node { $_cardFields } } }
      streamingEpisodes { title thumbnail }
    ''';
    const recommendations =
        '''
      recommendations(sort:RATING_DESC, page:1, perPage:12) {
        pageInfo { hasNextPage } nodes { $_recommendationFields }
      }
    ''';
    final query =
        '''
      query (\$id:Int,\$idMal:Int,\$search:String,\$type:MediaType) {
        Media(id:\$id,idMal:\$idMal,search:\$search,type:\$type) {
          $_cardFields idMal siteUrl bannerImage status season episodes duration
          meanScore popularity favourites source genres isFavouriteBlocked isRecommendationBlocked isReviewBlocked
          tags { name rank description isMediaSpoiler isGeneralSpoiler isAdult }
          nextAiringEpisode { episode airingAt } trailer { id site }
          ${includeRichDetails ? richFields : 'studios(isMain:true) { nodes { name } }'}
          ${includeRichDetails || includeRecommendations ? recommendations : ''}
          ${token?.trim().isNotEmpty == true ? 'isFavourite mediaListEntry { $_entryFields }' : ''}
        }
      }
    ''';
    try {
      final data = await _query(query, variables: vars, token: token);
      if (data['Media'] == null) return null;
      return AniListMediaInfo.fromGraphQl(_node(data['Media']));
    } on _AniListNotFound {
      // Matching is optional on source pages. Do not turn a missing record
      // into a network retry prompt.
      return null;
    }
  }

  static final Map<int, Map<int, String>> _episodeThumbCache = {};

  /// Fetch public episode thumbnail URLs from AniList `streamingEpisodes`.
  /// Uses an unauthenticated public query and caches results in memory so
  /// Mainland/Bangumi detail pages can enrich episode cards silently.
  Future<Map<int, String>> fetchStreamingEpisodes(int id) async {
    if (id <= 0) return const {};
    final cached = _episodeThumbCache[id];
    if (cached != null) return cached;
    const query = r'''
      query ($id:Int) {
        Media(id:$id, type:ANIME) {
          isAdult
          streamingEpisodes { title thumbnail }
        }
      }
    ''';
    try {
      final data = await _query(query, variables: {'id': id});
      final media = data['Media'];
      if (media is! Map || media['isAdult'] == true) {
        return const {};
      }
      final parsed = parseAniListStreamingThumbnails(
        media['streamingEpisodes'],
      );
      if (_episodeThumbCache.length >= 200) {
        _episodeThumbCache.remove(_episodeThumbCache.keys.first);
      }
      _episodeThumbCache[id] = parsed;
      return parsed;
    } on _AniListNotFound {
      return const {};
    }
  }

  Future<List<AniListMediaInfo>> browseAnime({
    String sort = 'TRENDING_DESC',
    String? search,
    String? season,
    int? seasonYear,
    int page = 1,
    int perPage = 24,
    String? token,
  }) async => (await browseMedia(
    kind: AniListKind.anime,
    sort: sort,
    search: search,
    season: season,
    seasonYear: seasonYear,
    page: page,
    perPage: perPage,
    token: token,
  )).items;

  Future<AniListPage<AniListMediaInfo>> browseMedia({
    required AniListKind kind,
    String sort = 'TRENDING_DESC',
    String? search,
    String? season,
    int? seasonYear,
    String? genre,
    String? tag,
    String? country,
    String? format,
    String? status,
    bool? isAdult,
    int page = 1,
    int perPage = 24,
    String? token,
  }) async {
    final effectiveAdult = !allowAdult ? false : isAdult;
    final adultClause = switch (effectiveAdult) {
      false => ', isAdult:false',
      true => ', isAdult:true',
      null => '',
    };
    final query =
        '''
      query (\$page:Int!, \$perPage:Int!, \$type:MediaType!, \$sort:[MediaSort], \$search:String,
        \$season:MediaSeason, \$seasonYear:Int, \$year:String, \$genre:String, \$tag:String,
        \$format:MediaFormat, \$status:MediaStatus, \$country:CountryCode) {
        Page(page:\$page, perPage:\$perPage) {
          pageInfo { hasNextPage }
          media(type:\$type, sort:\$sort, search:\$search, season:\$season, seasonYear:\$seasonYear,
            startDate_like:\$year, genre:\$genre, tag:\$tag,format:\$format, status:\$status, countryOfOrigin:\$country$adultClause) {
            $_cardFields idMal siteUrl bannerImage status season episodes chapters duration
            popularity favourites genres isRecommendationBlocked studios(isMain:true) { nodes { name } }
          }
        }
      }
    ''';
    final clean = search?.trim() ?? '';
    final data = await _query(
      query,
      token: token,
      variables: {
        'type': kind.type,
        'page': page,
        'perPage': perPage,
        'sort': clean.isNotEmpty ? ['SEARCH_MATCH', 'POPULARITY_DESC'] : [sort],
        if (clean.isNotEmpty) 'search': clean,
        'season': ?season,
        if (seasonYear != null && kind == AniListKind.anime)
          'seasonYear': seasonYear,
        if (seasonYear != null && kind == AniListKind.manga)
          'year': '$seasonYear%',
        'genre': ?genre,
        'tag': ?tag,
        'country': ?country,
        'format': ?format,
        'status': ?status,
      },
    );
    return AniListPage.parse(
      data['Page'],
      'media',
      AniListMediaInfo.fromGraphQl,
      where: switch (effectiveAdult) {
        false => _publicMedia,
        true => (m) => _anyValidMedia(m) && m['isAdult'] == true,
        null => _anyValidMedia,
      },
    );
  }

  Future<AniListPage<AniListRef>> browsePeople({
    required AniListKind kind,
    String? search,
    int page = 1,
    String? token,
    bool birthdays = false,
  }) async {
    final clean = search?.trim() ?? '';
    // AniList's users directory can return 500 for an unconstrained query.
    if (kind == AniListKind.user && clean.isEmpty) return const AniListPage([]);
    final sort = clean.isNotEmpty ? 'SEARCH_MATCH' : 'FAVOURITES_DESC';
    final fields = switch (kind) {
      AniListKind.user => _userFields,
      AniListKind.character => '$_personFields favourites',
      AniListKind.staff => '$_personFields languageV2 favourites',
      AniListKind.studio => 'id name favourites',
      _ => throw LocalizedArgumentError(
        '请使用作品搜索',
        'Use the anime or manga search',
      ),
    };
    final query =
        '''
      query (\$page:Int!,\$search:String) {
        Page(page:\$page,perPage:24) {
          pageInfo { hasNextPage }
          items: ${kind.collection}(search:\$search, sort:$sort ${birthdays && kind.isPerson ? 'isBirthday:true' : ''}) { $fields }
        }
      }
    ''';
    final data = await _query(
      query,
      token: token,
      variables: {'page': page, if (clean.isNotEmpty) 'search': clean},
    );
    return AniListPage.parse(
      data['Page'],
      'items',
      (node) => AniListRef.fromGraphQl(kind, node),
    );
  }

  Future<AniListPage<AniListCharacterItem>> fetchCast({
    required int mediaId,
    int page = 1,
    String? token,
    String? language = 'JAPANESE',
    String? role,
  }) async {
    const query =
        '''
      query (\$id:Int!,\$page:Int!,\$language:StaffLanguage,\$role:CharacterRole) {
        Media(id:\$id) {
          characters(page:\$page,perPage:24,sort:[ROLE, RELEVANCE],role:\$role) {
            pageInfo { hasNextPage }
            edges {
              role node { $_personFields }
              voiceActors(language:\$language,sort:RELEVANCE) { $_personFields languageV2 }
            }
          }
        }
      }
    ''';
    final data = await _query(
      query,
      token: token,
      variables: {
        'id': mediaId,
        'page': page,
        'language': ?language,
        'role': ?role,
      },
    );
    return AniListPage.parse(
      _node(data['Media'])['characters'],
      'edges',
      AniListCharacterItem.fromEdge,
      where: (e) => e['node'] is Map && _publicMedia(_node(e['node'])),
    );
  }

  Future<AniListPage<AniListRef>> fetchStaff({
    required int mediaId,
    int page = 1,
    String? token,
  }) async {
    const query =
        '''
      query (\$id:Int!,\$page:Int!) {
        Media(id:\$id) { staff(page:\$page,perPage:24,sort:RELEVANCE) {
          pageInfo {hasNextPage} edges { $_staffFields }
        } }
      }
    ''';
    final data = await _query(
      query,
      token: token,
      variables: {'id': mediaId, 'page': page},
    );
    return AniListPage.parse(
      _node(data['Media'])['staff'],
      'edges',
      (edge) => AniListRef.fromGraphQl(
        AniListKind.staff,
        _node(edge['node']),
        subtitle: edge['role'] as String?,
      ),
      where: (e) => e['node'] is Map && _publicMedia(_node(e['node'])),
    );
  }

  Future<AniListProfile> fetchProfile({
    required AniListKind kind,
    required int id,
    String? token,
  }) async {
    const basics = '''
      id image { large medium } description(asHtml:true,htmlVersion:2) age gender bloodType
      dateOfBirth { year month day } height { initial { metric } } isFavouriteBlocked
    ''';
    final fields = switch (kind) {
      AniListKind.character =>
        '$basics name { userPreferred full native alternative alternativeSpoiler }',
      AniListKind.staff =>
        '''
        $basics name { userPreferred full native alternative } languageV2 primaryOccupations
        yearsActive homeTown dateOfDeath { year month day }
        characterMedia(page:1,perPage:1) { edges { id } }
        staffMedia(page:1,perPage:1) { edges { id } }
      ''',
      AniListKind.studio => 'id name isAnimationStudio',
      _ => throw LocalizedArgumentError('不是人员或公司', 'Select a person or studio'),
    };
    final query =
        '''
      query (\$id:Int!) {
        profile: ${_entityName(kind)}(id:\$id) { $fields favourites isFavourite }
      }
    ''';
    final data = await _query(query, token: token, variables: {'id': id});
    return AniListProfile.fromGraphQl(kind, _node(data['profile']));
  }

  Future<AniListPage<AniListCredit>> fetchCredits({
    required AniListRef person,
    required AniListCreditType type,
    bool animeOnly = false,
    String sort = 'START_DATE_DESC',
    String? language = 'JAPANESE',
    int page = 1,
    String? token,
  }) async {
    if (animeOnly && !type.supportsMediaType) {
      throw LocalizedArgumentError('此名单不支持按类型筛选', 'Unsupported media filter');
    }
    final typeFilter = animeOnly ? ',type:ANIME' : '';
    final appearances = type == AniListCreditType.appearances;
    final fields = switch (type) {
      AniListCreditType.appearances =>
        'characterRole voiceActors(language:\$language,sort:RELEVANCE) { $_personFields languageV2 }',
      AniListCreditType.voice => 'characterRole characters { $_personFields }',
      AniListCreditType.production => 'staffRole',
      AniListCreditType.studio => '',
    };
    final query =
        '''
      query (\$id:Int!,\$page:Int!,\$sort:[MediaSort] ${appearances ? r',$language:StaffLanguage' : ''}) {
        profile: ${_entityName(person.kind)}(id:\$id) {
          credits: ${type.field}(sort:\$sort,page:\$page,perPage:24$typeFilter) {
            pageInfo { hasNextPage } edges { $fields node { $_cardFields } }
          }
        }
      }
    ''';
    final data = await _query(
      query,
      token: token,
      variables: {
        'id': person.id,
        'page': page,
        'sort': [sort],
        if (appearances && language != null) 'language': language,
      },
    );
    return AniListPage.parse(
      _node(data['profile'])['credits'],
      'edges',
      AniListCredit.fromEdge,
      where: (edge) =>
          edge['node'] is Map &&
          (!animeOnly || edge['node']['type'] == 'ANIME') &&
          _publicMedia(_node(edge['node'])),
    );
  }

  Future<AniListDistributions> fetchStats(int mediaId, {String? token}) async {
    const query = r'''
      query ($id:Int!) {
        Media(id:$id) { stats { scoreDistribution {score amount} statusDistribution {status amount} } }
      }
    ''';
    final data = await _query(query, token: token, variables: {'id': mediaId});
    return AniListDistributions.fromGraphQl(
      _node(_node(data['Media'])['stats'], (
        '暂无统计数据',
        'No statistics available',
      )),
    );
  }

  /// Distinct from user-voted recommendations. The source screens only use
  /// these public catalogue matches if AniList returned no usable votes.
  Future<List<AniListRelatedItem>> fetchSimilarAnime(
    AniListMediaInfo work,
  ) async {
    final tags = work.tags.take(2).toList();
    final genres = work.genres.take(2).toList();
    if (work.isManga || work.id <= 0 || (tags.isEmpty && genres.isEmpty)) {
      return const [];
    }
    // AniList intersects tag_in and genre_in. Query them independently so
    // that a niche combination can still surface other works in this format.
    const fields =
        '''
      $_cardFields genres tags { name rank isMediaSpoiler isGeneralSpoiler isAdult }
    ''';
    const query =
        '''
      query SimilarAnime(\$id:Int!,\$tags:[String],\$genres:[String],\$format:MediaFormat,
          \$byTag:Boolean!,\$byGenre:Boolean!) {
        themes:Page(perPage:20) @include(if:\$byTag) {
          media(type:ANIME,id_not:\$id,isAdult:false,status_not:NOT_YET_RELEASED,
            tag_in:\$tags,sort:POPULARITY_DESC) { $fields }
        }
        genres:Page(perPage:20) @include(if:\$byGenre) {
          media(type:ANIME,id_not:\$id,isAdult:false,status_not:NOT_YET_RELEASED,
            genre_in:\$genres,format:\$format,sort:SCORE_DESC) { $fields }
        }
      }
    ''';
    final data = await _query(
      query,
      variables: {
        'id': work.id,
        'byTag': tags.isNotEmpty,
        'byGenre': genres.isNotEmpty,
        if (tags.isNotEmpty) 'tags': tags,
        if (genres.isNotEmpty) 'genres': genres,
        if (work.format.isNotEmpty) 'format': work.format,
      },
    );
    final candidates =
        <int, ({int themes, int score, AniListRelatedItem item})>{};
    for (final key in ['themes', 'genres']) {
      if (data[key] == null) continue;
      for (final json
          in (_node(data[key])['media'] as List? ?? const [])
              .whereType<Map>()) {
        final row = _node(json);
        if (!_publicMedia(row) ||
            row['type'] != 'ANIME' ||
            row['id'] == work.id) {
          continue;
        }
        final item = AniListRelatedItem.fromEdge({'node': row});
        if (item.title.isEmpty || candidates.containsKey(item.id)) continue;
        final candidate = AniListMediaInfo.fromGraphQl(row);
        // Only infer these themes when the original work shares them.
        // Explicit community recommendations retain AniList's own order.
        if (candidate.genres.any(
          (g) => (g == 'Ecchi' || g == 'Hentai') && !work.genres.contains(g),
        )) {
          continue;
        }
        final sharedGenres = candidate.genres
            .where(work.genres.contains)
            .length;
        final sharedTags = candidate.details.tags
            .where((tag) => !tag.spoiler && work.tags.contains(tag.name))
            .toList();
        if (sharedGenres == 0 && sharedTags.isEmpty) continue;
        // Prefer matches for the work's two main public themes over broad
        // categories. Each shared genre/format counts like one full-rank tag.
        final themes = sharedTags
            .where((tag) => tags.contains(tag.name))
            .length;
        final score =
            sharedGenres * 100 +
            sharedTags.fold<int>(0, (sum, tag) => sum + tag.rank) +
            (item.format == work.format ? 100 : 0) +
            (item.averageScore ?? 0);
        candidates[item.id] = (themes: themes, score: score, item: item);
      }
    }
    final ranked = candidates.values.toList()
      ..sort((a, b) {
        if (a.themes != b.themes) return b.themes.compareTo(a.themes);
        if (a.score != b.score) return b.score.compareTo(a.score);
        return b.item.id.compareTo(a.item.id);
      });
    return ranked.take(12).map((entry) => entry.item).toList();
  }

  Future<AniListPage<AniListRelatedItem>> fetchRecommendations({
    required int mediaId,
    int page = 1,
    String? token,
  }) async {
    const query =
        '''
      query (\$id:Int!,\$page:Int!) {
        Media(id:\$id) { recommendations(page:\$page,perPage:24,sort:RATING_DESC) {
          pageInfo { hasNextPage } nodes { $_recommendationFields }
        } }
      }
    ''';
    final data = await _query(
      query,
      token: token,
      variables: {'id': mediaId, 'page': page},
    );
    return AniListPage.parse(
      _node(data['Media'])['recommendations'],
      'nodes',
      AniListRelatedItem.fromEdge,
      where: (row) =>
          row['mediaRecommendation'] is Map &&
          _publicMedia(_node(row['mediaRecommendation'])),
    );
  }

  Future<AniListPage<AniListRecommendation>> fetchRecommendationFeed({
    String? token,
    int page = 1,
    bool recent = false,
    bool lowest = false,
    bool fromList = false,
    int? userId,
  }) async {
    const query =
        '''
      query (\$user:Int,\$page:Int!,\$sort:[RecommendationSort],\$onList:Boolean) {
        Page(page:\$page,perPage:20) {
          pageInfo { hasNextPage }
          recommendations(userId:\$user,sort:\$sort,onList:\$onList) {
            media { $_cardFields isRecommendationBlocked }
            $_recommendationFields
          }
        }
      }
    ''';
    final data = await _query(
      query,
      token: token,
      variables: {
        'page': page,
        'user': ?userId,
        if (fromList) 'onList': true,
        'sort': [if (!recent) lowest ? 'RATING' : 'RATING_DESC', 'ID_DESC'],
      },
    );
    return AniListPage.parse(
      data['Page'],
      'recommendations',
      (row) {
        final source = _node(row['media']);
        return (
          source: AniListRef.fromGraphQl(
            AniListKind.media(source['type']),
            source,
          ),
          target: AniListRelatedItem.fromEdge(row),
          blocked: source['isRecommendationBlocked'] == true,
        );
      },
      where: (row) =>
          row['media'] is Map &&
          _publicMedia(_node(row['media'])) &&
          row['mediaRecommendation'] is Map &&
          _publicMedia(_node(row['mediaRecommendation'])),
    );
  }

  Future<AniListRelatedItem> rateRecommendation({
    required String token,
    required int mediaId,
    required int relatedId,
    required String rating,
  }) async {
    if (mediaId == relatedId || mediaId <= 0 || relatedId <= 0) {
      throw LocalizedArgumentError('请选择另一部作品', 'Select a different title');
    }
    const mutation =
        '''
      mutation (\$id:Int!,\$other:Int!,\$rating:RecommendationRating!) {
        SaveRecommendation(mediaId:\$id, mediaRecommendationId:\$other, rating:\$rating) { $_recommendationFields }
      }
    ''';
    final data = await _query(
      mutation,
      token: token,
      variables: {'id': mediaId, 'other': relatedId, 'rating': rating},
    );
    final saved = _node(data['SaveRecommendation'], (
      '推荐投票失败',
      'Could not submit your vote',
    ));
    final work = _node(saved['mediaRecommendation'], (
      '推荐作品暂不可用',
      'This recommendation is unavailable',
    ));
    if (work['id'] != relatedId || !_publicMedia(work)) {
      throw LocalizedStateError(
        '推荐作品已变更，请刷新重试',
        'This recommendation changed. Refresh and try again.',
      );
    }
    return AniListRelatedItem.fromEdge(saved);
  }

  Future<AniListPage<AniListRef>> fetchMutualFollowers({
    required int userId,
    required String token,
    int page = 1,
  }) async {
    if (token.trim().isEmpty) {
      throw LocalizedStateError(
        '请先授权 AniList',
        'Connect your AniList account first',
      );
    }
    if (userId <= 0) throw LocalizedArgumentError('无效的用户', 'Invalid user');
    const query =
        '''
      query (\$id:Int!, \$page:Int!) {
        Page(page:\$page,perPage:24) {
          pageInfo { hasNextPage }
          mutualFollowers(userId:\$id,sort:ID_DESC) { $_userFields }
        }
      }
    ''';
    final data = await _query(
      query,
      token: token,
      variables: {'id': userId, 'page': page},
    );
    return AniListPage.parse(
      data['Page'],
      'mutualFollowers',
      (row) => AniListRef.fromGraphQl(AniListKind.user, row),
      where: (row) => row['id'] is int && (row['id'] as int) > 0,
    );
  }

  /// Both lists belong to the bearer. Check the viewer in the same response
  /// and keep private notes separate from reusable profile links.
  Future<AniListPage<({AniListRef user, String note})>> fetchFollowRequests({
    required String token,
    required int viewerId,
    bool sent = false,
    int page = 1,
  }) async {
    if (token.trim().isEmpty || viewerId <= 0) {
      throw LocalizedStateError(
        '请先授权 AniList',
        'Connect your AniList account first',
      );
    }
    final field = sent ? 'sentFollowRequests' : 'followRequests';
    final query =
        '''
      query (\$page:Int!) {
        Viewer { id }
        Page(page:\$page,perPage:24) {
          pageInfo { hasNextPage }
          $field { $_userFields followRequestNote }
        }
      }
    ''';
    final data = await _query(query, token: token, variables: {'page': page});
    if (_node(data['Viewer'])['id'] != viewerId) {
      throw LocalizedStateError(
        '账号已变更，请重新连接 AniList',
        'Your account changed. Reconnect to AniList.',
      );
    }
    final result = _node(data['Page']);
    if (result[field] is! List) {
      throw LocalizedStateError(
        '未能读取关注申请，请重试',
        'Could not load follow requests. Try again.',
      );
    }
    return AniListPage.parse(
      result,
      field,
      (row) => (
        user: AniListRef.fromGraphQl(AniListKind.user, row),
        note: (row['followRequestNote'] as String?)?.trim() ?? '',
      ),
      where: (row) =>
          row['id'] is int && (row['id'] as int) > 0 && row['id'] != viewerId,
    );
  }

  /// The optional note is sent as a variable only after explicit submission.
  Future<({bool following, bool requested})> sendFollowRequest({
    required String token,
    required int userId,
    required String note,
  }) async {
    if (userId <= 0) throw LocalizedArgumentError('无效的用户', 'Invalid user');
    const mutation = r'''
      mutation ($id:Int!, $note:String) {
        ToggleFollow(userId:$id,note:$note) { id isFollowing isFollowRequested }
      }
    ''';
    final data = await _query(
      mutation,
      token: token,
      variables: {
        'id': userId,
        if (note.trim().isNotEmpty) 'note': note.trim(),
      },
    );
    final user = _node(data['ToggleFollow'], (
      '发送关注申请失败',
      'Could not send the follow request',
    ));
    if (user['id'] != userId ||
        (user['isFollowing'] != true && user['isFollowRequested'] != true)) {
      throw LocalizedStateError(
        '未能确认申请状态，请刷新主页',
        'Could not confirm the request. Refresh the profile.',
      );
    }
    return (
      following: user['isFollowing'] == true,
      requested: user['isFollowRequested'] == true,
    );
  }

  /// Never use ToggleFollow to cancel. The recipient may already have
  /// accepted, in which case a toggle could silently unfollow them.
  Future<({bool following, bool requested})> cancelFollowRequest({
    required String token,
    required int userId,
  }) async {
    if (userId <= 0) throw LocalizedArgumentError('无效的用户', 'Invalid user');
    const mutation = r'''
      mutation ($id:Int!) {
        CancelFollowRequest(userId:$id) { id isFollowing isFollowRequested }
      }
    ''';
    final data = await _query(
      mutation,
      token: token,
      variables: {'id': userId},
    );
    final user = _node(data['CancelFollowRequest'], (
      '撤回关注申请失败',
      'Could not withdraw the follow request',
    ));
    if (user['id'] != userId || user['isFollowRequested'] != false) {
      throw LocalizedStateError(
        '未能确认撤回结果，请刷新后重试',
        'Could not confirm the withdrawal. Refresh and try again.',
      );
    }
    return (following: user['isFollowing'] == true, requested: false);
  }

  /// Apply a decision to the sender, never to a notification ID.
  Future<void> respondToFollowRequest({
    required String token,
    required int userId,
    required bool approve,
  }) async {
    if (userId <= 0) throw LocalizedArgumentError('无效的用户', 'Invalid user');
    final field = approve ? 'ApproveFollowRequest' : 'DeclineFollowRequest';
    final data = await _query(
      'mutation (\$id:Int!) { $field(userId:\$id) { id isFollower } }',
      token: token,
      variables: {'id': userId},
    );
    final user = _node(data[field], (
      '处理关注申请失败',
      'Could not process the follow request',
    ));
    if (user['id'] != userId || user['isFollower'] != approve) {
      throw LocalizedStateError(
        '未能确认申请状态，请刷新后重试',
        'Could not confirm the request. Refresh and try again.',
      );
    }
  }
}
