part of 'anilist_client.dart';

class AniListFavouriteOrderConflict extends LocalizedStateError {
  AniListFavouriteOrderConflict()
    : super(
        '这类喜欢的条目或顺序已变更，请重新载入后调整。',
        'These favorites changed. Reload before reordering them.',
      );
}

class AniListFavouriteOrderUnavailable extends LocalizedStateError {
  AniListFavouriteOrderUnavailable()
    : super(
        '这类喜欢中有隐藏或无法读取的条目。为保留它们的位置，请在 AniList 网站排序。',
        'Some favorites are hidden or unavailable. Reorder this category on AniList to preserve their positions.',
      );
}

mixin _FavouriteOrderQueries on _AniListTransport {
  Future<AniListFavouriteOrder> fetchFavouriteOrder({
    required String token,
    required int viewerId,
    required AniListKind kind,
    required bool Function() isActive,
  }) => _readFavouriteOrder(
    token: token,
    viewerId: viewerId,
    kind: kind,
    isActive: isActive,
    details: true,
  );

  Future<AniListFavouriteOrder> _readFavouriteOrder({
    required String token,
    required int viewerId,
    required AniListKind kind,
    required bool Function() isActive,
    required bool details,
    bool fresh = false,
  }) async {
    if (viewerId <= 0 || token.trim().isEmpty || !isActive()) {
      throw AniListAuthorizationError();
    }
    if (kind == AniListKind.user) {
      throw LocalizedArgumentError('无法排序用户', 'Users cannot be reordered.');
    }

    final fields = !details
        ? (kind.isMedia ? 'id type isAdult' : 'id')
        : switch (kind) {
            AniListKind.anime || AniListKind.manga => _cardFields,
            AniListKind.staff || AniListKind.character => _personFields,
            _ => 'id name',
          };
    final query =
        '''
      query FavouriteOrder(\$page:Int!) {
        Viewer {
          id favourites {
            items: ${kind.collection}(page:\$page,perPage:50) {
              pageInfo { currentPage hasNextPage }
              edges { favouriteOrder node { $fields } }
            }
          }
        }
      }
    ''';
    final ids = <int>{};
    final result = <({AniListRef item, int? rank})>[];
    // PageInfo.total is explicitly approximate. Read to the final page and
    // reject partial responses instead of skipping any item in this editor.
    for (var page = 1; ; page++) {
      if (!isActive()) throw AniListAuthorizationError();
      final data = await _query(
        query,
        variables: {'page': page},
        token: token,
        fresh: fresh,
      );
      final viewer = _node(data['Viewer']);
      if (!isActive() || viewer['id'] != viewerId) {
        throw AniListAuthorizationError();
      }
      final items = _node(_node(viewer['favourites'])['items']);
      final info = _node(items['pageInfo']);
      final more = info['hasNextPage'];
      final edges = items['edges'];
      if (more is! bool ||
          (info['currentPage'] != null && info['currentPage'] != page) ||
          edges is! List ||
          (edges.isEmpty && (more || page > 1))) {
        throw AniListFavouriteOrderUnavailable();
      }
      for (final edge in edges) {
        if (edge is! Map || edge['node'] is! Map) {
          throw AniListFavouriteOrderUnavailable();
        }
        final node = _node(edge['node']);
        final rank = edge['favouriteOrder'];
        final id = node['id'];
        if (id is! int ||
            id <= 0 ||
            !ids.add(id) ||
            (rank != null && rank is! int) ||
            kind.isMedia &&
                (node['type'] != kind.type || node['isAdult'] != false)) {
          throw AniListFavouriteOrderUnavailable();
        }
        result.add((
          item: AniListRef.fromGraphQl(kind, node),
          rank: rank as int?,
        ));
      }
      if (!more) break;
    }
    return AniListFavouriteOrder(viewerId: viewerId, kind: kind, edges: result);
  }

  /// A timed-out mutation might already have succeeded. A check-only retry
  /// must never repeat the write, and unrelated categories are always omitted.
  Future<bool> updateFavouriteOrder({
    required String token,
    required AniListFavouriteOrder original,
    required List<int> ids,
    required bool Function() isActive,
    required void Function() onSubmit,
    bool checkOnly = false,
  }) => _guardWrite(('order', original.viewerId, original.kind), () async {
    final kind = original.kind;
    final requested = List<int>.unmodifiable(ids);
    final unique = requested.toSet();
    if (kind == AniListKind.user ||
        requested.length < 2 ||
        requested.length != original.edges.length ||
        requested.length != unique.length ||
        original.edges.any(
          (e) => e.item.kind != kind || !unique.remove(e.item.id),
        )) {
      throw LocalizedArgumentError('请核对喜欢列表', 'Check your favorites.');
    }
    if (original.matches(requested)) return false;

    Future<AniListFavouriteOrder> read() => _readFavouriteOrder(
      token: token,
      viewerId: original.viewerId,
      kind: kind,
      isActive: isActive,
      details: false,
      fresh: true,
    );
    final current = await read();
    if (current.matches(requested)) return true;
    if (!current.sameSnapshot(original)) throw AniListFavouriteOrderConflict();
    if (checkOnly) return false;
    if (!isActive()) throw AniListAuthorizationError();
    final prefix = kind.name;
    onSubmit();
    final data = await _query(
      '''
        mutation UpdateFavouriteOrder(\$ids:[Int!]!, \$order:[Int!]!) {
          UpdateFavouriteOrder(${prefix}Ids:\$ids, ${prefix}Order:\$order) {
            __typename
          }
        }
      ''',
      variables: {'ids': requested, 'order': current.positions},
      token: token,
    );
    if (!isActive()) throw AniListAuthorizationError();
    _node(data['UpdateFavouriteOrder'], (
      'AniList 尚未确认排序。',
      'AniList has not confirmed this order.',
    ));
    final confirmed = await read();
    if (confirmed.matches(requested)) return true;
    if (!confirmed.sameSnapshot(original)) {
      throw AniListFavouriteOrderConflict();
    }
    return false;
  });
}
