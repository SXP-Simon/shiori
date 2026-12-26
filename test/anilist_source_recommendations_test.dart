import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/data/anilist/anilist_match.dart';
import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/anilist/catalog.dart';
import 'package:shiori/ui/anilist/source_recommendations.dart';
import 'package:shiori/ui/screens/anilist_media_detail_screen.dart';
import 'package:shiori/ui/screens/anime_detail_screen.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'support/anilist_fixture.dart';
import 'support/credential_fixture.dart';

const _detail = AnimeDetail(
  slug: 'ghost',
  infoUrl: 'https://example.org/ghost',
  enTitle: 'Ghost Meets Gal!',
  jpTitle: '',
  posterUrl: '',
  anilistId: 214703,
  episodesCount: '13 so far',
  status: 'Airing',
  season: 'Fall 2026',
  duration: '2 min each',
  malId: 64718,
  episodes: [EpisodeItem(number: 1, title: 'First', watchUrl: 'ep-1')],
);
const _local = AnimeCardItem(
  slug: 'source',
  infoUrl: 'https://example.org/source',
  posterUrl: '',
  enTitle: 'Source result',
  jpTitle: '',
);
const _ghost = <String, dynamic>{
  'id': 214703,
  'idMal': 64718,
  'status': 'FINISHED',
  'episodes': 14,
  'type': 'ANIME',
  'format': 'TV_SHORT',
  'title': {'english': 'Ghost Meets Gal!'},
  'genres': ['Comedy', 'Fantasy'],
  'tags': [
    {'name': 'Hidden', 'rank': 95, 'isMediaSpoiler': true},
    {'name': 'Adult', 'rank': 90, 'isAdult': true},
    {'name': 'Gyaru', 'rank': 60},
    {'name': 'Ghost', 'rank': 60},
  ],
  'recommendations': {'nodes': []},
};
AniListJson _work(int id, String title) => {
  'id': id,
  'type': 'ANIME',
  'format': 'TV_SHORT',
  'title': {'english': title},
  'genres': ['Comedy'],
};
final _catalog = <String, dynamic>{
  'themes': {
    'media': [
      _ghost,
      {
        ..._work(3, 'Strong match'),
        'tags': [
          {'name': 'Ghost', 'rank': 85},
        ],
      },
      {..._work(4, 'Hidden match'), 'isAdult': true},
      {..._work(5, 'Comic'), 'type': 'MANGA'},
      {
        ..._work(10, 'Unrelated genre'),
        'genres': ['Comedy', 'Ecchi'],
      },
      {
        ..._work(6, 'Spoiler only'),
        'genres': [],
        'tags': [
          {'name': 'Ghost', 'isGeneralSpoiler': true},
        ],
      },
      null,
    ],
  },
  'genres': {
    'media': [_work(2, 'Another short'), _work(3, 'Duplicate')],
  },
};
final _voted = {
  ..._ghost,
  'recommendations': {
    'nodes': [
      {'rating': 20, 'mediaRecommendation': _work(7, 'Community choice')},
      {'rating': 17, 'mediaRecommendation': _work(8, 'Second choice')},
    ],
  },
};

Widget _app(Widget child) => MaterialApp(
  locale: AppLanguage.zh.locale,
  supportedLocales: AppLanguage.supportedLocales,
  localizationsDelegates: AppLanguage.localizationsDelegates,
  theme: buildNouveauTheme(BotanicalPalette.azure, Brightness.dark),
  home: child,
);

Future<void> _bottom(WidgetTester tester) async {
  await tester.pumpAndSettle();
  final scroll = tester.state<ScrollableState>(
    find
        .byWidgetPredicate(
          (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
        )
        .first,
  );
  for (var n = 0; n < 2; n++) {
    scroll.position.jumpTo(scroll.position.maxScrollExtent);
    await tester.pumpAndSettle();
  }
}

void main() {
  test(
    'Empty votes use public non-spoiler metadata and never become sync targets',
    () async {
      final f = AniListFixture();
      f.respond = (query, _) =>
          query.contains('SimilarAnime') ? _catalog : {'Media': _ghost};
      final match = AniListPlaybackMatch();
      await match.update(f.client, aniListSourceQuery(detail: _detail));
      expect(match.id, 214703);
      expect(f.query, contains('recommendations(sort:RATING_DESC'));
      final results = await f.client.fetchSimilarAnime(match.media!);
      expect(f.variables['id'], 214703);
      expect(f.variables['tags'], ['Gyaru', 'Ghost']);
      expect(f.variables['genres'], ['Comedy', 'Fantasy']);
      expect(f.variables['format'], 'TV_SHORT');
      expect(f.calls.last.headers.containsKey('Authorization'), isFalse);
      expect(results.map((e) => e.title), ['Strong match', 'Another short']);
      expect(match.recommendations, isEmpty);
      expect(match.id, 214703);
    },
  );

  test(
    'No public filters means no unrelated or unbounded catalogue query',
    () async {
      final f = AniListFixture();
      for (final item in const [
        AniListMediaInfo(id: 1, siteUrl: ''),
        AniListMediaInfo(
          id: 2,
          siteUrl: '',
          kind: AniListKind.manga,
          genres: ['Drama'],
        ),
      ]) {
        expect(await f.client.fetchSimilarAnime(item), isEmpty);
      }
      expect(f.calls, isEmpty);
    },
  );

  testWidgets(
    'Verified expiry reloads source recommendations publicly and stops private writes',
    (tester) async {
      mockCredentials();
      SharedPreferences.setMockInitialValues({'shiori_app_language_v1': 'zh'});
      final f = AniListFixture();
      final app = AppController(anilist: f.client);
      addTearDown(app.dispose);
      f.respond = (_, _) => {
        'Viewer': {'id': 9, 'name': 'Account'},
      };
      await tester.runAsync(() async {
        await app.bootstrap(fetchRemote: false);
        await app.connectAniListWithToken('outdated');
      });
      f.respond = (query, _) {
        f.status = f.calls.last.headers.containsKey('Authorization')
            ? 401
            : 200;
        return {'Media': _voted};
      };
      await tester.pumpWidget(
        _app(
          AnimeDetailScreen(
            controller: app,
            infoUrl: _detail.infoUrl,
            initialDetail: _detail,
          ),
        ),
      );
      await _bottom(tester);
      expect(find.text('Community choice'), findsOneWidget);
      expect(find.text('角色与声优暂未加载'), findsNothing);
      expect(app.isAniListAuthenticated, isFalse);
      expect(app.aniListAuthorizationExpired, isTrue);
      expect(app.anilistUser?.id, 9);
      expect(app.store.loadAniListToken(), isEmpty);
      expect(f.calls, hasLength(4));
      expect(f.query, isNot(contains('mediaListEntry')));
      expect(
        await app.syncAniListProgress(mediaId: 214703, episodeNumber: 1),
        isNull,
      );
      expect(f.calls, hasLength(4));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Source detail keeps a shelf below episodes when both vote and source lists are empty',
    (tester) async {
      final f = AniListFixture();
      f.respond = (query, vars) => query.contains('SimilarAnime')
          ? _catalog
          : {'Media': vars['id'] == 3 ? _work(3, 'Strong match') : _ghost};
      final app = AppController(anilist: f.client);
      addTearDown(app.dispose);
      await tester.pumpWidget(
        _app(
          AnimeDetailScreen(
            controller: app,
            infoUrl: _detail.infoUrl,
            initialDetail: _detail,
          ),
        ),
      );
      await _bottom(tester);
      expect(find.text('相似推荐'), findsOneWidget);
      expect(find.text('更新至 13 集'), findsOneWidget);
      expect(find.text('已完结 · 共 14 集'), findsOneWidget);
      expect(find.text('2 分钟'), findsOneWidget);
      expect(find.text('2026 秋季'), findsOneWidget);
      expect(find.text('AniList · 同题材'), findsOneWidget);
      expect(find.text('Strong match'), findsOneWidget);
      expect(f.calls, hasLength(2));
      await tester.tap(find.text('Strong match'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<AniListMediaDetailScreen>(
              find.byType(AniListMediaDetailScreen),
            )
            .mediaId,
        3,
      );
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Strong match'), findsOneWidget);
      expect(
        f.calls.where(
          (r) => r.data['query'].toString().contains('SimilarAnime'),
        ),
        hasLength(1),
      );
    },
  );

  for (final size in [const Size(320, 720), const Size(1150, 690)]) {
    testWidgets(
      'Player $size keeps voted order, pauses before navigation and opens all votes',
      (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final f = AniListFixture();
        f.respond = (_, vars) => {
          'Media': vars['id'] == 7 ? _work(7, 'Community choice') : _voted,
        };
        final app = AppController(anilist: f.client);
        addTearDown(app.dispose);
        final match = AniListPlaybackMatch();
        await tester.runAsync(
          () => match.update(f.client, aniListSourceQuery(detail: _detail)),
        );
        int pauses = 0;
        final shelf = SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: AniListSourceRecommendations(
            controller: app,
            media: match.media,
            fallback: const [_local],
            compact: true,
            beforeOpen: () => pauses++,
            onOpenSource: (_) => fail('Unexpected source navigation'),
          ),
        );
        await tester.pumpWidget(
          _app(
            NouveauTheaterWorkbench(
              stage: const SizedBox.shrink(),
              consoleSidebar: shelf,
              portraitConsole: shelf,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('AniList'), findsOneWidget);
        expect(find.text('Source result'), findsNothing);
        expect(
          tester.getTopLeft(find.text('Community choice')).dx,
          lessThan(tester.getTopLeft(find.text('Second choice')).dx),
        );
        expect(f.calls, hasLength(1));
        await tester.tap(find.text('Community choice'));
        await tester.pumpAndSettle();
        expect(pauses, 1);
        expect(
          tester
              .widget<AniListMediaDetailScreen>(
                find.byType(AniListMediaDetailScreen),
              )
              .mediaId,
          7,
        );
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        await tester.tap(find.text('全部'));
        await tester.pumpAndSettle();
        expect(pauses, 2);
        final page = tester.widget<AniListMediaSectionScreen>(
          find.byType(AniListMediaSectionScreen),
        );
        expect(page.tab, AniListMediaTab.recommendations);
        expect(page.media.id, 214703);
        expect(f.query, contains('recommendations(page:'));
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'Manual recommendation lookup stays local to the unverified title',
    (tester) async {
      final f = AniListFixture();
      f.respond = (query, _) => query.contains('media(type:')
          ? {
              'Page': {
                'media': [_work(214703, 'Selected show')],
              },
            }
          : {'Media': _voted};
      final app = AppController(anilist: f.client);
      addTearDown(app.dispose);
      final match = AniListPlaybackMatch();
      var pauses = 0;
      Widget page(String title, {bool loading = false}) => _app(
        Scaffold(
          body: SingleChildScrollView(
            child: AniListSourceRecommendations(
              controller: app,
              media: match.media,
              sourceTitle: title,
              fallback: const [],
              resolving: loading,
              beforeOpen: () => pauses++,
              onOpenSource: (_) {},
            ),
          ),
        ),
      );
      await tester.pumpWidget(page('Ghost', loading: true));
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      expect(find.text('查找作品'), findsNothing);
      await tester.pumpWidget(page('Ghost'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('查找作品'));
      await tester.pumpAndSettle();
      expect(pauses, 1);
      expect(find.text('选择动画查看推荐'), findsOneWidget);
      expect(find.text('漫画'), findsNothing);
      expect(f.variables['search'], 'Ghost');
      await tester.tap(find.text('Selected show'));
      await tester.pumpAndSettle();
      expect(find.text('Community choice'), findsOneWidget);
      expect(find.text('换一部'), findsOneWidget);
      expect(find.textContaining('不同步进度'), findsOneWidget);
      expect(match.id, isNull);
      expect(f.calls, hasLength(2));
      expect(f.calls.last.headers.containsKey('Authorization'), isFalse);
      await tester.tap(find.text('换一部'));
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Community choice'), findsOneWidget);
      await tester.pumpWidget(page('Another season'));
      await tester.pumpAndSettle();
      expect(find.text('Community choice'), findsNothing);
      expect(find.text('查找作品'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Failed fallback preserves source cards and can retry in place', (
    tester,
  ) async {
    final f = AniListFixture()..error = 'temporary failure';
    f.respond = (_, _) => _catalog;
    final app = AppController(anilist: f.client);
    addTearDown(app.dispose);
    AnimeCardItem? opened;
    await tester.pumpWidget(
      _app(
        Scaffold(
          body: AniListSourceRecommendations(
            controller: app,
            media: AniListMediaInfo.fromGraphQl(_ghost),
            fallback: const [_local],
            onOpenSource: (item) => opened = item,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('片源推荐'), findsOneWidget);
    await tester.tap(find.text('Source result'));
    expect(opened, _local);
    f.error = null;
    await tester.tap(find.text('重试 AniList'));
    await tester.pumpAndSettle();
    expect(find.text('Source result'), findsNothing);
    expect(find.text('Strong match'), findsOneWidget);
    expect(f.calls, hasLength(2));
  });

  testWidgets(
    'Submitting the first recommendation replaces catalogue matches only for the active account',
    (tester) async {
      final f = AniListFixture()..respond = (_, _) => _catalog;
      final app = AppController(anilist: f.client);
      addTearDown(app.dispose);
      final work = AniListMediaInfo.fromGraphQl(_ghost);
      final session = app.aniListSession;
      final epoch = session.epoch;
      const added = AniListRelatedItem(
        id: 74,
        title: 'My recommendation',
        userRating: 'RATE_UP',
      );
      await tester.pumpWidget(
        _app(
          Scaffold(
            body: AniListSourceRecommendations(
              controller: app,
              media: work,
              fallback: const [],
              onOpenSource: (_) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Strong match'), findsOneWidget);
      session.recordRecommendation(work.id, added, epoch, submitted: true);
      await tester.pumpAndSettle();
      expect(find.text('My recommendation'), findsOneWidget);
      expect(find.text('Strong match'), findsNothing);
      expect(find.text('全部'), findsOneWidget);
      expect(
        session.recommended(
          const AniListMediaInfo(
            id: 214703,
            siteUrl: '',
            recommendations: [added],
          ),
        ),
        [added],
      );
      session.recordRecommendation(
        work.id,
        const AniListRelatedItem(id: 74, title: 'My recommendation'),
        epoch,
      );
      await tester.pumpAndSettle();
      expect(find.text('Strong match'), findsOneWidget);
      session.recordRecommendation(work.id, added, epoch, submitted: true);
      session.reset();
      session.recordRecommendation(work.id, added, epoch, submitted: true);
      await tester.pumpAndSettle();
      expect(find.text('My recommendation'), findsNothing);
      expect(find.text('Strong match'), findsOneWidget);
      expect(f.calls, hasLength(1));
    },
  );

  testWidgets('A delayed lookup cannot replace a new title after a switch', (
    tester,
  ) async {
    final pending = Completer<AniListJson>();
    final f = AniListFixture()..respond = (_, _) => pending.future;
    final app = AppController(anilist: f.client);
    addTearDown(app.dispose);
    Widget shelf(AniListJson work) => _app(
      Scaffold(
        body: AniListSourceRecommendations(
          controller: app,
          media: AniListMediaInfo.fromGraphQl(work),
          fallback: const [],
          onOpenSource: (_) {},
        ),
      ),
    );
    await tester.pumpWidget(shelf(_ghost));
    await tester.pump();
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    await tester.pumpWidget(shelf({..._voted, 'id': 42}));
    pending.complete(_catalog);
    await tester.pumpAndSettle();
    expect(find.text('Community choice'), findsOneWidget);
    expect(find.text('Strong match'), findsNothing);
    expect(f.calls, hasLength(1));
  });
}
