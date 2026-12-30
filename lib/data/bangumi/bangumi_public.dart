part of 'bangumi_client.dart';

// Both endpoints are operated by Bangumi. Only public catalogue reads with
// equivalent semantics can switch origins. Account requests never enter here.
class _CatalogUnavailable extends BangumiError {
  _CatalogUnavailable()
    : super(
        '无法连接 Bangumi，请检查网络后重试',
        'Cannot reach Bangumi. Check your connection and try again.',
      );
}

bool _transportFailure(Object error) {
  if (bangumiConnectionInterrupted(error)) return true;
  if (error is! DioException) return false;
  return switch (error.type) {
    DioExceptionType.connectionTimeout ||
    DioExceptionType.receiveTimeout ||
    DioExceptionType.sendTimeout => true,
    DioExceptionType.connectionError ||
    DioExceptionType.unknown => error.error is SocketException,
    _ => false,
  };
}

bool _outage(BangumiError error) =>
    error is _CatalogUnavailable ||
    const {500, 502, 503, 504, 520, 521, 522, 523, 524}.contains(error.status);

// A relation may lead to any medium. Do not use the model's historical
// anime default for an incomplete card, or truncate fractional type codes.
bool _hasRelationType(BangumiJson row) {
  final type = row['type'];
  return type is int && const {1, 2, 3, 4, 6}.contains(type);
}

bool _publicCard(BangumiJson row) =>
    row['nsfw'] == false &&
    row['locked'] == false &&
    (row['redirect'] ?? 0) == 0;

bool _publicCardAllowNsfw(BangumiJson row) =>
    row['locked'] == false && (row['redirect'] ?? 0) == 0;

extension _PublicCatalog on BangumiClient {
  // Briefly prefer the working endpoint after a confirmed outage, so opening
  // the episode list does not trigger a second timeout for the same title.
  // A 4xx (including a rate limit), certificate error, redirect or malformed
  // response is final. Never mix pages from different origins within a read.
  Future<T> _catalog<T>(
    Future<T> Function(bool web) read, {
    bool compatible = true,
  }) async {
    if (!compatible) return read(false);
    final now = DateTime.now();
    final blocked = _blocked['api.bgm.tv'];
    if (blocked != null && now.isBefore(blocked)) throw _throttled(blocked);
    final webBlocked = _blocked['next.bgm.tv'];
    final preferWeb =
        (_webPreferredUntil?.isAfter(now) ?? false) &&
        !(webBlocked?.isAfter(now) ?? false);
    try {
      return await read(preferWeb);
    } on BangumiError catch (error) {
      if (_disposed || !_outage(error)) rethrow;
    }
    final result = await read(!preferWeb);
    _webPreferredUntil = preferWeb
        ? null
        : DateTime.now().add(const Duration(minutes: 1));
    return result;
  }

  Future<Map<int, List<BangumiSubject>>> _webCalendar() async {
    final days = _object(await _read('/p1/calendar', catalog: true));
    final result = <int, List<BangumiSubject>>{};
    for (int day = 1; day <= 7; day++) {
      if (!days.containsKey('$day')) continue;
      final rows = _array(days['$day']).map((e) => _object(e['subject']));
      result[day] = rows
          .where(_publicCard)
          .map(BangumiSubject.fromJson)
          .where((s) => s.type == 2 && _visible(s))
          .toList();
    }
    if (result.isEmpty) throw _invalid();
    return result;
  }

  Future<BangumiPage<BangumiSubject>> _webBrowse(
    int type,
    String sort,
    int? year,
    int? month,
    int? category,
    int offset,
  ) async {
    // The web browse endpoint takes a one-based page and returns a page
    // count, unlike both search endpoints, which count individual results.
    const size = 24;
    if (offset < 0 || offset > 1000) {
      throw LocalizedArgumentError(
        '已超出 Bangumi 的分页范围',
        'Page outside the supported Bangumi range.',
      );
    }
    final payload = _object(
      await _read(
        '/p1/subjects',
        catalog: true,
        query: {
          'type': type,
          'sort': sort,
          'year': ?year,
          'month': ?month,
          'cat': ?category,
          'page': offset ~/ size + 1,
        },
      ),
    );
    final count = payload['total'];
    if (count is! int || count < 0) throw _invalid();
    final items = _array(
      payload['data'],
    ).where(_publicCard).map(BangumiSubject.fromJson).where(_visible).toList();
    return BangumiPage(
      items: items,
      offset: offset,
      limit: size,
      total: count * size,
      maximumOffset: 1000,
    );
  }

  Future<List<BangumiJson>> _webRows(
    String path, {
    bool chapters = false,
  }) async {
    final rows = <BangumiJson>[];
    const batch = 100;
    int? total;
    for (int offset = 0; ; offset += batch) {
      final page = await _page(
        path,
        (row) => row,
        offset: offset,
        limit: batch,
        catalog: true,
      );
      // A partially refreshed set of episodes cannot establish the correct
      // first episode. A stale page must never shift playback or watch marks.
      total ??= page.total;
      if (chapters &&
          (total != page.total ||
              page.items.length != (total - offset).clamp(0, batch))) {
        throw _invalid();
      }
      rows.addAll(page.items);
      if (!page.hasMore || offset + batch >= total) break;
      if (offset >= 9999) throw _invalid();
    }
    return rows;
  }

  Future<List<BangumiEpisode>> _webEpisodes(int id, int? type) async {
    final rows = await _webRows(
      '/p1/subjects/${_id(id)}/episodes',
      chapters: true,
    );
    final seen = <int>{};
    num? first;
    int? disc;
    for (final row in rows) {
      final key = row['id'],
          d = row['disc'],
          n = row['sort'],
          kind = row['type'];
      if (key is! int ||
          key <= 0 ||
          !seen.add(key) ||
          row['subjectID'] != id ||
          kind is! int ||
          d is! int ||
          n is! num ||
          !n.isFinite) {
        throw _invalid();
      }
      if (kind == 0 &&
          (disc == null || d < disc || (d == disc && n < first!))) {
        first = n;
        disc = d;
      }
    }
    // Mirror Bangumi v0's convertDaoEpisode: sort runs across seasons while
    // ep starts at one on the first main episode, ordered by disc and sort.
    // Always locate the first main episode before applying a type filter.
    return [
      for (final row in rows)
        if (type == null || row['type'] == type)
          BangumiEpisode.fromJson({
            ...row,
            'subject_id': id,
            'name_cn': row['nameCN'],
            'ep': row['type'] == 0 ? (row['sort'] as num) - first! + 1 : 0,
          }),
    ];
  }

  Future<BangumiEpisode> _webEpisode(int id) async {
    final row = _object(await _read('/p1/episodes/${_id(id)}', catalog: true));
    final parent = _object(row['subject']);
    final key = parent['id'];
    if (row['id'] != id ||
        key is! int ||
        row['subjectID'] != key ||
        !_publicCard(parent)) {
      throw _invalid();
    }
    final episodes = await _webEpisodes(key, null);
    return episodes.firstWhere(
      (e) => e.id == id,
      orElse: () => throw _invalid(),
    );
  }

  Future<List<BangumiSubject>> _webRelations(int id) async {
    final rows = await _webRows('/p1/subjects/${_id(id)}/relations');
    final result = <BangumiSubject>[];
    for (final row in rows) {
      final card = _object(row['subject']);
      if (!_publicCard(card) || !_hasRelationType(card)) continue;
      final item = BangumiSubject.fromJson({
        ...card,
        'relation': _object(row['relation'])['cn'],
      });
      if (_visible(item)) result.add(item);
    }
    return result;
  }

  Future<List<BangumiPerson>> _webCredits(int id, bool characters) async {
    final path = characters ? 'characters' : 'staffs/persons';
    final rows = await _webRows('/p1/subjects/${_id(id)}/$path');
    bool visible(BangumiJson row) =>
        row['lock'] == false && row['nsfw'] == false;
    final people = <BangumiPerson>[];
    for (final row in rows) {
      final member = _object(row[characters ? 'character' : 'staff']);
      if (!visible(member)) continue;
      final person = BangumiPerson.fromJson({
        ...member,
        if (characters) ...{
          'relation': switch (row['type']) {
            1 => '主角',
            2 => '配角',
            3 => '客串',
            _ => '',
          },
          'actors': _array(
            row['casts'] ?? [],
          ).map((e) => _object(e['person'])).where(visible).toList(),
        } else
          'relation': _array(row['positions'])
              .map((e) => _object(e['type'])['cn'])
              .whereType<String>()
              .toSet()
              .join(' / '),
      }, isCharacter: characters);
      if (person.id > 0) people.add(person);
    }
    return people;
  }
}
