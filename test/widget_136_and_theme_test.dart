import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:shiori/data/anilist/anilist_client.dart';
import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/data/nine_anime/nine_anime_client.dart';
import 'package:shiori/l10n/app_language.dart';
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
  infoUrl: 'https://9anime.ms/info/64d30-frieren-beyond-journeys-end-online',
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

class _StubAniList extends AniListClient {
  @override
  Future<AniListPage<AniListMediaInfo>> browseMedia({
    required AniListKind kind,
    String? genre,
    String? tag,
    String? country,
    String? format,
    String? status,
    String sort = 'TRENDING_DESC',
    String? search,
    String? season,
    int? seasonYear,
    bool? isAdult,
    int page = 1,
    int perPage = 24,
    String? token,
  }) async => const AniListPage([
    AniListMediaInfo(
      id: 154587,
      siteUrl: 'https://anilist.co/anime/154587',
      englishTitle: 'Frieren: Beyond Journey\'s End',
      averageScore: 91,
      episodes: 28,
    ),
  ]);
}

Future<AppController> _buildTestController(
  WidgetTester tester, {
  NineAnimeClient? client,
}) async {
  SharedPreferences.setMockInitialValues({'shiori_app_language_v1': 'zh'});
  final controller = AppController(
    client: client ?? _FakeNineAnimeClient(_sampleDetail()),
    anilist: _StubAniList(),
  );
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

Future<void> _selectTab(WidgetTester tester, String name) async {
  await tester.tap(
    find.descendant(of: find.byType(PrismGlassDock), matching: find.text(name)),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
}

class _ControlledClient extends _FakeNineAnimeClient {
  _ControlledClient() : super(_sampleDetail());

  final dates = <Completer<List<ScheduleEntry>>>[];
  final queries = <String, Completer<List<AnimeCardItem>>>{};
  int browseRequests = 0;
  bool failBrowse = false;

  @override
  Future<List<ScheduleEntry>> fetchSchedule(DateTime jstDate) {
    final request = Completer<List<ScheduleEntry>>();
    dates.add(request);
    return request.future;
  }

  @override
  Future<List<AnimeCardItem>> browse(BrowseFilter filter) async {
    browseRequests++;
    if (failBrowse) throw StateError('Test connection failure');
    return super.browse(filter);
  }

  @override
  Future<List<AnimeCardItem>> search(String query, {int page = 1}) {
    final request = Completer<List<AnimeCardItem>>();
    queries[query] = request;
    return request.future;
  }
}

void main() {
  testWidgets(
    'Home shortcuts open history and focus search without loading other tabs',
    (tester) async {
      final client = _ControlledClient();
      final controller = await _buildTestController(tester, client: client);
      addTearDown(tester.view.reset);
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      await tester.pumpWidget(ShioriApp(controller: controller));
      expect(client.dates, isEmpty);
      expect(client.browseRequests, 0);
      await tester.tap(find.byTooltip('观看历史'));
      await tester.pumpAndSettle();
      expect(find.byType(ResumeBackdropCard), findsOneWidget);
      await _selectTab(tester, '首页');
      await tester.tap(find.byTooltip('搜索番剧'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(
        tester.widget<TextField>(find.byType(TextField)).focusNode!.hasFocus,
        isTrue,
      );
      expect(client.browseRequests, 1);
      expect(client.dates, isEmpty);
      await tester.tap(find.byTooltip('返回'));
      await tester.pumpAndSettle();
      await _selectTab(tester, 'AniList');
      expect(client.dates, isEmpty);
    },
  );

  testWidgets(
    'Search supports retry and ignores late results during debounce',
    (tester) async {
      final client = _ControlledClient()..failBrowse = true;
      final controller = await _buildTestController(tester, client: client);
      await tester.pumpWidget(ShioriApp(controller: controller));
      await tester.tap(find.byTooltip('搜索番剧'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('暂时无法加载番剧'), findsOneWidget);
      client.failBrowse = false;
      await tester.tap(find.text('重新加载'));
      await tester.pumpAndSettle();
      expect(find.byType(NouveauPosterCard), findsNWidgets(2));
      await tester.enterText(find.byType(TextField), 'a');
      await tester.pump(const Duration(milliseconds: 350));
      await tester.enterText(find.byType(TextField), 'ab');
      client.queries['a']!.complete([]);
      await tester.pump();
      expect(find.text('未找到匹配番剧'), findsNothing);
      await tester.pump(const Duration(milliseconds: 350));
      client.queries['ab']!.complete([_sampleFeed().fresh.last]);
      await tester.pumpAndSettle();
      expect(find.byType(NouveauPosterCard), findsOneWidget);
      expect(find.text('The Apothecary Diaries'), findsOneWidget);
      await tester.tap(find.byTooltip('清除'));
      await tester.pumpAndSettle();
      expect(find.byType(NouveauPosterCard), findsNWidgets(2));
    },
  );

  testWidgets('A slow schedule failure cannot replace a newer selected day', (
    tester,
  ) async {
    final client = _ControlledClient();
    final controller = await _buildTestController(tester, client: client);
    await tester.pumpWidget(ShioriApp(controller: controller));
    await _selectTab(tester, '放送表');
    await tester.tap(find.text('昨日'));
    await tester.pump();
    expect(client.dates, hasLength(2));
    client.dates.last.complete([]);
    await tester.pumpAndSettle();
    client.dates.first.completeError(StateError('Test connection failure'));
    await tester.pumpAndSettle();
    expect(find.text('当日暂无排期番剧'), findsOneWidget);
    expect(find.text('暂时无法加载放送表'), findsNothing);
  });

  for (final size in const [
    Size(280, 480),
    Size(320, 640),
    Size(480, 320),
    Size(640, 360),
    Size(840, 600),
    Size(1120, 720),
  ]) {
    testWidgets('Large text, tab changes and search keyboard at $size', (
      tester,
    ) async {
      final controller = await _buildTestController(tester);
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      final scale = size.shortestSide <= 320 ? 2.0 : 1.5;
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      tester.view.padding = const FakeViewPadding(top: 24, bottom: 16);
      await tester.pumpWidget(ShioriApp(controller: controller));
      for (final label in ['设置', '书签匣', '放送表', 'AniList', '首页']) {
        await _selectTab(tester, label);
      }
      await tester.tap(find.byTooltip('搜索番剧'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tap(find.byType(NouveauFilterCapsuleButton));
      await tester.pumpAndSettle();
      await tester.tap(find.text('SUB').first);
      await tester.pumpAndSettle();
      await tester.tap(find.byType(TextField));
      await tester.pumpAndSettle();
      final field = tester.widget<TextField>(find.byType(TextField));
      expect(
        field.focusNode!.hasFocus,
        isTrue,
        reason: 'Tapped input must focus',
      );
      await tester.enterText(find.byType(TextField), 'Frieren');
      tester.view.viewInsets = FakeViewPadding(bottom: size.height / 2);
      await tester.pumpAndSettle();
      expect(
        field.focusNode!.hasFocus,
        isTrue,
        reason: 'Keep focus when keyboard appears',
      );
      expect(tester.testTextInput.isVisible, isTrue);
      tester.testTextInput.enterText('Frieren 2');
      await tester.pumpAndSettle();
      expect(field.controller!.text, 'Frieren 2');

      if (size.width < 840) {
        expect(find.byType(PrismGlassDock), findsNothing);
      }
      expect(
        MediaQuery.textScalerOf(
          tester.element(find.byType(TextField)),
        ).scale(10),
        10 * scale,
      );
      expect(
        tester.getRect(find.byType(TextField)).bottom,
        lessThan(size.height / 2),
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'PrismGlassDock renders 5 icons with clear functional labels including 设置',
    (WidgetTester tester) async {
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
      expect(
        find.descendant(of: dock, matching: find.text('首页')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: dock, matching: find.text('放送表')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: dock, matching: find.text('AniList')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: dock, matching: find.text('书签匣')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: dock, matching: find.text('设置')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'app and system theme changes never blend light ink with light paper',
    (tester) async {
      final controller = await _buildTestController(tester);
      addTearDown(controller.dispose);
      final dispatcher = tester.platformDispatcher;
      addTearDown(dispatcher.clearPlatformBrightnessTestValue);
      dispatcher.platformBrightnessTestValue = Brightness.dark;
      await tester.pumpWidget(ShioriApp(controller: controller));

      Future<void> check(Brightness brightness) async {
        final ink = brightness == Brightness.light
            ? Brightness.dark
            : Brightness.light;
        final palette = NouveauPalette.of(controller.palette, brightness);
        for (final ms in [0, 80, 200, 280]) {
          await tester.pump(Duration(milliseconds: ms));
          final host = tester.element(find.byType(Scaffold).first);
          expect(host.nouveau.scheme.surface, palette.scheme.surface);
          expect(
            Theme.of(host).colorScheme.onSurface,
            palette.scheme.onSurface,
          );
          expect(SystemChrome.latestStyle!.statusBarIconBrightness, ink);
          expect(
            SystemChrome.latestStyle!.systemNavigationBarIconBrightness,
            ink,
          );
        }
      }

      await check(Brightness.dark);
      await controller.setThemeMode(ThemeMode.light);
      await check(Brightness.light);
      dispatcher.platformBrightnessTestValue = Brightness.light;
      await controller.setThemeMode(ThemeMode.dark);
      await check(Brightness.dark);
      await controller.setThemeMode(ThemeMode.system);
      await check(Brightness.light);
      dispatcher.platformBrightnessTestValue = Brightness.dark;
      await check(Brightness.dark);
      await controller.setPalette(BotanicalPalette.azure);
      await tester.pump();
      expect(
        tester
            .widget<MaterialApp>(find.byType(MaterialApp))
            .themeAnimationDuration,
        NouveauMotion.organic,
      );
      await tester.pump(NouveauMotion.organic);
    },
  );

  testWidgets(
    'All palettes × Light/Dark render cleanly across narrow mobile & wide desktop',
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
              final scaffold = tester.widget<Scaffold>(
                find.byType(Scaffold).first,
              );
              final theme = Theme.of(tester.element(find.byWidget(scaffold)));
              expect(theme.scaffoldBackgroundColor, NouveauColors.obsidian);
            }
            expect(tester.takeException(), isNull);
          }
        }
      }
    },
  );

  testWidgets(
    'AnimeDetailScreen renders Mucha arch, section labels, episode pills, and EN/JP flip',
    (WidgetTester tester) async {
      final controller = await _buildTestController(tester);
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          locale: AppLanguage.zh.locale,
          supportedLocales: AppLanguage.supportedLocales,
          localizationsDelegates: AppLanguage.localizationsDelegates,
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
        find.text('选集'),
        240,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('选集'), findsOneWidget);
      final strip = tester.widget<NouveauEpisodeStrip>(
        find.byType(NouveauEpisodeStrip),
      );
      expect(strip.episodes.last.number, 28);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Wide 1600x900 Shelf History uses compact grid cards (< 280px tall)',
    (WidgetTester tester) async {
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
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      final cardFinder = find.byType(ResumeBackdropCard);
      expect(cardFinder, findsOneWidget);
      expect(tester.getSize(cardFinder).height, lessThan(280));
      final firstResumeSize = tester.getSize(
        find.text('Frieren: Beyond Journey\'s End').last,
      );
      expect(firstResumeSize.height, lessThan(80));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'ScheduleScreen renders NouveauDayPillStrip and NouveauVineTimelineRow',
    (WidgetTester tester) async {
      final controller = await _buildTestController(tester);
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(ShioriApp(controller: controller));
      await tester.pump(const Duration(milliseconds: 650));

      await tester.tap(find.text('放送表'));
      await tester.pump(); // Build the tab and start its first request.
      await tester.pump(const Duration(milliseconds: 650));

      expect(find.byType(NouveauDayPillStrip), findsOneWidget);
      expect(find.byType(NouveauVineTimelineRow), findsOneWidget);
      expect(find.text('Frieren: Beyond Journey\'s End'), findsWidgets);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'DiscoverScreen renders NouveauSearchBar, toggles NouveauFilterPanel, and shows NouveauPosterCard',
    (WidgetTester tester) async {
      final controller = await _buildTestController(tester);
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(ShioriApp(controller: controller));
      await tester.pump(const Duration(milliseconds: 650));

      await tester.tap(find.byTooltip('搜索番剧'));
      await tester.pump(); // Push Discover route and start its first request.
      await tester.pump(const Duration(milliseconds: 650));

      expect(find.byType(NouveauSearchBar), findsOneWidget);
      expect(find.byType(NouveauFilterPanel), findsOneWidget);
      expect(find.byType(NouveauPosterCard), findsWidgets);

      await tester.tap(find.text('筛选'));
      await tester.pump(const Duration(milliseconds: 450));

      expect(find.text('题材'), findsOneWidget);
      expect(find.text('音轨'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Settings shows a plain version number for stable builds', (
    tester,
  ) async {
    PackageInfo.setMockInitialValues(
      appName: 'Shiori',
      packageName: 'io.shiori.nouveau.shiori',
      version: '0.0.3',
      buildNumber: '4',
      buildSignature: '',
    );
    final controller = await _buildTestController(tester);
    await tester.pumpWidget(ShioriApp(controller: controller));
    await tester.pump(const Duration(milliseconds: 650));
    await tester.tap(find.text('设置'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 650));

    expect(find.text('v0.0.3'), findsOneWidget);
    expect(find.textContaining('预发布'), findsNothing);
  });

  testWidgets(
    'ShelfScreen settings tab renders NouveauBotanicalOrb and opens NouveauGlassBottomSheet',
    (WidgetTester tester) async {
      PackageInfo.setMockInitialValues(
        appName: 'Shiori',
        packageName: 'io.shiori.nouveau.shiori',
        version: '0.0.3-pre.1',
        buildNumber: '3',
        buildSignature: '',
      );
      final controller = await _buildTestController(tester);
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(ShioriApp(controller: controller));
      await tester.pump(const Duration(milliseconds: 650));

      await tester.tap(find.text('设置'));
      await tester.pump(const Duration(milliseconds: 650));

      await tester.pump();
      expect(find.text('预发布 · v0.0.3-pre.1'), findsOneWidget);
      expect(find.byType(NouveauBotanicalOrb), findsNWidgets(4));

      await tester.scrollUntilVisible(
        find.text('英配动漫源'),
        240,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.tap(find.text('英配动漫源'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 450));

      await tester.tap(find.text('+ 导入规则'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 450));

      expect(find.byType(NouveauGlassBottomSheet), findsOneWidget);
      expect(find.text('导入 KazumiRules 规则'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
