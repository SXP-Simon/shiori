import 'dart:convert';

import 'package:dio/dio.dart';

import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/l10n/localized_error.dart';

part 'anilist_airing_api.dart';
part 'anilist_catalog_api.dart';
part 'anilist_community_api.dart';
part 'anilist_favourite_order_api.dart';
part 'anilist_preferences_api.dart';
part 'anilist_user_stats_api.dart';

const _personFields =
    'id name { userPreferred full native } image { large medium }';
const _userFields = 'id name avatar { large medium }';
const _cardFields = '''
  id type format isAdult averageScore seasonYear startDate { year }
  title { userPreferred english romaji native } coverImage { large medium }
''';
const _entryFields = '''
  id mediaId status progress score(format: POINT_10_DECIMAL)
  viewerScore:score repeat private notes updatedAt progressVolumes priority
  startedAt { year month day } completedAt { year month day }
  hiddenFromStatusLists customLists(asArray:false) advancedScores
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

  final _writes = <Object>{};

  /// Guard the entire read-check-write sequence, across overlapping routes.
  /// Replaying a queued write could silently undo a newer decision.
  Future<T> _guardWrite<T>(Object key, Future<T> Function() action) async {
    if (!_writes.add(key)) {
      throw LocalizedStateError(
        '正在保存另一项修改，请稍后再试',
        'Another change is being saved. Please try again shortly.',
      );
    }
    try {
      return await action();
    } finally {
      _writes.remove(key);
    }
  }

  Future<AniListJson> _query(
    String query, {
    AniListJson? variables,
    String? token,
    bool readOnly = true,
    bool fresh = false,
  }) async {
    _checkAllowance();
    final auth = token?.trim() ?? '';
    // AniList chooses its own fallback for anonymous requests. Keep Shiori's
    // existing title order for guests. Signed viewers get their AniList names.
    if (auth.isEmpty) query = query.replaceAll(' userPreferred ', ' ');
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
      try {
        return await _send(query, variables, auth);
      } finally {
        // Even when a response was lost, the server may have applied the
        // write. A refresh must not join a read from before the write.
        _pending.removeWhere((key, _) => key.$2 == auth);
      }
    }
    // A write preflight must observe the state *after* the user chose to
    // save. An older read already in flight may have taken a stale snapshot.
    if (fresh) return _send(query, variables, auth);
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

  void _checkAllowance() {
    final wait = _retryAt?.difference(DateTime.now());
    if (wait == null || wait <= Duration.zero) return;
    final seconds = (wait.inMicroseconds / Duration.microsecondsPerSecond)
        .ceil();
    throw LocalizedStateError(
      'AniList 请求较多，请在 $seconds 秒后重试',
      'AniList is busy. Try again in ${seconds}s.',
    );
  }

  /// Respect the longest known cooldown, even for out-of-order responses.
  /// The final successful read is still useful. Never replay writes on a timer.
  void _readAllowance(Headers headers, {required bool limited}) {
    int? number(String key) => int.tryParse(headers[key]?.firstOrNull ?? '');
    if (!limited && number('x-ratelimit-remaining') != 0) return;
    final now = DateTime.now();
    final reset = number('x-ratelimit-reset');
    final delay = limited ? number('retry-after') : null;
    // Ignore stale or malformed timestamps, e.g. milliseconds sent as seconds.
    final nowSeconds = now.millisecondsSinceEpoch ~/ 1000;
    const day = Duration.secondsPerDay;
    DateTime? until;
    if (delay != null && delay > 0 && delay <= day) {
      until = now.add(Duration(seconds: delay));
    }
    if (reset != null && reset > nowSeconds && reset <= nowSeconds + day) {
      final end = DateTime.fromMillisecondsSinceEpoch(reset * 1000);
      if (until == null || end.isAfter(until)) until = end;
    }
    if (until == null && !limited) return;
    until ??= now.add(const Duration(minutes: 1));
    if (_retryAt == null || until.isAfter(_retryAt!)) _retryAt = until;
    if (limited) _checkAllowance();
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
          // Never follow a redirect carrying a viewer token or a private draft.
          followRedirects: false,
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
    final responseData = response.data;
    final issues = responseData is Map ? responseData['errors'] : null;
    final limited =
        status == 429 ||
        issues is List &&
            issues.any((error) => error is Map && error['status'] == 429);
    _readAllowance(response.headers, limited: limited);
    if (status != null && status >= 300 && status < 400) {
      throw LocalizedStateError(
        'AniList 返回了意外的跳转，请检查网络连接',
        'Unexpected redirect from AniList. Check your connection.',
      );
    }
    if (status == 403) {
      throw LocalizedStateError(
        '无法访问这项内容，请检查账号权限和网络连接',
        'Access denied. Check your account permissions and network connection.',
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
    with
        _AiringQueries,
        _CatalogQueries,
        _CommunityQueries,
        _FavouriteOrderQueries,
        _PreferenceQueries,
        _UserStatsQueries {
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
        'query { Viewer { $_accountFields unreadNotificationCount mediaListOptions { scoreFormat } } }',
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

  /// Fetch a single up-to-date entry before opening the inline list editor.
  /// The collection deliberately omits notes, dates and scoring breakdowns.
  Future<AniListMediaInfo> fetchEntryMedia({
    required String token,
    required AniListListItem item,
  }) async {
    if (token.trim().isEmpty) throw AniListAuthorizationError();
    const query =
        '''
      query (\$id:Int!) {
        Media(id:\$id) {
          $_cardFields siteUrl episodes chapters volumes
          isFavourite isFavouriteBlocked mediaListEntry { $_entryFields }
        }
      }
    ''';
    final data = await _query(
      query,
      variables: {'id': item.mediaId},
      token: token,
      fresh: true,
    );
    final media = AniListMediaInfo.fromGraphQl(_node(data['Media']));
    if (media.isAdult ||
        media.id != item.mediaId ||
        media.kind != item.kind ||
        media.mediaListEntry?.id != item.entryId ||
        media.mediaListEntry?.mediaId != item.mediaId) {
      throw LocalizedStateError(
        '记录已变更，请刷新列表',
        'This entry changed. Refresh the list.',
      );
    }
    return media;
  }

  /// Only request the fields needed for progress. An omitted or malformed
  /// entry is not proof that we can create a new public record.
  Future<AniListMediaInfo> fetchProgressTarget({
    required String token,
    required int mediaId,
  }) async {
    if (token.trim().isEmpty) throw AniListAuthorizationError();
    final data = await _query(
      '''
      query ProgressTarget(\$id:Int!) {
        Media(id:\$id) {
          id type isAdult episodes chapters volumes
          mediaListEntry { $_entryFields }
        }
      }
      ''',
      token: token,
      variables: {'id': mediaId},
      fresh: true,
    );
    final row = _node(data['Media']);
    final entry = row['mediaListEntry'];
    if (row['id'] != mediaId ||
        row['isAdult'] == true ||
        !row.containsKey('mediaListEntry') ||
        entry != null &&
            (entry is! Map ||
                entry['id'] is! int ||
                (entry['id'] as int) <= 0 ||
                entry['mediaId'] != mediaId ||
                entry['progress'] is! int ||
                (entry['progressVolumes'] != null &&
                    (entry['progressVolumes'] is! int ||
                        (entry['progressVolumes'] as int) < 0)) ||
                entry['private'] is! bool ||
                AniListMediaStatus.fromApi(entry['status']?.toString()) ==
                    null)) {
      throw LocalizedStateError(
        '无法核对线上进度，请刷新列表',
        'Could not verify the online entry. Refresh your list.',
      );
    }
    return AniListMediaInfo.fromGraphQl(row);
  }

  /// The viewer settings define both the native score scale and the order of
  /// the advanced scores. On save, verify the latest entry in the same request.
  Future<({List<String> lists, List<String> dimensions})> fetchEntryOptions({
    required String token,
    required int userId,
    required AniListKind kind,
    AniListMediaListEntry? verify,
    AniListMediaListEntry? draft,
    String? scoreFormat,
    bool loadSettings = true,
    bool checkAdvanced = false,
  }) async {
    if (userId <= 0 || token.trim().isEmpty || !kind.isMedia) {
      throw AniListAuthorizationError();
    }
    final field = kind == AniListKind.anime ? 'animeList' : 'mangaList';
    final settingsField = loadSettings
        ? '$field { customLists advancedScoring advancedScoringEnabled }'
        : '';
    final viewerFields = loadSettings || scoreFormat != null
        ? 'mediaListOptions { scoreFormat $settingsField }'
        : '';
    final checkingNew = draft != null && verify == null;
    final data = await _query(
      '''
        query ${verify != null
          ? r'CheckSavedEntry($entry:Int!)'
          : checkingNew
          ? r'CheckNewEntry($media:Int!)'
          : ''} {
          Viewer { id $viewerFields }
          ${verify != null
          ? 'MediaList(id:\$entry) { userId $_entryFields }'
          : checkingNew
          ? r'Media(id:$media) { id mediaListEntry { id } }'
          : ''}
        }
      ''',
      token: token,
      fresh: verify != null || checkingNew,
      variables: verify != null
          ? {'entry': verify.id}
          : checkingNew
          ? {'media': draft.mediaId}
          : null,
    );
    final viewer = _node(data['Viewer']);
    if (viewer['id'] != userId) throw AniListAuthorizationError();
    final options = viewerFields.isEmpty
        ? const <String, dynamic>{}
        : _node(viewer['mediaListOptions']);
    if (scoreFormat != null && options['scoreFormat'] != scoreFormat) {
      throw LocalizedStateError(
        '评分制已变更，请刷新账号资料',
        'Scoring changed. Refresh your account.',
      );
    }
    if (checkingNew) {
      final media = _node(data['Media']);
      if (media['id'] != draft.mediaId ||
          !media.containsKey('mediaListEntry') ||
          media['mediaListEntry'] != null) {
        throw LocalizedStateError(
          '这部作品的列表记录已变更，请刷新后重新打开',
          'This title’s entry changed. Refresh and reopen it.',
        );
      }
    }
    if (verify != null) {
      final row = _node(data['MediaList']);
      // AniList may encode an empty JSON object as []. Never mistake an
      // unrecognized, non-empty payload for a request to replace every key.
      bool understood<T>(Object? value) =>
          value == null ||
          value is List && value.isEmpty ||
          value is Map && value.values.every((item) => item is T);
      // An empty record may explicitly contain null. Do not let the model's
      // default zero turn an omitted or malformed check into permission to edit.
      final count = row['progress'];
      final unverifiedProgress =
          draft != null &&
          draft.progress != verify.progress &&
          (count == null
              ? verify.progress != 0 || !row.containsKey('progress')
              : count is! int || count < 0);
      final volCount = row['progressVolumes'];
      final unverifiedVolumes =
          draft != null &&
          draft.progressVolumes != verify.progressVolumes &&
          (volCount == null
              ? verify.progressVolumes != 0 ||
                    !row.containsKey('progressVolumes')
              : volCount is! int || volCount < 0);

      final latest = AniListMediaListEntry.fromGraphQl(row);
      // Never submit a private draft into a record made public elsewhere.
      // Likewise, publishing an entry must not expose a newer unseen note.
      if (draft != null &&
          verify.isPrivate &&
          (row['private'] != true ||
              !draft.isPrivate && latest.notes != verify.notes)) {
        throw LocalizedStateError(
          '记录的隐私或笔记已变更，请刷新后重新确认',
          'Privacy or notes changed. Refresh and review this entry first.',
        );
      }
      if (row['userId'] != userId ||
          latest.id != verify.id ||
          latest.mediaId != verify.mediaId ||
          unverifiedProgress ||
          unverifiedVolumes ||
          draft != null && latest.conflictsWith(verify, draft) ||
          loadSettings &&
              (!row.containsKey('customLists') ||
                  !understood<bool>(row['customLists']) ||
                  latest.hiddenFromStatusLists !=
                      verify.hiddenFromStatusLists ||
                  latest.customLists.length != verify.customLists.length ||
                  !latest.customLists.containsAll(verify.customLists)) ||
          checkAdvanced &&
              (!row.containsKey('advancedScores') ||
                  !understood<num>(row['advancedScores']) ||
                  latest.advancedScores.length !=
                      verify.advancedScores.length ||
                  verify.advancedScores.entries.any(
                    (e) => latest.advancedScores[e.key] != e.value,
                  ))) {
        throw LocalizedStateError(
          '记录已变更，请刷新作品后重试',
          'This entry changed. Refresh this title and try again.',
        );
      }
    }
    if (!loadSettings) {
      return (lists: const <String>[], dimensions: const <String>[]);
    }
    final settings = _node(options[field]);
    List<String> names(Object? value) {
      if (value == null) return const [];
      if (value is List &&
          value.every((n) => n is String && n.trim().isNotEmpty) &&
          value.toSet().length == value.length) {
        return value.cast<String>();
      }
      throw LocalizedStateError(
        '无法识别列表设置，请在 AniList 确认',
        'Check your list settings on AniList',
      );
    }

    return (
      lists: names(settings['customLists']),
      dimensions: settings['advancedScoringEnabled'] == true
          ? names(settings['advancedScoring'])
          : const <String>[],
    );
  }

  Future<AniListMediaListEntry> saveMediaListEntry({
    required String token,
    required int mediaId,
    AniListMediaListEntry? original,
    AniListMediaStatus? status,
    int? progress,
    int? progressVolumes,
    double? score,
    double? viewerScore,
    bool? isPrivate,
    String? notes,
    int? repeat,
    int? priority,
    AniListDate? startedAt,
    AniListDate? completedAt,
    bool? hiddenFromStatusLists,
    List<String>? customLists,
    Map<String, double>? advancedScores,
  }) async {
    // Omitted fields must not reset edits made elsewhere. Empty lists, false,
    // zero and FuzzyDateInput with three nulls are intentional changes.
    final definitions = <String>[];
    final arguments = <String>[];
    final variables = <String, dynamic>{};
    void add(String field, String type, Object? value, {String? variable}) {
      if (value == null) return;
      final key = variable ?? field;
      definitions.add('\$$key:$type!');
      arguments.add('$field:\$$key');
      variables[key] = value;
    }

    Map<String, int?>? date(AniListDate? value) => value == null
        ? null
        : {
            'year': value.year > 0 ? value.year : null,
            'month': value.month > 0 ? value.month : null,
            'day': value.day > 0 ? value.day : null,
          };
    final entryId = original?.id;
    if (mediaId <= 0 ||
        (original != null &&
            (original.id <= 0 || original.mediaId != mediaId)) ||
        (viewerScore != null && score != null) ||
        (viewerScore != null &&
            (!viewerScore.isFinite || viewerScore < 0 || viewerScore > 100)) ||
        (priority != null && (priority < 0 || priority > 255)) ||
        (progress != null && progress < 0) ||
        (progressVolumes != null && progressVolumes < 0) ||
        (repeat != null && (repeat < 0 || repeat > 1000)) ||
        (advancedScores?.values.any((s) => !s.isFinite || s < 0 || s > 100) ??
            false)) {
      throw LocalizedArgumentError('请检查列表记录', 'Check your list entry');
    }
    if (entryId == null) {
      add('mediaId', 'Int', mediaId, variable: 'id');
    } else {
      add('id', 'Int', entryId, variable: 'entryId');
    }
    add('status', 'MediaListStatus', status?.apiValue);
    add('progress', 'Int', progress);
    add('progressVolumes', 'Int', progressVolumes);
    // Use the viewer's native scoring system when known. Older locally saved
    // profiles and non-editor callers still provide a normalized score.
    if (score != null) {
      add(
        'scoreRaw',
        'Int',
        (score * 10).round().clamp(0, 100),
        variable: 'score',
      );
    }
    add('score', 'Float', viewerScore, variable: 'viewerScore');
    add('notes', 'String', notes);
    add('repeat', 'Int', repeat);
    add('priority', 'Int', priority);
    add('startedAt', 'FuzzyDateInput', date(startedAt));
    add('completedAt', 'FuzzyDateInput', date(completedAt));
    add('hiddenFromStatusLists', 'Boolean', hiddenFromStatusLists);
    add('customLists', '[String]', customLists);
    add('advancedScores', '[Float]', advancedScores?.values.toList());
    if (original != null &&
        variables.length == 1 &&
        (isPrivate == null || original.isPrivate == isPrivate)) {
      return original;
    }
    add('private', 'Boolean', isPrivate);
    final data = await _query(
      '''
        mutation (${definitions.join(',')}) {
          SaveMediaListEntry(${arguments.join(',')}) { $_entryFields }
        }
      ''',
      token: token,
      variables: variables,
    );
    final receipt = _node(data['SaveMediaListEntry'], (
      'AniList 同步失败',
      'Could not sync with AniList',
    ));
    final saved = AniListMediaListEntry.fromGraphQl(receipt);
    if (isPrivate != null && receipt['private'] != isPrivate) {
      throw LocalizedStateError(
        '未能确认记录的可见性，请刷新列表后核对',
        'Could not confirm visibility. Refresh your list to check this entry.',
      );
    }
    // An HTTP success can still contain the old entry. Check the fields
    // we requested before closing the editor or updating the session.
    bool changedDate(AniListDate? sent, AniListDate actual) =>
        sent != null &&
        (sent.year, sent.month, sent.day) !=
            (actual.year, actual.month, actual.day);
    // A successful save replaces the cached entry even when only its notes
    // changed. Require a real count before overwriting known episode progress.
    final confirmed = receipt['progress'];
    final missingProgress =
        (progress != null || (original?.progress ?? 0) > 0) &&
        (confirmed is! int || confirmed < 0);
    final confirmedVolumes = receipt['progressVolumes'];
    final missingVolumes =
        (progressVolumes != null || (original?.progressVolumes ?? 0) > 0) &&
        (confirmedVolumes is! int || confirmedVolumes < 0);
    if (saved.mediaId != mediaId ||
        saved.id <= 0 ||
        status != null && receipt['status'] != status.apiValue ||
        missingProgress ||
        missingVolumes ||
        progress != null && confirmed != progress ||
        progressVolumes != null && confirmedVolumes != progressVolumes ||
        repeat != null && receipt['repeat'] != repeat ||
        priority != null && receipt['priority'] != priority ||
        notes != null && saved.notes != notes ||
        viewerScore != null && saved.viewerScore != viewerScore ||
        score != null && saved.score != (variables['score'] as int) / 10 ||
        changedDate(startedAt, saved.startedAt) ||
        changedDate(completedAt, saved.completedAt) ||
        hiddenFromStatusLists != null &&
            receipt['hiddenFromStatusLists'] != hiddenFromStatusLists ||
        customLists != null &&
            (!receipt.containsKey('customLists') ||
                saved.customLists.length != customLists.length ||
                !saved.customLists.containsAll(customLists)) ||
        advancedScores != null &&
            advancedScores.entries.any(
              (e) => saved.advancedScores[e.key] != e.value,
            ) ||
        (entryId != null && saved.id != entryId)) {
      throw LocalizedStateError(
        '请刷新列表并核对记录',
        'Refresh your list to check this entry.',
      );
    }
    return saved;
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

  /// Read one authenticated membership directly. The first page of favorites
  /// cannot tell us whether a title further down the list is already present.
  Future<({bool selected, int? count})> fetchFavouriteState({
    required String token,
    required AniListKind kind,
    required int id,
  }) async {
    if (token.trim().isEmpty) throw AniListAuthorizationError();
    final entity = kind.isMedia ? 'Media' : _entityName(kind);
    final type = kind.isMedia ? ',type:${kind.type}' : '';
    final media = kind.isMedia ? 'type isAdult' : '';
    final blocked = kind == AniListKind.studio ? '' : 'isFavouriteBlocked';
    final data = await _query(
      '''
      query FavouriteState(\$id:Int!) {
        target: $entity(id:\$id$type) {
          __typename id isFavourite favourites $media $blocked
        }
      }
      ''',
      token: token,
      variables: {'id': id},
      fresh: true,
    );
    final row = _node(data['target']);
    final selected = row['isFavourite'];
    if (row['__typename'] != entity ||
        row['id'] != id ||
        selected is! bool ||
        kind.isMedia && (row['type'] != kind.type || row['isAdult'] == true) ||
        kind != AniListKind.studio && row['isFavouriteBlocked'] != false) {
      throw LocalizedStateError('无法核对喜欢状态', 'Could not verify this favorite.');
    }
    final count = row['favourites'];
    return (selected: selected, count: count is int ? count : null);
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
    final receipt = data['ToggleFavourite'];
    if (receipt is! Map || receipt['__typename'] != 'Favourites') {
      throw LocalizedStateError('未能确认喜欢状态', 'Could not confirm this favorite.');
    }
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
          perChunk:500,sort:[UPDATED_TIME_DESC, MEDIA_ID]) {
          hasNextChunk
          lists { name isCustomList status entries {
            id mediaId status progress score(format:POINT_10_DECIMAL) viewerScore:score private updatedAt
            priority progressVolumes hiddenFromStatusLists
            media { episodes chapters volumes format siteUrl isAdult title { userPreferred english romaji native } coverImage { large medium } }
          } }
        }
      }
    ''';
    Iterable<(AniListJson, String?)> entries(Object? lists) sync* {
      if (lists is! List) return;
      for (final group in lists.whereType<Map>()) {
        final rows = group['entries'];
        if (rows is! List) continue;
        final name = group['isCustomList'] == true ? group['name'] : null;
        for (final row in rows.whereType<Map>()) {
          final entry = _node(row);
          entry['status'] ??= group['status'] ?? status?.apiValue;
          yield (entry, name is String && name.isNotEmpty ? name : null);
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
      for (final (entry, group) in entries(collection['lists'])) {
        if (more) ids.write("${entry['id']}:${entry['updatedAt']}:$group,");
        final media = entry['media'];
        if (media is! Map || media['isAdult'] == true) continue;
        final record = AniListMediaListEntry.fromGraphQl(entry);
        final id = record.mediaId;
        if (id <= 0 ||
            record.id <= 0 ||
            (status != null && status != record.status)) {
          continue;
        }
        // A title may belong to several custom groups. Read the group name
        // once per section instead of requesting a full customLists JSON map
        // for every copy of every row.
        final old = byMedia[id];
        final same =
            old != null &&
            old.entryId == record.id &&
            old.updatedAt == record.updatedAt;
        if (old != null && old.updatedAt >= record.updatedAt) {
          if (same && group != null) old.customLists.add(group);
          continue;
        }
        final ref = AniListRef.fromGraphQl(kind, _node(media)..['id'] = id);
        final titles = media['title'];
        final volumes = media['volumes'];
        final total =
            media[kind == AniListKind.manga ? 'chapters' : 'episodes'];
        byMedia[id] = AniListListItem(
          entryId: record.id,
          mediaId: id,
          kind: kind,
          isPrivate: record.isPrivate,
          status: record.status,
          progress: record.progress,
          progressVolumes: record.progressVolumes,
          totalVolumes: volumes is int && volumes > 0 ? volumes : null,
          priority: record.priority,
          hiddenFromStatusLists: record.hiddenFromStatusLists,
          customLists: {?group},
          score: record.score,
          viewerScore: record.viewerScore,
          title: ref.name,
          titleAliases: [
            if (titles is Map)
              for (final field in const ['english', 'romaji', 'native'])
                if (titles[field] case final String name
                    when name.isNotEmpty && name != ref.name)
                  name,
          ],
          coverUrl: ref.imageUrl,
          totalEpisodes: total is int && total > 0 ? total : null,
          format: media['format'] is String
              ? (media['format'] as String).trim()
              : '',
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
