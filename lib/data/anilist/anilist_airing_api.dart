part of 'anilist_client.dart';

mixin _AiringQueries on _AniListTransport {
  /// Use the same time anchor for every page. Readers with a public profile
  /// need no token, and the unbound public route never sends credentials.
  Future<AniListPage<AniListAiring>> fetchAiringCalendar({
    required DateTime from,
    int? userId,
    int page = 1,
    String? token,
  }) async {
    if (page < 1 || (userId != null && userId <= 0)) {
      throw LocalizedArgumentError('无效的日程请求', 'Invalid calendar request');
    }
    const personal =
        '''
      query ListAirings(\$user:Int!,\$page:Int!) {
        MediaListCollection(userId:\$user,type:ANIME,
          status_in:[CURRENT,REPEATING,PLANNING],
          chunk:\$page,perChunk:1000,sort:[MEDIA_ID]) {
          user { id } hasNextChunk
          lists { entries {
            id status progress private updatedAt
            media { $_cardFields status nextAiringEpisode { episode airingAt } }
          } }
        }
      }
    ''';
    const public =
        '''
      query PublicAirings(\$after:Int!,\$before:Int!,\$page:Int!) {
        Page(page:\$page,perPage:50) {
          pageInfo { hasNextPage }
          airingSchedules(airingAt_greater:\$after,airingAt_lesser:\$before,sort:[TIME,ID]) {
            episode airingAt media { $_cardFields status }
          }
        }
      }
    ''';
    final after = from.millisecondsSinceEpoch ~/ 1000;
    final before =
        AniListAiring.publicWindowEnd(from).millisecondsSinceEpoch ~/ 1000;
    final mine = userId != null;
    final authenticated = (token ?? '').trim().isNotEmpty;
    final data = await _query(
      mine ? personal : public,
      token: mine ? token : null,
      variables: {
        'page': page,
        if (mine) 'user': userId else ...{'after': after, 'before': before},
      },
    );
    final source = _node(data[mine ? 'MediaListCollection' : 'Page']);
    if (mine && _node(source['user'])['id'] != userId) {
      throw LocalizedStateError(
        '无法核对日程所属的用户',
        'Could not verify the calendar owner.',
      );
    }
    final rows = mine
        ? _airingRows(source['lists']).expand((g) => _airingRows(g['entries']))
        : _airingRows(source['airingSchedules']);
    final items = <(int, int), AniListAiring>{};
    for (final row in rows) {
      final media = row['media'];
      if (media is! Map ||
          media['type'] != 'ANIME' ||
          media['isAdult'] != false ||
          media['status'] == 'CANCELLED' ||
          media['status'] == 'FINISHED') {
        continue;
      }
      final time = mine ? media['nextAiringEpisode'] : row;
      if (time is! Map) continue;
      final episode = time['episode'];
      final at = time['airingAt'];
      if (episode is! int ||
          episode <= 0 ||
          at is! int ||
          at <= after ||
          at > 0x7fffffff ||
          (!mine && at >= before)) {
        continue;
      }
      final ref = AniListRef.fromGraphQl(AniListKind.anime, _node(media));
      if (ref.id <= 0) continue;
      AniListListItem? entry;
      if (mine) {
        final status = AniListMediaStatus.fromApi(row['status']?.toString());
        final id = row['id'];
        if (id is! int ||
            id <= 0 ||
            status == null ||
            !AniListAiring.tracking.contains(status) ||
            (!authenticated && row['private'] != false)) {
          continue;
        }
        entry = AniListListItem(
          entryId: id,
          mediaId: ref.id,
          title: ref.name,
          status: status,
          isPrivate: row['private'] == true,
          progress: row['progress'] is int ? row['progress'] : 0,
          updatedAt: row['updatedAt'] is int ? row['updatedAt'] : 0,
        );
      }
      final slot = AniListAiring(
        media: ref,
        episode: episode,
        airingAt: at,
        entry: entry,
      );
      items[slot.key] = slot;
    }
    return AniListPage(
      items.values.toList()..sort(AniListAiring.compare),
      hasNext: mine
          ? source['hasNextChunk'] == true
          : _node(source['pageInfo'])['hasNextPage'] == true,
    );
  }

  Iterable<Map> _airingRows(Object? rows) =>
      rows is List ? rows.whereType<Map>() : const [];
}
