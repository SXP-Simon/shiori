import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/state/bangumi_session.dart';
import 'package:shiori/ui/bangumi/community.dart';
import 'package:shiori/ui/bangumi/profile.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'support/credential_fixture.dart';

const _person = BangumiUser(id: 4, username: 'alice', nickname: 'Alice');
const _other = BangumiUser(id: 6, username: 'bob', nickname: 'Bob');
const _show = BangumiSubject(id: 15, name: 'A show');
const _index = BangumiIndex(id: 7, title: 'My index', creator: _person);
const _create = BangumiIndexEdit.create('My index', 'Description');
const _add = BangumiIndexEdit.add(_index, _show, comment: 'A note', sort: 4);
const _update = BangumiIndexEdit.update(_index, 'Edited title', 'New summary');
const _row = (
  indexId: 7,
  rowId: 115,
  sort: 17,
  award: '',
  item: BangumiIndexItem(_show, 'Public note', addedAt: 123),
);
const _edit = BangumiIndexEdit.editItem(
  _index,
  _row,
  comment: 'Revised',
  sort: 9,
);
const _remove = BangumiIndexEdit.removeItem(_index, _row);

class _Indexes {
  _Indexes() {
    final dio = Dio();
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (request, handler) async {
          calls.add(request);
          final path = request.uri.path;
          final write = request.method != 'GET';
          final wait = write
              ? holdWrite
              : path == '/p1/indexes/7/related'
              ? holdSubjects
              : null;
          if (wait != null) {
            if (!started.isCompleted) started.complete();
            await wait.future;
          }
          if (write && timeout) {
            handler.reject(
              DioException(
                requestOptions: request,
                type: DioExceptionType.receiveTimeout,
              ),
            );
            return;
          }
          final offset = request.queryParameters['offset'] ?? 0;
          if (write && !reject && !ignoreWrite) {
            if (path == '/v0/indices/7') {
              title = request.data['title'] ?? title;
              description = request.data['description'] ?? description;
            } else if (path == '/v0/indices/7/subjects/15') {
              if (request.method == 'DELETE') {
                titles.remove(15);
              } else {
                comment = request.data['comment'];
                sort = request.data['sort'];
              }
            }
          }
          final data = switch (path) {
            '/v0/me' => _person.toJson(),
            '/v0/indices/7' when write => null,
            '/v0/indices' || '/v0/indices/7' => {
              'id': 7,
              'title': title,
              'desc': description,
              'creator': {'username': owner.username},
              'total': titles.length,
            },
            '/p1/indexes/7' => {
              'id': 7,
              'uid': ownerId ?? owner.id,
              'user': owner.toJson(),
              'title': title,
              'desc': description,
              'private': private,
              'total': titles.length,
            },
            '/p1/indexes/7/related' => {
              'total': titles.length,
              'data': titles
                  .skip(offset as int)
                  .take(1)
                  .map(
                    (id) => {
                      'id': id + rowOffset,
                      'rid': 7,
                      'sid': id,
                      'cat': category,
                      'type': 2,
                      'order': sort,
                      'createdAt': addedAt,
                      'comment': comment,
                      'award': '',
                    },
                  )
                  .toList(),
            },
            '/v0/indices/7/subjects/15' =>
              request.method == 'DELETE' ? null : _show.toJson(),
            '/v0/indices/7/collect' => null,
            '/v0/indices/7/subjects' when write => _show.toJson(),
            '/v0/indices/7/subjects' => {
              'data': titles
                  .skip(offset as int)
                  .take(1)
                  .map(
                    (id) => {
                      'id': id,
                      'name': 'Item $id',
                      'type': 2,
                      'comment': comment,
                      'added_at': addedAt,
                    },
                  )
                  .toList(),
              'limit': 1,
              'offset': offset,
              'total': titles.length,
            },
            '/v0/subjects/15' => _show.toJson(),
            '/p1/users/alice' => _person.toJson(),
            '/p1/users/alice/indexes' => {
              'total': 1,
              'data': [
                {'id': 7, 'title': 'My index', 'total': titles.length},
              ],
            },
            _ => {'total': 0, 'data': []},
          };
          handler.resolve(
            Response(
              requestOptions: request,
              statusCode: write && reject
                  ? 403
                  : failVerification &&
                        writes.isNotEmpty &&
                        path.startsWith('/p1/')
                  ? 404
                  : 200,
              data: write && reject
                  ? {'description': 'insufficient token scope'}
                  : data,
            ),
          );
        },
      ),
    );
    app = AppController(
      bangumi: BangumiSession(client: BangumiClient(dio: dio)),
    );
    addTearDown(() => dio.close(force: true));
    addTearDown(app.dispose);
  }
  late final AppController app;
  BangumiSession get session => app.bangumi;
  BangumiUser owner = _person;
  int? ownerId;
  String title = _index.title, description = '', comment = 'Public note';
  int sort = 17, rowOffset = 100, category = 0, addedAt = 123;
  bool private = false, ignoreWrite = false, failVerification = false;
  List<int> titles = [];
  final calls = <RequestOptions>[];
  List<RequestOptions> get writes =>
      calls.where((r) => r.method != 'GET').toList();
  bool timeout = false, reject = false;
  final started = Completer<void>();
  Completer<void>? holdWrite, holdSubjects;
  Future<void> login() async {
    await session.bootstrap(fetchRemote: false);
    await session.setAutoSync(false);
    await session.login('fixture-token');
  }

  Future<BangumiIndex> submit(BangumiIndexEdit edit) =>
      session.writeIndex(edit, expectedEpoch: session.epoch);

  Future<void> show(WidgetTester t, Widget page, {bool chinese = false}) async {
    await t.runAsync(login);
    t.view.physicalSize = const Size(328, 620);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        locale: (chinese ? AppLanguage.zh : AppLanguage.en).locale,
        supportedLocales: AppLanguage.supportedLocales,
        localizationsDelegates: AppLanguage.localizationsDelegates,
        theme: buildNouveauTheme(
          BotanicalPalette.coralRose,
          chinese ? Brightness.dark : Brightness.light,
        ),
        builder: (ctx, child) => MediaQuery(
          data: MediaQuery.of(
            ctx,
          ).copyWith(textScaler: const TextScaler.linear(1.25)),
          child: child!,
        ),
        home: page,
      ),
    );
    await t.pumpAndSettle();
  }
}

Future<void> _tap(WidgetTester t, Finder finder) async {
  await t.ensureVisible(finder);
  await t.pumpAndSettle();
  await t.tap(finder);
  await t.pumpAndSettle();
}

void main() {
  setUpAll(
    () => PackageInfo.setMockInitialValues(
      appName: 'Shiori',
      packageName: 'test',
      version: '1',
      buildNumber: '1',
      buildSignature: '',
    ),
  );
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    mockCredentials();
  });

  test(
    'Every explicit action makes exactly one authenticated v0 write',
    () async {
      final api = _Indexes();
      await api.login();
      expect((await api.submit(_create)).id, 7);
      await api.submit(_add);
      await api.submit(const BangumiIndexEdit.collect(_index, save: true));
      expect(api.session.indexSaved(7), isTrue);
      await api.submit(const BangumiIndexEdit.collect(_index, save: false));
      expect(api.session.indexSaved(7), isFalse);
      expect(api.writes.map((e) => e.method), [
        'POST',
        'POST',
        'POST',
        'DELETE',
      ]);
      expect(api.writes.map((e) => e.uri.path), [
        '/v0/indices',
        '/v0/indices/7/subjects',
        '/v0/indices/7/collect',
        '/v0/indices/7/collect',
      ]);
      expect(api.writes[0].data, {
        'title': 'My index',
        'description': 'Description',
      });
      expect(api.writes[1].data, {
        'subject_id': 15,
        'sort': 4,
        'comment': 'A note',
      });
      for (final call in api.calls) {
        final public = call.uri.path.startsWith('/p1/');
        expect(call.uri.host, public ? 'next.bgm.tv' : 'api.bgm.tv');
        if (public) expect(call.method, 'GET');
        expect(call.followRedirects, isFalse);
        final authenticated = call.method != 'GET' || call.uri.path == '/v0/me';
        expect(
          call.headers['Authorization'],
          authenticated ? 'Bearer fixture-token' : isNull,
        );
      }
      await api.session.logout();
      expect(api.session.indexSaved(7), isNull);
      expect(api.session.pendingCount, 0);
    },
  );

  test(
    'A duplicate on a later page keeps the existing note and sort order',
    () async {
      final api = _Indexes()..titles = [13, 14, 15];
      await api.login();
      await expectLater(api.submit(_add), throwsStateError);
      expect(
        api.calls
            .where((r) => r.uri.path.endsWith('/related'))
            .map((r) => r.queryParameters['offset']),
        [0, 1, 2],
      );
      expect(api.writes, isEmpty);
      api.owner = _other;
      await expectLater(api.submit(_add), throwsStateError);
      expect(api.writes, isEmpty);
    },
  );

  test(
    'A verified edit writes only changed index fields, preserving whitespace',
    () async {
      final api = _Indexes()..description = '  Keep\r\nthis line.\n';
      await api.login();
      final original = await api.session.client.index(7);
      expect(original.description, api.description);
      final renamed = await api.submit(
        BangumiIndexEdit.update(original, 'New name', original.description),
      );
      expect(renamed.title, 'New name');
      expect(api.writes.single.method, 'PUT');
      expect(api.writes.single.uri.path, '/v0/indices/7');
      expect(api.writes.single.data, {'title': 'New name'});
      final changed = await api.submit(
        BangumiIndexEdit.update(renamed, renamed.title, 'Updated'),
      );
      expect(api.writes.last.data, {'description': 'Updated'});
      expect(changed.description, 'Updated');
      expect(api.session.indexVersion, 2);
      expect(
        api.writes.every(
          (r) =>
              r.uri.host == 'api.bgm.tv' &&
              r.headers['Authorization'] == 'Bearer fixture-token',
        ),
        isTrue,
      );
    },
  );

  test(
    'An item PUT and DELETE retain the exact title and do not touch another row or a whole index',
    () async {
      final api = _Indexes()..titles = [13, 15, 16];
      await api.login();
      final index = await api.submit(_edit);
      expect(api.comment, 'Revised');
      expect(api.sort, 9);
      expect(api.writes.single.data, {'comment': 'Revised', 'sort': 9});
      await expectLater(api.submit(_remove), throwsStateError);
      final current = await api.session.client.previewIndexItem(
        index,
        const BangumiIndexItem(_show, 'Revised', addedAt: 123),
      );
      final after = await api.submit(
        BangumiIndexEdit.removeItem(index, current),
      );
      expect(after.total, 2);
      expect(api.titles, [13, 16]);
      expect(api.writes.map((r) => r.method), ['PUT', 'DELETE']);
      expect(api.writes.last.data, isNull);
      for (final r in api.writes) {
        expect(r.uri.toString(), 'https://api.bgm.tv/v0/indices/7/subjects/15');
        expect(r.headers['Authorization'], 'Bearer fixture-token');
      }
      for (final r in api.calls.where((v) => v.uri.host == 'next.bgm.tv')) {
        expect(r.method, 'GET');
        expect(r.headers.containsKey('Authorization'), isFalse);
      }
      await expectLater(api.submit(_edit), throwsStateError);
      expect(api.writes, hasLength(2));
    },
  );

  test(
    'A different creator, private target or stale index blocks every owner action',
    () async {
      final api = _Indexes()..titles = [15];
      await api.login();
      for (final operation in [_edit, _remove, _update, _add]) {
        api.ownerId = _other.id;
        await expectLater(api.submit(operation), throwsStateError);
        api.ownerId = null;
        api.private = true;
        await expectLater(api.submit(operation), throwsStateError);
        api.private = false;
        api.description = 'New on website';
        await expectLater(api.submit(operation), throwsStateError);
        api.description = '';
        api.owner = _other;
        await expectLater(api.submit(operation), throwsStateError);
        api.owner = _person;
      }
      expect(api.writes, isEmpty);
    },
  );

  test(
    'Changed order, comment, category, missing or re-added rows abort before any write',
    () async {
      final api = _Indexes()..titles = [15];
      await api.login();
      for (final operation in [_edit, _remove]) {
        api.sort++;
        await expectLater(api.submit(operation), throwsStateError);
        api.sort--;
        api.comment += ' ';
        await expectLater(api.submit(operation), throwsStateError);
        api.comment = _row.item.comment;
        api.category = 3;
        await expectLater(api.submit(operation), throwsStateError);
        api.category = 0;
        api.rowOffset++;
        await expectLater(api.submit(operation), throwsStateError);
        api.rowOffset--;
        api.addedAt++;
        await expectLater(api.submit(operation), throwsStateError);
        api.addedAt--;
        api.titles = [];
        await expectLater(api.submit(operation), throwsStateError);
        api.titles = [15, 15];
        await expectLater(api.submit(operation), throwsStateError);
        api.titles = [15];
      }
      expect(api.writes, isEmpty);
    },
  );

  test(
    'Validation blocks empty, overlong, out of range and unchanged edits',
    () async {
      final api = _Indexes()..titles = [15];
      await api.login();
      for (final operation in [
        const BangumiIndexEdit.update(_index, '', 'X'),
        BangumiIndexEdit.update(_index, '&' * 17, ''),
        const BangumiIndexEdit.update(_index, 'My index', ''),
        const BangumiIndexEdit.editItem(
          _index,
          _row,
          comment: 'Public note',
          sort: 17,
        ),
        const BangumiIndexEdit.editItem(
          _index,
          _row,
          comment: '',
          sort: 0x1000000,
        ),
        const BangumiIndexEdit.editItem(_index, _row, comment: '', sort: -1),
        const BangumiIndexEdit.update(
          BangumiIndex(
            id: 7,
            title: 'My index',
            creator: _person,
            description: 'X',
          ),
          'My index',
          '',
        ),
      ]) {
        await expectLater(api.submit(operation), throwsArgumentError);
      }
      expect(api.writes, isEmpty);
    },
  );

  test(
    'A rejected write is recoverable. A mismatching read-back blocks every action on that title',
    () async {
      final api = _Indexes()
        ..titles = [15]
        ..reject = true;
      await api.login();
      await expectLater(
        api.submit(_remove),
        throwsA(
          isA<BangumiError>().having(
            (e) => e.english,
            'scope',
            contains('write:indices'),
          ),
        ),
      );
      expect(api.titles, [15]);
      api.reject = false;
      api.ignoreWrite = true;
      for (final action in [_remove, _remove, _edit, _add]) {
        await expectLater(
          api.submit(action),
          throwsA(isA<BangumiIndexUnconfirmed>()),
        );
      }
      expect(api.writes, hasLength(2));
      expect(api.session.pendingCount, 0);
    },
  );

  test(
    'A completed write with a failed verification GET stays protected across restart',
    () async {
      final api = _Indexes()..failVerification = true;
      await api.login();
      await expectLater(
        api.submit(_update),
        throwsA(isA<BangumiIndexUnconfirmed>()),
      );
      expect(api.title, _update.title);
      expect(api.writes, hasLength(1));
      final restart = _Indexes();
      await restart.session.bootstrap(fetchRemote: false);
      await expectLater(
        restart.submit(_update),
        throwsA(isA<BangumiIndexUnconfirmed>()),
      );
      expect(restart.writes, isEmpty);
    },
  );

  test(
    'Closing the sheet during an anonymous preflight cancels the item removal',
    () async {
      final api = _Indexes()
        ..titles = [15]
        ..holdSubjects = Completer<void>();
      await api.login();
      var open = true;
      final submit = api.session.writeIndex(
        _remove,
        expectedEpoch: api.session.epoch,
        active: () => open,
      );
      await api.started.future;
      open = false;
      api.holdSubjects!.complete();
      await expectLater(submit, throwsStateError);
      expect(api.writes, isEmpty);
    },
  );

  test(
    'Timeout persists a guard, including across restart and ordinary sync',
    () async {
      final api = _Indexes()..timeout = true;
      await api.login();
      await expectLater(
        api.submit(_create),
        throwsA(isA<BangumiIndexUnconfirmed>()),
      );
      expect(api.writes, hasLength(1));
      expect(api.session.pendingCount, 0);
      await api.session.refresh();
      expect(api.writes, hasLength(1));
      final restart = _Indexes();
      await restart.session.bootstrap(fetchRemote: false);
      await expectLater(
        restart.submit(_create),
        throwsA(isA<BangumiIndexUnconfirmed>()),
      );
      expect(restart.writes, isEmpty);
      await expectLater(
        restart.session.confirmIndexChecked(_create, expectedEpoch: -1),
        throwsStateError,
      );
      await restart.session.confirmIndexChecked(
        _create,
        expectedEpoch: restart.session.epoch,
      );
      expect(restart.writes, isEmpty);
      await restart.submit(_create);
      expect(restart.writes, hasLength(1));
    },
  );

  test(
    'Explicit scope rejection is recoverable, offline writes are never queued',
    () async {
      final api = _Indexes()..reject = true;
      await api.login();
      await expectLater(
        api.submit(_create),
        throwsA(
          isA<BangumiError>().having(
            (e) => e.english,
            'scope',
            contains('write:indices'),
          ),
        ),
      );
      expect(api.session.authenticated, isTrue);
      expect(api.session.pendingCount, 0);
      api.reject = false;
      expect((await api.submit(_create)).id, 7);
      expect(api.writes, hasLength(2));
    },
  );

  test(
    'Double taps and sign-out during a preflight cannot duplicate or redirect writes',
    () async {
      final api = _Indexes()..holdWrite = Completer<void>();
      await api.login();
      final first = api.submit(_create);
      await api.started.future;
      await expectLater(api.submit(_create), throwsStateError);
      api.holdWrite!.complete();
      await first;
      expect(api.writes, hasLength(1));
      final other = _Indexes()..holdSubjects = Completer<void>();
      await other.login();
      final submission = other.submit(_add);
      await other.started.future;
      await other.session.logout();
      other.holdSubjects!.complete();
      await expectLater(submission, throwsStateError);
      expect(other.writes, isEmpty);
    },
  );

  testWidgets(
    'Public profile creation previews an ID before adding a title to the new index',
    (t) async {
      final api = _Indexes();
      await api.show(t, BgmUserPage(controller: api.app, username: 'alice'));
      await _tap(t, find.text('Indexes'));
      await _tap(t, find.text('New index'));
      await t.enterText(find.byType(TextField).first, 'My index');
      await t.enterText(find.byType(TextField).last, 'Description');
      expect(api.writes, isEmpty);
      await _tap(t, find.text('Create publicly'));
      expect(api.writes, hasLength(1));
      await _tap(t, find.text('Add a title'));
      await t.enterText(
        find.byType(TextField),
        'https://example.invalid/subject/15',
      );
      await _tap(t, find.text('Preview title'));
      expect(find.text('Enter a Bangumi subject ID or URL.'), findsOneWidget);
      await t.enterText(find.byType(TextField), 'https://bgm.tv/subject/15');
      await _tap(t, find.text('Preview title'));
      expect(
        find.descendant(
          of: find.byType(NouveauGlassBottomSheet),
          matching: find.text('A show'),
        ),
        findsOneWidget,
      );
      expect(api.writes, hasLength(1));
      await t.enterText(find.byType(TextField).first, '4');
      await t.enterText(find.byType(TextField).last, 'A note');
      await _tap(t, find.text('Confirm addition'));
      expect(api.writes, hasLength(2));
      expect(api.writes.last.data, {
        'subject_id': 15,
        'sort': 4,
        'comment': 'A note',
      });
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'Save and remove require separate confirmations and expire on account change',
    (t) async {
      final api = _Indexes()
        ..owner = _other
        ..titles = [15];
      await api.show(
        t,
        BgmIndexPage(controller: api.app, id: 7),
        chinese: true,
      );
      expect(find.text('编辑目录'), findsNothing);
      expect(find.text('添加条目'), findsNothing);
      expect(find.byTooltip('管理目录条目'), findsNothing);
      await _tap(t, find.text('收藏目录'));
      expect(api.writes, isEmpty);
      await _tap(t, find.text('确认收藏'));
      expect(api.writes.single.method, 'POST');
      await _tap(t, find.text('取消收藏目录'));
      await _tap(t, find.text('取消'));
      expect(api.writes, hasLength(1));
      await _tap(t, find.text('取消收藏目录'));
      await _tap(t, find.text('确认取消收藏'));
      expect(api.writes.last.method, 'DELETE');
      await _tap(t, find.text('收藏目录'));
      await api.session.logout();
      await t.pumpAndSettle();
      expect(find.text('确认收藏'), findsNothing);
      expect(api.writes, hasLength(2));
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'Cancel remains available while checking a large index before removal',
    (t) async {
      final api = _Indexes()..titles = [15];
      await api.show(t, BgmIndexPage(controller: api.app, id: 7));
      await _tap(t, find.byTooltip('Manage index title'));
      await _tap(t, find.text('Remove from index'));
      api.holdSubjects = Completer<void>();
      await t.ensureVisible(find.text('Remove title'));
      await t.pumpAndSettle();
      await t.tap(find.text('Remove title'));
      for (var frame = 0; frame < 30 && !api.started.isCompleted; frame++) {
        await t.pump(const Duration(milliseconds: 16));
      }
      expect(api.started.isCompleted, isTrue);
      await t.ensureVisible(find.text('Cancel'));
      await t.pump();
      await t.tap(find.text('Cancel'));
      await t.pumpAndSettle();
      expect(find.text('Remove title'), findsNothing);
      api.holdSubjects!.complete();
      await t.pumpAndSettle();
      expect(api.writes, isEmpty);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'Index owner can inspect and revise the public metadata before a single write',
    (t) async {
      final api = _Indexes()..description = 'Initial summary';
      await api.show(t, BgmIndexPage(controller: api.app, id: 7));
      await _tap(t, find.text('Edit index'));
      expect(
        t.widget<TextField>(find.byType(TextField).first).controller!.text,
        'My index',
      );
      expect(
        t.widget<TextField>(find.byType(TextField).last).controller!.text,
        'Initial summary',
      );
      await t.enterText(find.byType(TextField).last, '');
      await _tap(t, find.text('Preview changes'));
      expect(
        find.textContaining('To clear an existing description'),
        findsOneWidget,
      );
      await t.enterText(find.byType(TextField).first, 'New title');
      await t.enterText(find.byType(TextField).last, 'Next summary');
      await _tap(t, find.text('Preview changes'));
      expect(find.text('Previous description'), findsOneWidget);
      expect(find.text('New description'), findsOneWidget);
      expect(find.text('Next summary'), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
      await _tap(t, find.text('Back to edit'));
      await t.enterText(find.byType(TextField).first, 'Final title');
      await _tap(t, find.text('Preview changes'));
      expect(api.writes, isEmpty);
      await _tap(t, find.text('Confirm changes'));
      expect(api.writes.single.data, {
        'title': 'Final title',
        'description': 'Next summary',
      });
      expect(find.text('Final title'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'Changing a title note preserves its exact sort value and removal has an independent confirmation',
    (t) async {
      final api = _Indexes()..titles = [15];
      await api.show(
        t,
        BgmIndexPage(controller: api.app, id: 7),
        chinese: true,
      );
      await _tap(t, find.byTooltip('管理目录条目'));
      await _tap(t, find.text('编辑评语与排序'));
      expect(
        t.widget<TextField>(find.byType(TextField).first).controller!.text,
        '17',
      );
      expect(
        t.widget<TextField>(find.byType(TextField).last).controller!.text,
        'Public note',
      );
      await t.enterText(find.byType(TextField).last, '新的目录评语');
      await _tap(t, find.text('预览修改'));
      expect(find.text('原评语'), findsOneWidget);
      expect(find.text('新评语'), findsOneWidget);
      expect(find.text('新的目录评语'), findsOneWidget);
      expect(api.writes, isEmpty);
      await _tap(t, find.text('确认修改'));
      expect(api.writes.single.data, {'comment': '新的目录评语', 'sort': 17});
      await _tap(t, find.byTooltip('管理目录条目'));
      await _tap(t, find.text('从目录移除'));
      expect(find.text('当前评语'), findsOneWidget);
      expect(find.text('Item 15 · #15'), findsOneWidget);
      expect(find.textContaining('仅从此公开目录移除'), findsOneWidget);
      await _tap(t, find.text('取消'));
      expect(api.writes, hasLength(1));
      await _tap(t, find.byTooltip('管理目录条目'));
      await _tap(t, find.text('从目录移除'));
      await _tap(t, find.text('确认移除条目'));
      expect(api.writes, hasLength(2));
      expect(api.writes.last.uri.path, '/v0/indices/7/subjects/15');
      expect(api.writes.last.method, 'DELETE');
      expect(find.byTooltip('管理目录条目'), findsNothing);
      expect(find.text('My index'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'A title re-added on the web blocks removal and account changes dismiss confirmation',
    (t) async {
      final api = _Indexes()..titles = [15];
      await api.show(t, BgmIndexPage(controller: api.app, id: 7));
      await _tap(t, find.byTooltip('Manage index title'));
      await _tap(t, find.text('Remove from index'));
      api.rowOffset++;
      await _tap(t, find.text('Remove title'));
      expect(
        find.textContaining('The index or title changed.'),
        findsOneWidget,
      );
      expect(api.writes, isEmpty);
      await api.session.logout();
      await t.pumpAndSettle();
      expect(find.text('Remove title'), findsNothing);
      expect(find.text('Edit index'), findsNothing);
      expect(api.writes, isEmpty);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'An ambiguous save displays a manual review without an implicit retry',
    (t) async {
      final api = _Indexes()
        ..owner = _other
        ..timeout = true;
      await api.show(t, BgmIndexPage(controller: api.app, id: 7));
      await _tap(t, find.text('Save index'));
      await _tap(t, find.text('Confirm save'));
      expect(find.textContaining('unconfirmed'), findsOneWidget);
      expect(find.text('Confirm save'), findsNothing);
      await _tap(t, find.byType(Checkbox));
      await _tap(t, find.text('Finish review'));
      expect(api.writes, hasLength(1));
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'A timeout preserves the exact title being reviewed without replaying a deletion',
    (t) async {
      final api = _Indexes()
        ..titles = [15]
        ..timeout = true;
      await api.show(t, BgmIndexPage(controller: api.app, id: 7));
      await _tap(t, find.byTooltip('Manage index title'));
      await _tap(t, find.text('Remove from index'));
      await _tap(t, find.text('Remove title'));
      expect(find.text('Item 15 · #15'), findsOneWidget);
      expect(find.textContaining('unconfirmed'), findsOneWidget);
      expect(find.text('Remove title'), findsNothing);
      await _tap(t, find.byType(Checkbox));
      await _tap(t, find.text('Finish review'));
      expect(api.writes.single.method, 'DELETE');
      expect(api.writes.single.uri.path, '/v0/indices/7/subjects/15');
      expect(api.titles, [15]);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'Subject indexes offer an existing public directory with a separate final confirmation',
    (t) async {
      final api = _Indexes();
      await api.show(
        t,
        BgmCommunity(controller: api.app, subject: _show),
        chinese: true,
      );
      await _tap(t, find.text('目录'));
      await _tap(t, find.byTooltip('添加到我的目录'));
      await _tap(t, find.text('My index'));
      expect(api.writes, isEmpty);
      expect(
        find.descendant(
          of: find.byType(NouveauGlassBottomSheet),
          matching: find.text('A show'),
        ),
        findsOneWidget,
      );
      await _tap(t, find.text('确认添加'));
      expect(api.writes.single.data['subject_id'], 15);
      expect(t.takeException(), isNull);
    },
  );
}
