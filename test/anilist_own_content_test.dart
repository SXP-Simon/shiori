import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/anilist/community.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'support/anilist_fixture.dart';
import 'support/credential_fixture.dart';

const _me = {'id': 42, 'name': 'Reader'};
const _other = {'id': 12, 'name': 'Writer'};
const _text = {
  '__typename': 'TextActivity',
  'id': 23,
  'user': _me,
  'text': '<p>Original activity</p>',
  'replyCount': 1,
};
const _message = {
  '__typename': 'MessageActivity',
  'id': 23,
  'messenger': _me,
  'message': 'Private message',
  'isPrivate': true,
  'replyCount': 1,
};
const _reply = {
  'id': 17,
  'activityId': 23,
  'user': _me,
  'text': 'Original reply',
};
const _topic = {
  'id': 23,
  'title': 'Discussion',
  'body': 'Opening',
  'user': _me,
  'replyCount': 3,
};
const _original = '  **Markdown**\n\n';

AniListJson _branch(String body) => {
  'id': 16,
  'threadId': 23,
  'user': _other,
  'comment': 'Parent',
  'childComments': [
    {
      'id': 17,
      'threadId': 23,
      'user': _me,
      'comment': body,
      'childComments': [
        {'id': 18, 'threadId': 23, 'user': _other, 'comment': 'Grandchild'},
      ],
    },
  ],
};

class _Community {
  final api = AniListFixture();
  late final controller = AppController(anilist: api.client);
  final writes = <(String, AniListJson)>[];
  final pages = <int>[];
  String markdown = _original;
  String replyBody = 'Original reply';
  bool message = false;
  bool private = true;
  bool locked = false;
  bool deleteOk = true;
  bool removed = false;
  bool updated = false;
  var viewer = _me;
  Completer<AniListJson>? pendingRead;
  Completer<AniListJson>? pendingWrite;

  AniListJson get activity => {
    if (message) ...{
      ..._message,
      'messengerId': 42,
      'recipientId': 12,
      'recipient': _other,
      'isPrivate': private,
    } else
      ..._text,
    if (updated && !message) 'text': '<p>Updated activity</p>',
    'isLocked': locked,
  };

  FutureOr<AniListJson> respond(String q, AniListJson v) {
    if (q.trimLeft().startsWith('mutation')) {
      writes.add((q, v));
      if (pendingWrite != null) return pendingWrite!.future;
      if (q.contains('Delete')) {
        if (deleteOk && q.contains('DeleteActivity(')) removed = true;
        return {
          'result': {'deleted': deleteOk},
        };
      }
      markdown = v['text'] as String;
      updated = q.contains('SaveTextActivity');
      return {
        'result': {
          'id': v['id'],
          'user': _me,
          if (q.contains('SaveThreadComment')) ...{
            'threadId': 23,
            'comment': '<b>Updated comment</b>',
          } else if (q.contains('SaveActivityReply')) ...{
            'activityId': 23,
            'text': '<b>Updated reply</b>',
          } else
            'text': '<b>Updated activity</b>',
        },
      };
    }
    if (q.contains('asHtml:false')) {
      return pendingRead?.future ??
          {
            'Viewer': viewer,
            'Activity': {...activity, if (v['root'] == null) 'text': markdown},
            'ActivityReply': {..._reply, 'text': markdown},
            'Thread': _topic,
            'ThreadComment': [_branch(markdown)],
          };
    }
    if (q.contains('Viewer')) return {'Viewer': viewer};
    if (q.contains('activities(')) {
      return {
        'Page': {
          'activities': [if (!removed) activity],
        },
      };
    }
    if (q.contains('Activity(')) return {'Activity': activity};
    if (q.contains('Thread(')) {
      return {
        'Thread': {..._topic, 'isLocked': locked},
      };
    }
    if (q.contains('threadComments(')) {
      pages.add(v['page']);
      return {
        'Page': {
          'pageInfo': {'hasNextPage': v['page'] == 1},
          'replies': [
            if (v['page'] == 1)
              {'id': 5, 'user': _other, 'comment': 'First page'}
            else
              _branch('<p>Original comment</p>'),
          ],
        },
      };
    }
    return {
      'Page': {
        'replies': [
          {..._reply, 'text': replyBody},
        ],
      },
    };
  }

  Future<void> open(
    WidgetTester t, {
    bool feed = false,
    bool thread = false,
    bool signedIn = true,
  }) async {
    SharedPreferences.setMockInitialValues({'shiori_app_language_v1': 'zh'});
    api.respond = respond;
    t.view.physicalSize = Size(370, thread ? 1740 : 830);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.runAsync(() async {
      await controller.bootstrap(fetchRemote: false);
      if (signedIn) await controller.connectAniListWithToken('mock');
    });
    await t.pumpWidget(
      MaterialApp(
        locale: AppLanguage.zh.locale,
        supportedLocales: AppLanguage.supportedLocales,
        localizationsDelegates: AppLanguage.localizationsDelegates,
        theme: buildNouveauTheme(BotanicalPalette.azure, Brightness.light),
        home: Scaffold(
          body: feed
              ? AniListFeed(controller: controller)
              : AniListDiscussionScreen(
                  controller: controller,
                  id: 23,
                  thread: thread,
                ),
        ),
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

Future<void> _choose(
  WidgetTester t,
  String label, {
  bool delete = false,
}) async {
  await _tap(t, find.byTooltip('管理$label'));
  await _tap(t, find.text('${delete ? '删除' : '编辑'}$label'));
}

Finder _body(String value) => find.textContaining(value, findRichText: true);

void main() {
  setUp(mockCredentials);
  test(
    'Private edits bypass older text reads and mutually exclude deletion',
    () async {
      final c = _Community()..message = true;
      c.api.respond = c.respond;
      final client = c.api.client;
      final post = AniListActivityItem.fromGraphQl(c.activity);
      final pending = c.pendingRead = Completer<AniListJson>();
      final older = client.fetchOwnContent(
        token: 'mock',
        userId: 42,
        post: post,
      );
      await pumpEventQueue();
      c.pendingRead = null;
      c.api.respond = (_, _) => {
        'Viewer': _me,
        'Activity': {...c.activity, 'user': _me, 'text': 'Edited elsewhere'},
      };
      Future<String> edit() => client.editOwnContent(
        token: 'mock',
        userId: 42,
        post: post,
        text: 'Updated message',
        original: _original,
        isCurrent: () => true,
      );
      final stale = expectLater(edit(), throwsStateError);
      await pumpEventQueue();
      pending.complete({
        'Viewer': _me,
        'Activity': {...c.activity, 'user': _me, 'text': _original},
      });
      await stale;
      expect(await older, _original);
      expect(c.api.calls, hasLength(2));

      c.api.respond = c.respond;
      c.pendingRead = Completer();
      final first = edit();
      await pumpEventQueue();
      await expectLater(
        client.deleteOwnContent(
          token: 'mock',
          userId: 42,
          post: post,
          isCurrent: () => true,
        ),
        throwsStateError,
      );
      expect(c.api.calls, hasLength(3));
      final source = {...c.activity, 'user': _me, 'text': _original};
      c.api.respond = (_, _) => {
        'result': {...source, 'text': 'Updated message'},
      };
      c.pendingRead!.complete({'Viewer': _me, 'Activity': source});
      expect(await first, 'Updated message');
      expect(c.api.calls, hasLength(4));
    },
  );

  test(
    'Ownership, type and lock checks reject unsafe operations before I/O',
    () async {
      final api = AniListFixture();
      final client = api.client;
      final text = AniListActivityItem.fromGraphQl(_text);
      final reply = AniListActivityItem.fromGraphQl(_reply, kind: 'reply');
      final thread = AniListActivityItem.fromGraphQl(_topic, kind: 'thread');
      final locked = AniListActivityItem.fromGraphQl({
        ..._text,
        'isLocked': true,
      });
      for (final (post, root) in [
        (AniListActivityItem.fromGraphQl({..._text, 'user': _other}), null),
        (AniListActivityItem.fromGraphQl(_message), null),
        (
          AniListActivityItem.fromGraphQl({
            ..._text,
            '__typename': 'ListActivity',
          }),
          null,
        ),
        (locked, null),
        (thread, null),
        (reply, null),
        (reply, thread),
        (reply, locked),
        (AniListActivityItem.fromGraphQl(_reply, kind: 'comment'), text),
      ]) {
        await expectLater(
          client.deleteOwnContent(
            token: 'mock',
            userId: 42,
            post: post,
            root: root,
            isCurrent: () => true,
          ),
          throwsStateError,
        );
        await expectLater(
          client.editOwnContent(
            token: 'mock',
            userId: 42,
            post: post,
            root: root,
            text: 'Edit',
            original: _original,
            isCurrent: () => true,
          ),
          throwsStateError,
        );
      }
      await expectLater(
        client.fetchOwnContent(token: '', userId: 42, post: text),
        throwsStateError,
      );
      await expectLater(
        client.editOwnContent(
          token: 'mock',
          userId: 42,
          post: text,
          text: '  ',
          original: _original,
          isCurrent: () => true,
        ),
        throwsArgumentError,
      );
      expect(api.calls, isEmpty);
    },
  );

  test(
    'Stale ownership, wrong parent, wrong result and missing raw text fail closed',
    () async {
      final api = AniListFixture();
      final text = AniListActivityItem.fromGraphQl(_text);
      final reply = AniListActivityItem.fromGraphQl(_reply, kind: 'reply');
      for (final change in [
        {'Viewer': _other},
        {
          'Activity': {..._text, 'isLocked': true},
        },
        {
          'ActivityReply': {..._reply, 'activityId': 99},
        },
        {
          'ActivityReply': {..._reply, 'id': 99},
        },
        {
          'ActivityReply': {..._reply, 'user': _other},
        },
        {
          'ActivityReply': {..._reply, 'text': null},
        },
      ]) {
        api.respond = (_, _) => {
          'Viewer': _me,
          'Activity': _text,
          'ActivityReply': _reply,
          ...change,
        };
        await expectLater(
          api.client.fetchOwnContent(
            token: 'mock',
            userId: 42,
            post: reply,
            root: text,
          ),
          throwsStateError,
        );
      }
      api.respond = (_, _) => {
        'Viewer': _me,
        'Activity': _text,
        'ActivityReply': {..._reply, 'text': _original},
        'result': {..._reply, 'id': 99},
      };
      await expectLater(
        api.client.editOwnContent(
          token: 'mock',
          userId: 42,
          post: reply,
          root: text,
          text: 'Edit',
          original: _original,
          isCurrent: () => true,
        ),
        throwsStateError,
      );
    },
  );

  testWidgets(
    'The feed edits original Markdown and a confirmed deletion closes the detail',
    (t) async {
      final app = _Community();
      await app.open(t, feed: true);
      await _choose(t, '文字动态');
      final input = t.widget<TextField>(find.byType(TextField)).controller!;
      expect(input.text, _original);
      await _tap(t, find.text('保存修改'));
      expect(find.text('内容没有变化'), findsOneWidget);
      final calls = app.api.calls.length;
      await _tap(t, find.byTooltip('预览'));
      expect(find.text('本地预览'), findsOneWidget);
      expect(app.api.calls, hasLength(calls));
      await _tap(t, find.text('返回编辑'));
      const draft = '    Preserve indentation\n\n';
      await t.enterText(find.byType(TextField), draft);
      await _tap(t, find.text('保存修改'));
      expect(
        app.writes.single.$1,
        contains(r'SaveTextActivity(id:$id,text:$text)'),
      );
      expect(app.writes.single.$2, {'id': 23, 'text': draft});
      expect(_body('Updated activity'), findsOneWidget);
      expect(app.controller.aniListSession.feedRevision, 1);
      await _tap(t, find.text('1 条回复'));
      await _choose(t, '文字动态', delete: true);
      expect(find.text('确认删除'), findsOneWidget);
      await _tap(t, find.text('取消'));
      expect(app.writes, hasLength(1));
      await _choose(t, '文字动态', delete: true);
      final confirm = t
          .widget<NouveauVineButton>(
            find.widgetWithText(NouveauVineButton, '确认删除'),
          )
          .onPressed!;
      confirm();
      confirm();
      await t.pumpAndSettle();
      expect(app.writes, hasLength(2));
      expect(app.writes.last.$1, contains(r'DeleteActivity(id:$id)'));
      expect(app.writes.last.$2, {'id': 23});
      expect(app.controller.aniListSession.feedRevision, 2);
      expect(find.byType(AniListDiscussionScreen), findsNothing);
      expect(find.text('暂无公开动态'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'Detail quotes the saved body and keeps edits until a successful refresh',
    (t) async {
      final app = _Community();
      await app.open(t);
      await _choose(t, '文字动态');
      await t.enterText(find.byType(TextField), 'Edited post');
      await _tap(t, find.text('保存修改'));
      expect(_body('Updated activity'), findsOneWidget);
      await _choose(t, '动态回复');
      await t.enterText(find.byType(TextField), 'Edited reply');
      app.markdown = 'Updated elsewhere';
      await _tap(t, find.text('保存修改'));
      expect(find.textContaining('原文已更改'), findsOneWidget);
      expect(app.writes, hasLength(1));
      app.markdown = 'Edited post';
      await _tap(t, find.text('保存修改'));
      await _tap(t, find.byTooltip('引用回复').last);
      expect(
        t.widget<TextField>(find.byType(TextField)).controller!.text,
        '> @Reader · Updated reply\n\n',
      );
      await _tap(t, find.text('取消'));

      final refresh = t.state<RefreshIndicatorState>(
        find.byType(RefreshIndicator),
      );
      app.api.error = 'offline';
      refresh.show();
      await t.pumpAndSettle();
      expect(_body('Updated activity'), findsOneWidget);
      expect(_body('Updated reply'), findsOneWidget);
      app.api.error = null;
      app.replyBody = 'Latest from server';
      refresh.show();
      await t.pumpAndSettle();
      expect(_body('Updated reply'), findsNothing);
      expect(_body('Latest from server'), findsOneWidget);
      expect(app.writes, hasLength(2));
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'Editing and deleting a nested comment preserves both pages and descendants',
    (t) async {
      final app = _Community();
      await app.open(t, thread: true);
      await _tap(t, find.text('加载更多'));
      expect(find.byTooltip('管理论坛评论'), findsOneWidget);
      await _choose(t, '论坛评论');
      expect(
        t.widget<TextField>(find.byType(TextField)).controller!.text,
        _original,
      );
      expect(app.api.query, contains('comment(asHtml:false) childComments'));
      await t.enterText(find.byType(TextField), 'My edit');
      await _tap(t, find.text('保存修改'));
      expect(app.writes.single.$1, contains('SaveThreadComment(id:'));
      expect(app.writes.single.$1, isNot(contains('parentCommentId')));
      expect(app.writes.single.$2, {'id': 17, 'root': 23, 'text': 'My edit'});
      expect(_body('Updated comment'), findsOneWidget);
      expect(_body('Original comment'), findsNothing);
      expect(_body('Grandchild'), findsOneWidget);
      await _tap(t, find.text('收起 1 条回复').last);
      expect(_body('Grandchild'), findsNothing);
      await _choose(t, '论坛评论', delete: true);
      await _tap(t, find.text('确认删除'));
      expect(app.writes.last.$1, contains('DeleteThreadComment('));
      expect(app.writes.last.$2, {'id': 17});
      expect(_body('Updated comment'), findsNothing);
      expect(find.text('这条评论已删除'), findsOneWidget);
      await _tap(t, find.text('展开 1 条回复'));
      for (final text in ['First page', 'Parent', 'Grandchild']) {
        expect(_body(text), findsOneWidget);
      }
      expect(app.pages, [1, 2]);
      expect(
        app.controller.aniListSession.replyCount(
          AniListActivityItem.fromGraphQl(_topic, kind: 'thread'),
        ),
        2,
      );
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'Private replies stay on the original activity and a repeated save writes once',
    (t) async {
      final app = _Community()..message = true;
      await app.open(t);
      expect(find.byTooltip('管理文字动态'), findsNothing);
      await _choose(t, '私密回复');
      expect(find.text('编辑私密回复'), findsOneWidget);
      expect(find.textContaining('公开'), findsNothing);
      await t.enterText(find.byType(TextField), 'Private edit');
      app.private = false;
      await _tap(t, find.text('保存修改'));
      expect(find.textContaining('可见范围已更改'), findsOneWidget);
      expect(app.writes, isEmpty);
      app.private = true;
      final save = t
          .widget<NouveauVineButton>(
            find.widgetWithText(NouveauVineButton, '保存修改'),
          )
          .onPressed!;
      save();
      save();
      await t.pumpAndSettle();
      expect(app.writes.single.$1, contains('SaveActivityReply(id:'));
      expect(app.writes.single.$2, {
        'id': 17,
        'root': 23,
        'text': 'Private edit',
      });
      expect(app.controller.aniListSession.feedRevision, 0);
      expect(_body('Updated reply'), findsOneWidget);
      expect(_body('Private message'), findsOneWidget);
      app.deleteOk = false;
      await _choose(t, '私密回复', delete: true);
      await _tap(t, find.text('确认删除'));
      expect(find.textContaining('未能确认删除结果'), findsOneWidget);
      expect(_body('Updated reply'), findsOneWidget);
      app.deleteOk = true;
      await _choose(t, '私密回复', delete: true);
      await _tap(t, find.text('确认删除'));
      expect(app.writes.last.$1, contains('DeleteActivityReply('));
      expect(app.writes.last.$2, {'id': 17});
      expect(_body('Updated reply'), findsNothing);
      expect(
        app.controller.aniListSession.replyCount(
          AniListActivityItem.fromGraphQl(_message),
        ),
        0,
      );
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'Locking a post disables management of the post and all replies',
    (t) async {
      final app = _Community()..locked = true;
      await app.open(t);
      expect(find.byTooltip('管理文字动态'), findsNothing);
      expect(find.byTooltip('管理动态回复'), findsNothing);
      expect(app.writes, isEmpty);
    },
  );

  testWidgets('No ownership actions without a signed-in viewer', (t) async {
    final app = _Community();
    await app.open(t, signedIn: false);
    expect(find.byTooltip('管理文字动态'), findsNothing);
    expect(find.byTooltip('管理动态回复'), findsNothing);
    expect(app.writes, isEmpty);
  });

  testWidgets('Switching accounts removes an open delete confirmation', (
    t,
  ) async {
    final app = _Community();
    await app.open(t);
    await _choose(t, '动态回复', delete: true);
    app.viewer = _other;
    final changed = app.controller.connectAniListWithToken('new');
    await t.pumpAndSettle();
    await changed;
    await t.pumpAndSettle();
    expect(find.text('确认删除'), findsNothing);
    expect(find.text('账号已变更，请重新打开'), findsOneWidget);
    await _tap(t, find.text('关闭'));
    expect(find.byTooltip('管理动态回复'), findsNothing);
    expect(app.writes, isEmpty);
  });

  testWidgets(
    'Late preflight after reconnecting the same viewer never sends the old draft',
    (t) async {
      final app = _Community();
      await app.open(t);
      await _choose(t, '动态回复');
      await t.enterText(find.byType(TextField), 'Old session draft');
      app.pendingRead = Completer<AniListJson>();
      await _tap(t, find.text('保存修改'));
      expect(find.text('保存中…'), findsOneWidget);
      final changed = app.controller.connectAniListWithToken('mock');
      await t.pumpAndSettle();
      await changed;
      await t.pumpAndSettle();
      expect(find.text('Old session draft'), findsNothing);
      app.pendingRead!.complete({
        'Viewer': _me,
        'Activity': _text,
        'ActivityReply': {..._reply, 'text': _original},
      });
      await t.pumpAndSettle();
      expect(app.writes, isEmpty);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('A late server acknowledgement cannot update a new account', (
    t,
  ) async {
    final app = _Community();
    await app.open(t);
    await _choose(t, '文字动态');
    await t.enterText(find.byType(TextField), 'Old edit');
    app.pendingWrite = Completer<AniListJson>();
    await _tap(t, find.text('保存修改'));
    expect(app.writes, hasLength(1));
    await app.controller.disconnectAniList();
    await t.pumpAndSettle();
    app.pendingWrite!.complete({
      'result': {..._text, 'text': 'Old edit'},
    });
    await t.pumpAndSettle();
    expect(app.controller.aniListSession.feedRevision, 0);
    expect(find.text('账号已变更，请重新打开'), findsOneWidget);
    expect(_body('Old edit'), findsNothing);
    expect(t.takeException(), isNull);
  });
}
