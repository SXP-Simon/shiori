import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/data/bangumi/bangumi_shelf.dart';
import 'package:shiori/data/bangumi/bangumi_store.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/state/bangumi_session.dart';
import 'package:shiori/ui/bangumi/account.dart';
import 'package:shiori/ui/bangumi/tracking.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'support/credential_fixture.dart';
import 'support/shiori_fonts.dart';

const _token = 'book-test-token';
const _reader = BangumiUser(id: 7, username: 'reader', nickname: 'Reader');
const _novel = BangumiSubject(
  id: 301,
  type: 1,
  name: 'Harbor Letters',
  nameCn: '港湾来信',
  eps: 24,
  volumes: 6,
);
const _anime = BangumiSubject(
  id: 302,
  type: 2,
  name: 'Harbor Signals',
  nameCn: '港湾电波',
  eps: 12,
);

class _BookServer extends BangumiClient {
  BangumiUser? owner;
  final rawCollections = <int, BangumiJson>{};
  final writes = <(String, int, BangumiJson)>[];
  bool omitRemoteEp = false;
  bool omitRemoteVol = false;
  Completer<void>? blockSave;
  Completer<void>? blockCollection;

  @override
  void bind(BangumiUser? viewer, String token) {
    super.bind(viewer, token);
    owner = viewer;
  }

  @override
  Future<BangumiUser> me({String? verifying}) async => _reader;

  @override
  Future<BangumiEntry?> collection(int subjectId) async {
    if (blockCollection != null) await blockCollection!.future;
    final row = rawCollections[subjectId];
    if (row == null) return null;
    final copy = Map<String, dynamic>.from(row);
    if (omitRemoteEp) copy.remove('ep_status');
    if (omitRemoteVol) copy.remove('vol_status');
    return BangumiEntry.fromJson(copy);
  }

  @override
  Future<BangumiPage<BangumiEntry>> collections(
    String username, {
    BangumiStatus? status,
    int type = 2,
    int offset = 0,
    int limit = 24,
  }) async {
    final items = [
      for (final raw in rawCollections.values)
        if ((raw['subject'] as BangumiJson)['type'] == type)
          BangumiEntry.fromJson(
            Map.of(raw)
              ..remove(omitRemoteEp ? 'ep_status' : '')
              ..remove(omitRemoteVol ? 'vol_status' : ''),
          ),
    ];
    return BangumiPage(
      items: items,
      offset: offset,
      limit: limit,
      total: items.length,
    );
  }

  @override
  Future<void> saveCollection(
    int subjectId,
    BangumiJson changes, {
    required bool create,
    int subjectType = 2,
  }) async {
    if (blockSave != null) await blockSave!.future;
    // Enforce the real client guard rules in the mock.
    const baseKeys = {'type', 'rate', 'tags', 'private', 'comment'};
    const bookKeys = {...baseKeys, 'ep_status', 'vol_status'};
    final allowed = subjectType == 1 ? bookKeys : baseKeys;
    if (!changes.keys.every(allowed.contains)) {
      throw ArgumentError('Unexpected fields: $changes');
    }
    writes.add((create ? 'POST' : 'PATCH', subjectId, Map.of(changes)));
    final prior =
        rawCollections[subjectId] ??
        BangumiEntry(
          subject: subjectId == _novel.id ? _novel : _anime,
        ).toJson();
    rawCollections[subjectId] = {...prior, ...changes};
  }
}

class _HttpProbe implements HttpClientAdapter {
  final calls = <RequestOptions>[];
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    calls.add(options);
    return ResponseBody.fromString('', 204);
  }

  @override
  void close({bool force = false}) {}
}

class _BlockingStore extends BangumiStore {
  Completer<void>? gate;
  @override
  Future<void> save(int? accountId, BangumiJson data) async {
    if (gate != null) await gate!.future;
    await super.save(accountId, data);
  }
}

Finder _k(String key) => find.byKey(ValueKey(key));

Future<void> _tap(WidgetTester t, Finder finder) async {
  await t.ensureVisible(finder);
  await t.pumpAndSettle();
  await t.tap(finder);
  await t.pumpAndSettle();
}

Future<BangumiSession> _mountEditor(
  WidgetTester t,
  BangumiSubject subject, {
  BangumiClient? client,
  BangumiStore? store,
  Size size = const Size(390, 844),
  double textScale = 1,
  bool chinese = true,
  Brightness brightness = Brightness.light,
}) async {
  SharedPreferences.setMockInitialValues({});
  final session = BangumiSession(client: client ?? _BookServer(), store: store);
  addTearDown(session.dispose);
  await session.bootstrap(fetchRemote: false);
  await session.setAutoSync(false);
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    MaterialApp(
      locale: (chinese ? AppLanguage.zh : AppLanguage.en).locale,
      supportedLocales: AppLanguage.supportedLocales,
      localizationsDelegates: AppLanguage.localizationsDelegates,
      theme: buildNouveauTheme(BotanicalPalette.celadon, brightness),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: NouveauPage(
        body: SingleChildScrollView(
          child: Column(
            children: [
              BangumiAccountCard(session: session),
              BangumiTrackingButton(
                key: ValueKey('track-${subject.id}'),
                session: session,
                subject: subject,
              ),
            ],
          ),
        ),
      ),
    ),
  );
  await t.pumpAndSettle();
  return session;
}

void main() {
  setUpAll(loadShioriFonts);
  setUp(mockCredentials);

  group('Model parsing and serialization', () {
    test('volumes parses direct JSON and unambiguous infobox values only', () {
      expect(
        BangumiSubject.fromJson({'id': 1, 'type': 1, 'volumes': 12}).volumes,
        12,
      );
      expect(
        BangumiSubject.fromJson({
          'id': 2,
          'type': 1,
          'volumes': 0,
          'infobox': [
            {'key': '卷数', 'value': '全 10 卷'},
          ],
        }).volumes,
        10,
      );
      expect(
        BangumiSubject.fromJson({
          'id': 3,
          'type': 1,
          'infobox': [
            {'key': '卷数', 'value': '共8册'},
          ],
        }).volumes,
        8,
      );
      expect(
        BangumiSubject.fromJson({
          'id': 4,
          'type': 1,
          'infobox': [
            {'key': '卷数', 'value': '15'},
          ],
        }).volumes,
        15,
      );

      for (final bad in ['12+3', '12.5', '1-5', '12（未完）', '12话', '0', '连载中']) {
        expect(
          BangumiSubject.fromJson({
            'id': 5,
            'type': 1,
            'infobox': [
              {'key': '卷数', 'value': bad},
            ],
          }).volumes,
          0,
          reason: 'Should reject ambiguous infobox value "$bad"',
        );
      }

      // Concatenated duplicate keys become "12、12" which is rejected.
      expect(
        BangumiSubject.fromJson({
          'id': 6,
          'type': 1,
          'infobox': [
            {'key': '卷数', 'value': '12'},
            {'key': '卷数', 'value': '12'},
          ],
        }).volumes,
        0,
      );

      // Malformed non-zero JSON volumes must not silently fall back to infobox.
      expect(
        BangumiSubject.fromJson({
          'id': 7,
          'type': 1,
          'volumes': 4.5,
          'infobox': [
            {'key': '卷数', 'value': '12'},
          ],
        }).volumes,
        0,
      );
      expect(
        BangumiSubject.fromJson({
          'id': 8,
          'type': 1,
          'volumes': -2,
          'infobox': [
            {'key': '卷数', 'value': '12'},
          ],
        }).volumes,
        0,
      );

      // Anime BD volume infobox must never populate anime volumes.
      expect(
        BangumiSubject.fromJson({
          'id': 9,
          'type': 2,
          'infobox': [
            {'key': '卷数', 'value': '6卷'},
          ],
        }).volumes,
        0,
      );
    });

    test('BangumiEntry round-trips vol_status and detects omitted fields', () {
      const book = BangumiEntry(
        subject: _novel,
        status: BangumiStatus.watching,
        progress: 14,
        volStatus: 3,
      );
      final encoded = jsonDecode(jsonEncode(book.toJson())) as BangumiJson;
      expect(encoded['ep_status'], 14);
      expect(encoded['vol_status'], 3);
      expect((encoded['subject'] as BangumiJson)['volumes'], 6);
      final restored = BangumiEntry.fromJson(encoded);
      expect(restored.progress, 14);
      expect(restored.volStatus, 3);
      expect(restored.subject.volumes, 6);
      expect(restored.hasEpStatus, isTrue);
      expect(restored.hasVolStatus, isTrue);

      // Legacy anime payload without vol_status stays backward-compatible.
      final legacyAnime = BangumiEntry.fromJson({
        'subject': {'id': 302, 'type': 2, 'name': 'Signal'},
        'type': 3,
        'ep_status': 5,
      });
      expect(legacyAnime.progress, 5);
      expect(legacyAnime.volStatus, 0);
      expect(legacyAnime.toJson().containsKey('vol_status'), isFalse);
      expect(legacyAnime.hasEpStatus, isTrue);
      expect(legacyAnime.hasVolStatus, isFalse);
    });
  });

  group('Client and session sync', () {
    test(
      'saveCollection enforces book-only whole-number progress fields',
      () async {
        final probe = _HttpProbe();
        final dio = Dio()..httpClientAdapter = probe;
        final client = BangumiClient(dio: dio)..bind(_reader, _token);
        addTearDown(client.dispose);

        expect(
          () => client.saveCollection(_novel.id, {
            'ep_status': 5,
            'vol_status': 2,
          }, create: false),
          throwsArgumentError,
        );
        expect(
          () => client.saveCollection(
            _novel.id,
            {'ep_status': -1},
            create: false,
            subjectType: 1,
          ),
          throwsArgumentError,
        );
        expect(
          () => client.saveCollection(
            _novel.id,
            {'vol_status': 1.5},
            create: false,
            subjectType: 1,
          ),
          throwsArgumentError,
        );
        expect(probe.calls, isEmpty);

        await client.saveCollection(
          _novel.id,
          {'ep_status': 12, 'vol_status': 3},
          create: false,
          subjectType: 1,
        );
        expect(probe.calls, hasLength(1));
        expect(probe.calls.single.method, 'PATCH');
        expect(probe.calls.single.uri.path, '/v0/users/-/collections/301');
        expect(probe.calls.single.data, {'ep_status': 12, 'vol_status': 3});
      },
    );

    test(
      'sparse book edits preserve concurrent chapter and partial omitted fields',
      () async {
        SharedPreferences.setMockInitialValues({});
        final server = _BookServer();
        server.rawCollections[_novel.id] = const BangumiEntry(
          subject: _novel,
          status: BangumiStatus.watching,
          progress: 10,
          volStatus: 2,
        ).toJson();
        final session = BangumiSession(client: server);
        addTearDown(session.dispose);
        await session.bootstrap(fetchRemote: false);
        await session.login(_token);
        await session.loadCollection(1);
        expect(session.entry(_novel.id)?.progress, 10);
        expect(session.entry(_novel.id)?.volStatus, 2);

        // Omit ep_status on partial remote response while updating volumes.
        await session.setAutoSync(false);
        await session.save(
          session.entry(_novel.id)!.copyWith(volStatus: 3),
          expected: session.entry(_novel.id),
          verify: true,
        );
        server.rawCollections[_novel.id]!['ep_status'] = 15;
        server.omitRemoteEp = true;
        await session.refresh(type: 1);
        expect(server.writes.single.$1, 'PATCH');
        expect(server.writes.single.$3, {'vol_status': 3});
        // Omitted remote ep_status preserves the known local count (10) instead of zeroing it.
        expect(session.entry(_novel.id)?.progress, 10);
        expect(session.entry(_novel.id)?.volStatus, 3);

        // Once ep_status is present again, pull picks up remote advance (15).
        server.omitRemoteEp = false;
        await session.refresh(type: 1);
        expect(session.entry(_novel.id)?.progress, 15);
        expect(session.entry(_novel.id)?.volStatus, 3);

        // Now omit vol_status remotely while updating ep_status locally.
        server.omitRemoteVol = true;
        await session.save(
          session.entry(_novel.id)!.copyWith(progress: 16),
          expected: session.entry(_novel.id),
          verify: true,
        );
        await session.refresh(type: 1);
        expect(server.writes.last.$3, {'ep_status': 16});
        expect(session.entry(_novel.id)?.progress, 16);
        expect(session.entry(_novel.id)?.volStatus, 3);
        expect(session.conflicts, isEmpty);
      },
    );

    test('resolve verify catches changed remote volStatus', () async {
      SharedPreferences.setMockInitialValues({});
      final server = _BookServer();
      const baseline = BangumiEntry(subject: _novel, progress: 8, volStatus: 2);
      server.rawCollections[_novel.id] = baseline.toJson();
      final session = BangumiSession(client: server);
      addTearDown(session.dispose);
      await session.bootstrap(fetchRemote: false);
      await session.login(_token);
      await session.loadCollection(1);
      await session.setAutoSync(false);
      await session.save(baseline.copyWith(volStatus: 3));

      // Remote advances volume to 4 -> conflict on refresh.
      server.rawCollections[_novel.id]!['vol_status'] = 4;
      await session.refresh(type: 1);
      expect(session.conflicts, contains(_novel.id));

      final comparison = await session.compare(_novel.id);
      expect(comparison.remote?.volStatus, 4);
      // Remote advances again to 5 before user confirms resolution.
      server.rawCollections[_novel.id]!['vol_status'] = 5;
      await expectLater(
        session.resolve(
          _novel.id,
          keepLocal: true,
          expected: comparison.remote,
          expectedEpisodes: comparison.remoteStates,
          verify: true,
        ),
        throwsStateError,
      );
    });

    test('compact shelf snapshot preserves book volumes', () {
      final shelf = BangumiShelf()
        ..put(
          const BangumiEntry(subject: _novel, progress: 5, volStatus: 2),
          enqueue: true,
        );
      final restored = BangumiShelf.restore(shelf.toJson());
      final entry = restored.entries[_novel.id]!;
      expect(entry.subject.volumes, 6);
      expect(entry.progress, 5);
      expect(entry.volStatus, 2);
    });
  });

  group('Book tracking sheet and conflict resolution UI', () {
    testWidgets(
      'book editor accepts whole and full-width numbers, rejects decimals and newlines losslessly, and supports steppers',
      (t) async {
        final session = await _mountEditor(t, _novel);
        await _tap(t, _k('track-${_novel.id}'));
        expect(find.text('已读话数'), findsOneWidget);
        expect(find.text('共 24 话'), findsOneWidget);
        expect(find.text('已读卷数'), findsOneWidget);
        expect(find.text('共 6 卷'), findsOneWidget);

        // Decimal input stays unmangled and shows error.
        await t.enterText(_k('bangumi-book-chapters'), '12.5');
        await t.pumpAndSettle();
        expect(
          t.widget<TextField>(_k('bangumi-book-chapters')).controller!.text,
          '12.5',
        );
        expect(find.textContaining('请输入非负整数'), findsOneWidget);
        await _tap(t, _k('bangumi-save'));
        expect(session.entry(_novel.id), isNull);
        expect(find.textContaining('请用非负整数填写话数和卷数'), findsOneWidget);

        // Multi-line pasted text stays intact (never flattened to "12").
        await t.enterText(_k('bangumi-book-volumes'), '1\n2');
        await t.pumpAndSettle();
        expect(
          t.widget<TextField>(_k('bangumi-book-volumes')).controller!.text,
          '1\n2',
        );

        // Full-width digits and steppers work smoothly.
        await t.enterText(_k('bangumi-book-chapters'), '１２');
        await t.enterText(_k('bangumi-book-volumes'), '２');
        await t.pumpAndSettle();
        await _tap(t, _k('bangumi-book-chapters-inc'));
        await _tap(t, _k('bangumi-book-volumes-inc'));
        await _tap(t, _k('bangumi-save'));

        final saved = session.entry(_novel.id)!;
        expect(saved.progress, 13);
        expect(saved.volStatus, 3);
        expect(t.takeException(), isNull);
      },
    );

    testWidgets(
      'book editor disables fields and excludes focus while saving, and anime editor omits book counters',
      (t) async {
        await _mountEditor(t, _anime);
        await _tap(t, _k('track-${_anime.id}'));
        expect(_k('bangumi-book-chapters'), findsNothing);
        expect(_k('bangumi-book-volumes'), findsNothing);
        await _tap(t, find.text('取消'));

        final gate = Completer<void>();
        final busySession = await _mountEditor(
          t,
          _novel,
          store: _BlockingStore()..gate = gate,
          size: const Size(320, 480),
          textScale: 2,
          brightness: Brightness.dark,
        );
        await _tap(t, _k('track-${_novel.id}'));
        await t.enterText(_k('bangumi-book-chapters'), '7');
        await t.enterText(_k('bangumi-book-volumes'), '2');
        await t.pumpAndSettle();
        await t.ensureVisible(_k('bangumi-save'));
        await t.pumpAndSettle();
        await t.tap(_k('bangumi-save'));
        await t.pump();

        expect(
          t.widget<TextField>(_k('bangumi-book-chapters')).enabled,
          isFalse,
        );
        expect(
          t.widget<TextField>(_k('bangumi-book-volumes')).enabled,
          isFalse,
        );
        final exclude = t.widget<ExcludeFocus>(
          find
              .ancestor(
                of: _k('bangumi-book-chapters'),
                matching: find.byType(ExcludeFocus),
              )
              .first,
        );
        expect(exclude.excluding, isTrue);
        expect(
          t
              .widget<NouveauIconButton>(_k('bangumi-book-chapters-inc'))
              .onPressed,
          isNull,
        );
        expect(
          t.widget<NouveauIconButton>(_k('bangumi-book-volumes-dec')).onPressed,
          isNull,
        );

        gate.complete();
        await t.pumpAndSettle();
        expect(busySession.entry(_novel.id)?.progress, 7);
        expect(busySession.entry(_novel.id)?.volStatus, 2);
        expect(t.takeException(), isNull);
      },
    );

    testWidgets(
      'conflict resolution sheet displays combined chapter and volume counts for books',
      (t) async {
        final server = _BookServer();
        const baseline = BangumiEntry(
          subject: _novel,
          status: BangumiStatus.watching,
          progress: 8,
          volStatus: 2,
        );
        server.rawCollections[_novel.id] = baseline.toJson();
        final session = await _mountEditor(t, _novel, client: server);
        await session.login(_token);
        await session.loadCollection(1);
        await session.setAutoSync(false);
        await session.save(baseline.copyWith(progress: 12, volStatus: 4));

        server.rawCollections[_novel.id] = baseline
            .copyWith(progress: 10, volStatus: 3)
            .toJson();
        await session.refresh(type: 1);
        expect(session.conflicts, contains(_novel.id));
        await t.pumpAndSettle();

        await _tap(t, find.text('管理账号'));
        await _tap(t, find.text('港湾来信'));
        expect(find.textContaining('已读 12 话 · 4 卷'), findsOneWidget);
        expect(find.textContaining('已读 10 话 · 3 卷'), findsOneWidget);
        expect(find.textContaining('这本书'), findsOneWidget);
        await _tap(t, find.text('保留本机'));
        expect(session.conflicts, isEmpty);
        expect(server.rawCollections[_novel.id]?['ep_status'], 12);
        expect(server.rawCollections[_novel.id]?['vol_status'], 4);
        expect(t.takeException(), isNull);
      },
    );
  });
}
