import 'package:shiori/data/bangumi/bangumi_models.dart';
import 'package:shiori/data/bangumi_catalog.dart';

typedef RecommendationReason = ({BangumiSubject from, String tag});
typedef BangumiPick = ({
  BangumiSubject subject,
  List<RecommendationReason> reasons,
});
typedef BangumiPicks = ({List<BangumiPick> items, int unavailable});

bool _suitable(BangumiSubject s) =>
    s.type == 2 && s.id > 0 && !s.nsfw && !s.locked && s.title.isNotEmpty;

/// Guest entries carry a private flag to protect a future import. On a
/// connected account private entries require a separate opt-in on this page.
List<BangumiEntry> discoverySeeds(
  Iterable<BangumiEntry> entries, {
  bool includePrivate = false,
}) {
  final seeds = entries
      .where(
        (e) =>
            _suitable(e.subject) &&
            (includePrivate || !e.isPrivate) &&
            (e.status == BangumiStatus.completed ||
                e.status == BangumiStatus.watching) &&
            (e.rate == 0 || e.rate >= 6),
      )
      .toList();
  seeds.sort((a, b) {
    final rated = b.rate.compareTo(a.rate);
    if (rated != 0) return rated;
    final recent = b.updatedAt.compareTo(a.updatedAt);
    return recent != 0 ? recent : b.subjectId.compareTo(a.subjectId);
  });
  return seeds;
}

/// Query the same public resources as the detail screen, never a personal
/// recommendation service. Merge hits without sharing a collection with any
/// endpoint. Keep a partial result when one public lookup times out.
Future<BangumiPicks> discoveryPicks(
  BangumiCatalog catalog,
  Iterable<BangumiEntry> entries,
  Set<int> selected, {
  bool includePrivate = false,
}) async {
  final seeds = discoverySeeds(
    entries,
    includePrivate: includePrivate,
  ).where((e) => selected.contains(e.subjectId)).take(3).toList();
  final seen = entries.map((e) => e.subjectId).toSet();
  final hits = <int, BangumiPick>{};
  final weights = <int, int>{};
  int unavailable = 0;
  final results = await Future.wait(
    seeds.map((entry) async {
      try {
        return await catalog.similar(
          entry.subject,
          loadMissingTags: true,
          exclude: seen,
        );
      } catch (_) {
        return null;
      }
    }),
  );
  for (final (i, data) in results.indexed) {
    if (data == null) {
      unavailable++;
      continue;
    }
    final unique = <int>{};
    final from = seeds[i].subject;
    for (final (j, s) in data.items.take(12).indexed) {
      if (!_suitable(s) || seen.contains(s.id) || !unique.add(s.id)) continue;
      final pick = hits.putIfAbsent(
        s.id,
        () => (subject: s, reasons: <RecommendationReason>[]),
      );
      pick.reasons.add((from: from, tag: data.tags.join(' · ')));
      // Direct community recommendations outrank a broad tag fallback.
      final points = (data.tags.isEmpty ? 24 : 12) - j;
      weights[s.id] = (weights[s.id] ?? 0) + points;
    }
  }
  final items = hits.values.toList()
    ..sort((a, b) {
      final rank = weights[b.subject.id]!.compareTo(weights[a.subject.id]!);
      if (rank != 0) return rank;
      final rating = b.subject.score.compareTo(a.subject.score);
      return rating != 0 ? rating : a.subject.id.compareTo(b.subject.id);
    });
  return (items: items, unavailable: unavailable);
}
