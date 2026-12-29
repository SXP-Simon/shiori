import 'dart:math' as math;

import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/data/bangumi/bangumi_models.dart';
import 'package:shiori/data/bangumi_bridge.dart';
import 'package:shiori/models/anime_models.dart';
import 'package:shiori_recommend/shiori_recommend.dart';

String homeTitleKey(String title) => AnimeTaxonomy.titleKey(title);

/// A playable item paired with its host-agnostic [RecommendCandidate] features.
/// Keep the provider's original identity and routing even when an external
/// catalog supplies genres.
class HomeCandidate {
  HomeCandidate(
    this.card, {
    this.subject,
    this.aniList,
    this.seasonal = false,
    this.trend = 0,
    this.quality = .5,
    this.banner = '',
    Iterable<String> labels = const [],
    String? format,
    int? releaseYear,
    Iterable<String> studios = const [],
  }) : facets = AnimeTaxonomy.extract(
         labels: [
           ...card.genres,
           ...?subject?.metaTags,
           ...?subject?.tags,
           ...?aniList?.genres,
           ...?aniList?.recommendationTags,
           ...labels,
         ],
         format: format ?? aniList?.format ?? subject?.platform,
         year:
             releaseYear ??
             aniList?.seasonYear ??
             (subject != null && subject.year > 0 ? subject.year : null),
         studios: [...?aniList?.studios, ...studios],
       ),
       family = AnimeTaxonomy.familyOf(
         card.enTitle.isEmpty ? card.jpTitle : card.enTitle,
       ),
       releaseYear =
           releaseYear ??
           aniList?.seasonYear ??
           (subject != null && subject.year > 0 ? subject.year : null) {
    topics = {
      for (final facet in facets)
        if (facet.kind == FacetKind.genre ||
            facet.kind == FacetKind.setting ||
            facet.kind == FacetKind.mood)
          facet.id,
    };
  }

  final AnimeCardItem card;
  final BangumiSubject? subject;
  final AniListMediaInfo? aniList;
  final bool seasonal;
  final double trend, quality;
  final String banner;
  final String family;
  final Set<FacetKey> facets;
  final int? releaseYear;
  String get id => card.slug;

  /// Core topical facets (genre, setting, mood) excluding format/era/studio.
  late final Set<String> topics;

  late final RecommendCandidate candidate = RecommendCandidate(
    id: id,
    titles: [card.enTitle, card.jpTitle],
    facets: facets,
    family: family,
    quality: quality,
    trend: trend,
    seasonal: seasonal,
    hasDub: card.dubCount > 0,
    releaseYear: releaseYear,
  );

  HomeCandidate._withCard(HomeCandidate row, this.card)
    : subject = row.subject,
      aniList = row.aniList,
      seasonal = row.seasonal,
      trend = row.trend,
      quality = row.quality,
      banner = row.banner,
      facets = row.facets,
      family = row.family,
      releaseYear = row.releaseYear {
    topics = row.topics;
  }

  /// Prefer the individual chart's artwork and ranking for the same source
  /// ID while retaining resolved titles and recommendation features.
  HomeCandidate withChartCard(AnimeCardItem item) =>
      item.slug != id || identical(item, card)
      ? this
      : HomeCandidate._withCard(this, item);

  /// Merge track counts for one source title. Release rows may lag each other
  /// or omit one track. Preserve the featured artwork, routing and ranking.
  HomeCandidate withReleaseTracks(AnimeCardItem item) {
    if (item.slug != id ||
        (item.subCount <= card.subCount && item.dubCount <= card.dubCount)) {
      return this;
    }
    return HomeCandidate._withCard(
      this,
      AnimeCardItem(
        slug: card.slug,
        infoUrl: card.infoUrl,
        enTitle: card.enTitle,
        jpTitle: card.jpTitle,
        posterUrl: card.posterUrl,
        backdropUrl: card.backdropUrl,
        latestEp: card.latestEp,
        subCount: math.max(card.subCount, item.subCount),
        dubCount: math.max(card.dubCount, item.dubCount),
        meta: card.meta,
        genres: card.genres,
        rank: card.rank,
        directWatchUrl: card.directWatchUrl,
        ref: card.ref,
        bangumiType: card.bangumiType,
      ),
    );
  }

  // Shrink small samples towards the prior. A single early ten-star
  // rating should not consistently outrank a well-reviewed series.
  static double rating(double score, int votes) =>
      RecommendCandidate.bayesianRating(score, votes);
}

/// Transient seed adapter backed by `shiori_recommend`'s [TasteSeedProfile].
/// Never serialized or transmitted over the network.
class HomeTaste {
  HomeTaste({this.preferDub = false, DateTime? now})
    : _now = now ?? DateTime.now(),
      profile = TasteSeedProfile(preferDub: preferDub);

  final bool preferDub;
  final DateTime _now;
  final TasteSeedProfile profile;
  Set<String> get seen => profile.knownIds;

  void record({
    required String id,
    required Iterable<String> titles,
    required Iterable<String> labels,
    required double weight,
    String? format,
    int? year,
    Iterable<String> studios = const [],
    DateTime? updatedAt,
  }) {
    final facets = weight == 0
        ? const <FacetKey>{}
        : AnimeTaxonomy.extract(
            labels: labels,
            format: format,
            year: year,
            studios: studios,
          );
    profile.recordItem(
      id: id,
      titles: titles,
      facets: facets,
      weight: weight,
      updatedAt: updatedAt,
      now: _now,
    );
  }

  void collection(BangumiEntry entry) {
    final show = entry.subject;
    if (show.type != 2 || show.locked || show.nsfw) return;
    final weight = switch (entry.status) {
      BangumiStatus.dropped => -2.0,
      _ when entry.rate > 0 && entry.rate <= 4 => -1.5,
      _ when entry.rate >= 8 => 2.5,
      BangumiStatus.watching || BangumiStatus.completed => 1.5,
      BangumiStatus.wish => .6,
      _ => 0.0,
    };
    record(
      id: show.slug,
      titles: [show.name, show.nameCn],
      labels: [...show.metaTags, ...show.tags],
      format: show.platform,
      year: show.year > 0 ? show.year : null,
      weight: weight,
      updatedAt: entry.updatedAt > 0
          ? DateTime.fromMillisecondsSinceEpoch(entry.updatedAt * 1000)
          : null,
    );
  }

  void history(WatchProgress item, {Iterable<String> labels = const []}) {
    // Opening a player briefly is not a positive preference.
    final engaged =
        item.watchedSeconds >= 90 ||
        item.positionSeconds >= 180 ||
        item.watchedEpisodes.length > 1;
    record(
      id: item.slug,
      titles: [item.enTitle, item.jpTitle],
      labels: [...item.genres, ...labels],
      weight: !engaged
          ? 0
          : item.watchedEpisodes.length > 2
          ? 2
          : 1,
      updatedAt: item.updatedAtMs > 0
          ? DateTime.fromMillisecondsSinceEpoch(item.updatedAtMs)
          : null,
    );
  }

  bool known(HomeCandidate item) => profile.isKnown(
    id: item.id,
    titles: [item.card.enTitle, item.card.jpTitle],
  );

  double affinity(HomeCandidate item) {
    final vitalities = RecommendationEngine.evaluateVitalities(
      profile: profile,
      now: _now,
    );
    final breakdown = RecommendationEngine.scoreCandidate(
      item.candidate,
      profile: profile,
      vitalities: vitalities,
      flavor: RecommendationFlavor.balanced,
    );
    const scale = 0.34 * 1.45;
    return (breakdown.affinityScore / scale).clamp(-1.0, 1.0);
  }
}

/// Ranks a bounded, without-replacement batch through `shiori_recommend` and
/// keeps each item's compositional [ScoreBreakdown] for explanation UI.
List<({HomeCandidate item, ScoreBreakdown breakdown})> rankHomeBatch(
  Iterable<HomeCandidate> pool,
  HomeTaste taste,
  math.Random random, {
  TasteLedger? ledger,
  RecommendationFlavor flavor = RecommendationFlavor.balanced,
  DateTime? now,
  required int limit,
  Set<String> exclude = const {},
  Set<String> recent = const {},
  Set<String> older = const {},
  String? previousFirst,
  bool spotlight = false,
}) {
  final byId = <String, HomeCandidate>{};
  final candidates = <RecommendCandidate>[];
  for (final item in pool) {
    if (item.id.isEmpty || byId.containsKey(item.id)) continue;
    byId[item.id] = item;
    candidates.add(item.candidate);
  }
  final picks = RecommendationEngine.rankBatch(
    candidates,
    taste.profile,
    random,
    ledger: ledger,
    flavor: flavor,
    now: now ?? taste._now,
    limit: limit,
    exclude: exclude,
    recent: recent,
    older: older,
    previousFirst: previousFirst,
    spotlight: spotlight,
  );
  return [
    for (final pick in picks)
      if (byId[pick.candidate.id] case final item?)
        (item: item, breakdown: pick.breakdown),
  ];
}

/// Small, bounded, without-replacement batches delegating to [rankHomeBatch].
List<HomeCandidate> pickHomeBatch(
  Iterable<HomeCandidate> pool,
  HomeTaste taste,
  math.Random random, {
  TasteLedger? ledger,
  RecommendationFlavor flavor = RecommendationFlavor.balanced,
  DateTime? now,
  required int limit,
  Set<String> exclude = const {},
  Set<String> recent = const {},
  Set<String> older = const {},
  String? previousFirst,
  bool spotlight = false,
}) => [
  for (final pick in rankHomeBatch(
    pool,
    taste,
    random,
    ledger: ledger,
    flavor: flavor,
    now: now,
    limit: limit,
    exclude: exclude,
    recent: recent,
    older: older,
    previousFirst: previousFirst,
    spotlight: spotlight,
  ))
    pick.item,
];
