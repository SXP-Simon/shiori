import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:shiori/data/anilist/anilist_client.dart';
import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/l10n/localized_error.dart';

typedef AniListFavourite = ({bool selected, int? count});

/// Account-scoped changes shared by stacked routes. A response from a previous
/// login cannot update a newly bound user, even when both accounts have the
/// same favourite. Mutation locks are per object, not per screen.
class AniListSession extends ChangeNotifier {
  AniListSession(this._client);

  final AniListClient _client;
  int _epoch = 0;
  int get epoch => _epoch;
  int _listRevision = 0;
  int get listRevision => _listRevision;
  int _favouritesRevision = 0;
  int get favouritesRevision => _favouritesRevision;
  int _feedRevision = 0;
  int get feedRevision => _feedRevision;
  int _reviewRevision = 0;
  int get reviewRevision => _reviewRevision;
  int _threadRevision = 0;
  int get threadRevision => _threadRevision;

  final _favourites = <AniListKey, AniListFavourite>{};
  final _uncertainToggles = <(Enum, int)>{};
  final _likes = <AniListLikeKey, AniListLike>{};
  final _entries = <int, AniListMediaListEntry>{};
  final _deletedEntries = <int, int>{};
  final _pendingEdits = <int, Future<void>>{};
  final _replyCounts = <AniListLikeKey, int>{};
  final _reviews = <int, AniListReview>{};
  final _deletedReviews = <int>{};
  final _recommendations = <(int, int), AniListRelatedItem>{};
  final _submitted = <(int, int)>{};
  final _busy = <Object>{};
  int _clock = 0;
  final _changedAt = <Object, int>{};

  void reset() {
    _epoch++;
    _favourites.clear();
    _uncertainToggles.clear();
    _entries.clear();
    _deletedEntries.clear();
    _pendingEdits.clear();
    _likes.clear();
    _replyCounts.clear();
    _reviews.clear();
    _deletedReviews.clear();
    _recommendations.clear();
    _submitted.clear();
    _busy.clear();
    _changedAt.clear();
    notifyListeners();
  }

  @override
  void dispose() {
    _epoch++;
    super.dispose();
  }

  /// A mutation is reflected immediately on already-open screens. A new
  /// response started afterwards can supersede that state, e.g. when someone
  /// changes a favourite in the browser. Never let a slower, older read win.
  Future<T> refreshFrom<T>(Future<T> response) async {
    final epoch = _epoch;
    final ticket = ++_clock;
    final value = await response;
    if (epoch != _epoch || _changedAt.isEmpty) return value;
    bool dirty = false;

    bool accepts(Object key) =>
        _changedAt.containsKey(key) &&
        !_busy.contains(key) &&
        _changedAt[key]! < ticket;

    void readFavourite(AniListRef ref) {
      if (!accepts(ref.key)) return;
      _changedAt[ref.key] = ticket;
      final before = _favourites[ref.key];
      final after = (selected: ref.isFavourite, count: ref.favourites);
      if (before == after) return;
      _favourites[ref.key] = after;
      if (before?.selected != after.selected) _favouritesRevision++;
      dirty = true;
    }

    void readPost(AniListActivityItem post) {
      final key = (post.likeType, post.id);
      if (accepts(key)) {
        _changedAt[key] = ticket;
        final like = (isLiked: post.isLiked, likeCount: post.likeCount);
        if (_likes.containsKey(key) && _likes[key] != like) {
          _likes[key] = like;
          dirty = true;
        }
        if (_replyCounts.containsKey(key) &&
            _replyCounts[key] != post.replyCount) {
          _replyCounts[key] = post.replyCount;
          dirty = true;
        }
      }
      for (final child in post.children) {
        readPost(child);
      }
    }

    if (value is AniListProfile) readFavourite(value.ref);
    if (value is AniListMediaInfo) readFavourite(value.ref);
    if (value is AniListActivityItem) readPost(value);
    if (value is AniListPage<AniListActivityItem>) {
      for (final post in value.items) {
        readPost(post);
      }
    }
    if (dirty) notifyListeners();
    return value;
  }

  AniListFavourite favourite(AniListRef ref) =>
      _favourites[ref.key] ??
      (selected: ref.isFavourite, count: ref.favourites);
  AniListLike reaction(AniListActivityItem post) =>
      _likes[(post.likeType, post.id)] ??
      (isLiked: post.isLiked, likeCount: post.likeCount);
  // A removal only invalidates the old list entry. Re-adding the same
  // series on AniList creates a different entry with its own privacy settings.
  bool wasRemoved(int entryId) => _deletedEntries.containsKey(entryId);
  bool removedTitle(int mediaId) => _deletedEntries.containsValue(mediaId);

  /// Only a fresh, full editor read can break an updatedAt tie. AniList
  /// timestamps have second precision and a score-format switch can change
  /// the native score without ever changing the entry timestamp.
  Future<AniListMediaInfo?> fetchEntryForEdit({
    required String token,
    required AniListListItem item,
    required bool Function() isCurrent,
  }) async {
    final epoch = _epoch;
    final revision = _listRevision;
    final id = item.mediaId;
    final cached = _pendingEdits.containsKey(id) ? null : _entries[id];
    final media = await _client.fetchEntryMedia(token: token, item: item);
    if (epoch != _epoch || !isCurrent()) return null;
    final fresh = media.mediaListEntry;
    if (cached != null &&
        fresh != null &&
        fresh.id == cached.id &&
        fresh.updatedAt > 0 &&
        fresh.updatedAt >= cached.updatedAt &&
        revision == _listRevision &&
        !_pendingEdits.containsKey(id) &&
        identical(_entries[id], cached)) {
      // Preserve the overlay for older pages, without triggering a new
      // collection request or reintroducing entries removed during the read.
      _entries[id] = fresh;
      notifyListeners();
    }
    return media;
  }

  AniListMediaListEntry? entry(AniListMediaInfo media) {
    final saved = _entries[media.id];
    final current = media.mediaListEntry;
    if (current == null || wasRemoved(current.id)) return saved;
    if (saved == null ||
        current.id != saved.id ||
        current.updatedAt > saved.updatedAt) {
      return current;
    }
    return saved;
  }

  AniListListItem? listItem(AniListListItem row) {
    final saved = _entries[row.mediaId];
    if (!wasRemoved(row.entryId) &&
        (saved == null ||
            row.entryId != saved.id ||
            row.updatedAt > saved.updatedAt)) {
      return row;
    }
    if (saved == null) return null;
    return AniListListItem(
      entryId: saved.id,
      mediaId: row.mediaId,
      kind: row.kind,
      title: row.title,
      coverUrl: row.coverUrl,
      siteUrl: row.siteUrl,
      totalEpisodes: row.totalEpisodes,
      totalVolumes: row.totalVolumes,
      progress: saved.progress,
      progressVolumes: saved.progressVolumes,
      hiddenFromStatusLists: saved.hiddenFromStatusLists,
      priority: saved.priority,
      customLists: saved.customLists,
      status: saved.status,
      score: saved.score,
      viewerScore: saved.viewerScore,
      isPrivate: saved.isPrivate,
      updatedAt: saved.updatedAt,
    );
  }

  int replyCount(AniListActivityItem post) =>
      _replyCounts[(post.likeType, post.id)] ?? post.replyCount;
  AniListReview review(AniListReview value) => _reviews[value.id] ?? value;
  bool isReviewDeleted(int id) => _deletedReviews.contains(id);
  bool isDeletingReview(int id) => _busy.contains(('review', id));
  AniListRelatedItem recommendation(int mediaId, AniListRelatedItem item) =>
      _recommendations[(mediaId, item.id)] ?? item;

  void recordReply(AniListActivityItem post, int epoch, {int delta = 1}) {
    if (epoch != _epoch) return;
    _changedAt[(post.likeType, post.id)] = ++_clock;
    _replyCounts[(post.likeType, post.id)] = (replyCount(post) + delta).clamp(
      0,
      0x7fffffff,
    );
    notifyListeners();
  }

  void threadsChanged(int epoch) {
    if (epoch != _epoch) return;
    _threadRevision++;
    notifyListeners();
  }

  void recordReview(AniListReview value, int epoch, {bool edited = false}) {
    if (epoch != _epoch || isReviewDeleted(value.id)) return;
    _reviews[value.id] = value;
    if (edited) _reviewRevision++;
    notifyListeners();
  }

  // A stale page or a delayed vote must not restore a confirmed deletion.
  Future<void> deleteReview({
    required String token,
    required int viewerId,
    required AniListReview review,
    required bool Function() isCurrent,
  }) => _once(('review', review.id), (epoch) async {
    if (isReviewDeleted(review.id)) return;
    await _client.deleteReview(
      token: token,
      viewerId: viewerId,
      review: review,
      isCurrent: () => epoch == _epoch && isCurrent(),
    );
    if (_epoch != epoch) return;
    _reviews.remove(review.id);
    _deletedReviews.add(review.id);
    _reviewRevision++;
  });

  /// An addition can take a while to appear in AniList's ranked connection.
  /// Overlay only successful submissions, never ordinary upvotes or matches.
  List<AniListRelatedItem> submissions(int mediaId) => [
    for (final key in _submitted.toList().reversed)
      if (key.$1 == mediaId) _recommendations[key]!,
  ];

  List<AniListRelatedItem> recommended(AniListMediaInfo media) {
    final remote = media.recommendations;
    if (_submitted.isEmpty) return remote;
    final ids = remote.map((item) => item.id).toSet();
    return [
      for (final item in submissions(media.id))
        if (!ids.contains(item.id)) item,
      ...remote,
    ];
  }

  void recordRecommendation(
    int mediaId,
    AniListRelatedItem value,
    int epoch, {
    bool submitted = false,
  }) {
    if (epoch != _epoch || value.id <= 0 || value.id == mediaId) return;
    final key = (mediaId, value.id);
    _recommendations[key] = value;
    if (submitted) {
      _submitted.add(key);
    } else if (value.userRating != 'RATE_UP') {
      _submitted.remove(key);
    }
    notifyListeners();
  }

  bool isBusy(Object key) => _busy.contains(key);

  Future<void> _once(Object key, Future<void> Function(int) action) async {
    if (!_busy.add(key)) return;
    final current = _epoch;
    notifyListeners();
    try {
      await action(current);
    } finally {
      if (current == _epoch) {
        _busy.remove(key);
        notifyListeners();
      }
    }
  }

  bool needsFavouriteCheck(AniListKey key) => _uncertainToggles.contains(key);

  void _recordFavourite(AniListKey key, AniListFavourite value) {
    _uncertainToggles.remove(key);
    _changedAt[key] = ++_clock;
    _favourites[key] = value;
    _favouritesRevision++;
  }

  Future<void> toggleFavourite(String token, AniListRef ref) => _once(ref.key, (
    current,
  ) async {
    if (token.trim().isEmpty ||
        ref.favouriteBlocked ||
        ref.id <= 0 ||
        ref.kind == AniListKind.user) {
      throw LocalizedStateError(
        '当前无法喜欢此条目',
        'This item cannot be added to favorites right now',
      );
    }
    var before = favourite(ref);
    // A missing receipt does not mean the toggle failed. Only recheck
    // on a new tap, and never reverse a change the server already made.
    if (needsFavouriteCheck(ref.key)) {
      final latest = await _client.fetchFavouriteState(
        token: token,
        kind: ref.kind,
        id: ref.id,
      );
      if (current != _epoch) return;
      if (latest.selected != before.selected) {
        _recordFavourite(ref.key, latest);
        return;
      }
      before = latest;
    }
    try {
      await _client.toggleFavourite(token: token, kind: ref.kind, id: ref.id);
    } catch (_) {
      if (current == _epoch) _uncertainToggles.add(ref.key);
      rethrow;
    }
    if (current != _epoch) return;
    final count = before.count;
    _recordFavourite(ref.key, (
      selected: !before.selected,
      count: count == null
          ? null
          : (count + (before.selected ? -1 : 1)).clamp(0, 0x7fffffff),
    ));
  });

  void favouritesReordered(int epoch) {
    if (epoch != _epoch) return;
    _favouritesRevision++;
    notifyListeners();
  }

  Future<void> toggleLike(String token, AniListActivityItem post) =>
      _once((post.likeType, post.id), (current) async {
        if (token.trim().isEmpty || post.id <= 0) {
          throw LocalizedStateError(
            '请先授权 AniList',
            'Connect your AniList account first',
          );
        }
        final key = (post.likeType, post.id);
        AniListLike? result;
        if (_uncertainToggles.contains(key)) {
          final latest = await _client.fetchLikeState(token: token, key: key);
          if (current != _epoch) return;
          if (latest.isLiked != reaction(post).isLiked) result = latest;
        }
        if (result == null) {
          // Until a receipt arrives the server may already have toggled it.
          _uncertainToggles.add(key);
          result = await _client.toggleLike(
            token: token,
            type: post.likeType,
            id: post.id,
          );
        }
        if (current == _epoch) {
          _uncertainToggles.remove(key);
          _changedAt[key] = ++_clock;
          _likes[key] = result;
        }
      });

  // Preserve the order of a save, an automatic progress update and a delete
  // for one title without blocking work on unrelated titles or a new account.
  Future<T> editEntry<T>(int mediaId, Future<T> Function() action) async {
    final account = _epoch;
    final previous = _pendingEdits[mediaId];
    final done = Completer<void>();
    _pendingEdits[mediaId] = done.future;
    try {
      if (previous != null) await previous;
      if (_epoch != account) {
        throw LocalizedStateError(
          '账号已变更，请重新打开',
          'Your account changed. Reopen this page.',
        );
      }
      return await action();
    } finally {
      if (identical(_pendingEdits[mediaId], done.future)) {
        _pendingEdits.remove(mediaId);
      }
      done.complete();
    }
  }

  void recordEntry(int id, AniListMediaListEntry entry, int epoch) {
    if (epoch != _epoch) return;
    _entries[id] = entry;
    _deletedEntries.remove(entry.id);
    _listRevision++;
    notifyListeners();
  }

  void recordDeletion(AniListMediaListEntry entry, int epoch) {
    if (epoch != _epoch) return;
    _deletedEntries[entry.id] = entry.mediaId;
    if (_entries[entry.mediaId]?.id == entry.id) {
      _entries.remove(entry.mediaId);
    }
    _listRevision++;
    notifyListeners();
  }

  void posted(int epoch) => activitiesChanged(epoch);

  void activitiesChanged(int epoch) {
    if (epoch != _epoch) return;
    _feedRevision++;
    notifyListeners();
  }
}
