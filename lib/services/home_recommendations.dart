import 'dart:math' as math;

import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/data/bangumi/bangumi_models.dart';
import 'package:shiori/data/bangumi/bangumi_tags.dart';
import 'package:shiori/data/bangumi_bridge.dart';
import 'package:shiori/models/anime_models.dart';

// Canonicalize only public genre names. Years, "TV", user tags, studios and
// countries otherwise swamp the much more useful genre signal.
const _genreAliases = {
  'action': '战斗',
  '动作': '战斗',
  'adventure': '冒险',
  'comedy': '喜剧',
  '搞笑': '喜剧',
  'drama': '剧情',
  'fantasy': '奇幻',
  'horror': '恐怖',
  'isekai': '异世界',
  'mecha': '机战',
  'music': '音乐',
  'mystery': '悬疑',
  'romance': '恋爱',
  '爱情': '恋爱',
  'sci-fi': '科幻',
  'slice of life': '日常',
  'sports': '运动',
  'supernatural': '超能力',
  'thriller': '惊悚',
  'school': '校园',
  'mahou shoujo': '魔法少女',
};
final _genres = {
  ...BgmTagKind.genre.tags,
  ...BgmTagKind.setting.tags,
  ...BgmTagKind.emotion.tags,
};

Set<String> _topics(Iterable<String> labels) {
  final result = <String>{};
  for (final label in labels.take(32)) {
    final word = label.trim().toLowerCase();
    final topic = _genreAliases[word] ?? word;
    if (_genres.contains(topic)) result.add(topic);
    if (result.length == 6) break;
  }
  return result;
}

final _suffix = RegExp(
  r'\s*(?:[:：—]|\b(?:\d+(?:st|nd|rd|th)\s+)?(?:season|part)\b|\bs\d{1,2}\b|第[一二三四五六七八九十\d]+[季期部]).*$',
  caseSensitive: false,
);
String _family(String title) {
  final name = title.toLowerCase().trim();
  final base = name.replaceFirst(_suffix, '').trim();
  return base.length >= 3 ? base : name;
}

String homeTitleKey(String title) => title.trim().toLowerCase();

// The English source often only has a title and track counts. Retain a
// weak word-overlap signal for these cards when the catalog is unavailable.
final _word = RegExp(r'[a-z]{4,}');
const _common = {
  'about',
  'after',
  'anime',
  'another',
  'episode',
  'episodes',
  'final',
  'first',
  'from',
  'have',
  'into',
  'movie',
  'part',
  'season',
  'second',
  'series',
  'special',
  'specials',
  'that',
  'their',
  'they',
  'this',
  'what',
  'when',
  'with',
  'your',
};
Iterable<String> _terms(String name) => _word
    .allMatches(name.toLowerCase())
    .map((match) => match[0]!)
    .where((word) => !_common.contains(word))
    .take(6);

/// A playable item with ranking features. Keep the provider's original
/// identity and routing even when an external catalog supplies genres.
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
  }) : topics = _topics([...card.genres, ...labels]),
       family = _family(card.enTitle.isEmpty ? card.jpTitle : card.enTitle);

  final AnimeCardItem card;
  final BangumiSubject? subject;
  final AniListMediaInfo? aniList;
  final bool seasonal;
  final double trend, quality;
  final String banner;
  final String family;
  final Set<String> topics;
  String get id => card.slug;

  HomeCandidate._withCard(HomeCandidate row, this.card)
    : subject = row.subject,
      aniList = row.aniList,
      seasonal = row.seasonal,
      trend = row.trend,
      quality = row.quality,
      banner = row.banner,
      topics = row.topics,
      family = row.family;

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
  static double rating(double score, int votes) {
    if (!score.isFinite || score <= 0 || score > 10) return .5;
    final n = votes.clamp(0, 100000);
    final adjusted = (n * score + 120 * 6.6) / (n + 120);
    return ((adjusted - 4.6) / 4).clamp(0.0, 1.0);
  }
}

/// Transient. This profile never becomes a search query or a cache entry.
class HomeTaste {
  HomeTaste({this.preferDub = false});
  final bool preferDub;
  final seen = <String>{};
  final _titles = <String>{};
  final _families = <String, double>{};
  final _weights = <String, double>{};
  final _termsSeen = <String, double>{};

  void record({
    required String id,
    required Iterable<String> titles,
    required Iterable<String> labels,
    required double weight,
  }) {
    if (id.isNotEmpty) seen.add(id);
    final words = <String>{};
    for (final name in titles) {
      if (name.trim().isEmpty) continue;
      _titles.add(homeTitleKey(name));
      if (weight == 0) continue;
      final family = _family(name);
      _families[family] = (_families[family] ?? 0) + weight;
      words.addAll(_terms(name));
    }
    if (weight == 0) return;
    for (final word in words) {
      _termsSeen[word] = (_termsSeen[word] ?? 0) + weight;
    }
    final topics = _topics(labels);
    for (final key in topics) {
      _weights[key] = (_weights[key] ?? 0) + weight / math.sqrt(topics.length);
    }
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
      weight: weight,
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
    );
  }

  bool known(HomeCandidate item) =>
      seen.contains(item.id) ||
      _titles.contains(homeTitleKey(item.card.enTitle)) ||
      _titles.contains(homeTitleKey(item.card.jpTitle));

  double affinity(HomeCandidate item) {
    var score = 0.0;
    for (final tag in item.topics) {
      final weight = _weights[tag] ?? 0;
      score += weight / (1 + weight.abs());
    }
    score /= math.sqrt(math.max(1, item.topics.length));
    final family = _families[item.family];
    if (family != null) {
      score += family.sign * .45;
    } else if (item.topics.isEmpty && _termsSeen.isNotEmpty) {
      var overlap = 0.0;
      for (final word in _terms(item.card.enTitle)) {
        final weight = _termsSeen[word] ?? 0;
        overlap += weight / (1 + weight.abs());
      }
      score += (overlap * .22).clamp(-.3, .3);
    }
    if (preferDub && item.card.dubCount > 0) score += .25;
    return score.clamp(-1.0, 1.0);
  }
}

/// Small, bounded, without-replacement batches. Precompute relevance once,
/// then penalize repeated franchises and topics in the visible batch.
/// One in five positions gives a less familiar title a chance.
List<HomeCandidate> pickHomeBatch(
  Iterable<HomeCandidate> pool,
  HomeTaste taste,
  math.Random random, {
  required int limit,
  Set<String> exclude = const {},
  Set<String> recent = const {},
  Set<String> older = const {},
  String? previousFirst,
  bool spotlight = false,
}) {
  final seen = <String>{};
  final options = <({HomeCandidate item, double score, double affinity})>[];
  for (final item in pool) {
    if (item.id.isEmpty ||
        exclude.contains(item.id) ||
        !seen.add(item.id) ||
        taste.known(item)) {
      continue;
    }
    final affinity = taste.affinity(item);
    final score =
        item.quality * .28 +
        item.trend * .32 +
        (item.seasonal ? .17 : 0) +
        affinity * .42 +
        random.nextDouble() * (spotlight ? .22 : .36) -
        (recent.contains(item.id)
            ? 5
            : older.contains(item.id)
            ? 2.5
            : 0);
    options.add((item: item, score: score, affinity: affinity));
  }
  final result = <HomeCandidate>[];
  final families = <String>{}, topics = <String>{};
  while (result.length < limit && options.isNotEmpty) {
    final explore = !spotlight && result.length % 5 == 4;
    var best = 0, highest = double.negativeInfinity;
    for (int i = 0; i < options.length; i++) {
      final row = options[i], item = row.item;
      if (result.isEmpty && options.length > 1 && item.id == previousFirst) {
        continue;
      }
      int overlap = 0;
      for (final tag in item.topics) {
        if (topics.contains(tag)) overlap++;
      }
      final similar = overlap / math.max(1, item.topics.length);
      var score = row.score - similar * (explore ? .5 : .18);
      if (families.contains(item.family)) score -= .85;
      if (explore && row.affinity >= 0 && row.affinity < .25) {
        score += .38 + (1 - item.trend) * .2 + (item.seasonal ? 0 : .22);
      }
      if (score > highest) {
        highest = score;
        best = i;
      }
    }
    final chosen = options.removeAt(best).item;
    result.add(chosen);
    families.add(chosen.family);
    topics.addAll(chosen.topics);
  }
  return result;
}
