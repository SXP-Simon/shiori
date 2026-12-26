import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/data/anilist/anilist_link.dart';
import 'package:shiori/data/anilist/anilist_markup.dart';
import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/data/nine_anime/nine_anime_client.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/anilist/common.dart';
import 'package:shiori/ui/anilist/community.dart';
import 'package:shiori/ui/anilist/images.dart';
import 'package:shiori/ui/anilist/navigation.dart';
import 'package:shiori/ui/screens/discover_screen.dart';
import 'package:shiori/ui/widgets/anilist_sheets.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'support/anilist_fixture.dart';
import 'support/credential_fixture.dart';

const _user = {'id': 42, 'name': 'Reader'};
const _author = {'id': 32, 'name': 'Writer'};
const _topic = {
  'id': 88020,
  'title': 'A new discussion',
  'body': 'Opening',
  'replyCount': 5,
  'user': _author,
};
const _response = {
  'id': 3106987,
  'threadId': 88020,
  'siteUrl': 'https://anilist.co/forum/thread/88020/comment/3106987',
  'user': _author,
  'comment':
      '<p>Target reply</p><div class="markdown-spoiler"><p>The ending</p><img src="https://images.example.org/hidden.png"></div>',
};
const _branch = {
  'id': 3105315,
  'threadId': 88020,
  'user': _user,
  'comment': 'Root comment',
  'childComments': [
    {
      'id': 3106929,
      'threadId': 88020,
      'user': _user,
      'comment': 'Parent comment',
      'childComments': [_response],
    },
  ],
};

class _Source extends NineAnimeClient {
  final queries = <String>[];
  @override
  Future<List<AnimeCardItem>> search(String query, {int page = 1}) async {
    queries.add(query);
    return [];
  }

  @override
  Future<List<AnimeCardItem>> browse(BrowseFilter filter) =>
      search(filter.query);
}

class _App {
  final api = AniListFixture();
  final source = _Source();
  late final controller = AppController(anilist: api.client, client: source);
  final writes = <AniListJson>[];
  final pages = <int>[];
  Completer<AniListJson>? signIn;
  bool focusedMissing = false;
  bool locked = false;

  FutureOr<AniListJson> respond(String q, AniListJson vars) {
    if (q.contains('Viewer')) return signIn?.future ?? {'Viewer': _user};
    if (q.trimLeft().startsWith('mutation')) {
      writes.add(vars);
      return {
        'result': {'id': 999, 'user': _user, 'comment': '<b>Posted!</b>'},
      };
    }
    if (q.contains('ThreadComment(threadId:')) {
      return {
        'ThreadComment': focusedMissing ? [] : [_branch],
      };
    }
    if (q.contains('Thread(')) {
      return {
        'Thread': {..._topic, 'isLocked': locked},
      };
    }
    if (q.contains('threadComments(')) {
      pages.add(vars['page']);
      return {
        'Page': {
          'pageInfo': {'hasNextPage': vars['page'] == 1},
          'replies': [
            if (vars['page'] == 1)
              {'id': 41, 'comment': 'Page one', 'user': _author}
            else
              _branch,
          ],
        },
      };
    }
    if (q.contains('Activity(')) {
      return {
        'Activity': {
          'id': 25,
          'text': 'Post via link',
          'user': _user,
          '__typename': 'TextActivity',
        },
      };
    }
    return {
      'Page': {'replies': []},
    };
  }

  Future<void> open(
    WidgetTester tester,
    Widget body, {
    Size size = const Size(405, 910),
  }) async {
    SharedPreferences.setMockInitialValues({'shiori_app_language_v1': 'zh'});
    api.respond = respond;
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      await controller.bootstrap(fetchRemote: false);
      await controller.connectAniListWithToken('viewer');
    });
    await tester.pumpWidget(
      MaterialApp(
        locale: AppLanguage.zh.locale,
        supportedLocales: AppLanguage.supportedLocales,
        localizationsDelegates: AppLanguage.localizationsDelegates,
        theme: buildNouveauTheme(BotanicalPalette.azure, Brightness.light),
        home: Scaffold(body: body),
      ),
    );
    await tester.pumpAndSettle();
  }
}

Future<void> _tap(WidgetTester t, Finder f) async {
  await t.ensureVisible(f);
  await t.pumpAndSettle();
  await t.tap(f);
  await t.pumpAndSettle();
}

Finder _text(String label) => find.textContaining(label, findRichText: true);

void main() {
  setUp(mockCredentials);
  testWidgets(
    'Deep comment links open their actual branch, highlight the nested target and can return to all replies',
    (t) async {
      final app = _App();
      final link = AniListLink.parse(_response['siteUrl'] as String)!;
      await app.open(
        t,
        aniListLinkPage(app.controller, link),
        size: const Size(320, 620),
      );
      expect(app.api.variables, {'id': 88020, 'comment': 3106987});
      expect(find.text('所在楼层', skipOffstage: false), findsOneWidget);
      expect(_text('Parent comment'), findsOneWidget);
      expect(_text('The ending'), findsNothing);
      expect(find.byType(AniListInlineImage), findsNothing);
      expect(
        t
            .widgetList<AniListPanel>(find.byType(AniListPanel))
            .where((e) => e.highlighted),
        hasLength(1),
      );
      expect(_text('Target reply').hitTestable(), findsOneWidget);
      await _tap(t, find.text('收起 1 条回复').last);
      expect(_text('Target reply'), findsNothing);
      await _tap(t, find.text('展开 1 条回复'));
      expect(_text('Target reply'), findsOneWidget);
      await _tap(t, find.text('查看全部回复', skipOffstage: false));
      expect(app.api.query, contains('sort:ID)'));
      expect(_text('Page one'), findsOneWidget);
      await _tap(t, find.text('最早在前'));
      expect(app.api.query, contains('sort:ID_DESC'));
      expect(find.text('最新在前'), findsOneWidget);
      expect(app.writes, isEmpty);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'Quoting on page two excludes hidden content, targets the parent, and keeps both pages',
    (t) async {
      final app = _App();
      await app.open(
        t,
        AniListDiscussionScreen(
          controller: app.controller,
          id: 88020,
          thread: true,
        ),
        size: const Size(402, 1740),
      );
      await _tap(t, find.text('加载更多'));
      expect(app.pages, [1, 2]);
      await _tap(t, find.byTooltip('引用回复').last);
      final input = t.widget<TextField>(find.byType(TextField)).controller!;
      expect(input.text, '> @Writer · Target reply\n\n');
      await _tap(t, find.text('发送回复'));
      expect(find.text('请先输入内容'), findsOneWidget);
      final draft = '${input.text}Response';
      await t.enterText(find.byType(TextField), draft);
      await _tap(t, find.text('发送回复'));
      expect(app.writes.single, {
        'id': 88020,
        'parent': 3106987,
        'text': draft,
      });
      expect(app.pages, [1, 2]);
      for (final value in ['Page one', 'Target reply', 'Posted!']) {
        expect(_text(value), findsOneWidget);
      }
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'A missing or locked target always offers the full discussion without a reply action',
    (t) async {
      final app = _App()
        ..focusedMissing = true
        ..locked = true;
      await app.open(
        t,
        AniListDiscussionScreen(
          controller: app.controller,
          id: 88020,
          thread: true,
          commentId: 42,
        ),
      );
      expect(find.textContaining('未找到这条评论'), findsOneWidget);
      expect(find.byTooltip('引用回复'), findsNothing);
      await _tap(t, find.text('查看全部回复'));
      expect(find.widgetWithText(TextButton, '回复'), findsNothing);
      expect(_text('Page one'), findsOneWidget);
    },
  );

  testWidgets(
    'Picture, spoiler and quote tools edit and preview drafts locally',
    (t) async {
      final app = _App();
      await app.open(
        t,
        AniListDiscussionScreen(
          controller: app.controller,
          id: 88020,
          thread: true,
        ),
      );
      await _tap(t, find.widgetWithText(TextButton, '回复').first);
      final input = t.widget<TextField>(find.byType(TextField)).controller!;
      await t.enterText(find.byType(TextField), 'Mystery');
      input.selection = const TextSelection(baseOffset: 0, extentOffset: 7);
      await _tap(t, find.byTooltip('标记剧透'));
      expect(input.text, '~!Mystery!~');
      await _tap(t, find.byTooltip('插入网络图片'));
      await t.enterText(find.byType(TextField).last, 'file:///bad');
      await _tap(t, find.text('插入'));
      expect(find.text('请输入有效的网页地址'), findsOneWidget);
      const url = 'https://images.example.org/test.png?a=1&b=2';
      await t.enterText(find.byType(TextField).last, url);
      await _tap(t, find.text('插入'));
      expect(input.text, contains('![]($url)'));
      final calls = app.api.calls.length;
      await _tap(t, find.byTooltip('预览'));
      expect(find.text('本地预览'), findsOneWidget);
      expect(_text('查看剧透'), findsOneWidget);
      expect(
        t.widget<AniListInlineImage>(find.byType(AniListInlineImage)).url,
        url,
      );
      expect(app.api.calls, hasLength(calls));
      await _tap(t, find.text('返回编辑'));
      expect(input.text, contains('Mystery'));
      expect(app.writes, isEmpty);
    },
  );

  test(
    'Forum text excludes spoilers and nested quotes and respects legacy escaped links',
    () {
      final quote = aniListQuoteExcerpt(
        '<p>A</p><blockquote>secret</blockquote><p>B</p>~!hidden!~<details>hidden</details>',
      );
      expect(quote, 'A B');
      final html = previewAniListMarkdown(
        '> Original\n\n**Response**\nsecond\n\n~!finale!~',
      );
      final doc = parseAniListMarkup(html);
      expect(doc.querySelector('blockquote')!.text.trim(), 'Original');
      expect(doc.querySelector('strong')!.text, 'Response');
      expect(doc.querySelector('br'), isNotNull);
      expect(doc.querySelector('shiori-spoiler')!.text, 'finale');
      const url = 'https://cdn.example.org/a.jpg';
      final auto = parseAniListMarkup(
        '[img]<a href="$url[/img">$url[/img</a>]',
      );
      expect(auto.querySelector('img')!.attributes['src'], url);
      expect(
        parseAniListMarkup(
          '[img]$url?a=1&amp;b=2[/img]',
        ).querySelector('img')!.attributes['src'],
        '$url?a=1&b=2',
      );
    },
  );

  testWidgets(
    'A dismissed authorization check cannot switch accounts in the background',
    (t) async {
      final app = _App();
      await app.open(
        t,
        Builder(
          builder: (context) => TextButton(
            onPressed: () => showAniListConnectSheet(context, app.controller),
            child: const Text('Switch'),
          ),
        ),
      );
      app.signIn = Completer<AniListJson>();
      await _tap(t, find.text('Switch'));
      await t.enterText(find.byType(TextField).last, 'other');
      await _tap(t, find.text('确认连接'));
      expect(find.text('正在验证…'), findsOneWidget);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      app.signIn!.complete({
        'Viewer': {'id': 77, 'name': 'New'},
      });
      await t.pumpAndSettle();
      expect(app.controller.anilistUser?.id, 42);
      expect(app.controller.store.loadAniListToken(), 'viewer');
    },
  );

  testWidgets(
    'Signing out invalidates notes, the favourite button, and all public post actions',
    (t) async {
      final app = _App();
      const media = AniListMediaInfo(
        id: 11,
        siteUrl: '',
        englishTitle: 'Story',
        mediaListEntry: AniListMediaListEntry(
          id: 35,
          mediaId: 11,
          status: AniListMediaStatus.current,
          progress: 2,
          notes: 'Private notes',
          isPrivate: true,
        ),
      );
      await app.open(
        t,
        Builder(
          builder: (context) => TextButton(
            onPressed: () =>
                showAniListEntrySheet(context, app.controller, media),
            child: const Text('Edit'),
          ),
        ),
      );
      await _tap(t, find.text('Edit'));
      expect(find.text('Private notes'), findsOneWidget);
      await app.controller.disconnectAniList();
      await t.pumpAndSettle();
      expect(find.text('Private notes'), findsNothing);
      expect(find.byType(AniListFavouriteButton), findsNothing);
      expect(find.text('发公开动态'), findsNothing);
      expect(find.text('账号已变更，请重新打开'), findsOneWidget);
      expect(app.writes, isEmpty);
    },
  );

  testWidgets(
    'Root search never passes AniList links to the source, including the debounce interval',
    (t) async {
      final app = _App();
      await app.open(t, DiscoverScreen(controller: app.controller));
      app.source.queries.clear();
      await t.enterText(
        find.byType(TextField),
        'https://anilist.co/activity/25',
      );
      await t.pump(const Duration(milliseconds: 460));
      await t.pumpAndSettle();
      expect(app.source.queries, isEmpty);
      expect(find.text('在 Shiori 中打开'), findsOneWidget);
      await t.testTextInput.receiveAction(TextInputAction.search);
      await t.pumpAndSettle();
      expect(find.byType(AniListDiscussionScreen), findsOneWidget);
      expect(_text('Post via link'), findsOneWidget);
      expect(app.source.queries, isEmpty);
    },
  );

  testWidgets(
    'Retry after refreshing a final page loads the failed page, even with old rows still visible',
    (t) async {
      final app = _App();
      final pages = <int>[];
      await app.open(
        t,
        AniListPagedView<String>(
          requestKey: 'test',
          load: (page) async {
            pages.add(page);
            if (pages.length == 2) throw StateError('offline');
            return AniListPage(['page ${pages.length}']);
          },
          itemBuilder: (_, label) => Text(label),
        ),
      );
      t.state<RefreshIndicatorState>(find.byType(RefreshIndicator)).show();
      await t.pumpAndSettle();
      expect(find.text('page 1'), findsOneWidget);
      await _tap(t, find.text('重试'));
      expect(pages, [1, 1, 1]);
      expect(find.text('page 3'), findsOneWidget);
    },
  );
}
