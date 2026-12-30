import 'dart:async';

import 'package:shiori/data/bangumi_catalog.dart';
import 'package:shiori/data/nine_anime/nine_anime_client.dart';
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/state/bangumi_session.dart';

final homeDay = DateTime.utc(2026, 10, 5);

AnimeCardItem homeCard(
  int id, {
  String? title,
  String jp = '',
  List<String> genres = const [],
  int dub = 0,
  String meta = '',
}) => AnimeCardItem(
  slug: 'show-$id',
  enTitle: title ?? 'Show $id',
  jpTitle: jp,
  posterUrl: '',
  infoUrl: 'https://9anime.ms/info/show-$id',
  genres: genres,
  subCount: 2,
  dubCount: dub,
  meta: meta,
);

WatchProgress homeHistory(
  AnimeCardItem card, {
  int seconds = 120,
  int position = 0,
  Set<int> episodes = const {1},
  ViewingMode mode = ViewingMode.english,
}) => WatchProgress(
  slug: card.slug,
  enTitle: card.enTitle,
  jpTitle: card.jpTitle,
  infoUrl: card.infoUrl,
  posterUrl: card.posterUrl,
  genres: card.genres,
  episodeNumber: 1,
  episodeWatchUrl: 'watch',
  positionSeconds: position,
  durationSeconds: 1440,
  audio: AudioTrack.sub,
  watchedSeconds: seconds,
  watchedEpisodes: episodes,
  updatedAtMs: 0,
  viewingMode: mode,
);

BangumiSubject homeSubject(
  int id, {
  String date = '2026-10-04',
  bool nsfw = false,
  bool locked = false,
  int type = 2,
  List<String> tags = const [],
  String? title,
}) => BangumiSubject(
  id: id,
  type: type,
  name: title ?? 'Series $id',
  date: date,
  score: 7,
  votes: 400,
  nsfw: nsfw,
  locked: locked,
  metaTags: tags,
);

HomeFeed homeFeed({int start = 25, int count = 24}) => HomeFeed(
  featured: [homeCard(start)],
  fresh: List.generate(count, (i) => homeCard(start + i, dub: i % 2)),
  topWeek: [homeCard(start + 1), homeCard(start + 2)],
  topAll: [homeCard(start + 2), homeCard(start + 3)],
);

class HomeSource extends NineAnimeClient {
  HomeFeed feed = homeFeed();
  List<AnimeCardItem> rows = List.generate(24, homeCard);
  Completer<List<AnimeCardItem>>? gate;
  Completer<HomeFeed>? homeGate;
  final requests = <BrowseFilter>[];
  @override
  Future<HomeFeed> fetchHome() async => homeGate?.future ?? feed;

  @override
  Future<List<AnimeCardItem>> browse(BrowseFilter filter) async {
    requests.add(filter);
    return gate?.future ?? rows;
  }
}

class HomeBangumi extends BangumiClient {
  List<BangumiSubject> rows = List.generate(20, (i) => homeSubject(i + 1));
  List<BangumiSubject> chart = [homeSubject(8), homeSubject(7)];
  List<BangumiSubject> archive = List.generate(
    24,
    (i) => homeSubject(100 + i, date: '2004-10-01'),
  );
  Completer<BangumiPage<BangumiSubject>>? gate, next;
  final searches = <({String keyword, String sort, List<String> dates})>[];
  final pages = <int>[];
  int trends = 0;
  @override
  Future<Map<int, List<BangumiSubject>>> calendar() async => {
    homeDay.weekday: rows,
  };

  @override
  Future<BangumiPage<BangumiSubject>> trending({
    int offset = 0,
    int limit = 20,
  }) async {
    trends++;
    return BangumiPage(items: chart);
  }

  @override
  Future<BangumiPage<BangumiSubject>> browse({
    String sort = 'rank',
    int? year,
    int? month,
    int? category,
    int type = 2,
    int offset = 0,
    int limit = 24,
  }) async {
    pages.add(offset);
    return next?.future ??
        BangumiPage(items: archive, offset: offset, limit: 24);
  }

  @override
  Future<BangumiPage<BangumiSubject>> search(
    String keyword, {
    String sort = 'match',
    List<String> tags = const [],
    List<String> airDates = const [],
    List<String> metaTags = const [],
    List<String> rating = const [],
    List<String> ratingCount = const [],
    List<String> rank = const [],
    bool? nsfw,
    int type = 2,
    int offset = 0,
    int limit = 20,
  }) async {
    searches.add((keyword: keyword, sort: sort, dates: airDates));
    return gate?.future ?? BangumiPage(items: rows);
  }
}

class HomeSession extends BangumiSession {
  HomeSession({super.client, this.signed = false, this.rows = const []});
  bool signed;
  List<BangumiEntry> rows;
  @override
  BangumiUser? get viewer => signed ? const BangumiUser(id: 1) : null;
  @override
  List<BangumiEntry> entriesFor(int type) => rows;
}

class HomeCache extends PublicCatalogCache {
  @override
  Future<Map<String, dynamic>?> read(int id) async => null;
  @override
  Future<void> write(int id, Map<String, dynamic> value) async {}
}
