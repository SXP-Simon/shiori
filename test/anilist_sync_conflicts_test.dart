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
  }) {
    final media = AniListMediaInfo.fromGraphQl({
      ..._series,
      'mediaListEntry': creating ? null : _row,
    });
    final draft = AniListMediaListEntry.fromGraphQl({
      if (!creating) ..._row else ...{'mediaId': 22, 'id': 0},
      ...changes,
    });
    return app.saveAniListDraft(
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
