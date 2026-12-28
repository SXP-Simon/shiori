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

const _anime = BangumiSubject(id: 15, name: 'Test show', nameCn: '示例番剧');
const _user = {'id': 9, 'username': 'reader', 'nickname': 'Reader'};
const _subject = {'id': 15, 'name': 'A title', 'type': 2};
const _topic = {
  'id': 12,
  'title': 'Discuss this',
  'creator': _user,
  'creatorID': 9,
  'createdAt': 1000,
  'replyCount': 1,
};
const _review = {
  'id': 13,
  'title': 'Book report',
  'summary': 'Review excerpt',
  'replies': 1,
};
const _index = {
  'id': 7,
  'title': 'Favourites from the 90s',
  'total': 3,
  'user': _user,
};
const _reply = {
  'id': 1,
  'user': _user,
  'content': 'First reply',
  'createdAt': 1001,
};

const _group = {
  'id': 31,
  'name': 'dev',
  'nsfw': false,
  'accessible': true,
  'title': 'Public devs',
  'members': 9,
  'topics': 4,
  'icon': 'https://invalid.example/icon.png',
};
final BangumiJson _thread = {
  ..._topic,
  'parentID': 31,
  'title': 'Open discussion',
  'display': 1,
  'state': 0,
};
const _status = {
  'id': 40,
  'uid': 9,
  'cat': 5,
  'type': 1,
  'createdAt': 777,
  'replies': 2,
  'memo': {
    'status': {
      'tsukkomi':
          'Public activity [mask]Spoiler text[/mask] [img]https://invalid.example/a[/img]',
    },
  },
};
const _visible = {..._subject, 'nsfw': false, 'locked': false};
const _interest = {
  'id': 51,
  'type': 3,
  'comment': 'Currently shared',
  'rate': 8,
};
final BangumiJson _activity = {
  ..._status,
  'id': 39,
  'cat': 3,
  'type': 10,
  'memo': {
    'subject': [
      {
        'subject': _visible,
        'collectID': 51,
        'comment': 'Old deleted comment',
        'rate': 7,
      },
    ],
  },
};
final BangumiJson _progress = {
  ..._status,
  'id': 38,
  'cat': 4,
  'type': 2,
  'memo': {
    'progress': {
      'single': {
        'subject': _visible,
        'episode': {'subjectID': 15, 'type': 0, 'sort': 4},
      },
    },
  },
};
const _publicReply = {..._reply, 'state': 0, 'mainID': 40, 'creatorID': 9};

BangumiJson _page(List<Object?> data) => {'data': data, 'total': data.length};

class _Social {
  _Social() {
    final client = BangumiClient(dio: dio);
    client.bind(const BangumiUser(id: 9, username: 'reader'), 'fixture-token');
    app = AppController(bangumi: BangumiSession(client: client));
    addTearDown(() => dio.close(force: true));
    addTearDown(app.dispose);
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (request, handler) async {
          requests.add(request);
          final path = request.uri.path;
          if (path == fail) {
            handler.resolve(
              Response(requestOptions: request, statusCode: failCode),
            );
            return;
          }
          if (path.endsWith('/comments') && path.contains('/subjects/')) {
            await delayed?.future;
          }
          handler.resolve(
            Response(
              requestOptions: request,
              statusCode: 200,
              data: reply(path, request.queryParameters),
            ),
          );
        },
      ),
    );
  }
  final dio = Dio();
  late final AppController app;
  final requests = <RequestOptions>[];
  Completer<void>? delayed;
  String? fail;
  int failCode = 502;
  BangumiJson parent = _group;
  BangumiJson thread = _thread;
  List<BangumiJson> timeline = [_status, _activity, _progress];

  Object reply(String path, BangumiJson query) => switch (path) {
    '/p1/users/reader/timeline' => timeline,
    '/p1/users/reader/collections/subjects' => _page([
      {..._visible, 'interest': _interest},
      {..._visible, 'id': 16, 'nsfw': true, 'interest': _interest},
      {
        ..._visible,
        'id': 17,
        'interest': {..._interest, 'private': true},
      },
    ]),
    '/p1/timeline/40/replies' => [
      {
        ..._publicReply,
        'replies': [
          {..._publicReply, 'id': 10, 'content': 'Nested public reply'},
          {..._publicReply, 'id': 11, 'state': 8, 'content': 'Collapsed post'},
          {
            ..._publicReply,
            'id': 12,
            'mainID': 41,
            'content': 'Unrelated post',
          },
        ],
      },
      {..._publicReply, 'id': 13, 'state': 6, 'content': 'Deleted'},
      {..._publicReply, 'id': 14, 'mainID': 42, 'content': 'Wrong thread'},
      {..._publicReply, 'id': 15, 'content': 'Second reply'},
    ],
    '/p1/groups' || '/p1/users/reader/groups' => _page([
      parent,
      {..._group, 'id': 32, 'nsfw': true, 'title': 'Adult group'},
      {..._group, 'id': 33, 'accessible': false, 'title': 'Closed group'},
      {..._group, 'id': 34, 'nsfw': null, 'title': 'Unrated group'},
    ]),
    '/p1/groups/dev' => {
      ...parent,
      'description': 'For everyone [img]https://invalid.example[/img]',
    },
    '/p1/groups/dev/topics' => _page([
      thread,
      {..._thread, 'id': 11, 'display': 2, 'title': 'Pending review'},
      {..._thread, 'id': 14, 'state': 7, 'title': 'Removed thread'},
      {..._thread, 'id': 15, 'parentID': 32, 'title': 'Foreign thread'},
      {..._thread, 'id': 16, 'nsfw': true, 'title': 'Explicit thread'},
    ]),
    '/p1/groups/-/topics/12' => {
      ...thread,
      'group': parent,
      'replies': [
        {..._publicReply, 'createdAt': 1000, 'content': 'Discussion opener'},
        {
          ..._publicReply,
          'id': 3,
          'content': 'First response',
          'replies': [
            {..._publicReply, 'id': 4, 'content': 'Middle reply'},
            {
              ..._publicReply,
              'id': 5,
              'private': true,
              'content': 'Removed reply',
            },
          ],
        },
        {..._publicReply, 'id': 6, 'state': 8, 'content': 'Folded response'},
        {
          ..._publicReply,
          'id': 7,
          'state': null,
          'content': 'Uncertain response',
        },
      ],
    },
    '/p1/subjects/15/comments' => {
      'total': 2,
      'limit': 1,
      'offset': query['offset'],
      'data': [
        {
          'id': query['offset'] == 0 ? 1 : 2,
          'user': _user,
          'comment': query['offset'] == 0 ? 'I liked this' : 'Second page',
          'rate': 8,
        },
      ],
    },
    '/p1/subjects/15/topics' => _page([
      _topic,
      {..._topic, 'id': 99, 'state': 2, 'title': 'Hidden topic'},
    ]),
    '/p1/subjects/-/topics/12' => {
      ..._topic,
      'subject': _subject,
      'replies': [
        {..._reply, 'createdAt': 1000, 'content': 'The topic opener'},
        {..._reply, 'id': 2},
        {..._reply, 'id': 3, 'state': 1, 'content': 'Removed'},
      ],
    },
    '/p1/subjects/15/reviews' => _page([
      {'id': 1, 'entry': _review, 'user': _user},
    ]),
    '/p1/blogs/13' => {
      ..._review,
      'content': '[b]Review text[/b] [mask]Twist[/mask]',
      'user': _user,
      'related': 1,
    },
    '/p1/blogs/13/subjects' => [_subject],
    '/p1/blogs/13/comments' => [_reply],
    '/p1/episodes/101/comments' || '/p1/characters/45/comments' => [
      {
        ..._reply,
        'replies': [
          {..._reply, 'id': 11, 'content': 'Nested reply'},
          {..._reply, 'id': 12, 'content': '[mask]Hidden second reply[/mask]'},
        ],
      },
      {..._reply, 'id': 2, 'createdAt': 2000, 'content': 'Newer reply'},
      {..._reply, 'id': 3, 'state': 1, 'content': 'Removed'},
    ],
    '/p1/users/reader' => {
      ..._user,
      'joinedAt': 1000,
      'bio': 'Reader biography',
      'stats': {
        'subject': {
          '2': {'1': 1, '2': 4, '3': 2},
          '1': {'2': 4},
        },
        'mono': {'person': 6, 'character': 7},
        'friend': 2,
        'blog': 3,
        'index': {'create': 2, 'collect': 5},
      },
    },
    '/v0/users/reader' => _user,
    '/v0/users/reader/collections' => _page([
      {
        'subject': query['subject_type'] == 2
            ? _subject
            : {..._subject, 'id': 21, 'type': 1, 'name': 'A book'},
        'type': query['type'] ?? 3,
        'ep_status': 2,
        'rate': 9,
        'comment': 'My public note',
      },
      {
        'subject': {..._subject, 'id': 22},
        'type': 2,
        'private': true,
        'comment': 'Do not expose this',
      },
    ]),
    '/v0/users/reader/collections/-/characters' => _page([
      {'id': 45, 'name': 'Character A'},
    ]),
    '/v0/users/reader/collections/-/persons' => _page([
      {'id': 46, 'name': 'Voice actor'},
    ]),
    '/p1/users/reader/friends' => _page([
      {'id': 2, 'username': 'friend', 'nickname': 'A friend'},
    ]),
    '/p1/users/reader/followers' => _page([
      {'id': 3, 'username': 'follower', 'nickname': 'A follower'},
    ]),
    '/p1/users/reader/blogs' => _page([
      _review,
      {..._review, 'id': 14, 'public': false, 'title': 'Private post'},
    ]),
    '/p1/subjects/15/indexes' || '/p1/users/reader/indexes' => _page([
      _index,
      {..._index, 'id': 99, 'private': true, 'title': 'Secret index'},
    ]),
    '/p1/users/reader/collections/indexes' => _page([
      {..._index, 'title': 'Saved index'},
    ]),
    '/v0/indices/7' => {
      ..._index,
      'creator': _user,
      'desc': 'An index description',
      'stat': {'collects': 8},
    },
    '/v0/indices/7/subjects' => _page([
      {..._subject, 'comment': 'Curator note'},
    ]),
    _ => _page([]),
  };

  Future<void> open(
    WidgetTester t,
    Widget page, {
    bool chinese = false,
    bool dark = false,
    double scale = 1.25,
  }) async {
    t.view.physicalSize = const Size(328, 640);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        locale: (chinese ? AppLanguage.zh : AppLanguage.en).locale,
        supportedLocales: AppLanguage.supportedLocales,
        localizationsDelegates: AppLanguage.localizationsDelegates,
        theme: buildNouveauTheme(
          BotanicalPalette.coralRose,
          dark ? Brightness.dark : Brightness.light,
        ),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: page,
      ),
    );
    if (delayed == null) await t.pumpAndSettle();
  }

  void anonymous() {
    expect(requests, isNotEmpty);
    for (final request in requests) {
      expect(request.method, 'GET');
      expect(request.headers['Authorization'], isNull);
      expect(request.headers['Cookie'], isNull);
      expect(request.followRedirects, isFalse);
      expect(
        request.uri.host,
        request.uri.path.startsWith('/p1/') ? 'next.bgm.tv' : 'api.bgm.tv',
      );
    }
  }
}

Future<void> _tap(WidgetTester t, Finder finder, {bool settle = true}) async {
  await t.ensureVisible(finder);
  await t.pump(const Duration(milliseconds: 240));
  await t.tap(finder);
  if (settle) await t.pumpAndSettle();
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

  const reader = BangumiUser(id: 9, username: 'reader');

  test(
    'Timeline uses exclusive cursors, verifies privacy in one read and omits old notes',
    () async {
      final api = _Social();
      final client = api.app.bangumi.client;
      final page = await client.userTimeline(reader, limit: 3);
      expect(page.until, 38);
      expect(page.items.map((v) => v.post.id), [40, 39, 38]);
      expect(page.items[1].post.content, isEmpty);
      expect(page.items[1].post.rate, 0);
      expect(page.items[2].progress, 4);
      expect(api.requests, hasLength(2));
      api.timeline = [
        {..._status, 'id': 37},
      ];
      final next = await client.userTimeline(
        reader,
        category: 5,
        until: page.until,
      );
      expect(next.until, isNull);
      expect(api.requests.last.queryParameters, {
        'cat': 5,
        'type': 1,
        'limit': 20,
        'until': 38,
      });
      await expectLater(
        client.userTimeline(reader, until: 37),
        throwsA(isA<BangumiError>()),
      );
      api.anonymous();
    },
  );

  test(
    'Missing public collections, changed visibility and foreign timeline records never leak',
    () async {
      final api = _Social();
      final client = api.app.bangumi.client;
      api.fail = '/p1/users/reader/collections/subjects';
      expect((await client.userTimeline(reader)).items.single.post.id, 40);
      api.fail = null;
      api.timeline = [
        {..._status, 'uid': 11},
        {..._status, 'id': 39, 'private': true},
        {..._status, 'id': 38, 'nsfw': true},
        {
          ..._status,
          'id': 37,
          'cat': 6,
          'memo': {
            'blog': {'id': 3, 'uid': 9, 'title': 'Old blog', 'public': false},
          },
        },
        {
          ..._status,
          'id': 36,
          'cat': 7,
          'memo': {
            'index': {..._index, 'uid': 9, 'private': true},
          },
        },
        {
          ..._status,
          'id': 35,
          'cat': 1,
          'type': 3,
          'memo': {
            'daily': {
              'groups': [
                {..._group, 'accessible': false},
              ],
            },
          },
        },
        for (final (i, subject) in [
          _subject,
          {..._visible, 'id': 16},
          {..._visible, 'id': 17},
          {..._visible, 'nsfw': true},
          {..._visible, 'locked': true},
        ].indexed)
          {
            ..._activity,
            'id': 34 - i,
            'memo': {
              'subject': [
                {'subject': subject, 'collectID': 51},
              ],
            },
          },
      ];
      expect((await client.userTimeline(reader)).items, isEmpty);
      api.anonymous();
    },
  );

  test(
    'Public wiki, blog, index, group and character activity keep verified destinations',
    () async {
      final api = _Social();
      api.timeline = [
        {
          ..._status,
          'id': 28,
          'cat': 2,
          'memo': {
            'wiki': {'subject': _visible},
          },
        },
        {
          ..._status,
          'id': 27,
          'cat': 6,
          'memo': {
            'blog': {'id': 3, 'uid': 9, 'title': 'My blog', 'public': true},
          },
        },
        {
          ..._status,
          'id': 26,
          'cat': 7,
          'memo': {
            'index': {..._index, 'uid': 9, 'private': false},
          },
        },
        {
          ..._status,
          'id': 25,
          'cat': 1,
          'type': 3,
          'memo': {
            'daily': {
              'groups': [_group],
            },
          },
        },
        {
          ..._status,
          'id': 24,
          'cat': 8,
          'memo': {
            'mono': {
              'characters': [
                {'id': 4, 'nsfw': false, 'lock': false, 'name': 'Character'},
                {'id': 5, 'name': 'Unknown'},
              ],
            },
          },
        },
      ];
      final rows = (await api.app.bangumi.client.userTimeline(reader)).items;
      expect(rows[0].subjects.single.id, 15);
      expect(rows[1].blog?.id, 3);
      expect(rows[2].index?.id, 7);
      expect(rows[3].groups.single.name, 'dev');
      expect(rows[4].people.single.id, 4);
      api.anonymous();
    },
  );

  test(
    'Public group access, parent identity and topic moderation are checked on every route',
    () async {
      final api = _Social();
      final client = api.app.bangumi.client;
      await expectLater(
        client.group('../private'),
        throwsA(isA<BangumiError>()),
      );
      expect(api.requests, isEmpty);
      final groups = await client.groups(user: reader);
      expect(groups.items.single.iconUrl, isEmpty);
      expect(
        (await client.groupTopics(groups.items.single)).items.single.id,
        12,
      );
      final post = await client.groupTopic(12);
      expect(post.content, 'Discussion opener');
      expect(post.children.single.content, 'First response');
      expect(post.children.single.children.single.content, 'Middle reply');
      for (final hidden in [
        {'nsfw': true},
        {'accessible': false},
        {'nsfw': null},
        {'accessible': null},
        {'private': true},
      ]) {
        api.parent = {..._group, ...hidden};
        await expectLater(client.group('dev'), throwsA(isA<BangumiError>()));
        await expectLater(client.groupTopic(12), throwsA(isA<BangumiError>()));
      }
      api.parent = _group;
      for (final data in [
        {'display': 2},
        {'state': 8},
        {'parentID': 71},
        {'id': 99},
      ]) {
        api.thread = {..._thread, ...data};
        await expectLater(client.groupTopic(12), throwsA(isA<BangumiError>()));
      }
      api.anonymous();
    },
  );

  testWidgets(
    'Timeline reply threads hide spoilers and preserve a signed-out request path',
    (t) async {
      final api = _Social();
      await api.open(
        t,
        BgmUserPage(controller: api.app, username: 'reader'),
        scale: 1.4,
      );
      await _tap(t, find.text('Timeline'));
      await _tap(t, find.text('Posts'));
      expect(find.textContaining('Public activity'), findsOneWidget);
      expect(find.textContaining('Spoiler text'), findsNothing);
      expect(find.textContaining('https://'), findsNothing);
      await _tap(t, find.text('Replies · 2'));
      expect(find.text('First reply'), findsOneWidget);
      expect(find.text('Wrong thread'), findsNothing);
      expect(find.textContaining('Collapsed post'), findsNothing);
      await _tap(t, find.text('Show spoilers'));
      expect(find.textContaining('Spoiler text'), findsOneWidget);
      await _tap(t, find.text('View replies (1)'));
      expect(find.text('Nested public reply'), findsOneWidget);
      expect(find.text('Unrelated post'), findsNothing);
      api.anonymous();
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'User groups open public topics with nested replies on a narrow Chinese profile',
    (t) async {
      final api = _Social();
      await api.open(
        t,
        BgmUserPage(controller: api.app, username: 'reader'),
        chinese: true,
        dark: true,
        scale: 1.45,
      );
      await _tap(t, find.text('小组'));
      expect(find.text('Closed group'), findsNothing);
      expect(find.text('Adult group'), findsNothing);
      await _tap(t, find.text('Public devs'));
      expect(find.text('Foreign thread'), findsNothing);
      expect(find.text('Explicit thread'), findsNothing);
      expect(find.textContaining('https://'), findsNothing);
      await _tap(t, find.text('Open discussion'));
      expect(find.text('Discussion opener'), findsOneWidget);
      expect(find.text('First response'), findsOneWidget);
      expect(find.text('Folded response'), findsNothing);
      await _tap(t, find.text('查看 1 条回复'));
      expect(find.text('Middle reply'), findsOneWidget);
      expect(find.text('Removed reply'), findsNothing);
      api.anonymous();
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'Denied or inaccessible parents lead to Bangumi without requesting topics',
    (t) async {
      final api = _Social()..parent = {..._group, 'accessible': false};
      await api.open(t, BgmGroupPage(controller: api.app, name: 'dev'));
      expect(find.text('View on Bangumi'), findsOneWidget);
      expect(api.requests.single.uri.path, '/p1/groups/dev');
      api.parent = _group;
      api.fail = '/p1/groups/dev';
      api.failCode = 403;
      await _tap(t, find.byTooltip('Retry'));
      expect(api.requests.every((v) => v.uri.path == '/p1/groups/dev'), isTrue);
      expect(find.text('View on Bangumi'), findsOneWidget);
      api.fail = null;
      await _tap(t, find.byTooltip('Retry'));
      expect(find.text('Open discussion'), findsOneWidget);
      api.anonymous();
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'A stale embedded group cannot reveal a deep-linked topic after access changes',
    (t) async {
      final api = _Social()
        ..fail = '/p1/groups/dev'
        ..failCode = 403;
      await api.open(t, BgmGroupTopicPage(controller: api.app, id: 12));
      expect(find.text('View on Bangumi'), findsOneWidget);
      expect(find.text('Discussion opener'), findsNothing);
      expect(find.text('Public devs'), findsNothing);
      api.fail = null;
      api.thread = {..._thread, 'title': '[mask]Hidden headline[/mask]'};
      await _tap(t, find.byTooltip('Retry'));
      expect(find.textContaining('Hidden headline'), findsNothing);
      expect(find.text('Discussion opener'), findsOneWidget);
      await _tap(t, find.text('Show spoilers'));
      expect(find.textContaining('Hidden headline'), findsOneWidget);
      api.anonymous();
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'An unavailable public shelf keeps activity private and offers the website',
    (t) async {
      final api = _Social()
        ..timeline = [_activity, _progress]
        ..fail = '/p1/users/reader/collections/subjects';
      await api.open(
        t,
        BgmUserPage(controller: api.app, username: 'reader'),
        chinese: true,
      );
      await _tap(t, find.text('时间胶囊'));
      expect(find.text('前往 Bangumi 查看'), findsOneWidget);
      expect(find.text('A title'), findsNothing);
      api.fail = null;
      await _tap(t, find.byTooltip('重试'));
      expect(find.text('A title'), findsWidgets);
      expect(find.text('Old deleted comment'), findsNothing);
      await _tap(t, find.text('进度'));
      expect(find.text('看过 · 第 4 集'), findsOneWidget);
      api.anonymous();
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'Discover groups exposes only anonymous safe records and preserves sorting',
    (t) async {
      final api = _Social();
      await api.open(t, BgmGroupsPage(controller: api.app), scale: 1.45);
      expect(api.requests.last.queryParameters['sort'], 'updated');
      await _tap(t, find.text('Most members'));
      expect(api.requests.last.queryParameters['sort'], 'members');
      expect(find.text('Public devs'), findsOneWidget);
      expect(find.text('Unrated group'), findsNothing);
      api.anonymous();
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'Short comments load subsequent pages and switch to a readable topic',
    (t) async {
      final api = _Social();
      await api.open(t, BgmCommunity(controller: api.app, subject: _anime));
      expect(find.text('I liked this'), findsOneWidget);
      await _tap(t, find.text('Load more'));
      expect(find.text('Second page'), findsOneWidget);
      await _tap(t, find.text('Topics'));
      expect(find.text('Hidden topic'), findsNothing);
      await _tap(t, find.text('Discuss this'));
      expect(find.text('The topic opener'), findsOneWidget);
      expect(find.text('A title'), findsOneWidget);
      expect(find.text('First reply'), findsOneWidget);
      expect(find.text('Removed'), findsNothing);
      api.anonymous();
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'Streaming, stale tab requests and review spoilers stay independent',
    (t) async {
      final api = _Social()..delayed = Completer<void>();
      await api.open(
        t,
        BgmCommunity(controller: api.app, subject: _anime),
        chinese: true,
        dark: true,
      );
      await t.pump();
      expect(find.byType(NouveauStreamingShimmer), findsWidgets);
      await _tap(t, find.text('日志'));
      api.delayed!.complete();
      await t.pumpAndSettle();
      expect(find.text('I liked this'), findsNothing);
      await _tap(t, find.text('Book report'));
      expect(find.textContaining('Review text'), findsOneWidget);
      expect(find.textContaining('Twist'), findsNothing);
      expect(find.text('A title'), findsOneWidget);
      await _tap(t, find.text('显示剧透'));
      expect(find.textContaining('Twist'), findsOneWidget);
      await _tap(t, find.text('隐藏剧透'));
      expect(find.textContaining('Twist'), findsNothing);
      api.anonymous();
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'Episode replies are expandable and anonymous deleted comments are omitted',
    (t) async {
      final api = _Social();
      await api.open(
        t,
        BgmComments(
          controller: api.app,
          episode: const BangumiEpisode(id: 101, name: 'First'),
        ),
      );
      expect(find.text('Removed'), findsNothing);
      expect(find.text('Nested reply'), findsOneWidget);
      await _tap(t, find.text('Default'));
      expect(
        t.getTopLeft(find.text('Newer reply')).dy,
        lessThan(t.getTopLeft(find.text('First reply')).dy),
      );
      await _tap(t, find.text('View replies (2)'));
      expect(find.text('Nested reply'), findsOneWidget);
      expect(find.textContaining('Hidden second reply'), findsNothing);
      await _tap(t, find.text('Show spoilers'));
      expect(find.textContaining('Hidden second reply'), findsOneWidget);
      api.anonymous();
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('Character discussion can recover from a temporary outage', (
    t,
  ) async {
    final api = _Social()..fail = '/p1/characters/45/comments';
    await api.open(
      t,
      BgmComments(
        controller: api.app,
        person: const BangumiPerson(id: 45, isCharacter: true, name: 'Example'),
      ),
      chinese: true,
      dark: true,
    );
    api.fail = null;
    await _tap(t, find.byTooltip('重试'));
    expect(find.text('First reply'), findsOneWidget);
    api.anonymous();
    expect(t.takeException(), isNull);
  });

  testWidgets(
    'Public profile filters status and media type without using the signed-in token',
    (t) async {
      final api = _Social();
      await api.open(t, BgmUserPage(controller: api.app, username: 'reader'));
      expect(find.text('Anime 7'), findsOneWidget);
      expect(find.text('My public note'), findsOneWidget);
      expect(find.textContaining('Episode progress · 2'), findsOneWidget);
      expect(find.text('Do not expose this'), findsNothing);
      await _tap(t, find.text('Completed 4'));
      expect(api.requests.last.queryParameters['type'], 2);
      await _tap(t, find.text('Anime 7'));
      await _tap(t, find.text('Books 4'));
      expect(api.requests.last.queryParameters['subject_type'], 1);
      expect(api.requests.last.queryParameters.containsKey('type'), isFalse);
      expect(find.text('A book'), findsOneWidget);
      await _tap(t, find.text('About'));
      expect(find.text('Reader biography'), findsOneWidget);
      await _tap(t, find.text('Favorites'));
      expect(find.text('Character A'), findsOneWidget);
      await _tap(t, find.text('People 6'));
      expect(find.text('Voice actor'), findsOneWidget);
      api.anonymous();
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'Public blog, friends, followers and curated lists use separate feeds',
    (t) async {
      final api = _Social();
      await api.open(
        t,
        BgmUserPage(controller: api.app, username: 'reader'),
        chinese: true,
        dark: true,
        scale: 1.4,
      );
      await _tap(t, find.text('日志 3'));
      expect(find.text('Book report'), findsOneWidget);
      expect(find.text('Private post'), findsNothing);
      await _tap(t, find.text('好友'));
      expect(find.text('A friend'), findsOneWidget);
      await _tap(t, find.text('关注者'));
      expect(find.text('A follower'), findsOneWidget);
      await _tap(t, find.text('目录'));
      expect(find.text('Secret index'), findsNothing);
      await _tap(t, find.text('收藏的目录 5'));
      await _tap(t, find.text('Saved index'));
      expect(find.text('An index description'), findsOneWidget);
      expect(find.text('Curator note'), findsOneWidget);
      await _tap(t, find.text('动画').first);
      expect(api.requests.last.queryParameters['type'], 2);
      api.anonymous();
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'A failed optional statistics service keeps the stable profile accessible',
    (t) async {
      final api = _Social()..fail = '/p1/users/reader';
      await api.open(t, BgmUserPage(controller: api.app, username: 'reader'));
      expect(find.text('Reader'), findsOneWidget);
      expect(find.text('Anime'), findsOneWidget);
      expect(find.text('My public note'), findsOneWidget);
      expect(api.requests.any((r) => r.uri.path == '/v0/users/reader'), isTrue);
      api.anonymous();
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'Embedded images stay inert and nested or malformed spoilers stay hidden',
    (t) async {
      final api = _Social();
      await api.open(
        t,
        const Scaffold(
          body: BgmBody(
            'Text [img]https://invalid.example/image[/img] [mask]Secret [mask]Nested[/mask] ending[/mask] OK [mask]Tail',
          ),
        ),
      );
      expect(find.textContaining('https://'), findsNothing);
      expect(find.textContaining('Secret'), findsNothing);
      expect(find.textContaining('ending'), findsNothing);
      expect(find.textContaining('Tail'), findsNothing);
      expect(find.textContaining('OK'), findsOneWidget);
      await _tap(t, find.text('Show spoilers'));
      expect(find.textContaining('Secret'), findsOneWidget);
      expect(find.textContaining('https://'), findsNothing);
      expect(api.requests, isEmpty);
    },
  );

  testWidgets('Switching accounts does not repeat anonymous page requests', (
    t,
  ) async {
    final api = _Social();
    await api.open(
      t,
      ListenableBuilder(
        listenable: api.app.bangumi,
        builder: (_, _) => BgmCommunity(controller: api.app, subject: _anime),
      ),
    );
    expect(api.requests, hasLength(1));
    final session = api.app.bangumi;
    final before = session.epoch;
    SharedPreferences.setMockInitialValues({});
    await session.logout();
    expect(session.epoch, greaterThan(before));
    await session.save(const BangumiEntry(subject: _anime));
    await t.pumpAndSettle();
    expect(find.text('I liked this'), findsOneWidget);
    expect(api.requests, hasLength(1));
    api.anonymous();
  });
}
