import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/data/bangumi/bangumi_store.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/state/bangumi_session.dart';
import 'package:shiori/ui/bangumi/community.dart';
import 'package:shiori/ui/bangumi/profile.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'support/credential_fixture.dart';

const _alice = BangumiUser(id: 4, username: 'haruka', nickname: 'Haruka');
const _bob = BangumiUser(id: 6, username: 'ren', nickname: 'Ren');
const _show = BangumiSubject(
  id: 15,
  name: 'Harbor Signal',
  nameCn: '海港灯号',
  type: 2,
);
const _showFullwidth = BangumiSubject(
  id: 12345,
  name: 'Cloud Postcard',
  nameCn: '云端明信片',
  type: 2,
);

class _DelayedStore extends BangumiStore {
  Completer<void>? holdClear;
  Completer<void> clearStarted = Completer<void>();

  @override
  Future<void> markIndex(int id, String operation, bool pending) async {
    if (!pending && holdClear != null) {
      if (!clearStarted.isCompleted) clearStarted.complete();
      await holdClear!.future;
    }
    await super.markIndex(id, operation, pending);
  }
}

class _FakeIndexes {
  _FakeIndexes() {
    final dio = Dio();
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (request, handler) async {
          calls.add(request);
          final path = request.uri.path;
          final isWrite = request.method != 'GET';
          if (isWrite && holdWrite != null) {
            if (!writeStarted.isCompleted) writeStarted.complete();
            await holdWrite!.future;
          }
          if (!isWrite && path == '/v0/subjects/12345' && holdSubject != null) {
            if (!subjectStarted.isCompleted) subjectStarted.complete();
            await holdSubject!.future;
          }
          if (isWrite && timeoutWrites) {
            handler.reject(
              DioException(
                requestOptions: request,
                type: DioExceptionType.receiveTimeout,
              ),
            );
            return;
          }
          if (isWrite) {
            if (path == '/v0/indices/7/subjects') {
              final sid = request.data['subject_id'] as int;
              if (!titles.contains(sid)) titles.add(sid);
              sort = request.data['sort'] as int? ?? 0;
              comment = request.data['comment'] as String? ?? '';
            } else if (path == '/v0/indices/7/subjects/15') {
              sort = request.data['sort'] as int? ?? sort;
              comment = request.data['comment'] as String? ?? comment;
            }
          }
          final offset = request.queryParameters['offset'] as int? ?? 0;
          final data = switch (path) {
            '/v0/me' => _alice.toJson(),
            '/p1/indexes/7' => {
              'id': 7,
              'uid': owner.id,
              'user': owner.toJson(),
              'title': title,
              'desc': description,
              'private': false,
              'total': titles.length,
            },
            '/v0/indices/7' => {
              'id': 7,
              'title': title,
              'desc': description,
              'creator': {'username': owner.username},
              'total': titles.length,
            },
            '/p1/indexes/7/related' => {
              'total': titles.length,
              'data': titles
                  .skip(offset)
                  .take(10)
                  .map(
                    (id) => {
                      'id': id + 100,
                      'rid': 7,
                      'sid': id,
                      'cat': 0,
                      'type': 2,
                      'order': sort,
                      'createdAt': 123,
                      'comment': comment,
                      'award': '',
                    },
                  )
                  .toList(),
            },
            '/v0/indices/7/subjects' when isWrite =>
              (request.data['subject_id'] == 12345 ? _showFullwidth : _show)
                  .toJson(),
            '/v0/indices/7/subjects' => {
              'data': titles
                  .skip(offset)
                  .take(10)
                  .map(
                    (id) => {
                      'id': id,
                      'name': id == 12345 ? 'Cloud Postcard' : 'Harbor Signal',
                      'name_cn': id == 12345 ? '云端明信片' : '海港灯号',
                      'type': 2,
                      'comment': comment,
                      'added_at': 123,
                    },
                  )
                  .toList(),
              'limit': 10,
              'offset': offset,
              'total': titles.length,
            },
            '/v0/indices/7/subjects/15' => _show.toJson(),
            '/v0/indices/7/collect' => null,
            '/v0/subjects/15' => _show.toJson(),
            '/v0/subjects/12345' => _showFullwidth.toJson(),
            '/p1/users/haruka' => _alice.toJson(),
            '/p1/users/haruka/indexes' => {
              'total': 1,
              'data': [
                {'id': 7, 'title': title, 'total': titles.length},
              ],
            },
            _ => {'total': 0, 'data': []},
          };
          handler.resolve(
            Response(requestOptions: request, statusCode: 200, data: data),
          );
        },
      ),
    );
    store = _DelayedStore();
    app = AppController(
      bangumi: BangumiSession(
        client: BangumiClient(dio: dio),
        store: store,
      ),
    );
    addTearDown(() => dio.close(force: true));
    addTearDown(app.dispose);
  }

  late final _DelayedStore store;
  late final AppController app;
  BangumiSession get session => app.bangumi;
  BangumiUser owner = _alice;
  String title = '海边动画清单';
  String description = '虚构示例目录';
  String comment = '值得重温';
  int sort = 17;
  List<int> titles = [];
  bool timeoutWrites = false;
  final calls = <RequestOptions>[];
  Completer<void>? holdWrite;
  Completer<void>? holdSubject;
  Completer<void> writeStarted = Completer<void>();
  Completer<void> subjectStarted = Completer<void>();

  List<RequestOptions> get writes =>
      calls.where((r) => r.method != 'GET').toList();

  Future<void> login() async {
    await session.bootstrap(fetchRemote: false);
    await session.setAutoSync(false);
    await session.login('fixture-token');
  }

  Future<void> show(
    WidgetTester t,
    Widget page, {
    bool chinese = true,
    Brightness brightness = Brightness.light,
  }) async {
    await t.runAsync(login);
    t.view.physicalSize = const Size(390, 844);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        locale: (chinese ? AppLanguage.zh : AppLanguage.en).locale,
        supportedLocales: AppLanguage.supportedLocales,
        localizationsDelegates: AppLanguage.localizationsDelegates,
        theme: buildNouveauTheme(BotanicalPalette.coralRose, brightness),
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

Future<void> _waitFor(WidgetTester t, Completer<void> signal) async {
  await t.pump();
  for (var i = 0; i < 40 && !signal.isCompleted; i++) {
    await t.pump(const Duration(milliseconds: 16));
  }
  expect(signal.isCompleted, isTrue);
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

  testWidgets(
    'Fullwidth subject ID and sort values succeed while invalid inputs stay untouched',
    (t) async {
      final api = _FakeIndexes();
      await api.show(t, BgmIndexPage(controller: api.app, id: 7));
      await _tap(t, find.text('添加条目'));

      final idField = find.byType(TextField).first;
      for (final bad in [
        '０',
        '1.5',
        '1 2',
        '1\n2',
        '-1',
        'abc',
        '1000000000',
      ]) {
        await t.enterText(idField, bad);
        await _tap(t, find.byKey(const ValueKey('bangumi-index-submit')));
        final actual = t.widget<TextField>(idField).controller!.text;
        expect(
          find.text('请输入 Bangumi 条目 ID 或链接'),
          findsOneWidget,
          reason: 'id bad=${bad.codeUnits} actual=${actual.codeUnits}',
        );
        expect(actual, bad);
      }
      expect(
        api.calls.where((r) => r.uri.path.startsWith('/v0/subjects/')),
        isEmpty,
      );

      await t.enterText(idField, '１２３４５');
      await _tap(t, find.byKey(const ValueKey('bangumi-index-submit')));
      expect(find.text('云端明信片'), findsOneWidget);

      final orderField = find.byType(TextField).first;
      for (final bad in [
        '1.5',
        '1 2',
        '1\n2',
        '-1',
        'abc',
        '１．５',
        '16777216',
      ]) {
        await t.enterText(orderField, bad);
        await _tap(t, find.byKey(const ValueKey('bangumi-index-submit')));
        final actual = t.widget<TextField>(orderField).controller!.text;
        expect(
          find.text('请检查条目，排序值应在 0 至 16777215 之间'),
          findsOneWidget,
          reason: 'order bad=${bad.codeUnits} actual=${actual.codeUnits}',
        );
        expect(actual, bad);
      }
      expect(api.writes, isEmpty);

      // Fullwidth order succeeds.
      await t.enterText(orderField, '１２');
      await _tap(t, find.byKey(const ValueKey('bangumi-index-submit')));
      expect(api.writes.single.data['subject_id'], 12345);
      expect(api.writes.single.data['sort'], 12);
      expect(find.byType(NouveauGlassBottomSheet), findsNothing);

      // Empty order on add still defaults to 0.
      await _tap(t, find.widgetWithText(NouveauVineButton, '添加条目'));
      await t.enterText(find.byType(TextField).first, '15');
      await _tap(t, find.byKey(const ValueKey('bangumi-index-submit')));
      await t.enterText(find.byType(TextField).first, '');
      await _tap(t, find.byKey(const ValueKey('bangumi-index-submit')));
      expect(api.writes.last.data['subject_id'], 15);
      expect(api.writes.last.data['sort'], 0);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('Fullwidth order zero succeeds when editing an existing item', (
    t,
  ) async {
    final api = _FakeIndexes()..titles = [15];
    await api.show(t, BgmIndexPage(controller: api.app, id: 7));
    await _tap(t, find.byTooltip('管理目录条目'));
    await _tap(t, find.text('编辑评语与排序'));

    final orderField = find.byType(TextField).first;
    await t.enterText(orderField, '1.5');
    await _tap(t, find.byKey(const ValueKey('bangumi-index-submit')));
    expect(find.text('请检查条目，排序值应在 0 至 16777215 之间'), findsOneWidget);
    expect(t.widget<TextField>(orderField).controller!.text, '1.5');

    await t.enterText(orderField, '０');
    await _tap(t, find.byKey(const ValueKey('bangumi-index-submit')));
    await _tap(t, find.byKey(const ValueKey('bangumi-index-submit')));
    expect(api.writes.single.data['sort'], 0);
    expect(t.takeException(), isNull);
  });

  testWidgets('Rapid double-taps on non-owner _IndexActions open one sheet', (
    t,
  ) async {
    final api = _FakeIndexes()..owner = _bob;
    await api.show(t, BgmIndexPage(controller: api.app, id: 7));

    final saveBtn = find.text('收藏目录');
    await t.tap(saveBtn);
    await t.tap(saveBtn, warnIfMissed: false);
    await t.pumpAndSettle();
    expect(find.byType(NouveauGlassBottomSheet), findsOneWidget);
    await _tap(t, find.text('取消'));
    expect(find.byType(NouveauGlassBottomSheet), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets(
    'Rapid double-taps on owner _IndexActions and BgmCommunity open one sheet',
    (t) async {
      final ownApi = _FakeIndexes();
      await ownApi.show(
        t,
        BgmIndexPage(key: UniqueKey(), controller: ownApi.app, id: 7),
      );
      final addBtn = find.text('添加条目');
      await t.tap(addBtn);
      await t.tap(addBtn, warnIfMissed: false);
      await t.pumpAndSettle();
      expect(find.byType(NouveauGlassBottomSheet), findsOneWidget);
      await _tap(t, find.text('取消'));
      expect(find.byType(NouveauGlassBottomSheet), findsNothing);

      final communityApi = _FakeIndexes();
      await communityApi.show(
        t,
        BgmCommunity(
          key: UniqueKey(),
          controller: communityApi.app,
          subject: _show,
        ),
      );
      await _tap(t, find.text('目录'));
      final addToIndex = find.byTooltip('添加到我的目录');
      await t.tap(addToIndex);
      await t.tap(addToIndex, warnIfMissed: false);
      await t.pumpAndSettle();
      expect(find.text('选择我的目录'), findsOneWidget);
      Navigator.of(t.element(find.text('选择我的目录'))).pop();
      await t.pumpAndSettle();
      expect(find.text('选择我的目录'), findsNothing);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'Busy editor excludes focus and disables fields and Cancel during writes',
    (t) async {
      final api = _FakeIndexes();
      await api.show(t, BgmIndexPage(controller: api.app, id: 7));
      await _tap(t, find.text('添加条目'));
      await t.enterText(find.byType(TextField).first, '15');
      await _tap(t, find.byKey(const ValueKey('bangumi-index-submit')));
      await t.enterText(find.byType(TextField).first, '3');

      api.holdWrite = Completer<void>();
      api.writeStarted = Completer<void>();
      await t.ensureVisible(find.byKey(const ValueKey('bangumi-index-submit')));
      await t.pump();
      await t.tap(find.byKey(const ValueKey('bangumi-index-submit')));
      await _waitFor(t, api.writeStarted);

      final fieldExclude = t.widget<ExcludeFocus>(
        find
            .ancestor(
              of: find.byType(NouveauTextField).first,
              matching: find.byType(ExcludeFocus),
            )
            .first,
      );
      expect(fieldExclude.excluding, isTrue);

      final changeButton = t.widget<NouveauIconButton>(
        find.ancestor(
          of: find.byTooltip('更换条目'),
          matching: find.byType(NouveauIconButton),
        ),
      );
      expect(changeButton.onPressed, isNull);

      final cancelButton = t.widget<NouveauVineButton>(
        find.ancestor(
          of: find.text('取消'),
          matching: find.byType(NouveauVineButton),
        ),
      );
      expect(cancelButton.onPressed, isNull);

      final popScope = t.widget<PopScope>(
        find.ancestor(
          of: find.byType(NouveauGlassBottomSheet),
          matching: find.byType(PopScope),
        ),
      );
      expect(popScope.canPop, isFalse);

      final submitButton = t.widget<NouveauVineButton>(
        find.byKey(const ValueKey('bangumi-index-submit')),
      );
      expect(submitButton.onPressed, isNull);

      api.holdWrite!.complete();
      await t.pumpAndSettle();
      expect(find.byType(NouveauGlassBottomSheet), findsNothing);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'Busy review excludes focus and disables Check on Bangumi and Cancel',
    (t) async {
      final api = _FakeIndexes()
        ..owner = _bob
        ..timeoutWrites = true;
      await api.show(t, BgmIndexPage(controller: api.app, id: 7));
      await _tap(t, find.text('收藏目录'));
      await _tap(t, find.byKey(const ValueKey('bangumi-index-submit')));
      expect(find.text('在 Bangumi 核对'), findsOneWidget);

      await _tap(t, find.byType(Checkbox));
      api.store.holdClear = Completer<void>();
      api.store.clearStarted = Completer<void>();
      await t.ensureVisible(find.byKey(const ValueKey('bangumi-index-submit')));
      await t.pump();
      await t.tap(find.byKey(const ValueKey('bangumi-index-submit')));
      await _waitFor(t, api.store.clearStarted);

      final checkButtonFinder = find.ancestor(
        of: find.text('在 Bangumi 核对'),
        matching: find.byType(NouveauButton),
      );
      final checkExclude = t.widget<ExcludeFocus>(
        find
            .ancestor(
              of: checkButtonFinder,
              matching: find.byType(ExcludeFocus),
            )
            .first,
      );
      expect(checkExclude.excluding, isTrue);

      final checkButton = t.widget<NouveauButton>(checkButtonFinder);
      expect(checkButton.onPressed, isNull);

      final checkboxTile = t.widget<NouveauCheckboxTile>(
        find.byType(NouveauCheckboxTile),
      );
      expect(checkboxTile.onChanged, isNull);

      final cancelButton = t.widget<NouveauVineButton>(
        find.ancestor(
          of: find.text('取消'),
          matching: find.byType(NouveauVineButton),
        ),
      );
      expect(cancelButton.onPressed, isNull);

      final popScope = t.widget<PopScope>(
        find.ancestor(
          of: find.byType(NouveauGlassBottomSheet),
          matching: find.byType(PopScope),
        ),
      );
      expect(popScope.canPop, isFalse);

      api.store.holdClear!.complete();
      await t.pumpAndSettle();
      expect(find.byType(NouveauGlassBottomSheet), findsNothing);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('Mid-flight account switch during lookup invalidates the sheet', (
    t,
  ) async {
    final api = _FakeIndexes();
    await api.show(t, BgmIndexPage(controller: api.app, id: 7));
    await _tap(t, find.text('添加条目'));
    await t.enterText(find.byType(TextField).first, '１２３４５');

    api.holdSubject = Completer<void>();
    api.subjectStarted = Completer<void>();
    await t.tap(find.byKey(const ValueKey('bangumi-index-submit')));
    await _waitFor(t, api.subjectStarted);

    // Pre-flight lookup keeps Cancel enabled (Option A) while fields lose focus.
    final cancelButton = t.widget<NouveauVineButton>(
      find.ancestor(
        of: find.text('取消'),
        matching: find.byType(NouveauVineButton),
      ),
    );
    expect(cancelButton.onPressed, isNotNull);
    final fieldExclude = t.widget<ExcludeFocus>(
      find
          .ancestor(
            of: find.byType(NouveauTextField).first,
            matching: find.byType(ExcludeFocus),
          )
          .first,
    );
    expect(fieldExclude.excluding, isTrue);

    await api.session.logout();
    await t.pump();
    api.holdSubject!.complete();
    await t.pumpAndSettle();

    expect(find.text('账号已变更，请重新打开'), findsOneWidget);
    expect(api.writes, isEmpty);
    expect(t.takeException(), isNull);
  });
}
