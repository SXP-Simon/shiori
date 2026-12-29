import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/data/nine_anime/nine_anime_client.dart';
import 'package:shiori/data/title_index.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/state/bangumi_session.dart';
import 'package:shiori/ui/bangumi/common.dart';
import 'package:shiori/ui/bangumi/detail.dart';
import 'package:shiori/ui/screens/anime_detail_screen.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'support/anilist_fixture.dart';
import 'support/home_fixture.dart';
import 'support/shiori_fonts.dart';

const _detailUrl = 'https://example.invalid/info/lantern-harbor';
const _sampleCard = AnimeCardItem(
  slug: 'lantern-harbor',
  enTitle: 'Lantern Harbor',
  jpTitle: '灯火の港',
  posterUrl: '',
  infoUrl: _detailUrl,
  genres: ['Drama'],
  subCount: 1,
);
const _sampleDetail = AnimeDetail(
  slug: 'lantern-harbor',
  enTitle: 'Lantern Harbor',
  jpTitle: '灯火の港',
  infoUrl: _detailUrl,
  posterUrl: '',
  synopsis:
      'A fictional coastal town gathers beneath drifting harbor lanterns.',
  genres: ['Drama'],
  episodes: [
    EpisodeItem(
      number: 1,
      title: 'Harbor Lights',
      watchUrl: 'https://example.invalid/watch/lantern-1',
    ),
  ],
);
const _sampleSubject = BangumiSubject(
  id: 901,
  name: '灯火の港',
  nameCn: '灯火港湾',
  type: 2,
  summary: '虚构的港口小镇在夏夜放飞灯笼的故事。',
);

class _DetailSource extends NineAnimeClient {
  bool fail = true;
  int attempts = 0;

  @override
  Future<AnimeDetail> fetchDetail(String infoUrl) async {
    attempts++;
    if (fail) throw StateError('offline');
    return _sampleDetail;
  }
}

class _BgmSource extends BangumiClient {
  bool fail = true;
  int attempts = 0;

  @override
  Future<BangumiSubject> subject(int id) async {
    attempts++;
    if (fail) throw StateError('offline');
    return _sampleSubject;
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

Future<({AppController app, _DetailSource source, _BgmSource bgm})> _mount(
  WidgetTester tester, {
  required Widget Function(AppController app) builder,
  required Size size,
  double scale = 1,
  double bottom = 0,
  bool chinese = true,
}) async {
  SharedPreferences.setMockInitialValues({
    'shiori_app_language_v1': chinese ? 'zh' : 'en',
    'shiori_viewing_mode_v1': ['english', 'aniList'],
  });
  final source = _DetailSource();
  final bgm = _BgmSource();
  final app = AppController(
    client: source,
    anilist: AniListFixture().client,
    bangumi: BangumiSession(client: bgm),
    titleIndex: TitleIndex(load: () async => ''),
    catalogCache: HomeCache(),
  );
  addTearDown(app.dispose);
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  tester.view.padding = FakeViewPadding(top: 18, bottom: bottom);
  tester.view.viewPadding = FakeViewPadding(top: 18, bottom: bottom);
  addTearDown(tester.view.reset);
  await tester.runAsync(() => app.bootstrap(fetchRemote: false));
  await tester.pumpWidget(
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
      home: builder(app),
    ),
  );
  await tester.pumpAndSettle();
  return (app: app, source: source, bgm: bgm);
}

Finder _verticalScroll() => find.byWidgetPredicate(
  (w) =>
      w is Scrollable && axisDirectionToAxis(w.axisDirection) == Axis.vertical,
);

void _expectBalanced(
  WidgetTester tester, {
  required double top,
  required double bottom,
  required Finder last,
}) {
  final crest = find.descendant(
    of: find.byType(NouveauCrestEmptyState),
    matching: find.byType(ShioriCrest),
  );
  final before = tester.getTopLeft(crest).dy - top;
  final after = bottom - tester.getBottomLeft(last).dy;
  final details =
      'top=$top crestTop=${tester.getTopLeft(crest).dy} '
      'lastBottom=${tester.getBottomLeft(last).dy} bottom=$bottom '
      'before=$before after=$after '
      'hero=${tester.getRect(find.byType(NouveauDetailHeroHeader))} '
      'scrollMax=${tester.state<ScrollableState>(_verticalScroll()).position.maxScrollExtent}';
  expect(before, greaterThanOrEqualTo(24), reason: details);
  expect(after, greaterThanOrEqualTo(24), reason: details);
  expect((before - after).abs(), lessThan(48), reason: details);
}

Future<void> _scrollToBottom(WidgetTester tester) async {
  final position = tester.state<ScrollableState>(_verticalScroll()).position;
  position.jumpTo(position.maxScrollExtent);
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(loadShioriFonts);

  testWidgets(
    'AnimeDetailScreen centers initial failure at 360x720 portrait and retries',
    (tester) async {
      final env = await _mount(
        tester,
        size: const Size(360, 720),
        bottom: 48,
        builder: (app) => AnimeDetailScreen(
          controller: app,
          infoUrl: _detailUrl,
          initialItem: _sampleCard,
        ),
      );

      expect(find.byType(NouveauCrestEmptyState), findsOneWidget);
      expect(find.byType(NouveauTheaterRoutePill), findsNothing);
      expect(find.text('番剧详情加载失败'), findsOneWidget);
      final retry = find.widgetWithText(NouveauVineButton, '重试');
      final share = find.widgetWithText(NouveauButton, '分享');
      _expectBalanced(
        tester,
        top: tester.getBottomLeft(find.byType(NouveauDetailHeroHeader)).dy,
        bottom: 720 - 48,
        last: share,
      );
      expect(
        tester
            .state<ScrollableState>(_verticalScroll())
            .position
            .maxScrollExtent,
        0,
      );
      expect(tester.takeException(), isNull);

      env.source.fail = false;
      await tester.tap(retry.hitTestable());
      await tester.pumpAndSettle();
      expect(env.source.attempts, 2);
      expect(find.byType(NouveauCrestEmptyState), findsNothing);
      expect(find.text(_sampleDetail.synopsis), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'AnimeDetailScreen landscape keeps retry reachable and supports pull-to-refresh',
    (tester) async {
      final env = await _mount(
        tester,
        size: const Size(720, 360),
        chinese: false,
        builder: (app) =>
            AnimeDetailScreen(controller: app, infoUrl: _detailUrl),
      );

      final retry = find.widgetWithText(NouveauVineButton, 'Retry');
      await _scrollToBottom(tester);
      expect(tester.getBottomLeft(retry).dy, lessThanOrEqualTo(360));
      expect(retry.hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Return to the top so pull-to-refresh can engage.
      final position = tester
          .state<ScrollableState>(_verticalScroll())
          .position;
      position.jumpTo(0);
      await tester.pumpAndSettle();
      env.source.fail = false;
      await tester.dragFrom(const Offset(360, 120), const Offset(0, 320));
      await tester.pumpAndSettle();
      expect(env.source.attempts, 2);
      expect(find.byType(NouveauCrestEmptyState), findsNothing);
      await tester.ensureVisible(
        find.text(_sampleDetail.synopsis, skipOffstage: false),
      );
      await tester.pumpAndSettle();
      expect(find.text(_sampleDetail.synopsis), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'AnimeDetailScreen allows scrolling to retry and share at 320x480 with 2x text',
    (tester) async {
      await _mount(
        tester,
        size: const Size(320, 480),
        scale: 2,
        bottom: 24,
        chinese: false,
        builder: (app) => AnimeDetailScreen(
          controller: app,
          infoUrl: _detailUrl,
          initialItem: _sampleCard,
        ),
      );

      final position = tester
          .state<ScrollableState>(_verticalScroll())
          .position;
      expect(position.maxScrollExtent, greaterThan(0));
      final retry = find.widgetWithText(NouveauVineButton, 'Retry');
      final share = find.widgetWithText(NouveauButton, 'Share');
      await tester.ensureVisible(retry);
      await tester.pumpAndSettle();
      expect(retry.hitTestable(), findsOneWidget);
      await _scrollToBottom(tester);
      expect(tester.getBottomLeft(share).dy, lessThanOrEqualTo(480 - 24));
      expect(share.hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'BangumiDetailScreen centers initial failure at 360x720 portrait and retries',
    (tester) async {
      final env = await _mount(
        tester,
        size: const Size(360, 720),
        bottom: 48,
        builder: (app) => BangumiDetailScreen(controller: app, id: 901),
      );

      expect(find.byType(NouveauCrestEmptyState), findsOneWidget);
      expect(find.byType(BgmMessage), findsNothing);
      expect(find.text('条目加载失败'), findsOneWidget);
      final retry = find.widgetWithText(NouveauVineButton, '重试');
      final openWeb = find.widgetWithText(NouveauButton, '在 Bangumi 打开');
      _expectBalanced(
        tester,
        top: tester.getBottomLeft(find.byType(NouveauDetailHeroHeader)).dy,
        bottom: 720 - 48,
        last: openWeb,
      );
      expect(
        tester
            .state<ScrollableState>(_verticalScroll())
            .position
            .maxScrollExtent,
        0,
      );
      expect(tester.takeException(), isNull);

      env.bgm.fail = false;
      await tester.tap(retry.hitTestable());
      await tester.pumpAndSettle();
      expect(env.bgm.attempts, 2);
      expect(find.byType(NouveauCrestEmptyState), findsNothing);
      expect(find.text('灯火港湾'), findsWidgets);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'BangumiDetailScreen landscape reaches retry and open button, and refreshes on drag',
    (tester) async {
      final env = await _mount(
        tester,
        size: const Size(720, 360),
        chinese: false,
        builder: (app) => BangumiDetailScreen(controller: app, id: 901),
      );

      final retry = find.widgetWithText(NouveauVineButton, 'Retry');
      final openWeb = find.widgetWithText(NouveauButton, 'Open on Bangumi');
      await _scrollToBottom(tester);
      expect(tester.getBottomLeft(openWeb).dy, lessThanOrEqualTo(360));
      expect(retry.hitTestable(), findsOneWidget);
      expect(openWeb.hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);

      final position = tester
          .state<ScrollableState>(_verticalScroll())
          .position;
      position.jumpTo(0);
      await tester.pumpAndSettle();
      env.bgm.fail = false;
      await tester.dragFrom(const Offset(360, 120), const Offset(0, 320));
      await tester.pumpAndSettle();
      expect(env.bgm.attempts, 2);
      expect(find.byType(NouveauCrestEmptyState), findsNothing);
      expect(find.text('灯火港湾'), findsWidgets);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'BangumiDetailScreen scrolls to retry and open button at 320x480 with 2x text',
    (tester) async {
      await _mount(
        tester,
        size: const Size(320, 480),
        scale: 2,
        bottom: 24,
        builder: (app) => BangumiDetailScreen(controller: app, id: 901),
      );

      final position = tester
          .state<ScrollableState>(_verticalScroll())
          .position;
      expect(position.maxScrollExtent, greaterThan(0));
      final retry = find.widgetWithText(NouveauVineButton, '重试');
      final openWeb = find.widgetWithText(NouveauButton, '在 Bangumi 打开');
      await tester.ensureVisible(retry);
      await tester.pumpAndSettle();
      expect(retry.hitTestable(), findsOneWidget);
      await _scrollToBottom(tester);
      expect(tester.getBottomLeft(openWeb).dy, lessThanOrEqualTo(480 - 24));
      expect(openWeb.hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'BangumiDetailScreen keeps inline notice when cached subject is present',
    (tester) async {
      final env = await _mount(
        tester,
        size: const Size(360, 720),
        bottom: 48,
        builder: (app) => BangumiDetailScreen(
          controller: app,
          id: 901,
          initial: _sampleSubject,
        ),
      );

      final warning = find.widgetWithText(BgmMessage, '部分资料未能更新，已保留可用内容');
      expect(find.byType(NouveauCrestEmptyState), findsNothing);
      expect(warning, findsOneWidget);
      expect(find.text('灯火港湾'), findsWidgets);
      expect(find.text(_sampleSubject.summary), findsOneWidget);
      expect(tester.takeException(), isNull);

      env.bgm.fail = false;
      await tester.tap(warning.hitTestable());
      await tester.pumpAndSettle();
      expect(env.bgm.attempts, 2);
      expect(warning, findsNothing);
      expect(find.text('灯火港湾'), findsWidgets);
      expect(tester.takeException(), isNull);
    },
  );
}
