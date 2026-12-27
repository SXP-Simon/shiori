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
            handler.resolve(Response(requestOptions: request, statusCode: 502));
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

  Object reply(String path, BangumiJson query) => switch (path) {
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
      expect(find.text('Do not expose this'), findsNothing);
      await _tap(t, find.text('Completed 4'));
      expect(api.requests.last.queryParameters['type'], 2);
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
