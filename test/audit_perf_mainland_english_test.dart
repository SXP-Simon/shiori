import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/data/anilist/anilist_client.dart';
import 'package:shiori/data/anilist/anilist_match.dart';
import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/data/bangumi_bridge.dart';
import 'package:shiori/data/bangumi_catalog.dart';
import 'package:shiori/data/nine_anime/nine_anime_client.dart';
import 'package:shiori/data/sources/source_http.dart';
import 'package:shiori/data/sources/source_library.dart';
import 'package:shiori/data/title_index.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/state/bangumi_session.dart';
import 'package:shiori/ui/bangumi/browse.dart';
import 'package:shiori/ui/bangumi/source_panel.dart';
import 'package:shiori/ui/screens/discover_screen.dart';
import 'package:shiori/ui/screens/schedule_screen.dart';
import 'package:shiori/ui/sources/source_settings.dart';
import 'package:shiori_ui/shiori_ui.dart';

const _sampleTsv =
    '400602\t154587\t52991\t20230929\ttv\t\t\t\t葬送的芙莉莲\t葬送のフリーレン\tFrieren: Beyond Journey\'s End\t葬送的芙莉蓮\n'
    '425998\t171018\t58514\t20261004\ttv\t\t\t\t迷宫饭 第二季\tダンジョン飯 第2期\tDelicious in Dungeon Season 2\t迷宮飯 第二季\n'
    '395491\t153518\t52701\t20240104\ttv\t\t\t\t迷宫饭\tダンジョン飯\t\t迷宮飯\n';

class _RecordingAniListClient extends AniListClient {
  int browseCalls = 0;
  int fetchCalls = 0;
  int? lastFetchId;
  int? lastFetchMalId;
  bool failSeasonal = false;

  @override
  Future<AniListMediaInfo?> fetchMedia({
    int? id,
    int? malId,
    String? search,
    String? token,
    bool includeRichDetails = false,
    bool includeRecommendations = false,
  }) async {
    fetchCalls++;
    lastFetchId = id;
    lastFetchMalId = malId;
    if (id == 154587 || malId == 52991) {
      return const AniListMediaInfo(
        id: 154587,
        idMal: 52991,
        siteUrl: 'https://anilist.co/anime/154587',
        englishTitle: "Frieren: Beyond Journey's End",
        romajiTitle: 'Sousou no Frieren',
        nativeTitle: '葬送のフリーレン',
        format: 'TV',
        seasonYear: 2023,
      );
    }
    if (id == 153518) {
      return const AniListMediaInfo(
        id: 153518,
        idMal: 52701,
        siteUrl: 'https://anilist.co/anime/153518',
        englishTitle: 'Delicious in Dungeon',
        romajiTitle: 'Dungeon Meshi',
        nativeTitle: 'ダンジョン飯',
        format: 'TV',
        seasonYear: 2024,
      );
    }
    return null;
  }

  @override
  Future<AniListPage<AniListMediaInfo>> browseMedia({
    required AniListKind kind,
    String? search,
    String? genre,
    String? tag,
    String? season,
    int? seasonYear,
    String? format,
    String? status,
    String? country,
    String sort = 'POPULARITY_DESC',
    bool? isAdult,
    int page = 1,
    int perPage = 24,
    String? token,
  }) async {
    browseCalls++;
    return const AniListPage([], hasNext: false);
  }

  @override
  Future<List<AniListMediaInfo>> browseAnime({
    String? search,
    String? genre,
    String? season,
    int? seasonYear,
    String? format,
    String? status,
    String sort = 'POPULARITY_DESC',
    int page = 1,
    int perPage = 24,
    String? token,
  }) async {
    if (failSeasonal) throw StateError('HTTP 429 rate limited');
    return const [];
  }
}

class _BridgedNineAnimeClient extends NineAnimeClient {
  final queries = <String>[];

  @override
  Future<List<AnimeCardItem>> search(String keyword, {int page = 1}) async {
    queries.add(keyword);
    if (keyword.toLowerCase().contains('frieren')) {
      return const [
        AnimeCardItem(
          slug: 'frieren',
          infoUrl: 'https://9anime.ms/info/frieren',
          enTitle: "Frieren: Beyond Journey's End",
          jpTitle: '葬送のフリーレン',
          posterUrl: '',
        ),
      ];
    }
    if (keyword.toLowerCase().contains('delicious in dungeon')) {
      return const [
        AnimeCardItem(
          slug: 'delicious-in-dungeon',
          infoUrl: 'https://9anime.ms/info/delicious-in-dungeon',
          enTitle: 'Delicious in Dungeon',
          jpTitle: 'ダンジョン飯',
          posterUrl: '',
        ),
      ];
    }
    return const [];
  }

  @override
  Future<List<ScheduleEntry>> fetchSchedule(DateTime date) async => const [];
}

class _MemCatalogCache extends PublicCatalogCache {
  @override
  Future<BangumiJson?> read(int id) async => null;

  @override
  Future<void> write(int id, BangumiJson data) async {}
}

class _CountingBangumiClient extends BangumiClient {
  int commentCalls = 0;
  final List<List<String>> ratingCountQueries = [];

  @override
  Future<BangumiSubject> subject(int id) async => const BangumiSubject(
    id: 400602,
    name: '葬送のフリーレン',
    nameCn: '葬送的芙莉莲',
    score: 8.9,
  );

  @override
  Future<List<BangumiEpisode>> episodes(int subjectId, {int? type}) async =>
      const [
        BangumiEpisode(
          id: 1001,
          subjectId: 400602,
          ep: 1,
          sort: 1,
          name: 'The Journey Begins',
          nameCn: '冒险的终点',
        ),
      ];

  @override
  Future<List<BangumiPost>> episodeComments(int episodeId) async {
    commentCalls++;
    return const [
      BangumiPost(
        id: 1,
        content: '这一集太神了',
        user: BangumiUser(id: 7, username: 'alice', nickname: 'Alice'),
        createdAt: 1790812800,
        siteUrl: 'https://bgm.tv/ep/1001#post_1',
      ),
    ];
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
    ratingCountQueries.add(List.of(ratingCount));
    return const BangumiPage(items: [], total: 0);
  }

  @override
  Future<BangumiPage<BangumiSubject>> trending({
    int offset = 0,
    int limit = 20,
  }) async => const BangumiPage(items: [], total: 0);

  @override
  Future<BangumiPage<BangumiSubject>> browse({
    String sort = 'rank',
    int type = 2,
    int? category,
    int? year,
    int? month,
    int offset = 0,
    int limit = 20,
  }) async => const BangumiPage(items: [], total: 0);
}

class _MirrorFailoverReader implements SourceReader {
  final requested = <String>[];

  @override
  Future<SourceDocument> read(SourceRequest request, CancelToken cancel) async {
    final url = request.uri.toString();
    requested.add(url);
    if (request.uri.host == 'raw.githubusercontent.com') {
      throw const SourceFailure(SourceIssue.timeout);
    }
    if (url == kazumiCdnDirectory) {
      return SourceDocument(
        request.uri,
        '[{"name":"DemoMirror","version":"1.0"}]',
      );
    }
    if (url.endsWith('/DemoMirror.json')) {
      return SourceDocument(
        request.uri,
        '{"api":"5","name":"DemoMirror","version":"1.0","baseURL":"https://demomirror.example/","searchURL":"https://demomirror.example/search?q=@keyword","searchList":"//li","searchName":".//a","searchResult":".//a","chapterRoads":"//ul","chapterResult":"//a"}',
      );
    }
    throw const SourceFailure(SourceIssue.network);
  }

  @override
  Future<void> checkMedia(Uri url, CancelToken cancel) async {}

  @override
  void close() {}
}

Widget _host(Widget child) => MaterialApp(
  locale: AppLanguage.zh.locale,
  supportedLocales: AppLanguage.supportedLocales,
  localizationsDelegates: AppLanguage.localizationsDelegates,
  theme: buildNouveauTheme(BotanicalPalette.defaultPalette, Brightness.light),
  home: Scaffold(body: child),
);

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({'shiori_app_language_v1': 'zh'});
  });

  test(
    'aniListSourceQuery resolves malId locally via TitleIndex while keeping title-only queries authoritative',
    () async {
      final index = TitleIndex(load: () async => _sampleTsv);
      final client = _RecordingAniListClient();

      // Case 1: MAL ID maps to AniList ID locally in O(1).
      final byMal = aniListSourceQuery(
        detail: const AnimeDetail(
          slug: 'frieren',
          infoUrl: 'https://9anime.ms/info/frieren',
          enTitle: "Frieren: Beyond Journey's End",
          jpTitle: '葬送のフリーレン',
          posterUrl: '',
          malId: 52991,
          episodes: [],
        ),
      );
      final media1 = await byMal.fetch(client, index: index);
      expect(media1?.id, 154587);
      expect(client.lastFetchId, 154587);
      expect(client.lastFetchMalId, isNull);
      expect(client.browseCalls, 0);

      // Case 2: Title-only source must NOT trust local TitleIndex alone;
      // it still verifies uniqueness against AniList's browseMedia.
      final byTitle = aniListSourceQuery(
        detail: const AnimeDetail(
          slug: 'frieren',
          infoUrl: 'https://9anime.ms/info/frieren',
          enTitle: "Frieren: Beyond Journey's End",
          jpTitle: '葬送のフリーレン',
          posterUrl: '',
          year: '2023',
          episodes: [],
        ),
      );
      final media2 = await byTitle.fetch(client, index: index);
      expect(media2, isNull);
      expect(client.browseCalls, 1);
    },
  );

  testWidgets(
    'DiscoverScreen bridges CJK query to English title via local TitleIndex',
    (t) async {
      final nine = _BridgedNineAnimeClient();
      final app = AppController(
        client: nine,
        titleIndex: TitleIndex(load: () async => _sampleTsv),
      );
      addTearDown(app.dispose);
      await t.runAsync(() => app.bootstrap(fetchRemote: false));

      await t.pumpWidget(
        _host(DiscoverScreen(controller: app, initialQuery: '芙莉莲')),
      );
      await t.pumpAndSettle();

      expect(nine.queries, contains('芙莉莲'));
      expect(nine.queries, contains("Frieren: Beyond Journey's End"));
      expect(find.textContaining('已通过本地番库匹配英文名'), findsOneWidget);
      expect(find.text("Frieren: Beyond Journey's End"), findsOneWidget);
    },
  );

  testWidgets(
    'DiscoverScreen falls back to AniList fetchMedia by aniListId when local TitleIndex lacks English title',
    (t) async {
      final nine = _BridgedNineAnimeClient();
      final anilist = _RecordingAniListClient();
      final app = AppController(
        client: nine,
        anilist: anilist,
        titleIndex: TitleIndex(load: () async => _sampleTsv),
      );
      addTearDown(app.dispose);
      await t.runAsync(() => app.bootstrap(fetchRemote: false));

      await t.pumpWidget(
        _host(DiscoverScreen(controller: app, initialQuery: '迷宫饭')),
      );
      await t.pumpAndSettle();

      expect(anilist.lastFetchId, 153518);
      expect(nine.queries, contains('Delicious in Dungeon'));
      expect(find.text('Delicious in Dungeon'), findsOneWidget);
    },
  );

  testWidgets(
    'ScheduleScreen falls back to local TitleIndex when AniList seasonal browse fails (429/offline)',
    (t) async {
      final anilist = _RecordingAniListClient()..failSeasonal = true;
      final nine = _BridgedNineAnimeClient();
      final app = AppController(
        client: nine,
        anilist: anilist,
        titleIndex: TitleIndex(load: () async => _sampleTsv),
      );
      addTearDown(app.dispose);
      await t.runAsync(() => app.bootstrap(fetchRemote: false));

      await t.pumpWidget(
        _host(
          ScheduleScreen(controller: app, today: DateTime.utc(2026, 10, 15)),
        ),
      );
      await t.pumpAndSettle();

      await t.tap(find.text('季度番表'));
      await t.pumpAndSettle();

      expect(find.textContaining('已切换本地离线番库排期'), findsOneWidget);
      expect(find.text('Delicious in Dungeon Season 2'), findsOneWidget);
    },
  );

  testWidgets(
    'BgmInlineEpisodeComments caches episode comments across tab unmounts',
    (t) async {
      final api = _CountingBangumiClient();
      final app = AppController(
        bangumi: BangumiSession(client: api),
        titleIndex: TitleIndex(load: () async => _sampleTsv),
        catalogCache: _MemCatalogCache(),
      );
      addTearDown(app.dispose);
      await t.runAsync(() => app.bootstrap(fetchRemote: false));

      Widget commentsWidget() => _host(
        SingleChildScrollView(
          child: BgmInlineEpisodeComments(
            controller: app,
            detail: null,
            slug: bangumiSlug(400602),
            currentEpisode: 1,
            watchUrl: bangumiWatchUrl(400602, 1001, 1),
          ),
        ),
      );

      await t.pumpWidget(commentsWidget());
      await t.pumpAndSettle();
      expect(find.textContaining('这一集太神了', findRichText: true), findsOneWidget);
      expect(api.commentCalls, 1);

      // Unmount (simulate switching back to Episodes tab) and remount.
      await t.pumpWidget(_host(const SizedBox.shrink()));
      await t.pumpWidget(commentsWidget());
      await t.pumpAndSettle();
      expect(find.textContaining('这一集太神了', findRichText: true), findsOneWidget);
      expect(api.commentCalls, 1);

      // Explicit refresh bypasses cache.
      await t.tap(find.byTooltip('刷新评论'));
      await t.pumpAndSettle();
      expect(api.commentCalls, 2);
    },
  );

  testWidgets(
    'BgmBrowse Top 8★+ preset omits ratingCount so next.bgm.tv fallback stays active',
    (t) async {
      final api = _CountingBangumiClient();
      final app = AppController(
        bangumi: BangumiSession(client: api),
        titleIndex: TitleIndex(load: () async => ''),
      );
      addTearDown(app.dispose);
      await t.runAsync(() => app.bootstrap(fetchRemote: false));

      await t.pumpWidget(_host(BgmBrowse(controller: app)));
      await t.pumpAndSettle();

      await t.tap(find.byKey(const ValueKey('bgm-preset-top')));
      await t.pumpAndSettle();

      expect(api.ratingCountQueries, isNotEmpty);
      expect(api.ratingCountQueries.last, isEmpty);
    },
  );

  testWidgets(
    'KazumiRules browse automatically fails over from raw.githubusercontent.com to jsDelivr mirror',
    (t) async {
      final reader = _MirrorFailoverReader();
      final library = SourceLibrary(reader: reader);
      addTearDown(library.dispose);

      await t.pumpWidget(_host(SourceSettingsScreen(library: library)));
      await t.pumpAndSettle();

      await t.tap(find.text('浏览 KazumiRules'));
      await t.pumpAndSettle();

      expect(reader.requested, contains(kazumiDirectory));
      expect(reader.requested, contains(kazumiCdnDirectory));
      expect(find.text('DemoMirror · v1.0'), findsOneWidget);
      expect(find.textContaining('已自动切换至国内镜像'), findsOneWidget);
    },
  );
}
