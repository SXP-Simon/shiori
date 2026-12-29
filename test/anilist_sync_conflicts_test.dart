import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/state/app_controller.dart';

import 'support/anilist_fixture.dart';
import 'support/credential_fixture.dart';

const _row = <String, dynamic>{
  'id': 90,
  'mediaId': 22,
  'userId': 13,
  'status': 'CURRENT',
  'progress': 6,
  'private': false,
  'notes': 'keep',
  'viewerScore': 3,
  'customLists': {'April': true},
  'advancedScores': <String, double>{},
};
const _series = <String, dynamic>{'id': 22, 'type': 'ANIME', 'episodes': 12};
const _book = <String, dynamic>{'id': 22, 'type': 'MANGA'};
const _item = AniListListItem(
  entryId: 90,
  mediaId: 22,
  title: 'Sky',
  status: AniListMediaStatus.current,
  progress: 6,
);

class _Reader {
  final f = AniListFixture();
  late final app = AppController(anilist: f.client);
  final written = <AniListJson>[];
  AniListJson? online = _row;
  String format = 'POINT_5';
  int total = 12;
  Completer<AniListJson>? gate;

  Future<void> boot() async {
    SharedPreferences.setMockInitialValues({});
    addTearDown(app.dispose);
    f.respond = (query, vars) {
      if (query.contains('SaveMediaListEntry')) {
        written.add(vars);
        online = {...?online, ...vars, 'id': 90, 'mediaId': 22};
        return {'SaveMediaListEntry': online};
      }
      if (query.contains('ProgressTarget') ||
          query.contains('CheckSavedEntry') ||
          query.contains('CheckNewEntry')) {
        if (gate != null) return gate!.future;
      }
      return {
        'Viewer': {
          'id': 13,
          'name': 'Reader',
          'mediaListOptions': {
            'scoreFormat': format,
            'animeList': {
              'customLists': ['April', 'May'],
            },
          },
        },
        'Media': {..._series, 'episodes': total, 'mediaListEntry': online},
        'MediaList': online,
      };
    };
    await app.bootstrap(fetchRemote: false);
    await app.connectAniListWithToken('sample');
    await app.setAniListPublicUpdates(true);
    await app.setAniListAutoSync(true);
  }

  Future<AniListMediaListEntry?> increment() => app.syncAniListProgress(
    mediaId: 22,
    episodeNumber: 7,
    incrementFrom: _item,
  );

  Future<AniListMediaListEntry?> auto() =>
      app.syncAniListProgress(mediaId: 22, episodeNumber: 7, automatic: true);

  Future<AniListMediaListEntry?> edit(
    AniListJson changes, {
    bool creating = false,
    AniListJson initial = _row,
    AniListJson title = _series,
  }) {
    final media = AniListMediaInfo.fromGraphQl({
      ...title,
      'mediaListEntry': creating ? null : initial,
    });
    final draft = AniListMediaListEntry.fromGraphQl({
      if (!creating) ...initial else ...{'mediaId': 22, 'id': 0},
      ...changes,
    });
    return app.saveAniListDraft(
      scoreFormat: 'POINT_5',
      media: media,
      original: media.mediaListEntry,
      draft: draft,
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(mockCredentials);

  test(
    'Quick increment stops if another device watched, paused, deleted or re-added the entry',
    () async {
      final c = _Reader();
      await c.boot();
      for (final row in <AniListJson?>[
        {..._row, 'private': true, 'progress': 8},
        {..._row, 'status': 'PAUSED'},
        {..._row, 'id': 91},
        null,
        {..._row, 'private': null},
        {..._row, 'mediaId': 21},
        {..._row, 'status': 'UNKNOWN'},
      ]) {
        c.online = row;
        await expectLater(c.increment(), throwsStateError);
      }
      c.online = _row;
      c.total = 6;
      await expectLater(c.increment(), throwsStateError);
      expect(c.written, isEmpty);
    },
  );

  for (final auto in [true, false]) {
    test(
      'Progress never sends a public override or upserts an existing entry (playback $auto)',
      () async {
        final c = _Reader();
        await c.boot();
        c.online = {..._row, 'private': true};
        await (auto ? c.auto() : c.increment());
        expect(c.written.single, {
          'entryId': 90,
          'progress': 7,
          'status': 'CURRENT',
          'private': true,
        });
        final b = _Reader();
        await b.boot();
        b.total = 7;
        await (auto ? b.auto() : b.increment());
        expect(b.written.single, {
          'entryId': 90,
          'progress': 7,
          'status': 'COMPLETED',
        });
      },
    );
  }

  test(
    'Auto-sync respects a removal, including when the next read returns no entry',
    () async {
      final c = _Reader();
      await c.boot();
      final session = c.app.aniListSession;
      session.recordDeletion(
        AniListMediaListEntry.fromGraphQl(_row),
        session.epoch,
      );
      c.online = null;
      expect(await c.auto(), isNull);
      expect(c.written, isEmpty);
      c.online = {..._row, 'id': 95, 'progress': 8};
      expect((await c.auto())?.id, 95);
      expect(c.written, isEmpty);
    },
  );

  test(
    'New-record saves refuse to overwrite a title added from another device',
    () async {
      final c = _Reader();
      await c.boot();
      c.online = {..._row, 'private': true};
      await expectLater(
        c.edit({'progress': 4}, creating: true),
        throwsStateError,
      );
      expect(c.written, isEmpty);
      c.online = null;
      await c.edit({'progress': 4}, creating: true);
      expect(c.written.single, {'id': 22, 'status': 'CURRENT', 'progress': 4});
    },
  );

  test(
    'Native ratings verify the actual scale even without advanced scoring',
    () async {
      final c = _Reader();
      await c.boot();
      c.format = 'POINT_100';
      await expectLater(c.edit({'viewerScore': 4}), throwsStateError);
      await expectLater(
        c.edit({
          'viewerScore': 4,
          'customLists': {'May': true},
        }),
        throwsStateError,
      );
      expect(c.written, isEmpty);
      c.format = 'POINT_5';
      await c.edit({'viewerScore': 4});
      expect(c.written.single, {'entryId': 90, 'viewerScore': 4});
    },
  );

  for (final (unit, field, title) in [
    ('episode', 'progress', _series),
    ('chapter', 'progress', _book),
    ('volume', 'progressVolumes', _book),
  ]) {
    final empty = {..._row, field: 0}, started = {..._row, field: 6};
    test('A partial check cannot authorize a $unit edit or reset', () async {
      final c = _Reader();
      await c.boot();
      for (final broken in [
        {..._row}..remove(field),
        for (final value in ['0', 0.0, -1, false]) {..._row, field: value},
      ]) {
        c.online = broken;
        await expectLater(
          c.edit({field: 1}, initial: empty, title: title),
          throwsStateError,
        );
        await expectLater(
          c.edit({field: 0}, initial: started, title: title),
          throwsStateError,
        );
      }
      c.online = {..._row, field: null};
      await expectLater(
        c.edit({field: 0}, initial: started, title: title),
        throwsStateError,
      );
      expect(c.written, isEmpty);
    });

    test(
      'Empty $unit counts can start at null or zero and notes stay independent',
      () async {
        for (final value in [null, 0]) {
          final c = _Reader()..online = {..._row, field: value};
          await c.boot();
          await c.edit({field: 1}, initial: empty, title: title);
          expect(c.written.single, {'entryId': 90, field: 1});
        }
        final c = _Reader()..online = ({..._row}..remove(field));
        await c.boot();
        await c.edit({'notes': 'new'}, initial: empty, title: title);
        expect(c.written.single, {'entryId': 90, 'notes': 'new'});
      },
    );
  }

  test(
    'A competing edit protects the changed field but leaves independent edits possible',
    () async {
      final c = _Reader();
      await c.boot();
      c.online = {
        ..._row,
        'notes': 'elsewhere',
        'startedAt': {'year': 2024},
        'private': true,
      };
      await expectLater(c.edit({'notes': 'here'}), throwsStateError);
      await expectLater(
        c.edit({
          'startedAt': {'year': 2025},
        }),
        throwsStateError,
      );
      expect(c.written, isEmpty);
      await c.edit({'priority': 8});
      expect(c.written.single, {'entryId': 90, 'priority': 8});
      expect(c.online!['private'], isTrue);
      expect(c.online!['notes'], 'elsewhere');
    },
  );

  test(
    'A private editor refuses a published entry and never shares unseen notes',
    () async {
      final c = _Reader();
      await c.boot();
      final private = {..._row, 'private': true};
      for (final current in [false, null]) {
        c.online = {..._row, 'private': current};
        await expectLater(
          c.edit({'notes': 'personal'}, initial: private),
          throwsStateError,
        );
      }
      c.online = {...private, 'notes': 'new sensitive text'};
      await expectLater(
        c.edit({'private': false}, initial: private),
        throwsStateError,
      );
      expect(c.written, isEmpty);
      c.online = private;
      final saved = await c.edit({'notes': 'personal'}, initial: private);
      expect(c.written.single, {
        'entryId': 90,
        'private': true,
        'notes': 'personal',
      });
      expect(saved?.isPrivate, isTrue);
    },
  );

  test(
    'Publication is explicit and an unchanged private draft makes no write',
    () async {
      final c = _Reader();
      await c.boot();
      final private = {..._row, 'private': true};
      c.online = private;
      await c.edit({}, initial: private);
      expect(c.written, isEmpty);
      await c.edit({'private': false}, initial: private);
      expect(c.written.single, {'entryId': 90, 'private': false});
    },
  );

  test(
    'Rejected or stale fields in a mutation receipt never count as a sync',
    () async {
      final c = _Reader();
      await c.boot();
      final respond = c.f.respond;
      c.f.respond = (query, vars) => query.contains('SaveMediaListEntry')
          ? {'SaveMediaListEntry': _row}
          : respond(query, vars);
      await expectLater(c.auto(), throwsStateError);
      await expectLater(c.increment(), throwsStateError);
      for (final change in <AniListJson>[
        {'progress': 8},
        {'notes': 'revised'},
        {'priority': 12},
        {'viewerScore': 4},
        {'repeat': 2},
        {
          'customLists': {'May': true},
        },
        {'hiddenFromStatusLists': true},
        {
          'startedAt': {'year': 2025},
        },
        {
          'completedAt': {'year': 2025},
        },
      ]) {
        await expectLater(c.edit(change), throwsStateError);
      }
      expect(
        c.f.calls.where(
          (e) => e.data['query'].toString().contains('SaveMediaListEntry'),
        ),
        hasLength(11),
      );
    },
  );

  for (final (title, field, change) in [
    (_series, 'progress', {'notes': 'new'}),
    (_book, 'progress', {'progressVolumes': 3}),
    (_book, 'progressVolumes', {'progress': 7}),
    (_book, 'progressVolumes', {'notes': 'new'}),
  ]) {
    test('Editing ${change.keys.single} cannot erase $field', () async {
      final initial = {..._row, if (title == _book) 'progressVolumes': 2};
      final c = _Reader()..online = initial;
      await c.boot();
      final revision = c.app.aniListSession.listRevision;
      final respond = c.f.respond;
      late AniListJson receipt;
      c.f.respond = (query, vars) => query.contains('SaveMediaListEntry')
          ? {
              'SaveMediaListEntry': {...receipt, ...vars},
            }
          : respond(query, vars);
      for (final partial in [
        {...initial}..remove(field),
        for (final invalid in [null, '0', -1, 0.0, false])
          {...initial, field: invalid},
      ]) {
        receipt = partial;
        await expectLater(
          c.edit(change, initial: initial, title: title),
          throwsStateError,
        );
        expect(c.app.aniListSession.listRevision, revision);
      }
      // A confirmed zero from another device is a real edit.
      receipt = {...initial, field: 0};
      final saved = await c.edit(change, initial: initial, title: title);
      expect(c.f.variables, {'entryId': 90, ...change});
      expect(field == 'progress' ? saved?.progress : saved?.progressVolumes, 0);
    });
  }

  test('A decimal volume receipt cannot confirm an integer reset', () async {
    const initial = {..._row, 'progressVolumes': 2};
    final c = _Reader()..online = initial;
    await c.boot();
    final revision = c.app.aniListSession.listRevision;
    final respond = c.f.respond;
    c.f.respond = (query, vars) => query.contains('SaveMediaListEntry')
        ? {
            'SaveMediaListEntry': {...initial, 'progressVolumes': 0.0},
          }
        : respond(query, vars);
    await expectLater(
      c.edit({'progressVolumes': 0}, initial: initial, title: _book),
      throwsStateError,
    );
    expect(c.app.aniListSession.listRevision, revision);
  });

  test(
    'A fresh preflight never joins an earlier suspended entry check',
    () async {
      final c = _Reader();
      await c.boot();
      final before = AniListMediaListEntry.fromGraphQl(_row);
      final gate = Completer<AniListJson>();
      final started = Completer<void>();
      final respond = c.f.respond;
      c.f.respond = (q, v) {
        if (!started.isCompleted && q.contains('CheckSavedEntry')) {
          started.complete();
          return gate.future;
        }
        return respond(q, v);
      };
      final first = c.app.anilist.fetchEntryOptions(
        token: 'sample',
        userId: 13,
        kind: AniListKind.anime,
        verify: before,
        draft: before,
        loadSettings: false,
      );
      await started.future;
      c.online = {..._row, 'notes': 'updated'};
      await expectLater(
        c.edit({'notes': 'new'}).timeout(const Duration(seconds: 2)),
        throwsStateError,
      );
      gate.complete({
        'Viewer': {'id': 13},
        'MediaList': _row,
      });
      await first;
      expect(c.written, isEmpty);
    },
  );

  test(
    'An ignored privacy request cannot be reported as a successful save',
    () async {
      final api = AniListFixture()
        ..respond = (_, _) => {'SaveMediaListEntry': _row};
      await expectLater(
        api.client.saveMediaListEntry(
          token: 'test',
          mediaId: 22,
          isPrivate: true,
          original: AniListMediaListEntry.fromGraphQl(_row),
        ),
        throwsStateError,
      );
    },
  );

  test(
    'Disconnect while validating a write suppresses the pending mutation',
    () async {
      for (final quick in [true, false]) {
        final c = _Reader();
        await c.boot();
        c.gate = Completer();
        final work = quick ? c.increment() : c.edit({'priority': 5});
        await Future<void>.delayed(Duration.zero);
        await c.app.disconnectAniList();
        c.gate!.complete({
          'Viewer': {'id': 13},
          'Media': {..._series, 'mediaListEntry': _row},
          'MediaList': _row,
        });
        expect(await work, isNull);
        expect(c.written, isEmpty);
      }
    },
  );
}
