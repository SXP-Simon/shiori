import 'dart:math' as math;

import 'package:shiori/data/bangumi/bangumi_models.dart';

/// Sorting order for Bangumi weekly schedule (`放送表`).
enum BangumiCalendarSort {
  /// Higher watching/rating activity first (Kazumi default).
  popularity,

  /// Higher rating score first (unrated entries last).
  rating,

  /// Chronological broadcast airtime (entries without airtime sorted by heat).
  airtime,
}

/// Result of filtering and sorting a day's Bangumi calendar entries.
typedef FilteredBangumiCalendar = ({
  List<BangumiSubject> items,
  int hiddenCount,
});

/// Combined activity metric prioritizing live `doing` (currently watching)
/// count plus rating votes and collection total.
int bangumiSubjectHeat(BangumiSubject s) {
  final doing = s.collection['doing'] ?? 0;
  final activity = math.max(doing + s.votes, s.popularity);
  return activity < 0 ? 0 : activity;
}

/// Whether [s] is a low-signal noise entry (e.g., zero activity/votes or
/// missing cover with virtually no audience). Tracked entries are never
/// considered noise.
bool isBangumiCalendarNoise(BangumiSubject s) {
  if (s.nsfw) return true;
  final doing = s.collection['doing'] ?? 0;
  if (doing == 0 && s.votes == 0 && s.popularity == 0) return true;
  if (s.coverUrl.trim().isEmpty && doing < 5 && s.votes < 5) return true;
  return false;
}

/// Filters and sorts Bangumi calendar entries with Kazumi/Animeko-inspired
/// defaults:
/// - Tracked entries (`watching`, `wish`, `onHold`) are never hidden as noise.
/// - Optionally hides `dropped`, `watched`, and zero-activity noise entries.
/// - Sorts by [sort] (defaulting to popularity instead of raw subject ID).
FilteredBangumiCalendar filterBangumiCalendarItems({
  required List<BangumiSubject> items,
  required BangumiStatus? Function(int id) statusOf,
  bool onlyFollowing = false,
  bool hideDropped = true,
  bool hideWatched = false,
  bool hideLowActivity = true,
  BangumiCalendarSort sort = BangumiCalendarSort.popularity,
  Map<int, DateTime> times = const {},
}) {
  final filtered = <BangumiSubject>[];
  var hiddenCount = 0;
  final hasActivityData = items.any((s) => bangumiSubjectHeat(s) > 0);

  for (final s in items) {
    final status = statusOf(s.id);
    if (onlyFollowing &&
        status != BangumiStatus.watching &&
        status != BangumiStatus.wish) {
      continue;
    }
    if (hideDropped && status == BangumiStatus.dropped) {
      hiddenCount++;
      continue;
    }
    if (hideWatched && status == BangumiStatus.completed) {
      hiddenCount++;
      continue;
    }
    final isTracked = status != null;
    if (hideLowActivity &&
        !onlyFollowing &&
        !isTracked &&
        (s.nsfw || (hasActivityData && isBangumiCalendarNoise(s)))) {
      hiddenCount++;
      continue;
    }
    filtered.add(s);
  }

  switch (sort) {
    case BangumiCalendarSort.popularity:
      filtered.sort(_compareByPopularity);
    case BangumiCalendarSort.rating:
      filtered.sort(_compareByRating);
    case BangumiCalendarSort.airtime:
      filtered.sort((a, b) {
        final ta = times[a.id];
        final tb = times[b.id];
        if (ta == null && tb == null) return _compareByPopularity(a, b);
        if (ta == null) return 1;
        if (tb == null) return -1;
        final cmp = ta.compareTo(tb);
        return cmp != 0 ? cmp : _compareByPopularity(a, b);
      });
  }

  return (items: filtered, hiddenCount: hiddenCount);
}

int _compareByPopularity(BangumiSubject a, BangumiSubject b) {
  final heatCmp = bangumiSubjectHeat(b).compareTo(bangumiSubjectHeat(a));
  if (heatCmp != 0) return heatCmp;
  final scoreCmp = b.score.compareTo(a.score);
  if (scoreCmp != 0) return scoreCmp;
  return a.id.compareTo(b.id);
}

int _compareByRating(BangumiSubject a, BangumiSubject b) {
  final aRated = a.score > 0 && a.votes > 0;
  final bRated = b.score > 0 && b.votes > 0;
  if (aRated != bRated) return aRated ? -1 : 1;
  final scoreCmp = b.score.compareTo(a.score);
  if (scoreCmp != 0) return scoreCmp;
  final voteCmp = b.votes.compareTo(a.votes);
  if (voteCmp != 0) return voteCmp;
  return _compareByPopularity(a, b);
}
