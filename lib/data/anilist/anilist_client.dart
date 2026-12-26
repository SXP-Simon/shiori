import 'package:dio/dio.dart';

import 'package:shiori/data/anilist/anilist_models.dart';

/// GraphQL v2 client for AniList (https://graphql.anilist.co).
///
/// Supports:
/// - Public anime metadata enrichment (by AniList ID, MAL ID, or title search)
/// - OAuth2 Implicit Grant / PIN token login (Viewer profile + stats)
/// - Public profile & list lookup by username (even without signing in)
/// - Watch progress & list status sync (`SaveMediaListEntry`, public or private)
/// - Favourite toggle (`ToggleFavourite`)
/// - Publishing public status updates (`SaveTextActivity`) & fetching public feed
class AniListClient {
  AniListClient({Dio? dio})
      : _dio = dio ??
            Dio(
              BaseOptions(
                baseUrl: endpoint,
                connectTimeout: const Duration(seconds: 12),
                receiveTimeout: const Duration(seconds: 15),
                headers: const {
                  'Content-Type': 'application/json',
                  'Accept': 'application/json',
                },
              ),
            );

  static const String endpoint = 'https://graphql.anilist.co';
  static const String developerSettingsUrl =
      'https://anilist.co/settings/developer';
  static const String pinRedirectUrl = 'https://anilist.co/api/v2/oauth/pin';

  /// Builds the AniList OAuth2 Implicit Grant URL that redirects to AniList's
  /// built-in PIN/Token page (`https://anilist.co/api/v2/oauth/pin`).
  static String buildAuthorizeUrl(String clientId) {
    final clean = Uri.encodeQueryComponent(clientId.trim());
    return 'https://anilist.co/api/v2/oauth/authorize?client_id=$clean&response_type=token';
  }

  final Dio _dio;

  Future<Map<String, dynamic>> _query(
    String query, {
    Map<String, dynamic>? variables,
    String? token,
  }) async {
    final headers = <String, dynamic>{
      'Content-Type': 'application/json',
      'Accept': 'application/json',
    };
    final cleanToken = token?.trim() ?? '';
    if (cleanToken.isNotEmpty) {
      headers['Authorization'] = 'Bearer $cleanToken';
    }

    final response = await _dio.post<dynamic>(
      endpoint,
      data: <String, dynamic>{
        'query': query,
        'variables': ?variables,
      },
      options: Options(
        headers: headers,
        validateStatus: (status) => status != null && status < 500,
      ),
    );

    final body = response.data;
    if (body is! Map) {
      throw StateError('AniList returned unexpected response (${response.statusCode})');
    }
    final map = Map<String, dynamic>.from(body);
    final errors = map['errors'];
    if (errors is List && errors.isNotEmpty) {
      final first = errors.first;
      final msg = first is Map ? (first['message'] ?? first).toString() : '$first';
      throw StateError('AniList API: $msg');
    }
    final data = map['data'];
    if (data is! Map) {
      throw StateError('AniList response missing data');
    }
    return Map<String, dynamic>.from(data);
  }

  Future<AniListUser> fetchViewer(String token) async {
    const q = r'''
query {
  Viewer {
    id
    name
    siteUrl
    bannerImage
    avatar { large medium }
    statistics {
      anime {
        count
        episodesWatched
        minutesWatched
        meanScore
      }
    }
  }
}
''';
    final data = await _query(q, token: token);
    final viewer = data['Viewer'];
    if (viewer is! Map) {
      throw StateError('未能获取 AniList 账户信息，请检查 Token 是否有效');
    }
    return AniListUser.fromGraphQl(Map<String, dynamic>.from(viewer));
  }

  Future<AniListUser> fetchPublicUser(String username) async {
    const q = r'''
query ($name: String) {
  User(name: $name) {
    id
    name
    siteUrl
    bannerImage
    avatar { large medium }
    statistics {
      anime {
        count
        episodesWatched
        minutesWatched
        meanScore
      }
    }
  }
}
''';
    final data = await _query(q, variables: {'name': username.trim()});
    final user = data['User'];
    if (user is! Map) {
      throw StateError('未找到 AniList 用户 "$username"');
    }
    return AniListUser.fromGraphQl(Map<String, dynamic>.from(user));
  }

  Future<AniListMediaInfo?> fetchMedia({
    int? id,
    int? malId,
    String? search,
    String? token,
    bool includeRichDetails = false,
    bool includeRecommendations = false,
  }) async {
    final hasToken = (token?.trim().isNotEmpty ?? false);
    final vars = <String, dynamic>{};
    if (id != null && id > 0) {
      vars['id'] = id;
    } else if (malId != null && malId > 0) {
      vars['idMal'] = malId;
    } else if (search != null && search.trim().isNotEmpty) {
      vars['search'] = search.trim();
    } else {
      return null;
    }

    final authFields = hasToken
        ? '''
    isFavourite
    mediaListEntry {
      id
      mediaId
      status
      progress
      score
      repeat
      private
      notes
      updatedAt
    }
'''
        : '';

    final recFields = (includeRichDetails || includeRecommendations)
        ? '''
    recommendations(sort: RATING_DESC, page: 1, perPage: 12) {
      nodes {
        mediaRecommendation {
          id
          format
          averageScore
          title { english romaji native }
          coverImage { large medium }
        }
      }
    }
'''
        : '';

    final richFields = includeRichDetails
        ? '''
    description(asHtml: false)
    characters(sort: [ROLE, RELEVANCE], page: 1, perPage: 10) {
      edges {
        role
        node { name { full } image { large medium } }
        voiceActors(language: JAPANESE, sort: RELEVANCE) { name { full } }
      }
    }
    relations {
      edges {
        relationType
        node {
          id
          type
          format
          averageScore
          title { english romaji native }
          coverImage { large medium }
        }
      }
    }
'''
        : '';

    final q = '''
query (\$id: Int, \$idMal: Int, \$search: String) {
  Media(id: \$id, idMal: \$idMal, search: \$search, type: ANIME) {
    id
    idMal
    siteUrl
    title { romaji english native }
    coverImage { large medium }
    bannerImage
    format
    status
    season
    seasonYear
    episodes
    duration
    averageScore
    meanScore
    popularity
    favourites
    source
    genres
    studios(isMain: true) { nodes { name } }
    tags { name isMediaSpoiler }
    nextAiringEpisode { episode airingAt }
    trailer { id site }
$recFields
$richFields
$authFields
  }
}
''';
    final data = await _query(q, variables: vars, token: token);
    final media = data['Media'];
    if (media is! Map) return null;
    return AniListMediaInfo.fromGraphQl(Map<String, dynamic>.from(media));
  }

  /// Native AniList catalog browse/search (`TRENDING_DESC`, `POPULARITY_DESC`,
  /// `SCORE_DESC`, or free-text `search`).
  Future<List<AniListMediaInfo>> browseAnime({
    String sort = 'TRENDING_DESC',
    String? search,
    String? season,
    int? seasonYear,
    int page = 1,
    int perPage = 24,
    String? token,
  }) async {
    const q = r'''
query ($page: Int, $perPage: Int, $sort: [MediaSort], $search: String, $season: MediaSeason, $seasonYear: Int) {
  Page(page: $page, perPage: $perPage) {
    media(
      type: ANIME
      sort: $sort
      search: $search
      season: $season
      seasonYear: $seasonYear
      isAdult: false
    ) {
      id
      idMal
      siteUrl
      title { romaji english native }
      coverImage { large medium }
      bannerImage
      format
      status
      season
      seasonYear
      episodes
      duration
      averageScore
      popularity
      favourites
      genres
      studios(isMain: true) { nodes { name } }
    }
  }
}
''';
    final cleanSearch = search?.trim() ?? '';
    final vars = <String, dynamic>{
      'page': page,
      'perPage': perPage,
      'sort': cleanSearch.isNotEmpty ? ['SEARCH_MATCH', 'POPULARITY_DESC'] : [sort],
      if (cleanSearch.isNotEmpty) 'search': cleanSearch,
      'season': ?season,
      'seasonYear': ?seasonYear,
    };
    final data = await _query(q, variables: vars, token: token);
    final pageMap = data['Page'];
    if (pageMap is! Map || pageMap['media'] is! List) return const [];
    return (pageMap['media'] as List)
        .whereType<Map>()
        .map((m) => AniListMediaInfo.fromGraphQl(Map<String, dynamic>.from(m)))
        .toList();
  }

  Future<({bool isLiked, int likeCount})> toggleActivityLike({
    required String token,
    required int activityId,
  }) async {
    const m = r'''
mutation ($id: Int) {
  ToggleLikeV2(id: $id, type: ACTIVITY) {
    ... on ListActivity { isLiked likeCount }
    ... on TextActivity { isLiked likeCount }
  }
}
''';
    final data = await _query(m, variables: {'id': activityId}, token: token);
    final res = data['ToggleLikeV2'];
    if (res is Map) {
      return (
        isLiked: res['isLiked'] == true,
        likeCount: (res['likeCount'] as int?) ?? 0,
      );
    }
    return (isLiked: false, likeCount: 0);
  }

  Future<AniListMediaListEntry> saveMediaListEntry({
    required String token,
    required int mediaId,
    AniListMediaStatus? status,
    int? progress,
    double? score,
    bool? isPrivate,
    String? notes,
  }) async {
    const m = r'''
mutation ($mediaId: Int, $status: MediaListStatus, $progress: Int, $score: Float, $private: Boolean, $notes: String) {
  SaveMediaListEntry(
    mediaId: $mediaId
    status: $status
    progress: $progress
    score: $score
    private: $private
    notes: $notes
  ) {
    id
    mediaId
    status
    progress
    score
    repeat
    private
    notes
    updatedAt
  }
}
''';
    final vars = <String, dynamic>{
      'mediaId': mediaId,
      'status': ?status?.apiValue,
      'progress': ?progress,
      'score': ?score,
      'private': ?isPrivate,
      'notes': ?notes,
    };
    final data = await _query(m, variables: vars, token: token);
    final saved = data['SaveMediaListEntry'];
    if (saved is! Map) {
      throw StateError('AniList 同步失败');
    }
    return AniListMediaListEntry.fromGraphQl(Map<String, dynamic>.from(saved));
  }

  Future<bool> toggleFavourite({
    required String token,
    required int animeId,
  }) async {
    const m = r'''
mutation ($animeId: Int) {
  ToggleFavourite(animeId: $animeId) {
    anime(page: 1, perPage: 50) {
      nodes { id }
    }
  }
}
''';
    final data = await _query(
      m,
      variables: {'animeId': animeId},
      token: token,
    );
    final fav = data['ToggleFavourite'];
    if (fav is Map && fav['anime'] is Map) {
      final nodes = (fav['anime'] as Map)['nodes'];
      if (nodes is List) {
        return nodes.any((n) => n is Map && n['id'] == animeId);
      }
    }
    return false;
  }

  Future<AniListActivityItem> postTextActivity({
    required String token,
    required String text,
  }) async {
    const m = r'''
mutation ($text: String!) {
  SaveTextActivity(text: $text) {
    id
    text
    siteUrl
    createdAt
  }
}
''';
    final data = await _query(
      m,
      variables: {'text': text.trim()},
      token: token,
    );
    final act = data['SaveTextActivity'];
    if (act is! Map) {
      throw StateError('发布 AniList 动态失败');
    }
    return AniListActivityItem(
      id: (act['id'] as int?) ?? 0,
      kind: 'text',
      summary: (act['text'] ?? text).toString(),
      siteUrl: (act['siteUrl'] ?? '').toString(),
      createdAt: (act['createdAt'] as int?) ?? 0,
    );
  }

  Future<List<AniListListItem>> fetchUserAnimeList({
    required int userId,
    String? token,
    AniListMediaStatus? status,
  }) async {
    const q = r'''
query ($userId: Int, $status: MediaListStatus) {
  MediaListCollection(userId: $userId, type: ANIME, status: $status, sort: UPDATED_TIME_DESC) {
    lists {
      entries {
        id
        mediaId
        status
        progress
        score
        updatedAt
        media {
          episodes
          siteUrl
          title { english romaji native }
          coverImage { large medium }
        }
      }
    }
  }
}
''';
    final data = await _query(
      q,
      variables: {
        'userId': userId,
        if (status != null) 'status': status.apiValue,
      },
      token: token,
    );
    final collection = data['MediaListCollection'];
    if (collection is! Map) return const [];
    final lists = collection['lists'];
    if (lists is! List) return const [];

    final out = <AniListListItem>[];
    final seen = <int>{};
    for (final list in lists) {
      if (list is! Map || list['entries'] is! List) continue;
      for (final raw in list['entries'] as List) {
        if (raw is! Map) continue;
        final mediaId = (raw['mediaId'] as int?) ?? 0;
        if (mediaId <= 0 || !seen.add(mediaId)) continue;
        final media = raw['media'] is Map ? raw['media'] as Map : const {};
        final titleMap =
            media['title'] is Map ? media['title'] as Map : const {};
        final coverMap = media['coverImage'] is Map
            ? media['coverImage'] as Map
            : const {};
        final title = (titleMap['english'] ??
                titleMap['romaji'] ??
                titleMap['native'] ??
                'Anime #$mediaId')
            .toString();
        out.add(
          AniListListItem(
            entryId: (raw['id'] as int?) ?? 0,
            mediaId: mediaId,
            status: AniListMediaStatus.fromApi(raw['status']?.toString()) ??
                AniListMediaStatus.current,
            progress: (raw['progress'] as int?) ?? 0,
            score: (raw['score'] is num) ? (raw['score'] as num).toDouble() : 0,
            title: title,
            coverUrl: (coverMap['large'] ?? coverMap['medium'] ?? '').toString(),
            totalEpisodes: media['episodes'] is int ? media['episodes'] as int : null,
            siteUrl: (media['siteUrl'] ?? 'https://anilist.co/anime/$mediaId')
                .toString(),
            updatedAt: (raw['updatedAt'] as int?) ?? 0,
          ),
        );
      }
    }
    out.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return out;
  }

  Future<List<AniListActivityItem>> fetchUserActivities({
    int? userId,
    String? token,
    int perPage = 16,
  }) async {
    const q = r'''
query ($userId: Int, $perPage: Int) {
  Page(page: 1, perPage: $perPage) {
    activities(userId: $userId, type_in: [ANIME_LIST, TEXT], sort: ID_DESC) {
      __typename
      ... on ListActivity {
        id
        status
        progress
        likeCount
        isLiked
        siteUrl
        createdAt
        user { name avatar { medium } }
        media {
          id
          title { english romaji native }
          coverImage { medium large }
        }
      }
      ... on TextActivity {
        id
        text
        likeCount
        isLiked
        siteUrl
        createdAt
        user { name avatar { medium } }
      }
    }
  }
}
''';
    final data = await _query(
      q,
      variables: {'userId': ?userId, 'perPage': perPage},
      token: token,
    );
    final page = data['Page'];
    if (page is! Map || page['activities'] is! List) return const [];

    final out = <AniListActivityItem>[];
    for (final raw in page['activities'] as List) {
      if (raw is! Map) continue;
      final typeName = (raw['__typename'] ?? '').toString();
      final userMap = raw['user'] is Map ? raw['user'] as Map : const {};
      final userAvatar = userMap['avatar'] is Map
          ? ((userMap['avatar'] as Map)['medium'] ?? '').toString()
          : '';
      final userName = (userMap['name'] ?? '').toString();

      if (typeName == 'ListActivity') {
        final media = raw['media'] is Map ? raw['media'] as Map : const {};
        final titleMap =
            media['title'] is Map ? media['title'] as Map : const {};
        final coverMap = media['coverImage'] is Map
            ? media['coverImage'] as Map
            : const {};
        final title = (titleMap['english'] ??
                titleMap['romaji'] ??
                titleMap['native'] ??
                '')
            .toString();
        final status = (raw['status'] ?? '').toString();
        final progress = (raw['progress'] ?? '').toString();
        final summary = progress.isNotEmpty ? '$status $progress' : status;
        out.add(
          AniListActivityItem(
            id: (raw['id'] as int?) ?? 0,
            kind: 'list',
            summary: summary.trim(),
            mediaId: media['id'] is int ? media['id'] as int : null,
            mediaTitle: title,
            mediaCoverUrl:
                (coverMap['medium'] ?? coverMap['large'] ?? '').toString(),
            userName: userName,
            userAvatarUrl: userAvatar,
            likeCount: (raw['likeCount'] as int?) ?? 0,
            isLiked: raw['isLiked'] == true,
            siteUrl: (raw['siteUrl'] ?? '').toString(),
            createdAt: (raw['createdAt'] as int?) ?? 0,
          ),
        );
      } else if (typeName == 'TextActivity') {
        out.add(
          AniListActivityItem(
            id: (raw['id'] as int?) ?? 0,
            kind: 'text',
            summary: (raw['text'] ?? '').toString().trim(),
            userName: userName,
            userAvatarUrl: userAvatar,
            likeCount: (raw['likeCount'] as int?) ?? 0,
            isLiked: raw['isLiked'] == true,
            siteUrl: (raw['siteUrl'] ?? '').toString(),
            createdAt: (raw['createdAt'] as int?) ?? 0,
          ),
        );
      }
    }
    return out;
  }
}
