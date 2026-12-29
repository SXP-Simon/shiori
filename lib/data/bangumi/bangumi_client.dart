import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shiori/data/bangumi/bangumi_models.dart';
import 'package:shiori/l10n/localized_error.dart';
import 'package:shiori/services/bangumi_transport.dart';
import 'package:shiori/services/bangumi_transport_error.dart';

export 'bangumi_models.dart';

part 'bangumi_public.dart';

class BangumiError extends LocalizedStateError {
  BangumiError(super.message, super.english, {this.status, this.retryAt});
  final int? status;
  final DateTime? retryAt;

  bool get temporary => status == null || status == 429 || status! >= 500;
}

// A 404 here can also mean a renamed user, merged subject or missing route.
// Only this exact server response authorizes the caller to create a collection.
class _Uncollected extends BangumiError {
  _Uncollected(this.kind) : super('尚未收藏', 'Not in collection.', status: 404);
  final String kind;
}

String? _errorReason(Object? body) {
  try {
    final data = body is String ? jsonDecode(body) : body;
    if (data is BangumiJson && data['description'] is String) {
      return data['description'] as String;
    }
  } on FormatException {
    // Preserve the status code for non-JSON errors from the network.
  }
  return null;
}

BangumiError _invalid() => BangumiError(
  'Bangumi 返回的数据不完整，请稍后重试',
  'Bangumi returned incomplete data. Try again later.',
  status: 422,
);

BangumiError _unauthorized() => BangumiError(
  'Bangumi 令牌无效或已过期，请重新连接',
  'Your Bangumi token is invalid or expired. Reconnect to continue.',
  status: 401,
);

BangumiError _throttled(DateTime until) => BangumiError(
  'Bangumi 请求频繁，请稍后重试',
  'Bangumi is limiting requests. Try again later.',
  status: 429,
  retryAt: until,
);

BangumiJson _object(Object? x) => x is BangumiJson ? x : throw _invalid();

List<BangumiJson> _array(Object? x) =>
    x is List ? x.map(_object).toList() : throw _invalid();

int _id(int i) {
  if (i <= 0) {
    throw LocalizedArgumentError('无效的 Bangumi 编号', 'Invalid Bangumi ID.');
  }
  return i;
}

String _name(String raw) {
  final name = raw.trim();
  if (name.isEmpty ||
      name == '.' ||
      name == '..' ||
      name == '-' ||
      RegExp(r'[\s/?#\\]').hasMatch(name)) {
    throw LocalizedArgumentError(
      '请输入 Bangumi 用户名，未设置时可用数字 ID',
      'Enter a Bangumi username, or an ID if no username is set.',
    );
  }
  return Uri.encodeComponent(name);
}

bool validBangumiToken(String value) =>
    value.length >= 8 &&
    value.length <= 4096 &&
    RegExp(r'^[a-zA-Z0-9._~+-]+={0,2}$').hasMatch(value);

Future<String> _buildAgent() async {
  String version = 'dev';
  try {
    const build = String.fromEnvironment('SHIORI_VERSION');
    final value = build.isNotEmpty
        ? build
        : (await PackageInfo.fromPlatform().timeout(
            const Duration(seconds: 2),
          )).version;
    if (RegExp(r'^[a-zA-Z0-9.+-]+$').hasMatch(value)) version = value;
  } catch (_) {
    // Development runners without the package-info plugin.
  }
  return 'SXP-Simon/shiori/$version (${Platform.operatingSystem}) (https://github.com/SXP-Simon/shiori)';
}

String? _userAgent;

/// Only the v0 account routes use a credential. Metadata is public, so
/// cached covers, searches and shared links never depend on account state.
/// next.bgm.tv provides additional public web views and is always anonymous.
class BangumiClient {
  BangumiClient({Dio? dio, BangumiTransport Function()? transport})
    : _ownsDio = dio == null,
      _dio =
          dio ??
          Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 10),
              sendTimeout: const Duration(seconds: 15),
              receiveTimeout: const Duration(seconds: 18),
            ),
          ) {
    if (transport != null) _dio.httpClientAdapter = BangumiAdapter(transport);
  }

  final Dio _dio;
  final bool _ownsDio;

  String get apiHost {
    final adapter = _dio.httpClientAdapter;
    if (adapter is BangumiAdapter) {
      final custom = adapter.transport().endpoints.api;
      if (custom.isNotEmpty) return Uri.parse(custom).host;
    }
    return 'api.bgm.tv';
  }

  final _blocked = <String, DateTime>{};
  DateTime? _webPreferredUntil;
  final _reads = <String, Future<Object?>>{};
  void Function()? onUnauthorized;
  String _token = '';
  String _username = '';
  int _epoch = 0;
  int _revision = 0;
  // A shared, long-lived Dio cancel token retains callbacks and the latest
  // request options (including credentials). Track only in-flight requests.
  final _active = <CancelToken, bool>{};
  bool _disposed = false;

  void bind(BangumiUser? viewer, String token) {
    if (viewer != null &&
        (!validBangumiToken(token) ||
            viewer.id <= 0 ||
            viewer.username.isEmpty)) {
      throw _unauthorized();
    }
    for (final request in _active.entries.toList()) {
      if (request.value) request.key.cancel();
    }
    _epoch++;
    _token = viewer == null ? '' : token;
    _username = viewer?.username ?? '';
  }

  void dispose() {
    onUnauthorized = null;
    bind(null, '');
    _disposed = true;
    for (final cancel in _active.keys.toList()) {
      cancel.cancel();
    }
    _active.clear();
    _reads.clear();
    if (_ownsDio) _dio.close(force: true);
  }

  Future<Object?> _read(
    String path, {
    BangumiJson? query,
    BangumiJson? search,
    bool mine = false,
    bool catalog = false,
  }) {
    final key = jsonEncode([
      if (mine) _epoch,
      _revision,
      catalog,
      path,
      query,
      search,
      mine,
    ]);
    final pending = _reads[key];
    if (pending != null) return pending;
    final result =
        _request(
          path,
          method: search == null ? 'GET' : 'POST',
          query: query,
          data: search,
          mine: mine,
          catalog: catalog,
        ).whenComplete(() {
          _reads.remove(key);
        });
    _reads[key] = result;
    return result;
  }

  Future<Object?> _request(
    String path, {
    String method = 'GET',
    BangumiJson? query,
    BangumiJson? data,
    bool mine = false,
    String? verifying,
    bool catalog = false,
  }) async {
    final web = path.startsWith('/p1/');
    final host = web ? 'next.bgm.tv' : 'api.bgm.tv';
    final token = verifying ?? (mine ? _token : '');
    if ((mine || verifying != null) && (web || !validBangumiToken(token))) {
      throw _unauthorized();
    }
    final until = _blocked[host];
    if (until != null && DateTime.now().isBefore(until)) {
      throw _throttled(until);
    }
    final epoch = _epoch;
    final bound = mine && verifying == null;
    final agent = _userAgent ??= await _buildAgent();
    if (_disposed || bound && epoch != _epoch) throw _unauthorized();
    final cancel = CancelToken();
    // Absolute URLs, no redirects (including 307/308), no inherited bearer,
    // cookies or query values from a preconfigured Dio.
    final options =
        Options(
          method: method,
          followRedirects: false,
          maxRedirects: 0,
          responseType: ResponseType.plain,
          validateStatus: (_) => true,
        ).compose(
          _dio.options,
          'https://$host$path',
          data: data,
          cancelToken: cancel,
        );
    if (catalog) {
      // Bound the wait for both anonymous origins. Keep tighter caller limits.
      final cap = Duration(seconds: web ? 10 : 6);
      Duration shorter(Duration? value) =>
          value == null || value == Duration.zero || value > cap ? cap : value;
      options.connectTimeout = shorter(options.connectTimeout);
      options.sendTimeout = shorter(options.sendTimeout);
      options.receiveTimeout = shorter(options.receiveTimeout);
    }
    options.queryParameters = {...?query};
    // Replace Dio's case-insensitive map. Removing a key and reading it
    // again can throw in Dart 3.13, and the caller may have other secrets.
    options.headers = {
      'User-Agent': agent,
      'Accept': 'application/json',
      if (data != null) 'Content-Type': 'application/json',
      if (token.isNotEmpty) 'Authorization': 'Bearer $token',
    };
    _active[cancel] = bound;
    try {
      final response = await _dio.fetch<dynamic>(options);
      if (cancel.isCancelled) throw _unauthorized();
      final status = response.statusCode ?? 0;
      if (status == 401) {
        if (mine && verifying == null && epoch == _epoch) {
          onUnauthorized?.call();
        }
        throw _unauthorized();
      }
      if (status == 429) {
        final after = response.headers.value('retry-after');
        final now = DateTime.now();
        final seconds = after == null ? null : int.tryParse(after);
        DateTime? date;
        if (after != null && seconds == null) {
          try {
            date = HttpDate.parse(after);
          } catch (_) {}
        }
        final until =
            date ?? now.add(Duration(seconds: (seconds ?? 60).clamp(1, 86400)));
        _blocked[host] = until;
        throw _throttled(until);
      }
      if (status == 404) {
        final reason = _errorReason(response.data);
        for (final kind in const ['subject', 'character', 'person']) {
          if (reason == '$kind is not collected by user') {
            throw _Uncollected(kind);
          }
        }
        throw BangumiError(
          '这条 Bangumi 记录不存在或不可见',
          'This Bangumi item is unavailable or private.',
          status: status,
        );
      }
      if (status == 403) {
        if (mine && _errorReason(response.data) == 'insufficient token scope') {
          final scope =
              path.startsWith('/v0/indices') && !path.endsWith('/collect')
              ? 'write:indices'
              : 'write:collection';
          throw BangumiError(
            '令牌缺少 $scope 权限，请更新 Bangumi 令牌',
            'Update your Bangumi token to grant $scope access.',
            status: status,
          );
        }
        throw BangumiError(
          'Bangumi 拒绝访问，请检查账号权限',
          'Bangumi denied access. Check account permissions.',
          status: status,
        );
      }
      if (status >= 400 && status < 500) {
        throw BangumiError(
          'Bangumi 未接受请求，请检查内容后重试',
          'Bangumi rejected this request. Check the details and try again.',
          status: status,
        );
      }
      if (status < 200 || status >= 300) {
        throw BangumiError(
          '暂时无法连接 Bangumi，请稍后重试',
          'Bangumi is unavailable. Try again later.',
          status: status,
        );
      }
      final responseData = response.data;
      if (responseData == null || responseData == '') return null;
      return responseData is String ? jsonDecode(responseData) : responseData;
    } on BangumiError {
      rethrow;
    } on FormatException {
      throw _invalid();
    } catch (error) {
      if (catalog &&
          !_disposed &&
          !cancel.isCancelled &&
          _transportFailure(error)) {
        throw _CatalogUnavailable();
      }
      // Dio exceptions may include request options, authorization or user
      // comments. Only expose localized, credential-free messages.
      throw BangumiError(
        '无法连接 Bangumi，请检查网络后重试',
        'Cannot reach Bangumi. Check your connection and try again.',
      );
    } finally {
      _active.remove(cancel);
    }
  }

  Future<BangumiPage<T>> _page<T>(
    String path,
    T Function(BangumiJson) decode, {
    required int offset,
    required int limit,
    BangumiJson? query,
    BangumiJson? search,
    bool mine = false,
    int maximum = 100,
    int? maximumOffset,
    bool catalog = false,
    bool Function(T)? accept,
    bool Function(BangumiJson)? include,
  }) async {
    final n = limit.clamp(1, maximum);
    if (offset < 0 || maximumOffset != null && offset > maximumOffset) {
      throw LocalizedArgumentError(
        '已超出 Bangumi 的分页范围',
        'Page outside the supported Bangumi range.',
      );
    }
    final node = _object(
      await _read(
        path,
        query: {...?query, 'offset': offset, 'limit': n},
        search: search,
        mine: mine,
        catalog: catalog,
      ),
    );
    final total = node['total'];
    final actualLimit = node['limit'] ?? n;
    final actualOffset = node['offset'] ?? offset;
    if (total is! int ||
        total < 0 ||
        actualLimit is! int ||
        actualLimit <= 0 ||
        actualOffset != offset ||
        node['data'] == null && total > 0) {
      throw _invalid();
    }
    final rows = node['data'] == null ? <BangumiJson>[] : _array(node['data']);
    try {
      final values = (include == null ? rows : rows.where(include)).map(decode);
      return BangumiPage<T>(
        items: (accept == null ? values : values.where(accept)).toList(),
        offset: offset,
        limit: actualLimit,
        total: total,
        maximumOffset: maximumOffset,
      );
    } on FormatException {
      throw _invalid();
    }
  }

  Future<BangumiPage<BangumiRevision>> revisions(
    BangumiWiki kind,
    int id, {
    int offset = 0,
  }) => _page(
    '/v0/revisions/${kind.name}s',
    (v) => BangumiRevision.fromJson(kind, id, v),
    query: {'${kind.name}_id': _id(id)},
    offset: offset,
    limit: 20,
    accept: (v) => v.id > 0 && v.createdAt > 0,
  );

  Future<BangumiSnapshot> snapshot(BangumiRevision revision) async {
    final kind = revision.kind;
    final payload = _object(
      await _read('/v0/revisions/${kind.name}s/${_id(revision.id)}'),
    );
    final actual = BangumiRevision.fromJson(kind, revision.targetId, payload);
    if (payload['id'] != revision.id ||
        actual.createdAt != revision.createdAt) {
      throw _invalid();
    }
    final data = _object(payload['data'] ?? const <String, dynamic>{});
    if (data.isEmpty) return const BangumiSnapshot();
    // Only subjects have a flat record. Other endpoints may include several
    // versions in one response. Don't show an adjacent version by mistake.
    if (kind == BangumiWiki.subject) {
      if (data['subject_id'] != revision.targetId) throw _invalid();
      return BangumiSnapshot.fromJson(data);
    }
    final row = data[revision.id.toString()];
    if (row == null) return const BangumiSnapshot();
    return BangumiSnapshot.fromJson(_object(row));
  }

  Future<BangumiSubject> subject(int id) => _catalog((web) async {
    final path = web ? '/p1/subjects' : '/v0/subjects';
    final data = _object(await _read('$path/${_id(id)}', catalog: true));
    final item = BangumiSubject.fromJson(data);
    if (item.id != id ||
        !_visible(item) ||
        web &&
            (data['redirect'] != 0 ||
                data['locked'] != false ||
                data['nsfw'] != false)) {
      throw _invalid();
    }
    return item;
  });

  Future<Map<int, List<BangumiSubject>>> calendar() => _catalog((web) async {
    if (web) return _webCalendar();
    final days = _array(await _read('/calendar', catalog: true));
    final result = <int, List<BangumiSubject>>{};
    for (final day in days) {
      final key = _object(day['weekday'])['id'];
      if (key is! int || key < 1 || key > 7) continue;
      result[key] = _array(day['items'] ?? [])
          .map(BangumiSubject.fromJson)
          .where((s) => _visible(s) && s.type == 2)
          .toList();
    }
    if (result.isEmpty) throw _invalid();
    return result;
  });

  bool _visible(BangumiSubject s) =>
      s.id > 0 && !s.nsfw && !s.locked && s.title.isNotEmpty;

  Future<BangumiPage<BangumiSubject>> browse({
    String sort = 'rank',
    int? year,
    int? month,
    int? category,
    int type = 2,
    int offset = 0,
    int limit = 24,
  }) => _catalog(
    (web) => web
        ? _webBrowse(type, sort, year, month, category, offset)
        : _page(
            '/v0/subjects',
            BangumiSubject.fromJson,
            catalog: limit == 24 && offset % 24 == 0,
            offset: offset,
            limit: limit,
            maximumOffset: 1000,
            accept: _visible,
            query: {
              'type': type,
              'sort': sort,
              'year': ?year,
              'month': ?month,
              'cat': ?category,
            },
          ),
    compatible: limit == 24 && offset % 24 == 0,
  );

  Future<BangumiPage<BangumiSubject>> search(
    String keyword, {
    String sort = 'match',
    List<String> tags = const [],
    List<String> airDates = const [],
    List<String> metaTags = const [],
    List<String> rating = const [],
    List<String> ratingCount = const [],
    List<String> rank = const [],
    int type = 2,
    int offset = 0,
    int limit = 20,
  }) => _catalog(
    (web) => _page(
      web ? '/p1/search/subjects' : '/v0/search/subjects',
      BangumiSubject.fromJson,
      catalog: ratingCount.isEmpty,
      include: web ? _publicCard : null,
      offset: offset,
      limit: limit,
      maximum: 20,
      maximumOffset: 1000,
      accept: _visible,
      search: {
        'keyword': keyword.trim(),
        'sort': sort,
        'filter': {
          'type': [type],
          'nsfw': false,
          if (tags.isNotEmpty) (web ? 'tags' : 'tag'): tags,
          if (airDates.isNotEmpty) (web ? 'date' : 'air_date'): airDates,
          if (metaTags.isNotEmpty) (web ? 'metaTags' : 'meta_tags'): metaTags,
          if (rating.isNotEmpty) 'rating': rating,
          if (ratingCount.isNotEmpty) 'rating_count': ratingCount,
          if (rank.isNotEmpty) 'rank': rank,
        },
      },
    ),
    compatible: ratingCount.isEmpty,
  );

  Future<List<BangumiSubject>> relations(int id) => _catalog((web) async {
    if (web) return _webRelations(id);
    final rows = _array(
      await _read('/v0/subjects/${_id(id)}/subjects', catalog: true),
    );
    return rows
        .where(_hasRelationType)
        .map(BangumiSubject.fromJson)
        .where(_visible)
        .toList();
  });

  Future<List<BangumiSubject>> recommendations(BangumiSubject subject) async {
    final page = await _page(
      '/p1/subjects/${_id(subject.id)}/recs',
      (v) => BangumiSubject.fromJson(_object(v['subject'])),
      offset: 0,
      limit: 10,
      maximum: 10,
    );
    final seen = {subject.id};
    return page.items
        .where((s) => _visible(s) && s.type == subject.type && seen.add(s.id))
        .toList();
  }

  Future<BangumiPage<BangumiSubject>> trending({
    int offset = 0,
    int limit = 20,
  }) => _page(
    '/p1/trending/subjects',
    (v) => BangumiSubject.fromJson(_object(v['subject'])),
    offset: offset,
    limit: limit,
    query: {'type': 2},
    accept: (s) => s.type == 2 && _visible(s),
  );

  Future<BangumiEpisode> episode(int id) => _catalog((web) async {
    if (web) return _webEpisode(id);
    final e = BangumiEpisode.fromJson(
      _object(await _read('/v0/episodes/${_id(id)}', catalog: true)),
    );
    if (e.id != id) throw _invalid();
    return e;
  });

  Future<List<BangumiEpisode>> episodes(int subjectId, {int? type}) =>
      _catalog((web) async {
        if (web) return _webEpisodes(subjectId, type);
        final items = <int, BangumiEpisode>{};
        int offset = 0;
        while (true) {
          final page = await _page(
            '/v0/episodes',
            (v) => BangumiEpisode.fromJson(v, subjectId: subjectId),
            query: {'subject_id': _id(subjectId), 'type': ?type},
            catalog: true,
            offset: offset,
            limit: 200,
            maximum: 1000,
          );
          final previous = items.length;
          for (final item in page.items) {
            if (item.id <= 0 || item.subjectId != subjectId) throw _invalid();
            final old = items[item.id];
            if (old != null &&
                (old.number != item.number || old.type != item.type)) {
              throw _invalid();
            }
            items[item.id] = item;
          }
          if (!page.hasMore) break;
          if (previous == items.length) throw _invalid();
          offset = page.nextOffset;
        }
        return items.values.toList();
      });

  String _kind(bool character) => character ? 'characters' : 'persons';

  Future<List<BangumiPerson>> _people(
    String path,
    bool isCharacter, {
    bool catalog = false,
  }) async => _array(await _read(path, catalog: catalog))
      .map((p) => BangumiPerson.fromJson(p, isCharacter: isCharacter))
      .where((p) => p.id > 0)
      .toList();

  Future<List<BangumiPerson>> characters(int subjectId) => _catalog(
    (web) => web
        ? _webCredits(subjectId, true)
        : _people(
            '/v0/subjects/${_id(subjectId)}/characters',
            true,
            catalog: true,
          ),
  );
  Future<List<BangumiPerson>> persons(int subjectId) => _catalog(
    (web) => web
        ? _webCredits(subjectId, false)
        : _people(
            '/v0/subjects/${_id(subjectId)}/persons',
            false,
            catalog: true,
          ),
  );

  Future<BangumiPerson> person(int id, {required bool isCharacter}) async {
    final p = BangumiPerson.fromJson(
      _object(await _read('/v0/${_kind(isCharacter)}/${_id(id)}')),
      isCharacter: isCharacter,
    );
    if (p.id != id) throw _invalid();
    return p;
  }

  Future<List<BangumiSubject>> personSubjects(
    int id, {
    required bool isCharacter,
  }) async => _array(
    await _read('/v0/${_kind(isCharacter)}/${_id(id)}/subjects'),
  ).map(BangumiSubject.fromJson).where(_visible).toList();

  Future<List<BangumiPerson>> personPeers(
    int id, {
    required bool isCharacter,
  }) => _people(
    '/v0/${_kind(isCharacter)}/${_id(id)}/${_kind(!isCharacter)}',
    !isCharacter,
  );

  Future<BangumiPage<BangumiPerson>> searchPeople(
    String keyword, {
    required bool isCharacter,
    int offset = 0,
    int limit = 20,
    List<String> career = const [],
  }) => _page(
    '/v0/search/${_kind(isCharacter)}',
    (v) => BangumiPerson.fromJson(v, isCharacter: isCharacter),
    offset: offset,
    limit: limit,
    maximum: 20,
    maximumOffset: 1000,
    accept: (p) => p.id > 0,
    search: {
      'keyword': keyword.trim(),
      'filter': {
        if (isCharacter) 'nsfw': false,
        if (!isCharacter && career.isNotEmpty) 'career': career,
      },
    },
  );

  Future<BangumiUser> user(String username) async {
    final u = BangumiUser.fromJson(
      _object(await _read('/v0/users/${_name(username)}')),
    );
    if (u.id <= 0 || u.username.isEmpty) throw _invalid();
    return u;
  }

  Future<BangumiPage<BangumiEntry>> collections(
    String username, {
    BangumiStatus? status,
    int type = 2,
    int offset = 0,
    int limit = 24,
  }) => _page(
    '/v0/users/${_name(username)}/collections',
    BangumiEntry.fromJson,
    offset: offset,
    limit: limit,
    mine: _username == username,
    query: {'subject_type': type, if (status != null) 'type': status.code},
  );

  Future<BangumiPage<BangumiPerson>> favorites(
    String username, {
    required bool isCharacter,
    int offset = 0,
    int limit = 24,
  }) => _page(
    '/v0/users/${_name(username)}/collections/-/${_kind(isCharacter)}',
    (v) => BangumiPerson.fromJson(v, isCharacter: isCharacter),
    offset: offset,
    limit: limit,
    accept: (p) => p.id > 0,
  );

  Future<bool> isFavorite(String username, BangumiPerson person) async {
    try {
      final data = _object(
        await _read(
          '/v0/users/${_name(username)}/collections/-/${_kind(person.isCharacter)}/${_id(person.id)}',
        ),
      );
      if (data['id'] != person.id) throw _invalid();
      return true;
    } on _Uncollected catch (e) {
      if (e.kind == (person.isCharacter ? 'character' : 'person')) return false;
      rethrow;
    }
  }

  Future<void> addFavorite(BangumiPerson person) => _write(
    '/v0/${_kind(person.isCharacter)}/${_id(person.id)}/collect',
    'POST',
  );

  Future<BangumiUser> me({String? verifying}) async {
    final viewer = BangumiUser.fromJson(
      _object(await _request('/v0/me', mine: true, verifying: verifying)),
    );
    if (viewer.id <= 0 || viewer.username.isEmpty) throw _invalid();
    return viewer;
  }

  Future<BangumiEntry?> collection(int subjectId) async {
    if (_token.isEmpty) throw _unauthorized();
    try {
      final node = _object(
        await _read(
          '/v0/users/${_name(_username)}/collections/${_id(subjectId)}',
          mine: true,
        ),
      );
      final entry = BangumiEntry.fromJson(node);
      if (entry.subjectId != subjectId) throw _invalid();
      return entry;
    } on FormatException {
      throw _invalid();
    } on _Uncollected catch (e) {
      if (e.kind == 'subject') return null;
      rethrow;
    }
  }

  Future<Map<int, BangumiEpisodeState>> episodeStates(int subjectId) async {
    int offset = 0;
    final items = <int, BangumiEpisodeState>{};
    final epoch = _epoch;
    while (true) {
      final page = await _page(
        '/v0/users/-/collections/${_id(subjectId)}/episodes',
        (v) {
          final ep = BangumiEpisode.fromJson(
            _object(v['episode']),
            subjectId: subjectId,
          );
          final state = BangumiEpisodeState.parse(v['type']);
          if (ep.id <= 0 || ep.subjectId != subjectId || state == null) {
            throw _invalid();
          }
          return (ep.id, state);
        },
        offset: offset,
        limit: 200,
        maximum: 1000,
        mine: true,
      );
      if (epoch != _epoch) throw _unauthorized();
      final previous = items.length;
      for (final (id, state) in page.items) {
        items[id] = state;
      }
      if (!page.hasMore) break;
      if (previous == items.length) throw _invalid();
      offset = page.nextOffset;
    }
    return items;
  }

  Future<void> _write(String path, String method, [BangumiJson? data]) async {
    try {
      await _request(path, method: method, data: data, mine: true);
    } finally {
      // A dropped response does not tell us if the server accepted the edit.
      // Neither private reads nor public favourite checks may reuse old reads.
      _revision++;
    }
  }

  /// v0 POST is an upsert (the live server also returns 202), PATCH updates
  /// an existing entry. A sparse payload preserves unrelated remote edits.
  Future<void> saveCollection(
    int subjectId,
    BangumiJson changes, {
    required bool create,
  }) {
    const keys = {'type', 'rate', 'tags', 'private', 'comment'};
    if (changes.isEmpty || !changes.keys.every(keys.contains)) {
      throw LocalizedArgumentError('无效的收藏内容', 'Invalid collection fields.');
    }
    return _write(
      '/v0/users/-/collections/${_id(subjectId)}',
      create ? 'POST' : 'PATCH',
      changes,
    );
  }

  /// Updates book reading progress (`ep_status` and/or `vol_status`) via v0
  /// upsert/PATCH. Sparse payloads preserve untouched counts and privacy.
  Future<void> saveBookProgress(
    int subjectId, {
    int? episodes,
    int? volumes,
    bool? isPrivate,
    BangumiStatus? status,
    required bool create,
  }) {
    if ((episodes != null && episodes < 0) ||
        (volumes != null && volumes < 0)) {
      throw _invalid();
    }
    final payload = <String, Object?>{
      if (status != null) 'type': status.code,
      'ep_status': ?episodes,
      'vol_status': ?volumes,
      'private': ?isPrivate,
    };
    if (payload.isEmpty) {
      throw LocalizedArgumentError('无效的阅读进度', 'Invalid reading progress.');
    }
    return _write(
      '/v0/users/-/collections/${_id(subjectId)}',
      create ? 'POST' : 'PATCH',
      payload,
    );
  }

  Future<void> saveEpisodes(
    int subjectId,
    List<int> ids,
    BangumiEpisodeState state,
  ) {
    if (ids.isEmpty || ids.any((e) => e <= 0)) throw _invalid();
    return _write(
      '/v0/users/-/collections/${_id(subjectId)}/episodes',
      'PATCH',
      {'episode_id': ids.toSet().toList(), 'type': state.code},
    );
  }

  Future<BangumiPage<BangumiPost>> _posts(
    int id,
    String group,
    int offset,
    int limit,
  ) => _page(
    '/p1/subjects/${_id(id)}/$group',
    (v) {
      final url = switch (group) {
        'topics' => 'https://bgm.tv/subject/topic/${v['id']}',
        'reviews' => 'https://bgm.tv/blog/${_object(v['entry'])['id']}',
        _ => 'https://bgm.tv/subject/$id/comments',
      };
      return BangumiPost.fromJson(v, siteUrl: url);
    },
    offset: offset,
    limit: limit,
    maximum: group == 'reviews' ? 20 : 100,
    include: (v) =>
        (v['state'] == null || v['state'] == 0) &&
        (group != 'reviews' || _object(v['entry'])['public'] != false),
    accept: (post) => post.id > 0,
  );

  Future<BangumiPage<BangumiPost>> comments(
    int subjectId, {
    int offset = 0,
    int limit = 20,
  }) => _posts(subjectId, 'comments', offset, limit);
  Future<BangumiPage<BangumiPost>> topics(
    int subjectId, {
    int offset = 0,
    int limit = 20,
  }) => _posts(subjectId, 'topics', offset, limit);
  Future<BangumiPage<BangumiPost>> reviews(
    int subjectId, {
    int offset = 0,
    int limit = 20,
  }) => _posts(subjectId, 'reviews', offset, limit);

  Future<List<BangumiPost>> _discussion(String path, String url) async => [
    for (final item in _array(await _read(path)))
      if (item['state'] == null || item['state'] == 0)
        BangumiPost.fromJson(item, siteUrl: '$url#post_${item['id']}'),
  ];

  Future<List<BangumiPost>> episodeComments(int episodeId) => _discussion(
    '/p1/episodes/${_id(episodeId)}/comments',
    'https://bgm.tv/ep/$episodeId',
  );
  Future<List<BangumiPost>> personComments(
    int id, {
    required bool isCharacter,
  }) => _discussion(
    '/p1/${_kind(isCharacter)}/${_id(id)}/comments',
    'https://bgm.tv/${isCharacter ? 'character' : 'person'}/$id',
  );

  Future<BangumiPost> topic(int topicId) async {
    final data = _object(await _read('/p1/subjects/-/topics/${_id(topicId)}'));
    if (data['id'] != topicId || data['state'] != null && data['state'] != 0) {
      throw _invalid();
    }
    return BangumiPost.fromJson(
      data,
      siteUrl: 'https://bgm.tv/subject/topic/$topicId',
      topic: true,
    );
  }

  Future<BangumiPost> review(int blogId) async {
    final path = '/p1/blogs/${_id(blogId)}';
    final url = 'https://bgm.tv/blog/$blogId';
    final json = _object(await _read(path));
    if (json['id'] != blogId || json['public'] == false) throw _invalid();
    if (json['replies'] is int && (json['replies'] as int) > 0) {
      try {
        final rows = _array(await _read('$path/comments'));
        return BangumiPost.fromJson({
          ...json,
          'replyCount': json['replies'],
          'replies': rows,
        }, siteUrl: url);
      } on BangumiError {
        // A missing comments endpoint should not hide the article.
      }
    }
    return BangumiPost.fromJson(json, siteUrl: url);
  }

  /// An anonymous web profile adds public counts. The stable account route
  /// still allows opening the user's lists when the web service is offline.
  Future<BangumiProfile> profile(String username) async {
    try {
      final data = _object(
        await _read('/p1/users/${_name(username)}', catalog: true),
      );
      final result = BangumiProfile.fromJson(data);
      if (result.user.id <= 0 || result.user.username.isEmpty) throw _invalid();
      return result;
    } on BangumiError catch (error) {
      if (_disposed || !_outage(error)) rethrow;
      return BangumiProfile(user: await user(username));
    }
  }

  /// Public profile, even when the current user views their own shared link.
  Future<BangumiPage<BangumiEntry>> publicCollections(
    String username, {
    BangumiStatus? status,
    int type = 2,
    int offset = 0,
    int limit = 24,
  }) => _page(
    '/v0/users/${_name(username)}/collections',
    BangumiEntry.fromJson,
    offset: offset,
    limit: limit,
    query: {'subject_type': type, if (status != null) 'type': status.code},
    accept: (v) =>
        !v.isPrivate && _visible(v.subject) && v.subject.type == type,
  );

  Future<BangumiPage<BangumiUser>> friends(
    String username, {
    bool followers = false,
    int offset = 0,
    int limit = 24,
  }) => _page(
    '/p1/users/${_name(username)}/${followers ? 'followers' : 'friends'}',
    BangumiUser.fromJson,
    offset: offset,
    limit: limit,
    accept: (v) => v.id > 0 && v.username.isNotEmpty,
  );

  /// p1 uses an exclusive decreasing ID, not a row offset. The cursor also
  /// advances past entries omitted for privacy or unsupported activity types.
  Future<({List<BangumiActivity> items, int? until})> userTimeline(
    BangumiUser user, {
    int? category,
    int? until,
    int limit = 20,
  }) async {
    final path = '/p1/users/${_name(user.username)}';
    final size = limit.clamp(1, 20);
    final rows = _array(
      await _read(
        '$path/timeline',
        query: {
          'limit': size,
          'until': ?until,
          'cat': ?category,
          if (category == 5) 'type': 1,
        },
      ),
    );
    int? cursor = until;
    for (final row in rows) {
      final id = row['id'];
      if (id is! int || id <= 0 || cursor != null && id >= cursor) {
        throw _invalid();
      }
      cursor = id;
    }
    final interests = <int, BangumiJson>{};
    BangumiError? shelfError;
    // A timeline is a historical snapshot. Verify current visibility against
    // the anonymous public shelf with one bounded read, never one per event.
    if (rows.any(
      (v) => v['uid'] == user.id && (v['cat'] == 3 || v['cat'] == 4),
    )) {
      try {
        final shelf = _object(
          await _read(
            '$path/collections/subjects',
            query: {'limit': 60, 'offset': 0},
          ),
        );
        for (final v in _array(shelf['data'])) {
          final item = v['interest'];
          if (v['id'] is int &&
              v['nsfw'] == false &&
              v['locked'] == false &&
              bgmPublicRecord(v) &&
              item is BangumiJson &&
              bgmPublicRecord(item) &&
              item['id'] is int &&
              (item['id'] as int) > 0 &&
              BangumiStatus.parse(item['type']) != null) {
            interests[v['id'] as int] = item;
          }
        }
      } on BangumiError catch (e) {
        shelfError = e;
      }
    }
    final items = [
      for (final row in rows)
        if (category == null || row['cat'] == category)
          ?BangumiActivity.parse(row, user, interests),
    ];
    // Keep readable posts when only the optional shelf is down. If no
    // other entries remain, explain the outage and offer the official page.
    if (items.isEmpty && shelfError != null) throw shelfError;
    return (items: items, until: rows.length == size ? cursor : null);
  }

  bool _visibleReply(BangumiJson v) =>
      v['state'] == 0 &&
      !v.containsKey('entry') &&
      v['id'] is int &&
      (v['id'] as int) > 0 &&
      bgmPublicRecord(v);

  Future<List<BangumiPost>> timelineReplies(BangumiActivity activity) async {
    final post = activity.post;
    bool visible(BangumiJson row) =>
        row['mainID'] == post.id && _visibleReply(row);
    final rows = _array(await _read('/p1/timeline/${_id(post.id)}/replies'));
    return [
      for (final row in rows)
        if (visible(row))
          BangumiPost.fromJson(row, siteUrl: post.siteUrl, allowReply: visible),
    ];
  }

  Future<BangumiPage<BangumiGroup>> groups({
    BangumiUser? user,
    String sort = 'updated',
    int offset = 0,
    int limit = 20,
  }) => _page(
    user == null ? '/p1/groups' : '/p1/users/${_name(user.username)}/groups',
    (v) => BangumiGroup.parse(v)!,
    include: (v) => BangumiGroup.parse(v) != null,
    query: {if (user == null) 'sort': sort},
    offset: offset,
    limit: limit,
  );

  Future<BangumiGroup> group(String name) async {
    if (!BangumiGroup.validName(name)) throw _invalid();
    final parsed = BangumiGroup.parse(_object(await _read('/p1/groups/$name')));
    if (parsed == null || parsed.name != name) throw _invalid();
    return parsed;
  }

  bool _groupTopicVisible(BangumiJson row, BangumiGroup parent) =>
      row['parentID'] == parent.id &&
      row['display'] == 1 &&
      _visibleReply(row) &&
      row['title'] is String &&
      (row['title'] as String).trim().isNotEmpty;

  Future<BangumiPage<BangumiPost>> groupTopics(
    BangumiGroup parent, {
    int offset = 0,
    int limit = 20,
  }) => _page(
    '/p1/groups/${parent.name}/topics',
    (v) => BangumiPost.fromJson(
      v,
      siteUrl: 'https://bgm.tv/group/topic/${v['id']}',
      group: parent,
    ),
    include: (v) => _groupTopicVisible(v, parent),
    offset: offset,
    limit: limit,
  );

  Future<BangumiPost> groupTopic(int id) async {
    final raw = _object(await _read('/p1/groups/-/topics/${_id(id)}'));
    final parent = BangumiGroup.parse(_object(raw['group']));
    if (parent == null || raw['id'] != id || !_groupTopicVisible(raw, parent)) {
      throw _invalid();
    }
    // The group embedded in a topic is cached by the website. Recheck the
    // full group before displaying content from a direct topic link.
    final current = await group(parent.name);
    if (current.id != parent.id) throw _invalid();
    return BangumiPost.fromJson(
      raw,
      group: current,
      topic: true,
      siteUrl: 'https://bgm.tv/group/topic/$id',
      allowReply: _visibleReply,
    );
  }

  Future<BangumiPage<BangumiPost>> blogs(
    BangumiUser user, {
    int offset = 0,
    int limit = 20,
  }) => _page(
    '/p1/users/${_name(user.username)}/blogs',
    (v) => BangumiPost.fromJson({
      ...v,
      'user': user.toJson(),
    }, siteUrl: 'https://bgm.tv/blog/${v['id']}'),
    offset: offset,
    limit: limit,
    include: (v) => v['public'] != false,
    accept: (v) => v.id > 0 && v.title.isNotEmpty,
  );

  Future<List<BangumiSubject>> blogSubjects(int id) async => _array(
    await _read('/p1/blogs/${_id(id)}/subjects'),
  ).map(BangumiSubject.fromJson).where(_visible).toList();

  Future<BangumiPage<BangumiIndex>> indexes(
    BangumiUser user, {
    bool saved = false,
    int offset = 0,
    int limit = 20,
  }) => _page(
    '/p1/users/${_name(user.username)}/${saved ? 'collections/' : ''}indexes',
    (v) => BangumiIndex.fromJson(v, author: saved ? null : user),
    offset: offset,
    limit: limit,
    accept: (v) => v.id > 0 && v.visible,
  );

  Future<BangumiPage<BangumiIndex>> subjectIndexes(
    int subjectId, {
    int offset = 0,
    int limit = 20,
  }) => _page(
    '/p1/subjects/${_id(subjectId)}/indexes',
    BangumiIndex.fromJson,
    offset: offset,
    limit: limit,
    accept: (v) => v.id > 0 && v.visible,
  );

  Future<BangumiIndex> index(int id) async {
    final data = BangumiIndex.fromJson(
      _object(await _read('/v0/indices/${_id(id)}')),
    );
    if (data.id != id || !data.visible) throw _invalid();
    return data;
  }

  Future<BangumiPage<BangumiIndexItem>> indexSubjects(
    int id, {
    int? type,
    int offset = 0,
    int limit = 24,
  }) => _page(
    '/v0/indices/${_id(id)}/subjects',
    BangumiIndexItem.fromJson,
    offset: offset,
    limit: limit,
    query: {'type': ?type},
    accept: (v) => _visible(v.subject),
  );

  LocalizedStateError _changedIndex() => LocalizedStateError(
    '目录或条目已变更，请重新打开并核对',
    'The index or title changed. Reopen it to review the latest details.',
  );

  // The SQL column holds 80 characters *after* escaping, including &quot;.
  void _validateIndexName(String title) {
    if (title.trim().isEmpty) {
      throw LocalizedArgumentError('请填写目录名称', 'Enter an index title.');
    }
    final length = title.runes.fold<int>(
      0,
      (count, c) =>
          count +
          switch (c) {
            34 => 6,
            38 || 39 => 5,
            60 || 62 => 4,
            _ => 1,
          },
    );
    if (length > 80) {
      throw LocalizedArgumentError(
        '目录名称转义后最多 80 个字符，请缩短名称',
        'Use a shorter title. Bangumi allows 80 characters after HTML escaping.',
      );
    }
  }

  /// Anonymous p1 exposes the numeric creator and uncached visibility. v0
  /// publishes only a username and can cache index metadata for an hour.
  Future<BangumiIndex> _publicIndex(int id, BangumiUser viewer) async {
    final raw = _object(await _request('/p1/indexes/${_id(id)}'));
    final data = BangumiIndex.fromJson(raw);
    if (raw['private'] != false ||
        raw['uid'] != viewer.id ||
        data.id != id ||
        !data.ownedBy(viewer) ||
        raw['title'] is! String ||
        raw['desc'] is! String) {
      throw _changedIndex();
    }
    return data;
  }

  /// v0 item writes address a subject ID, without a category or a row ID.
  /// A blog/character with the same ID in a mixed index must not be touched.
  /// Read all categories anonymously to detect collisions and keep the order
  /// that v0 omits. Never infer order from the position on a page.
  Future<BangumiIndexRow?> _indexRow(
    int indexId,
    BangumiSubject subject, {
    void Function()? active,
  }) async {
    final seen = <int>{};
    int? total;
    BangumiIndexRow? match;
    do {
      final page = _object(
        await _request(
          '/p1/indexes/${_id(indexId)}/related',
          query: {'limit': 100, 'offset': seen.length},
        ),
      );
      active?.call();
      final rows = _array(page['data']);
      final count = page['total'];
      if (count is! int ||
          count < 0 ||
          total != null && total != count ||
          rows.length > 100 ||
          rows.isEmpty && count > seen.length ||
          seen.length + rows.length > count) {
        throw _invalid();
      }
      total = count;
      for (final raw in rows) {
        final id = raw['id'];
        if (id is! int ||
            id <= 0 ||
            !seen.add(id) ||
            raw['rid'] != indexId ||
            raw['sid'] is! int) {
          throw _invalid();
        }
        if (raw['sid'] != subject.id) continue;
        if (match != null || raw['cat'] != 0) {
          throw LocalizedStateError(
            '目录中有同编号的关联内容，请在 Bangumi 官网处理',
            'Another item shares this ID. Manage it on Bangumi to avoid changing the wrong item.',
          );
        }
        final addedAt = raw['createdAt'];
        final sort = raw['order'];
        final comment = raw['comment'];
        final award = raw['award'];
        if (raw['type'] != subject.type ||
            addedAt is! int ||
            addedAt <= 0 ||
            sort is! int ||
            sort < 0 ||
            comment is! String ||
            award is! String) {
          throw _invalid();
        }
        match = (
          indexId: indexId,
          rowId: id,
          sort: sort,
          award: award,
          item: BangumiIndexItem(subject, comment, addedAt: addedAt),
        );
      }
    } while (seen.length < total);
    return match;
  }

  Future<BangumiIndexRow> previewIndexItem(
    BangumiIndex target,
    BangumiIndexItem item, {
    void Function()? active,
  }) async {
    final row = await _indexRow(target.id, item.subject, active: active);
    if (row == null ||
        row.item.addedAt != item.addedAt ||
        row.item.comment != item.comment) {
      throw _changedIndex();
    }
    return row;
  }

  void validateIndexEdit(BangumiIndexEdit edit) {
    final target = edit.index;
    if (target == null) {
      _validateIndexName(edit.title.trim());
      return;
    }
    if (edit.action == BangumiIndexAction.save ||
        edit.action == BangumiIndexAction.remove) {
      return;
    }
    final subject = edit.subject;
    if (subject == null) {
      _validateIndexName(edit.title);
      if (edit.description.trim().isEmpty && target.description.isNotEmpty) {
        // The v0 server ignores empty strings when updating an index.
        throw LocalizedArgumentError(
          '如需清空原有简介，请在 Bangumi 官网操作',
          'To clear an existing description, edit it on Bangumi.',
        );
      }
      if (edit.title == target.title &&
          edit.description == target.description) {
        throw _unchanged();
      }
      return;
    }
    if (subject.id <= 0 ||
        subject.nsfw ||
        subject.locked ||
        edit.sort < 0 ||
        edit.sort > 0xffffff) {
      throw LocalizedArgumentError(
        '请检查条目，排序值应在 0 至 16777215 之间',
        'Check the title and enter an order from 0 to 16777215.',
      );
    }
    final row = edit.row;
    if (row != null &&
        edit.action == BangumiIndexAction.editItem &&
        edit.sort == row.sort &&
        edit.description == row.item.comment) {
      throw _unchanged();
    }
  }

  Future<void> _checkIndexEdit(
    BangumiIndexEdit edit,
    BangumiUser viewer,
    void Function() active,
  ) async {
    validateIndexEdit(edit);
    final target = edit.index;
    if (target == null) return;
    final current = await index(target.id);
    active();
    if (!target.visible ||
        current.title != target.title ||
        current.creator.username != target.creator.username) {
      throw _changedIndex();
    }
    if (edit.action == BangumiIndexAction.save ||
        edit.action == BangumiIndexAction.remove) {
      return;
    }
    if (!target.ownedBy(viewer) || !current.ownedBy(viewer)) {
      throw LocalizedStateError(
        '只能修改自己创建的公开目录',
        'Only your own public indexes can be changed.',
      );
    }
    final latest = await _publicIndex(target.id, viewer);
    active();
    if (latest.title != target.title ||
        latest.description != target.description ||
        current.description != target.description) {
      throw _changedIndex();
    }
    final subject = edit.subject;
    if (subject == null) return;
    final original = edit.row;
    if (original == null) {
      // v0 upserts, including an addition, so never replace an existing note.
      if (await _indexRow(current.id, subject, active: active) != null) {
        throw LocalizedStateError(
          '该条目已在目录中，现有评语与排序未更改',
          'Already in this index. Its note and position were kept.',
        );
      }
      return;
    }
    final row = await previewIndexItem(current, original.item, active: active);
    if (row.indexId != original.indexId ||
        row.rowId != original.rowId ||
        row.sort != original.sort ||
        row.award != original.award) {
      throw _changedIndex();
    }
  }

  LocalizedArgumentError _unchanged() =>
      LocalizedArgumentError('内容尚未修改', 'No changes to save.');

  /// Produce a single-use write only after checking the live owner and the
  /// exact snapshot. The session persists its crash guard before invoking it.
  Future<Future<BangumiIndex> Function()> prepareIndexEdit(
    BangumiIndexEdit edit,
    BangumiUser viewer,
    void Function() active,
  ) async {
    final epoch = _epoch;
    await _checkIndexEdit(edit, viewer, active);
    var used = false;
    return () async {
      active();
      if (used || _epoch != epoch || _username != viewer.username) {
        throw _changedIndex();
      }
      used = true;
      return _writeIndex(edit, viewer);
    };
  }

  Future<BangumiIndex> _verifyIndexEdit(
    BangumiIndexEdit edit,
    BangumiUser viewer,
  ) async {
    try {
      final target = edit.index!;
      final index = await _publicIndex(target.id, viewer);
      final original = edit.row;
      if (original == null) {
        if (index.title != edit.title ||
            index.description != edit.description) {
          throw _invalid();
        }
      } else {
        final row = await _indexRow(target.id, original.item.subject);
        if (edit.action == BangumiIndexAction.removeItem
            ? row != null
            : row == null ||
                  row.rowId != original.rowId ||
                  row.item.addedAt != original.item.addedAt ||
                  row.award != original.award ||
                  row.sort != edit.sort ||
                  row.item.comment != edit.description) {
          throw _invalid();
        }
      }
      return index;
    } catch (_) {
      // A failed read after a successful PUT/DELETE is never a rejection.
      throw _invalid();
    }
  }

  Future<BangumiIndex> _writeIndex(
    BangumiIndexEdit edit,
    BangumiUser viewer,
  ) async {
    final target = edit.index;
    try {
      switch (edit.action) {
        case BangumiIndexAction.create:
          final result = BangumiIndex.fromJson(
            _object(
              await _request(
                '/v0/indices',
                method: 'POST',
                mine: true,
                data: {
                  'title': edit.title.trim(),
                  'description': edit.description.trim(),
                },
              ),
            ),
          );
          if (result.id <= 0 || !result.visible) throw _invalid();
          return result;
        case BangumiIndexAction.add:
          final result = _object(
            await _request(
              '/v0/indices/${_id(target!.id)}/subjects',
              method: 'POST',
              mine: true,
              data: {
                'subject_id': _id(edit.subject!.id),
                'sort': edit.sort,
                'comment': edit.description.trim(),
              },
            ),
          );
          if (result['id'] != edit.subject!.id) throw _invalid();
          return target;
        case BangumiIndexAction.update:
          final result = await _request(
            '/v0/indices/${_id(target!.id)}',
            method: 'PUT',
            mine: true,
            data: {
              if (edit.title != target.title) 'title': edit.title,
              if (edit.description != target.description)
                'description': edit.description,
            },
          );
          if (result != null && _object(result)['id'] != target.id) {
            throw _invalid();
          }
          return await _verifyIndexEdit(edit, viewer);
        case BangumiIndexAction.editItem:
        case BangumiIndexAction.removeItem:
          final removing = edit.action == BangumiIndexAction.removeItem;
          final subjectId = _id(edit.subject!.id);
          final result = await _request(
            '/v0/indices/${_id(target!.id)}/subjects/$subjectId',
            method: removing ? 'DELETE' : 'PUT',
            mine: true,
            data: removing
                ? null
                : {'sort': edit.sort, 'comment': edit.description},
          );
          if (result != null &&
              (removing || _object(result)['id'] != subjectId)) {
            throw _invalid();
          }
          return await _verifyIndexEdit(edit, viewer);
        case BangumiIndexAction.save:
        case BangumiIndexAction.remove:
          await _request(
            '/v0/indices/${_id(target!.id)}/collect',
            method: edit.action == BangumiIndexAction.save ? 'POST' : 'DELETE',
            mine: true,
          );
          return target;
      }
    } finally {
      _revision++;
    }
  }
}
