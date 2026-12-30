import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/data/bangumi_bridge.dart';
import 'package:shiori/data/bangumi_catalog.dart';
import 'package:shiori/data/nine_anime/nine_anime_client.dart';
import 'package:shiori/data/title_index.dart';
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/services/watch_network.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/state/bangumi_session.dart';

const show = BangumiSubject(
  id: 262897,
  name: 'ゆるキャン△ SEASON2',
  nameCn: '摇曳露营△ 第二季',
  tags: ['TV', '2021年1月', '日常'],
);
const ep = BangumiEpisode(
  id: 444,
  subjectId: 262897,
  ep: 2,
  sort: 15,
  name: 'Wind',
);
const special = BangumiEpisode(id: 445, subjectId: 262897, type: 1, sort: 2);

class _Bgm extends BangumiClient {
  bool offline = false;
  int calls = 0;
  @override
  Future<BangumiSubject> subject(int id) async {
    if (offline) throw SocketException('offline');
    return show;
  }

  @override
  Future<List<BangumiEpisode>> episodes(int subjectId, {int? type}) async => [
    ep,
    special,
  ];
  @override
  Future<BangumiWeek> calendar() async {
    calls++;
    if (offline) throw SocketException('offline');
    return {
      4: [show],
    };
  }

  @override
  Future<BangumiPage<BangumiSubject>> trending({
    int offset = 0,
    int limit = 20,
  }) async {
    calls++;
    if (offline) throw SocketException('offline');
    return const BangumiPage(items: [show]);
  }

  @override
  Future<List<BangumiSubject>> recommendations(BangumiSubject subject) async =>
      [];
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
    expect(tags, ['日常']);
    return const BangumiPage(
      items: [show, BangumiSubject(id: 311), BangumiSubject(id: 311)],
    );
  }
}

class _Nine extends NineAnimeClient {
  int hits = 0;
  @override
  Future<AnimeDetail> fetchDetail(String infoUrl) async =>
      throw StateError('Unexpected: $infoUrl');
  @override
  Future<HomeFeed> fetchHome() async {
    hits++;
    return const HomeFeed(featured: [], fresh: [], topWeek: [], topAll: []);
  }
}

void main() {
  test('A bookmark preserves its verified type across restarts', () {
    for (final type in [1, 2, 3, 4, 6]) {
      final item = BangumiSubject(id: 16, name: 'Title', type: type).toCard();
      final restored = AnimeCardItem.fromJson(item.toJson());
      expect(bangumiBookmark(16, restored)?.type, type);
      expect(bangumiBookmark(17, restored), isNull);
      final legacy = item.toJson()..remove('bangumiType');
      expect(bangumiBookmark(16, AnimeCardItem.fromJson(legacy)), isNull);
    }
  });

  test('A renumbered episode cannot inherit a different chapter or file', () {
    final url = bangumiWatchUrl(12, 123, 2);
    expect(compatibleEpisodeUrls(url, bangumiWatchUrl(12, 134, 2)), isFalse);
    expect(compatibleEpisodeUrls(url, bangumiWatchUrl(12, 123, 3)), isFalse);
    expect(compatibleEpisodeUrls(url, bangumiWatchUrl(13, 0, 2)), isFalse);
    expect(compatibleEpisodeUrls(url, bangumiWatchUrl(12, 0, 2)), isTrue);
    expect(compatibleEpisodeUrls(url, url), isTrue);
    expect(compatibleEpisodeUrls(url, null), isTrue);
    expect(compatibleEpisodeUrls(url, 'https://example.com/watch/2'), isFalse);
    expect(compatibleEpisodeUrls('/legacy/1', '/redirect/1'), isTrue);
  });

  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));
  test(
    'Weekly schedule respects the JST date, first and last week, and weekday conflicts',
    () async {
      final first = DateTime.utc(2026, 1, 4, 15, 30);
      final start = first.millisecondsSinceEpoch ~/ 60000;
      final index = TitleIndex(
        load: () async =>
            '30\t\t\t20260105\ttv\t$start\t${start + 3 * 10080}\t\t星空列车\n',
      );
      await index.prepare();
      final monday = DateTime.utc(2026, 1, 5, 2);
      final airing = index.broadcast(30, DateTime.monday, monday);
      expect(airing, first);
      expect(airing!.add(const Duration(hours: 8)).day, 4);
      expect(airing.add(const Duration(hours: 9)).day, 5);
      expect(index.broadcast(30, DateTime.sunday, monday), isNull);
      expect((await index.week(monday))[DateTime.monday]!.single.id, 30);
      expect(
        index.broadcast(
          30,
          DateTime.monday,
          monday.add(const Duration(days: 7)),
        ),
        first.add(const Duration(days: 7)),
      );
      expect(await index.week(monday.add(const Duration(days: 22))), isEmpty);
      expect(
        await index.week(monday.subtract(const Duration(days: 7))),
        isEmpty,
      );
    },
  );

  test(
    'index resolves verified IDs, does not guess if the season conflicts',
    () async {
      final index = TitleIndex();
      expect(index.aniListTitleMatcher('葬送的芙莉莲'), isNull);
      final row = await index.find(aniList: 104459, mal: 38474);
      expect(row!.subject.title, show.title);
      expect(row.id, show.id);
      expect(row.platforms['AcFun'], 'https://www.acfun.cn/bangumi/aa6004596');
      expect(await index.find(aniList: 154587, mal: 38474), isNull);
      expect((await index.search('葬送的芙莉莲')).first.id, 400602);
      expect((await index.find(bangumi: 400602))!.aniList, 154587);
      expect(index.englishTitle(400602), startsWith('Frieren'));
      final matches = index.aniListTitleMatcher('葬送的 芙莉莲')!;
      expect(matches(154587), isTrue);
      expect(matches(104459), isFalse);
      expect(matches(99999999), isFalse);
      expect(index.aniListTitleMatcher(' ! '), isNull);
      for (final title in ['葬送のフリーレン', '葬送的芙莉蓮', 'Frieren']) {
        expect((await index.search(title)).map((s) => s.id), contains(400602));
      }
      expect(await index.find(bangumi: 99999999), isNull);
    },
  );

  test(
    'Offline regional matches respect whole titles, years and limits',
    () async {
      final index = TitleIndex(
        load: () async =>
            '1\t\t\t19800101\ttv\t\t\t\t铁臂阿童木\t\t\t原子小金剛\n'
            '2\t\t\t20030101\ttv\t\t\t\t阿童木\t\t\t原子小金剛\n'
            '3\t\t\t20040101\ttv\t\t\t\t原子小金刚外传\t\t\t\n'
            '4\t\t\t19800101\ttv\t\t\t\t万能战士无比敌\t\t\t\n'
            '5\t\t\t20210101\ttv\t\t\t\t无敌侠\t\t\t萬能戰士無比敵\n'
            '6\t\t\t20200101\ttv\t\t\t\t龙之信条\t\t\t龍族教義',
      );
      Future<List<int>> local(String q, {int? year, int limit = 50}) async =>
          (await index.search(
            q,
            year: year,
            limit: limit,
            regional: true,
          )).map((s) => s.id).toList();
      const query = '原子小金刚';
      expect((await index.search(query)).single.id, 3);
      expect((await index.searchRows(query)).single.id, 3);
      expect(await local(query), [2, 1, 3]);
      expect(await local(query, year: 1980), [1]);
      expect(await local(query, limit: 1), [2]);
      expect(await local('万能战士无比敌'), [4]);
      expect(await local('万能战士无比敌', year: 2021), [5]);
      expect(await local('萬能戰士無比敵'), [5]);
      expect(await local('萬能戰士無比敵', year: 1980), [4]);
      expect(await local('龙族'), isEmpty);
      expect(await local('龙'), contains(6));
      expect(await local(' ! '), isEmpty);
      final failed = TitleIndex(load: () async => throw StateError('offline'));
      expect(await failed.search(query, regional: true), isEmpty);
    },
  );

  test('A malformed catalog cannot shift an ID onto another title', () async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const channel = 'flutter/assets';
    addTearDown(() => messenger.setMockMessageHandler(channel, null));
    final columns = [
      '7\t8',
      '20\t21',
      '\t3',
      '20240501\t20250602',
      'tv\tmovie',
      '\t',
      '\t',
      '\t',
      '甲\t乙',
      '\t',
      'A\tB',
      '\t',
    ];
    Future<TitleIndex> unpack(List<String> fields) async {
      final bytes = Uint8List.fromList(
        gzip.encode(utf8.encode('${fields.join('\n')}\n')),
      );
      messenger.setMockMessageHandler(
        channel,
        (_) async => ByteData.sublistView(bytes),
      );
      final index = TitleIndex();
      await index.prepare();
      return index;
    }

    final index = await unpack(columns);
    expect((await index.find(mal: 3))?.id, 8);
    expect(index.englishTitle(7), 'A');
    expect((await index.search('')).map((s) => s.id), [8, 7]);
    for (final broken in [
      columns.sublist(0, 11),
      [...columns]..[1] = '21',
      [...columns]..[1] = '20\t21\t22',
    ]) {
      final invalid = await unpack(broken);
      expect(await invalid.find(aniList: 21), isNull);
      expect(invalid.englishTitle(7), isNull);
      expect(await invalid.search(''), isEmpty);
    }
  });

  test('English titles use the same prepared row as Bangumi aliases', () async {
    var loads = 0;
    final index = TitleIndex(
      load: () async {
        loads++;
        return '500001\t\t\t20200101\ttv\t\t\t\t旧作\t\tOld Show\t舊作\n'
            '7\t\t\t20200101\ttv\t\t\t\t旧名\t\tOld Name\t舊名\n'
            '500001\t\t\t20230101\ttv\t\t\t\t纸飞机\t紙飛行機\t\t紙飛機\n'
            '7\t\t\t20240101\ttv\t\t\t\t时光列车\t\tTime Train\t時光列車\n'
            '99\t\t\t20250101\ttv\t\t\t\t夏日';
      },
    );
    expect(index.englishTitle(7), isNull);
    expect(loads, 0);
    await index.prepare();
    expect(index.aliasesFor(500001), ['纸飞机', '紙飛行機', '紙飛機']);
    expect(index.englishTitle(500001), isNull);
    expect(index.englishTitle(99), isNull);
    expect(index.englishTitle(8), isNull);
    final title = index.englishTitle(7);
    expect(title, 'Time Train');
    expect(index.englishTitle(7), same(title));
    expect(index.aliasesFor(7), ['时光列车', 'Time Train', '時光列車']);
    expect(loads, 1);
  });

  test(
    'Bangumi content links cannot be confused with private watch routes, tokens or unrelated sites',
    () {
      for (final host in ['bgm.tv', 'bangumi.tv', 'chii.in']) {
        expect(
          BangumiLink.fromText('分享 https://$host/subject/262897。')?.id,
          262897,
        );
        expect(BangumiLink.fromText('$host/person/12')?.page, 'person');
        expect(BangumiLink.fromText('$host/group/test_a-1')?.key, 'test_a-1');
        final topic = BangumiLink.parse('https://$host/group/topic/21');
        expect(topic?.page, 'groupTopic');
        expect(topic?.siteUrl, 'https://bgm.tv/group/topic/21');
        expect(
          BangumiLink.parse('shiori://bangumi/group/topic/21')?.path,
          topic?.path,
        );
        expect(
          BangumiLink.parse('https://$host/subject/topic/1')?.page,
          'topic',
        );
      }
      expect(BangumiLink.parse('shiori://bangumi/user/demo')?.key, 'demo');
      expect(BangumiLink.parse('/bangumi/character/4', relative: true)?.id, 4);
      expect(BangumiLink.parse('/character/4', relative: true), isNull);

      // Subdomains, Rakuen (超展开), sub-sections, calendar/search, and #post_ anchors
      final rakuenGroup = BangumiLink.parse(
        'https://bgm.tv/rakuen/topic/group/412345#post_3100123',
      );
      expect(rakuenGroup?.page, 'groupTopic');
      expect(rakuenGroup?.id, 412345);
      expect(rakuenGroup?.postId, 3100123);
      expect(
        rakuenGroup?.siteUrl,
        'https://bgm.tv/group/topic/412345#post_3100123',
      );

      expect(
        BangumiLink.parse(
          'https://m.bgm.tv/rakuen/topic/subject/99?from=app',
        )?.page,
        'topic',
      );
      expect(
        BangumiLink.parse('https://next.bgm.tv/rakuen/topic/ep/77#post_88')?.id,
        77,
      );
      expect(
        BangumiLink.parse('https://www.bgm.tv/rakuen/topic/crt/12')?.page,
        'character',
      );
      expect(
        BangumiLink.parse('https://www.chii.in/rakuen/topic/prsn/34')?.page,
        'person',
      );

      final userTimeline = BangumiLink.parse(
        'https://bgm.tv/user/sai/timeline',
      );
      expect(
        (userTimeline?.page, userTimeline?.key, userTimeline?.section),
        ('user', 'sai', 'timeline'),
      );
      final userBook = BangumiLink.parse(
        'https://bgm.tv/user/sai/collections/book',
      );
      expect(
        (userBook?.page, userBook?.key, userBook?.section),
        ('user', 'sai', 'book'),
      );
      final subjectChars = BangumiLink.parse(
        'https://bgm.tv/subject/425998/characters?page=2',
      );
      expect(
        (subjectChars?.page, subjectChars?.id, subjectChars?.section),
        ('subject', 425998, 'characters'),
      );
      expect(BangumiLink.parse('https://bgm.tv/group')?.key, 'all');
      expect(
        BangumiLink.parse('https://bgm.tv/group/boring/forum')?.key,
        'boring',
      );
      expect(BangumiLink.parse('https://bgm.tv/calendar')?.page, 'calendar');
      expect(
        BangumiLink.parse('https://bgm.tv/subject_search/Frieren')?.key,
        'Frieren',
      );

      for (final v in [
        'https://bgm.tv.attacker.test/subject/1',
        'https://bgm.tv@wrong.test/subject/1',
        'shiori://bangumi/subject/2/episode/3?number=1',
        'https://bgm.tv/subject/0',
        'https://bgm.tv/%2e%2e/subject/1',
        'bgm.tv/subject/1 https://anilist.co/anime/1',
        'https://bgm.tv/subject/1?access_token=secret',
        'https://bgm.tv/subject/1#token=secret',
        'access%5ftoken%3Dsecret https://bgm.tv/user/a',
        'https://bgm.tv/oauth/authorize',
        'https://bgm.tv/group/topic/',
        'https://bgm.tv/group/topic/01',
        'https://bgm.tv/group/evil?secret=key',
        'https://bgm.tv/group/-/topics',
      ]) {
        expect(BangumiLink.fromText(v), isNull, reason: v);
      }
    },
  );

  test(
    'unknown, fractional, foreign and ambiguous episodes cannot be matched as main episodes',
    () {
      const wrong = BangumiEpisode(id: 991, subjectId: 17, ep: 1);
      const dup = BangumiEpisode(id: 446, subjectId: 262897, ep: 2);
      const recap = BangumiEpisode(id: 447, subjectId: 262897, ep: 2.5);
      expect(playbackEpisodes(show.id, [ep, wrong, special, recap]), {2: ep});
      expect(
        playbackEpisodes(show.id, [ep, wrong, special, dup, recap]),
        isEmpty,
      );
      const reused = BangumiEpisode(id: 444, subjectId: 262897, ep: 3);
      expect(playbackEpisodes(show.id, [ep, ep]), {2: ep});
      expect(playbackEpisodes(show.id, [ep, reused]), isEmpty);
      expect(playbackEpisodes(show.id, [reused, dup, ep]), isEmpty);
      final detail = show.playback([ep, special], sourceNumbers: [5]);
      expect(detail.slug, 'bgm:262897');
      expect(bangumiWatch(detail.episodes.first.watchUrl), (
        subject: 262897,
        episode: 444,
        number: 2,
      ));
      expect(bangumiWatch(detail.episodes.last.watchUrl)?.episode, 0);
      expect(
        bangumiWatch('shiori://bangumi/subject/1/episode/2?number=1&extra=x'),
        isNull,
      );
    },
  );

  test(
    'mode, network and manual links survive cold boots without contacting the inactive service',
    () async {
      final bgm = _Bgm(), english = _Nine();
      final folder = await Directory.systemTemp.createTemp('ShioriModes');
      final cache = PublicCatalogCache(root: () async => folder);
      addTearDown(() async {
        await cache.pendingWrites;
        await folder.delete(recursive: true);
      });
      AppController create() => AppController(
        client: english,
        bangumi: BangumiSession(client: bgm),
        catalogCache: cache,
      );
      final a = create();
      await a.bootstrap(fetchRemote: false);
      expect(a.useBangumi, isFalse);
      await a.setViewingMode(
        ViewingMode.english,
        tracker: TrackingService.bangumi,
      );
      await a.linkBangumi('laid-back-camp', show.id);
      await a.setNetwork('127.0.0.1:7890', {NetworkService.aniList});
      await a.setViewingMode(ViewingMode.mainland);
      await a.catalog.refresh();
      expect(english.hits, 0);
      expect(bgm.calls, 2);
      expect((await a.catalog.similar(show)).items.map((v) => v.id), [311]);
      await a.catalog.fetch(show.id).timeout(const Duration(seconds: 3));
      expect(
        (await a
                .resolvePlaybackDetail(show.siteUrl)
                .timeout(const Duration(seconds: 3)))
            .episodes
            .single
            .number,
        2,
      );
      await a.markBangumiPlayed(show.slug, 2, bangumiWatchUrl(show.id, 445, 2));
      expect(a.bangumi.episodeState(444), BangumiEpisodeState.none);
      await a.markBangumiPlayed(
        'laid-back-camp',
        2,
        'https://9anime.ms/watch/fixture',
      );
      expect(a.bangumi.episodeState(444), BangumiEpisodeState.watched);
      await a.setPreferredSource('test', 'custom');
      await a.clearPreferredSource('test');
      a.dispose();
      await cache.pendingWrites;
      final b = create();
      addTearDown(b.dispose);
      await b.bootstrap();
      expect(b.network.address, '127.0.0.1:7890');
      expect(b.network.services, {NetworkService.aniList});
      expect(b.isMainland, isTrue);
      expect(b.bangumiSubjectFor('laid-back-camp'), show.id);
      expect(b.bangumi.episodeState(444), BangumiEpisodeState.watched);
      expect(b.preferredSourceFor('test'), isNull);
      expect(english.hits, 0);
      await b.setViewingMode(ViewingMode.english);
      expect(b.englishTracker, TrackingService.bangumi);
      expect(english.hits, 1);
      await b.linkBangumi('laid-back-camp', null);
      expect(b.bangumiSubjectFor('laid-back-camp'), isNull);
    },
  );

  test(
    'Older proxy settings default to Auto and a route survives clearing the proxy',
    () async {
      SharedPreferences.setMockInitialValues({
        'shiori_network_v1': ['localhost:3128', 'aniList', 'bangumi'],
      });
      final api = _Bgm(), english = _Nine();
      final app = AppController(
        client: english,
        bangumi: BangumiSession(client: api),
      );
      addTearDown(app.dispose);
      await app.bootstrap(fetchRemote: false);
      expect(app.network.bangumiConnection, BangumiConnection.auto);
      expect(app.network.address, 'localhost:3128');
      expect(app.network.services, {
        NetworkService.aniList,
        NetworkService.bangumi,
      });
      await app.setNetwork('', {}, bangumiConnection: BangumiConnection.ech);
      final restored = WatchNetwork();
      app.store.restoreNetwork(restored);
      expect(restored.address, isEmpty);
      expect(restored.services, isEmpty);
      expect(restored.bangumiConnection, BangumiConnection.ech);

      // Editing a proxy alone must not reset the chosen Bangumi connection or
      // custom Bangumi endpoints.
      const custom = BangumiEndpoints(
        api: 'https://bgm-api.example.com',
        next: 'https://bgm-next.example.com/p',
        image: 'https://bgm-img.example.com',
      );
      await app.setNetwork(
        '',
        {},
        bangumiConnection: BangumiConnection.ech,
        bangumiEndpoints: custom,
      );
      await app.setNetwork('localhost:3128', {NetworkService.nineAnime});
      app.store.restoreNetwork(restored);
      expect(restored.bangumiConnection, BangumiConnection.ech);
      expect(restored.bangumiEndpoints, custom);
      expect(
        restored.service(Uri.parse('https://bgm-api.example.com/v0/me')),
        NetworkService.bangumi,
      );
      expect(
        restored.service(Uri.parse('https://bgm-next.example.com/other')),
        isNull,
      );
      expect(restored.services, {NetworkService.nineAnime});
      expect(api.calls, 0);
      expect(english.hits, 0);
    },
  );

  test(
    'configured proxy only applies to selected first-party HTTPS hosts and uses CONNECT',
    () async {
      final policy = WatchNetwork();
      for (final text in [
        'http://u:pass@host:12',
        '1.1.1.1:0',
        'proxy:65536',
        'PROXY x:1234;DIRECT',
        'https://host:443',
        'host:80/path',
      ]) {
        expect(WatchNetwork.parse(text), isNull);
      }
      final proxy = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final first = Completer<String>();
      final sub = proxy.listen((socket) {
        socket.listen((bytes) {
          if (!first.isCompleted) first.complete(ascii.decode(bytes));
          socket.write('HTTP/1.1 502 Bad Gateway\r\nContent-Length: 0\r\n\r\n');
          socket.close();
        });
      });
      addTearDown(() async {
        await sub.cancel();
        await proxy.close();
      });
      policy.configure('http://127.0.0.1:${proxy.port}', {
        NetworkService.aniList,
      });
      for (final url in [
        'https://anilist.co.example.com/',
        'https://api.bgm.tv/',
        'https://9anime.ms/',
        'http://anilist.co/',
        'https://anilist.co:8080',
      ]) {
        expect(policy.findProxyFromEnvironment(Uri.parse(url), {}), 'DIRECT');
      }
      await HttpOverrides.runWithHttpOverrides(() async {
        final client = HttpClient();
        try {
          await expectLater(
            client.getUrl(WatchProbe.aniList.uri),
            throwsA(anything),
          );
          final line = await first.future.timeout(const Duration(seconds: 2));
          expect(line, startsWith('CONNECT graphql.anilist.co:443 '));
          expect(line.toLowerCase(), isNot(contains('authorization')));
        } finally {
          client.close(force: true);
        }
      }, policy);
      expect(WatchProbe.aniList.classify(429, '{}'), ProbeState.limited);
      expect(
        WatchProbe.nineAnime.classify(200, '<title>challenge</title>'),
        ProbeState.invalid,
      );
      expect(
        WatchProbe.bangumi.classify(200, '{"id":262897}'),
        ProbeState.reachable,
      );
    },
  );
}
