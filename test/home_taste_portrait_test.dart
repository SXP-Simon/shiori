import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/data/bangumi/bangumi_models.dart';
import 'package:shiori/data/title_index.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/screens/home_screen.dart';
import 'package:shiori/ui/screens/home_taste_screen.dart';
import 'package:shiori_recommend/shiori_recommend.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'support/anilist_fixture.dart';
import 'support/home_fixture.dart';
import 'support/shiori_fonts.dart';

Future<AppController> _initApp({
  WidgetTester? tester,
  bool signedBangumi = false,
  List<BangumiEntry> rows = const [],
  AppLanguage language = AppLanguage.zh,
}) async {
  SharedPreferences.setMockInitialValues({
    'shiori_viewing_mode_v1': [
      signedBangumi ? 'mainland' : 'english',
      signedBangumi ? 'bangumi' : 'aniList',
    ],
    'shiori_app_language_v1': language.name,
  });
  final source = HomeSource();
  source.rows = [
    for (var i = 1; i <= 24; i++)
      homeCard(
        i,
        title: 'Season $i',
        genres: [if (i.isEven) 'Sci-Fi' else 'Comedy'],
      ),
  ];
  source.feed = HomeFeed(
    featured: [
      homeCard(25, title: 'Star Alpha', genres: ['Sci-Fi']),
    ],
    fresh: [
      for (var i = 25; i <= 48; i++)
        homeCard(
          i,
          title: 'Show $i',
          genres: [if (i.isEven) 'Sci-Fi' else 'Mystery'],
        ),
    ],
    topWeek: [
      homeCard(26, title: 'Show 26', genres: ['Sci-Fi']),
    ],
    topAll: [
      homeCard(27, title: 'Show 27', genres: ['Mystery']),
    ],
  );
  final session = HomeSession(signed: signedBangumi, rows: rows);
  final app = AppController(
    client: source,
    anilist: AniListFixture().client,
    bangumi: session,
    titleIndex: TitleIndex(load: () async => ''),
    catalogCache: HomeCache(),
  );
  Future<void> boot() async {
    await app.bootstrap(fetchRemote: false);
    await app.setAppLanguage(language);
    await app.refreshHome(includeSeason: false);
    await app.loadSeason(day: homeDay);
  }

  if (tester != null) {
    await tester.runAsync(boot);
  } else {
    await boot();
  }
  return app;
}

Widget _host(
  AppController app, {
  Brightness brightness = Brightness.light,
  double textScale = 1.0,
  Locale locale = const Locale('zh', 'CN'),
}) => MaterialApp(
  locale: locale,
  supportedLocales: AppLanguage.supportedLocales,
  localizationsDelegates: AppLanguage.localizationsDelegates,
  theme: buildNouveauTheme(BotanicalPalette.coralRose, brightness),
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(
      context,
    ).copyWith(textScaler: TextScaler.linear(textScale)),
    child: child!,
  ),
  home: NouveauPage(
    body: SafeArea(
      child: HomeScreen(controller: app, today: homeDay),
    ),
  ),
);

void main() {
  setUpAll(loadShioriFonts);

  test(
    'exposure -> click -> conversion funnel, presets, and scope isolation work',
    () async {
      final app = await _initApp();
      addTearDown(app.dispose);

      const sciFi = FacetKey(FacetKind.genre, '科幻');
      final cand = RecommendCandidate(id: 'show-2', facets: {sciFi});

      var notifications = 0;
      app.addListener(() => notifications++);

      // Silent behavioral hooks must not notify listeners.
      app.recordHomeExposures([cand]);
      app.recordHomeClick(cand, driver: RecommendationComponent.vitality);
      expect(notifications, 0);
      expect(app.tasteLedger.facets[sciFi]!.impressions, 1);
      expect(app.tasteLedger.facets[sciFi]!.clicks, 1);

      // Adding a bookmark closes attribution as a conversion.
      await app.toggleBookmark(homeCard(2, genres: ['Sci-Fi']));
      expect(app.tasteLedger.facets[sciFi]!.conversions, 1);
      expect(
        app.tasteLedger.componentConversions[RecommendationComponent.vitality],
        1,
      );

      // One-tap preset activates all bundled genres and notifies listeners.
      final cozy = AnimeTaxonomy.presets.firstWhere(
        (p) => p.kind == TastePresetKind.cozyEveryday,
      );
      expect(await app.toggleTastePreset(cozy), isTrue);
      expect(app.tasteLedger.isPresetActive(cozy), isTrue);
      expect(notifications, greaterThan(0));

      // Switching viewing mode isolates the ledger scope.
      await app.setViewingMode(ViewingMode.mainland);
      expect(app.tasteLedger.facets, isEmpty);
      expect(app.tasteLedger.isPresetActive(cozy), isFalse);

      // Switching back restores the original English/AniList guest ledger.
      await app.setViewingMode(ViewingMode.english);
      expect(app.tasteLedger.facets[sciFi]!.conversions, 1);
      expect(app.tasteLedger.isPresetActive(cozy), isTrue);

      // Toggling preset again clears seeded facets cleanly.
      expect(await app.toggleTastePreset(cozy), isFalse);
      expect(app.tasteLedger.isPresetActive(cozy), isFalse);

      // Flavor and facet overrides persist and notify listeners.
      await app.setRecommendationFlavor(RecommendationFlavor.discovery);
      expect(app.recommendationFlavor, RecommendationFlavor.discovery);
      expect(
        app.store.loadRecommendationFlavor(),
        RecommendationFlavor.discovery,
      );
      await app.setRecommendationFacetOverride(sciFi, FacetOverride.boost);
      expect(app.tasteLedger.facets[sciFi]!.override, FacetOverride.boost);

      // Guide dismissal persists and resets with portrait clear.
      await app.setTasteGuideDismissed(true);
      expect(app.tasteGuideDismissed, isTrue);

      await app.resetTastePortrait();
      expect(app.tasteLedger.facets, isEmpty);
      expect(app.tasteGuideDismissed, isFalse);
    },
  );

  testWidgets(
    'viewport impression tracking counts only visible recommended posters',
    (tester) async {
      tester.view.physicalSize = const Size(390, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final app = await _initApp(tester: tester);
      addTearDown(app.dispose);
      await tester.pumpWidget(_host(app));
      await tester.pumpAndSettle();

      // Home stays clean: no taste strip or duplicate portrait button.
      expect(find.byType(NouveauTasteStrip), findsNothing);
      expect(find.byTooltip('口味画像'), findsNothing);

      // At scroll offset 0, the hero and horizontal shelf fill the viewport so
      // no recommended poster grid cards are visible yet.
      expect(app.tasteLedger.facets, isEmpty);

      final homeScroll = find
          .descendant(
            of: find.byKey(const ValueKey('home-content')),
            matching: find.byType(Scrollable),
          )
          .first;
      tester.state<ScrollableState>(homeScroll).position.jumpTo(760);
      await tester.pumpAndSettle();

      final exposedCount = app.tasteLedger.facets.values.fold(
        0,
        (sum, e) => sum + e.impressions,
      );
      expect(exposedCount, greaterThan(0));
      final maxSingleFacetImp = app.tasteLedger.facets.values.fold(
        0,
        (m, e) => e.impressions > m ? e.impressions : m,
      );
      expect(maxSingleFacetImp, lessThan(20));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'quick sheet applies preset, pushes open-canvas taste subpage, and exports minimal poster PNG',
    (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      String? copiedText;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copiedText = (call.arguments as Map)['text'] as String?;
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );

      final app = await _initApp(tester: tester, language: AppLanguage.zh);
      addTearDown(app.dispose);
      await tester.pumpWidget(_host(app));
      await tester.pumpAndSettle();

      // Open compact cardless quick sheet from the Home section header.
      final homeScroll = find
          .descendant(
            of: find.byKey(const ValueKey('home-content')),
            matching: find.byType(Scrollable),
          )
          .first;
      final prefsBtn = find.byTooltip('推荐偏好');
      await tester.scrollUntilVisible(prefsBtn, 200, scrollable: homeScroll);
      await tester.ensureVisible(prefsBtn);
      await tester.pumpAndSettle();
      await tester.tap(prefsBtn);
      await tester.pumpAndSettle();

      final sheet = find.byType(NouveauGlassBottomSheet);
      expect(sheet, findsOneWidget);
      expect(
        find.descendant(
          of: sheet,
          matching: find.byType(NouveauTastePersonaCard),
        ),
        findsNothing,
      );
      expect(
        find.descendant(of: sheet, matching: find.textContaining('纯本机')),
        findsNothing,
      );

      // Select one-tap preset directly in the quick sheet.
      final presetChip = find.descendant(
        of: sheet,
        matching: find.text('轻松日常'),
      );
      await tester.ensureVisible(presetChip);
      await tester.pumpAndSettle();
      await tester.tap(presetChip);
      await tester.pumpAndSettle();
      expect(app.tasteLedger.facets.length, greaterThanOrEqualTo(3));

      // Navigate one level deeper to HomeTasteScreen.
      final tasteEntry = find.descendant(
        of: sheet,
        matching: find.text('追番口味'),
      );
      await tester.ensureVisible(tasteEntry);
      await tester.pumpAndSettle();
      await tester.tap(tasteEntry);
      await tester.pumpAndSettle();

      expect(find.byType(HomeTasteScreen), findsOneWidget);
      // Single restrained privacy notice lives only at the bottom of subpage.
      final footer = find.text('推荐偏好与观看记录仅保存在本机。');
      await tester.scrollUntilVisible(
        footer,
        250,
        scrollable: find
            .descendant(
              of: find.byType(HomeTasteScreen),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(footer, findsOneWidget);
      expect(find.textContaining('曝光 '), findsNothing);
      expect(find.textContaining('转化率'), findsNothing);

      // Copy concise 3-line summary.
      await tester.tap(find.byTooltip('复制'));
      await tester.pumpAndSettle();
      expect(copiedText, isNotNull);
      expect(copiedText, isNot(contains('纯本机')));
      expect(copiedText, isNot(contains('http')));
      expect(copiedText!.split('\n').length, lessThanOrEqualTo(3));

      // Open minimalist exhibition share poster and verify PNG export.
      await tester.tap(find.byTooltip('分享海报'));
      await tester.pumpAndSettle();

      final cardFinder = find.byKey(
        const ValueKey('shiori-taste-share-artwork'),
      );
      expect(cardFinder, findsOneWidget);
      expect(
        find.descendant(of: cardFinder, matching: find.textContaining('纯本机')),
        findsNothing,
      );
      expect(
        find.descendant(of: cardFinder, matching: find.textContaining('不含账号')),
        findsNothing,
      );
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find
            .descendant(of: cardFinder, matching: find.byType(RepaintBoundary))
            .first,
      );
      final pngLength = await tester.runAsync(() async {
        final image = await boundary.toImage(pixelRatio: 2.0);
        try {
          final data = await image.toByteData(format: ui.ImageByteFormat.png);
          return data?.lengthInBytes ?? 0;
        } finally {
          image.dispose();
        }
      });
      expect(pngLength, greaterThan(5000));

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      // Trigger fatigue guardrail and verify one-tap recovery preserves conversions.
      const sciFi = FacetKey(FacetKind.genre, '科幻');
      const mystery = FacetKey(FacetKind.genre, '悬疑');
      app.recordHomeClick(RecommendCandidate(id: 'conv-1', facets: {sciFi}));
      app.recordRecommendationConversion('conv-1', labels: const ['Sci-Fi']);
      for (var i = 0; i < 8; i++) {
        app.recordHomeExposures([
          RecommendCandidate(id: 'fatigue-$i', facets: {sciFi, mystery}),
        ]);
      }
      await app.relieveTasteFatigue(
        switchFlavor: RecommendationFlavor.discovery,
      );
      expect(app.tasteLedger.facets[sciFi]!.unclickedStreak, 0);
      expect(app.recommendationFlavor, RecommendationFlavor.discovery);
      expect(app.tasteLedger.facets[sciFi]!.conversions, 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'poster sheet preserves Shift+F10 -> Tab -> Enter with quiet reason line',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final app = await _initApp(tester: tester);
      addTearDown(app.dispose);
      app.seedForTest(
        bookmarks: [
          homeCard(99, genres: ['Sci-Fi']),
        ],
      );
      await tester.pumpWidget(_host(app));
      await tester.pumpAndSettle();

      tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position
          .jumpTo(510);
      await tester.pumpAndSettle();

      final recommended = find
          .byWidgetPredicate(
            (w) =>
                w is NouveauPosterCard &&
                w.key is ValueKey<String> &&
                (w.key! as ValueKey<String>).value.startsWith('recommended-'),
          )
          .hitTestable();
      final card = tester.widget<NouveauPosterCard>(recommended.first);
      final id = (card.key! as ValueKey<String>).value.substring(
        'recommended-'.length,
      );
      final caption = find.descendant(
        of: recommended.first,
        matching: find.text(card.title),
      );
      Focus.of(tester.element(caption)).requestFocus();
      await tester.pump();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.f10);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.f10);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pumpAndSettle();

      expect(find.byType(NouveauTokenPill), findsWidgets);
      final hide = find.text('不感兴趣');
      expect(hide, findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      expect(Focus.of(tester.element(hide)).hasPrimaryFocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(app.hiddenRecommendations, {id});
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'HomeTasteScreen hides TV/era noise, tunes via TasteMap modal, searches 85-tag catalog at 320px/1.75x',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final app = await _initApp(tester: tester, language: AppLanguage.zh);
      addTearDown(app.dispose);
      app.seedForTest(
        bookmarks: [
          homeCard(91, genres: ['Sci-Fi']),
          homeCard(92, genres: ['Comedy']),
        ],
      );
      const tv = FacetKey(FacetKind.format, 'TV');
      const era = FacetKey(FacetKind.era, '2025+');
      const sciFi = FacetKey(FacetKind.genre, '科幻');
      // Saturate non-topical format/era facets to prove they never leak into UI.
      for (var i = 0; i < 6; i++) {
        app.recordHomeExposures([
          RecommendCandidate(id: 'fmt-$i', facets: {tv, era}),
        ]);
        app.recordHomeClick(
          RecommendCandidate(id: 'fmt-$i', facets: {tv, era}),
        );
      }
      app.recordHomeExposures([
        RecommendCandidate(id: 'x1', facets: {sciFi}),
      ]);
      app.recordHomeClick(RecommendCandidate(id: 'x1', facets: {sciFi}));

      for (final (
            locale,
            brightness,
            prefsTooltip,
            flavorLabel,
            targetFlavor,
            tasteTitle,
          )
          in [
            (
              const Locale('zh', 'CN'),
              Brightness.light,
              '推荐偏好',
              '尝鲜',
              RecommendationFlavor.discovery,
              '追番口味',
            ),
            (
              const Locale('en', 'US'),
              Brightness.dark,
              'Recommendation preferences',
              'Familiar',
              RecommendationFlavor.comfort,
              'Watching taste',
            ),
          ]) {
        await tester.runAsync(
          () => app.setAppLanguage(
            locale.languageCode == 'zh' ? AppLanguage.zh : AppLanguage.en,
          ),
        );
        await tester.pumpWidget(
          _host(app, brightness: brightness, textScale: 1.75, locale: locale),
        );
        await tester.pumpAndSettle();
        final homeScroll = find
            .descendant(
              of: find.byKey(const ValueKey('home-content')),
              matching: find.byType(Scrollable),
            )
            .first;
        tester.state<ScrollableState>(homeScroll).position.jumpTo(0);
        await tester.pumpAndSettle();
        final button = find.byTooltip(prefsTooltip);
        await tester.scrollUntilVisible(button, 200, scrollable: homeScroll);
        await tester.ensureVisible(button);
        await tester.pumpAndSettle();
        await tester.tap(button);
        await tester.pumpAndSettle();

        final sheet = find.byType(NouveauGlassBottomSheet);
        final flavorOption = find.descendant(
          of: find.byType(PrismSegmentedPill<RecommendationFlavor>),
          matching: find.text(flavorLabel),
        );
        await tester.ensureVisible(flavorOption);
        await tester.pumpAndSettle();
        await tester.tap(flavorOption);
        await tester.pumpAndSettle();
        expect(app.recommendationFlavor, targetFlavor);

        final openTaste = find.descendant(
          of: sheet,
          matching: find.text(tasteTitle),
        );
        await tester.ensureVisible(openTaste);
        await tester.pumpAndSettle();
        await tester.tap(openTaste);
        await tester.pumpAndSettle();

        expect(find.byType(HomeTasteScreen), findsOneWidget);
        expect(find.byType(NouveauCompositionRing), findsOneWidget);
        expect(find.byType(NouveauBookmarkMascot), findsOneWidget);
        // Non-topical metadata must never appear as headline taste labels.
        expect(find.textContaining('TV'), findsNothing);
        expect(find.textContaining('近期新番'), findsNothing);

        final tasteScroll = find
            .descendant(
              of: find.byType(HomeTasteScreen),
              matching: find.byType(Scrollable),
            )
            .first;
        await tester.scrollUntilVisible(
          find.byType(NouveauTasteMap),
          180,
          scrollable: tasteScroll,
        );
        await tester.pumpAndSettle();
        expect(find.byType(NouveauTasteMap), findsOneWidget);
        expect(find.textContaining('TV'), findsNothing);
        expect(find.textContaining('近期新番'), findsNothing);

        if (locale.languageCode == 'zh') {
          // Tap a NouveauTasteMap tile -> single-tag tuning sheet -> 多推一点.
          final tile = find.descendant(
            of: find.byType(NouveauTasteMap),
            matching: find.text('科幻'),
          );
          await tester.ensureVisible(tile);
          await tester.pumpAndSettle();
          await tester.tap(tile);
          await tester.pumpAndSettle();

          final boostChoice = find.text('多推一点');
          await tester.ensureVisible(boostChoice);
          await tester.pumpAndSettle();
          await tester.tap(boostChoice);
          await tester.pumpAndSettle();
          expect(app.tasteLedger.facets[sciFi]?.override, FacetOverride.boost);

          // Open searchable 85-tag catalog modal and boost CGDCT / 轻百.
          final browseBtn = find.textContaining('管理全部题材');
          await tester.scrollUntilVisible(
            browseBtn,
            180,
            scrollable: tasteScroll,
          );
          await tester.ensureVisible(browseBtn);
          await tester.pumpAndSettle();
          await tester.tap(browseBtn);
          await tester.pumpAndSettle();

          final searchField = find.descendant(
            of: find.byType(NouveauSearchBar),
            matching: find.byType(TextField),
          );
          await tester.enterText(searchField, 'CGDCT');
          await tester.pumpAndSettle();

          final cgdctChip = find.descendant(
            of: find.byType(NouveauGlassBottomSheet),
            matching: find.text('轻百'),
          );
          await tester.ensureVisible(cgdctChip);
          await tester.pumpAndSettle();
          await tester.tap(cgdctChip);
          await tester.pumpAndSettle();
          expect(
            app
                .tasteLedger
                .facets[const FacetKey(FacetKind.genre, '轻百')]
                ?.override,
            FacetOverride.boost,
          );

          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
        }

        await tester.binding.handlePopRoute();
        await tester.pump(const Duration(seconds: 4));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }
    },
  );
}
