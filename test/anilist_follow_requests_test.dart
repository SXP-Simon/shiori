import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/anilist/notifications.dart';
import 'package:shiori/ui/anilist/user.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'support/anilist_fixture.dart';
import 'support/credential_fixture.dart';

const _alice = {'id': 31, 'name': 'Alice', 'followRequestNote': 'Hi there'};
const _bob = {'id': 32, 'name': 'Bob'};
const _me = {'id': 7, 'name': 'Reader', 'unreadNotificationCount': 5};
const _other = {'id': 8, 'name': 'Other'};

class _Social {
  final api = AniListFixture();
  late final controller = AppController(anilist: api.client);
  final received = <AniListJson>[_alice, _bob];
  final writes = <String>[];
  final pages = <int>[];
  bool pending = false;
  bool following = false;
  bool fail = false;
  Completer<AniListJson>? delayedWrite;
  Completer<AniListJson>? delayedRead;

  FutureOr<AniListJson> respond(String q, AniListJson vars) {
    final other = api.calls.last.headers['Authorization'] == 'Bearer second';
    final viewer = other ? _other : _me;
    if (q.trimLeft().startsWith('mutation')) {
      final field = RegExp(r'(\w+)\(userId:').firstMatch(q)!.group(1)!;
      writes.add(field);
      if (delayedWrite != null) return delayedWrite!.future;
      if (fail) return {field: null};
      final id = vars['id'];
      if (field == 'ApproveFollowRequest' || field == 'DeclineFollowRequest') {
        received.removeWhere((e) => e['id'] == id);
        return {
          field: {'id': id, 'isFollower': field == 'ApproveFollowRequest'},
        };
      }
      pending = field == 'ToggleFollow' && !following;
      return {
        field: {
          'id': id,
          'isFollowing': following,
          'isFollowRequested': pending,
        },
      };
    }
    final sent = q.contains('sentFollowRequests');
    if (sent || q.contains('followRequests')) {
      final page = vars['page'] as int;
      pages.add(page);
      if (!other && delayedRead != null) return delayedRead!.future;
      return {
        'Viewer': viewer,
        'Page': {
          'pageInfo': {
            'hasNextPage': !sent && !other && received.length > page,
          },
          if (sent)
            'sentFollowRequests': [if (pending) _bob]
          else
            'followRequests': other
                ? [_bob]
                : received.skip(page - 1).take(1).toList(),
        },
      };
    }
    if (q.contains('Viewer')) return {'Viewer': viewer};
    if (q.contains('User(')) {
      return {
        'User': vars['id'] == 7 || vars['name'] == 'Reader'
            ? _me
            : {
                ..._bob,
                'isLocked': true,
                'isFollowing': following,
                'isFollowRequested': pending,
              },
      };
    }
    return {
      'Page': {
        'users': [_alice],
        'mutualFollowers': [_bob],
        'notifications': [
          {'id': 925, 'type': 'FOLLOW_REQUEST', 'user': _bob},
        ],
      },
    };
  }

  Widget profile({bool own = false, bool social = true}) => AniListUserScreen(
    controller: controller,
    initial: AniListRef(
      kind: AniListKind.user,
      id: own ? 7 : 32,
      name: own ? 'Reader' : 'Bob',
    ),
    section: social ? 'social' : '',
  );

  Future<void> open(
    WidgetTester t,
    Widget child, {
    bool login = true,
    BotanicalPalette palette = BotanicalPalette.azure,
    Size size = const Size(360, 710),
    double scale = 1.3,
  }) async {
    SharedPreferences.setMockInitialValues({'shiori_app_language_v1': 'zh'});
    api.respond = respond;
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    addTearDown(controller.dispose);
    await t.runAsync(() async {
      await controller.bootstrap(fetchRemote: false);
      if (login) await controller.connectAniListWithToken('first');
    });
    await t.pumpWidget(
      MaterialApp(
        locale: AppLanguage.zh.locale,
        supportedLocales: AppLanguage.supportedLocales,
        localizationsDelegates: AppLanguage.localizationsDelegates,
        theme: buildNouveauTheme(palette, Brightness.dark),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: child,
      ),
    );
    await t.pumpAndSettle();
  }

  Future<void> switchAccount(WidgetTester t) async {
    final result = controller.connectAniListWithToken('second');
    await t.pumpAndSettle();
    await result;
  }
}

Future<void> _tap(WidgetTester t, String label) async {
  final button = find.text(label);
  await t.ensureVisible(button);
  await t.pumpAndSettle();
  await t.tap(button);
  await t.pumpAndSettle();
}

void main() {
  setUp(mockCredentials);
  test(
    'Only an authenticated matching viewer can load private notes',
    () async {
      final api = AniListFixture();
      final client = api.client;
      await expectLater(
        client.fetchFollowRequests(token: ' ', viewerId: 7),
        throwsStateError,
      );
      await expectLater(
        client.fetchMutualFollowers(token: '', userId: 7),
        throwsStateError,
      );
      await expectLater(
        client.cancelFollowRequest(token: '', userId: 31),
        throwsStateError,
      );
      await expectLater(
        client.respondToFollowRequest(token: 'a', userId: 0, approve: true),
        throwsArgumentError,
      );
      expect(api.calls, isEmpty);
      api.respond = (_, _) => {
        'Viewer': _me,
        'Page': {
          'followRequests': [
            null,
            {'id': -1},
            _me,
            _alice,
          ],
          'pageInfo': {'hasNextPage': true},
        },
      };
      await expectLater(
        client.fetchFollowRequests(token: 'a', viewerId: 8),
        throwsStateError,
      );
      final page = await client.fetchFollowRequests(
        token: 'a',
        viewerId: 7,
        page: 2,
      );
      expect(page.hasNext, isTrue);
      expect(page.items.single.note, 'Hi there');
      expect(page.items.single.user.subtitle, isEmpty);
      expect(page.items.single.user.siteUrl, 'https://anilist.co/user/Alice');
      expect(api.variables, {'page': 2});
      expect(api.calls.last.headers['Authorization'], 'Bearer a');
      expect(api.query, contains('followRequestNote'));
      expect(api.query, isNot(contains('sentFollowRequests')));
      api.respond = (_, _) => {
        'CancelFollowRequest': {'id': 32, 'isFollowRequested': false},
        'DeclineFollowRequest': {'id': 31, 'isFollower': true},
      };
      await expectLater(
        client.cancelFollowRequest(token: 'a', userId: 31),
        throwsStateError,
      );
      await expectLater(
        client.respondToFollowRequest(token: 'a', userId: 31, approve: false),
        throwsStateError,
      );
    },
  );

  testWidgets(
    'Social tabs protect private lists, rebase pagination and reload after cancellation',
    (t) async {
      final app = _Social()..pending = true;
      await app.open(
        t,
        app.profile(own: true),
        palette: BotanicalPalette.celadon,
      );
      expect(app.pages, isEmpty);
      await _tap(t, '收到的申请');
      expect(find.text('收到的申请').hitTestable(), findsOneWidget);
      expect(find.text('Hi there'), findsOneWidget);
      await _tap(t, '加载更多');
      expect(app.pages, [1, 2]);
      expect(find.text('Bob'), findsOneWidget);
      await _tap(t, '发出的申请');
      expect(find.text('发出的申请').hitTestable(), findsOneWidget);
      expect(app.api.query, contains('sentFollowRequests'));
      expect(find.text('Hi there'), findsNothing);
      await _tap(t, '撤回申请');
      expect(app.writes, isEmpty);
      await _tap(t, '确认撤回申请');
      expect(app.writes, ['CancelFollowRequest']);
      expect(find.text('暂无等待回复的申请'), findsOneWidget);
      await _tap(t, '共同关注者');
      expect(app.api.query, contains('mutualFollowers(userId:'));
      expect(app.api.variables, {'id': 7, 'page': 1});
      await app.switchAccount(t);
      expect(find.text('收到的申请'), findsNothing);
      expect(find.text('发出的申请'), findsNothing);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'Historical notifications never authorize a decision or reset unread count',
    (t) async {
      final app = _Social();
      await app.open(
        t,
        AniListNotificationsScreen(controller: app.controller),
        palette: BotanicalPalette.coralRose,
        size: const Size(280, 560),
        scale: 1.6,
      );
      expect(find.text('Bob · 请求关注你'), findsOneWidget);
      expect(find.text('接受申请'), findsNothing);
      await _tap(t, '关注申请');
      expect(find.text('Hi there'), findsOneWidget);
      await _tap(t, '接受申请');
      expect(find.text('允许 Alice 关注你？'), findsOneWidget);
      expect(app.writes, isEmpty);
      app.fail = true;
      await _tap(t, '确认接受申请');
      expect(app.api.variables, {'id': 31});
      expect(find.text('处理关注申请失败'), findsOneWidget);
      app.fail = false;
      await _tap(t, '确认接受申请');
      expect(app.pages, [1, 1]);
      expect(find.text('Hi there'), findsNothing);
      await _tap(t, '拒绝申请');
      await _tap(t, '确认拒绝申请');
      expect(app.writes, [
        'ApproveFollowRequest',
        'ApproveFollowRequest',
        'DeclineFollowRequest',
      ]);
      expect(find.text('暂无待处理的关注申请'), findsOneWidget);
      expect(app.controller.anilistUser!.unreadNotifications, 5);
      expect(
        app.api.calls.any(
          (r) => r.data['query'].contains('resetNotificationCount:true'),
        ),
        isFalse,
      );
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'A public profile never exposes the private lists without login',
    (t) async {
      final app = _Social();
      await app.open(t, app.profile(own: true), login: false);
      final bound = app.controller.bindPublicAniListUser('Reader');
      await t.pumpAndSettle();
      await bound;
      expect(app.controller.anilistUser?.id, 7);
      expect(app.controller.isAniListAuthenticated, isFalse);
      expect(find.text('收到的申请'), findsNothing);
      expect(find.text('发出的申请'), findsNothing);
      expect(find.text('共同关注者'), findsNothing);
      await _tap(t, '关注者');
      expect(app.api.query, contains('followers('));
      expect(app.api.calls.last.headers.containsKey('Authorization'), isFalse);
      expect(app.pages, isEmpty);
    },
  );

  testWidgets('A late private page cannot appear under a new account', (
    t,
  ) async {
    final app = _Social()..delayedRead = Completer<AniListJson>();
    await app.open(t, AniListNotificationsScreen(controller: app.controller));
    await t.tap(find.text('关注申请'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));
    expect(app.pages, [1]);
    await app.switchAccount(t);
    expect(app.api.calls.last.headers['Authorization'], 'Bearer second');
    app.delayedRead!.complete({
      'Viewer': _me,
      'Page': {
        'followRequests': [_alice],
      },
    });
    await t.pumpAndSettle();
    expect(find.text('Bob'), findsOneWidget);
    expect(find.text('Hi there'), findsNothing);
    expect(app.writes, isEmpty);
  });

  testWidgets(
    'Double taps send once, and switching while saving hides the old decision',
    (t) async {
      final app = _Social()..delayedWrite = Completer<AniListJson>();
      await app.open(t, AniListNotificationsScreen(controller: app.controller));
      await _tap(t, '关注申请');
      await _tap(t, '拒绝申请');
      final submit = find.text('确认拒绝申请');
      await t.tap(submit);
      await t.tap(submit);
      await t.pumpAndSettle();
      expect(app.writes, ['DeclineFollowRequest']);
      expect(app.api.calls.last.headers['Authorization'], 'Bearer first');
      expect(find.text('正在提交…'), findsOneWidget);
      await app.switchAccount(t);
      expect(find.textContaining('Alice'), findsNothing);
      expect(find.text('Hi there'), findsNothing);
      expect(find.text('确认拒绝申请'), findsNothing);
      app.delayedWrite!.complete({
        'DeclineFollowRequest': {'id': 31, 'isFollower': false},
      });
      await t.pumpAndSettle();
      await _tap(t, '账号已变更，关闭');
      expect(find.text('Bob'), findsOneWidget);
      expect(app.pages, [1, 1]);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('An unsent note disappears when the viewer changes', (t) async {
    final app = _Social();
    await app.open(t, app.profile(social: false));
    await _tap(t, '附言申请');
    await t.enterText(find.byType(TextField), 'private draft');
    await app.switchAccount(t);
    expect(find.text('private draft', skipOffstage: false), findsNothing);
    expect(find.text('确认发送申请'), findsNothing);
    await _tap(t, '账号已变更，关闭');
    await _tap(t, '附言申请');
    expect(find.text('private draft'), findsNothing);
    await _tap(t, '返回');
    expect(app.writes, isEmpty);
  });

  testWidgets('Cancel on a linked profile refreshes the sent list on return', (
    t,
  ) async {
    final app = _Social()..pending = true;
    await app.open(t, app.profile(own: true));
    await _tap(t, '发出的申请');
    await _tap(t, 'Bob');
    await _tap(t, '撤回申请');
    await _tap(t, '确认撤回申请');
    expect(find.text('申请关注'), findsOneWidget);
    await t.tap(find.byTooltip('返回'));
    await t.pumpAndSettle();
    expect(app.writes, ['CancelFollowRequest']);
    expect(find.text('暂无等待回复的申请'), findsOneWidget);
  });

  testWidgets(
    'A lost toggle response is read back instead of undoing a request',
    (t) async {
      final app = _Social()..fail = true;
      await app.open(t, app.profile(social: false));
      await _tap(t, '申请关注');
      expect(app.writes, ['ToggleFollow']);
      app
        ..fail = false
        ..pending = true;
      await _tap(t, '申请关注');
      expect(app.api.query, contains('User(id:'));
      expect(app.writes, ['ToggleFollow']);
      expect(find.text('已申请'), findsOneWidget);
    },
  );

  testWidgets(
    'Optional notes stay in variables and a race with acceptance never toggles follow',
    (t) async {
      final app = _Social();
      await app.open(
        t,
        app.profile(social: false),
        palette: BotanicalPalette.iris,
        size: const Size(320, 600),
        scale: 1.5,
      );
      await _tap(t, '附言申请');
      const note = 'Hello "B"';
      await t.enterText(find.byType(TextField), ' $note  ');
      expect(app.writes, isEmpty);
      app.fail = true;
      await _tap(t, '确认发送申请');
      expect(app.api.query, isNot(contains(note)));
      expect(app.api.variables, {'id': 32, 'note': note});
      expect(find.text(' $note  '), findsOneWidget);
      app.fail = false;
      await _tap(t, '确认发送申请');
      expect(find.text('已申请'), findsOneWidget);
      await _tap(t, '撤回申请');
      app.following = true;
      await _tap(t, '确认撤回申请');
      expect(app.writes, [
        'ToggleFollow',
        'ToggleFollow',
        'CancelFollowRequest',
      ]);
      expect(find.text('已关注'), findsOneWidget);
      expect(find.text('已申请'), findsNothing);
      expect(t.takeException(), isNull);
    },
  );
}
