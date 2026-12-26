import 'dart:convert';

import 'package:dio/dio.dart';

import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/l10n/localized_error.dart';

part 'anilist_catalog_api.dart';
part 'anilist_community_api.dart';

const _personFields = 'id name { full native } image { large medium }';
const _userFields = 'id name avatar { large medium }';
const _cardFields = '''
  id type format isAdult averageScore seasonYear startDate { year }
  title { english romaji native } coverImage { large medium }
''';
const _entryFields = '''
  id mediaId status progress score(format: POINT_10_DECIMAL)
  repeat private notes updatedAt
''';
const _accountFields =
    '''
  $_userFields siteUrl bannerImage
  statistics { anime { count episodesWatched minutesWatched meanScore } }
''';

AniListJson _node(Object? value, [(String, String)? message]) {
  if (value is! Map) {
    final (zh, en) =
        message ?? ('未找到这条 AniList 记录', 'AniList could not find this item');
    throw LocalizedStateError(zh, en);
  }
  return Map<String, dynamic>.from(value);
}

bool _publicMedia(AniListJson map) =>
    map['isAdult'] != true && map['id'] is int && (map['id'] as int) > 0;

class AniListAuthorizationError extends LocalizedStateError {
  AniListAuthorizationError({bool viewer = false})
    : super(
        viewer ? 'AniList 授权已失效，请重新连接账号' : '当前账号没有访问权限或授权已过期',
        viewer
            ? 'Your authorization expired. Reconnect to AniList.'
            : 'This account lacks access or its authorization has expired.',
      );
}

class _AniListNotFound extends LocalizedStateError {
  _AniListNotFound()
    : super(
        '未找到这条 AniList 记录，可能已移除或设为私密',
        'This AniList item may be private or no longer available.',
      );
}

abstract class _AniListTransport {
  _AniListTransport(Dio? dio)
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 12),
              receiveTimeout: const Duration(seconds: 18),
            ),
          );

  final Dio _dio;
  void Function(String credential)? onUnauthorized;
  DateTime? _retryAt;
  final _pending = <(String, String, String), Future<AniListJson>>{};

  Future<AniListJson> _query(
    String query, {
    AniListJson? variables,
    String? token,
    bool readOnly = true,
  }) async {
    final remaining = _retryAt?.difference(DateTime.now()).inSeconds;
    if (remaining != null && remaining >= 0) {
      throw LocalizedStateError(
        'AniList 请求较多，请在 ${remaining + 1} 秒后重试',
        'AniList is busy. Try again in ${remaining + 1}s.',
      );
    }
    final auth = token?.trim() ?? '';
    final mutation = query.trimLeft().startsWith('mutation');
    if (auth.isEmpty && mutation) {
      throw LocalizedStateError(
        '请先授权 AniList',
        'Connect your AniList account first',
      );
    }

    // Stacked routes often request the same record at the same time. Coalesce
    // only in-flight reads with identical credentials. Even a query may be a
    // write, e.g. resetting the notification counter.
    if (mutation || !readOnly) {
      final result = await _send(query, variables, auth);
      // A subsequent refresh must not join a read issued before this write.
      _pending.removeWhere((key, _) => key.$2 == auth);
      return result;
    }
    final key = (query, auth, jsonEncode(variables));
    final pending = _pending[key];
    if (pending != null) return pending;
    final request = _send(query, variables, auth);
    _pending[key] = request;
    try {
      return await request;
    } finally {
      if (identical(_pending[key], request)) _pending.remove(key);
    }
  }

  Future<AniListJson> _send(
    String query,
    AniListJson? variables,
    String auth,
  ) async {
    final Response<dynamic> response;
    try {
      response = await _dio.post<dynamic>(
        AniListClient.endpoint,
        data: {'query': query, 'variables': ?variables},
        options: Options(
          headers: {
            'Content-Type': 'application/json',
            'Accept': 'application/json',
            if (auth.isNotEmpty) 'Authorization': 'Bearer $auth',
          },
          validateStatus: (code) => code != null && code < 500,
        ),
      );
    } on DioException catch (e) {
      if (e.response?.statusCode != null) {
        throw LocalizedStateError(
          'AniList 暂时无法访问（${e.response!.statusCode}），请稍后重试',
          'AniList is unavailable (${e.response!.statusCode}). Try again later.',
        );
      }
      throw LocalizedStateError(
        '无法连接 AniList，请检查网络后重试',
        'Could not reach AniList. Check your connection and try again.',
      );
    }
    final status = response.statusCode;
    if (status == 429) {
      final seconds =
          int.tryParse(response.headers.value('retry-after') ?? '') ?? 60;
      _retryAt = DateTime.now().add(Duration(seconds: seconds));
      throw LocalizedStateError(
        'AniList 请求较多，请在 $seconds 秒后重试',
        'AniList is busy. Try again in ${seconds}s.',
      );
    }
    if (status == 401) {
      if (auth.isNotEmpty) onUnauthorized?.call(auth);
      throw AniListAuthorizationError();
    }
    if (status == 404) throw _AniListNotFound();
    final body = _node(response.data, (
      'AniList 返回了无法识别的内容（$status）',
      'Unexpected response from AniList ($status)',
    ));
    final errors = body['errors'];
    if (errors is List && errors.isNotEmpty) {
      final first = errors.first;
      final message = first is Map ? first['message'] : first;
      throw LocalizedStateError(
        'AniList · ${message ?? '请求失败，请重试'}',
        'AniList · ${message ?? 'Request failed. Try again.'}',
      );
    }
    return _node(body['data'], ('AniList 暂无数据', 'AniList returned no data'));
  }
}

/// AniList GraphQL v2. All writes require an explicitly supplied OAuth token.
class AniListClient extends _AniListTransport
    with _CatalogQueries, _CommunityQueries {
  AniListClient({Dio? dio}) : super(dio);

  static const endpoint = 'https://graphql.anilist.co';
  static const developerSettingsUrl = 'https://anilist.co/settings/developer';
  static const pinRedirectUrl = 'https://anilist.co/api/v2/oauth/pin';

  /// Paste a token or the official implicit-grant redirect. Never follow a
  /// pasted URL, or include the sensitive input in an exception.
  static String tokenFromInput(String raw) {
    var value = raw.trim();
    if (value.isEmpty) {
      throw LocalizedArgumentError(
        'Access Token 不能为空',
        'Enter an access token',
      );
    }
    LocalizedArgumentError invalid() => LocalizedArgumentError(
      '请粘贴完整的 Access Token 或 AniList 授权返回地址',
      'Paste the complete access token or the AniList authorization redirect URL',
    );
    if (value.length > 16384) throw invalid();
    if (value.contains('://')) {
      final uri = Uri.tryParse(value);
      final pin = Uri.parse(pinRedirectUrl);
      if (uri == null ||
          uri.scheme != pin.scheme ||
          uri.host != pin.host ||
          uri.path != pin.path ||
          uri.userInfo.isNotEmpty ||
          uri.hasPort ||
          uri.hasQuery) {
        throw invalid();
      }
      try {
        value = Uri.splitQueryString(uri.fragment)['access_token'] ?? '';
      } on FormatException {
        throw invalid();
      }
    } else {
      value = value.replaceFirst(
        RegExp(r'^Bearer\s+', caseSensitive: false),
        '',
      );
    }
    if (!isAniListAccessToken(value)) {
      throw invalid();
    }
    return value;
  }

  static String buildAuthorizeUrl(String clientId) {
    final clean = Uri.encodeQueryComponent(clientId.trim());
    return 'https://anilist.co/api/v2/oauth/authorize?client_id=$clean&response_type=token';
  }

  Future<AniListUser> fetchViewer(String token) async {
    try {
      final data = await _query(
        'query { Viewer { $_accountFields unreadNotificationCount } }',
        token: token,
      );
      return AniListUser.fromGraphQl(
        _node(data['Viewer'], (
          '无法读取账号，请检查 Token',
          'Could not load the account. Check your token.',
        )),
      );
    } on AniListAuthorizationError {
      throw AniListAuthorizationError(viewer: true);
    }
  }

  Future<AniListUser> fetchPublicUser(String username) async {
    final data = await _query(
      'query (\$name: String!) { User(name: \$name) { $_accountFields } }',
      variables: {'name': username.trim()},
    );
    return AniListUser.fromGraphQl(
      _node(data['User'], ('未找到该 AniList 用户', 'AniList user not found')),
    );
  }

  Future<AniListMediaListEntry> saveMediaListEntry({
    required String token,
    required int mediaId,
    AniListMediaStatus? status,
    int? progress,
    double? score,
    bool? isPrivate,
    String? notes,
    int? repeat,
  }) async {
    // scoreRaw is always 0–100, independent of the user's display scale.
    const query =
        '''
      mutation (\$id: Int!, \$status: MediaListStatus, \$progress: Int, \$score: Int, \$private: Boolean, \$notes: String, \$repeat: Int) {
        SaveMediaListEntry(mediaId: \$id, status: \$status, progress: \$progress,
          scoreRaw: \$score, private: \$private, notes: \$notes, repeat: \$repeat) { $_entryFields }
      }
    ''';
    final data = await _query(
      query,
      token: token,
      variables: {
        'id': mediaId,
        'status': ?status?.apiValue,
        'progress': ?progress,
        if (score != null) 'score': (score * 10).round().clamp(0, 100),
        'private': ?isPrivate,
        'notes': ?notes,
        'repeat': ?repeat,
      },
    );
    return AniListMediaListEntry.fromGraphQl(
      _node(data['SaveMediaListEntry'], (
        'AniList 同步失败',
        'Could not sync with AniList',
      )),
    );
  }

  Future<void> deleteMediaListEntry({
    required String token,
    required int entryId,
  }) async {
    final data = await _query(
      r'mutation ($id:Int!) { DeleteMediaListEntry(id:$id) { deleted } }',
      token: token,
      variables: {'id': entryId},
    );
    if (_node(data['DeleteMediaListEntry'])['deleted'] != true) {
      throw LocalizedStateError('未能从列表移除', 'Could not remove this entry');
    }
  }

  Future<void> toggleFavourite({
    required String token,
    required AniListKind kind,
    required int id,
  }) async {
    if (kind == AniListKind.user || id <= 0) {
      throw LocalizedArgumentError(
        '无效的喜欢对象',
        'This item cannot be added to favorites',
      );
    }
    // The returned connection is paginated. Membership in page one is not
    // authoritative for users with a large collection.
    final data = await _query(
      'mutation (\$id:Int!) { ToggleFavourite(${kind.mutationKey}: \$id) { __typename } }',
      token: token,
      variables: {'id': id},
    );
    _node(data['ToggleFavourite'], ('未能更新喜欢状态', 'Could not update favorites'));
  }

  Future<AniListPage<AniListRef>> fetchFavourites({
    required int userId,
    required AniListKind kind,
    int page = 1,
    String? token,
  }) async {
    final fields = switch (kind) {
      AniListKind.anime || AniListKind.manga => _cardFields,
      AniListKind.character || AniListKind.staff => _personFields,
      AniListKind.studio => 'id name',
      AniListKind.user => throw LocalizedArgumentError(
        '用户请使用关注列表',
        'Open Following to see users',
      ),
    };
    final query =
        '''
      query (\$user:Int!,\$page:Int!) {
        User(id:\$user) { favourites {
          items: ${kind.collection}(page:\$page,perPage:24) {
            pageInfo { hasNextPage }
            nodes { $fields favourites }
          }
        } }
      }
    ''';
    final data = await _query(
      query,
      token: token,
      variables: {'user': userId, 'page': page},
    );
    final fav = _node(_node(data['User'])['favourites'], (
      '无法读取喜欢列表',
      'Could not load favorites',
    ));
    return AniListPage.parse(
      fav['items'],
      'nodes',
      (row) => AniListRef.fromGraphQl(kind, row),
      where: _publicMedia,
    );
  }

  Future<List<AniListListItem>> fetchUserAnimeList({
    required int userId,
    String? token,
    AniListMediaStatus? status,
    AniListKind kind = AniListKind.anime,
  }) async {
    if (!kind.isMedia) {
      throw LocalizedArgumentError(
        '列表仅支持动画和漫画',
        'Lists support anime and manga only',
      );
    }
    const query = r'''
      query ($user:Int!, $status:MediaListStatus, $type:MediaType!, $chunk:Int!) {
        MediaListCollection(userId:$user,type:$type,status:$status,chunk:$chunk,
          perChunk:1000,sort:[UPDATED_TIME_DESC, MEDIA_ID]) {
          hasNextChunk
          lists { status entries {
            id mediaId status progress score(format:POINT_10_DECIMAL) private updatedAt
            media { episodes chapters siteUrl isAdult title { english romaji native } coverImage { large medium } }
          } }
        }
      }
    ''';
    Iterable<AniListJson> entries(Object? lists) sync* {
      if (lists is! List) return;
      for (final group in lists.whereType<Map>()) {
        final rows = group['entries'];
        if (rows is! List) continue;
        for (final row in rows.whereType<Map>()) {
          final entry = _node(row);
          entry['status'] ??= group['status'] ?? status?.apiValue;
          yield entry;
        }
      }
    }

    // Custom lists may overlap status groups or contain the only copy of an
    // entry. Merge all chunks before sorting, even if a chunk was filtered out.
    final byMedia = <int, AniListListItem>{};
    final seenChunks = <String>{};
    for (var chunk = 1; ; chunk++) {
      final data = await _query(
        query,
        token: token,
        variables: {
          'user': userId,
          'status': ?status?.apiValue,
          'type': kind.type,
          'chunk': chunk,
        },
      );
      final collection = _node(data['MediaListCollection'], (
        '无法访问这个列表',
        'This list is unavailable',
      ));
      final more = collection['hasNextChunk'] == true;
      final ids = StringBuffer();
      for (final entry in entries(collection['lists'])) {
        if (more) ids.write("${entry['id']}:${entry['updatedAt']},");
        final media = entry['media'];
        if (media is! Map || media['isAdult'] == true) continue;
        final record = AniListMediaListEntry.fromGraphQl(entry);
        final id = record.mediaId;
        if (id <= 0 ||
            record.id <= 0 ||
            (status != null && status != record.status) ||
            (byMedia[id]?.updatedAt ?? -1) >= record.updatedAt) {
          continue;
        }
        final ref = AniListRef.fromGraphQl(kind, _node(media)..['id'] = id);
        final total =
            media[kind == AniListKind.manga ? 'chapters' : 'episodes'];
        byMedia[id] = AniListListItem(
          entryId: record.id,
          mediaId: id,
          kind: kind,
          isPrivate: record.isPrivate,
          status: record.status,
          progress: record.progress,
          score: record.score,
          title: ref.name,
          coverUrl: ref.imageUrl,
          totalEpisodes: total is int && total > 0 ? total : null,
          siteUrl: media['siteUrl'] as String? ?? ref.siteUrl,
          updatedAt: record.updatedAt,
        );
      }
      if (!more) break;
      if (!seenChunks.add(ids.toString())) {
        throw LocalizedStateError(
          'AniList 返回了重复的列表页，请稍后重试',
          'AniList returned the same page twice. Try again later.',
        );
      }
    }
    final items = byMedia.values.toList();
    items.sort(
      (a, b) => a.updatedAt == b.updatedAt
          ? a.mediaId.compareTo(b.mediaId)
          : b.updatedAt.compareTo(a.updatedAt),
    );
    return items;
  }
}
