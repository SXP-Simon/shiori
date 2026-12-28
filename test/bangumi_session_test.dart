import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/data/bangumi/bangumi_store.dart';
import 'package:shiori/state/bangumi_session.dart';

import 'support/credential_fixture.dart';

const _a = 'first-fake-token', _b = 'second-fake-token';
const _alice = BangumiUser(id: 1, username: 'alice', nickname: 'Alice');
const _bob = BangumiUser(id: 2, username: 'bob', nickname: 'Bob');
const _series = BangumiSubject(id: 15, name: 'Example', eps: 3);
const _plan = BangumiEntry(subject: _series, status: BangumiStatus.wish);
const _watch = BangumiEntry(subject: _series, status: BangumiStatus.watching);
const _first = BangumiEpisode(id: 101, subjectId: 15, sort: 1, ep: 1);
const _second = BangumiEpisode(id: 102, subjectId: 15, sort: 2, ep: 2);
const _special = BangumiEpisode(id: 201, subjectId: 15, sort: 1, type: 1);
const _book = BangumiSubject(id: 99, type: 1, name: 'Novel');
const _read = BangumiEntry(subject: _book, rate: 7);
const _watched = BangumiEpisodeState.watched;

class _Server extends BangumiClient {
  BangumiUser? owner;
  final shelves = <int, Map<int, BangumiEntry>>{};
  final marks = <int, Map<int, Map<int, BangumiEpisodeState>>>{};
  final writes = <(int, int, BangumiJson)>[];
  final reads = <int>[];
  bool offline = false;
  bool reject = false;
  bool loseResponse = false;
  bool failEpisodeRead = false;
  int meCalls = 0, perPage = 100;
  int episodeReads = 0;
  final started = Completer<void>();
  Completer<void>? blockWrite, blockRead, blockLogin, blockEpisodes, blockPage;
  Map<int, BangumiEntry> records(int id) => shelves[id] ??= {};
  Map<int, BangumiEpisodeState> states(int user, int id) =>
      (marks[user] ??= {})[id] ??= {};
  Future<void> _pause(Completer<void>? lock) async {
    if (lock == null) return;
    if (!started.isCompleted) started.complete();
    await lock.future;
  }

  void _check() {
    if (offline) throw BangumiError('离线', 'Offline');
    if (reject) {
      onUnauthorized?.call();
      throw BangumiError('过期', 'Expired', status: 401);
    }
  }

  @override
  void bind(BangumiUser? viewer, String token) {
    super.bind(viewer, token);
    owner = viewer;
  }

  @override
  Future<BangumiUser> me({String? verifying}) async {
    meCalls++;
    if (verifying == _a) await _pause(blockLogin);
    if (verifying == null) {
      _check();
      return owner!;
    }
    return switch (verifying) {
      _a => _alice,
      _b => _bob,
      _ => throw BangumiError('无效', 'Invalid', status: 401),
    };
  }

  @override
  Future<BangumiEntry?> collection(int subjectId) async {
    _check();
    final result = records(owner!.id)[subjectId];
    await _pause(blockRead);
    return result;
  }

  @override
  Future<BangumiPage<BangumiEntry>> collections(
    String username, {
    BangumiStatus? status,
    int type = 2,
    int offset = 0,
    int limit = 24,
  }) async {
    _check();
    reads.add(type);
    await _pause(blockPage);
    final data = records(
      owner!.id,
    ).values.where((e) => e.subject.type == type).toList();
    return BangumiPage(
      items: data.skip(offset).take(perPage).toList(),
      total: data.length,
      limit: perPage,
      offset: offset,
    );
  }

  @override
  Future<Map<int, BangumiEpisodeState>> episodeStates(int subjectId) async {
    _check();
    episodeReads++;
    if (failEpisodeRead) throw BangumiError('离线', 'Offline');
    final result = Map.of(states(owner!.id, subjectId));
    await _pause(blockEpisodes);
    return result;
  }

  @override
  Future<void> saveCollection(
    int subjectId,
    BangumiJson changes, {
    required bool create,
    BangumiSubject? book,
  }) async {
    _check();
    if (changes.containsKey('ep_status') || changes.containsKey('vol_status')) {
      expect((book?.type, book?.id), (1, subjectId));
    }
    final id = owner!.id;
    final rows = records(id);
    final old =
        rows[subjectId] ??
        BangumiEntry(subject: subjectId == 15 ? _series : _book);
    if (create == rows.containsKey(subjectId)) {
      throw StateError('Wrong operation');
    }
    writes.add((id, subjectId, changes));
    await _pause(blockWrite);
    rows[subjectId] = BangumiEntry.fromJson({...old.toJson(), ...changes});
    if (loseResponse) throw BangumiError('超时', 'Timeout');
  }

  @override
  Future<void> saveEpisodes(
    int subjectId,
    List<int> ids,
    BangumiEpisodeState state,
  ) async {
    _check();
    final id = owner!.id;
    final rows = records(id);
    if (!rows.containsKey(subjectId)) throw StateError('Missing subject');
    writes.add((id, subjectId, {'episode_id': ids, 'type': state.code}));
    await _pause(blockWrite);
    final updated = states(id, subjectId);
    for (final episodeId in ids) {
      updated[episodeId] = state;
    }
    rows[subjectId] = rows[subjectId]!.copyWith(
      progress: [101, 102, 103].where((ep) => updated[ep] == _watched).length,
    );
    if (loseResponse) throw BangumiError('超时', 'Timeout');
  }
}

class _Unwritable extends BangumiStore {
  bool fail = true;
  @override
  Future<void> save(int? accountId, BangumiJson data) => fail
      ? Future.error(StateError('Disk full'))
      : super.save(accountId, data);
}

Future<BangumiSession> _session(
  _Server server, {
  BangumiStore? store,
  bool automatic = false,
}) async {
  final session = BangumiSession(client: server, store: store);
  await session.bootstrap(fetchRemote: false);
  if (automatic != session.autoSync) await session.setAutoSync(automatic);
  addTearDown(session.dispose);
  return session;
}

Future<void> _idle(BangumiSession session) async {
  for (var i = 0; i < 80 && session.syncing; i++) {
    await Future<void>.delayed(Duration.zero);
  }
  expect(session.syncing, isFalse);
}

void main() {
  setUp(mockCredentials);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test(
    'A guest tracks episodes and specials offline without a credential or account',
    () async {
      final api = _Server()..offline = true;
      final session = await _session(api, automatic: true);
      await session.markWatched(_series, _first);
      await session.markWatched(_series, _first);
      await session.setEpisodes(_series, [
        _second,
        _special,
        _special,
      ], _watched);
      expect(session.entry(15)!.progress, 2);
      expect(session.pendingCount, 0);
      await session.setEpisode(_series, _first, BangumiEpisodeState.none);
      expect(session.entry(15)!.progress, 1);
      final restored = await _session(_Server(), automatic: true);
      expect(restored.entry(15)!.progress, 1);
      expect(restored.episodeState(102), _watched);
      expect(restored.episodeState(201), _watched);
      expect(restored.episodeState(101), BangumiEpisodeState.none);
      await restored.removeLocal(15);
      expect(restored.entries, isEmpty);
      expect(restored.episodeState(102), BangumiEpisodeState.none);
      expect(api.meCalls, 0);
      expect(api.writes, isEmpty);
    },
  );

  test(
    'Account verification, device protection and storage binding isolate data',
    () async {
      final api = _Server();
      final session = await _session(api);
      await session.save(_plan);
      await session.login(_a);
      expect(session.viewer!.id, 1);
      expect(session.entries, isEmpty);
      await session.save(_watch);
      final prefs = await SharedPreferences.getInstance();
      final snapshot = jsonEncode({
        for (final k in prefs.getKeys()) k: prefs.get(k),
      });
      expect(snapshot, isNot(contains(_a)));
      expect(snapshot, isNot(contains(_alice.username)));
      final restored = await _session(_Server());
      expect(restored.viewer!.id, 1);
      expect(restored.entry(15)!.status, BangumiStatus.watching);
      await restored.login(_b);
      expect(restored.viewer!.id, 2);
      expect(restored.entries, isEmpty);
      await restored.logout();
      expect(restored.entry(15)!.status, BangumiStatus.wish);
      await restored.login(_a);
      expect(restored.pendingCount, 1);
      await restored.logout(forget: true);
      await restored.login(_a);
      expect(restored.entries, isEmpty);
      expect(await restored.localEntries(), hasLength(1));
    },
  );

  test(
    'Device credential failure does not downgrade to plain text or erase an existing login',
    () async {
      final session = await _session(_Server());
      await session.login(_a);
      final prefs = await SharedPreferences.getInstance();
      const key = 'shiori_bangumi_v1_credential';
      final encrypted = prefs.getString(key);
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        credentialChannel,
        (_) async => throw PlatformException(code: 'locked'),
      );
      await expectLater(session.login(_b), throwsStateError);
      expect(session.viewer!.id, 1);
      expect(prefs.getString(key), encrypted);
      final fresh = await _session(_Server());
      expect(fresh.viewer, isNull);
      expect(fresh.storageUnavailable, isTrue);
      expect(prefs.getString(key), encrypted);
    },
  );

  test(
    'Exchanging the two services’ encrypted payloads cannot establish a session',
    () async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        credentialChannel,
        (_) async => utf8.encode(jsonEncode({'viewer': 1, 'token': _a})),
      );
      await expectLater(BangumiAccount.restore('AA=='), throwsStateError);
    },
  );

  test(
    'Raw headers, links, whitespace and excessive input are refused before any request',
    () async {
      final api = _Server();
      final session = await _session(api);
      for (final bad in [
        '',
        'Bearer $_a',
        'https://bgm.tv/?token=$_a',
        'bad\\nheader',
        'A' * 5000,
      ]) {
        await expectLater(session.login(bad), throwsArgumentError);
      }
      expect(api.meCalls, 0);
    },
  );

  test(
    'A canceled login or older account response cannot replace a newer login',
    () async {
      final api = _Server()..blockLogin = Completer<void>();
      final session = await _session(api);
      final first = session.login(_a);
      await api.started.future;
      await session.login(_b);
      final epoch = session.epoch;
      api.blockLogin!.complete();
      await first;
      expect(session.epoch, epoch);
      expect(session.viewer!.id, 2);
      await session.login(_a, isActive: () => false);
      expect(session.viewer!.id, 2);
    },
  );

  test('A failed local transaction cannot trigger a remote write', () async {
    final api = _Server();
    final session = await _session(api, store: _Unwritable());
    await session.login(_a);
    await expectLater(session.save(_watch), throwsStateError);
    expect(session.entries, isEmpty);
    expect(session.pendingCount, 0);
    expect(api.writes, isEmpty);
  });

  test(
    'An existing edit stays queued if storage fails just before dispatch',
    () async {
      final api = _Server();
      api.records(1)[15] = _watch;
      final store = _Unwritable()..fail = false;
      final session = await _session(api, store: store);
      await session.login(_a);
      await session.refresh();
      await session.save(_watch.copyWith(rate: 6));
      store.fail = true;
      await session.refresh();
      expect(api.writes, isEmpty);
      expect(session.pendingCount, 1);
      expect(session.entry(15)?.rate, 6);
      store.fail = false;
      await session.refresh();
      expect(api.writes.single.$3, {'rate': 6});
      expect(session.pendingCount, 0);
    },
  );

  test(
    'Guest import is explicit, private and skips titles already on the server',
    () async {
      final api = _Server();
      final session = await _session(api);
      await session.markWatched(_series, _first);
      await session.save(_read);
      api.records(1)[99] = _read.copyWith(rate: 4);
      await session.login(_a);
      expect(session.pendingCount, 0);
      expect(await session.importLocal({15, 99}), 1);
      expect(session.entry(15)!.isPrivate, isTrue);
      expect(session.pendingCount, 1);
      expect(api.writes, isEmpty);
      await session.refresh();
      expect(api.records(1)[15]!.isPrivate, isTrue);
      expect(api.records(1)[99]!.rate, 4);
      expect(api.states(1, 15)[101], _watched);
      await session.logout();
      expect(session.entry(99)!.rate, 7);
      expect(session.episodeState(101), _watched);
    },
  );

  test(
    'Automatic playback updates only an existing animation, never an unknown account title',
    () async {
      final api = _Server();
      final session = await _session(api);
      await session.login(_a);
      await session.markWatched(_series, _first);
      await session.markWatched(_book, _first);
      expect(session.entries, isEmpty);
      await expectLater(
        session.setEpisode(_book, _first, _watched),
        throwsArgumentError,
      );
      await expectLater(
        session.setEpisode(
          _series,
          const BangumiEpisode(id: 8, subjectId: 16),
          _watched,
        ),
        throwsArgumentError,
      );
      await session.save(_watch);
      await session.markWatched(_series, _first);
      expect(session.pendingCount, 1);
      await session.refresh();
      expect(api.writes, hasLength(2));
      expect(api.writes.first.$3, containsPair('type', 3));
      expect(api.writes.first.$3.containsKey('ep_status'), isFalse);
      expect(api.writes.last.$3, {
        'type': 2,
        'episode_id': [101],
      });
    },
  );

  test(
    'Guest editing validates ratings, tags, comments and stale forms',
    () async {
      final session = await _session(_Server());
      for (final bad in [
        _plan.copyWith(rate: 6),
        _watch.copyWith(rate: 11),
        _watch.copyWith(tags: ['a']),
        _watch.copyWith(tags: ['x y']),
        _watch.copyWith(tags: ['<x>']),
        _watch.copyWith(comment: '猫' * 381),
      ]) {
        await expectLater(session.save(bad), throwsArgumentError);
      }
      await session.save(
        _watch.copyWith(rate: 8, tags: ['旅行', 'TV'], comment: '猫' * 380),
      );
      expect(session.entry(15)!.tags, ['旅行', 'TV']);
      await expectLater(
        session.save(_watch, expected: _plan),
        throwsStateError,
      );
      await expectLater(
        session.save(_watch, expected: null, verify: true),
        throwsStateError,
      );
      expect(session.entry(15)!.rate, 8);
    },
  );

  test(
    'Paused sync, restart and explicit retry preserve the latest local draft',
    () async {
      final api = _Server();
      final session = await _session(api);
      await session.login(_a);
      await session.save(_plan);
      await session.save(_watch.copyWith(rate: 8, comment: '本机'));
      await session.setEpisodes(_series, [_first, _second], _watched);
      await session.setEpisode(_series, _special, BangumiEpisodeState.wish);
      await session.loadCollection(2);
      expect(api.writes, isEmpty);
      expect(session.pendingCount, 1);
      api.offline = true;
      await session.refresh();
      expect(session.lastError, isNotNull);
      final backend = _Server();
      final restored = await _session(backend);
      expect(restored.entry(15)!.comment, '本机');
      expect(restored.pendingCount, 1);
      await restored.refresh();
      expect(restored.pendingCount, 0);
      expect(backend.writes, hasLength(3));
      expect(backend.writes.map((r) => r.$3['type']), [3, 1, 2]);
      expect(backend.writes.last.$3['episode_id'], [101, 102]);
      expect(backend.states(1, 15)[201], BangumiEpisodeState.wish);
      expect(restored.entry(15)!.progress, 2);
    },
  );

  test(
    'A timed-out write already accepted by Bangumi is not submitted twice',
    () async {
      final api = _Server();
      final session = await _session(api);
      await session.login(_a);
      await session.save(_watch);
      api.loseResponse = true;
      await session.refresh();
      expect(session.pendingCount, 1);
      expect(api.writes, hasLength(1));
      api.loseResponse = false;
      await session.refresh();
      expect(api.writes, hasLength(1));
      expect(session.pendingCount, 0);
      await session.setEpisode(_series, _first, _watched);
      api.loseResponse = true;
      await session.refresh();
      api.loseResponse = false;
      await session.refresh();
      expect(api.writes, hasLength(2));
      expect(session.pendingCount, 0);
    },
  );

  test(
    'A cleared draft survives a lost response and restart without retaining the erased text',
    () async {
      final api = _Server();
      api.records(1)[15] = _watch;
      final session = await _session(api);
      await session.login(_a);
      await session.refresh();
      const removed = 'This comment was sent by mistake';
      await session.save(
        _watch.copyWith(comment: removed, tags: ['travel'], rate: 9),
      );
      api.loseResponse = true;
      await session.refresh();
      expect(api.records(1)[15]?.comment, removed);
      expect(session.pendingCount, 1);
      await session.save(_watch);
      await session.setEpisode(_series, _first, _watched);
      final prefs = await SharedPreferences.getInstance();
      final shelf = prefs.getString('shiori_bangumi_v1_shelf_1')!;
      expect(shelf, isNot(contains(removed)));
      expect(shelf, isNot(contains(_a)));

      final backend = _Server();
      backend.records(1)[15] = api.records(1)[15]!.copyWith(isPrivate: true);
      final restored = await _session(backend);
      await restored.refresh();
      expect(restored.entry(15)?.comment, isEmpty);
      expect(restored.pendingCount, 1);
      expect(restored.conflicts, {15});
      expect(backend.writes, isEmpty);
      final review = await restored.compare(15);
      await restored.resolve(
        15,
        keepLocal: true,
        expected: review.remote,
        expectedEpisodes: review.remoteStates,
        verify: true,
      );
      expect(backend.writes.first.$3, {'comment': '', 'tags': [], 'rate': 0});
      expect(backend.records(1)[15]?.comment, isEmpty);
      expect(backend.records(1)[15]?.isPrivate, isTrue);
      expect(backend.states(1, 15)[101], _watched);
      expect(restored.pendingCount, 0);
    },
  );

  test(
    'An interrupted write is remembered only by the account that sent it',
    () async {
      final api = _Server();
      api.records(1)[15] = _watch;
      final session = await _session(api);
      await session.login(_a);
      await session.refresh();
      api.blockWrite = Completer<void>();
      await session.save(_watch.copyWith(rate: 5));
      final upload = session.refresh();
      await api.started.future;
      await session.login(_b);
      api.blockWrite!.complete();
      await upload;
      expect(session.pendingCount, 0);
      expect(api.records(2), isEmpty);
      expect(api.records(1)[15]?.rate, 5);
      await session.login(_a);
      await session.save(_watch);
      await session.refresh();
      expect(session.conflicts, {15});
      expect(session.entry(15)?.rate, 0);
      await session.resolve(15, keepLocal: false);
      expect(session.entry(15)?.rate, 5);
      expect(api.writes, hasLength(1));
    },
  );

  test(
    'Reverting edits never dispatched lets unrelated cloud changes through',
    () async {
      final api = _Server();
      api.records(1)[15] = _watch;
      final session = await _session(api);
      await session.login(_a);
      await session.refresh();
      await session.save(_watch.copyWith(comment: 'Local only'));
      await session.save(_watch);
      api.records(1)[15] = _watch.copyWith(comment: 'Website');
      await session.refresh();
      expect(session.entry(15)?.comment, 'Website');
      expect(session.conflicts, isEmpty);
      expect(api.writes, isEmpty);
    },
  );

  test(
    'Changing one book counter does not roll back an independent edit',
    () async {
      final api = _Server();
      api.records(1)[99] = _read.copyWith(
        progress: 12,
        volumeProgress: 1,
        isPrivate: true,
      );
      final session = await _session(api);
      await session.login(_a);
      await session.loadCollection(1);
      final original = session.entry(99)!;
      await session.save(original, expected: original, chaptersRead: 13);
      api.records(1)[99] = original.copyWith(
        volumeProgress: 2,
        comment: 'From the web',
      );
      await session.refresh();
      expect(api.writes.single.$3, {'ep_status': 13});
      final saved = session.entry(99)!;
      expect((saved.progress, saved.volumeProgress), (13, 2));
      expect(saved.comment, 'From the web');
      expect(saved.isPrivate, isTrue);
      await session.save(saved, volumesRead: 0);
      await session.refresh();
      expect(api.writes.last.$3, {'vol_status': 0});
      expect(session.entry(99)!.volumeProgress, 0);
      await session.save(saved.copyWith(rate: 9));
      await session.refresh();
      expect(api.writes.last.$3, {'rate': 9});
      expect(api.records(1)[99]!.volumeProgress, 0);
      expect(api.episodeReads, 0);
    },
  );

  test(
    'Chapter and volume conflicts need separate review, including new remote changes',
    () async {
      final api = _Server();
      api.records(1)[99] = _read.copyWith(progress: 12, volumeProgress: 1);
      final session = await _session(api);
      await session.login(_a);
      await session.refresh(type: 1);
      await session.save(session.entry(99)!, volumesRead: 2);
      final web = api.records(1)[99] = _read.copyWith(
        progress: 13,
        volumeProgress: 3,
      );
      await session.refresh();
      expect(api.writes, isEmpty);
      expect(session.conflicts, {99});
      api.records(1)[99] = web.copyWith(volumeProgress: 4);
      await expectLater(
        session.resolve(99, keepLocal: true, expected: web, verify: true),
        throwsStateError,
      );
      expect(api.writes, isEmpty);
      await session.resolve(
        99,
        keepLocal: true,
        expected: api.records(1)[99],
        verify: true,
      );
      expect(api.writes.single.$3, {'vol_status': 2});
      expect(api.records(1)[99]!.progress, 13);
      expect(session.entry(99)!.progress, 13);
      await session.save(session.entry(99)!, chaptersRead: 17);
      api.records(1)[99] = web.copyWith(progress: 18);
      await session.refresh();
      expect(session.conflicts, {99});
      await session.resolve(99, keepLocal: false);
      expect(
        (session.entry(99)!.progress, session.entry(99)!.volumeProgress),
        (18, 3),
      );
      expect(api.writes, hasLength(1));
      expect(api.episodeReads, 0);
    },
  );

  test(
    'An acknowledged chapter edit keeps a newer volume draft and a web-only comment',
    () async {
      final api = _Server();
      api.records(1)[99] = _read.copyWith(progress: 3, volumeProgress: 1);
      final session = await _session(api);
      await session.login(_a);
      await session.refresh(type: 1);
      await session.save(_read, chaptersRead: 4);
      api.records(1)[99] = api.records(1)[99]!.copyWith(comment: 'remote');
      api.blockWrite = Completer<void>();
      final pending = session.refresh();
      await api.started.future;
      await session.save(session.entry(99)!, volumesRead: 2);
      api.blockWrite!.complete();
      await pending;
      await session.refresh();
      expect(api.writes.map((e) => e.$3), [
        {'ep_status': 4},
        {'vol_status': 2},
      ]);
      final row = api.records(1)[99]!;
      expect((row.progress, row.volumeProgress, row.comment), (4, 2, 'remote'));
      expect(session.entry(99)!.comment, 'remote');
    },
  );

  test(
    'A lost response and restart do not duplicate a reading update',
    () async {
      final api = _Server();
      api.records(1)[99] = _read.copyWith(progress: 8, volumeProgress: 2);
      final session = await _session(api);
      await session.login(_a);
      await session.loadCollection(1);
      api.loseResponse = true;
      await session.save(session.entry(99)!, chaptersRead: 9, volumesRead: 3);
      await session.refresh();
      expect(api.writes.single.$3, {'ep_status': 9, 'vol_status': 3});
      expect(session.pendingCount, 1);
      api.loseResponse = false;
      final restored = await _session(api);
      await restored.refresh();
      expect(api.writes, hasLength(1));
      expect(restored.pendingCount, 0);
      expect(restored.entry(99)!.volumeProgress, 3);
    },
  );

  test(
    'Book counters stay private offline until a user imports them',
    () async {
      final api = _Server();
      final session = await _session(api);
      await session.save(_read, chaptersRead: 4, volumesRead: 1);
      expect(session.entry(99)!.progress, 4);
      expect(api.writes, isEmpty);
      await session.login(_a);
      expect(session.entry(99), isNull);
      expect(await session.importLocal({99}), 1);
      await session.refresh();
      expect(api.writes.single.$3, containsPair('private', true));
      expect(api.writes.single.$3, containsPair('vol_status', 1));
      expect(api.writes.single.$3, containsPair('ep_status', 4));
      expect(api.episodeReads, 0);
      await session.login(_b);
      expect(session.entry(99), isNull);
      await session.save(_read);
      await session.refresh();
      expect(api.writes.last.$3.containsKey('ep_status'), isFalse);
      expect(api.writes.last.$3.containsKey('vol_status'), isFalse);
    },
  );

  test(
    'Old counters, invalid counts and the wrong media type cannot be published',
    () async {
      final api = _Server();
      final session = await _session(api);
      await session.login(_a);
      await expectLater(
        session.save(_plan, volumesRead: 1),
        throwsArgumentError,
      );
      await expectLater(
        session.save(_watch, chaptersRead: 0),
        throwsArgumentError,
      );
      await expectLater(
        session.save(_read, chaptersRead: -1),
        throwsArgumentError,
      );
      await expectLater(
        session.save(_read, volumesRead: 0x80000000),
        throwsArgumentError,
      );
      expect(session.pendingCount, 0);
      api.records(1)[99] = _read.copyWith(progress: 1, volumeProgress: 4);
      await session.loadCollection(1);
      final stale = session.entry(99)!;
      await session.save(stale, volumesRead: 6);
      await expectLater(
        session.save(stale, expected: stale, volumesRead: 5),
        throwsStateError,
      );
      await session.save(stale, expected: stale, chaptersRead: 8);
      expect(session.entry(99)!.volumeProgress, 6);
      api.records(1)[99] = _watch.copyWith(
        subject: const BangumiSubject(id: 99),
      );
      await session.refresh();
      expect(session.lastError, isNotNull);
      expect(api.writes, isEmpty);
      expect(session.pending(99), isTrue);
      expect(api.episodeReads, 0);
    },
  );

  test(
    'Sparse writes retain unrelated website edits and detect real conflicts',
    () async {
      final api = _Server();
      api.records(1)[15] = _watch.copyWith(comment: 'Original', rate: 5);
      final session = await _session(api);
      await session.login(_a);
      await session.refresh();
      await session.save(session.entry(15)!.copyWith(comment: 'Edited'));
      api.records(1)[15] = api.records(1)[15]!.copyWith(rate: 8);
      await session.refresh();
      expect(api.writes.single.$3, {'comment': 'Edited'});
      expect(session.entry(15)!.rate, 8);
      await session.save(session.entry(15)!.copyWith(comment: 'Local'));
      api.records(1)[15] = api.records(1)[15]!.copyWith(comment: 'Browser');
      await session.refresh();
      expect(api.writes, hasLength(1));
      expect(session.conflicts, {15});
      expect(session.entry(15)!.comment, 'Local');
      await session.resolve(15, keepLocal: true);
      expect(session.conflicts, isEmpty);
      expect(api.records(1)[15]!.comment, 'Local');
      expect(session.pendingCount, 0);
    },
  );

  test(
    'Conflict resolution checks what the user saw and only submits that title',
    () async {
      final api = _Server();
      final session = await _session(api);
      await session.login(_a);
      await session.save(_watch);
      await session.save(_read);
      api.records(1)[15] = _watch.copyWith(rate: 4);
      await expectLater(
        session.resolve(15, keepLocal: true, expected: _plan, verify: true),
        throwsStateError,
      );
      await session.resolve(
        15,
        keepLocal: true,
        expected: api.records(1)[15],
        verify: true,
      );
      expect(api.writes.single.$2, 15);
      expect(session.pendingCount, 1);
      await session.resolve(99, keepLocal: false);
      expect(session.entry(99), isNull);
    },
  );

  test(
    'A remote privacy change or a conflicting episode update is never overwritten silently',
    () async {
      final api = _Server();
      api.records(1)[15] = _watch.copyWith(isPrivate: true);
      final session = await _session(api);
      await session.login(_a);
      await session.refresh();
      await session.save(session.entry(15)!.copyWith(comment: 'Secret'));
      api.records(1)[15] = _watch;
      await session.refresh();
      expect(session.conflicts, {15});
      expect(api.writes, isEmpty);
      await session.resolve(15, keepLocal: false);
      expect(session.entry(15)!.comment, isEmpty);
      await session.setEpisode(_series, _first, _watched);
      api.states(1, 15)[101] = BangumiEpisodeState.dropped;
      await session.refresh();
      expect(api.writes, isEmpty);
      await session.resolve(15, keepLocal: false);
      expect(session.episodeState(101), BangumiEpisodeState.dropped);
    },
  );

  test(
    'A pending write from one user does not migrate when another signs in',
    () async {
      final api = _Server()..blockRead = Completer<void>();
      final session = await _session(api);
      await session.login(_a);
      await session.save(_watch);
      final sync = session.refresh();
      await api.started.future;
      await session.login(_b);
      api.blockRead!.complete();
      await sync;
      expect(session.viewer!.id, 2);
      expect(session.entries, isEmpty);
      expect(session.pendingCount, 0);
      expect(api.writes, isEmpty);
      await session.login(_a);
      expect(session.pendingCount, 1);
      await session.refresh();
      expect(api.writes.single.$1, 1);
    },
  );

  test(
    'An older acknowledged write never discards a second edit made in flight',
    () async {
      final api = _Server()..blockWrite = Completer<void>();
      final session = await _session(api, automatic: true);
      await session.login(_a);
      await _idle(session);
      await session.save(_watch.copyWith(rate: 4));
      await api.started.future;
      await session.save(_watch.copyWith(rate: 9));
      api.blockWrite!.complete();
      await _idle(session);
      expect(session.entry(15)!.rate, 9);
      expect(api.records(1)[15]!.rate, 9);
      expect(api.writes.map((v) => v.$3['rate']), [4, 9]);
      expect(session.pendingCount, 0);
    },
  );

  test(
    'An expired credential keeps the local queue until the account reconnects',
    () async {
      final api = _Server();
      final session = await _session(api);
      await session.login(_a);
      await session.save(_watch);
      api.reject = true;
      await session.refresh();
      expect(session.authorizationExpired, isTrue);
      expect(session.authenticated, isFalse);
      expect(session.pendingCount, 1);
      api.reject = false;
      await session.login(_a);
      await session.refresh();
      expect(session.authenticated, isTrue);
      expect(api.writes.single.$1, 1);
    },
  );

  test(
    'Per-type pagination does not prune other types or unpublished edits',
    () async {
      final api = _Server()..perPage = 1;
      api.records(1).addAll({
        15: _watch,
        99: _read,
        16: const BangumiEntry(
          subject: BangumiSubject(id: 16, name: 'Series II'),
        ),
      });
      final session = await _session(api);
      await session.login(_a);
      await session.refresh();
      expect(api.reads, [2]);
      expect(session.hasMore, isTrue);
      expect(session.entriesFor(2), hasLength(1));
      await session.loadCollection(1);
      expect(session.hasMoreFor(1), isFalse);
      expect(session.loadedFor(1), isTrue);
      expect(session.entry(99)!.rate, 7);
      await session.loadMore();
      expect(session.hasMore, isFalse);
      expect(session.entriesFor(2), hasLength(2));
      await session.save(_read.copyWith(rate: 8));
      api.records(1).remove(16);
      await session.loadCollection(2);
      await session.loadCollection(1);
      expect(session.entry(99)!.rate, 8);
      expect(session.entry(16), isNull);
      expect(api.writes, isEmpty);
      expect(api.episodeReads, 0);
    },
  );

  test(
    'Explicit detail refresh reads episode marks while paused without sending drafts',
    () async {
      final api = _Server();
      api.records(1)[15] = _watch.copyWith(progress: 1);
      api.states(1, 15)[101] = _watched;
      final session = await _session(api);
      await session.login(_a);
      await session.save(_read);
      await session.refreshSubject(15);
      expect(session.hasEpisodeHistory(15), isFalse);
      expect(api.episodeReads, 0);
      await session.refreshSubject(15, manual: true);
      expect(session.episodeState(101), _watched);
      await session.setEpisode(_series, _first, BangumiEpisodeState.none);
      await session.refreshSubject(15, manual: true);
      expect(session.episodeState(101), BangumiEpisodeState.none);
      expect(api.episodeReads, 1);
      expect(session.pendingCount, 2);
      expect(api.writes, isEmpty);
    },
  );

  test(
    'Sync now refreshes changed marks after browsing and restarting with auto-sync off',
    () async {
      final api = _Server();
      api.records(1)[15] = _watch;
      final session = await _session(api);
      await session.login(_a);
      await session.refresh();
      expect(api.episodeReads, 0);
      api.records(1)[15] = _watch.copyWith(progress: 1, updatedAt: 10);
      api.states(1, 15)[101] = _watched;
      await session.refresh();
      expect(session.entry(15)?.progress, 1);
      expect(session.episodeState(101), _watched);
      expect(api.episodeReads, 1);
      api.records(1)[15] = _watch.copyWith(progress: 1, updatedAt: 20);
      api.states(1, 15)
        ..remove(101)
        ..[102] = _watched;
      expect(session.hasEpisodeHistory(15), isTrue);
      await session.loadCollection(2);
      expect(session.hasEpisodeHistory(15), isFalse);
      expect(api.episodeReads, 1);
      final restored = await _session(api);
      expect(restored.hasEpisodeHistory(15), isFalse);
      await restored.refresh();
      expect(restored.hasEpisodeHistory(15), isTrue);
      expect(restored.episodeState(101), BangumiEpisodeState.none);
      expect(restored.episodeState(102), _watched);
      await restored.refresh();
      expect(api.episodeReads, 2);
      expect(api.writes, isEmpty);
    },
  );

  test(
    'A failed episode request keeps the last good snapshot and can be retried',
    () async {
      final api = _Server();
      api.records(1)[15] = _watch.copyWith(progress: 1);
      api.states(1, 15)[101] = _watched;
      final session = await _session(api);
      await session.login(_a);
      await session.refreshSubject(15, manual: true);
      api.records(1)[15] = _watch;
      api.states(1, 15).clear();
      api.failEpisodeRead = true;
      await session.refresh();
      expect(session.lastError, isNotNull);
      expect(session.episodeState(101), _watched);
      api.failEpisodeRead = false;
      await session.refresh();
      expect(session.lastError, isNull);
      expect(session.episodeState(101), BangumiEpisodeState.none);
      expect(api.writes, isEmpty);
    },
  );

  test(
    'An episode refresh finishing late cannot discard a paused edit',
    () async {
      final api = _Server();
      api.records(1)[15] = _watch;
      final session = await _session(api);
      await session.login(_a);
      await session.refresh();
      api.records(1)[15] = _watch.copyWith(progress: 1);
      api.states(1, 15)[101] = _watched;
      api.blockEpisodes = Completer<void>();
      final sync = session.refresh();
      await api.started.future;
      await session.setEpisode(_series, _first, BangumiEpisodeState.dropped);
      api.blockEpisodes!.complete();
      await sync;
      expect(session.episodeState(101), BangumiEpisodeState.dropped);
      expect(session.pendingCount, 1);
      expect(api.writes, isEmpty);
    },
  );

  testWidgets(
    'Browsing a library page does not cancel an automatic upload retry',
    (tester) async {
      final api = _Server();
      final session = await _session(api, automatic: true);
      await session.login(_a);
      await tester.pump();
      api.offline = true;
      await session.save(_watch);
      await tester.pump();
      expect(session.pendingCount, 1);
      expect(session.lastError, isNotNull);
      api.offline = false;
      await session.loadCollection(1);
      expect(api.writes, isEmpty);
      await tester.pump(const Duration(seconds: 11));
      expect(api.writes, hasLength(1));
      expect(session.pendingCount, 0);
    },
  );

  testWidgets(
    'Resolving one title keeps the scheduled upload retry for other titles',
    (tester) async {
      final api = _Server();
      final session = await _session(api);
      await session.login(_a);
      await session.save(_watch);
      await session.save(_read);
      api.offline = true;
      await session.setAutoSync(true);
      await tester.pump();
      expect(session.lastError, isNotNull);
      api.offline = false;
      await session.resolve(15, keepLocal: true);
      expect(api.writes.single.$2, 15);
      expect(session.pending(99), isTrue);
      await tester.pump(const Duration(seconds: 11));
      expect(api.writes.last.$2, 99);
      expect(session.pendingCount, 0);
    },
  );

  test(
    'An identical library refresh still accepts detail episode states',
    () async {
      final api = _Server()..blockEpisodes = Completer<void>();
      api.records(1)[15] = _watch.copyWith(progress: 1);
      api.states(1, 15)[101] = _watched;
      final session = await _session(api, automatic: true);
      await session.login(_a);
      await _idle(session);
      final detail = session.refreshSubject(15);
      await api.started.future;
      api.records(1)[15] = _watch.copyWith(progress: 1);
      await session.refresh();
      api.blockEpisodes!.complete();
      await detail;
      expect(session.episodeState(101), _watched);
    },
  );

  test(
    'Playing before episode data arrives does not count the same view twice',
    () async {
      final api = _Server();
      api.records(1)[15] = _watch.copyWith(progress: 1);
      api.states(1, 15)[101] = _watched;
      final session = await _session(api, automatic: true);
      await session.login(_a);
      await _idle(session);
      await session.markWatched(_series, _first);
      await _idle(session);
      expect(session.entry(15)?.progress, 1);
      expect(session.episodeState(101), _watched);
      expect(api.writes, isEmpty);
      await session.markWatched(_series, _second);
      await _idle(session);
      expect(session.entry(15)?.progress, 2);
      expect(api.writes.single.$3['episode_id'], [102]);
    },
  );

  test(
    'An unexpected owner after a restart cannot receive queued edits',
    () async {
      final api = _Server();
      final session = await _session(api, automatic: true);
      await session.login(_a);
      await _idle(session);
      final restored = await _session(api, automatic: true);
      api.owner = _bob;
      await restored.save(_watch.copyWith(comment: 'Private draft'));
      await _idle(restored);
      expect(restored.authorizationExpired, isTrue);
      expect(restored.pendingCount, 1);
      expect(restored.viewer?.id, 1);
      expect(api.writes, isEmpty);
    },
  );

  test(
    'A missing account shelf never replaces the guest history, even during logout',
    () async {
      final api = _Server();
      final session = await _session(api);
      await session.save(_plan);
      await session.login(_a);
      await session.save(_read);
      final prefs = await SharedPreferences.getInstance();
      final cloudKey = prefs.getKeys().singleWhere(
        (k) => k.endsWith('_shelf_1'),
      );
      final guestKey = prefs.getKeys().singleWhere(
        (k) => k.endsWith('_shelf_guest'),
      );
      await prefs.setString(cloudKey, 'corrupt');
      final restored = await _session(_Server());
      expect(restored.viewer, isNull);
      expect(restored.storageUnavailable, isTrue);
      expect(restored.entry(15)?.status, BangumiStatus.wish);
      await prefs.setString(guestKey, 'corrupt too');
      await session.logout();
      expect(session.viewer, isNull);
      await expectLater(session.save(_watch), throwsStateError);
      expect(prefs.getString(guestKey), 'corrupt too');
      expect(prefs.getString(cloudKey), 'corrupt');
    },
  );

  test(
    'A canceled credential save restores the previous device-protected envelope',
    () async {
      final api = _Server();
      final session = await _session(api);
      await session.login(_a);
      final store = BangumiStore();
      int checks = 0;
      final connected = await store.setAccount(
        const BangumiAccount(_bob, _b),
        active: () => ++checks < 2,
      );
      expect(connected, isFalse);
      expect((await store.restore())?.user.id, 1);
    },
  );

  test('Repeated page and episode reads share in-flight requests', () async {
    final api = _Server()..blockPage = Completer<void>();
    api.records(1)[15] = _watch;
    final session = await _session(api, automatic: true);
    await session.login(_a);
    await api.started.future;
    final reads = [
      session.loadCollection(2),
      session.loadCollection(2),
      session.syncIfNeeded(),
    ];
    api.blockPage!.complete();
    await Future.wait(reads);
    expect(api.reads, [2]);
    api.blockEpisodes = Completer<void>();
    final first = session.refreshSubject(15);
    final second = session.refreshSubject(15);
    api.blockEpisodes!.complete();
    await Future.wait([first, second]);
    expect(api.episodeReads, 1);
  });

  test(
    'An unverified restored token cannot load a different owner’s episode data',
    () async {
      final api = _Server();
      final original = await _session(api, automatic: true);
      await original.login(_a);
      await _idle(original);
      final restored = await _session(api, automatic: true);
      api.owner = _bob;
      api.records(2)[15] = _watch;
      await restored.refreshSubject(15);
      expect(restored.authorizationExpired, isTrue);
      expect(restored.entries, isEmpty);
      expect(api.episodeReads, 0);
      expect(api.writes, isEmpty);
    },
  );

  test(
    'Unknown offline marks preserve an existing aggregate until Bangumi confirms it',
    () async {
      final api = _Server();
      api.records(1)[15] = _watch.copyWith(progress: 2);
      api.states(1, 15).addAll({101: _watched, 102: _watched});
      final session = await _session(api);
      await session.login(_a);
      await session.refresh();
      await session.markWatched(_series, _first);
      await session.markWatched(_series, _second);
      expect(session.entry(15)?.progress, 2);
      expect(api.writes, isEmpty);
      await session.refresh();
      expect(session.pendingCount, 0);
      expect(api.writes, isEmpty);
      expect(session.entry(15)?.progress, 2);
    },
  );

  test(
    'An older remote title can advance without loading all library pages',
    () async {
      final api = _Server()..perPage = 1;
      api.records(1)[21] = const BangumiEntry(subject: BangumiSubject(id: 21));
      api.records(1)[15] = _watch.copyWith(progress: 1);
      api.states(1, 15)[101] = _watched;
      final session = await _session(api, automatic: true);
      await session.login(_a);
      await _idle(session);
      expect(session.entry(15), isNull);
      await session.markWatched(_series, _second);
      await _idle(session);
      expect(session.entry(15)?.progress, 2);
      expect(api.writes.single.$3['episode_id'], [102]);
      expect(api.reads, [2]);
    },
  );

  test(
    'A second draft never reverts an unrelated cloud field accepted by an earlier write',
    () async {
      final api = _Server();
      api.records(1)[15] = _watch.copyWith(comment: 'Before');
      final session = await _session(api, automatic: true);
      await session.login(_a);
      await _idle(session);
      api.records(1)[15] = _watch.copyWith(comment: 'Changed elsewhere');
      api.blockWrite = Completer<void>();
      await session.save(session.entry(15)!.copyWith(rate: 3));
      await api.started.future;
      await session.save(session.entry(15)!.copyWith(rate: 7));
      api.blockWrite!.complete();
      await _idle(session);
      expect(api.writes.map((v) => v.$3), [
        {'rate': 3},
        {'rate': 7},
      ]);
      expect(session.entry(15)?.comment, 'Changed elsewhere');
      expect(api.records(1)[15]?.comment, 'Changed elsewhere');
    },
  );

  test(
    'Keeping a local rating leaves an unrelated remote comment untouched',
    () async {
      final api = _Server();
      api.records(1)[15] = _watch;
      final session = await _session(api);
      await session.login(_a);
      await session.refresh();
      await session.save(_watch.copyWith(rate: 6));
      api.records(1)[15] = _watch.copyWith(
        rate: 8,
        comment: 'Changed elsewhere',
      );
      await session.refresh();
      expect(session.conflicts, {15});
      await session.resolve(15, keepLocal: true);
      expect(api.writes.single.$3, {'rate': 6});
      expect(api.records(1)[15]?.comment, 'Changed elsewhere');
      expect(session.entry(15)?.comment, 'Changed elsewhere');
    },
  );

  test(
    'A changed episode cannot be overwritten after opening a conflict review',
    () async {
      final api = _Server();
      api.records(1)[15] = _watch;
      final session = await _session(api);
      await session.login(_a);
      await session.refresh();
      await session.setEpisode(_series, _first, _watched);
      api.states(1, 15)[101] = BangumiEpisodeState.dropped;
      final review = await session.compare(15);
      expect(review.localStates[101], _watched);
      expect(review.remoteStates[101], BangumiEpisodeState.dropped);
      api.states(1, 15)[101] = BangumiEpisodeState.wish;
      await expectLater(
        session.resolve(
          15,
          keepLocal: true,
          expected: review.remote,
          expectedEpisodes: review.remoteStates,
          verify: true,
        ),
        throwsStateError,
      );
      expect(session.pendingCount, 1);
      expect(api.writes, isEmpty);
    },
  );
}
