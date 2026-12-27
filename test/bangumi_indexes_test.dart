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
              : path == '/v0/indices/7/subjects'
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
          final data = switch (path) {
            '/v0/me' => _person.toJson(),
            '/v0/indices' || '/v0/indices/7' => {
              'id': 7,
              'title': 'My index',
              'creator': owner.toJson(),
              'total': titles.length,
            },
            '/v0/indices/7/collect' => null,
            '/v0/indices/7/subjects' when write => _show.toJson(),
            '/v0/indices/7/subjects' => {
              'data': titles
                  .skip(offset as int)
                  .take(1)
                  .map((id) => {'id': id, 'name': 'Item $id', 'type': 2})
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
              statusCode: write && reject ? 403 : 200,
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
        expect(call.uri.host, 'api.bgm.tv');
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
            .where((r) => r.uri.path.endsWith('/subjects'))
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
      final api = _Indexes()..owner = _other;
      await api.show(
        t,
        BgmIndexPage(controller: api.app, id: 7),
        chinese: true,
      );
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
