import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:shiori/data/nine_anime/nine_anime_client.dart';
import 'package:shiori/main.dart';
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/screens/anime_detail_screen.dart';
import 'package:shiori_ui/shiori_ui.dart';

class _FakeNineAnimeClient extends NineAnimeClient {
  _FakeNineAnimeClient(this.detail);

  final AnimeDetail detail;

  @override
  Future<HomeFeed> fetchHome() async => _sampleFeed();

  @override
  Future<List<ScheduleEntry>> fetchSchedule(DateTime jstDate) async => [
        ScheduleEntry(
          timeJst: '23:00',
          dateJst: '2026-12-25',
          airingAtUtc: DateTime.utc(2026, 12, 25, 14, 0),
          enTitle: 'Frieren: Beyond Journey\'s End',
          jpTitle: 'Sousou no Frieren',
          episode: '28',
          infoUrl: detail.infoUrl,
          posterUrl: '',
        ),
      ];

  @override
  Future<List<AnimeCardItem>> search(String query, {int page = 1}) async =>
      _sampleFeed().fresh;

  @override
  Future<List<AnimeCardItem>> browse(BrowseFilter filter) async =>
      _sampleFeed().fresh;

  @override
  Future<AnimeDetail> fetchDetail(String infoUrl) async => detail;
}

HomeFeed _sampleFeed() {
  const frieren = AnimeCardItem(
    slug: '64d30-frieren-beyond-journeys-end-online',
    infoUrl: 'https://9anime.ms/info/64d30-frieren-beyond-journeys-end-online',
    enTitle: 'Frieren: Beyond Journey\'s End',
    jpTitle: 'Sousou no Frieren',
    posterUrl: '',
    backdropUrl: '',
    latestEp: 'EP 28',
    subCount: 28,
    dubCount: 28,
    meta: 'Series · 2023',
    rank: 1,
    directWatchUrl:
        'https://9anime.ms/64d30-watch-frieren-beyond-journeys-end-episode-1-online',
  );
  const apothecary = AnimeCardItem(
    slug: 'abc-apothecary-diaries',
    infoUrl: 'https://9anime.ms/info/abc-apothecary-diaries',
    enTitle: 'The Apothecary Diaries',
    jpTitle: 'Kusuriya no Hitorigoto',
    posterUrl: '',
    backdropUrl: '',
    latestEp: 'EP 24',
    subCount: 24,
    dubCount: 12,
    meta: 'Series · 2023',
    rank: 2,
  );
  return const HomeFeed(
    featured: [frieren, apothecary],
    fresh: [frieren, apothecary],
    topWeek: [frieren, apothecary],
    topAll: [apothecary, frieren],
  );
}

AnimeDetail _sampleDetail() => AnimeDetail(
      slug: '64d30-frieren-beyond-journeys-end-online',
      infoUrl:
          'https://9anime.ms/info/64d30-frieren-beyond-journeys-end-online',
      enTitle: 'Frieren: Beyond Journey\'s End',
      jpTitle: 'Sousou no Frieren',
      posterUrl: '',
      backdropUrl: '',
      synopsis:
          'An immortal elf mage journeys northward to understand the fleeting friendships she once shared.',
      type: 'Series',
      year: '2023',
      score: '9.1',
      status: 'Complete',
      subCount: 28,
      dubCount: 28,
      genres: const ['Adventure', 'Drama', 'Fantasy'],
      episodes: List.generate(
        28,
        (i) => EpisodeItem(
          number: i + 1,
          title: 'Episode ${i + 1}',
          watchUrl:
              'https://9anime.ms/64d30-watch-frieren-beyond-journeys-end-episode-${i + 1}-online',
          hasSub: true,
          hasDub: true,
        ),
      ),
      watchOrder: const [
        SeasonOrderItem(
          order: 1,
          title: 'Frieren: Beyond Journey\'s End',
          infoUrl:
              'https://9anime.ms/info/64d30-frieren-beyond-journeys-end-online',
          posterUrl: '',
          type: 'Series',
          year: '2023',
          episodes: '28',
          isCurrent: true,
        ),
        SeasonOrderItem(
          order: 2,
          title: 'Frieren Season 2',
          infoUrl: 'https://9anime.ms/info/bqn59-frieren-s2',
          posterUrl: '',
          type: 'Series',
          year: '2026',
          episodes: '10',
        ),
      ],
      similar: _sampleFeed().fresh,
    );

Future<AppController> _buildTestController(WidgetTester tester) async {
  SharedPreferences.setMockInitialValues(<String, Object>{});
  final controller =
      AppController(client: _FakeNineAnimeClient(_sampleDetail()));
  await tester.runAsync(() => controller.bootstrap(fetchRemote: false));
  controller.seedForTest(
    feed: _sampleFeed(),
    bookmarks: [_sampleFeed().fresh.first],
    progress: const [
      WatchProgress(
        slug: '64d30-frieren-beyond-journeys-end-online',
        infoUrl:
            'https://9anime.ms/info/64d30-frieren-beyond-journeys-end-online',
        enTitle: 'Frieren: Beyond Journey\'s End',
        jpTitle: 'Sousou no Frieren',
        posterUrl: '',
        backdropUrl: '',
        episodeNumber: 4,
        episodeWatchUrl:
            'https://9anime.ms/64d30-watch-frieren-beyond-journeys-end-episode-4-online',
        positionSeconds: 862,
        durationSeconds: 1500,
        audio: AudioTrack.sub,
        updatedAtMs: 1700000000000,
        watchedEpisodes: {1, 2, 3, 4},
      ),
    ],
  );
  return controller;
}

void main() {
  testWidgets('PrismGlassDock renders 5 icons with clear functional labels including 设置', (
    WidgetTester tester,
  ) async {
    final controller = await _buildTestController(tester);
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(ShioriApp(controller: controller));
    await tester.pump(const Duration(milliseconds: 650));

    final dock = find.byType(PrismGlassDock);
    expect(dock, findsOneWidget);
    expect(
      find.descendant(of: dock, matching: find.byType(Icon)),
      findsNWidgets(5),
    );
    expect(find.descendant(of: dock, matching: find.text('首页')), findsOneWidget);
    expect(
      find.descendant(of: dock, matching: find.text('放送表')),
      findsOneWidget,
    );
    expect(find.descendant(of: dock, matching: find.text('探索')), findsOneWidget);
    expect(
      find.descendant(of: dock, matching: find.text('书签匣')),
      findsOneWidget,
    );
    expect(find.descendant(of: dock, matching: find.text('设置')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'All 3 palettes × Light/Dark render cleanly across narrow mobile & wide desktop',
      (WidgetTester tester) async {
    final controller = await _buildTestController(tester);
    addTearDown(tester.view.reset);

    for (final size in const [Size(360, 780), Size(1024, 640)]) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;

      for (final palette in BotanicalPalette.values) {
        for (final mode in const [ThemeMode.light, ThemeMode.dark]) {
          await tester.runAsync(() async {
            await controller.setPalette(palette);
            await controller.setThemeMode(mode);
          });
          await tester.pumpWidget(ShioriApp(controller: controller));
          await tester.pump(const Duration(milliseconds: 650));
          if (mode == ThemeMode.dark) {
            final scaffold = tester.widget<Scaffold>(find.byType(Scaffold).first);
            final theme = Theme.of(tester.element(find.byWidget(scaffold)));
            expect(theme.scaffoldBackgroundColor, NouveauColors.obsidian);
          }
          expect(tester.takeException(), isNull);
        }
      }
    }
  });

  testWidgets(
      'AnimeDetailScreen renders Mucha arch, section labels, episode pills, and EN/JP flip',
      (WidgetTester tester) async {
    final controller = await _buildTestController(tester);
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        theme: buildNouveauTheme(BotanicalPalette.celadon, Brightness.light),
        home: AnimeDetailScreen(
          controller: controller,
          infoUrl: _sampleDetail().infoUrl,
          initialItem: _sampleFeed().fresh.first,
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 650));

    expect(find.byType(NouveauArchFrame), findsOneWidget);
    expect(find.text('Frieren: Beyond Journey\'s End'), findsOneWidget);
    expect(find.text('剧情简介'), findsOneWidget);

    // Flip title script to JP
    await tester.tap(find.text('日本語'));
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('Sousou no Frieren'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('选集列表'),
      240,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('选集列表'), findsOneWidget);
    expect(find.text('28'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Wide 1600x900 Shelf History uses compact grid cards (< 280px tall)', (
    WidgetTester tester,
  ) async {
    final controller = await _buildTestController(tester);
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(ShioriApp(controller: controller));
    await tester.pump(const Duration(milliseconds: 650));

    // Tap 书签匣 tab -> tap 观看历史
    await tester.tap(find.text('书签匣'));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('观看历史'));
    await tester.pump(const Duration(milliseconds: 500));

    final cardFinder = find.byType(GridView);
    expect(cardFinder, findsOneWidget);
    final firstResumeSize = tester.getSize(
      find.text('Frieren: Beyond Journey\'s End').last,
    );
    expect(firstResumeSize.height, lessThan(80));
    expect(tester.takeException(), isNull);
  });

  testWidgets('ScheduleScreen renders NouveauDayPillStrip and NouveauVineTimelineRow', (
    WidgetTester tester,
  ) async {
    final controller = await _buildTestController(tester);
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(ShioriApp(controller: controller));
    await tester.pump(const Duration(milliseconds: 650));

    await tester.tap(find.text('放送表'));
    await tester.pump(const Duration(milliseconds: 650));

    expect(find.byType(NouveauDayPillStrip), findsOneWidget);
    expect(find.byType(NouveauVineTimelineRow), findsOneWidget);
    expect(find.text('Frieren: Beyond Journey\'s End'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('DiscoverScreen renders NouveauSearchBar, toggles NouveauFilterPanel, and shows NouveauPosterCard', (
    WidgetTester tester,
  ) async {
    final controller = await _buildTestController(tester);
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(ShioriApp(controller: controller));
    await tester.pump(const Duration(milliseconds: 650));

    await tester.tap(find.text('探索'));
    await tester.pump(const Duration(milliseconds: 650));

    expect(find.byType(NouveauSearchBar), findsOneWidget);
    expect(find.byType(NouveauFilterPanel), findsOneWidget);
    expect(find.byType(NouveauPosterCard), findsWidgets);

    await tester.tap(find.text('筛选'));
    await tester.pump(const Duration(milliseconds: 450));

    expect(find.text('题材'), findsOneWidget);
    expect(find.text('音轨'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('ShelfScreen settings tab renders NouveauBotanicalOrb and opens NouveauGlassBottomSheet', (
    WidgetTester tester,
  ) async {
    final controller = await _buildTestController(tester);
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(ShioriApp(controller: controller));
    await tester.pump(const Duration(milliseconds: 650));

    await tester.tap(find.text('设置'));
    await tester.pump(const Duration(milliseconds: 650));

    expect(find.byType(NouveauBotanicalOrb), findsNWidgets(4));

    await tester.scrollUntilVisible(
      find.text('+ 导入规则'),
      240,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.tap(find.text('+ 导入规则'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));

    expect(find.byType(NouveauGlassBottomSheet), findsOneWidget);
    expect(find.text('导入 KazumiRules 规则'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
