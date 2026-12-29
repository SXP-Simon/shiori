import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shiori/data/bangumi/bangumi_shelf.dart';
import 'package:shiori/data/bangumi/bangumi_store.dart';
import 'package:shiori/data/bangumi_bridge.dart';
import 'package:shiori/data/bangumi_catalog.dart';
import 'package:shiori/data/bangumi_discovery.dart';
import 'package:shiori/data/nine_anime/nine_anime_client.dart';
import 'package:shiori/data/sources/source_library.dart';
import 'package:shiori/data/title_index.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/main.dart';
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/services/watch_network.dart';
import 'package:shiori/state/bangumi_session.dart';
import 'package:shiori/ui/bangumi/browse.dart';
import 'package:shiori/ui/bangumi/common.dart';
import 'package:shiori/ui/bangumi/community.dart';
import 'package:shiori/ui/bangumi/detail.dart';
import 'package:shiori/ui/bangumi/episodes.dart';
import 'package:shiori/ui/bangumi/front.dart';
import 'package:shiori/ui/bangumi/hub.dart';
import 'package:shiori/ui/bangumi/people.dart';
import 'package:shiori/ui/bangumi/picks.dart';
import 'package:shiori/ui/bangumi/routes.dart';
import 'package:shiori/ui/bangumi/shelf_pane.dart';
import 'package:shiori/ui/bangumi/source_panel.dart';
import 'package:shiori/ui/bangumi/spotlight.dart';
import 'package:shiori/ui/bangumi/tracking.dart';
import 'package:shiori/ui/bangumi/watch_settings.dart';
import 'package:shiori/ui/screens/anime_detail_screen.dart';
import 'package:shiori/ui/sources/source_settings.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'support/shiori_fonts.dart';

const _sample = BangumiSubject(
  id: 15,
  nameCn: '夏日列车与海边的图书馆',
  name: '夏の列車と海辺の図書館',
  platform: 'TV',
  date: '2025-07-01',
  score: 8.3,
  rank: 120,
  votes: 2301,
  popularity: 8254,
  eps: 12,
  summary: '海边小镇的最后一班列车开往一座旧图书馆。学生们在车厢里遇到一位走遍群岛的邮递员，从一封信开始，他们决定一起寻找失落的夏天。',
  aliases: ['Summer Train to the Library'],
  tags: ['日常', '治愈', '旅行', '2025年7月', '原创', '奇幻'],
  collection: {
    'doing': 2003,
    'collect': 3600,
    'wish': 2140,
    'on_hold': 238,
    'dropped': 273,
  },
  info: {'放送开始': '2025-07-01', '放送星期': '星期二', '动画制作': '东海创作组'},
  ratings: {10: 80, 9: 123, 8: 264, 7: 50, 6: 12, 5: 5},
);
const _actor = BangumiPerson(
  id: 22,
  name: '北川',
  nameCn: '北川',
  career: ['seiyu'],
);
const _lead = BangumiPerson(
  id: 70,
  isCharacter: true,
  name: '夏希',
  nameCn: '夏希',
  relation: '主角',
  actors: [_actor],
  summary: '热爱旅行的图书管理员。',
  info: {'生日': '7月15日'},
);
final _more = [
  for (final (i, title) in [
    '风起时',
    '云端来信',
    '远方的光',
    '樱花祭',
    '星空旅人',
    '山与海',
    '暮色邮局',
    '无声的夏天',
  ].indexed)
    BangumiSubject(
      id: 30 + i,
      nameCn: title,
      score: 7.4 + i / 10,
      date: '2025-04-02',
      relation: i == 0 ? '续集' : '相同世界观',
    ),
];
final _episodes = [
  for (int i = 1; i <= 12; i++)
    BangumiEpisode(
      id: 100 + i,
      subjectId: 15,
      sort: i.toDouble(),
      nameCn: i == 1 ? '最后一班列车' : '夏日旅行 第 $i 话',
      airdate: '2025-07-01',
      comments: 16,
    ),
  const BangumiEpisode(
    id: 201,
    subjectId: 15,
    type: 1,
    sort: 1,
    name: 'Special',
  ),
];
const _english = AnimeDetail(
  slug: 'train',
  infoUrl: 'https://9anime.ms/info/train',
  enTitle: 'Summer Train to the Library',
  jpTitle: '夏の列車と海辺の図書館',
  posterUrl: '',
  anilistId: 17,
  malId: 11,
  year: '2025',
  episodes: [
    EpisodeItem(
      number: 1,
      title: 'Departure',
      watchUrl: 'https://9anime.ms/watch/train-1',
    ),
  ],
);

class _Api extends BangumiClient {
  final calls = <String>[];
  List<BangumiSubject> works = _more;
  List<BangumiPerson> cast = const [_lead];
  List<BangumiPerson> staff = const [_actor];
  bool fail = false, noEpisodes = false, noRecommendations = false;
  BangumiError? recommendationError;
  Object? personError, worksError;
  List<BangumiSubject> Function(List<String>)? filtered;
  Completer<void>? delay;
  Completer<void>? calendarDelay;
  @override
  Future<BangumiWeek> calendar() async {
    calls.add('calendar');
    if (calendarDelay case final wait?) await wait.future;
    if (fail) throw StateError('offline');
    return {
      for (int i = 1; i <= 7; i++) i: [_sample, ..._more.take(4)],
    };
  }

  @override
  Future<BangumiPage<BangumiSubject>> trending({
    int offset = 0,
    int limit = 20,
  }) async {
    calls.add('trending');
    if (fail) throw StateError('offline');
    return BangumiPage(items: [_sample, ..._more]);
  }

  @override
  Future<BangumiSubject> subject(int id) async {
    calls.add('subject/$id');
    await delay?.future;
    if (fail) throw StateError('offline');
    return id == 15 ? _sample : _more.firstWhere((s) => s.id == id);
  }

  @override
  Future<List<BangumiEpisode>> episodes(int subjectId, {int? type}) async {
    calls.add('episodes/$subjectId');
    return noEpisodes ? [] : _episodes;
  }

  @override
  Future<List<BangumiSubject>> recommendations(BangumiSubject subject) async {
    calls.add('recommendations');
    if (recommendationError case final error?) throw error;
    return noRecommendations ? [] : _more;
  }

  @override
  Future<List<BangumiSubject>> relations(int id) async => _more;
  @override
  Future<List<BangumiPerson>> characters(int subjectId) async {
    calls.add('characters/$subjectId');
    return cast;
  }

  @override
  Future<List<BangumiPerson>> persons(int subjectId) async {
    calls.add('persons/$subjectId');
    return staff;
  }

  @override
  Future<BangumiPerson> person(int id, {required bool isCharacter}) async {
    calls.add('person/$isCharacter/$id');
    if (personError case final error?) throw error;
    return isCharacter ? _lead : _actor;
  }

  @override
  Future<List<BangumiSubject>> personSubjects(
    int id, {
    required bool isCharacter,
  }) async {
    calls.add('works/$isCharacter/$id');
    if (worksError case final error?) throw error;
    return works;
  }

  @override
  Future<List<BangumiPerson>> personPeers(
    int id, {
    required bool isCharacter,
  }) async => [isCharacter ? _actor : _lead];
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
    calls.add('browse/$type/$sort');
    if (fail) throw StateError('offline');
    return BangumiPage(items: [_sample, ..._more]);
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
    int type = 2,
    int offset = 0,
    int limit = 20,
  }) async {
    calls.add('search/$keyword/$type/$sort/${tags.join()}/${airDates.join()}');
    return BangumiPage(items: filtered?.call(tags) ?? const [_sample]);
  }
}

class _DiscoveryApi extends _Api {
  @override
  Future<List<BangumiSubject>> recommendations(BangumiSubject subject) async {
    calls.add('similar/${subject.id}');
    if (subject.id == 31) throw StateError('offline');
    return [
      if (subject.id == 15) _more[6],
      _more[7],
      _more[7],
      _more[1],
      const BangumiSubject(id: 110, type: 1, name: 'Book'),
      const BangumiSubject(id: 111, nsfw: true, name: 'Restricted'),
      const BangumiSubject(id: 112, locked: true, name: 'Locked'),
    ];
  }
}

class _Cache extends PublicCatalogCache {
  final values = <int, Map<String, dynamic>>{};
  @override
  Future<Map<String, dynamic>?> read(int id) async => values[id];
  @override
  Future<void> write(int id, Map<String, dynamic> value) async {
    values[id] = value;
  }
}

class _English extends NineAnimeClient {
  final log = <String>[];
  Completer<void>? searchDelay, detailDelay;
  bool duplicates = false;
  @override
  Future<HomeFeed> fetchHome() async {
    log.add('home');
    return const HomeFeed(featured: [], fresh: [], topWeek: [], topAll: []);
  }

  @override
  Future<AnimeDetail> fetchDetail(String infoUrl) async {
    log.add(infoUrl);
    await detailDelay?.future;
    return _english;
  }

  @override
  Future<List<AnimeCardItem>> search(String query, {int page = 1}) async {
    log.add('search/$query');
    await searchDelay?.future;
    return [_english.toCardItem(), if (duplicates) _english.toCardItem()];
  }
}

class _Sources extends SourceLibrary {
  int scans = 0;
  Completer<void>? delay;
  CancelToken? lastToken;
  @override
  int enabledCount = 0;
  @override
  Stream<SourceBatch> search(
    List<String> titles, {
    String? subjectKey,
    String? preferredSourceId,
    CancelToken? cancelToken,
  }) async* {
    scans++;
    lastToken = cancelToken;
    await delay?.future;
    expect(titles.first, _sample.title);
    expect(subjectKey, 'bgm:15');
    yield const SourceBatch(
      sourceId: 'a',
      sourceName: 'Fixture',
      priority: 0,
      roads: [
        SourceRoad(
          id: 'f',
          sourceId: 'a',
          sourceName: 'Fixture',
          title: 'Test',
          detailUrl: 'https://example.org/show',
          name: 'a',
          episodes: {1: 'first', 7: 'seventh'},
          priority: 0,
        ),
      ],
    );
  }
}

class _Candidate extends BangumiSubject {
  _Candidate() : super(id: 88, name: 'Spring station');
  int reads = 0;
  @override
  bool get locked {
    reads++;
    return false;
  }
}

class _SlowProbe implements HttpClient {
  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async {
    await Future<void>.delayed(const Duration(seconds: 1));
    throw const SocketException('offline');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _PicksShelf extends BangumiSession {
  _PicksShelf(this.records, {required super.client});
  final List<BangumiEntry> records;
  @override
  BangumiUser get viewer => const BangumiUser(id: 1);
  @override
  List<BangumiEntry> entriesFor(int type) => records;
}

class _BusySession extends BangumiSession {
  bool pendingSync = true;
  bool automatic = true;
  final loads = <int>[];
  @override
  BangumiUser get viewer => const BangumiUser(id: 1);
  @override
  bool get authenticated => true;
  @override
  bool get autoSync => automatic;
  @override
  bool get syncing => pendingSync;
  @override
  Future<void> loadCollection(int type) async {
    loads.add(type);
  }

  void complete() {
    pendingSync = false;
    notifyListeners();
  }
}

class _Fixture {
  _Fixture({this.englishLabel = '', this.loadTitles});
  final Future<String> Function()? loadTitles;
  final String englishLabel;
  final _Api api = _Api();
  final _English english = _English();
  final _Sources sources = _Sources();
  final _Cache cache = _Cache();
  late final app = AppController(
    client: english,
    bangumi: BangumiSession(client: api),
    sources: sources,
    catalogCache: cache,
    titleIndex: TitleIndex(
      load:
          loadTitles ??
          () async =>
              '15\t17\t11\t20250701\ttv\t\t\t\t${_sample.title}\t\t$englishLabel\t\n',
    ),
  );

  Future<void> setup(
    WidgetTester t, {
    bool mainland = true,
    Size size = const Size(390, 844),
  }) async {
    SharedPreferences.setMockInitialValues({});
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(() {
      t.view.resetPhysicalSize();
      t.view.resetDevicePixelRatio();
      app.dispose();
    });
    await t.runAsync(() async {
      await app.bootstrap(fetchRemote: false);
      await app.setViewingMode(
        mainland ? ViewingMode.mainland : ViewingMode.english,
        tracker: TrackingService.bangumi,
      );
      if (mainland) await app.catalog.refresh();
    });
  }

  Widget host(
    Widget child, {
    bool zh = false,
    bool dark = false,
    double scale = 1.0,
  }) => MaterialApp(
    key: UniqueKey(),
    locale: zh ? AppLanguage.zh.locale : AppLanguage.en.locale,
    supportedLocales: AppLanguage.supportedLocales,
    localizationsDelegates: AppLanguage.localizationsDelegates,
    theme: buildNouveauTheme(
      app.palette,
      dark ? Brightness.dark : Brightness.light,
    ),
    builder: (context, content) => MediaQuery(
      data: MediaQuery.of(
        context,
      ).copyWith(textScaler: TextScaler.linear(scale)),
      child: content!,
    ),
    home: Scaffold(body: child),
  );
}

Future<void> _frames(WidgetTester t) async {
  await t.pump();
  await t.pump(const Duration(milliseconds: 450));
  await t.pump(const Duration(milliseconds: 120));
}

Future<void> _tap(WidgetTester t, Finder find) async {
  await t.ensureVisible(find.first);
  await _frames(t);
  await t.tap(find.first);
  await _frames(t);
}

void main() {
  setUpAll(() async {
    await loadShioriFonts();
    PackageInfo.setMockInitialValues(
      appName: 'Shiori',
      packageName: 'io.shiori.nouveau.shiori',
      version: '0.0.6',
      buildNumber: '9',
      buildSignature: '',
    );
  });

  const cover = 'https://lain.bgm.tv/pic/cover/l/13/c5/400602_ZI8Y9.jpg';
  test('Only original public Bangumi covers get a width variant', () {
    for (final (width, target) in [
      (159.0, 200),
      (201.0, 400),
      (590.0, 600),
      (800.0, 800),
      (948.5, 1200),
    ]) {
      expect(
        bangumiCoverAt(cover, width),
        cover.replaceFirst('/pic/', '/r/$target/pic/'),
      );
    }
    for (final width in [double.infinity, double.nan, -5.0, 0.0, 1201.0]) {
      expect(bangumiCoverAt(cover, width), cover);
    }
    for (final path in [
      '',
      '$cover?signature=x',
      '$cover#fragment',
      cover.replaceFirst('.tv/', '.tv.example/'),
      cover.replaceFirst('/l/', '/m/'),
      cover.replaceFirst('/pic/', '/r/200/pic/'),
    ]) {
      expect(bangumiCoverAt(path, 300), path);
    }
  });

  testWidgets(
    'Spotlight keeps the art visible and labels legible on black and white posters',
    (t) async {
      final f = _Fixture();
      await f.setup(t, size: const Size(980, 650));
      for (final palette in BotanicalPalette.values) {
        await f.app.setPalette(palette);
        for (final dark in [false, true]) {
          await t.pumpWidget(
            f.host(
              Align(
                alignment: Alignment.topCenter,
                child: BangumiSpotlight(
                  app: f.app,
                  items: const [_sample],
                  fromChart: true,
                ),
              ),
              dark: dark,
            ),
          );
          await _frames(t);
          final banner = find.byType(BangumiSpotlight);
          final wash = t
              .widgetList<DecoratedBox>(
                find.descendant(
                  of: banner,
                  matching: find.byType(DecoratedBox),
                ),
              )
              .map((box) => box.decoration)
              .whereType<BoxDecoration>()
              .map((decoration) => decoration.gradient)
              .whereType<LinearGradient>()
              .single;
          expect(wash.colors.first.a, lessThan(.85));
          expect(wash.colors.last.a, 0);
          for (final label in [
            'TRENDING',
            _sample.title,
            _sample.name,
            '8.3',
          ]) {
            final target = find.text(label);
            final ink = t.widget<Text>(target).style!.color!.computeLuminance();
            final edge = t.getRect(target).right / t.getSize(banner).width;
            // Check each stop across the label, including the first one after it.
            for (final (i, stop) in wash.stops!.indexed) {
              for (final poster in [Colors.white, Colors.black]) {
                final background = Color.alphaBlend(
                  wash.colors[i],
                  poster,
                ).computeLuminance();
                final ratio = (ink + .05) / (background + .05);
                expect(
                  ratio >= 1 ? ratio : 1 / ratio,
                  greaterThanOrEqualTo(4.5),
                  reason: '$palette dark=$dark $label',
                );
              }
              if (stop + 1e-6 >= edge) break;
            }
          }
        }
      }
    },
  );

  testWidgets(
    'Spotlight keeps the visible title on refresh, bookmarks locally, and opens details',
    (t) async {
      final f = _Fixture();
      await f.setup(t, size: const Size(1032, 780));
      final app = f.app;
      await app.setAppLanguage(AppLanguage.zh);
      app.catalog.trending = [_sample, ..._more.take(4)];
      late StateSetter update;
      await t.pumpWidget(
        f.host(
          StatefulBuilder(
            builder: (_, setState) {
              update = setState;
              return BangumiFront(
                controller: app,
                onHistory: () {},
                onSearch: () {},
              );
            },
          ),
          zh: true,
        ),
      );
      await _frames(t);
      final banner = find.byType(BangumiSpotlight);
      Finder here(String label) =>
          find.descendant(of: banner, matching: find.text(label));
      expect(here(_sample.title), findsOneWidget);
      await _tap(t, find.byTooltip('下一个推荐'));
      expect(here(_more.first.title), findsOneWidget);
      app.catalog.trending = [_more[1], _sample, _more.first];
      update(() {});
      await _frames(t);
      expect(here(_more.first.title), findsOneWidget);
      await _tap(t, find.byTooltip('下一个推荐'));
      expect(here(_more[1].title), findsOneWidget);
      await _tap(t, find.byTooltip('上一个推荐'));
      expect(here(_more.first.title), findsOneWidget);
      app.catalog.trending = [_sample];
      update(() {});
      await _frames(t);
      expect(here(_sample.title), findsOneWidget);
      expect(find.byTooltip('上一个推荐'), findsNothing);
      await _tap(t, find.byTooltip('加入 Shiori 书签'));
      expect(app.isBookmarked(_sample.slug), isTrue);
      expect(find.byType(BangumiDetailScreen), findsNothing);
      await _tap(t, find.byTooltip('移除 Shiori 书签'));
      expect(app.isBookmarked(_sample.slug), isFalse);
      await _tap(t, here('查看详情'));
      expect(find.byType(BangumiDetailScreen), findsOneWidget);
      expect(f.english.log, isEmpty);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'Mobile spotlight swipes without changing size or adding image controls',
    (t) async {
      final f = _Fixture();
      await f.setup(t);
      final feed = ValueNotifier<List<BangumiSubject>>([]);
      addTearDown(feed.dispose);
      await t.pumpWidget(
        f.host(
          Align(
            alignment: Alignment.topCenter,
            child: ValueListenableBuilder(
              valueListenable: feed,
              builder: (_, items, _) =>
                  BangumiSpotlight(app: f.app, items: items, fromChart: true),
            ),
          ),
        ),
      );
      await _frames(t);
      final banner = find.byType(BangumiSpotlight);
      final loading = t.getSize(banner);
      expect(find.byType(NouveauStreamingShimmer), findsWidgets);
      final show = BangumiSubject.fromJson({
        'id': 15,
        'type': 2,
        'name': 'Test',
        'nameCN': '夏日列车',
        'platform': {'typeCN': 'TV'},
        'info': '12话 / 2026年10月3日 / 东京',
        'rating': {'score': 7.83, 'rank': 356},
        'images': {'large': cover},
      });
      feed.value = [show, _more.first];
      await _frames(t);
      expect(t.getSize(banner), loading);
      expect(find.text('TRENDING'), findsOneWidget);
      expect(find.byTooltip('Next pick'), findsNothing);
      expect(find.text('TV · 2026 · 12 eps'), findsOneWidget);
      expect(show.episodeCount, 0);
      final art = find.byType(NouveauNetworkImage);
      expect(t.getSize(art), loading);
      expect(
        t.widget<NouveauNetworkImage>(art).url,
        bangumiCoverAt(cover, 390),
      );
      expect(t.widget<NouveauNetworkImage>(art).fallbackUrl, cover);
      expect(find.byIcon(Icons.fullscreen_rounded), findsNothing);
      expect(find.byIcon(Icons.fullscreen), findsNothing);
      await t.drag(banner, const Offset(-340, 0));
      await _frames(t);
      expect(find.text(_more.first.title), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'Cold English filters keep direct matches and reuse local names',
    (t) async {
      final ready = Completer<String>();
      var loads = 0;
      final f = _Fixture(
        loadTitles: () {
          loads++;
          return ready.future;
        },
      );
      await f.setup(t, mainland: false);
      await f.app.setAppLanguage(AppLanguage.zh);
      await f.app.bangumi.save(const BangumiEntry(subject: _sample));
      await t.pumpWidget(
        f.host(BangumiHub(controller: f.app, embedded: true), zh: true),
      );
      await _frames(t);
      f.api.calls.clear();
      Future<void> search(String query) async {
        await t.enterText(find.byType(TextField), query);
        await _frames(t);
      }

      await search('Summer train');
      expect(find.text(_sample.title), findsOneWidget);
      for (final short in ['TV', 'A-B', '1234', '']) {
        await search(short);
      }
      expect(loads, 0);
      const sequel = BangumiSubject(id: 16, nameCn: '夏日列车 第二季');
      await f.app.bangumi.save(const BangumiEntry(subject: sequel));
      await search('Su');
      expect(loads, 0);
      await search('sUm');
      expect(loads, 1);
      expect(find.text(_sample.title), findsOneWidget);
      await search('summer train');
      ready.complete(
        '15\t\t\t20250101\ttv\t\t\t\t列车\t\tSummer Train\t\n'
        '16\t\t\t20260101\ttv\t\t\t\t列车续篇\t\tSummer Train 2\t',
      );
      await _frames(t);
      expect(find.text(_sample.title), findsOneWidget);
      expect(find.text(sequel.title), findsOneWidget);
      await search('Summer Train 2');
      expect(find.text(_sample.title), findsNothing);
      expect(find.text(sequel.title), findsOneWidget);
      await search('summertrain');
      // A warm index still matches literal English spacing.
      expect(find.text(sequel.title), findsNothing);
      expect(loads, 1);
      expect(f.api.calls, isEmpty);
    },
  );

  for (final failed in [false, true]) {
    testWidgets(
      'An unavailable English index settles offline (failure: $failed)',
      (t) async {
        var loads = 0;
        final f = _Fixture(
          loadTitles: () async {
            loads++;
            if (failed) throw StateError('missing asset');
            return '';
          },
        );
        await f.setup(t, mainland: false);
        await f.app.bangumi.save(const BangumiEntry(subject: _sample));
        await t.pumpWidget(
          f.host(BangumiHub(controller: f.app, embedded: true)),
        );
        await _frames(t);
        f.api.calls.clear();
        for (final query in ['K-ON!', 'Still missing', 'Library']) {
          await t.enterText(find.byType(TextField), query);
          await _frames(t);
          expect(loads, 1);
          expect(find.text('Searching local titles…'), findsNothing);
        }
        expect(find.text(_sample.title), findsOneWidget);
        expect(f.api.calls, isEmpty);
      },
    );
  }

  testWidgets('Bangumi filters loaded anime by ID, even after switching kind', (
    t,
  ) async {
    final ready = Completer<String>();
    var loads = 0;
    final f = _Fixture(
      loadTitles: () {
        loads++;
        return ready.future;
      },
    );
    await f.setup(t, mainland: false);
    final session = f.app.bangumi;
    await session.save(const BangumiEntry(subject: _sample, tags: ['蓝色列车']));
    await session.save(
      const BangumiEntry(
        subject: BangumiSubject(id: 88, type: 1, name: 'Book'),
      ),
    );
    await t.pumpWidget(f.host(BangumiHub(controller: f.app, embedded: true)));
    await _frames(t);
    f.api.calls.clear();
    Future<void> search(String query) async {
      await t.enterText(find.byType(TextField), query);
      await _frames(t);
    }

    Future<void> kind(String label) async {
      await _tap(t, find.byKey(const ValueKey('bgm-library-type-picker')));
      await _tap(t, find.text(label));
    }

    await search('Summer train');
    expect(find.text(_sample.title), findsOneWidget);
    await search('蓝色列车');
    expect(find.text(_sample.title), findsOneWidget);
    await search('蓝');
    await kind('Books');
    await search('Missing title');
    await search('蓝色信封');
    expect(loads, 0);
    await kind('Anime');
    expect(find.text('Searching local titles…'), findsOneWidget);
    expect(find.text('No matching titles.'), findsNothing);
    await search('蓝色列车');
    expect(find.text(_sample.title), findsOneWidget);
    await search('蓝色信封');
    await kind('Books');
    ready.complete(
      '15\t17\t\t20250401\ttv\t\t\t\t列车\t\t\t藍色信封\n'
      '88\t15\t\t20250401\ttv\t\t\t\t蓝色信封\t\t\t白色信封',
    );
    await _frames(t);
    expect(find.text('Book'), findsNothing);
    await kind('Anime');
    expect(find.text(_sample.title), findsOneWidget);
    await search('白色信封');
    expect(find.text(_sample.title), findsNothing);
    await search('藍色列車');
    expect(find.text(_sample.title), findsNothing); // Tags remain literal.
    expect(loads, 1);
    expect(f.api.calls, isEmpty);
  });

  testWidgets('Duplicate localized anime titles keep ratings and progress', (
    t,
  ) async {
    final f = _Fixture(
      loadTitles: () async => [
        for (final id in [5, 6, 7])
          '$id\t\t\t20250101\ttv\t\t\t\t星之日记\t\tStar Diary\t',
      ].join('\n'),
    );
    await f.setup(t, mainland: false, size: const Size(320, 920));
    final session = f.app.bangumi;
    await f.app.catalog.index.prepare();
    await session.save(
      const BangumiEntry(
        subject: BangumiSubject(id: 5, nameCn: '星之日记', eps: 12),
        progress: 7,
        rate: 8,
      ),
    );
    await session.save(
      const BangumiEntry(
        subject: BangumiSubject(id: 6, nameCn: '星之日记 第二部分', eps: 13),
        progress: 3,
        rate: 9,
      ),
    );
    await t.pumpWidget(
      f.host(BangumiHub(controller: f.app, embedded: true), scale: 1.3),
    );
    await _frames(t);
    String line(String progress) =>
        t.widget<Text>(find.textContaining(progress)).data!;
    Future<void> search(String query) async {
      await t.enterText(find.byType(TextField), query);
      await _frames(t);
    }

    final extra = find.byWidgetPredicate((w) => w is Text && w.data == '第二部分');
    expect(extra, findsNothing);
    await search('星之日记');
    expect(find.text('Star Diary'), findsNWidgets(2));
    expect(line('7 / 12'), contains('★ 8'));
    expect(line('7 / 12'), isNot(contains('星之日记')));
    expect(line('3 / 13'), contains('★ 9'));
    expect(extra, findsOneWidget);
    await search('第二部分');
    expect(find.text('Star Diary'), findsOneWidget);
    expect(extra, findsNothing);
    await search('星之日记');
    for (final alternative in ['星之日记', '']) {
      await session.save(
        BangumiEntry(
          subject: BangumiSubject(id: 7, name: '星之日记 新作', nameCn: alternative),
        ),
      );
      await _frames(t);
      expect(find.text('Star Diary'), findsNWidgets(3));
      expect(line('7 / 12'), isNot(contains('星之日记')));
      expect(extra, findsNothing);
    }
    await session.save(
      const BangumiEntry(
        subject: BangumiSubject(id: 7, name: '星之日记 新作', nameCn: '星空手札'),
      ),
    );
    await _frames(t);
    expect(find.text('星空手札'), findsOneWidget);
    expect(find.text('星之日记 第二部分'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  for (final state in ['active', 'disabled', 'left', 'disposed']) {
    testWidgets(
      'A busy sync only loads the visible anime list when ready ($state)',
      (t) async {
        final session = _BusySession();
        final app = AppController(bangumi: session);
        addTearDown(app.dispose);
        final f = _Fixture();
        addTearDown(f.app.dispose);
        await t.pumpWidget(f.host(BangumiHub(controller: app, embedded: true)));
        await _frames(t);
        expect(session.loads, isEmpty);
        if (state == 'left') {
          await _tap(t, find.text('Stats'));
        } else if (state == 'disabled') {
          session.automatic = false;
        } else if (state == 'disposed') {
          await t.pumpWidget(const SizedBox.shrink());
        }
        session.complete();
        await _frames(t);
        expect(session.loads, state == 'active' ? [2] : isEmpty);
        if (state == 'left') {
          await _tap(t, find.text('Library'));
          expect(session.loads, [2]);
        }
      },
    );
  }

  testWidgets(
    'Completed anime do not invent episode marks or include specials',
    (t) async {
      final f = _Fixture();
      await f.setup(t, mainland: false);
      final session = f.app.bangumi;
      const completed = BangumiEntry(
        subject: BangumiSubject(
          id: 15,
          name: 'Show',
          eps: 12,
          totalEpisodes: 14,
        ),
        status: BangumiStatus.completed,
        rate: 8,
      );
      await session.save(completed);
      await t.pumpWidget(f.host(BangumiHub(controller: f.app, embedded: true)));
      await _frames(t);
      final bars = find.byType(LinearProgressIndicator);
      expect(find.text('Completed · 12 eps · ★ 8'), findsOneWidget);
      expect(bars, findsNothing);
      expect(session.entry(15)!.progress, 0);
      await session.save(
        completed.copyWith(
          subject: const BangumiSubject(
            id: 15,
            name: 'Show',
            totalEpisodes: 14,
          ),
        ),
      );
      await _frames(t);
      expect(find.text('Completed · ★ 8'), findsOneWidget);
      expect(bars, findsNothing);
      // Editing a collection preserves its existing per-episode marks.
      await session.removeLocal(15);
      await session.save(completed.copyWith(progress: 3));
      await _frames(t);
      expect(t.widget<LinearProgressIndicator>(bars).value, 3 / 12);
    },
  );

  testWidgets('Public group links keep their own directory and topic routes', (
    t,
  ) async {
    final f = _Fixture();
    await f.setup(t);
    Widget route(String path) =>
        bangumiPage(f.app, BangumiLink.parse('https://bgm.tv/$path')!);
    expect(route('group/all'), isA<BgmGroupsPage>());
    expect(route('group/discover'), isA<BgmGroupsPage>());
    expect((route('group/dev') as BgmGroupPage).name, 'dev');
    expect((route('group/topic/21') as BgmGroupTopicPage).id, 21);
    expect(route('subject/topic/21'), isA<BgmPostPage>());
    await t.pumpWidget(f.host(BangumiHub(controller: f.app)));
    await _frames(t);
    expect(find.text('Public groups'), findsOneWidget);
  });
  testWidgets(
    'Mode picker switches catalog without touching the English feed on mainland',
    (t) async {
      final f = _Fixture();
      await f.setup(t, mainland: false);
      await t.pumpWidget(ShioriApp(controller: f.app));
      await _frames(t);
      await _tap(t, find.byType(ViewingBrand));
      await _tap(t, find.text('Mainland'));
      await _tap(t, find.text('Use this mode'));
      expect(f.app.isMainland, isTrue);
      expect(f.english.log, isEmpty);
      expect(f.api.calls, containsAll(['calendar', 'trending']));
      expect(find.byType(BangumiFront), findsOneWidget);
      expect(find.text('Airing today'), findsOneWidget);
      await _tap(t, find.byTooltip('Search anime'));
      expect(find.byType(BgmBrowse), findsOneWidget);
      await _tap(t, find.byTooltip('Search by image'));
      expect(find.text('Choose an anime screenshot'), findsOneWidget);
      await t.pageBack();
      await _frames(t);
      await t.enterText(find.byType(TextField), 'https://bgm.tv/subject/15');
      await t.testTextInput.receiveAction(TextInputAction.search);
      await _frames(t);
      expect(find.byType(BangumiDetailScreen), findsOneWidget);
      expect(f.english.log, isEmpty);
      expect(t.takeException(), isNull);
    },
  );

  Future<void> showCredits(WidgetTester t, _Fixture f, String label) async {
    await t.pumpWidget(f.host(BangumiDetailScreen(controller: f.app, id: 15)));
    await _frames(t);
    final header = find.byWidgetPredicate(
      (w) => w is BgmLabel && w.text == label,
    );
    await t.scrollUntilVisible(
      header,
      320,
      scrollable: find.byType(Scrollable).first,
    );
    await _tap(
      t,
      find.descendant(of: header, matching: find.byType(IconButton)),
    );
    expect(find.byType(TextField), findsOneWidget);
    final section = label == 'Staff' ? 'persons' : 'characters';
    expect(
      t.widget<BgmScaffold>(find.byType(BgmScaffold)).url,
      'https://bgm.tv/subject/15/$section',
    );
  }

  testWidgets(
    'Same-name appearances filter to animation without a new lookup',
    (t) async {
      final f = _Fixture();
      await f.setup(t, size: const Size(420, 980));
      f.api.works = const [
        BangumiSubject(id: 305429, type: 1, name: 'Journey', relation: 'Lead'),
        BangumiSubject(id: 400602, name: 'Journey', relation: 'Lead'),
        BangumiSubject(id: 515759, name: 'Journey II', relation: 'Lead'),
      ];
      await t.pumpWidget(
        f.host(BgmPersonPage(controller: f.app, initial: _lead)),
      );
      await _frames(t);
      expect(find.text('Journey'), findsNWidgets(2));
      expect(
        t
            .widgetList<NouveauPosterCard>(find.byType(NouveauPosterCard))
            .map((w) => w.badgeFallback),
        contains('Anime · Lead'),
      );
      await _tap(t, find.text('Anime 2'));
      expect(find.text('Journey'), findsOneWidget);
      final grid = t.widget<BgmPosterGrid>(find.byType(BgmPosterGrid));
      expect(grid.items.map((item) => item.id), [400602, 515759]);
      await _tap(t, find.text('All 3'));
      expect(find.text('Journey'), findsNWidgets(2));
      expect(f.api.calls.where((c) => c == 'works/true/70'), hasLength(1));
    },
  );

  testWidgets(
    'Bangumi staff search reaches original creators beyond the preview without reloading',
    (t) async {
      final f = _Fixture();
      await f.setup(t);
      f.api.staff = [
        for (var i = 0; i < 862; i++)
          BangumiPerson(id: 100 + i, name: 'Artist $i', relation: '原画'),
        const BangumiPerson(
          id: 21,
          name: 'Author A',
          nameCn: '作者甲',
          relation: '原作',
        ),
        const BangumiPerson(
          id: 22,
          name: 'Author B',
          nameCn: '作者乙',
          relation: '原作 / 监修',
        ),
      ];
      await showCredits(t, f, 'Staff');
      expect(find.text('Artist 0'), findsOneWidget);
      expect(find.text('作者甲'), findsNothing);
      final field = find.byType(TextField);
      await t.enterText(field, '  原作  ');
      await _frames(t);
      expect(find.text('Artist 0'), findsNothing);
      expect(find.text('作者甲'), findsOneWidget);
      expect(find.text('作者乙'), findsOneWidget);
      await t.enterText(field, 'missing');
      await _frames(t);
      expect(find.text('No matching credits'), findsOneWidget);
      await _tap(t, find.byTooltip('Clear'));
      expect(find.text('Artist 0'), findsOneWidget);
      await t.enterText(field, 'AUThor B');
      await _frames(t);
      expect(find.text('作者甲'), findsNothing);
      expect(f.api.calls.where((c) => c == 'persons/15'), hasLength(1));
      await _tap(t, find.text('作者乙'));
      expect(f.api.calls, contains('person/false/22'));
    },
  );

  testWidgets(
    'Bangumi cast search matches the credited voice and keeps character IDs distinct',
    (t) async {
      final f = _Fixture();
      await f.setup(t);
      f.api.cast = const [
        BangumiPerson(id: 22, isCharacter: true, name: 'Another'),
        _lead,
      ];
      await showCredits(t, f, 'Characters & voices');
      await t.enterText(find.byType(TextField), '北川');
      await _frames(t);
      expect(find.text('Another'), findsNothing);
      expect(find.text('夏希'), findsOneWidget);
      expect(f.api.calls.where((c) => c == 'characters/15'), hasLength(1));
      await _tap(t, find.text('夏希'));
      expect(f.api.calls, contains('person/true/70'));
      await t.pageBack();
      await _frames(t);
      await _tap(t, find.text('CV  北川'));
      expect(f.api.calls, contains('person/false/22'));
    },
  );

  testWidgets(
    'Bangumi credits links open only the selected roster and share the same section',
    (t) async {
      final f = _Fixture();
      await f.setup(t, size: const Size(300, 640));
      for (final (section, title, name) in [
        ('persons', '制作人员', '北川'),
        ('characters', '角色与配音', '夏希'),
      ]) {
        f.api.calls.clear();
        final link = BangumiLink.parse('https://bgm.tv/subject/15/$section')!;
        await t.pumpWidget(
          f.host(bangumiPage(f.app, link), zh: true, scale: 1.3),
        );
        await _frames(t);
        expect(find.byType(BangumiDetailScreen), findsNothing);
        expect(find.byType(BgmCreditsList), findsOneWidget);
        expect(find.textContaining(title), findsOneWidget);
        expect(find.text(name), findsOneWidget);
        expect(
          t.widget<BgmScaffold>(find.byType(BgmScaffold)).url,
          link.siteUrl,
        );
        expect(f.api.calls, ['subject/15', '$section/15']);
      }
    },
  );

  testWidgets('A failed public subject check blocks credits until retry', (
    t,
  ) async {
    final f = _Fixture();
    await f.setup(t);
    f.api.calls.clear();
    f.api.fail = true;
    final link = BangumiLink.parse('https://bangumi.tv/subject/15/persons')!;
    await t.pumpWidget(f.host(bangumiPage(f.app, link)));
    await _frames(t);
    expect(f.api.calls, ['subject/15']);
    expect(find.byType(BangumiDetailScreen), findsNothing);
    expect(find.byType(BgmCreditsList), findsNothing);
    f.api.fail = false;
    f.api.staff = [];
    await _tap(t, find.byTooltip('Retry'));
    expect(find.text('No staff credits'), findsOneWidget);
    expect(f.api.calls, ['subject/15', 'subject/15', 'persons/15']);
  });

  testWidgets(
    'Cold subjects, warm character and rejected credential URLs stay on the correct service',
    (t) async {
      final f = _Fixture();
      await f.setup(t);
      await t.pumpWidget(
        ShioriApp(controller: f.app, initialLink: 'https://bgm.tv/subject/15'),
      );
      await _frames(t);
      expect(find.byType(BangumiDetailScreen), findsOneWidget);
      expect(find.text(_sample.title), findsWidgets);
      Future<void> send(String raw) =>
          t.binding.defaultBinaryMessenger.handlePlatformMessage(
            SystemChannels.navigation.name,
            const JSONMethodCodec().encodeMethodCall(
              MethodCall('pushRouteInformation', {'location': raw}),
            ),
            null,
          );
      await send('shiori://bangumi/character/70');
      await _frames(t);
      expect(find.byType(BgmPersonPage), findsOneWidget);
      expect(f.api.calls, contains('person/true/70'));
      final before = f.api.calls.length;
      await send('https://bgm.tv/subject/15?access_token=redacted');
      await _frames(t);
      expect(f.api.calls.length, before);
      expect(f.english.log, isEmpty);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'Guest episodes are marked by exact IDs, and rejected content never starts a source search',
    (t) async {
      final f = _Fixture();
      await f.setup(t);
      final app = f.app;
      await t.pumpWidget(
        f.host(AnimeDetailScreen(controller: app, infoUrl: _sample.siteUrl)),
      );
      await _frames(t);
      expect(find.byType(NouveauEpisodePillGrid), findsOneWidget);
      expect(f.english.log, isEmpty);
      await _tap(t, find.text('Add sources'));
      expect(find.byType(SourceSettingsScreen), findsOneWidget);
      await t.pageBack();
      await _frames(t);
      await _tap(t, find.text('Episodes'));
      expect(find.byType(BgmEpisodeList), findsOneWidget);
      await _tap(t, find.text('最后一班列车'));
      expect(find.byType(BgmEpisodePage), findsOneWidget);
      await _tap(t, find.text('Watched'));
      expect(app.bangumi.episodeState(101), BangumiEpisodeState.watched);
      expect(app.bangumi.episodeState(102), BangumiEpisodeState.none);
      expect(app.bangumi.entry(15)?.progress, 1);
      expect(app.bangumi.episodeState(201), BangumiEpisodeState.none);
      expect(f.sources.scans, 0);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'Source-only listing remains playable without inventing episodes or auto-syncing',
    (t) async {
      final f = _Fixture();
      await f.setup(t);
      final app = f.app;
      f.api.noEpisodes = true;
      f.sources.enabledCount = 2;
      await t.pumpWidget(f.host(BangumiDetailScreen(controller: app, id: 15)));
      await _frames(t);
      expect(find.byType(NouveauEpisodePillGrid), findsNothing);
      await _tap(t, find.text('Find episodes'));
      final picker = t.widget<NouveauEpisodePillGrid>(
        find.byType(NouveauEpisodePillGrid),
      );
      expect(picker.episodes.map((v) => v.number), [1, 7]);
      expect(f.sources.scans, 1);
      final item = picker.episodes.first.data as EpisodeItem;
      expect(bangumiWatch(item.watchUrl)?.episode, 0);
      await app.markBangumiPlayed('bgm:15', 1, item.watchUrl);
      expect(app.bangumi.entries, isEmpty);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('episode scanning can stop before a slow source responds', (
    t,
  ) async {
    final f = _Fixture();
    await f.setup(t);
    f.api.noEpisodes = true;
    f.sources.enabledCount = 2;
    final delay = f.sources.delay = Completer<void>();
    await t.pumpWidget(f.host(BangumiDetailScreen(controller: f.app, id: 15)));
    await _frames(t);
    final check = find.text('Check episodes');
    await t.ensureVisible(check);
    await _frames(t);
    final button = find.ancestor(
      of: check,
      matching: find.byWidgetPredicate((w) => w is TextButton),
    );
    final idle = t.getRect(button);
    await _tap(t, check);
    final spinner = find.byType(NouveauCinemaSpinner);
    expect(t.widget<NouveauCinemaSpinner>(spinner).icon, Icons.radar_rounded);
    expect(
      t.getRect(
        find.ancestor(
          of: spinner,
          matching: find.byWidgetPredicate((w) => w is TextButton),
        ),
      ),
      idle,
    );
    await _tap(t, find.text('Stop'));
    expect(f.sources.lastToken!.isCancelled, isTrue);
    expect(check, findsOneWidget);
    expect(spinner, findsNothing);
    delay.complete();
    await _frames(t);
    expect(find.byType(NouveauEpisodePillGrid), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets(
    'English search and linking keep one compact progress icon and ignore a cleared result',
    (t) async {
      final f = _Fixture();
      await f.setup(t);
      f.english.duplicates = true;
      final search = f.english.searchDelay = Completer<void>();
      final lookup = f.english.detailDelay = Completer<void>();
      await t.pumpWidget(
        f.host(EnglishMatches(controller: f.app, subject: _sample), dark: true),
      );
      await _frames(t);
      final spinner = find.byType(NouveauCinemaSpinner);
      expect(t.widget<NouveauCinemaSpinner>(spinner).icon, Icons.radar_rounded);
      expect(find.byType(NouveauStreamingShimmer), findsWidgets);
      search.complete();
      await _frames(t);
      final results = find.widgetWithText(ListTile, _english.enTitle);
      expect(results, findsNWidgets(2));
      final row = results.first;
      final before = t.getRect(row);
      await _tap(t, row);
      expect(t.getRect(row), before);
      expect(t.widget<NouveauCinemaSpinner>(spinner).icon, Icons.link_rounded);
      expect(
        t.widget<NouveauCinemaSpinner>(spinner).color,
        t.element(row).nouveau.accentInk,
      );
      await _tap(t, find.byTooltip('Clear'));
      expect(spinner, findsNothing);
      lookup.complete();
      await _frames(t);
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.byType(EnglishMatches), findsOneWidget);
      expect(f.app.linkedEnglishShows(15), isEmpty);

      // Repeating the query must still allow an explicit match.
      await _tap(t, find.widgetWithText(ActionChip, _english.enTitle));
      await _tap(t, row);
      await _tap(t, find.text('Cancel'));
      expect(spinner, findsNothing);
      expect(f.app.linkedEnglishShows(15), isEmpty);
      await _tap(t, row);
      await _tap(t, find.text('Link season'));
      expect(f.app.linkedEnglishShows(15), [_english.infoUrl]);
      expect(find.byType(AnimeDetailScreen), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'late linked detail cannot replace the page below a closing search',
    (t) async {
      final f = _Fixture();
      await f.setup(t);
      await f.app.linkBangumi(_english.slug, 15);
      final lookup = f.english.detailDelay = Completer<void>();
      await t.pumpWidget(f.host(const Text('Original')));
      final navigator = t.state<NavigatorState>(find.byType(Navigator));
      unawaited(
        navigator.push<void>(
          MaterialPageRoute(
            builder: (_) => EnglishMatches(controller: f.app, subject: _sample),
          ),
        ),
      );
      await _frames(t);
      await _tap(t, find.widgetWithText(ListTile, _english.slug));
      expect(f.english.log, [_english.infoUrl]);
      navigator.pop();
      lookup.complete();
      await _frames(t);
      expect(find.text('Original'), findsOneWidget);
      expect(find.byType(AnimeDetailScreen), findsNothing);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'A verified English match still requires an explicit confirmation and can be removed',
    (t) async {
      final f = _Fixture();
      await f.setup(t, mainland: false);
      final app = f.app;
      await t.pumpWidget(
        f.host(
          AnimeDetailScreen(
            controller: app,
            infoUrl: _english.infoUrl,
            initialDetail: _english,
          ),
        ),
      );
      await _frames(t);
      expect(app.bangumiSubjectFor('train'), isNull);
      await _tap(t, find.text('Link Bangumi'));
      await _tap(t, find.text(_sample.title));
      expect(app.bangumiSubjectFor('train'), isNull);
      await _tap(t, find.text('Link season'));
      expect(app.bangumiSubjectFor('train'), 15);
      expect(app.linkedEnglishShows(15), [_english.infoUrl]);
      expect(f.api.calls, contains('subject/15'));
      await _tap(t, find.byTooltip('Change match'));
      await _tap(t, find.text('Unlink and keep progress'));
      expect(app.bangumiSubjectFor('train'), isNull);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'connection spinner stays inline at narrow widths in both themes',
    (t) async {
      final f = _Fixture();
      await f.setup(t, size: const Size(312, 720));
      // Keep the simulated one-second failure on the mocked HTTP client.
      f.app.network.configure(
        '',
        {},
        bangumiConnection: BangumiConnection.direct,
      );
      for (final dark in [false, true]) {
        await t.pumpWidget(
          f.host(ConnectionSettings(controller: f.app), dark: dark, scale: 1.3),
        );
        await _frames(t);
        final row = find.widgetWithText(
          PrismListRow,
          'Bangumi API · api.bgm.tv',
        );
        final idle = t.getRect(
          find.descendant(of: row, matching: find.byIcon(Icons.replay_rounded)),
        );
        HttpOverrides.runZoned(
          t.widget<PrismListRow>(row).onTap!,
          createHttpClient: (_) => _SlowProbe(),
        );
        await t.pump();
        final loading = find.byType(NouveauCinemaSpinner);
        expect(t.getRect(loading), idle);
        expect(
          t.widget<NouveauCinemaSpinner>(loading).color,
          t.element(row).nouveau.accentInk,
        );
        await t.pump(const Duration(seconds: 1));
        expect(loading, findsNothing);
        expect(t.takeException(), isNull);
      }
    },
  );

  testWidgets('Connections preview stays isolated from the app until saved', (
    t,
  ) async {
    final f = _Fixture();
    await f.setup(t, size: const Size(495, 1760));
    final app = f.app;
    await t.pumpWidget(f.host(ConnectionSettings(controller: app)));
    await _frames(t);
    await t.enterText(find.byType(TextField), 'user:pass@host:3128');
    await _frames(t);
    expect(find.text('Test without saving'), findsNothing);
    await t.enterText(find.byType(TextField), 'localhost:3128');
    await _frames(t);
    expect(find.text('Test without saving'), findsOneWidget);
    expect(find.text('Testing unsaved settings'), findsOneWidget);
    await _tap(t, find.text('Test without saving'));
    // Flutter's test HTTP client rejects every request. No saved proxy or
    // credential should change when a user tries a draft, even on failure.
    await _frames(t);
    for (final title in [
      'AniList · graphql.anilist.co',
      '9anime · 9anime.ms',
    ]) {
      final row = find.widgetWithText(PrismListRow, title);
      expect(
        t.widget<PrismListRow>(row).subtitle,
        startsWith('Proxy · Unavailable'),
      );
    }
    expect(
      find.textContaining('Unavailable'),
      findsNWidgets(WatchProbe.values.length),
    );
    expect(find.textContaining('Browse via jsDelivr'), findsOneWidget);
    expect(app.network.address, isEmpty);
    await _tap(t, find.text('AniList'));
    await _tap(t, find.text('9anime, native playback and downloads'));
    expect(find.text('Test without saving'), findsNothing);
    expect(find.textContaining('Select a service'), findsOneWidget);
    await _tap(t, find.text('AniList'));
    await _tap(t, find.text('Save connection settings'));
    expect(app.network.address, 'localhost:3128');
    expect(app.network.services, {NetworkService.aniList});
    expect(app.network.routed(WatchProbe.bangumi.uri), isFalse);
    expect(app.network.routed(WatchProbe.aniList.uri), isTrue);
    await _tap(t, find.byTooltip('Reset'));
    expect(app.network.address, 'localhost:3128');
    await _tap(t, find.text('Save connection settings'));
    expect(app.network.address, isEmpty);
    expect(t.takeException(), isNull);
  });

  testWidgets(
    'Bangumi connection drafts are separate from the active session',
    (t) async {
      final f = _Fixture();
      await f.setup(t, size: const Size(390, 920));
      final app = f.app;
      f.api.calls.clear();
      await t.pumpWidget(f.host(ConnectionSettings(controller: app)));
      await _frames(t);
      final modes = find.byType(PrismSegmentedPill<BangumiConnection>);
      Finder option(String label) =>
          find.descendant(of: modes, matching: find.text(label));
      final cover = find.widgetWithText(PrismListRow, 'Covers · lain.bgm.tv');
      await _tap(t, option('Direct'));
      expect(t.widget<PrismListRow>(cover).subtitle, 'Direct');
      await t.tap(cover);
      await _frames(t);
      expect(app.network.bangumiConnection, BangumiConnection.auto);
      expect(f.api.calls, isEmpty);
      await _tap(t, option('ECH'));
      expect(t.widget<PrismListRow>(cover).subtitle, 'ECH');
      expect(find.textContaining('AliDNS'), findsOneWidget);
      await _tap(t, find.text('Save'));
      expect(app.network.bangumiConnection, BangumiConnection.ech);
      expect(f.api.calls, ['calendar', 'trending']);
      await t.pumpWidget(
        f.host(ConnectionSettings(controller: app), zh: true, dark: true),
      );
      await _frames(t);
      expect(
        t.widget<PrismSegmentedPill<BangumiConnection>>(modes).selected,
        BangumiConnection.ech,
      );
      expect(find.textContaining('阿里公共 DNS'), findsOneWidget);
      await _tap(t, option('直连'));
      await _tap(t, find.text('保存'));
      expect(app.network.bangumiConnection, BangumiConnection.direct);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('Custom Bangumi API and image endpoints validate and persist', (
    t,
  ) async {
    final f = _Fixture();
    await f.setup(t, size: const Size(495, 1900));
    final app = f.app;
    f.api.calls.clear();
    await t.pumpWidget(f.host(ConnectionSettings(controller: app)));
    await _frames(t);

    await _tap(t, find.text('Custom Bangumi endpoints'));
    final apiField = find.widgetWithText(TextField, 'Bangumi API (api.bgm.tv)');
    final imgField = find.widgetWithText(
      TextField,
      'Bangumi image host (lain.bgm.tv)',
    );
    await t.enterText(apiField, 'http://insecure.example.com');
    await _frames(t);
    expect(find.textContaining('public HTTPS URL'), findsOneWidget);
    expect(find.text('Test without saving'), findsNothing);

    await t.enterText(apiField, 'https://bgm-api.example.com/v');
    await t.enterText(imgField, 'bgm-img.example.com');
    await _frames(t);
    expect(
      find.widgetWithText(PrismListRow, 'Bangumi API · bgm-api.example.com'),
      findsOneWidget,
    );
    final coverRow = find.widgetWithText(
      PrismListRow,
      'Covers · bgm-img.example.com',
    );
    expect(coverRow, findsOneWidget);
    expect(t.widget<PrismListRow>(coverRow).subtitle, 'Custom');
    expect(app.network.bangumiEndpoints.isEmpty, isTrue);

    await _tap(t, find.text('Save'));
    expect(app.network.bangumiEndpoints.api, 'https://bgm-api.example.com/v');
    expect(app.network.bangumiEndpoints.image, 'https://bgm-img.example.com');
    expect(f.api.calls, ['calendar', 'trending']);

    await _tap(t, find.text('Reset to official'));
    await _tap(t, find.text('Save'));
    expect(app.network.bangumiEndpoints.isEmpty, isTrue);
    expect(t.takeException(), isNull);
  });

  testWidgets(
    'A route change retries a pending Home after saving, without blocking it',
    (t) async {
      final f = _Fixture();
      await f.setup(t);
      final app = f.app;
      f.api.calls.clear();
      final delay = f.api.calendarDelay = Completer<void>();
      final first = app.catalog.refresh();
      await app.setNetwork('', {}, bangumiConnection: BangumiConnection.direct);
      expect(app.network.bangumiConnection, BangumiConnection.direct);
      expect(f.api.calls, ['calendar', 'trending']);
      delay.complete();
      await first;
      await _frames(t);
      expect(f.api.calls, ['calendar', 'trending', 'calendar', 'trending']);
      f.api.calls.clear();
      await app.setNetwork('localhost:3128', {NetworkService.aniList});
      expect(f.api.calls, isEmpty);
      await app.setNetwork('localhost:3128', {NetworkService.bangumi});
      await _frames(t);
      expect(f.api.calls, ['calendar', 'trending']);
    },
  );

  testWidgets(
    'Offline results show the matched alias without a remote lookup',
    (t) async {
      final f = _Fixture(
        loadTitles: () async =>
            '1\t\t\t20231021\ttv\t\t\t\t药屋少女的呢喃\t薬屋のひとりごと\t\t藥師少女的獨語\n'
            '2\t\t\t20250111\ttv\t\t\t\t第二季\t\t\t藥師少女的獨語 第二季',
      );
      await f.setup(t);
      f.api.calls.clear();
      await t.pumpWidget(f.host(BgmBrowse(controller: f.app, offline: true)));
      await _frames(t);
      final field = find.byType(TextField);
      await t.enterText(field, '药师少女');
      await _frames(t);
      expect(find.text('第二季'), findsOneWidget);
      await t.enterText(field, '药师少女的独语');
      await t.testTextInput.receiveAction(TextInputAction.search);
      await _frames(t);
      expect(find.text('药屋少女的呢喃'), findsOneWidget);
      expect(find.text('藥師少女的獨語'), findsOneWidget);
      expect(find.text('第二季'), findsNothing);
      expect(t.widget<TextField>(field).controller!.text, '药师少女的独语');
      expect(f.api.calls, isEmpty);
      expect(f.english.log, isEmpty);
    },
  );

  testWidgets('Offline credits leave the first title visible at large text', (
    t,
  ) async {
    final f = _Fixture();
    const size = Size(320, 568);
    await f.setup(t, size: size);
    await t.pumpWidget(
      f.host(
        BgmScaffold(
          title: '探索 Bangumi',
          child: BgmBrowse(
            controller: f.app,
            offline: true,
            initialQuery: '夏日',
          ),
        ),
        zh: true,
        scale: 1.35,
      ),
    );
    await _frames(t);
    final card = find.byType(Card, skipOffstage: false);
    expect(card, findsOneWidget);
    expect(t.getRect(card).bottom, lessThanOrEqualTo(size.height));
    final note = t.widget<NouveauNoticeBanner>(
      find.byType(NouveauNoticeBanner),
    );
    expect(note.message, contains('CC BY 4.0'));
    expect(note.message, contains('bangumi-data ${TitleIndex.version}'));
    expect(note.onTap, isNotNull);
    expect(find.byTooltip('查看数据来源'), findsOneWidget);
  });

  testWidgets('Offline search, tag filters, direct ID and secret rejection', (
    t,
  ) async {
    final f = _Fixture();
    await f.setup(t);
    final app = f.app;
    await t.pumpWidget(
      f.host(BgmBrowse(controller: app, tag: '日常', year: 2025)),
    );
    await _frames(t);
    expect(f.api.calls.last, 'search//2/heat/日常/>=2025-01-01<2026-01-01');
    await _tap(t, find.byKey(const ValueKey('bgm-type-picker')));
    await _tap(t, find.text('Offline'));
    final count = f.api.calls.length;
    await t.enterText(find.byType(TextField), '夏日');
    await t.testTextInput.receiveAction(TextInputAction.search);
    await _frames(t);
    expect(find.text(_sample.title), findsOneWidget);
    expect(f.api.calls.length, count);
    await t.enterText(find.byType(TextField), 'access%5ftoken%3Dredacted');
    await t.testTextInput.receiveAction(TextInputAction.search);
    await _frames(t);
    expect(f.api.calls.length, count);
    expect(find.textContaining('redacted'), findsNothing);
    expect(t.widget<TextField>(find.byType(TextField)).controller!.text, '夏日');
    await t.enterText(find.byType(TextField), '#15');
    await t.testTextInput.receiveAction(TextInputAction.search);
    await _frames(t);
    expect(find.byType(BangumiDetailScreen), findsOneWidget);
    await t.pageBack();
    await _frames(t);
    expect(t.widget<TextField>(find.byType(TextField)).controller!.text, '夏日');
    expect(f.english.log, isEmpty);
    expect(t.takeException(), isNull);
  });

  testWidgets('Rating sort preserves recent order for tied shows', (t) async {
    final f = _Fixture();
    await f.setup(t);
    final shelf = BangumiShelf();
    for (var i = 0; i < 34; i++) {
      shelf.put(
        BangumiEntry(
          subject: BangumiSubject(id: i + 100, name: 'Show $i'),
          rate: i < 2 ? 9 : i % 4 + 5,
          updatedAt: 1700000000 - (i < 2 ? 0 : i),
        ),
        enqueue: false,
      );
    }
    await BangumiStore().save(null, shelf.toJson());
    await f.app.bangumi.bootstrap(fetchRemote: false);
    await t.pumpWidget(f.host(BangumiHub(controller: f.app, embedded: true)));
    await _frames(t);
    Iterable<String?> firstShows() => t
        .widgetList<Text>(find.byType(Text))
        .map((text) => text.data)
        .where((name) => name?.startsWith('Show ') ?? false)
        .take(3);
    expect(firstShows(), ['Show 0', 'Show 1', 'Show 2']);
    await _tap(t, find.byTooltip('Sort by my rating'));
    expect(firstShows(), ['Show 0', 'Show 1', 'Show 3']);
    await t.enterText(find.byType(TextField), 'missing');
    await _frames(t);
    expect(firstShows(), isEmpty);
    await t.enterText(find.byType(TextField), '');
    await _frames(t);
    await _tap(t, find.byTooltip('Sort by update time'));
    expect(firstShows(), ['Show 0', 'Show 1', 'Show 2']);
  });

  testWidgets('Stats apply hidden edits on return and visible edits at once', (
    t,
  ) async {
    final f = _Fixture();
    await f.setup(t);
    final route = ValueNotifier(0);
    addTearDown(route.dispose);
    Future<void> rate(int value) async {
      await t.runAsync(
        () => f.app.bangumi.save(BangumiEntry(subject: _sample, rate: value)),
      );
      await _frames(t);
    }

    await rate(7);
    await t.pumpWidget(
      f.host(
        ValueListenableBuilder<int>(
          valueListenable: route,
          child: BangumiHub(controller: f.app, embedded: true),
          builder: (_, index, hub) => IndexedStack(
            index: index,
            children: [hub!, const SizedBox.shrink()],
          ),
        ),
      ),
    );
    // Finish the strip's initial reveal before scrolling to another tab.
    await _frames(t);
    await _tap(t, find.text('Stats'));
    expect(find.text('7.00'), findsOneWidget);
    await _tap(t, find.text('Library'));
    await rate(8);
    expect(find.text('8.00', skipOffstage: false), findsNothing);
    await _tap(t, find.text('Stats'));
    expect(find.text('8.00'), findsOneWidget);
    route.value = 1;
    await _frames(t);
    await rate(9);
    expect(find.text('9.00', skipOffstage: false), findsNothing);
    route.value = 0;
    await _frames(t);
    expect(find.text('9.00'), findsOneWidget);
    await rate(6);
    expect(find.text('6.00'), findsOneWidget);
  });

  testWidgets('Stats count marks for anime and labels once per title', (
    t,
  ) async {
    final f = _Fixture();
    await f.setup(t, size: const Size(440, 1260));
    await t.pumpWidget(f.host(BangumiHub(controller: f.app)));
    await _tap(t, find.text('On-device stats'));
    expect(find.text('—'), findsOneWidget);
    expect(find.byType(BgmScoreBars), findsNothing);

    await t.runAsync(() async {
      for (final entry in const [
        BangumiEntry(
          subject: _sample,
          progress: 8,
          rate: 7,
          tags: ['Music', 'Music', 'School'],
        ),
        BangumiEntry(
          subject: BangumiSubject(id: 91, name: 'Book', type: 1),
          progress: 110,
          rate: 8,
          tags: ['Music'],
        ),
        BangumiEntry(
          subject: BangumiSubject(id: 92, name: 'Show'),
          progress: 21,
          status: BangumiStatus.onHold,
        ),
      ]) {
        await f.app.bangumi.save(entry);
      }
    });
    await _frames(t);
    expect(find.text('29'), findsOneWidget);
    expect(find.text('7.50'), findsOneWidget);
    expect(t.widget<BgmScoreBars>(find.byType(BgmScoreBars)).ratings, {
      7: 1,
      8: 1,
    });
    expect(find.text('Music · 2'), findsOneWidget);
    expect(find.text('School · 1'), findsOneWidget);
  });

  testWidgets('Play controls are available before the remote episode list', (
    t,
  ) async {
    final f = _Fixture();
    await f.setup(t);
    f.api.delay = Completer<void>();
    f.sources.enabledCount = 1;
    await t.pumpWidget(f.host(BangumiDetailScreen(controller: f.app, id: 15)));
    await _frames(t);
    expect(find.text(_sample.title), findsOneWidget);
    expect(find.text('Find episodes'), findsOneWidget);
    expect(f.api.calls, isNot(contains('recommendations')));
    await _tap(t, find.text('Find episodes'));
    final grid = t.widget<NouveauEpisodePillGrid>(
      find.byType(NouveauEpisodePillGrid),
    );
    expect(grid.episodes.map((v) => v.number), [1, 7]);
    f.api.delay!.complete();
    await _frames(t);
    expect(
      t
          .widget<NouveauEpisodePillGrid>(find.byType(NouveauEpisodePillGrid))
          .episodes,
      hasLength(12),
    );
    expect(f.sources.scans, 1);
  });

  testWidgets('Opening a saved Bangumi card offline keeps its verified type', (
    t,
  ) async {
    final f = _Fixture();
    await f.setup(t);
    f.api.fail = true;
    for (final type in [1, 3, 4, 6, null, 2]) {
      final subject = BangumiSubject(
        id: 301,
        name: 'Local title',
        type: type ?? 2,
      );
      final json = subject.toCard().toJson();
      if (type == null) json.remove('bangumiType');
      final item = AnimeCardItem.fromJson(json);
      await f.app.toggleBookmark(item);
      await t.pumpWidget(f.host(BangumiShelfPane(controller: f.app)));
      await _frames(t);
      await _tap(t, find.byType(NouveauPosterCard));
      expect(find.byType(BangumiDetailScreen), findsOneWidget);
      expect(
        find.text('Add sources'),
        type == 2 ? findsOneWidget : findsNothing,
      );
      if (type == 1) expect(find.text('Books'), findsWidgets);
      if (type == null) {
        expect(find.text('Could not load the title.'), findsOneWidget);
      }
      expect(f.sources.scans, 0);
      await f.app.toggleBookmark(item);
    }
  });

  testWidgets('Offline bookmarks do not turn books into playable series', (
    t,
  ) async {
    final f = _Fixture();
    await f.setup(t);
    final app = f.app;
    const book = BangumiSubject(id: 301, name: 'Offline book', type: 1);
    final item = AnimeCardItem.fromJson(book.toCard().toJson());
    await app.toggleBookmark(item);
    f.api.fail = true;
    for (final page in [
      AnimeDetailScreen(
        controller: app,
        infoUrl: book.siteUrl,
        initialItem: item,
      ),
      BangumiDetailScreen(controller: app, id: book.id),
    ]) {
      await t.pumpWidget(f.host(page));
      await _frames(t);
      expect(find.text('Offline book'), findsWidgets);
      expect(find.text('Books'), findsWidgets);
      expect(find.text('Add sources'), findsNothing);
      expect(find.byType(NouveauEpisodePillGrid), findsNothing);
      expect(f.sources.scans, 0);
    }
  });

  testWidgets(
    'Newly aired chapters refresh once and a missing key never counts as a watch',
    (t) async {
      final f = _Fixture();
      await f.setup(t, mainland: false);
      final app = f.app;
      await app.linkBangumi('train', 15);
      app.catalog.remember(_sample, [_episodes.first]);
      const url = 'https://9anime.ms/watch/train/2';
      final both = await Future.wait([
        app.catalog.exactEpisode(15, 2, url),
        app.catalog.exactEpisode(15, 2, url),
      ]);
      expect(both.map((e) => e?.id), [102, 102]);
      expect(f.api.calls.where((v) => v == 'episodes/15'), hasLength(1));
      expect(await app.markBangumiPlayed('train', 2, url), isTrue);
      expect(await app.markBangumiPlayed('train', 13, '/missing'), isFalse);
      expect(app.bangumi.episodeState(102), BangumiEpisodeState.watched);
      expect(app.bangumi.episodeState(101), BangumiEpisodeState.none);
      expect(f.api.calls.where((v) => v == 'episodes/15'), hasLength(1));
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('Picks only expand eligible titles after a cold local lookup', (
    t,
  ) async {
    final api = _Api();
    final ready = Completer<String>();
    var loads = 0;
    final app = AppController(
      bangumi: _PicksShelf([
        const BangumiEntry(
          subject: _sample,
          tags: ['tag only'],
          comment: 'note only',
        ),
        BangumiEntry(subject: _more[0], isPrivate: true),
        BangumiEntry(subject: _more[1], rate: 5),
        BangumiEntry(subject: _more[2], status: BangumiStatus.wish),
      ], client: api),
      titleIndex: TitleIndex(
        load: () {
          loads++;
          return ready.future;
        },
      ),
    );
    addTearDown(app.dispose);
    await t.pumpWidget(MaterialApp(home: BgmPicksPage(app: app)));
    await _frames(t);
    Future<void> search(String value) async {
      await t.enterText(find.byType(TextField), value);
      await _frames(t);
    }

    await search('Summer Train');
    await search('Ex');
    expect(loads, 0);
    await search('Express 30');
    expect(loads, 1);
    expect(find.text('Searching local titles…'), findsOneWidget);
    final privacy = find.text('Show private titles this time');
    await _tap(t, privacy);
    await search('蓝色信封');
    await _tap(t, privacy);
    ready.complete(
      [
        for (final id in [15, 30, 31, 32])
          '$id\t\t\t20250101\ttv\t\t\t\t列车\t\tExpress $id\t藍色信封',
      ].join('\n'),
    );
    await _frames(t);
    expect(find.widgetWithText(ListTile, 'Express 15'), findsOneWidget);
    expect(find.text('Express 30'), findsNothing);
    await _tap(t, privacy);
    expect(find.text('Express 30'), findsOneWidget);
    expect(find.text('Express 31'), findsNothing);
    expect(find.text('Express 32'), findsNothing);
    expect(find.byType(InputChip), findsOneWidget);
    await search('Express');
    await _tap(t, find.widgetWithText(ListTile, 'Express 30'));
    expect(find.byType(InputChip), findsNWidgets(2));
    await _tap(t, privacy);
    expect(find.byType(InputChip), findsOneWidget);
    expect(find.text('Express 30'), findsNothing);
    for (final query in ['Express 30', 'tag only', 'note only']) {
      await search(query);
      expect(find.text('No matching titles'), findsOneWidget);
    }
    expect(loads, 1);
    expect(api.calls, isEmpty);
  });

  testWidgets(
    'Personal picks search the displayed title and each local alias',
    (t) async {
      final f = _Fixture(englishLabel: 'Sea-side Express');
      await f.setup(t);
      await f.app.catalog.prepareTitles();
      await f.app.bangumi.markWatched(_sample, _episodes.first);
      await t.pumpWidget(f.host(BgmPicksPage(app: f.app)));
      await _frames(t);
      for (final q in [
        'unrelated keyword',
        'sea-SIDE',
        'train TO',
        '夏の',
        '图书馆',
      ]) {
        await t.enterText(find.byType(TextField), q);
        await _frames(t);
        expect(
          find.text('No matching titles'),
          q.startsWith('unrelated') ? findsOneWidget : findsNothing,
        );
      }
      expect(f.api.calls, isNot(contains('recommendations')));
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('Picks reuse eligible shows until the collection changes', (
    t,
  ) async {
    final f = _Fixture();
    await f.setup(t);
    await f.app.catalog.prepareTitles();
    final probe = _Candidate();
    final item = BangumiEntry(subject: probe, rate: 9);
    final session = f.app.bangumi;
    await session.save(item);
    await session.save(const BangumiEntry(subject: _sample));
    await t.pumpWidget(f.host(BgmPicksPage(app: f.app)));
    await _frames(t);
    final initial = probe.reads;
    expect(initial, greaterThan(0));
    final row = find.widgetWithText(ListTile, probe.title);
    final chip = find.widgetWithText(InputChip, probe.title);
    for (final q in ['Spr', 'Spring']) {
      await t.enterText(find.byType(TextField), q);
      await _frames(t);
      expect(row, findsOneWidget);
    }
    await _tap(t, row);
    expect(chip, findsNothing);
    await _tap(t, row);
    expect(chip, findsOneWidget);
    expect(probe.reads, initial);
    await session.save(item.copyWith(rate: 5));
    await _frames(t);
    expect(row, findsNothing);
    expect(chip, findsNothing);
    await session.save(item);
    await _frames(t);
    expect(row, findsOneWidget);
    expect(chip, findsNothing);
    expect(f.api.calls, isNot(contains('recommendations')));
  });

  testWidgets('Subscription downloads never offer an unavailable English dub', (
    t,
  ) async {
    final f = _Fixture();
    await f.setup(t);
    await f.app.setPreferredAudio(AudioTrack.dub);
    f.sources.enabledCount = 1;
    await t.pumpWidget(f.host(BangumiDetailScreen(controller: f.app, id: 15)));
    await _frames(t);
    await _tap(t, find.text('Download episodes'));
    expect(
      find.descendant(
        of: find.byType(NouveauGlassBottomSheet),
        matching: find.text('Download episodes'),
      ),
      findsOneWidget,
    );
    expect(find.text('DUB'), findsNothing);
    expect(find.text('Select all available'), findsOneWidget);
    expect(f.app.preferredAudio, AudioTrack.dub);
    expect(t.takeException(), isNull);
  });

  testWidgets('Player discussions require the matching current episode', (
    t,
  ) async {
    final f = _Fixture();
    await f.setup(t);
    final app = f.app;
    app.catalog.remember(_sample, _episodes);
    Widget panel(int number, int id) => f.host(
      ListView(
        children: [
          BangumiSourcePanel(
            controller: app,
            detail: _sample.playback(_episodes),
            slug: 'bgm:15',
            currentEpisode: number,
            watchUrl: bangumiWatchUrl(15, id, number),
          ),
        ],
      ),
    );
    await t.pumpWidget(panel(1, 101));
    await _frames(t);
    expect(find.text('EP 1 discussion'), findsOneWidget);
    for (final id in [0, 101, 201]) {
      await t.pumpWidget(panel(2, id));
      await _frames(t);
      expect(find.textContaining('discussion'), findsNothing);
    }
    await app.linkBangumi('train', 15);
    await t.pumpWidget(
      f.host(
        ListView(
          children: [
            BangumiSourcePanel(
              controller: app,
              detail: _english,
              slug: 'train',
              currentEpisode: 1,
              watchUrl: _english.episodes.first.watchUrl,
            ),
          ],
        ),
      ),
    );
    await _frames(t);
    expect(find.text('EP 1 discussion'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  test(
    'Local recommendations combine evidence and keep account data off the wire',
    () async {
      final api = _DiscoveryApi();
      final catalog = BangumiCatalog(api);
      addTearDown(catalog.dispose);
      final entries = [
        const BangumiEntry(subject: _sample, rate: 8),
        BangumiEntry(
          subject: _more[0],
          status: BangumiStatus.completed,
          rate: 9,
        ),
        BangumiEntry(subject: _more[1]),
        BangumiEntry(subject: _more[2], rate: 10, isPrivate: true),
        BangumiEntry(subject: _more[3], status: BangumiStatus.dropped),
        BangumiEntry(subject: _more[4], rate: 2),
        BangumiEntry(subject: _more[5], status: BangumiStatus.wish),
      ];
      expect(discoverySeeds(entries).map((e) => e.subjectId), [30, 15, 31]);
      final result = await discoveryPicks(
        catalog,
        entries,
        entries.map((e) => e.subjectId).toSet(),
      );
      expect(api.calls, ['similar/30', 'similar/15', 'similar/31']);
      expect(result.unavailable, 1);
      expect(result.items.map((v) => v.subject.id), [37, 36]);
      expect(result.items.first.reasons.map((v) => v.from.id), [30, 15]);
    },
  );
  test(
    'Tag recommendations expand a selected thin row without sharing library tags',
    () async {
      final api = _Api()
        ..noRecommendations = true
        ..filtered = (_) => [_sample, _more[1], _more[1], _more[0]];
      final catalog = BangumiCatalog(api, cache: _Cache());
      addTearDown(catalog.dispose);
      addTearDown(api.dispose);
      const thin = BangumiSubject(id: 15, name: 'Train');
      final entries = [
        const BangumiEntry(
          subject: thin,
          rate: 8,
          tags: ['personal'],
          comment: 'note',
        ),
        BangumiEntry(subject: _more[0], isPrivate: true),
      ];
      final result = await discoveryPicks(catalog, entries, {15, 30});
      expect(api.calls, [
        'recommendations',
        'subject/15',
        'search//2/heat/日常治愈/',
      ]);
      expect(result.items.single.subject.id, 31);
      expect(result.items.single.reasons.single.tag, '日常 · 治愈');

      api.calls.clear();
      catalog.remember(_sample, _episodes);
      await discoveryPicks(catalog, entries, {15});
      expect(api.calls, ['recommendations', 'search//2/heat/日常治愈/']);
    },
  );

  test(
    'Tag recommendations broaden only when no other matching titles remain',
    () async {
      final api = _Api()
        ..noRecommendations = true
        ..filtered = (tags) => [
          _sample,
          const BangumiSubject(id: 99, type: 1),
          const BangumiSubject(id: 98, nsfw: true),
          const BangumiSubject(id: 97, locked: true),
          if (tags.length == 1) _more[0],
        ];
      final catalog = BangumiCatalog(api, cache: _Cache());
      addTearDown(catalog.dispose);
      addTearDown(api.dispose);
      final data = await catalog.similar(
        const BangumiSubject(
          id: 15,
          name: 'Train',
          tags: ['TV', '2025年7月', '日常', ' 日常 ', '治愈', '旅行'],
        ),
      );
      expect(api.calls, [
        'recommendations',
        'search//2/heat/日常治愈/',
        'search//2/heat/日常/',
      ]);
      expect(data.items.single.id, 30);
      expect(data.tags, ['日常']);
      api.calls.clear();
      api.filtered = (_) =>
          throw BangumiError('请稍候', 'Please wait.', status: 429);
      await expectLater(catalog.similar(_sample), throwsA(isA<BangumiError>()));
      expect(api.calls, ['recommendations', 'search//2/heat/日常治愈/']);
    },
  );

  test(
    'Tag recommendations respect denials without fetching extra data',
    () async {
      final api = _Api();
      final catalog = BangumiCatalog(api, cache: _Cache());
      addTearDown(api.dispose);
      addTearDown(catalog.dispose);
      for (final status in [401, 403, 429]) {
        api.calls.clear();
        api.recommendationError = BangumiError(
          '请稍候',
          'Please wait.',
          status: status,
        );
        await expectLater(
          catalog.similar(_sample),
          throwsA(same(api.recommendationError)),
        );
        expect(api.calls, ['recommendations']);
      }
    },
  );

  test(
    'Tag recommendations fill a personal list when all community suggestions were saved',
    () async {
      final api = _Api()
        ..filtered = (_) => [
          _more.first,
          const BangumiSubject(id: 120, name: 'New'),
        ];
      final catalog = BangumiCatalog(api, cache: _Cache());
      addTearDown(api.dispose);
      addTearDown(catalog.dispose);
      final entries = [
        const BangumiEntry(subject: _sample),
        for (final show in _more)
          BangumiEntry(subject: show, status: BangumiStatus.wish),
      ];
      final picks = await discoveryPicks(catalog, entries, {15});
      expect(picks.items.single.subject.id, 120);
      expect(api.calls, ['recommendations', 'search//2/heat/日常治愈/']);
      // The public shelf remains unchanged.
      final regular = await catalog.similar(_sample);
      expect(regular.items, _more);
      expect(regular.tags, isEmpty);
    },
  );

  testWidgets('Tag recommendations open Explore with both visible filters', (
    t,
  ) async {
    final f = _Fixture();
    await f.setup(t, size: const Size(320, 620));
    f.api.noRecommendations = true;
    f.api.filtered = (_) => [_more[0]];
    var paused = false;
    await t.pumpWidget(
      f.host(
        ListView(
          children: [
            BgmRecommendations(
              controller: f.app,
              subject: _sample,
              beforeOpen: () async {
                paused = true;
              },
            ),
          ],
        ),
        scale: 1.4,
      ),
    );
    await _frames(t);
    expect(find.text('Also tagged 日常 · 治愈'), findsOneWidget);
    expect(find.text('Fans also liked'), findsNothing);
    expect(f.api.calls.where((e) => e == 'search//2/heat/日常治愈/'), hasLength(1));
    await _tap(t, find.byTooltip('Browse related titles'));
    await _frames(t);
    expect(paused, isTrue);
    expect(find.text('Explore Bangumi'), findsOneWidget);
    expect(t.widget<BgmBrowse>(find.byType(BgmBrowse)).tag, '日常, 治愈');
    expect(f.api.calls.where((e) => e == 'search//2/heat/日常治愈/'), hasLength(2));
    expect(t.takeException(), isNull);
  });

  testWidgets(
    'For you waits for an explicit lookup and hides titles already in the library',
    (t) async {
      final f = _Fixture();
      await f.setup(t, size: const Size(320, 620));
      await f.app.bangumi.markWatched(_sample, _episodes.first);
      await t.pumpWidget(f.host(BgmPicksPage(app: f.app), scale: 1.4));
      await _frames(t);
      expect(f.api.calls, isNot(contains('recommendations')));
      await _tap(t, find.text('Find recommendations'));
      expect(f.api.calls.where((v) => v == 'recommendations'), hasLength(1));
      expect(find.text(_more.first.title), findsOneWidget);
      await f.app.bangumi.save(
        BangumiEntry(subject: _more.first, status: BangumiStatus.wish),
      );
      await _frames(t);
      expect(find.text(_more.first.title), findsNothing);
      expect(f.api.calls.where((v) => v == 'recommendations'), hasLength(1));
      expect(t.takeException(), isNull);
    },
  );
  testWidgets(
    'A source-only resume does not wait for metadata or become a watched episode',
    (t) async {
      final f = _Fixture();
      await f.setup(t);
      final app = f.app;
      f.api.noEpisodes = true;
      final url = bangumiWatchUrl(_sample.id, 0, 4);
      await app.saveProgress(
        WatchProgress(
          slug: _sample.slug,
          infoUrl: _sample.siteUrl,
          enTitle: _sample.title,
          jpTitle: _sample.name,
          posterUrl: '',
          episodeNumber: 4,
          episodeWatchUrl: url,
          positionSeconds: 5,
          durationSeconds: 1320,
          audio: AudioTrack.sub,
          watchedEpisodes: const {1, 2, 3},
          updatedAtMs: 10,
        ),
      );
      final resumed = await app.resolvePlaybackDetail(_sample.siteUrl);
      expect(f.api.calls, isNot(contains('subject/15')));
      expect(resumed.episodes.single.watchUrl, url);
      await t.pumpWidget(
        f.host(BangumiDetailScreen(controller: app, id: _sample.id)),
      );
      await _frames(t);
      final grid = t.widget<NouveauEpisodePillGrid>(
        find.byType(NouveauEpisodePillGrid),
      );
      expect(grid.currentEpisodeNumber, 4);
      expect(grid.watchedEpisodes, isEmpty);
      expect(grid.episodes.map((v) => v.number), [4]);
      await app.markBangumiPlayed(_sample.slug, 4, url);
      expect(app.bangumi.entries, isEmpty);
    },
  );

  for (final works in [false, true]) {
    testWidgets(
      'Retry recovers a failed Bangumi ${works ? 'works list' : 'profile'} without reopening',
      (t) async {
        final f = _Fixture();
        await f.setup(t, size: const Size(430, 1024));
        f.api.calls.clear();
        if (works) {
          f.api.worksError = StateError('offline');
        } else {
          f.api.personError = StateError('offline');
        }
        await t.pumpWidget(
          f.host(BgmPersonPage(controller: f.app, initial: _lead)),
        );
        await _frames(t);
        expect(find.byTooltip('Retry'), findsOneWidget);
        expect(find.text(_more.first.title), findsNothing);
        f.api.worksError = f.api.personError = null;
        await _tap(t, find.byTooltip('Retry'));
        expect(t.takeException(), isNull);
        expect(find.text(_more.first.title), findsOneWidget);
        expect(f.api.calls, [
          'person/true/70',
          if (!works) 'person/true/70',
          'works/true/70',
          if (works) 'works/true/70',
        ]);
      },
    );
  }

  testWidgets(
    'Loading, offline and retry keep the same subject and never duplicate a request',
    (t) async {
      final f = _Fixture();
      await f.setup(t);
      final app = f.app;
      f.api.delay = Completer<void>();
      await t.pumpWidget(f.host(BangumiDetailScreen(controller: app, id: 15)));
      await _frames(t);
      expect(find.byType(NouveauStreamingShimmer), findsWidgets);
      final also = app.catalog.fetch(15);
      f.api.delay!.complete();
      await _frames(t);
      expect((await also).episodes.length, 13);
      expect(f.api.calls.where((v) => v == 'subject/15'), hasLength(1));
      f.api.fail = true;
      await app.catalog.refresh();
      await t.pump();
      expect(app.catalog.offline, isTrue);
      expect(app.catalog.trending.first.id, 15);
      expect(t.takeException(), isNull);
    },
  );

  for (final (size, scale, dark, zh) in [
    (const Size(320, 580), 1.8, true, false),
    (const Size(280, 520), 1.6, false, true),
    (const Size(390, 844), 1.0, false, true),
    (const Size(1366, 850), 1.0, true, false),
  ]) {
    testWidgets(
      'Catalog, detail, library, calendar and settings $size · $scale · $zh',
      (t) async {
        final f = _Fixture();
        await f.setup(t, size: size);
        final app = f.app;
        await app.bangumi.markWatched(_sample, _episodes.first);
        f.sources.enabledCount = 2;
        for (final page in [
          BangumiFront(controller: app, onHistory: () {}, onSearch: () {}),
          BangumiCalendar(controller: app),
          BangumiHub(controller: app, embedded: true),
          BgmBrowse(controller: app),
          BgmPicksPage(app: app),
          BangumiDetailScreen(controller: app, id: 15),
          BgmPersonPage(controller: app, initial: _lead),
          ListView(children: [ServicesCard(controller: app)]),
          ConnectionSettings(controller: app),
        ]) {
          await t.pumpWidget(f.host(page, zh: zh, dark: dark, scale: scale));
          await _frames(t);
          expect(t.takeException(), isNull, reason: '${page.runtimeType}');
          if (page is BangumiCalendar) {
            await _tap(t, find.byTooltip(zh ? '查看放送时刻' : 'Show airtimes'));
            expect(t.takeException(), isNull);
            expect(
              find.byTooltip(zh ? '查看封面' : 'Show posters'),
              findsOneWidget,
            );
          }
          if (page is BangumiDetailScreen) {
            for (int i = 0; i < 12; i++) {
              await t.drag(
                find.byType(CustomScrollView).first,
                Offset(0, -size.height * .7),
              );
              await _frames(t);
              expect(t.takeException(), isNull, reason: 'detail/$i');
            }
          }
        }
      },
    );
  }

  for (final screen in ['detail', 'spotlight']) {
    testWidgets('A repeated remove on $screen cannot create a wish', (t) async {
      final f = _Fixture();
      await f.setup(t);
      final app = f.app;
      await app.setPersonalizeHome(false);
      await app.toggleBookmark(_sample.toCard());
      app.catalog.trending = [_sample];
      await t.pumpWidget(
        f.host(
          screen == 'detail'
              ? BangumiDetailScreen(controller: app, id: _sample.id)
              : BangumiFront(
                  controller: app,
                  today: DateTime(2026, 1, 5),
                  onHistory: () {},
                  onSearch: () {},
                ),
          zh: true,
        ),
      );
      await _frames(t);
      final remove = find.byTooltip('移除 Shiori 书签');
      await t.tap(remove);
      await t.idle();
      await t.tap(remove);
      await _frames(t);
      expect(app.isBookmarked(_sample.slug), isFalse);
      expect(app.bangumi.entry(_sample.id), isNull);
      expect(t.takeException(), isNull);

      // Once the updated button renders, a new tap can intentionally add again.
      await _tap(t, find.byTooltip('加入 Shiori 书签'));
      expect(app.isBookmarked(_sample.slug), isTrue);
    });
  }

  testWidgets('Stale Bangumi bookmark action ignores switched account epoch', (
    t,
  ) async {
    final f = _Fixture();
    await f.setup(t);
    final app = f.app;
    await app.toggleBookmark(_sample.toCard());
    final oldState = bangumiBookmarkState(app, _sample.slug);
    await app.bangumi.logout();
    await toggleBangumiBookmark(app, _sample, expected: oldState);
    expect(app.isBookmarked(_sample.slug), isTrue);
    expect(app.bangumi.entry(_sample.id), isNull);
  });

  testWidgets(
    'Bangumi tracking sheet disables focus, pills, and external links while saving',
    (t) async {
      final f = _Fixture();
      await f.setup(t);
      const book = BangumiSubject(
        id: 777,
        type: 1,
        name: 'Harbor Atlas',
        nameCn: '港湾图鉴',
      );
      final session = _PausedTrackingSession(
        initial: const BangumiEntry(
          subject: book,
          status: BangumiStatus.watching,
          rate: 7,
        ),
      );
      addTearDown(session.dispose);

      await t.pumpWidget(
        f.host(
          Builder(
            builder: (context) => Center(
              child: NouveauVineButton(
                label: 'Open tracker',
                onPressed: () => showBangumiTracking(context, session, book),
              ),
            ),
          ),
        ),
      );
      await _frames(t);
      await _tap(t, find.text('Open tracker'));

      final readingLink = find.ancestor(
        of: find.text('Update reading progress on Bangumi'),
        matching: find.byType(NouveauButton),
      );
      final removeLink = find.ancestor(
        of: find.text('Remove on Bangumi'),
        matching: find.byType(NouveauButton),
      );
      final sheetFocus = find.descendant(
        of: find.byType(NouveauGlassBottomSheet),
        matching: find.byType(ExcludeFocus),
      );
      final saveButton = find.byKey(const ValueKey('bangumi-save'));
      final wishPill = find.byKey(const ValueKey('bangumi-status-wish'));
      final rateNinePill = find.byKey(const ValueKey('bangumi-rate-9'));
      final readingPill = find.byKey(const ValueKey('bangumi-status-watching'));
      final rateSevenPill = find.byKey(const ValueKey('bangumi-rate-7'));

      expect(t.widget<ExcludeFocus>(sheetFocus).excluding, isFalse);
      expect(t.widget<NouveauButton>(readingLink).onPressed, isNotNull);
      expect(t.widget<NouveauButton>(removeLink).onPressed, isNotNull);
      expect(t.widget<NouveauSelectablePill>(wishPill).enabled, isTrue);
      expect(t.widget<NouveauSelectablePill>(rateNinePill).enabled, isTrue);

      final gate = session.gate = Completer<void>();
      await t.ensureVisible(saveButton);
      await _frames(t);
      await t.tap(saveButton);
      await t.pump();

      expect(t.widget<ExcludeFocus>(sheetFocus).excluding, isTrue);
      for (final element in find.byType(NouveauSelectablePill).evaluate()) {
        expect((element.widget as NouveauSelectablePill).enabled, isFalse);
      }
      expect(t.widget<NouveauButton>(readingLink).onPressed, isNull);
      expect(t.widget<NouveauButton>(removeLink).onPressed, isNull);

      await t.tap(wishPill, warnIfMissed: false);
      await t.tap(rateNinePill, warnIfMissed: false);
      await t.sendKeyEvent(LogicalKeyboardKey.tab);
      await t.sendKeyEvent(LogicalKeyboardKey.space);
      await t.pump();
      expect(t.widget<NouveauSelectablePill>(readingPill).selected, isTrue);
      expect(t.widget<NouveauSelectablePill>(rateSevenPill).selected, isTrue);
      expect(t.widget<NouveauSelectablePill>(wishPill).selected, isFalse);
      expect(t.widget<NouveauSelectablePill>(rateNinePill).selected, isFalse);

      gate.completeError(StateError('offline'));
      await _frames(t);

      expect(t.widget<ExcludeFocus>(sheetFocus).excluding, isFalse);
      expect(t.widget<NouveauSelectablePill>(wishPill).enabled, isTrue);
      expect(t.widget<NouveauSelectablePill>(rateNinePill).enabled, isTrue);
      expect(t.widget<NouveauButton>(readingLink).onPressed, isNotNull);
      expect(t.widget<NouveauButton>(removeLink).onPressed, isNotNull);
      expect(t.takeException(), isNull);
    },
  );
}

class _PausedTrackingSession extends BangumiSession {
  _PausedTrackingSession({required this.initial});

  final BangumiEntry initial;
  Completer<void>? gate;

  @override
  BangumiUser? get viewer => const BangumiUser(id: 99, username: 'reader');

  @override
  BangumiEntry? entry(int subjectId) =>
      subjectId == initial.subjectId ? initial : null;

  @override
  Future<void> save(
    BangumiEntry item, {
    BangumiEntry? expected,
    bool verify = false,
  }) async {
    await gate?.future;
  }
}
