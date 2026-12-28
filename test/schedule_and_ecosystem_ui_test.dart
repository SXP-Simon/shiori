import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/data/bangumi/bangumi_tags.dart';
import 'package:shiori/data/bangumi_bridge.dart';
import 'package:shiori/data/title_index.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/models/schedule_period.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/state/bangumi_session.dart';
import 'package:shiori/ui/bangumi/browse.dart';
import 'package:shiori/ui/bangumi/front.dart';
import 'package:shiori/ui/bangumi/shelf_pane.dart';
import 'package:shiori/ui/bangumi/watch_settings.dart';
import 'package:shiori/ui/screens/shelf_screen.dart';
import 'package:shiori/ui/widgets/ecosystem_icons.dart';
import 'package:shiori_ui/shiori_ui.dart';

class _FakeBangumiClient extends BangumiClient {
  final List<List<String>> airDateQueries = [];
  final List<List<String>> tagQueries = [];
  final List<List<String>> ratingQueries = [];

  @override
  Future<Map<int, List<BangumiSubject>>> calendar() async => {
    for (var wd = 1; wd <= 7; wd++)
      wd: [
        BangumiSubject(
          id: 100 + wd,
          name: 'Show $wd',
          nameCn: '星期$wd新番',
          date: '2026-10-0$wd',
        ),
      ],
  };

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
  }) async => const BangumiPage(
    items: [
      BangumiSubject(
        id: 201,
        name: 'Ranked Anime',
        nameCn: '排行榜动画',
        date: '2026-04-05',
      ),
    ],
    total: 1,
  );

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
    airDateQueries.add(airDates);
    tagQueries.add(tags);
    ratingQueries.add(rating);
    if (offset > 0) return const BangumiPage(items: [], total: 2);
    return const BangumiPage(
      items: [
        BangumiSubject(
          id: 301,
          name: 'Autumn Highlight',
          nameCn: '秋季亮点番',
          date: '2026-10-05',
        ),
        BangumiSubject(
          id: 302,
          name: 'Autumn Mystery',
          nameCn: '秋季悬疑番',
          date: '2026-10-09',
        ),
      ],
      total: 2,
    );
  }
}

Widget _mobileHost(Widget child, {double textScale = 1.3}) => MaterialApp(
  locale: AppLanguage.zh.locale,
  supportedLocales: AppLanguage.supportedLocales,
  localizationsDelegates: AppLanguage.localizationsDelegates,
  theme: buildNouveauTheme(BotanicalPalette.defaultPalette, Brightness.light),
  builder: (context, body) => MediaQuery(
    data: MediaQuery.of(
      context,
    ).copyWith(textScaler: TextScaler.linear(textScale)),
    child: body!,
  ),
  home: Scaffold(body: child),
);

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({'shiori_app_language_v1': 'zh'});
  });

  group('SchedulePeriod and offline TitleIndex date range', () {
    test(
      'SchedulePeriod computes exact dates, leap years, and season stepping',
      () {
        final winter2024 = SchedulePeriod.season(2024, AnimeSeason.winter);
        expect(winter2024.startDate, '2024-01-01');
        expect(winter2024.endDate, '2024-03-31');
        expect(winter2024.label(chinese: true), '2024年1月冬');
        expect(
          winter2024.previous(),
          SchedulePeriod.season(2023, AnimeSeason.fall),
        );
        expect(
          winter2024.next(),
          SchedulePeriod.season(2024, AnimeSeason.spring),
        );

        final custom = SchedulePeriod.custom(
          startYear: 2024,
          startMonth: 2,
          endYear: 2024,
          endMonth: 2,
        );
        expect(custom.startDate, '2024-02-01');
        expect(custom.endDate, '2024-02-29');

        // Reversed custom endpoints normalize automatically.
        final swapped = SchedulePeriod.custom(
          startYear: 2026,
          startMonth: 10,
          endYear: 2025,
          endMonth: 4,
        );
        expect(swapped.startDate, '2025-04-01');
        expect(swapped.endDate, '2026-10-31');
      },
    );

    test(
      'TitleIndex.byDateRange filters bundled records inclusively',
      () async {
        final index = TitleIndex(
          load: () async => [
            '10\t\t\t20250405\ttv\t\t\t\t春番A\tSpring A\t\t',
            '11\t\t\t20251010\ttv\t\t\t\t秋番B\tFall B\t\t',
            '12\t\t\t20260103\ttv\t\t\t\t冬番C\tWinter C\t\t',
          ].join('\n'),
        );
        final spring = await index.byDateRange('2025-04-01', '2025-06-30');
        expect(spring.map((s) => s.id), [10]);
        final crossYear = await index.byDateRange('2025-10-01', '2026-03-31');
        expect(crossYear.map((s) => s.id), [12, 11]);
      },
    );
  });

  testWidgets(
    'Lightweight ecosystem brand icons paint cleanly in light and dark themes',
    (t) async {
      for (final brightness in Brightness.values) {
        await t.pumpWidget(
          MaterialApp(
            theme: buildNouveauTheme(
              BotanicalPalette.defaultPalette,
              brightness,
            ),
            home: const Scaffold(
              body: Wrap(
                spacing: 12,
                children: [
                  BangumiGlyphBadge(),
                  KazumiGlyphBadge(),
                  KazumiGlyphBadge(cdn: true),
                  AnimekoGlyphBadge(),
                  SourceEcosystemGlyphBadge(),
                ],
              ),
            ),
          ),
        );
        expect(t.takeException(), isNull);
      }
    },
  );

  testWidgets(
    'BangumiCalendar supports ±7 days and Kazumi seasonal/custom period on 360x780 mobile at 1.3x scale',
    (t) async {
      t.view.physicalSize = const Size(360, 780);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);

      final api = _FakeBangumiClient();
      final app = AppController(
        bangumi: BangumiSession(client: api),
        titleIndex: TitleIndex(load: () async => ''),
      );
      addTearDown(app.dispose);
      await t.runAsync(() async {
        await app.bootstrap(fetchRemote: false);
        await app.catalog.refresh();
      });

      await t.pumpWidget(
        _mobileHost(
          BangumiCalendar(controller: app, today: DateTime.utc(2026, 12, 28)),
        ),
      );
      await t.pumpAndSettle();

      // Default Next 7 days shows Today + 7 days ahead (8 pills total).
      final nextStrip = t.widget<NouveauDayPillStrip>(
        find.byType(NouveauDayPillStrip),
      );
      expect(nextStrip.items, hasLength(8));
      expect(nextStrip.items.first.isToday, isTrue);

      // Switch to Past 7 days (-7..-1 -> 7 pills total).
      await t.tap(find.text('前 7 天'));
      await t.pumpAndSettle();
      final pastStrip = t.widget<NouveauDayPillStrip>(
        find.byType(NouveauDayPillStrip),
      );
      expect(pastStrip.items, hasLength(7));
      expect(find.text('回到今天'), findsOneWidget);

      // Switch to Seasons & Custom Period tab.
      await t.tap(find.text('季度与时间段'));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('bgm-period-button')), findsOneWidget);
      expect(find.text('秋季亮点番'), findsOneWidget);
      expect(api.airDateQueries.last, ['>=2026-10-01', '<=2026-12-31']);

      // Open period picker sheet and switch to Full Year cleanly without overflow.
      await t.tap(find.byKey(const ValueKey('bgm-period-button')));
      await t.pumpAndSettle();
      await t.tap(find.text('按全年'));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('schedule-period-confirm')));
      await t.pumpAndSettle();
      expect(find.text('2026 全年'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );

  group('Bangumi canonical tag taxonomy (Animeko-aligned)', () {
    test('provides 10 non-NSFW categories with unique canonical tags', () {
      expect(BgmTagKind.values, hasLength(10));
      final allTags = [for (final k in BgmTagKind.values) ...k.tags];
      expect(allTags.length, greaterThanOrEqualTo(110));
      expect(allTags.toSet().length, allTags.length);
      expect(BgmTagKind.matchOrNull('剧场版'), BgmTagKind.category);
      expect(BgmTagKind.matchOrNull('漫画改'), BgmTagKind.source);
      expect(BgmTagKind.matchOrNull('异世界'), BgmTagKind.setting);
      expect(BgmTagKind.matchOrNull('治愈'), BgmTagKind.emotion);
      expect(BgmTagKind.matchOrNull('R18'), isNull);
    });

    test('bgmParseTags deduplicates and caps at bgmMaxSearchTags', () {
      final parsed = bgmParseTags('科幻, 原创， 科幻, 治愈, 悬疑, 异世界, 乐队, 剧场版');
      expect(parsed, ['科幻', '原创', '治愈', '悬疑', '异世界', '乐队']);
    });

    test('bgmBuildAirDates covers full 3-month quarters and natural years', () {
      expect(bgmBuildAirDates(year: 2026), ['>=2026-01-01', '<2027-01-01']);
      expect(bgmBuildAirDates(year: 2026, season: 1), [
        '>=2026-01-01',
        '<2026-04-01',
      ]);
      expect(bgmBuildAirDates(year: 2026, season: 4), [
        '>=2026-10-01',
        '<2027-01-01',
      ]);
      expect(bgmBuildAirDates(year: 2026, month: 10), [
        '>=2026-10-01',
        '<2026-11-01',
      ]);
    });
  });

  testWidgets(
    'BgmBrowse Animeko-style categorized facets compose cleanly on 360x780 mobile at 1.3x scale',
    (t) async {
      t.view.physicalSize = const Size(360, 780);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);

      final api = _FakeBangumiClient();
      final app = AppController(
        bangumi: BangumiSession(client: api),
        titleIndex: TitleIndex(load: () async => ''),
      );
      addTearDown(app.dispose);
      await t.runAsync(() => app.bootstrap(fetchRemote: false));

      await t.pumpWidget(_mobileHost(BgmBrowse(controller: app)));
      await t.pumpAndSettle();

      expect(find.byKey(const ValueKey('bgm-search-presets')), findsOneWidget);
      expect(find.byKey(const ValueKey('bgm-type-picker')), findsOneWidget);
      expect(find.byKey(const ValueKey('bgm-sort-picker')), findsOneWidget);
      expect(find.byKey(const ValueKey('bgm-preset-season')), findsOneWidget);
      expect(find.byKey(const ValueKey('bgm-preset-top')), findsOneWidget);
      expect(find.byKey(const ValueKey('bgm-facet-year')), findsOneWidget);
      expect(find.byKey(const ValueKey('bgm-facet-genre')), findsOneWidget);

      // Ensure the entire search + filter chrome stays well under 160px on
      // 360x780 mobile even at 1.3x text scale (leaving >75% for posters).
      final toolbarBottom = t
          .getBottomRight(find.byKey(const ValueKey('bgm-search-presets')))
          .dy;
      expect(toolbarBottom, lessThan(150));

      // 1) Toggle "本季新番" -> queries full 3-month quarter airDates.
      await t.ensureVisible(find.byKey(const ValueKey('bgm-preset-season')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('bgm-preset-season')));
      await t.pumpAndSettle();
      expect(api.airDateQueries.last, hasLength(2));
      expect(api.airDateQueries.last.first, startsWith('>='));
      expect(api.airDateQueries.last.last, startsWith('<'));

      // 2) Open "分类" facet sheet, pick "剧场版", switch inside sheet to "来源",
      //    pick "原创", and apply -> tags compose with active season without wiping it!
      final categoryFacet = find.byKey(const ValueKey('bgm-facet-category'));
      await t.ensureVisible(categoryFacet);
      await t.pumpAndSettle();
      await t.tap(categoryFacet);
      await t.pumpAndSettle();

      await t.tap(find.text('剧场版'));
      await t.pumpAndSettle();

      final sourceTab = find.byKey(const ValueKey('bgm-tag-tab-source'));
      await t.ensureVisible(sourceTab);
      await t.pumpAndSettle();
      await t.tap(sourceTab);
      await t.pumpAndSettle();

      await t.tap(find.text('原创'));
      await t.pumpAndSettle();

      await t.tap(find.byKey(const ValueKey('bgm-tag-sheet-apply')));
      await t.pumpAndSettle();

      expect(api.tagQueries.last, ['剧场版', '原创']);
      expect(api.airDateQueries.last, hasLength(2));

      // 3) Compose "高分 ≥8★" on top of existing season + tags.
      final topPreset = find.byKey(const ValueKey('bgm-preset-top'));
      await t.ensureVisible(topPreset);
      await t.pumpAndSettle();
      await t.tap(topPreset);
      await t.pumpAndSettle();

      expect(api.tagQueries.last, ['剧场版', '原创']);
      expect(api.ratingQueries.last, ['>=8']);
      expect(find.byKey(const ValueKey('bgm-active-filters')), findsOneWidget);

      // 4) Open full Filters sheet: "查看结果" must be immediately visible on
      //    screen without scrolling, and tags must start collapsed.
      await t.tap(find.byTooltip('筛选'));
      await t.pumpAndSettle();

      final applyBtn = find.byKey(const ValueKey('bgm-filters-apply'));
      expect(applyBtn, findsOneWidget);
      expect(t.getBottomRight(applyBtn).dy, lessThanOrEqualTo(780));
      expect(
        find.byKey(const ValueKey('bgm-filters-toggle-tags')),
        findsOneWidget,
      );
      expect(find.text('职场'), findsNothing);

      // Expand tags -> reveals hidden tags while keeping "查看结果" pinned!
      await t.tap(find.byKey(const ValueKey('bgm-filters-toggle-tags')));
      await t.pumpAndSettle();
      expect(find.text('职场'), findsOneWidget);
      expect(find.text('收起'), findsOneWidget);
      expect(t.getBottomRight(applyBtn).dy, lessThanOrEqualTo(780));

      await t.tap(applyBtn);
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'Mobile layout safety (360x780 @ 1.3x): first-launch dialog and history cards have zero overflow',
    (t) async {
      t.view.physicalSize = const Size(360, 780);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);

      final now = DateTime.now();
      SharedPreferences.setMockInitialValues({
        'shiori_app_language_v1': 'zh',
        'shiori_progress_v1': WatchProgress.encodeMap({
          'bgm:400602': WatchProgress(
            slug: 'bgm:400602',
            infoUrl: 'https://bgm.tv/subject/400602',
            enTitle: '葬送的芙莉莲 第二季超长标题溢出检查测试',
            jpTitle: '葬送のフリーレン',
            posterUrl: '',
            episodeNumber: 12,
            episodeWatchUrl: 'shiori://bangumi/400602/ep/1012/12',
            positionSeconds: 1120,
            durationSeconds: 1440,
            audio: AudioTrack.sub,
            updatedAtMs: now.millisecondsSinceEpoch,
            watchedEpisodes: const {1, 2, 12},
            viewingMode: ViewingMode.mainland,
            sourceName: '漫岛动漫超长源名称测试',
            watchedSeconds: 5400,
          ),
        }),
      });
      final app = AppController(titleIndex: TitleIndex(load: () async => ''));
      addTearDown(app.dispose);
      await t.runAsync(() => app.bootstrap(fetchRemote: false));

      final pane = ValueNotifier<int>(1);
      addTearDown(pane.dispose);
      await t.pumpWidget(
        _mobileHost(ShelfScreen(controller: app, paneNotifier: pane)),
      );
      await t.pumpAndSettle();
      expect(find.text('大陆追番'), findsOneWidget);
      expect(t.takeException(), isNull);

      // Also verify first-launch mode dialog fits cleanly on 360x780 @ 1.3x.
      final ctx = t.element(find.byType(ShelfScreen));
      showFirstLaunchModeDialog(ctx, app);
      await t.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('first-launch-mode-dialog')),
        findsOneWidget,
      );
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'ConnectionSettings uses BangumiIcon instead of padlock on Bangumi connection header',
    (t) async {
      final app = AppController(titleIndex: TitleIndex(load: () async => ''));
      addTearDown(app.dispose);
      await t.runAsync(() => app.bootstrap(fetchRemote: false));

      await t.pumpWidget(_mobileHost(ConnectionSettings(controller: app)));
      await t.pumpAndSettle();

      expect(find.text('Bangumi 连接'), findsOneWidget);
      expect(find.byType(BangumiIcon), findsWidgets);
      expect(find.byIcon(Icons.lock_outline_rounded), findsNothing);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'ShelfScreen Saved pane integrates Bangumi status tabs & Animeko-style cards on 360x780 @ 1.3x',
    (t) async {
      t.view.physicalSize = const Size(360, 780);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);

      SharedPreferences.setMockInitialValues({'shiori_app_language_v1': 'zh'});
      final session = BangumiSession(client: _FakeBangumiClient());
      final app = AppController(
        bangumi: session,
        titleIndex: TitleIndex(load: () async => ''),
      );
      addTearDown(app.dispose);
      await t.runAsync(() async {
        await app.bootstrap(fetchRemote: false);
        await app.setViewingMode(ViewingMode.mainland);
        await session.save(
          const BangumiEntry(
            subject: BangumiSubject(
              id: 601,
              name: 'Itsudatte Bokura no Koi wa 10 cm Datta.',
              nameCn: '我们的爱总是只有10厘米。',
              eps: 6,
            ),
            status: BangumiStatus.watching,
            progress: 1,
          ),
        );
        await session.save(
          const BangumiEntry(
            subject: BangumiSubject(
              id: 602,
              name: 'Tsuki ga Kirei',
              nameCn: '月色真美',
              eps: 12,
            ),
            status: BangumiStatus.wish,
            progress: 0,
          ),
        );
      });

      final pane = ValueNotifier<int>(0);
      addTearDown(pane.dispose);
      await t.pumpWidget(
        _mobileHost(ShelfScreen(controller: app, paneNotifier: pane)),
      );
      await t.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('bgm-shelf-status-tabs')),
        findsOneWidget,
      );
      expect(find.text('在看 1'), findsOneWidget);
      expect(find.text('想看 1'), findsOneWidget);
      // Defaults to Watching tab and renders Animeko-style card with Continue Ep 02 CTA.
      expect(find.text('我们的爱总是只有10厘米。'), findsOneWidget);
      expect(find.text('继续观看 02'), findsOneWidget);
      expect(find.text('选集'), findsOneWidget);

      // Switch to Wish tab.
      await t.tap(find.text('想看 1'));
      await t.pumpAndSettle();
      expect(find.text('月色真美'), findsOneWidget);
      expect(find.text('开始观看'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );

  test(
    'toggleBangumiBookmark auto-syncs untracked anime to Bangumi wish without overwriting watching status',
    () async {
      final session = BangumiSession(client: _FakeBangumiClient());
      final app = AppController(
        bangumi: session,
        titleIndex: TitleIndex(load: () async => ''),
      );
      addTearDown(app.dispose);
      await app.bootstrap(fetchRemote: false);

      const anime = BangumiSubject(
        id: 701,
        name: 'Frieren',
        nameCn: '芙莉莲',
        eps: 12,
      );
      await toggleBangumiBookmark(app, anime);
      expect(app.isBookmarked(anime.slug), isTrue);
      expect(session.entry(701)?.status, BangumiStatus.wish);

      // Update Bangumi status to Watching with rating, then toggle bookmark off and back on:
      // existing Watching status and rating must never be downgraded back to Wish.
      await session.save(
        const BangumiEntry(
          subject: anime,
          status: BangumiStatus.watching,
          rate: 9,
        ),
      );
      await toggleBangumiBookmark(app, anime);
      await toggleBangumiBookmark(app, anime);
      expect(session.entry(701)?.status, BangumiStatus.watching);
      expect(session.entry(701)?.rate, 9);
    },
  );

  testWidgets(
    'ShelfScreen Saved pane in English mode surfaces AniList sync banner when signed out',
    (t) async {
      SharedPreferences.setMockInitialValues({
        'shiori_app_language_v1': 'zh',
        'shiori_viewing_mode_v1': 'english',
      });
      final app = AppController(titleIndex: TitleIndex(load: () async => ''));
      addTearDown(app.dispose);
      await t.runAsync(() => app.bootstrap(fetchRemote: false));

      final pane = ValueNotifier<int>(0);
      addTearDown(pane.dispose);
      await t.pumpWidget(
        _mobileHost(ShelfScreen(controller: app, paneNotifier: pane)),
      );
      await t.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('shelf-connect-anilist')),
        findsOneWidget,
      );
      expect(find.text('同步 AniList 追番列表'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );
}
