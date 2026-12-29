import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/data/nine_anime/nine_anime_client.dart';
import 'package:shiori/data/title_index.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/state/bangumi_session.dart';
import 'package:shiori/ui/bangumi/detail.dart';
import 'package:shiori/ui/screens/anime_detail_screen.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'support/anilist_fixture.dart';
import 'support/home_fixture.dart';
import 'support/shiori_fonts.dart';

class _DetailSource extends NineAnimeClient {
  int requests = 0;
  bool fail = true;

  @override
  Future<AnimeDetail> fetchDetail(String infoUrl) async {
    requests++;
    if (fail) throw StateError('secret-internal-token-123');
    return const AnimeDetail(
      slug: 'sora',
      enTitle: 'Sora',
      jpTitle: '空',
      posterUrl: '',
      backdropUrl: '',
      infoUrl: 'https://9anime.ms/info/sora',
      synopsis: 'A calm sky.',
      episodes: [
        EpisodeItem(
          number: 1,
          title: 'EP 1',
          watchUrl: 'https://9anime.ms/watch/1',
        ),
      ],
    );
  }
}

class _DetailBangumi extends BangumiClient {
  int requests = 0;
  bool fail = true;

  @override
  Future<BangumiSubject> subject(int id) async {
    requests++;
    if (fail) throw StateError('bgm-secret-failure-456');
    return BangumiSubject(
      id: id,
      type: 2,
      name: '空',
      nameCn: 'Sora',
      summary: 'A calm sky.',
    );
  }

  @override
  Future<List<BangumiEpisode>> episodes(int id, {int? type}) async => const [];

  @override
  Future<List<BangumiPerson>> characters(int id) async => const [];

  @override
  Future<List<BangumiPerson>> persons(int id) async => const [];

  @override
  Future<List<BangumiSubject>> relations(int id) async => const [];

  @override
  Future<List<BangumiSubject>> recommendations(BangumiSubject subject) async =>
      const [];
}

Future<void> _mount(
  WidgetTester t,
  Widget page, {
  Size size = const Size(390, 844),
  double scale = 1,
  bool chinese = false,
}) async {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = size;
  t.view.padding = const FakeViewPadding(top: 18, bottom: 24);
  t.view.viewPadding = const FakeViewPadding(top: 18, bottom: 24);
  addTearDown(t.view.reset);
  await t.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      locale: (chinese ? AppLanguage.zh : AppLanguage.en).locale,
      supportedLocales: AppLanguage.supportedLocales,
      localizationsDelegates: AppLanguage.localizationsDelegates,
      theme: buildNouveauTheme(BotanicalPalette.coralRose, Brightness.light),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: page,
    ),
  );
  await t.pumpAndSettle();
}

void _expectBalanced(WidgetTester t, {double bottom = 844 - 24}) {
  final state = find.byType(NouveauCrestEmptyState);
  expect(state, findsOneWidget);
  final header = find.byType(NouveauDetailHeroHeader);
  final crest = find.descendant(of: state, matching: find.byType(ShioriCrest));
  final retry = find.descendant(
    of: state,
    matching: find.byType(NouveauVineButton),
  );
  final topGap = t.getTopLeft(crest).dy - t.getBottomLeft(header).dy;
  final bottomGap = bottom - t.getBottomLeft(retry).dy;
  expect(topGap, greaterThan(28));
  expect(bottomGap, greaterThan(28));
  expect((topGap - bottomGap).abs(), lessThan(56));
  expect(t.takeException(), isNull);
}

Finder get _verticalScroll => find.byWidgetPredicate(
  (w) =>
      w is Scrollable && axisDirectionToAxis(w.axisDirection) == Axis.vertical,
);

void main() {
  setUpAll(loadShioriFonts);

  setUp(() {
    SharedPreferences.setMockInitialValues({
      'shiori_viewing_mode_v1': ['english', 'aniList'],
    });
  });

  testWidgets(
    'AnimeDetailScreen centers initial failure, hides dead controls and retries',
    (t) async {
      final source = _DetailSource();
      final app = AppController(
        client: source,
        anilist: AniListFixture().client,
        catalogCache: HomeCache(),
        titleIndex: TitleIndex(load: () async => ''),
      );
      addTearDown(app.dispose);

      await _mount(
        t,
        AnimeDetailScreen(
          controller: app,
          infoUrl: 'https://9anime.ms/info/sora',
        ),
      );

      expect(find.text('Could not load'), findsOneWidget);
      expect(find.textContaining('secret-internal-token'), findsNothing);
      expect(find.text('Play · EP 1'), findsNothing);
      expect(find.byType(PrismSegmentedPill<TitleLanguage>), findsNothing);
      expect(find.byTooltip('Bookmark'), findsNothing);
      expect(find.byType(NouveauGlassCircleButton), findsNothing);
      _expectBalanced(t);

      // Keyboard activation retries cleanly.
      Focus.of(t.element(find.text('Retry'))).requestFocus();
      await t.pump();
      source.fail = false;
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await t.pumpAndSettle();
      expect(source.requests, 2);
      expect(find.text('Sora'), findsOneWidget);
      expect(find.text('Play · EP 1'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'AnimeDetailScreen with initialItem keeps known info and supports pull-to-refresh',
    (t) async {
      final source = _DetailSource();
      final app = AppController(
        client: source,
        anilist: AniListFixture().client,
        catalogCache: HomeCache(),
        titleIndex: TitleIndex(load: () async => ''),
      );
      addTearDown(app.dispose);
      final card = homeCard(7, title: 'Starlight');

      await _mount(
        t,
        AnimeDetailScreen(
          controller: app,
          infoUrl: card.infoUrl,
          initialItem: card,
        ),
      );

      expect(find.text('Starlight'), findsOneWidget);
      expect(find.text('Could not load'), findsOneWidget);
      expect(find.byType(PrismSegmentedPill<TitleLanguage>), findsOneWidget);
      expect(find.text('Play · EP 1'), findsNothing);
      expect(find.textContaining('secret-internal-token'), findsNothing);
      _expectBalanced(t);

      source.fail = false;
      await t.drag(find.text('Could not load'), const Offset(0, 420));
      await t.pumpAndSettle();
      expect(source.requests, 2);
      expect(find.text('Sora'), findsOneWidget);
    },
  );

  for (final (size, scale) in [
    (const Size(720, 360), 1.0),
    (const Size(320, 568), 2.0),
  ]) {
    testWidgets(
      'AnimeDetailScreen failure stays reachable at $size and ${scale}x text',
      (t) async {
        final source = _DetailSource();
        final app = AppController(
          client: source,
          anilist: AniListFixture().client,
          catalogCache: HomeCache(),
          titleIndex: TitleIndex(load: () async => ''),
        );
        addTearDown(app.dispose);

        await _mount(
          t,
          AnimeDetailScreen(
            controller: app,
            infoUrl: 'https://9anime.ms/info/sora',
          ),
          size: size,
          scale: scale,
        );
        expect(_verticalScroll, findsOneWidget);
        final pos = t.state<ScrollableState>(_verticalScroll).position;
        pos.jumpTo(pos.maxScrollExtent);
        await t.pumpAndSettle();
        final retry = find.widgetWithText(NouveauVineButton, 'Retry');
        expect(retry.hitTestable(), findsOneWidget);
        expect(t.getBottomLeft(retry).dy, lessThanOrEqualTo(size.height - 24));
        expect(t.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'BangumiDetailScreen centers initial failure with web fallback and retries',
    (t) async {
      final api = _DetailBangumi();
      final app = AppController(
        bangumi: BangumiSession(client: api),
        catalogCache: HomeCache(),
        titleIndex: TitleIndex(load: () async => ''),
      );
      addTearDown(app.dispose);

      await _mount(t, BangumiDetailScreen(controller: app, id: 42));

      expect(find.text('Could not load the title.'), findsOneWidget);
      expect(find.text('Open on Bangumi'), findsOneWidget);
      expect(find.textContaining('bgm-secret-failure'), findsNothing);
      final state = find.byType(NouveauCrestEmptyState);
      final header = find.byType(NouveauDetailHeroHeader);
      final crest = find.descendant(
        of: state,
        matching: find.byType(ShioriCrest),
      );
      final fallback = find.widgetWithText(NouveauButton, 'Open on Bangumi');
      final topGap = t.getTopLeft(crest).dy - t.getBottomLeft(header).dy;
      final bottomGap = 844 - 24 - t.getBottomLeft(fallback).dy;
      expect(topGap, greaterThan(28));
      expect(bottomGap, greaterThan(28));
      expect((topGap - bottomGap).abs(), lessThan(56));

      api.fail = false;
      await t.tap(find.widgetWithText(NouveauVineButton, 'Retry'));
      await t.pumpAndSettle();
      expect(api.requests, 2);
      expect(find.text('Sora'), findsOneWidget);
      expect(find.text('Could not load the title.'), findsNothing);
      expect(t.takeException(), isNull);
    },
  );

  for (final (size, scale) in [
    (const Size(720, 360), 1.0),
    (const Size(320, 568), 2.0),
  ]) {
    testWidgets(
      'BangumiDetailScreen failure stays reachable at $size and ${scale}x text',
      (t) async {
        final api = _DetailBangumi();
        final app = AppController(
          bangumi: BangumiSession(client: api),
          catalogCache: HomeCache(),
          titleIndex: TitleIndex(load: () async => ''),
        );
        addTearDown(app.dispose);

        await _mount(
          t,
          BangumiDetailScreen(controller: app, id: 42),
          size: size,
          scale: scale,
        );
        expect(_verticalScroll, findsOneWidget);
        final pos = t.state<ScrollableState>(_verticalScroll).position;
        pos.jumpTo(pos.maxScrollExtent);
        await t.pumpAndSettle();
        final fallback = find.widgetWithText(NouveauButton, 'Open on Bangumi');
        expect(fallback.hitTestable(), findsOneWidget);
        expect(
          t.getBottomLeft(fallback).dy,
          lessThanOrEqualTo(size.height - 24),
        );
        expect(t.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'BangumiDetailScreen keeps inline banner when cached subject fails refresh',
    (t) async {
      final api = _DetailBangumi();
      final app = AppController(
        bangumi: BangumiSession(client: api),
        catalogCache: HomeCache(),
        titleIndex: TitleIndex(load: () async => ''),
      );
      addTearDown(app.dispose);

      await _mount(
        t,
        BangumiDetailScreen(
          controller: app,
          id: 42,
          initial: const BangumiSubject(
            id: 42,
            type: 2,
            name: 'Cached Show',
            summary: 'Offline summary.',
          ),
        ),
      );
      expect(find.byType(NouveauCrestEmptyState), findsNothing);
      expect(find.byType(NouveauNoticeBanner), findsWidgets);
      expect(
        find.text('Some data is unavailable. Showing what’s saved.'),
        findsOneWidget,
      );
      expect(find.text('Cached Show'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );
}
