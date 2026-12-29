import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/anilist/common.dart';
import 'package:shiori/ui/anilist/library.dart';
import 'package:shiori/ui/screens/anilist_media_detail_screen.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'support/anilist_fixture.dart';
import 'support/credential_fixture.dart';
import 'support/shiori_fonts.dart';

const _reader = {'id': 77, 'name': 'Archivist'};

AniListJson _mangaEntry(
  int id,
  String title, {
  String format = 'MANGA',
  String status = 'CURRENT',
  int progress = 0,
  int progressVolumes = 0,
  int? chapters,
  int? volumes,
  int updatedAt = 10,
  bool isPrivate = true,
}) => {
  'id': id + 1000,
  'mediaId': id,
  'status': status,
  'progress': progress,
  'progressVolumes': progressVolumes,
  'private': isPrivate,
  'updatedAt': updatedAt,
  'media': {
    'id': id,
    'type': 'MANGA',
    'format': format,
    'isAdult': false,
    'chapters': chapters,
    'volumes': volumes,
    'siteUrl': 'https://anilist.co/manga/$id',
    'title': {'english': title},
  },
};

AniListJson _collection(List<AniListJson> entries) => {
  'MediaListCollection': {
    'hasNextChunk': false,
    'lists': [
      {'entries': entries},
    ],
  },
};

Future<AppController> _boot(
  WidgetTester tester,
  AniListFixture api, {
  AppLanguage language = AppLanguage.zh,
  bool login = true,
  Size size = const Size(390, 844),
  double textScale = 1.0,
}) async {
  SharedPreferences.setMockInitialValues({
    'shiori_app_language_v1': language.name,
  });
  final controller = AppController(anilist: api.client);
  addTearDown(controller.dispose);
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(() {
    tester.view.reset();
    tester.platformDispatcher.clearTextScaleFactorTestValue();
  });
  await tester.runAsync(() async {
    await controller.bootstrap(fetchRemote: false);
    if (login) await controller.connectAniListWithToken('fixture');
  });
  return controller;
}

Widget _app(Widget home, {AppLanguage language = AppLanguage.zh}) =>
    MaterialApp(
      locale: language.locale,
      supportedLocales: AppLanguage.supportedLocales,
      localizationsDelegates: AppLanguage.localizationsDelegates,
      theme: buildNouveauTheme(BotanicalPalette.celadon, Brightness.light),
      home: home,
    );

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(loadShioriFonts);
  setUp(mockCredentials);

  test(
    'aniListReadingProgress formats volume-only, combined, and invalid zero totals',
    () {
      final novel = aniListReadingProgress(
        progress: 0,
        progressVolumes: 3,
        totalChapters: 0,
        totalVolumes: 12,
        isNovel: true,
        chinese: true,
      );
      expect(novel.text, '3 / 12 卷');
      expect(novel.ratio, closeTo(0.25, 0.001));
      expect(novel.showChapters, isFalse);
      expect(novel.showVolumes, isTrue);

      final novelEn = aniListReadingProgress(
        progress: 0,
        progressVolumes: 3,
        totalChapters: null,
        totalVolumes: 12,
        isNovel: true,
        chinese: false,
      );
      expect(novelEn.text, '3 / 12 vol');

      final bothUnknown = aniListReadingProgress(
        progress: 24,
        progressVolumes: 4,
        totalChapters: 0,
        totalVolumes: 0,
        chinese: true,
      );
      expect(bothUnknown.text, '24 话 · 4 卷');
      expect(bothUnknown.ratio, isNull);

      final volumeBarWhenChaptersZero = aniListReadingProgress(
        progress: 0,
        progressVolumes: 2,
        totalChapters: 18,
        totalVolumes: 6,
        chinese: true,
      );
      expect(volumeBarWhenChaptersZero.text, '0 / 18 话 · 2 / 6 卷');
      expect(volumeBarWhenChaptersZero.ratio, closeTo(1 / 3, 0.001));

      final chapterOnly = aniListReadingProgress(
        progress: 7,
        progressVolumes: 0,
        totalChapters: 20,
        totalVolumes: 0,
        chinese: false,
      );
      expect(chapterOnly.text, '7 / 20 ch');
      expect(chapterOnly.ratio, closeTo(0.35, 0.001));
    },
  );

  test(
    'aniListIncrementMode chooses direct unit or picker for manga and novels',
    () {
      expect(
        aniListIncrementMode(
          kind: AniListKind.manga,
          status: AniListMediaStatus.current,
          progress: 3,
          progressVolumes: 0,
          totalChapters: 24,
        ),
        AniListIncrementMode.chapter,
      );
      expect(
        aniListIncrementMode(
          kind: AniListKind.manga,
          status: AniListMediaStatus.current,
          progress: 0,
          progressVolumes: 3,
          totalVolumes: 12,
          format: 'NOVEL',
        ),
        AniListIncrementMode.volume,
      );
      expect(
        aniListIncrementMode(
          kind: AniListKind.manga,
          status: AniListMediaStatus.current,
          progress: 0,
          progressVolumes: 0,
          format: 'NOVEL',
        ),
        AniListIncrementMode.choose,
      );
      expect(
        aniListIncrementMode(
          kind: AniListKind.manga,
          status: AniListMediaStatus.current,
          progress: 14,
          progressVolumes: 2,
          totalChapters: 18,
          totalVolumes: 3,
        ),
        AniListIncrementMode.choose,
      );
      expect(
        aniListIncrementMode(
          kind: AniListKind.manga,
          status: AniListMediaStatus.current,
          progress: 18,
          progressVolumes: 2,
          totalChapters: 18,
          totalVolumes: 3,
        ),
        AniListIncrementMode.volume,
      );
      expect(
        aniListIncrementMode(
          kind: AniListKind.manga,
          status: AniListMediaStatus.current,
          progress: 14,
          progressVolumes: 3,
          totalChapters: 18,
          totalVolumes: 3,
        ),
        AniListIncrementMode.chapter,
      );
      expect(
        aniListIncrementMode(
          kind: AniListKind.manga,
          status: AniListMediaStatus.current,
          progress: 18,
          progressVolumes: 3,
          totalChapters: 18,
          totalVolumes: 3,
        ),
        AniListIncrementMode.none,
      );
    },
  );

  test(
    'fetchUserAnimeList parses format and fetchProgressTarget fetches volumes and rejects bad volume counts',
    () async {
      final api = AniListFixture();
      api.respond = (query, vars) {
        if (query.contains('MediaListCollection')) {
          return _collection([
            _mangaEntry(
              11,
              'Letters from the Mist',
              format: 'NOVEL',
              progressVolumes: 3,
              volumes: 12,
            ),
          ]);
        }
        return {
          'Media': {
            'id': 11,
            'type': 'MANGA',
            'format': 'NOVEL',
            'isAdult': false,
            'chapters': null,
            'volumes': 12,
            'mediaListEntry': {
              'id': 1011,
              'mediaId': 11,
              'status': 'CURRENT',
              'progress': 0,
              'progressVolumes': 'bad',
              'private': true,
            },
          },
        };
      };
      final items = await api.client.fetchUserAnimeList(
        userId: 77,
        token: 'fixture',
        kind: AniListKind.manga,
      );
      expect(api.query, contains('format'));
      expect(items.single.format, 'NOVEL');
      expect(items.single.progressVolumes, 3);
      expect(items.single.totalVolumes, 12);

      await expectLater(
        api.client.fetchProgressTarget(token: 'fixture', mediaId: 11),
        throwsStateError,
      );
      expect(api.query, contains('volumes'));
    },
  );

  test(
    'saveMediaListEntry rejects receipts that drop tracked progressVolumes',
    () async {
      final api = AniListFixture();
      final original = AniListMediaListEntry.fromGraphQl({
        'id': 1011,
        'mediaId': 11,
        'status': 'CURRENT',
        'progress': 12,
        'progressVolumes': 4,
        'private': true,
      });
      api.respond = (_, _) => {
        'SaveMediaListEntry': {
          'id': 1011,
          'mediaId': 11,
          'status': 'CURRENT',
          'progress': 13,
          'progressVolumes': null,
          'private': true,
          'updatedAt': 20,
        },
      };
      await expectLater(
        api.client.saveMediaListEntry(
          token: 'fixture',
          mediaId: 11,
          original: original,
          progress: 13,
        ),
        throwsStateError,
      );
    },
  );

  test(
    'saveAniListDraft rejects rewinding concurrently incremented progressVolumes',
    () async {
      SharedPreferences.setMockInitialValues({});
      final api = AniListFixture();
      api.respond = (query, _) =>
          query.contains('Viewer') ? {'Viewer': _reader} : {'Media': {}};
      final app = AppController(anilist: api.client);
      addTearDown(app.dispose);
      await app.bootstrap(fetchRemote: false);
      await app.connectAniListWithToken('fixture');
      final original = AniListMediaListEntry.fromGraphQl({
        'id': 1011,
        'mediaId': 11,
        'status': 'CURRENT',
        'progress': 10,
        'progressVolumes': 2,
        'private': true,
        'updatedAt': 10,
      });
      final media = AniListMediaInfo(
        id: 11,
        kind: AniListKind.manga,
        siteUrl: 'https://anilist.co/manga/11',
        details: const AniListMediaDetails(volumes: 12),
        mediaListEntry: original,
      );
      app.aniListSession.recordEntry(
        11,
        AniListMediaListEntry.fromGraphQl({
          'id': 1011,
          'mediaId': 11,
          'status': 'CURRENT',
          'progress': 10,
          'progressVolumes': 4,
          'private': true,
          'updatedAt': 15,
        }),
        app.aniListSession.epoch,
      );
      await expectLater(
        app.saveAniListDraft(
          media: media,
          original: original,
          draft: AniListMediaListEntry.fromGraphQl({
            'id': 1011,
            'mediaId': 11,
            'status': 'CURRENT',
            'progress': 10,
            'progressVolumes': 3,
            'private': true,
          }),
          scoreFormat: null,
        ),
        throwsStateError,
      );
      expect(
        api.calls.where(
          (c) => c.data['query'].toString().contains('SaveMediaListEntry'),
        ),
        isEmpty,
      );
    },
  );

  testWidgets(
    'Manga and light novel cards update one unit in-place without reloading the collection',
    (tester) async {
      final api = AniListFixture();
      var reads = 0;
      final writes = <AniListJson>[];
      final writeGate = Completer<AniListJson>();
      var novelRow = _mangaEntry(
        1,
        '雾海书简',
        format: 'NOVEL',
        progress: 0,
        progressVolumes: 3,
        chapters: 0,
        volumes: 12,
        updatedAt: 20,
      );
      var mangaRow = _mangaEntry(
        2,
        '玻璃温室手记',
        format: 'MANGA',
        progress: 24,
        progressVolumes: 4,
        chapters: 50,
        volumes: 10,
        updatedAt: 15,
        status: 'REPEATING',
      );
      final combinedUnknown = _mangaEntry(
        3,
        '暮色航路',
        format: 'MANGA',
        progress: 24,
        progressVolumes: 4,
        chapters: null,
        volumes: null,
        updatedAt: 10,
      );
      api.respond = (query, vars) {
        if (query.contains('Viewer')) return {'Viewer': _reader};
        if (query.contains('MediaListCollection')) {
          reads++;
          return _collection([novelRow, mangaRow, combinedUnknown]);
        }
        if (query.contains('ProgressTarget')) {
          final id = vars['id'] as int;
          final target = id == 1
              ? novelRow
              : id == 2
              ? mangaRow
              : combinedUnknown;
          final m = target['media'] as AniListJson;
          return {
            'Media': {
              'id': id,
              'type': 'MANGA',
              'format': m['format'],
              'isAdult': false,
              'chapters': m['chapters'],
              'volumes': m['volumes'],
              'mediaListEntry': target,
            },
          };
        }
        writes.add(Map<String, dynamic>.from(vars));
        if (writes.length == 1) {
          novelRow = {...novelRow, 'progressVolumes': 4, 'updatedAt': 25};
          return writeGate.future;
        }
        mangaRow = {...mangaRow, 'progress': 25, 'updatedAt': 30};
        return {'SaveMediaListEntry': mangaRow};
      };
      final controller = await _boot(tester, api);
      await tester.pumpWidget(
        _app(
          Scaffold(
            body: AniListLibrary(
              controller: controller,
              userId: 77,
              initialManga: true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Verify smart formatting and hidden 0 chapter total.
      expect(find.textContaining('3 / 12 卷'), findsOneWidget);
      expect(find.textContaining('0 / 0'), findsNothing);
      expect(find.textContaining('24 / 50 话 · 4 / 10 卷'), findsOneWidget);
      expect(find.textContaining('24 话 · 4 卷'), findsOneWidget);
      expect(reads, 1);

      // Direct +1 vol on Light Novel; rapid second tap does not double-increment.
      await tester.tap(find.byTooltip('卷数 +1'));
      await tester.pump();
      await tester.tap(find.byTooltip('卷数 +1'));
      await tester.pumpAndSettle();
      expect(writes, hasLength(1));
      expect(writes.single, {
        'entryId': 1001,
        'status': 'CURRENT',
        'progressVolumes': 4,
        'private': true,
      });
      writeGate.complete({'SaveMediaListEntry': novelRow});
      await tester.pumpAndSettle();
      expect(reads, 1);
      expect(find.textContaining('4 / 12 卷'), findsOneWidget);

      // Dual-tracked manga opens choice sheet; +1 ch preserves progressVolumes and REPEATING.
      await _tap(tester, find.byTooltip('进度 +1').first);
      expect(find.text('+1 话'), findsOneWidget);
      expect(find.text('+1 卷'), findsOneWidget);
      expect(find.text('24 → 25 / 50 话'), findsOneWidget);
      expect(find.text('4 → 5 / 10 卷'), findsOneWidget);
      await _tap(tester, find.text('+1 话'));
      expect(writes, hasLength(2));
      expect(writes.last, {
        'entryId': 1002,
        'status': 'REPEATING',
        'progress': 25,
        'private': true,
      });
      expect(reads, 1);
      expect(find.textContaining('25 / 50 话 · 4 / 10 卷'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Stale unit choice sheet tap after account switch or progress change is ignored',
    (tester) async {
      final api = AniListFixture();
      final writes = <AniListJson>[];
      final row = _mangaEntry(
        2,
        '玻璃温室手记',
        progress: 10,
        progressVolumes: 2,
        chapters: 30,
        volumes: 8,
      );
      api.respond = (query, vars) {
        if (query.contains('Viewer')) return {'Viewer': _reader};
        if (query.contains('MediaListCollection')) return _collection([row]);
        if (query.contains('SaveMediaListEntry')) {
          writes.add(vars);
          return {'SaveMediaListEntry': row};
        }
        return {'Media': {}};
      };
      final controller = await _boot(tester, api);
      await tester.pumpWidget(
        _app(
          Scaffold(
            body: AniListLibrary(
              controller: controller,
              userId: 77,
              initialManga: true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await _tap(tester, find.byTooltip('进度 +1'));
      expect(find.text('+1 卷'), findsOneWidget);

      // Entry updates externally while the sheet is open.
      controller.aniListSession.recordEntry(
        2,
        AniListMediaListEntry.fromGraphQl({
          ...row,
          'progressVolumes': 3,
          'updatedAt': 99,
        }),
        controller.aniListSession.epoch,
        reloadList: false,
      );
      await tester.pumpAndSettle();
      await _tap(tester, find.text('+1 卷'));
      expect(writes, isEmpty);
    },
  );

  testWidgets('Volume +1 completes repeating light novel on the final volume', (
    tester,
  ) async {
    final api = AniListFixture();
    final writes = <AniListJson>[];
    final row = _mangaEntry(
      5,
      '星尘编年史',
      format: 'NOVEL',
      status: 'REPEATING',
      progress: 0,
      progressVolumes: 11,
      chapters: null,
      volumes: 12,
      updatedAt: 10,
    );
    api.respond = (query, vars) {
      if (query.contains('Viewer')) return {'Viewer': _reader};
      if (query.contains('MediaListCollection')) return _collection([row]);
      if (query.contains('ProgressTarget')) {
        return {
          'Media': {
            'id': 5,
            'type': 'MANGA',
            'format': 'NOVEL',
            'isAdult': false,
            'chapters': null,
            'volumes': 12,
            'mediaListEntry': row,
          },
        };
      }
      writes.add(Map<String, dynamic>.from(vars));
      return {
        'SaveMediaListEntry': {
          ...row,
          'status': 'COMPLETED',
          'progressVolumes': 12,
          'updatedAt': 12,
        },
      };
    };
    final controller = await _boot(tester, api);
    await tester.pumpWidget(
      _app(
        Scaffold(
          body: AniListLibrary(
            controller: controller,
            userId: 77,
            initialManga: true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await _tap(tester, find.byTooltip('卷数 +1'));
    expect(writes.single, {
      'entryId': 1005,
      'status': 'COMPLETED',
      'progressVolumes': 12,
      'private': true,
    });
    expect(find.textContaining('读完 · 12 / 12 卷'), findsOneWidget);
    expect(find.byTooltip('卷数 +1'), findsNothing);
  });

  testWidgets(
    'Manga sort offers chapters/volumes with tie-breaking and resets cleanly for anime',
    (tester) async {
      final api = AniListFixture();
      api.respond = (query, vars) {
        if (vars['type'] == 'ANIME') {
          return _collection([
            {
              'id': 2001,
              'mediaId': 50,
              'status': 'CURRENT',
              'progress': 4,
              'updatedAt': 10,
              'media': {
                'id': 50,
                'type': 'ANIME',
                'episodes': 12,
                'title': {'english': 'Harbor Breeze'},
              },
            },
          ]);
        }
        return _collection([
          _mangaEntry(
            1,
            'Alpha',
            progress: 5,
            progressVolumes: 3,
            updatedAt: 10,
          ),
          _mangaEntry(
            2,
            'Beta',
            progress: 12,
            progressVolumes: 3,
            updatedAt: 10,
          ),
          _mangaEntry(
            3,
            'Gamma',
            progress: 8,
            progressVolumes: 1,
            updatedAt: 20,
          ),
          _mangaEntry(
            4,
            'Delta',
            progress: 8,
            progressVolumes: 5,
            updatedAt: 5,
          ),
        ]);
      };
      final controller = await _boot(
        tester,
        api,
        login: false,
        language: AppLanguage.en,
      );
      await tester.pumpWidget(
        _app(
          Scaffold(
            body: AniListLibrary(
              controller: controller,
              userId: 77,
              initialManga: true,
            ),
          ),
          language: AppLanguage.en,
        ),
      );
      await tester.pumpAndSettle();

      await _tap(tester, find.text('Recently updated'));
      expect(find.text('Chapters read'), findsOneWidget);
      expect(find.text('Volumes read'), findsOneWidget);
      await _tap(tester, find.text('Volumes read'));

      // Delta (5v) > Beta (3v, 12ch) > Alpha (3v, 5ch) > Gamma (1v)
      expect(
        tester.getTopLeft(find.text('Delta')).dy,
        lessThan(tester.getTopLeft(find.text('Beta')).dy),
      );
      expect(
        tester.getTopLeft(find.text('Beta')).dy,
        lessThan(tester.getTopLeft(find.text('Alpha')).dy),
      );
      expect(
        tester.getTopLeft(find.text('Alpha')).dy,
        lessThan(tester.getTopLeft(find.text('Gamma')).dy),
      );

      // Tie-break chapters sort by volumes: Delta (8ch, 5v) > Gamma (8ch, 1v)
      await _tap(tester, find.text('Volumes read'));
      await _tap(tester, find.text('Chapters read'));
      expect(
        tester.getTopLeft(find.text('Beta')).dy,
        lessThan(tester.getTopLeft(find.text('Delta')).dy),
      );
      expect(
        tester.getTopLeft(find.text('Delta')).dy,
        lessThan(tester.getTopLeft(find.text('Gamma')).dy),
      );
      expect(
        tester.getTopLeft(find.text('Gamma')).dy,
        lessThan(tester.getTopLeft(find.text('Alpha')).dy),
      );

      // Switch to volumes sort, then switch to Anime: sort resets to Recently updated with untouched anime options.
      await _tap(tester, find.text('Chapters read'));
      await _tap(tester, find.text('Volumes read'));
      await _tap(tester, find.text('Anime'));
      expect(find.text('Recently updated'), findsOneWidget);
      await _tap(tester, find.text('Recently updated'));
      expect(find.text('Progress'), findsOneWidget);
      expect(find.text('Chapters read'), findsNothing);
      expect(find.text('Volumes read'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'AniListMediaDetailScreen shows volume progress for light novels and hides zero totals at 320px/2x text',
    (tester) async {
      final api = AniListFixture();
      api.respond = (query, vars) {
        if (query.contains('Viewer')) return {'Viewer': _reader};
        return {
          'Media': {
            'id': 9,
            'type': 'MANGA',
            'format': 'NOVEL',
            'status': 'RELEASING',
            'siteUrl': 'https://anilist.co/manga/9',
            'title': {'english': 'Letters from the Mist', 'native': '雾海书简'},
            'chapters': 0,
            'volumes': 12,
            'description': 'A fictional coastal chronicle.',
            'mediaListEntry': {
              'id': 1009,
              'mediaId': 9,
              'status': 'CURRENT',
              'progress': 0,
              'progressVolumes': 3,
              'private': true,
              'updatedAt': 10,
            },
          },
        };
      };
      final controller = await _boot(
        tester,
        api,
        size: const Size(320, 740),
        textScale: 2.0,
      );
      await tester.pumpWidget(
        _app(
          AniListMediaDetailScreen(
            controller: controller,
            mediaId: 9,
            initialKind: AniListKind.manga,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('在读 · 3 / 12 卷'), findsOneWidget);
      expect(find.text('0 话'), findsNothing);
      expect(find.text('12 卷'), findsOneWidget);
      expect(find.byType(NouveauProgressBar), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
