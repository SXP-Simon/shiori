import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/anilist/library.dart';
import 'package:shiori/ui/anilist/tracking_score.dart';
import 'package:shiori/ui/widgets/anilist_sheets.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'support/anilist_fixture.dart';
import 'support/credential_fixture.dart';

const _record = <String, dynamic>{
  'id': 101,
  'mediaId': 11,
  'private': true,
  'notes': 'keep  spaces  ',
  'status': 'CURRENT',
  'progress': 14,
  'progressVolumes': 2,
  'priority': 3,
  'startedAt': {'month': 2, 'day': 29},
  'completedAt': {'year': 2024},
  'customLists': {'Book club': true, 'Weekend': false},
  'advancedScores': {'Art': 8.5, 'Plot': 7.5},
  'score': 8.2,
  'viewerScore': 8.2,
  'updatedAt': 100,
};
const _series = <String, dynamic>{
  'id': 11,
  'type': 'MANGA',
  'chapters': 18,
  'volumes': 3,
  'title': {'english': 'The paper garden'},
};
const _row = <String, dynamic>{..._record, 'media': _series};
final _other = <String, dynamic>{
  ..._record,
  'id': 102,
  'mediaId': 12,
  'priority': 8,
  'media': {
    'id': 12,
    'type': 'MANGA',
    'chapters': 120,
    'title': {'english': 'Sea breeze'},
  },
};
const _options = {
  'customLists': ['Book club', 'Weekend'],
  'advancedScoringEnabled': true,
  'advancedScoring': ['Plot', 'Art'],
};

class _Library {
  _Library({
    String? format = 'POINT_10_DECIMAL',
    AniListJson? entry = _record,
    AniListJson series = _series,
  }) : media = AniListMediaInfo.fromGraphQl({
         ...series,
         'mediaListEntry': entry,
       }) {
    viewer = {
      'id': 41,
      'name': 'Viewer',
      'mediaListOptions': {
        'scoreFormat': ?format,
        'mangaList': _options,
        'animeList': _options,
      },
    };
    api.respond = (query, vars) {
      if (query.contains('AddCustomList')) {
        expect(query, contains('mangaListOptions'));
        final options = Map<String, dynamic>.from(vars['options'] as Map);
        viewer['mediaListOptions']['mangaList'] = options;
        created.add(options);
        return {'UpdateUser': viewer};
      }
      if (query.contains('Viewer')) {
        if (query.contains('advancedScoring')) {
          reads++;
          if (settings != null) return settings!.future;
        }
        return {
          'Viewer': viewer,
          if (vars.containsKey('media'))
            'Media': {...series, 'mediaListEntry': entry},
          if (vars.containsKey('entry'))
            'MediaList': {...?entry, 'userId': 41, ...?externalEdit},
        };
      }
      if (query.contains('SaveMediaListEntry')) {
        saved.add(vars);
        return response?.future ??
            {
              'SaveMediaListEntry': {
                ...?entry,
                'mediaId': 11,
                ...vars,
                if (vars['score'] case int score) 'score': score / 10,
                'id': 101,
                'updatedAt': 115,
                if (vars['customLists'] case List groups)
                  'customLists': {for (final name in groups) name: true},
                if (vars['advancedScores'] case List scores)
                  'advancedScores': {'Plot': scores.first, 'Art': scores.last},
              },
            };
      }
      if (query.contains('MediaListCollection')) {
        return {
          'MediaListCollection': {
            'lists': [
              {
                'name': 'Reading',
                'entries': singleEntryList
                    ? [
                        {...?entry, 'media': series},
                      ]
                    : [_row, _other],
              },
              if (!singleEntryList)
                {
                  'isCustomList': true,
                  'name': 'Book club',
                  'entries': [_row],
                },
            ],
          },
        };
      }
      if (query.contains('Media(')) {
        return mediaRequest?.future ??
            {
              'Media': {...series, 'mediaListEntry': entry},
            };
      }
      throw StateError('Unexpected operation');
    };
  }

  final api = AniListFixture();
  late final app = AppController(anilist: api.client);
  final saved = <AniListJson>[];
  final created = <AniListJson>[];
  AniListJson? externalEdit;
  final AniListMediaInfo media;
  late AniListJson viewer;
  int reads = 0;
  bool singleEntryList = false;
  Completer<AniListJson>? settings;
  Completer<AniListJson>? response;
  Completer<AniListJson>? mediaRequest;

  Future<void> open(
    WidgetTester t, {
    bool fromList = false,
    bool signedIn = true,
    Size size = const Size(390, 760),
    double scale = 1,
    bool chinese = false,
    bool dark = false,
  }) async {
    SharedPreferences.setMockInitialValues({});
    addTearDown(app.dispose);
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.runAsync(() async {
      await app.bootstrap(fetchRemote: false);
      if (signedIn) await app.connectAniListWithToken('fixture');
    });
    await t.pumpWidget(
      MaterialApp(
        locale: (chinese ? AppLanguage.zh : AppLanguage.en).locale,
        supportedLocales: AppLanguage.supportedLocales,
        localizationsDelegates: AppLanguage.localizationsDelegates,
        theme: buildNouveauTheme(
          BotanicalPalette.coralRose,
          dark ? Brightness.dark : Brightness.light,
        ),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: Scaffold(
          body: fromList
              ? AniListLibrary(
                  controller: app,
                  userId: 41,
                  initialManga: media.isManga,
                )
              : Builder(
                  builder: (context) => TextButton(
                    onPressed: () => showAniListEntrySheet(context, app, media),
                    child: const Text('Open'),
                  ),
                ),
        ),
      ),
    );
    await t.pumpAndSettle();
    if (!fromList) await _tap(t, find.text('Open'));
  }
}

Future<void> _tap(WidgetTester t, Finder finder, {bool settle = true}) async {
  if (settle) await t.pumpAndSettle();
  await t.ensureVisible(finder);
  await t.pump();
  await t.tap(finder);
  if (settle) {
    await t.pumpAndSettle();
  } else {
    await t.pump(const Duration(milliseconds: 250));
  }
}

Finder _details() => find.textContaining('Dates, priority');
Finder _date(String part) => find.byWidgetPredicate(
  (w) => w is TextField && w.decoration?.hintText == part,
);
Finder _notes() => find.byWidgetPredicate(
  (w) => w is TextField && w.decoration?.hintText == 'Notes (optional)',
);

void main() {
  setUp(mockCredentials);

  test(
    'Collections merge custom groups across chunks and ignore obsolete memberships',
    () async {
      final api = AniListFixture();
      api.respond = (_, vars) => {
        'MediaListCollection': {
          'hasNextChunk': vars['chunk'] == 1,
          'lists': vars['chunk'] == 1
              ? [
                  {
                    'isCustomList': true,
                    'name': 'Old',
                    'entries': [
                      {..._row, 'updatedAt': 30},
                    ],
                  },
                  {
                    'name': 'Reading',
                    'entries': [_row],
                  },
                  {
                    'isCustomList': true,
                    'name': 'Weekend',
                    'entries': [_row],
                  },
                ]
              : [
                  {
                    'isCustomList': true,
                    'name': 'Book club',
                    'entries': [_row],
                  },
                  {
                    'isCustomList': true,
                    'name': 'Weekend',
                    'entries': [
                      {..._other, 'hiddenFromStatusLists': true},
                    ],
                  },
                ],
        },
      };
      final rows = await api.client.fetchUserAnimeList(
        userId: 41,
        kind: AniListKind.manga,
      );
      expect(rows, hasLength(2));
      expect(rows.first.customLists, {'Weekend', 'Book club'});
      expect(rows.first.progressVolumes, 2);
      expect(rows.first.totalVolumes, 3);
      expect(rows.first.priority, 3);
      expect(rows.last.hiddenFromStatusLists, isTrue);
      expect(rows.last.customLists, {'Weekend'});
      expect(api.query, isNot(contains('notes')));
    },
  );

  test(
    'Playback, editor and list +1 share the same title queue without rewinding progress',
    () async {
      SharedPreferences.setMockInitialValues({});
      final api = AniListFixture();
      final writes = <AniListJson>[];
      final started = Completer<void>();
      final save = Completer<AniListJson>();
      const series = {
        'id': 11,
        'type': 'ANIME',
        'episodes': 24,
        'mediaListEntry': _record,
      };
      final played = {..._record, 'progress': 18, 'updatedAt': 110};
      api.respond = (query, vars) {
        if (query.contains('Viewer')) {
          return {
            if (query.contains('CheckSavedEntry'))
              'MediaList': {...played, 'userId': 41},
            'Viewer': {'id': 41, 'name': 'Viewer'},
          };
        }
        if (query.contains('SaveMediaListEntry')) {
          writes.add(vars);
          if (!started.isCompleted) {
            started.complete();
            return save.future;
          }
          return {
            'SaveMediaListEntry': {...played, ...vars, 'updatedAt': 120},
          };
        }
        return {'Media': series};
      };
      final app = AppController(anilist: api.client);
      addTearDown(app.dispose);
      await app.bootstrap(fetchRemote: false);
      await app.connectAniListWithToken('fixture');
      final media = AniListMediaInfo.fromGraphQl(series);
      final original = media.mediaListEntry!;
      final playing = app.syncAniListProgress(
        mediaId: 11,
        episodeNumber: 18,
        automatic: true,
      );
      await started.future;
      final edit = app.saveAniListDraft(
        scoreFormat: null,
        media: media,
        original: original,
        draft: AniListMediaListEntry.fromGraphQl({..._record, 'notes': 'new'}),
      );
      final quick = app.incrementAniListProgress(
        const AniListListItem(
          entryId: 101,
          mediaId: 11,
          progress: 14,
          status: AniListMediaStatus.current,
          title: 'Late tap',
          updatedAt: 100,
        ),
        AniListProgressUnit.episode,
      );
      expect(writes.single['progress'], 18);
      expect(writes.single['private'], isTrue);
      save.complete({'SaveMediaListEntry': played});
      expect((await playing)?.progress, 18);
      expect((await edit)?.progress, 18);
      expect(await quick, isNull);
      expect(writes.last, {'entryId': 101, 'private': true, 'notes': 'new'});
      expect(app.aniListSession.entry(media)?.progress, 18);
      await expectLater(
        app.saveAniListDraft(
          scoreFormat: null,
          media: media,
          original: original,
          draft: AniListMediaListEntry.fromGraphQl({
            ..._record,
            'progress': 15,
          }),
        ),
        throwsStateError,
      );
      expect(writes, hasLength(2));
    },
  );

  test(
    'Entry mutations reject bad bounds and responses for another record',
    () async {
      final api = AniListFixture();
      final previous = AniListMediaListEntry.fromGraphQl(_record);
      Future<AniListMediaListEntry> save(int rank) =>
          api.client.saveMediaListEntry(
            token: 'fixture',
            mediaId: 11,
            original: previous,
            priority: rank,
          );
      await expectLater(save(256), throwsArgumentError);
      expect(api.calls, isEmpty);
      api.respond = (_, _) => {
        'SaveMediaListEntry': {..._record, 'id': 100},
      };
      await expectLater(save(255), throwsStateError);
      expect(api.variables, {'entryId': 101, 'priority': 255});
      api.respond = (_, _) => {
        'SaveMediaListEntry': {..._record, 'mediaId': 999},
      };
      await expectLater(save(0), throwsStateError);
      expect(api.variables, {'entryId': 101, 'priority': 0});
    },
  );

  for (final chapters in [0, 14]) {
    testWidgets(
      'Book details keep recorded volumes alongside $chapters chapters',
      (t) async {
        final c = _Library(
          series: {
            ..._series,
            if (chapters == 0) ...{'format': 'NOVEL', 'chapters': null},
          },
          entry: {..._record, 'progress': chapters},
        )..singleEntryList = true;
        await c.open(t, fromList: true);
        expect(find.textContaining('2 / 3 vol'), findsOneWidget);
        expect(find.textContaining('0 ch'), findsNothing);
        final bar = t.widget<LinearProgressIndicator>(
          find.byType(LinearProgressIndicator),
        );
        expect(bar.value, chapters == 0 ? 2 / 3 : 14 / 18);
        await _tap(t, find.text('The paper garden'));
        expect(
          find.text(
            chapters == 0 ? 'Reading · 2 vol' : 'Reading · 14 ch · 2 vol',
          ),
          findsOneWidget,
        );
        expect(find.text('Reading · 0 ch'), findsNothing);
        expect(c.saved, isEmpty);
      },
    );
  }

  for (final changed in [false, true]) {
    testWidgets(
      'Episode +1 reloads the list only for a changed total (changed: $changed)',
      (t) async {
        final series = {
          'id': 11,
          'type': 'ANIME',
          'episodes': changed ? 16 : 15,
          'title': {'english': 'The paper garden'},
        };
        final c = _Library(series: series, entry: {..._record, 'userId': 41})
          ..singleEntryList = true;
        await c.open(t, fromList: true);
        await _tap(t, find.text('Watching · 1'));
        final before = c.api.calls.length;
        series['episodes'] = 15;
        await _tap(t, find.byTooltip('Progress +1'));
        expect(c.saved.single['progress'], 15);
        expect(c.saved.single['status'], 'COMPLETED');
        expect(find.text('Watching · 0'), findsOneWidget);
        expect(find.text('The paper garden'), findsNothing);
        await _tap(t, find.text('Completed · 1'));
        expect(find.textContaining('15 / 15'), findsOneWidget);
        expect(find.byTooltip('Progress +1'), findsNothing);
        // Preflight and mutation always run. Fetch the collection only
        // if its episode count is now stale.
        expect(c.api.calls.length - before, changed ? 3 : 2);
      },
    );
  }

  testWidgets('Book +1 waits for a unit and increments only volumes', (
    t,
  ) async {
    final c = _Library(
      series: {..._series, 'format': 'NOVEL', 'chapters': 0},
      entry: {..._record, 'userId': 41, 'progress': 0},
    )..singleEntryList = true;
    await c.open(t, fromList: true);
    final before = c.api.calls.length;
    await _tap(t, find.byTooltip('Progress +1'));
    expect(c.saved, isEmpty);
    expect(find.text('Add 1 chapter'), findsOneWidget);
    expect(find.text('Add 1 volume'), findsOneWidget);
    expect(find.text('2 → 3 / 3'), findsOneWidget);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(c.api.calls, hasLength(before));
    await _tap(t, find.byTooltip('Progress +1'));
    await _tap(t, find.text('Add 1 volume'));
    expect(c.saved.single, {
      'entryId': 101,
      'progressVolumes': 3,
      'private': true,
    });
    final saved = c.app.aniListSession.entry(c.media)!;
    expect((saved.progress, saved.progressVolumes), (0, 3));
    expect(saved.status, AniListMediaStatus.current);
    expect(find.textContaining('3 / 3 vol'), findsOneWidget);
    expect(find.textContaining('0 ch'), findsNothing);
    expect(c.api.calls.length - before, 2);
    await _tap(t, find.byTooltip('Progress +1'));
    expect(find.text('Add 1 chapter'), findsOneWidget);
    expect(find.text('Add 1 volume'), findsNothing);
    expect(c.saved, hasLength(1));
  });

  testWidgets('Book +1 still offers volumes at the chapter limit', (t) async {
    final c = _Library(entry: {..._record, 'userId': 41, 'progress': 18})
      ..singleEntryList = true;
    await c.open(t, fromList: true);
    await _tap(t, find.byTooltip('Progress +1'));
    expect(c.saved, isEmpty);
    expect(find.text('Add 1 chapter'), findsNothing);
    await _tap(t, find.text('Add 1 volume'));
    expect(c.saved.single, {
      'entryId': 101,
      'progressVolumes': 3,
      'private': true,
    });
    expect(find.textContaining('18 / 18 ch'), findsOneWidget);
    expect(find.textContaining('3 / 3 vol'), findsOneWidget);
    expect(find.byTooltip('Progress +1'), findsNothing);
  });

  testWidgets('Book +1 keeps chapter progress during a reread at large text', (
    t,
  ) async {
    final c = _Library(entry: {..._record, 'userId': 41, 'status': 'REPEATING'})
      ..singleEntryList = true;
    await c.open(t, fromList: true, size: const Size(320, 680), scale: 1.6);
    await _tap(t, find.byTooltip('Progress +1'));
    expect(find.text('14 → 15 / 18'), findsOneWidget);
    await _tap(t, find.text('Add 1 volume'));
    expect(c.saved.single, {
      'entryId': 101,
      'progressVolumes': 3,
      'private': true,
    });
    expect(
      find.textContaining('Rereading · 14 / 18 ch · 3 / 3 vol'),
      findsOneWidget,
    );
    expect(t.takeException(), isNull);
  });

  testWidgets('Changing sessions cancels an open book +1 choice', (t) async {
    final c = _Library(entry: {..._record, 'userId': 41})
      ..singleEntryList = true;
    await c.open(t, fromList: true);
    await _tap(t, find.byTooltip('Progress +1'));
    await c.app.disconnectAniList();
    await t.pumpAndSettle();
    final login = c.app.connectAniListWithToken('another');
    await t.pumpAndSettle();
    await login;
    await _tap(t, find.text('Add 1 volume'));
    expect(c.saved, isEmpty);
  });

  testWidgets(
    'An owner opens a list row directly and updates only the manga volume',
    (t) async {
      final c = _Library();
      await c.open(t, fromList: true);
      expect(find.textContaining('2 / 3 vol'), findsOneWidget);
      expect(find.textContaining('8.2 / 10'), findsNWidgets(2));
      await _tap(t, find.text('Recently updated'));
      await _tap(t, find.text('Priority'));
      expect(
        t.getTopLeft(find.text('Sea breeze')).dy,
        lessThan(t.getTopLeft(find.text('The paper garden')).dy),
      );
      await _tap(t, find.text('Book club'));
      expect(find.text('Sea breeze'), findsNothing);
      expect(find.text('All · 1'), findsOneWidget);
      await _tap(t, find.byTooltip('Edit entry'));
      expect(c.api.query, contains('mediaListEntry'));
      expect(c.api.query, isNot(contains('characters(')));
      expect(find.text('keep  spaces  '), findsOneWidget);
      expect(c.reads, 0);
      await _tap(t, find.byTooltip('Increase volumes'));
      await _tap(t, find.text('Save & sync'));
      expect(c.saved.single, {
        'entryId': 101,
        'private': true,
        'progressVolumes': 3,
      });
      expect(c.reads, 0);
      expect(find.textContaining('3 / 3 vol'), findsOneWidget);
      expect(find.textContaining('14 / 18 ch'), findsOneWidget);
      expect(find.text('Sea breeze'), findsNothing);
    },
  );

  testWidgets(
    'Groups filter locally, status filters hide hidden entries, readers cannot edit',
    (t) async {
      final c = _Library();
      c.api.respond = (_, _) => {
        'MediaListCollection': {
          'lists': [
            {
              'name': 'Reading',
              'entries': [_other],
            },
            {
              'name': 'Weekend',
              'isCustomList': true,
              'entries': [
                {..._row, 'hiddenFromStatusLists': true},
              ],
            },
          ],
        },
      };
      await c.open(t, fromList: true, signedIn: false);
      expect(find.byTooltip('Edit entry'), findsNothing);
      expect(find.byTooltip('Progress +1'), findsNothing);
      expect(find.text('All · 2'), findsOneWidget);
      await _tap(t, find.text('Reading · 1'));
      expect(find.text('The paper garden'), findsNothing);
      await _tap(t, find.text('Weekend'));
      expect(find.text('The paper garden'), findsOneWidget);
      expect(find.text('Sea breeze'), findsNothing);
      expect(c.api.calls, hasLength(1));
    },
  );

  testWidgets('Lists, date clearing and priorities keep the entry private', (
    t,
  ) async {
    final c = _Library();
    await c.open(t);
    await _tap(t, _details());
    expect(c.reads, 1);
    expect(c.api.query, contains('mangaList'));
    expect(c.api.query, isNot(contains('animeList')));
    expect(find.text('2024'), findsOneWidget);
    await _tap(t, find.byTooltip('Clear finish date'));
    await _tap(t, find.byTooltip('Raise priority'));
    await _tap(t, find.text('Weekend'));
    await _tap(t, find.text('Book club'));
    await _tap(t, find.byType(Switch).last);
    await _tap(t, _details());
    await _tap(t, _details());
    expect(c.reads, 1);
    await _tap(t, find.text('Save & sync'));
    expect(c.saved.single, {
      'entryId': 101,
      'private': true,
      'priority': 4,
      'hiddenFromStatusLists': true,
      'customLists': ['Weekend'],
      'completedAt': {'year': null, 'month': null, 'day': null},
    });
    expect(c.api.query, isNot(contains('scoreRaw:')));
    expect(c.api.query, isNot(contains(r'notes:$notes')));
    final entry = c.app.aniListSession.entry(c.media)!;
    expect(entry.isPrivate, isTrue);
    expect(entry.startedAt.year, 0);
    expect(entry.startedAt.day, 29);
    expect(entry.completedAt.isNotEmpty, isFalse);
    expect(entry.notes, 'keep  spaces  ');
    expect(entry.customLists, {'Weekend'});
  });

  testWidgets(
    'Creating a group preserves previous selections and syncs membership separately',
    (t) async {
      final c = _Library();
      await c.open(t);
      await _tap(t, _details());
      expect(find.textContaining('even if you cancel'), findsOneWidget);
      await _tap(t, find.text('New group'));
      final field = find.byKey(const ValueKey('anilist-group-name'));
      await t.enterText(field, 'Weekend');
      await _tap(t, find.text('Create'));
      expect(find.textContaining('already exists'), findsOneWidget);
      expect(c.created, isEmpty);
      await t.enterText(field, '  Travel  ');
      await _tap(t, find.text('Create'));
      expect(find.text('Travel'), findsOneWidget);
      expect(c.created.single, {
        ..._options,
        'customLists': ['Book club', 'Weekend', 'Travel'],
      });
      expect(c.saved, isEmpty);
      await _tap(t, find.text('Save & sync'));
      expect(c.saved.single, {
        'entryId': 101,
        'private': true,
        'customLists': ['Book club', 'Travel'],
      });
    },
  );

  testWidgets(
    'Cancelling changes after creating a first group leaves the saved group alone',
    (t) async {
      final c = _Library(entry: null);
      c.viewer['mediaListOptions']['mangaList'] = {'customLists': <String>[]};
      await c.open(t);
      await _tap(t, _details());
      await _tap(t, find.text('New group'));
      await t.enterText(
        find.byKey(const ValueKey('anilist-group-name')),
        'Highlights',
      );
      await _tap(t, find.text('Create'));
      await _tap(t, find.text('Cancel'));
      await _tap(t, find.text('Discard'));
      await _tap(t, find.text('Open'));
      await _tap(t, _details());
      expect(find.text('Highlights'), findsOneWidget);
      expect(c.saved, isEmpty);
      expect(c.created, hasLength(1));
    },
  );

  testWidgets(
    'A last-minute membership change is never overwritten by an old selection',
    (t) async {
      final c = _Library();
      await c.open(t);
      await _tap(t, _details());
      await _tap(t, find.text('Weekend'));
      c.externalEdit = {
        'customLists': {'Book club': true, 'Travel': true},
      };
      await _tap(t, find.text('Save & sync'));
      expect(c.saved, isEmpty);
      expect(find.textContaining('This entry changed.'), findsOneWidget);
      expect(c.api.variables, {'entry': 101});
    },
  );

  testWidgets(
    'An unexpected group JSON shape cannot silently clear existing memberships',
    (t) async {
      final c = _Library(
        entry: {
          ..._record,
          'customLists': ['Unrecognized'],
        },
      );
      await c.open(t);
      await _tap(t, _details());
      await _tap(t, find.text('Weekend'));
      await _tap(t, find.text('Save & sync'));
      expect(c.saved, isEmpty);
      expect(find.textContaining('This entry changed.'), findsOneWidget);
    },
  );

  testWidgets(
    'Changing the order of categories while editing cannot swap scores',
    (t) async {
      final c = _Library();
      await c.open(t);
      await _tap(t, _details());
      t.widget<Slider>(find.byType(Slider).last).onChanged!(9);
      c.viewer['mediaListOptions']['mangaList'] = {
        ..._options,
        'advancedScoring': ['Art', 'Plot'],
      };
      await _tap(t, find.text('Save & sync'));
      expect(c.saved, isEmpty);
      expect(find.textContaining('scoring categories changed'), findsOneWidget);
    },
  );

  testWidgets('Pasted progress stays intact through correction and IME input', (
    t,
  ) async {
    final c = _Library(series: {..._series, 'chapters': null, 'volumes': null});
    await c.open(t);
    final progress = find.byType(TextField).first;
    final volumes = find.byType(TextField).at(1);
    final controller = t.widget<TextField>(progress).controller!;
    final calls = c.api.calls.length;
    for (final input in ['12.5', '-1', '12/20', '1234567', '12\n5']) {
      await t.enterText(progress, input);
      await _tap(t, find.text('Save & sync'));
      expect(controller.text, input);
      expect(c.api.calls, hasLength(calls));
    }
    await t.showKeyboard(progress);
    const composing = TextEditingValue(
      text: '1２',
      selection: TextSelection.collapsed(offset: 2),
      composing: TextRange(start: 1, end: 2),
    );
    t.testTextInput.updateEditingValue(composing);
    await t.pump();
    expect(controller.value, composing);
    t.testTextInput.updateEditingValue(
      composing.copyWith(composing: TextRange.empty),
    );
    await t.enterText(volumes, '2.5');
    await _tap(t, find.text('Save & sync'));
    expect(c.saved, isEmpty);
    await t.enterText(volumes, '０');
    await _tap(t, find.text('Save & sync'));
    expect(c.saved.single, {
      'entryId': 101,
      'private': true,
      'progress': 12,
      'progressVolumes': 0,
    });
  });

  testWidgets(
    'Priority and date inputs reject partial numbers and still clear',
    (t) async {
      final c = _Library();
      await c.open(t);
      await _tap(t, _details());
      final priority = find
          .byWidgetPredicate(
            (w) =>
                w is TextField &&
                w.keyboardType == TextInputType.number &&
                w.decoration?.hintText == null,
          )
          .last;
      await t.enterText(priority, '1.5');
      await _tap(t, find.text('Save & sync'));
      expect(c.saved, isEmpty);
      await t.enterText(priority, '０');
      await t.enterText(_date('YYYY').first, '2024-06-17');
      await _tap(t, find.text('Save & sync'));
      expect(c.saved, isEmpty);
      await t.enterText(_date('YYYY').first, '２０２４');
      await t.enterText(_date('MM').first, '');
      await t.enterText(_date('DD').first, '');
      await _tap(t, find.text('Save & sync'));
      expect(c.saved.single, {
        'entryId': 101,
        'private': true,
        'priority': 0,
        'startedAt': {'year': 2024, 'month': null, 'day': null},
      });
    },
  );

  testWidgets(
    'Fuzzy dates preserve unknown parts and reject invalid days and reversed full dates',
    (t) async {
      final c = _Library();
      await c.open(t);
      await _tap(t, _details());
      await t.enterText(_date('YYYY').first, '2023');
      await _tap(t, find.text('Save & sync'));
      expect(c.saved, isEmpty);
      expect(find.text('Check the start and finish dates.'), findsOneWidget);
      await t.enterText(_date('YYYY').first, '2024');
      await t.enterText(_date('MM').last, '2');
      await t.enterText(_date('DD').last, '28');
      await _tap(t, find.text('Save & sync'));
      expect(c.saved, isEmpty);
      expect(find.textContaining('on or after'), findsOneWidget);
      await t.enterText(_date('MM').last, '');
      await t.enterText(_date('DD').last, '');
      await _tap(t, find.text('Save & sync'));
      expect(c.saved.single, {
        'entryId': 101,
        'private': true,
        'startedAt': {'year': 2024, 'month': 2, 'day': 29},
      });
    },
  );

  testWidgets(
    'Hidden entries require a group and can be restored with an empty selection',
    (t) async {
      final c = _Library(entry: {..._record, 'hiddenFromStatusLists': true});
      await c.open(t);
      await _tap(t, _details());
      await _tap(t, find.text('Book club'));
      await _tap(t, find.text('Save & sync'));
      expect(c.saved, isEmpty);
      expect(find.textContaining('Choose a custom list'), findsOneWidget);
      await _tap(t, find.byType(Switch).last);
      await _tap(t, find.text('Save & sync'));
      expect(c.saved.single, {
        'entryId': 101,
        'private': true,
        'customLists': <String>[],
        'hiddenFromStatusLists': false,
      });
    },
  );

  testWidgets(
    'Per-category scores use declared order and never overwrite the overall score implicitly',
    (t) async {
      final c = _Library();
      await c.open(t);
      await _tap(t, _details());
      final plot = find.descendant(
        of: find.widgetWithText(AniListTrackingScore, 'Plot'),
        matching: find.byType(Slider),
      );
      t.widget<Slider>(plot).onChanged!(9.36);
      await t.pumpAndSettle();
      expect(find.textContaining('Use average'), findsOneWidget);
      await _tap(t, find.text('Save & sync'));
      expect(c.saved.single, {
        'entryId': 101,
        'private': true,
        'advancedScores': [9.4, 8.5],
      });
    },
  );

  testWidgets(
    'An advanced-only edit retains the scale shown before a viewer refresh',
    (t) async {
      final c = _Library(entry: null);
      await c.open(t);
      await _tap(t, _details());
      final plot = find.descendant(
        of: find.widgetWithText(AniListTrackingScore, 'Plot'),
        matching: find.byType(Slider),
      );
      expect(t.widget<Slider>(plot).max, 10);
      t.widget<Slider>(plot).onChanged!(9);
      await t.pumpAndSettle();
      c.viewer['mediaListOptions']['scoreFormat'] = 'POINT_100';
      final refresh = c.app.refreshAniListProfile();
      await t.pumpAndSettle();
      await refresh;
      await _tap(t, find.text('Save & sync'));
      expect(c.saved, isEmpty);
      expect(find.textContaining('Scoring changed'), findsOneWidget);
      expect(t.widget<Slider>(plot).value, 9);
    },
  );

  testWidgets(
    'Only an explicit average action updates the overall native score',
    (t) async {
      final c = _Library();
      await c.open(t);
      await _tap(t, _details());
      await _tap(t, find.textContaining('Use average'));
      await _tap(t, find.text('Save & sync'));
      expect(c.saved.single, {
        'entryId': 101,
        'private': true,
        'viewerScore': 8,
      });
    },
  );

  for (final (label, status, progress, volumes) in [
    ('Rereading', 'REPEATING', 18, 3),
    ('Completed', 'COMPLETED', 14, 2),
    ('Rewatching', 'REPEATING', 18, 0),
  ]) {
    testWidgets(
      'Tapping the selected status $label preserves recorded progress',
      (t) async {
        final c = _Library(
          series: label == 'Rewatching'
              ? {..._series, 'type': 'ANIME', 'episodes': 18}
              : _series,
          entry: {
            ..._record,
            'status': status,
            'progress': progress,
            'progressVolumes': volumes,
          },
        );
        await c.open(t);
        await _tap(t, find.text(label));
        await t.enterText(_notes(), 'Update notes only');
        await _tap(t, find.text('Save & sync'));
        expect(c.saved.single, {
          'entryId': 101,
          'notes': 'Update notes only',
          'private': true,
        });
        final saved = c.app.aniListSession.entry(c.media)!;
        expect((saved.progress, saved.progressVolumes), (progress, volumes));
      },
    );
  }

  testWidgets(
    'Starting a new reread still resets completed chapters and volumes',
    (t) async {
      final c = _Library(
        entry: {
          ..._record,
          'status': 'COMPLETED',
          'progress': 18,
          'progressVolumes': 3,
        },
      );
      await c.open(t);
      await _tap(t, find.text('Rereading'));
      await _tap(t, find.text('Save & sync'));
      expect(c.saved.single, {
        'entryId': 101,
        'status': 'REPEATING',
        'progress': 0,
        'progressVolumes': 0,
        'private': true,
      });
    },
  );

  final pastTotal = {..._record, 'progress': 26, 'progressVolumes': 8};

  testWidgets('Decreasing past a revised total moves one step at a time', (
    t,
  ) async {
    final c = _Library(entry: pastTotal);
    await c.open(t);
    await _tap(t, find.byTooltip('Decrease progress'));
    await _tap(t, find.byTooltip('Decrease volumes'));
    final counters = find.byType(TextField);
    expect(t.widget<TextField>(counters.first).controller!.text, '25');
    expect(t.widget<TextField>(counters.at(1)).controller!.text, '7');

    await _tap(t, find.text('Save & sync'));
    expect(find.text('Enter progress from 0 to 18'), findsOneWidget);
    expect(c.saved, isEmpty);
    await t.enterText(counters.first, '18');
    await _tap(t, find.text('Save & sync'));
    expect(find.text('Enter volumes from 0 to 3'), findsOneWidget);
    expect(c.saved, isEmpty);
    await t.enterText(counters.at(1), '3');
    await _tap(t, find.text('Save & sync'));
    expect(c.saved.single, {
      'entryId': 101,
      'progress': 18,
      'progressVolumes': 3,
      'private': true,
    });
  });

  testWidgets('Completing past a revised total never reduces progress', (
    t,
  ) async {
    final c = _Library(entry: pastTotal);
    await c.open(t);
    await _tap(t, find.text('Completed'));
    await _tap(t, find.text('Save & sync'));
    expect(c.saved.single, {
      'entryId': 101,
      'status': 'COMPLETED',
      'private': true,
    });
    final saved = c.app.aniListSession.entry(c.media)!;
    expect((saved.progress, saved.progressVolumes), (26, 8));
  });

  testWidgets('Notes remain editable past a revised total', (t) async {
    final c = _Library(entry: pastTotal);
    await c.open(t);
    await t.enterText(_notes(), 'A note about the epilogue');
    await _tap(t, find.text('Save & sync'));
    expect(c.saved.single, {
      'entryId': 101,
      'notes': 'A note about the epilogue',
      'private': true,
    });
  });

  testWidgets(
    'A new completion saves chapters and volumes, default privacy and an explicit score',
    (t) async {
      final c = _Library(entry: null, format: 'POINT_5');
      await c.open(t);
      await c.app.setAniListPublicUpdates(false);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      await _tap(t, find.text('Open'));
      await _tap(t, find.text('Completed'));
      await _tap(t, find.byTooltip('4 stars'));
      await _tap(t, find.text('Save & sync'));
      expect(c.saved.single, {
        'id': 11,
        'private': true,
        'status': 'COMPLETED',
        'progress': 18,
        'progressVolumes': 3,
        'viewerScore': 4,
      });
      expect(c.api.query, contains(r'mediaId:$id'));
      expect(c.api.query, contains(r'score:$viewerScore'));
    },
  );

  for (final (format, native, value) in <(String?, double, double)>[
    ('POINT_3', 2, 3),
    ('POINT_5', 2, 0),
    ('POINT_100', 68, 85),
    ('POINT_10', 7, 8),
    ('POINT_10_DECIMAL', 7.1, 8.3),
    (null, 7.1, 8.3),
  ]) {
    testWidgets('Score changes preserve $format and explicit clearing', (
      t,
    ) async {
      final c = _Library(
        format: format,
        entry: {..._record, 'viewerScore': native},
      );
      await c.open(t);
      if (format == 'POINT_3') {
        await _tap(t, find.byTooltip('Liked'));
      } else if (format == 'POINT_5') {
        await _tap(t, find.byTooltip('Clear score'));
      } else {
        t.widget<Slider>(find.byType(Slider)).onChanged!(value);
        await t.pumpAndSettle();
      }
      await _tap(t, find.text('Save & sync'));
      expect(c.saved.single, {
        'entryId': 101,
        'private': true,
        if (format == null) 'score': 83 else 'viewerScore': value,
      });
    });
  }

  testWidgets(
    'Notes keep whitespace, original partial dates and non-linear smiley scores',
    (t) async {
      final c = _Library(
        format: 'POINT_3',
        entry: {..._record, 'viewerScore': 2},
      );
      await c.open(t);
      await t.enterText(_notes(), '  New\n  ');
      await t.pumpAndSettle();
      await _tap(t, find.text('Save & sync'));
      expect(c.saved.single, {
        'entryId': 101,
        'private': true,
        'notes': '  New\n  ',
      });
      expect(c.reads, 0);
    },
  );

  testWidgets(
    'An option error leaves editing available and retry is explicit',
    (t) async {
      final c = _Library()..settings = Completer();
      await c.open(t);
      await _tap(t, _details(), settle: false);
      expect(find.byType(NouveauParagraphSkeleton), findsOneWidget);
      c.settings!.complete({
        'Viewer': {'id': 999},
      });
      await t.pumpAndSettle();
      expect(find.text('Book club'), findsNothing);
      c.settings = null;
      await _tap(t, find.text('Retry list settings'));
      expect(c.reads, 2);
      expect(find.text('Book club'), findsOneWidget);
      await _tap(t, find.byTooltip('Raise priority'));
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      await _tap(t, find.text('Keep editing'));
      expect(find.text('4'), findsOneWidget);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      await _tap(t, find.text('Discard'));
      expect(find.text('Book club'), findsNothing);
      expect(c.saved, isEmpty);
    },
  );

  testWidgets('Logging out while loading a private record cannot reopen it', (
    t,
  ) async {
    final c = _Library()..mediaRequest = Completer();
    await c.open(t, fromList: true);
    await _tap(t, find.byTooltip('Edit entry').first, settle: false);
    await c.app.disconnectAniList();
    c.mediaRequest!.complete({
      'Media': {..._series, 'mediaListEntry': _record},
    });
    await t.pumpAndSettle();
    expect(find.text('keep  spaces  '), findsNothing);
    expect(find.byTooltip('Edit entry'), findsNothing);
    expect(c.saved, isEmpty);
  });

  testWidgets(
    'Signing out while checking a group selection cancels the pending write',
    (t) async {
      final c = _Library();
      await c.open(t);
      await _tap(t, _details());
      await _tap(t, find.text('Weekend'));
      c.settings = Completer();
      await _tap(t, find.text('Save & sync'), settle: false);
      expect(c.api.variables, {'entry': 101});
      await c.app.disconnectAniList();
      await t.pumpAndSettle();
      c.settings!.complete({
        'Viewer': c.viewer,
        'MediaList': {..._record, 'userId': 41},
      });
      await t.pumpAndSettle();
      expect(c.saved, isEmpty);
      expect(find.text('keep  spaces  '), findsNothing);
    },
  );

  testWidgets(
    'Long lists and a four-digit repeat count fit at 200 percent text size',
    (t) async {
      const label = 'Manga recommendations from our summer reading club';
      final c = _Library(entry: {..._record, 'repeat': 1000});
      c.viewer['mediaListOptions']['mangaList'] = {
        ..._options,
        'customLists': ['Book club', 'Weekend', label],
      };
      await c.open(t, size: const Size(280, 560), scale: 2);
      await _tap(t, find.byTooltip('Decrease repeats'));
      await _tap(t, _details());
      await _tap(t, find.text(label));
      await _tap(t, find.text('Save & sync'));
      expect(c.saved.single, {
        'entryId': 101,
        'private': true,
        'repeat': 999,
        'customLists': ['Book club', label],
      });
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'An old save or settings response never changes another account',
    (t) async {
      final c = _Library()
        ..settings = Completer()
        ..response = Completer();
      await c.open(t);
      await _tap(t, _details(), settle: false);
      await _tap(t, find.byTooltip('Raise priority'), settle: false);
      await _tap(t, find.text('Save & sync'), settle: false);
      expect(c.saved, hasLength(1));
      await c.app.disconnectAniList();
      await t.pumpAndSettle();
      final reconnect = c.app.connectAniListWithToken('new-account');
      await t.pumpAndSettle();
      await reconnect;
      c.settings!.complete({'Viewer': c.viewer});
      c.response!.complete({
        'SaveMediaListEntry': {..._record, 'priority': 4},
      });
      await t.pumpAndSettle();
      expect(find.text('keep  spaces  '), findsNothing);
      expect(find.text('Book club'), findsNothing);
      expect(c.app.aniListSession.entry(c.media)?.priority, 3);
    },
  );

  for (final size in [
    const Size(280, 560),
    const Size(500, 305),
    const Size(1100, 720),
  ]) {
    testWidgets('Large-text advanced editor at $size', (t) async {
      final c = _Library();
      await c.open(t, size: size, scale: 2, chinese: true, dark: true);
      await _tap(t, find.textContaining('日期、优先级'));
      expect(find.text('开始日期'), findsOneWidget);
      expect(t.takeException(), isNull);
      await _tap(t, find.text('今天').first);
      await _tap(t, find.text('Weekend'));
      expect(t.takeException(), isNull);
    });
  }
}
