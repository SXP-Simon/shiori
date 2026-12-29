import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/data/bangumi_catalog.dart';
import 'package:shiori/data/reading/cross_tracker_links.dart';
import 'package:shiori/data/title_index.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/state/bangumi_session.dart';
import 'package:shiori/ui/bangumi/detail.dart';
import 'package:shiori/ui/screens/anilist_media_detail_screen.dart';
import 'package:shiori/ui/widgets/cross_tracker_align_sheet.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'support/anilist_fixture.dart';
import 'support/credential_fixture.dart';
import 'support/shiori_fonts.dart';

class _MemoryCache extends PublicCatalogCache {
  @override
  Future<void> write(int id, Map<String, dynamic> data) async {}
}

class _FakeBangumiClient extends BangumiClient {
  final subjects = <int, BangumiSubject>{};
  List<BangumiSubject> searchResults = const [];
  List<BangumiEpisode> eps = const [];

  @override
  Future<BangumiSubject> subject(int id) async =>
      subjects[id] ?? (throw BangumiError('未找到', 'Not found', status: 404));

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
  }) async => BangumiPage(items: searchResults, total: searchResults.length);

  @override
  Future<List<BangumiEpisode>> episodes(int subjectId, {int? type}) async =>
      eps;

  @override
  Future<List<BangumiPerson>> characters(int subjectId) async => const [];

  @override
  Future<List<BangumiPerson>> persons(int subjectId) async => const [];

  @override
  Future<List<BangumiSubject>> recommendations(BangumiSubject subject) async =>
      const [];

  @override
  Future<List<BangumiSubject>> relations(int id) async => const [];
}

Widget _app({required Widget home, Brightness brightness = Brightness.light}) =>
    MaterialApp(
      locale: AppLanguage.zh.locale,
      supportedLocales: AppLanguage.supportedLocales,
      localizationsDelegates: AppLanguage.localizationsDelegates,
      theme: buildNouveauTheme(BotanicalPalette.coralRose, brightness),
      home: home,
    );

const _bookBgm = BangumiSubject(
  id: 301,
  type: 1,
  name: 'Starlight Corridor',
  nameCn: '星夜回廊',
  date: '2020-05-01',
  platform: '漫画',
  volumes: 12,
  eps: 96,
);

const _animeBgm = BangumiSubject(
  id: 501,
  type: 2,
  name: 'Wind Book Journey',
  nameCn: '风之书旅',
  date: '2025-04-01',
  platform: 'TV',
  eps: 12,
);

const _bookAlJson = <String, dynamic>{
  'id': 801,
  'type': 'MANGA',
  'format': 'MANGA',
  'isAdult': false,
  'chapters': 96,
  'volumes': 12,
  'seasonYear': 2020,
  'title': {
    'english': 'Starlight Corridor',
    'romaji': 'Hoshiyo Kairo',
    'native': '星夜回廊',
  },
};

const _animeAlJson = <String, dynamic>{
  'id': 901,
  'type': 'ANIME',
  'format': 'TV',
  'isAdult': false,
  'episodes': 12,
  'seasonYear': 2025,
  'title': {
    'english': 'Wind Book Journey',
    'romaji': 'Kaze no Shoryo',
    'native': '風之書旅',
  },
};

void main() {
  setUpAll(loadShioriFonts);
  setUp(() {
    mockCredentials();
    SharedPreferences.setMockInitialValues({});
  });

  group('CrossTrackerBookLinks', () {
    test(
      'parses valid book IDs and rejects anime URLs or malformed inputs',
      () {
        expect(parseCrossTrackerBookId('301', isBangumi: true), 301);
        expect(parseCrossTrackerBookId('３０１', isBangumi: true), 301);
        expect(
          parseCrossTrackerBookId(
            'https://bgm.tv/subject/301',
            isBangumi: true,
          ),
          301,
        );
        expect(
          parseCrossTrackerBookId(
            'https://chii.in/subject/456',
            isBangumi: true,
          ),
          456,
        );
        expect(
          parseCrossTrackerBookId(
            'https://anilist.co/manga/801',
            isBangumi: false,
          ),
          801,
        );

        // Anime URLs MUST be rejected for book pairing.
        expect(
          parseCrossTrackerBookId(
            'https://anilist.co/anime/901',
            isBangumi: false,
          ),
          isNull,
        );
        for (final bad in const ['', '0', '12.5', '1,234', '12\n34', 'abc']) {
          expect(parseCrossTrackerBookId(bad, isBangumi: true), isNull);
          expect(parseCrossTrackerBookId(bad, isBangumi: false), isNull);
        }
      },
    );

    test(
      'maintains strict 1:1 mappings and bounds store to 256 pairs',
      () async {
        final store = CrossTrackerBookLinks();
        await store.pair(bangumiBookId: 1, aniListMangaId: 100);
        // Re-pairing book 1 to manga 200 clears the old (1, 100) pair.
        await store.pair(bangumiBookId: 1, aniListMangaId: 200);
        expect(await store.findByAniList(100), isNull);
        expect((await store.findByBangumi(1))?.aniListMangaId, 200);

        for (var i = 10; i < 275; i++) {
          await store.pair(bangumiBookId: i, aniListMangaId: 1000 + i);
        }
        final all = await store.all();
        expect(all.length, CrossTrackerBookLinks.maxPairs);
        expect(await store.findByBangumi(1), isNull);
        expect(await store.findByBangumi(274), isNotNull);

        await store.unpairByBangumi(274);
        expect(await store.findByBangumi(274), isNull);

        final prefs = await SharedPreferences.getInstance();
        final decoded =
            jsonDecode(prefs.getString(CrossTrackerBookLinks.prefsKey)!)
                as List;
        expect(decoded.length, CrossTrackerBookLinks.maxPairs - 1);
      },
    );
  });

  group('CrossTrackerAlignSheet & Detail Integrations', () {
    testWidgets(
      'auto-links anime via TitleIndex without writing to CrossTrackerBookLinks',
      (t) async {
        final links = CrossTrackerBookLinks();
        final bgmClient = _FakeBangumiClient()..subjects[501] = _animeBgm;
        final alFixture = AniListFixture()
          ..respond = (q, v) {
            if (q.contains('Media(')) return {'Media': _animeAlJson};
            return {};
          };
        final index = TitleIndex(
          load: () async =>
              '501\t901\t\t20250401\tTV\t\t\t\t风之书旅\tWind Book Journey\tWind Book Journey\t',
        );
        final app = AppController(
          bangumi: BangumiSession(client: bgmClient),
          anilist: alFixture.client,
          catalogCache: _MemoryCache(),
          titleIndex: index,
        );
        addTearDown(app.dispose);

        await t.pumpWidget(
          _app(
            home: BangumiDetailScreen(
              controller: app,
              id: 501,
              initial: _animeBgm,
              bookLinks: links,
            ),
          ),
        );
        await t.pumpAndSettle();

        await t.tap(find.byKey(const ValueKey('bgm-align-trackers')));
        await t.pumpAndSettle();
        expect(find.text('Bangumi'), findsWidgets);
        expect(find.text('AniList'), findsWidgets);
        expect(find.byKey(const ValueKey('align-unpair')), findsNothing);
        expect(await links.all(), isEmpty);
      },
    );

    testWidgets(
      'supports manual book pairing, unpairing, and Bangumi jump on AniList manga detail',
      (t) async {
        final links = CrossTrackerBookLinks();
        final bgmClient = _FakeBangumiClient()
          ..subjects[301] = _bookBgm
          ..searchResults = const [_bookBgm];
        final alFixture = AniListFixture()
          ..respond = (q, v) {
            if (q.contains('Media(')) return {'Media': _bookAlJson};
            return {};
          };
        final app = AppController(
          bangumi: BangumiSession(client: bgmClient),
          anilist: alFixture.client,
          catalogCache: _MemoryCache(),
        );
        addTearDown(app.dispose);

        await t.pumpWidget(
          _app(
            home: AniListMediaDetailScreen(
              controller: app,
              mediaId: 801,
              initialKind: AniListKind.manga,
              bookLinks: links,
            ),
          ),
        );
        await t.pumpAndSettle();

        // Bangumi pill is now enabled on non-adult manga.
        expect(find.byKey(const ValueKey('al-open-bangumi')), findsOneWidget);
        await t.tap(find.byKey(const ValueKey('al-align-trackers')));
        await t.pumpAndSettle();

        // Search and bind book pair.
        await t.tap(find.byKey(const ValueKey('align-pair-search')));
        await t.pumpAndSettle();
        await t.tap(find.byKey(const ValueKey('align-pick-bgm-301')));
        await t.pumpAndSettle();

        expect((await links.findByAniList(801))?.bangumiBookId, 301);
        expect(find.byKey(const ValueKey('align-unpair')), findsOneWidget);

        // Unpair removes the stored link cleanly.
        await t.tap(find.byKey(const ValueKey('align-unpair')));
        await t.pumpAndSettle();
        expect(await links.findByAniList(801), isNull);
        expect(find.byKey(const ValueKey('align-pair-search')), findsOneWidget);
      },
    );

    testWidgets(
      'syncs Bangumi -> AniList losslessly with fullwidth input, preserves notes/privacy/volumes, rejects invalid numbers, and fits 320px @ 2.0x',
      (t) async {
        final links = CrossTrackerBookLinks();
        await links.pair(bangumiBookId: 301, aniListMangaId: 801);
        final savedCalls = <Map<String, dynamic>>[];
        final existingAlEntry = <String, dynamic>{
          'id': 55,
          'mediaId': 801,
          'status': 'CURRENT',
          'progress': 10,
          'progressVolumes': 4,
          'score': 8.5,
          'viewerScore': 8.5,
          'private': true,
          'notes': 'keep my private note',
          'updatedAt': 100,
        };
        final alFixture = AniListFixture()
          ..respond = (q, v) {
            if (q.contains('Viewer')) {
              return {
                'Viewer': {
                  'id': 41,
                  'name': 'Reader',
                  'mediaListOptions': {'scoreFormat': 'POINT_10_DECIMAL'},
                },
                if (v.containsKey('media'))
                  'Media': {..._bookAlJson, 'mediaListEntry': existingAlEntry},
                if (v.containsKey('entry'))
                  'MediaList': {...existingAlEntry, 'userId': 41},
              };
            }
            if (q.contains('Media(')) {
              return {
                'Media': {..._bookAlJson, 'mediaListEntry': existingAlEntry},
              };
            }
            if (q.contains('SaveMediaListEntry')) {
              savedCalls.add(Map<String, dynamic>.from(v));
              return {
                'SaveMediaListEntry': {
                  ...existingAlEntry,
                  ...v,
                  'id': 55,
                  'mediaId': 801,
                  'updatedAt': 120,
                },
              };
            }
            return {};
          };
        final bgmSession = BangumiSession(
          client: _FakeBangumiClient()..subjects[301] = _bookBgm,
        );
        final app = AppController(
          bangumi: bgmSession,
          anilist: alFixture.client,
          catalogCache: _MemoryCache(),
        );
        addTearDown(app.dispose);
        await t.runAsync(() async {
          await app.bootstrap(fetchRemote: false);
          await bgmSession.save(
            const BangumiEntry(
              subject: _bookBgm,
              status: BangumiStatus.watching,
              progress: 24,
              volStatus: 0,
              isPrivate: true,
            ),
          );
          await app.connectAniListWithToken('fake_token_123456');
        });

        t.view.physicalSize = const Size(320, 740);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);

        await t.pumpWidget(
          MediaQuery(
            data: const MediaQueryData(
              size: Size(320, 740),
              textScaler: TextScaler.linear(2.0),
            ),
            child: _app(
              home: Builder(
                builder: (context) => NouveauPage(
                  body: Center(
                    child: NouveauButton(
                      key: const ValueKey('open-align'),
                      label: const Text('Open'),
                      onPressed: () => showCrossTrackerAlignSheet(
                        context,
                        app,
                        bangumiSubject: _bookBgm,
                        aniListMedia: AniListMediaInfo.fromGraphQl({
                          ..._bookAlJson,
                          'mediaListEntry': existingAlEntry,
                        }),
                        bookLinks: links,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
        await t.tap(find.byKey(const ValueKey('open-align')));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);

        // Volumes defaulted to target's existing 4 because Bangumi lacks it.
        final volField = find.byKey(const ValueKey('align-target-volumes'));
        expect(t.widget<TextField>(volField).controller?.text, '4');

        // Enter invalid decimal -> preserves text and blocks save.
        final progField = find.byKey(const ValueKey('align-target-progress'));
        await t.enterText(progField, '24.5');
        await t.pumpAndSettle();
        final applyBtn = find.byKey(const ValueKey('align-apply'));
        await t.ensureVisible(applyBtn);
        await t.pumpAndSettle();
        await t.tap(applyBtn);
        await t.pumpAndSettle();
        expect(savedCalls, isEmpty);
        expect(t.widget<TextField>(progField).controller?.text, '24.5');
        expect(find.textContaining('非负整数'), findsWidgets);

        // Enter fullwidth digits ２８ -> accepted losslessly!
        await t.enterText(progField, '２８');
        await t.pumpAndSettle();
        await t.ensureVisible(applyBtn);
        await t.pumpAndSettle();
        await t.tap(applyBtn);
        await t.pumpAndSettle();

        expect(savedCalls.length, 1);
        expect(savedCalls.single['progress'], 28);
        // Existing volumes (4), notes, score were NOT overwritten/cleared.
        expect(savedCalls.single.containsKey('progressVolumes'), isFalse);
        expect(savedCalls.single.containsKey('notes'), isFalse);
        expect(savedCalls.single['private'], isTrue);
      },
    );

    testWidgets(
      'syncs AniList -> Bangumi while preserving comment, tags, rate, privacy, and missing volumes',
      (t) async {
        final links = CrossTrackerBookLinks();
        await links.pair(bangumiBookId: 301, aniListMangaId: 801);
        final bgmSession = BangumiSession(
          client: _FakeBangumiClient()..subjects[301] = _bookBgm,
        );
        await bgmSession.save(
          const BangumiEntry(
            subject: _bookBgm,
            status: BangumiStatus.watching,
            progress: 12,
            volStatus: 3,
            rate: 9,
            comment: 'keep my bgm comment',
            tags: ['奇幻'],
            isPrivate: true,
          ),
        );
        final alMedia = AniListMediaInfo.fromGraphQl({
          ..._bookAlJson,
          'mediaListEntry': {
            'id': 55,
            'mediaId': 801,
            'status': 'CURRENT',
            'progress': 35,
            'progressVolumes': 0,
            'private': false,
          },
        });
        final app = AppController(
          bangumi: bgmSession,
          anilist: AniListFixture().client,
          catalogCache: _MemoryCache(),
        );
        addTearDown(app.dispose);
        app.aniListSession.recordEntry(801, alMedia.mediaListEntry!, 0);

        await t.pumpWidget(
          _app(
            home: Builder(
              builder: (context) => NouveauPage(
                body: Center(
                  child: NouveauButton(
                    key: const ValueKey('open-align-rev'),
                    label: const Text('Open'),
                    onPressed: () => showCrossTrackerAlignSheet(
                      context,
                      app,
                      bangumiSubject: _bookBgm,
                      aniListMedia: alMedia,
                      bookLinks: links,
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
        await t.tap(find.byKey(const ValueKey('open-align-rev')));
        await t.pumpAndSettle();

        await t.tap(find.byKey(const ValueKey('align-dir-al-to-bgm')));
        await t.pumpAndSettle();
        final volField = find.byKey(const ValueKey('align-target-volumes'));
        expect(t.widget<TextField>(volField).controller?.text, '3');

        final applyBtn = find.byKey(const ValueKey('align-apply'));
        await t.ensureVisible(applyBtn);
        await t.pumpAndSettle();
        await t.tap(applyBtn);
        await t.pumpAndSettle();

        final updated = bgmSession.entry(301)!;
        expect(updated.progress, 35);
        expect(updated.volStatus, 3);
        expect(updated.comment, 'keep my bgm comment');
        expect(updated.tags, ['奇幻']);
        expect(updated.rate, 9);
        expect(updated.isPrivate, isTrue);
      },
    );

    testWidgets(
      'locks editor and ignores stale write if account switches mid-flight',
      (t) async {
        final links = CrossTrackerBookLinks();
        await links.pair(bangumiBookId: 301, aniListMangaId: 801);
        final saveCompleter = Completer<Map<String, dynamic>>();
        final existingAlEntry = <String, dynamic>{
          'id': 55,
          'mediaId': 801,
          'status': 'CURRENT',
          'progress': 10,
          'progressVolumes': 2,
          'private': true,
          'updatedAt': 100,
        };
        final alFixture = AniListFixture()
          ..respond = (q, v) {
            if (q.contains('Viewer')) {
              return {
                'Viewer': {
                  'id': 41,
                  'name': 'Reader',
                  'mediaListOptions': {'scoreFormat': 'POINT_10_DECIMAL'},
                },
                if (v.containsKey('media'))
                  'Media': {..._bookAlJson, 'mediaListEntry': existingAlEntry},
                if (v.containsKey('entry'))
                  'MediaList': {...existingAlEntry, 'userId': 41},
              };
            }
            if (q.contains('SaveMediaListEntry')) return saveCompleter.future;
            return {};
          };
        final bgmSession = BangumiSession(
          client: _FakeBangumiClient()..subjects[301] = _bookBgm,
        );
        final app = AppController(
          bangumi: bgmSession,
          anilist: alFixture.client,
          catalogCache: _MemoryCache(),
        );
        addTearDown(app.dispose);
        await t.runAsync(() async {
          await app.bootstrap(fetchRemote: false);
          await bgmSession.save(
            const BangumiEntry(
              subject: _bookBgm,
              status: BangumiStatus.watching,
              progress: 20,
              volStatus: 3,
              isPrivate: true,
            ),
          );
          await app.connectAniListWithToken('fake_token_123456');
        });

        await t.pumpWidget(
          _app(
            home: Builder(
              builder: (context) => NouveauPage(
                body: Center(
                  child: NouveauButton(
                    key: const ValueKey('open-align-guard'),
                    label: const Text('Open'),
                    onPressed: () => showCrossTrackerAlignSheet(
                      context,
                      app,
                      bangumiSubject: _bookBgm,
                      aniListMedia: AniListMediaInfo.fromGraphQl({
                        ..._bookAlJson,
                        'mediaListEntry': existingAlEntry,
                      }),
                      bookLinks: links,
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
        await t.tap(find.byKey(const ValueKey('open-align-guard')));
        await t.pumpAndSettle();

        final applyBtn = find.byKey(const ValueKey('align-apply'));
        await t.ensureVisible(applyBtn);
        await t.pumpAndSettle();
        await t.tap(applyBtn);
        await t.pump();

        // Simulate account switch while SaveMediaListEntry is in flight.
        app.aniListSession.reset();
        await t.pump();
        expect(find.text('账号已变更，请重新打开'), findsOneWidget);

        saveCompleter.complete({
          'SaveMediaListEntry': {
            ...existingAlEntry,
            'progress': 20,
            'progressVolumes': 3,
            'updatedAt': 130,
          },
        });
        await t.pumpAndSettle();
        expect(find.text('已按 Bangumi 更新 AniList'), findsNothing);
      },
    );
  });
}
