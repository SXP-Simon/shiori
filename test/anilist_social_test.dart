import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/anilist/community.dart';
import 'package:shiori/ui/anilist/images.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'support/anilist_fixture.dart';
import 'support/credential_fixture.dart';

const _viewer = {'id': 10, 'name': 'Reader'};
const _other = {'id': 44, 'name': 'Friend'};
const _target = AniListRef(kind: AniListKind.user, id: 44, name: 'Friend');
const _post = {
  '__typename': 'TextActivity',
  'id': 4,
  'user': _viewer,
  'text': 'Weekend picks',
  'isPinned': false,
};
const _outgoing = {
  '__typename': 'MessageActivity',
  'id': 5,
  'messengerId': 10,
  'messenger': _viewer,
  'recipientId': 44,
  'recipient': _other,
  'isPrivate': true,
  'message': 'Outgoing secret',
};
final _incoming = {
  ..._outgoing,
  'id': 6,
  'messengerId': 44,
  'messenger': _other,
  'recipientId': 10,
  'recipient': _viewer,
  'message': 'Incoming secret',
};
final _public = {
  ..._outgoing,
  'id': 7,
  'isPrivate': false,
  'message': 'Public greeting',
};

class _Social {
  _Social() {
    api.respond = respond;
  }

  final api = AniListFixture();
  late final app = AppController(anilist: api.client);
  final writes = <(String, AniListJson)>[];
  AniListJson recipient = _other;
  AniListJson viewer = _viewer;
  AniListJson post = _post;
  AniListJson sent = _outgoing;
  AniListJson incoming = _incoming;
  List<AniListJson> replies = const [];
  AniListJson? saved;
  Completer<AniListJson>? waitForRecipient;

  FutureOr<AniListJson> respond(String query, AniListJson vars) {
    if (query.trimLeft().startsWith('mutation')) {
      writes.add((query, vars));
      if (query.contains('ToggleActivityPin')) {
        post = {...post, 'isPinned': vars['pinned']};
        return {'ToggleActivityPin': saved ?? post};
      }
      if (query.contains('result: SaveMessageActivity')) {
        sent = {...sent, 'message': vars['text']};
        return {
          'result':
              saved ?? {...sent, 'user': _viewer, 'text': sent['message']},
        };
      }
      if (query.contains('SaveMessageActivity')) {
        sent = {
          ...sent,
          'message': vars['message'],
          'isPrivate': vars['private'],
        };
        return {'SaveMessageActivity': saved ?? sent};
      }
      if (query.contains('DeleteActivity')) {
        return {
          'result': {'deleted': true},
        };
      }
      return {
        'result': {'id': 21, 'text': vars['text']},
      };
    }
    if (query.contains('restrictMessagesToFollowing')) {
      return waitForRecipient?.future ?? {'Viewer': viewer, 'User': recipient};
    }
    if (query.contains('activities(')) {
      return {
        'Viewer': viewer,
        'Page': {
          'pageInfo': {'hasNextPage': vars['page'] == 1},
          'activities': [
            post,
            if (vars['page'] == 1) ...[
              incoming,
              sent,
              _public,
              {..._outgoing, 'id': 8, 'recipient': _viewer},
              {..._outgoing, 'id': 9, 'isPrivate': null},
              {..._outgoing, 'id': 10, 'recipient': {}, 'recipientId': null},
              {..._outgoing, 'id': 11, '__typename': null},
            ],
          ],
        },
      };
    }
    if (query.contains('likes(')) {
      return {
        'Page': {
          'likes': [_other],
        },
      };
    }
    if (query.contains('Activity(')) {
      return {
        'Viewer': viewer,
        'Activity': switch (vars['id']) {
          5 => {...sent, 'user': _viewer, 'text': sent['message']},
          6 => incoming,
          _ => post,
        },
      };
    }
    if (query.contains('Viewer')) return {'Viewer': viewer};
    return {
      'Page': {'replies': replies},
    };
  }

  Future<int> send({String text = 'A *private* note', bool active = true}) =>
      api.client.sendMessage(
        token: 'mock',
        viewerId: 10,
        recipient: _target,
        text: text,
        isPrivate: true,
        isCurrent: () => active,
      );

  Widget get button =>
      AniListMessageButton(controller: app, recipient: _target);

  Future<void> open(
    WidgetTester t,
    Widget child, {
    Size size = const Size(390, 820),
    double scale = 1,
    AppLanguage lang = AppLanguage.zh,
    bool signIn = true,
  }) async {
    SharedPreferences.setMockInitialValues({
      'shiori_app_language_v1': lang.name,
    });
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.runAsync(() async {
      await app.bootstrap(fetchRemote: false);
      if (signIn) await app.connectAniListWithToken('fixture');
    });
    await t.pumpWidget(
      MaterialApp(
        locale: lang.locale,
        supportedLocales: AppLanguage.supportedLocales,
        localizationsDelegates: AppLanguage.localizationsDelegates,
        theme: buildNouveauTheme(
          BotanicalPalette.defaultPalette,
          Brightness.light,
        ),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: Scaffold(body: child),
      ),
    );
    await t.pumpAndSettle();
  }
}

Future<void> _tap(WidgetTester t, Finder target) async {
  await t.ensureVisible(target);
  await t.pumpAndSettle();
  await t.tap(target);
  await t.pumpAndSettle();
}

Finder _body(String text) => find.textContaining(text, findRichText: true);

void main() {
  setUp(mockCredentials);
  test(
    'Public activity, inbox, outbox and public messages stay separate',
    () async {
      final s = _Social();
      final client = s.api.client;
      final feed = await client.fetchActivities(userId: 44, token: 'mock');
      expect(feed.items.map((i) => i.id), [4]);
      expect(s.api.query, contains('sort:[PINNED, ID_DESC]'));
      final anonymous = await client.fetchMessages(userId: 44);
      expect(anonymous.items.map((i) => i.id), [7]);
      expect(s.api.query, isNot(contains('Viewer')));
      expect(s.api.calls.last.headers.containsKey('Authorization'), isFalse);
      final profile = await client.fetchMessages(
        userId: 44,
        viewerId: 10,
        token: 'mock',
      );
      expect(profile.items.map((i) => i.id), [7]);
      final inbox = await client.fetchMessages(
        userId: 10,
        viewerId: 10,
        token: 'mock',
      );
      expect(s.api.query, contains(r'activities(userId:$id,type:MESSAGE'));
      expect(inbox.items.single.id, 6);
      expect(inbox.items.single.author?.id, 44);
      expect(inbox.items.single.recipient?.id, 10);
      expect(inbox.items.single.isPrivate, isTrue);
      expect(inbox.hasNext, isTrue);
      final outbox = await client.fetchMessages(
        userId: 10,
        viewerId: 10,
        token: 'mock',
        sent: true,
      );
      expect(s.api.query, contains(r'activities(messengerId:$id,type:MESSAGE'));
      expect(outbox.items.map((i) => i.id), [5, 7]);
      final calls = s.api.calls.length;
      await expectLater(
        client.fetchMessages(
          userId: 44,
          viewerId: 10,
          token: 'mock',
          sent: true,
        ),
        throwsStateError,
      );
      await expectLater(
        client.fetchMessages(userId: 10, viewerId: 10, sent: true),
        throwsStateError,
      );
      expect(s.api.calls.length, calls);
      s.viewer = _other;
      await expectLater(
        client.fetchMessages(userId: 10, viewerId: 10, token: 'mock'),
        throwsStateError,
      );
      await expectLater(client.fetchActivity(6), throwsStateError);
      s.incoming = {..._incoming, 'messengerId': null};
      await expectLater(
        client.fetchActivity(6, token: 'mock'),
        throwsStateError,
      );
    },
  );

  test(
    'Calendar activity covers the UTC day without pins or messages',
    () async {
      final s = _Social();
      final day = DateTime.utc(2024, 2, 29);
      final result = await s.api.client.fetchActivities(
        userId: 10,
        day: day.add(const Duration(hours: 15)),
        listKind: AniListKind.manga,
      );
      expect(result.items.every((i) => i.kind != 'message'), isTrue);
      expect(s.api.query, isNot(contains('PINNED')));
      final start = day.millisecondsSinceEpoch ~/ 1000;
      expect(s.api.variables, {
        'user': 10,
        'types': ['MANGA_LIST'],
        'after': start - 1,
        'before': start + 86400,
        'page': 1,
      });
      await expectLater(
        s.api.client.fetchActivities(listKind: AniListKind.user),
        throwsArgumentError,
      );
    },
  );

  test(
    'Message preflight rejects blocked, restricted, stale and invalid targets',
    () async {
      final s = _Social();
      await expectLater(s.send(text: 'a '), throwsArgumentError);
      await expectLater(s.send(text: 'a' * 10001), throwsArgumentError);
      expect(s.api.calls, isEmpty);
      for (final changes in [
        {'id': 45},
        {'name': 'NewName'},
        {'isBlocked': true},
        {
          'options': {'restrictMessagesToFollowing': true},
          'isFollower': false,
          'isFollowing': true,
        },
      ]) {
        s.recipient = {..._other, ...changes};
        await expectLater(s.send(), throwsStateError);
      }
      s.recipient = _other;
      await expectLater(s.send(active: false), throwsStateError);
      s.viewer = _other;
      await expectLater(s.send(), throwsStateError);
      expect(s.writes, isEmpty);
      s.viewer = _viewer;
      s.recipient = {
        ..._other,
        'options': {'restrictMessagesToFollowing': true},
        'isFollower': true,
      };
      expect(await s.send(text: '日本'), 5);
      expect(s.writes.single.$2, {'id': 44, 'message': '日本', 'private': true});
    },
  );

  test(
    'Message send rechecks the recipient independently and rejects overlapping sends',
    () async {
      final s = _Social();
      final pending = s.waitForRecipient = Completer<AniListJson>();
      final older = s.api.client.checkMessageRecipient(
        token: 'mock',
        viewerId: 10,
        recipient: _target,
      );
      await pumpEventQueue();
      s.waitForRecipient = null;
      s.recipient = {..._other, 'isBlocked': true};
      final rejected = expectLater(s.send(), throwsStateError);
      await pumpEventQueue();
      pending.complete({'Viewer': _viewer, 'User': _other});
      await older;
      await rejected;
      expect(s.writes, isEmpty);
      expect(s.api.calls, hasLength(2));

      s.waitForRecipient = Completer();
      final first = s.send();
      await pumpEventQueue();
      await expectLater(s.send(), throwsStateError);
      expect(s.api.calls, hasLength(3));
      s.waitForRecipient!.complete({'Viewer': _viewer, 'User': _other});
      expect(await first, 5);
      expect(s.writes, hasLength(1));
    },
  );

  test(
    'An uncertain delivery never retries or reports a different recipient as success',
    () async {
      final s = _Social();
      for (final change in [
        {'id': 0},
        {'messengerId': 11},
        {'recipientId': 20},
        {'isPrivate': false},
      ]) {
        s.saved = {..._outgoing, ...change};
        await expectLater(s.send(), throwsStateError);
      }
      expect(s.writes, hasLength(4));
      for (final (query, vars) in s.writes) {
        expect(
          query,
          contains(
            r'SaveMessageActivity(recipientId:$id,message:$message,private:$private)',
          ),
        );
        expect(query, isNot(contains('private* note')));
        expect(vars['private'], isTrue);
      }
    },
  );

  test(
    'Pinning checks the viewer, activity type, ownership and returned state',
    () async {
      final s = _Social();
      Future<void> pin(AniListJson post, {bool active = true}) =>
          s.api.client.setActivityPinned(
            token: 'mock',
            viewerId: 10,
            post: AniListActivityItem.fromGraphQl(post),
            pinned: true,
            isCurrent: () => active,
          );
      for (final invalid in [
        _outgoing,
        _public,
        {..._post, 'user': _other},
        {..._post, 'isLocked': true},
      ]) {
        await expectLater(pin(invalid), throwsStateError);
      }
      expect(s.api.calls, isEmpty);
      await expectLater(pin(_post, active: false), throwsStateError);
      s.post = {..._post, 'user': _other};
      await expectLater(pin(_post), throwsStateError);
      s.post = {..._post, 'isPinned': true};
      await pin(_post);
      expect(s.writes, isEmpty);
      s.post = {..._post, '__typename': 'ListActivity', 'isPinned': false};
      s.saved = {...s.post, 'id': 12, 'isPinned': true};
      await expectLater(pin(s.post), throwsStateError);
      expect(s.writes.single.$2, {'id': 4, 'pinned': true});
    },
  );

  test('Only one post can replace the same profile pin at a time', () async {
    final s = _Social();
    final pending = Completer<AniListJson>();
    s.api.respond = (_, _) => pending.future;
    Future<void> pin(int id) => s.api.client.setActivityPinned(
      token: 'mock',
      viewerId: 10,
      post: AniListActivityItem.fromGraphQl({..._post, 'id': id}),
      pinned: true,
      isCurrent: () => true,
    );
    final first = pin(4);
    await pumpEventQueue();
    await expectLater(pin(14), throwsStateError);
    expect(s.api.calls, hasLength(1));
    s.api.respond = s.respond;
    pending.complete({'Viewer': _viewer, 'Activity': _post});
    await first;
    expect(s.writes.single.$2, {'id': 4, 'pinned': true});
  });

  testWidgets(
    'Messages default to private, preview and require recipient confirmation',
    (t) async {
      final s = _Social();
      await s.open(t, s.button);
      await _tap(t, find.text('留言'));
      expect(find.text('给 @Friend'), findsOneWidget);
      expect(t.widget<Switch>(find.byType(Switch)).value, isTrue);
      expect(
        t
            .widget<TextField>(find.byType(TextField))
            .enableIMEPersonalizedLearning,
        isFalse,
      );
      await t.enterText(find.byType(TextField), 'A private draft');
      await _tap(t, find.byTooltip('预览'));
      expect(find.text('本地预览'), findsOneWidget);
      await _tap(t, find.text('返回编辑'));
      await _tap(t, find.text('发送私密留言'));
      expect(find.textContaining('给 @Friend\n'), findsOneWidget);
      await _tap(t, find.text('取消'));
      expect(s.writes, isEmpty);
      await _tap(t, find.text('发送私密留言'));
      final confirm = t
          .widget<NouveauVineButton>(
            find.widgetWithText(NouveauVineButton, '确认发送'),
          )
          .onPressed!;
      confirm();
      confirm();
      await t.pumpAndSettle();
      expect(s.writes.single.$2, {
        'id': 44,
        'private': true,
        'message': 'A private draft',
      });
      expect(find.byType(AniListDiscussionScreen), findsOneWidget);
      expect(_body('A private draft'), findsOneWidget);
      expect(find.byTooltip('分享'), findsNothing);
      expect(find.byTooltip('置顶动态'), findsNothing);
      expect(s.app.aniListSession.feedRevision, 1);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('An unconfirmed send warns before a duplicate can be posted', (
    t,
  ) async {
    final s = _Social()..saved = {'id': 0};
    await s.open(t, s.button);
    await _tap(t, find.text('留言'));
    await t.enterText(find.byType(TextField), 'A private draft');
    await _tap(t, find.text('发送私密留言'));
    await _tap(t, find.text('确认发送'));
    expect(s.writes, hasLength(1));
    expect(find.text('A private draft'), findsOneWidget);
    await _tap(t, find.text('发送私密留言'));
    expect(find.text('上次留言可能已发送'), findsOneWidget);
    expect(find.text('再次发送私密留言'), findsOneWidget);
    await _tap(t, find.text('取消'));
    expect(s.writes, hasLength(1));
    expect(t.takeException(), isNull);
  });

  testWidgets(
    'Public messages need explicit opt-in and survive a blocked send',
    (t) async {
      final s = _Social();
      await s.open(
        t,
        s.button,
        size: const Size(300, 630),
        scale: 1.65,
        lang: AppLanguage.en,
      );
      await _tap(t, find.text('Message'));
      await _tap(t, find.byType(Switch));
      expect(
        find.text('Anyone can read this on their profile.'),
        findsOneWidget,
      );
      await t.enterText(find.byType(TextField), 'Hey there');
      await _tap(t, find.text('Post publicly'));
      s.recipient = {..._other, 'isBlocked': true};
      await _tap(
        t,
        find.widgetWithText(NouveauVineButton, 'Post publicly').last,
      );
      expect(s.writes, isEmpty);
      expect(find.text('You cannot message a blocked user.'), findsOneWidget);
      expect(find.text('Hey there'), findsOneWidget);
      s.recipient = _other;
      await _tap(t, find.text('Post publicly'));
      await _tap(
        t,
        find.widgetWithText(NouveauVineButton, 'Post publicly').last,
      );
      expect(s.writes.single.$2['private'], false);
      expect(find.byTooltip('Share'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'Account switch during recipient recheck discards the old draft',
    (t) async {
      final s = _Social();
      await s.open(t, s.button);
      await _tap(t, find.text('留言'));
      await t.enterText(find.byType(TextField), 'Should never send');
      await _tap(t, find.text('发送私密留言'));
      final pending = s.waitForRecipient = Completer<AniListJson>();
      await _tap(t, find.text('确认发送'));
      final disconnect = s.app.disconnectAniList();
      await t.pumpAndSettle();
      await disconnect;
      pending.complete({'User': _other, 'Viewer': _viewer});
      await t.pumpAndSettle();
      expect(s.writes, isEmpty);
      expect(_body('Should never send'), findsNothing);
      expect(find.byType(TextField), findsNothing);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'Inbox and sent mail are opt-in and leave no private rows on logout',
    (t) async {
      final s = _Social();
      await s.open(
        t,
        AniListFeed(controller: s.app),
        size: const Size(280, 560),
        scale: 2,
      );
      expect(_body('Incoming secret'), findsNothing);
      await _tap(t, find.text('收到的留言'));
      expect(_body('Incoming secret'), findsOneWidget);
      expect(find.byTooltip('发布公开动态'), findsNothing);
      expect(find.byTooltip('分享'), findsNothing);
      await _tap(t, find.text('已发送'));
      expect(_body('Incoming secret'), findsNothing);
      expect(_body('Outgoing secret'), findsOneWidget);
      final disconnect = s.app.disconnectAniList();
      await t.pumpAndSettle();
      await disconnect;
      expect(_body('Outgoing secret'), findsNothing);
      expect(find.text('已发送'), findsNothing);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('A private reply cannot be posted after its audience changes', (
    t,
  ) async {
    final s = _Social();
    await s.open(t, AniListDiscussionScreen(controller: s.app, id: 6));
    await _tap(t, find.widgetWithText(TextButton, '回复').first);
    expect(
      t.widget<TextField>(find.byType(TextField)).enableIMEPersonalizedLearning,
      isFalse,
    );
    await t.enterText(find.byType(TextField), 'A private reply');
    final pending = Completer<AniListJson>();
    s.api.respond = (_, _) {
      s.api.respond = s.respond;
      return pending.future;
    };
    final previous = s.api.client.fetchActivity(6, token: s.app.anilistToken);
    await t.pumpAndSettle();
    s.incoming = {..._incoming, 'isPrivate': false};
    await t.tap(find.text('发送回复'));
    await t.pump(const Duration(milliseconds: 100));
    pending.complete({'Activity': _incoming});
    await t.pumpAndSettle();
    expect((await previous).isPrivate, isTrue);
    expect(find.textContaining('可见范围已变更'), findsOneWidget);
    expect(s.writes, isEmpty);
  });

  test(
    'Private links need both participants and private replies verify the author and activity',
    () async {
      final s = _Social();
      for (final key in [
        'messenger',
        'messengerId',
        'recipient',
        'recipientId',
      ]) {
        s.incoming = {..._incoming}..remove(key);
        await expectLater(
          s.api.client.fetchActivity(6, token: 'test'),
          throwsStateError,
        );
      }
      Future<AniListActivityItem> reply() => s.api.client.postReply(
        id: 6,
        token: 'test',
        text: 'Sensitive text',
        viewerId: 10,
        isPrivate: true,
      );
      AniListJson result = {
        'id': 1,
        'user': _viewer,
        'activityId': 6,
        'text': 'Hi',
      };
      s.api.respond = (_, _) => {'result': result};
      expect((await reply()).author?.id, 10);
      result = {...result, 'user': _other};
      await expectLater(reply(), throwsStateError);
      result = {...result, 'user': _viewer, 'activityId': 7};
      await expectLater(reply(), throwsStateError);
      s.api.error = 'Error in Sensitive text';
      await expectLater(
        reply(),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            isNot(contains('Sensitive text')),
          ),
        ),
      );
    },
  );

  testWidgets('Private activity links reject a third viewer', (t) async {
    final s = _Social()
      ..incoming = {
        ..._incoming,
        'recipientId': 71,
        'recipient': {'id': 71, 'name': 'Elsewhere'},
      };
    await s.open(t, AniListDiscussionScreen(controller: s.app, id: 6));
    expect(_body('Incoming secret'), findsNothing);
    expect(find.textContaining('仅收发双方可见'), findsOneWidget);
    expect(s.api.query, contains('Activity('));
  });

  testWidgets(
    'A stale public message cannot be shared after becoming private',
    (t) async {
      final s = _Social()..incoming = {..._incoming, 'isPrivate': false};
      await s.open(t, AniListDiscussionScreen(controller: s.app, id: 6));
      s.incoming = _incoming;
      await _tap(t, find.byTooltip('分享'));
      expect(find.text('这条留言已变更，无法分享'), findsOneWidget);
      expect(s.writes, isEmpty);
    },
  );

  testWidgets('Leaving an account hides a private activity’s likes', (t) async {
    final s = _Social()..incoming = {..._incoming, 'likeCount': 1};
    await s.open(t, AniListDiscussionScreen(controller: s.app, id: 6));
    await _tap(t, find.byTooltip('查看点赞用户'));
    expect(find.text('Friend'), findsOneWidget);
    final disconnect = s.app.disconnectAniList();
    await t.pumpAndSettle();
    await disconnect;
    expect(find.text('Friend'), findsNothing);
    expect(find.text('账号已变更，请重新打开'), findsOneWidget);
  });

  testWidgets('Private images require individual consent and a scoped gallery', (
    t,
  ) async {
    const first = 'https://one.example.org/photo.jpg';
    final s = _Social()
      ..incoming = {
        ..._incoming,
        'message':
            '<img src="$first"><img src="https://two.example.org/second.png">',
      };
    await s.open(t, AniListDiscussionScreen(controller: s.app, id: 6));
    expect(find.byType(AniListInlineImage), findsNothing);
    expect(find.text('加载外部图片'), findsNWidgets(2));
    await _tap(t, find.text('https://one.example.org'));
    final picture = find.byType(AniListInlineImage);
    expect(t.widget<AniListInlineImage>(picture).gallery, [first]);
    expect(find.text('打开原图'), findsNothing);
    // Flutter's test HTTP client fails intentionally. Avoid hitting Retry.
    await t.tapAt(t.getTopLeft(picture) + const Offset(20, 20));
    await t.pumpAndSettle();
    expect(find.byTooltip('关闭'), findsOneWidget);
    expect(find.byTooltip('复制图片链接'), findsNothing);
    expect(find.byTooltip('下一张'), findsNothing);
    final disconnect = s.app.disconnectAniList();
    await t.pumpAndSettle();
    await disconnect;
    expect(find.byType(InteractiveViewer), findsNothing);
    expect(find.text('账号已变更，关闭'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('A locked private thread keeps protections on all replies', (
    t,
  ) async {
    final s = _Social()
      ..incoming = {..._incoming, 'isLocked': true}
      ..replies = [
        {
          'id': 100,
          'user': _viewer,
          'text': '<img src="https://one.example.org/reply.png">',
        },
      ];
    await s.open(t, AniListDiscussionScreen(controller: s.app, id: 6));
    expect(find.byType(AniListInlineImage), findsNothing);
    expect(find.text('加载外部图片'), findsOneWidget);
    expect(find.byTooltip('管理私密回复'), findsNothing);
    expect(find.byTooltip('分享'), findsNothing);
    expect(find.byTooltip('引用回复'), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets('Private links show the full external origin before opening', (
    t,
  ) async {
    const origin = 'https://anilist.co.very-long-subdomain.example.org:8443';
    final s = _Social()
      ..incoming = {
        ..._incoming,
        'message': '<a href="$origin/private?secret=yes">AniList</a>',
      };
    await s.open(
      t,
      AniListDiscussionScreen(controller: s.app, id: 6),
      size: const Size(300, 600),
      scale: 1.5,
      lang: AppLanguage.en,
    );
    await t.tapOnText(find.textRange.ofSubstring('AniList'));
    await t.pumpAndSettle();
    expect(find.text(origin), findsOneWidget);
    expect(find.textContaining('secret=yes'), findsNothing);
    expect(t.widget<Text>(find.text(origin)).maxLines, isNull);
    await _tap(t, find.text('Cancel'));
    expect(s.writes, isEmpty);
    expect(t.takeException(), isNull);
  });

  testWidgets('Private image drafts and URL input respect account changes', (
    t,
  ) async {
    final s = _Social();
    await s.open(t, s.button);
    await _tap(t, find.text('留言'));
    await t.enterText(
      find.byType(TextField),
      '![a](https://one.example.org/photo.jpg)',
    );
    await _tap(t, find.byTooltip('预览'));
    expect(find.byType(AniListInlineImage), findsNothing);
    expect(find.text('加载外部图片'), findsOneWidget);
    await _tap(t, find.text('返回编辑'));
    await _tap(t, find.byTooltip('插入链接'));
    await t.enterText(find.byType(TextField).last, 'https://draft.example.org');
    final disconnect = s.app.disconnectAniList();
    await t.pumpAndSettle();
    await disconnect;
    expect(
      find.textContaining('draft.example.org', skipOffstage: false),
      findsNothing,
    );
    expect(find.text('账号已变更，关闭'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets(
    'Editing outgoing mail preserves visibility and recipient, then delete needs confirmation',
    (t) async {
      final s = _Social();
      await s.open(t, AniListDiscussionScreen(controller: s.app, id: 5));
      await _tap(t, find.byTooltip('管理私密留言'));
      await _tap(t, find.text('编辑私密留言'));
      expect(
        t.widget<TextField>(find.byType(TextField)).controller?.text,
        'Outgoing secret',
      );
      await t.enterText(find.byType(TextField), 'Keep private');
      s.sent = {..._outgoing, 'recipientId': 42};
      await _tap(t, find.text('保存修改'));
      expect(s.writes, isEmpty);
      s.sent = _outgoing;
      await _tap(t, find.text('保存修改'));
      expect(s.writes.single.$2, {
        'id': 5,
        'recipient': 44,
        'text': 'Keep private',
        'private': true,
      });
      expect(_body('Keep private'), findsOneWidget);
      await _tap(t, find.byTooltip('管理私密留言'));
      await _tap(t, find.text('删除私密留言'));
      expect(s.writes, hasLength(1));
      await _tap(t, find.text('确认删除'));
      expect(s.writes.last.$1, contains('DeleteActivity('));
      expect(s.writes.last.$2, {'id': 5});
      expect(_body('Keep private'), findsNothing);
    },
  );

  testWidgets(
    'Own text posts pin and unpin, and list filters use server types',
    (t) async {
      final s = _Social();
      await s.open(t, AniListFeed(controller: s.app, userId: 10));
      await _tap(t, find.byTooltip('置顶动态'));
      expect(s.writes, isEmpty);
      await _tap(t, find.text('确认置顶'));
      expect(s.writes.single.$2, {'id': 4, 'pinned': true});
      await _tap(t, find.byTooltip('取消置顶'));
      await _tap(t, find.text('取消置顶'));
      expect(s.writes.last.$2, {'id': 4, 'pinned': false});
      await _tap(t, find.text('动画动态'));
      expect(s.api.variables['types'], ['ANIME_LIST']);
      await _tap(t, find.text('漫画动态'));
      expect(s.api.variables['types'], ['MANGA_LIST']);
      expect(t.takeException(), isNull);
    },
  );
}
