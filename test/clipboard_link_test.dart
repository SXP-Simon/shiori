import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/core/share/shiori_share.dart';
import 'package:shiori/data/anilist/anilist_link.dart';
import 'package:shiori/data/bangumi_bridge.dart';
import 'package:shiori/data/title_index.dart';
import 'package:shiori/main.dart';
import 'package:shiori/services/clipboard_link_service.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/state/bangumi_session.dart';
import 'package:shiori/ui/bangumi/community.dart';
import 'package:shiori/ui/bangumi/profile.dart';
import 'package:shiori/ui/bangumi/routes.dart';
import 'package:shiori/ui/widgets/clipboard_link_sheet.dart';
import 'package:shiori_ui/shiori_ui.dart';

class _EmptyHttpAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async => ResponseBody.fromString(
    '{"data":[],"total":0}',
    200,
    headers: const {
      Headers.contentTypeHeader: ['application/json; charset=utf-8'],
    },
  );

  @override
  void close({bool force = false}) {}
}

class _OfflineBangumiClient extends BangumiClient {
  _OfflineBangumiClient()
    : super(dio: Dio()..httpClientAdapter = _EmptyHttpAdapter());

  @override
  Future<BangumiProfile> profile(String username) async => BangumiProfile(
    user: BangumiUser(id: 1, username: username, nickname: username),
  );

  @override
  Future<BangumiPost> groupTopic(int id) async => BangumiPost(
    id: id,
    title: 'Topic #$id',
    user: const BangumiUser(id: 1, username: 'op', nickname: 'OP'),
    siteUrl: 'https://bgm.tv/group/topic/$id',
    content: 'Offline stub topic',
  );
}

void main() {
  setUp(() {
    ClipboardLinkDetector.clearIgnoredCopies();
  });

  group('ClipboardLinkDetector.extractLinks', () {
    test('extracts clean Bangumi and AniList links from mixed chat text', () {
      final bgm = ClipboardLinkDetector.extractLinks(
        '朋友安利：《葬送的芙莉莲》神作！https://bgm.tv/subject/425998。赶紧看',
      );
      expect(bgm, hasLength(1));
      expect(bgm.single.isBangumi, isTrue);
      expect(bgm.single.bangumi!.page, 'subject');
      expect(bgm.single.bangumi!.id, 425998);

      final rakuen = ClipboardLinkDetector.extractLinks(
        '超展开讨论（https://bgm.tv/rakuen/topic/group/412345#post_3100123）太真实了！',
      );
      expect(rakuen, hasLength(1));
      expect(rakuen.single.bangumi!.page, 'groupTopic');
      expect(rakuen.single.bangumi!.id, 412345);
      expect(rakuen.single.bangumi!.postId, 3100123);

      final al = ClipboardLinkDetector.extractLinks(
        'Check this thread: https://anilist.co/forum/thread/88020/discussion/comment/3106987!',
      );
      expect(al, hasLength(1));
      expect(al.single.isAniList, isTrue);
      expect(al.single.anilist!.page, 'thread');
      expect(
        (al.single.anilist!.id, al.single.anilist!.commentId),
        (88020, 3106987),
      );
    });

    test(
      'extracts multiple distinct links, deduplicates mirrors, and caps count',
      () {
        const message = '''
这季必看推荐：
1. https://bgm.tv/subject/425998
2. https://chii.in/subject/425998
3. https://bgm.tv/group/topic/412345#post_99
4. https://anilist.co/anime/154587/Sousou-no-Frieren/
5. https://anilist.co/user/Josh/favorites
''';
        final links = ClipboardLinkDetector.extractLinks(message);
        expect(links, hasLength(4));
        expect(links[0].canonicalRoute, 'https://bgm.tv/subject/425998');
        expect(
          links[1].canonicalRoute,
          'https://bgm.tv/group/topic/412345#post_99',
        );
        expect(links[2].canonicalRoute, 'https://anilist.co/anime/154587');
        expect(
          links[3].canonicalRoute,
          'https://anilist.co/user/Josh/favorites',
        );
      },
    );

    test('rejects credentials, oversized blobs, and unrelated text fast', () {
      expect(ClipboardLinkDetector.extractLinks('just normal text'), isEmpty);
      expect(
        ClipboardLinkDetector.extractLinks('https://example.com/subject/1'),
        isEmpty,
      );
      expect(
        ClipboardLinkDetector.extractLinks(
          'https://bgm.tv/subject/1?access_token=secret123',
        ),
        isEmpty,
      );
      expect(
        ClipboardLinkDetector.extractLinks(
          'bearer abc https://anilist.co/anime/154587',
        ),
        isEmpty,
      );
      expect(
        ClipboardLinkDetector.extractLinks(
          '${'a' * 4100} https://bgm.tv/subject/1',
        ),
        isEmpty,
      );
    });

    test(
      'deduplicates, honors cooldown, and ignores self-copied links',
      () async {
        var now = DateTime(2026, 12, 28, 12, 0, 0);
        String? clip = 'https://bgm.tv/subject/425998';
        final detector = ClipboardLinkDetector(
          hasStrings: () async => clip != null && clip.isNotEmpty,
          readText: () async => clip,
          now: () => now,
        );

        final first = await detector.checkClipboard();
        expect(first, hasLength(1));

        // Within cooldown: skipped.
        now = now.add(const Duration(milliseconds: 200));
        clip = 'https://bgm.tv/subject/395378';
        expect(await detector.checkClipboard(), isEmpty);

        // After cooldown, new link detected.
        now = now.add(const Duration(seconds: 1));
        final second = await detector.checkClipboard();
        expect(second.single.bangumi!.id, 395378);

        // Same clipboard content again: deduplicated.
        now = now.add(const Duration(seconds: 2));
        expect(await detector.checkClipboard(), isEmpty);

        // Self-copied text inside Shiori is suppressed.
        const selfCopied = 'https://anilist.co/anime/154587';
        ClipboardLinkDetector.ignoreText(selfCopied);
        clip = selfCopied;
        now = now.add(const Duration(seconds: 2));
        expect(await detector.checkClipboard(), isEmpty);
      },
    );

    test('resolves offline title from TitleIndex without network', () async {
      final index = TitleIndex(
        load: () async =>
            '425998\t154587\t52991\t20230929\ttv\t\t\t\t葬送的芙莉莲\t葬送のフリーレン\tFrieren\t',
      );
      final link = ClipboardLinkDetector.extractLinks(
        'https://bgm.tv/subject/425998',
      ).single;
      expect(
        await link.resolveOfflineTitle(index, preferChinese: true),
        '葬送的芙莉莲',
      );
      expect(
        await link.resolveOfflineTitle(index, preferChinese: false),
        'Frieren',
      );
    });
  });

  group('ShioriApp clipboard jump scenarios', () {
    Future<AppController> makeController(WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({
        'shiori_viewing_mode_v1': ['mainland', 'bangumi'],
      });
      final controller = AppController(
        bangumi: BangumiSession(client: _OfflineBangumiClient()),
        titleIndex: TitleIndex(
          load: () async =>
              '425998\t154587\t52991\t20230929\ttv\t\t\t\t葬送的芙莉莲\t葬送のフリーレン\tFrieren\t',
        ),
      );
      await tester.runAsync(() => controller.bootstrap(fetchRemote: false));
      return controller;
    }

    testWidgets(
      'cold start detects copied link, pushes target route, and back returns home',
      (tester) async {
        final controller = await makeController(tester);
        addTearDown(controller.dispose);

        await tester.pumpWidget(
          ShioriApp(
            controller: controller,
            initialize: false,
            promptModeOnFirstLaunch: false,
            clipboardCheckDelay: Duration.zero,
            clipboardHasStrings: () async => true,
            clipboardReadText: () async =>
                '快看这个主页 https://bgm.tv/user/sai/timeline！',
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        await tester.pump(const Duration(milliseconds: 400));

        expect(find.byType(BgmUserPage), findsOneWidget);
        final page = tester.widget<BgmUserPage>(find.byType(BgmUserPage));
        expect(page.username, 'sai');
        expect(page.initialSection, 'timeline');

        // Going back returns to the underlying Home route cleanly.
        final nav = tester.state<NavigatorState>(find.byType(Navigator));
        await nav.maybePop();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        expect(find.byType(BgmUserPage), findsNothing);
        await tester.pump(const Duration(seconds: 3));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'background resume pushes copied link over current page and back restores original page',
      (tester) async {
        final controller = await makeController(tester);
        addTearDown(controller.dispose);

        String? clip;
        await tester.pumpWidget(
          ShioriApp(
            controller: controller,
            initialize: false,
            promptModeOnFirstLaunch: false,
            clipboardCheckDelay: Duration.zero,
            clipboardHasStrings: () async => clip != null,
            clipboardReadText: () async => clip,
          ),
        );
        await tester.pump();

        // Simulate user navigating to an existing in-app page before leaving.
        final nav = tester.state<NavigatorState>(find.byType(Navigator));
        nav.push(
          MaterialPageRoute<void>(
            settings: const RouteSettings(name: 'user-original-page'),
            builder: (_) => const Scaffold(body: Text('Original Working Page')),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.text('Original Working Page'), findsOneWidget);

        // User switches to chat, copies a Rakuen group topic link, and returns.
        final lifecycle = tester.binding.handleAppLifecycleStateChanged;
        lifecycle(AppLifecycleState.inactive);
        lifecycle(AppLifecycleState.hidden);
        lifecycle(AppLifecycleState.paused);
        clip = '看看这贴 https://bgm.tv/rakuen/topic/group/412345#post_3100123';
        lifecycle(AppLifecycleState.hidden);
        lifecycle(AppLifecycleState.inactive);
        lifecycle(AppLifecycleState.resumed);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        await tester.pump(const Duration(milliseconds: 400));

        expect(find.byType(BgmGroupTopicPage), findsOneWidget);
        final topic = tester.widget<BgmGroupTopicPage>(
          find.byType(BgmGroupTopicPage),
        );
        expect((topic.id, topic.highlightPostId), (412345, 3100123));

        // Swiping/pressing back returns directly to the original page intact!
        await nav.maybePop();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        expect(find.byType(BgmGroupTopicPage), findsNothing);
        expect(find.text('Original Working Page'), findsOneWidget);
        await tester.pump(const Duration(seconds: 3));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'multiple links in clipboard open picker sheet and jump on selection',
      (tester) async {
        final controller = await makeController(tester);
        addTearDown(controller.dispose);

        await tester.pumpWidget(
          ShioriApp(
            controller: controller,
            initialize: false,
            promptModeOnFirstLaunch: false,
            clipboardCheckDelay: Duration.zero,
            clipboardHasStrings: () async => true,
            clipboardReadText: () async => '''
推荐两个：
https://bgm.tv/user/sai/groups
https://bgm.tv/group/topic/9988
''',
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        await tester.pump(const Duration(milliseconds: 400));

        expect(find.text('2 links in clipboard'), findsOneWidget);
        await tester.tap(find.textContaining('bgm.tv/group/topic/9988'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        expect(find.byType(BgmGroupTopicPage), findsOneWidget);
        await tester.pump(const Duration(seconds: 3));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('disabled setting suppresses clipboard auto-jump', (
      tester,
    ) async {
      final controller = await makeController(tester);
      await tester.runAsync(() => controller.setClipboardLinkDetect(false));
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        ShioriApp(
          controller: controller,
          initialize: false,
          promptModeOnFirstLaunch: false,
          clipboardCheckDelay: Duration.zero,
          clipboardHasStrings: () async => true,
          clipboardReadText: () async => 'https://bgm.tv/user/sai',
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 3));

      expect(find.byType(BgmUserPage), findsNothing);
    });
  });

  group('ShioriShare clipboard quick-jump hint', () {
    testWidgets(
      'shows quiet tip only on Bangumi/AniList share sheets and ignores self-copy',
      (tester) async {
        Future<void> openSheet(String url) async {
          await tester.pumpWidget(
            MaterialApp(
              key: ValueKey(url),
              theme: buildNouveauTheme(
                BotanicalPalette.celadon,
                Brightness.light,
              ),
              home: Scaffold(
                body: Builder(
                  builder: (context) => ElevatedButton(
                    onPressed: () => ShioriShare.showShareSheet(
                      context,
                      title: 'Frieren',
                      primaryUrl: url,
                    ),
                    child: const Text('OpenShare'),
                  ),
                ),
              ),
            ),
          );
          await tester.tap(find.text('OpenShare'));
          await tester.pumpAndSettle();
        }

        // Bangumi link -> shows understated tip.
        await openSheet('https://bgm.tv/subject/425998');
        expect(
          find.text(
            'Copy a Bangumi or AniList link and open Shiori to jump right in',
          ),
          findsOneWidget,
        );

        // Unrelated external URL -> no tip.
        await openSheet('https://example.com/page');
        expect(
          find.text(
            'Copy a Bangumi or AniList link and open Shiori to jump right in',
          ),
          findsNothing,
        );
      },
    );
  });

  testWidgets('BgmPostPage highlights #post_ target and expands sub-replies', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final controller = AppController();
    await tester.runAsync(() => controller.bootstrap(fetchRemote: false));
    addTearDown(controller.dispose);

    const author = BangumiUser(id: 1, username: 'alice', nickname: 'Alice');
    const replies = [
      BangumiPost(
        id: 101,
        user: author,
        siteUrl: 'https://bgm.tv/group/topic/1#post_101',
        content: 'First floor',
        children: [
          BangumiPost(
            id: 201,
            user: author,
            siteUrl: 'https://bgm.tv/group/topic/1#post_201',
            content: 'Sub 1',
          ),
          BangumiPost(
            id: 202,
            user: author,
            siteUrl: 'https://bgm.tv/group/topic/1#post_202',
            content: 'Sub 2',
          ),
          BangumiPost(
            id: 203,
            user: author,
            siteUrl: 'https://bgm.tv/group/topic/1#post_203',
            content: 'Linked deep sub-reply',
          ),
        ],
      ),
    ];

    await tester.pumpWidget(
      MaterialApp(
        theme: buildNouveauTheme(BotanicalPalette.celadon, Brightness.light),
        home: Scaffold(
          body: CustomScrollView(
            slivers: [
              BgmPostList(
                controller: controller,
                items: replies,
                floors: const [1],
                highlightPostId: 203,
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    // Sub-reply #3 is normally collapsed behind the 2-reply cap, but
    // highlightPostId auto-expands it into view immediately.
    expect(find.text('Linked deep sub-reply'), findsOneWidget);
  });

  group('Blind review security, probing & edge-case regressions', () {
    test('extracts links separated by Chinese punctuation', () {
      final list = ClipboardLinkDetector.extractLinks(
        '推荐：https://bgm.tv/subject/425998、https://bgm.tv/subject/395378！快看『https://anilist.co/anime/154587』？',
      );
      expect(list, hasLength(3));
      expect(list[0].canonicalRoute, 'https://bgm.tv/subject/425998');
      expect(list[1].canonicalRoute, 'https://bgm.tv/subject/395378');
      expect(list[2].canonicalRoute, 'https://anilist.co/anime/154587');
    });

    test('blocks JSON tokens, delimiterless credentials, and OAuth URLs', () {
      expect(
        ClipboardLinkDetector.extractLinks(
          'foo"access_token=SECRET https://bgm.tv/subject/425998',
        ),
        isEmpty,
      );
      expect(
        ClipboardLinkDetector.extractLinks(
          '{"access_token": "abc"} https://anilist.co/anime/154587',
        ),
        isEmpty,
      );
      expect(
        ClipboardLinkDetector.extractLinks(
          'https://bgm.tv/subject/1?access_token%253Dsecret',
        ),
        isEmpty,
      );
      expect(
        ClipboardLinkDetector.extractLinks(
          'login link https://anilist.co/api/v2/oauth/authorize?client_id=1 and https://bgm.tv/subject/425998',
        ),
        isEmpty,
      );
    });

    test(
      'native probe skips readText on unchanged tokens and null probes',
      () async {
        var now = DateTime(2026, 12, 28, 13, 0, 0);
        var reads = 0;
        String? probeToken = 'a:1001';
        String? clip = 'https://bgm.tv/subject/425998';
        final detector = ClipboardLinkDetector(
          probeClip: (_) async => probeToken,
          readText: () async {
            reads++;
            return clip;
          },
          now: () => now,
        );

        final first = await detector.checkClipboard();
        expect(first, hasLength(1));
        expect(reads, 1);

        // Repeat resume with same native timestamp token -> zero readText calls!
        now = now.add(const Duration(seconds: 5));
        expect(await detector.checkClipboard(), isEmpty);
        expect(reads, 1);

        // Sensitive / non-URL clip returns null token -> zero readText calls!
        probeToken = null;
        now = now.add(const Duration(seconds: 5));
        expect(await detector.checkClipboard(), isEmpty);
        expect(reads, 1);

        // New token -> reads once.
        probeToken = 'a:2002';
        clip = 'https://bgm.tv/subject/395378';
        now = now.add(const Duration(seconds: 5));
        final second = await detector.checkClipboard();
        expect(second.single.bangumi!.id, 395378);
        expect(reads, 2);
      },
    );

    test(
      'CRLF self-copy normalization and canonical handled-link suppression',
      () async {
        var now = DateTime(2026, 12, 28, 14, 0, 0);
        ClipboardLinkDetector.ignoreText(
          'Frieren\nhttps://bgm.tv/subject/425998',
        );
        final detector = ClipboardLinkDetector(
          hasStrings: () async => true,
          readText: () async => 'Frieren\r\nhttps://bgm.tv/subject/425998',
          now: () => now,
        );
        expect(await detector.checkClipboard(), isEmpty);

        // Opening shiori:// deep link suppresses identical https:// clipboard URL.
        final detector2 = ClipboardLinkDetector(
          hasStrings: () async => true,
          readText: () async => 'https://bgm.tv/subject/425998',
          now: () => now,
        );
        detector2.markHandled('shiori://bangumi/subject/425998');
        now = now.add(const Duration(seconds: 2));
        expect(await detector2.checkClipboard(), isEmpty);
      },
    );

    test('Bangumi & AniList link edge cases and canonicalization', () {
      final subjChars = BangumiLink.parse(
        'https://bgm.tv/subject/425998/characters',
      );
      expect(subjChars?.path, '/subject/425998/characters');

      final upperGroup = BangumiLink.parse('https://bgm.tv/group/ALL');
      expect(upperGroup?.key, 'all');

      final crtPost = BangumiLink.parse(
        'https://bgm.tv/rakuen/topic/crt/12345#POST_987',
      );
      expect(
        (crtPost?.page, crtPost?.id, crtPost?.postId),
        ('character', 12345, 987),
      );
      expect(crtPost?.siteUrl, 'https://bgm.tv/character/12345#post_987');

      final userMono = BangumiLink.parse(
        'https://bgm.tv/user/sai/mono/character',
      );
      expect((userMono?.page, userMono?.section), ('user', 'mono'));

      final searchPlus = BangumiLink.parse(
        'https://bgm.tv/subject_search/steins+gate',
      );
      expect(searchPlus?.key, 'steins gate');

      final threadSlug = AniListLink.parse(
        'https://anilist.co/forum/thread/88020/my-comment-guide/comment/3106987',
      );
      expect(
        (threadSlug?.page, threadSlug?.id, threadSlug?.commentId),
        ('thread', 88020, 3106987),
      );

      final upperFrag = AniListLink.parse(
        'https://anilist.co/forum/thread/88020#COMMENT-555',
      );
      expect(upperFrag?.commentId, 555);

      // Stats sub-tabs stay distinct; tracking query params are stripped.
      final statsA = ClipboardLinkDetector.extractLinks(
        'https://anilist.co/user/Josh/stats/anime/genres',
      ).single;
      final statsB = ClipboardLinkDetector.extractLinks(
        'https://anilist.co/user/Josh/stats/manga/overview',
      ).single;
      expect(statsA.canonicalRoute, isNot(statsB.canonicalRoute));

      final searchTracked = ClipboardLinkDetector.extractLinks(
        'https://anilist.co/search/anime?search=frieren&utm_source=share&utm_medium=chat',
      ).single;
      expect(
        searchTracked.canonicalRoute,
        'https://anilist.co/search/anime?search=frieren',
      );
    });

    test(
      'TitleIndex.peek is synchronous and never triggers async load',
      () async {
        var loaded = false;
        final index = TitleIndex(
          load: () async {
            loaded = true;
            return '425998\t154587\t52991\t20230929\ttv\t\t\t\t葬送的芙莉莲\t葬送のフリーレン\tFrieren\t';
          },
        );
        final link = ClipboardLinkDetector.extractLinks(
          'https://bgm.tv/subject/425998',
        ).single;
        expect(link.peekOfflineTitle(index, preferChinese: true), isNull);
        expect(loaded, isFalse);

        await index.prepare();
        expect(loaded, isTrue);
        expect(link.peekOfflineTitle(index, preferChinese: true), '葬送的芙莉莲');
      },
    );

    testWidgets('character #post_ routes to BgmComments with highlightPostId', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      final controller = AppController(
        bangumi: BangumiSession(client: _OfflineBangumiClient()),
      );
      await tester.runAsync(() => controller.bootstrap(fetchRemote: false));
      addTearDown(controller.dispose);

      final link = BangumiLink.parse(
        'https://bgm.tv/rakuen/topic/crt/12345#post_987',
      )!;
      final page = bangumiPage(controller, link);
      expect(page, isA<BgmComments>());
      expect((page as BgmComments).highlightPostId, 987);
    });

    testWidgets(
      'playback suppression blocks clipboard auto-jump until released',
      (tester) async {
        SharedPreferences.setMockInitialValues({
          'shiori_viewing_mode_v1': ['mainland', 'bangumi'],
        });
        final controller = AppController(
          bangumi: BangumiSession(client: _OfflineBangumiClient()),
        );
        await tester.runAsync(() => controller.bootstrap(fetchRemote: false));
        addTearDown(controller.dispose);

        controller.pushClipboardSuppress();
        await tester.pumpWidget(
          ShioriApp(
            controller: controller,
            initialize: false,
            promptModeOnFirstLaunch: false,
            clipboardCheckDelay: Duration.zero,
            clipboardHasStrings: () async => true,
            clipboardReadText: () async => 'https://bgm.tv/user/sai',
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        expect(find.byType(BgmUserPage), findsNothing);

        // Releasing suppression and resuming resumes normal detection.
        controller.popClipboardSuppress();
        final lifecycle = tester.binding.handleAppLifecycleStateChanged;
        lifecycle(AppLifecycleState.inactive);
        lifecycle(AppLifecycleState.hidden);
        lifecycle(AppLifecycleState.paused);
        lifecycle(AppLifecycleState.hidden);
        lifecycle(AppLifecycleState.inactive);
        lifecycle(AppLifecycleState.resumed);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.byType(BgmUserPage), findsOneWidget);
        await tester.pump(const Duration(seconds: 3));
      },
    );

    testWidgets(
      'showClipboardLinksSheet ignores rapid double-tap and pops only once',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final controller = AppController();
        await tester.runAsync(() => controller.bootstrap(fetchRemote: false));
        addTearDown(controller.dispose);

        final links = ClipboardLinkDetector.extractLinks(
          'https://bgm.tv/subject/425998 https://bgm.tv/subject/395378',
        );
        var selectedCount = 0;

        await tester.pumpWidget(
          MaterialApp(
            theme: buildNouveauTheme(
              BotanicalPalette.celadon,
              Brightness.light,
            ),
            home: Scaffold(
              body: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () => showClipboardLinksSheet(
                    context,
                    controller: controller,
                    links: links,
                    onSelect: (_) => selectedCount++,
                  ),
                  child: const Text('OpenPicker'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('OpenPicker'));
        await tester.pumpAndSettle();

        final target = find.textContaining('bgm.tv/subject/425998');
        await tester.tap(target);
        await tester.tap(target, warnIfMissed: false);
        await tester.pumpAndSettle();

        expect(selectedCount, 1);
        expect(find.text('OpenPicker'), findsOneWidget);
      },
    );

    testWidgets(
      'tapping Copy link in ShioriShare suppresses clipboard auto-jump',
      (tester) async {
        String? systemClipboard;
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          (call) async {
            if (call.method == 'Clipboard.setData') {
              systemClipboard =
                  (call.arguments as Map<dynamic, dynamic>)['text'] as String?;
            }
            return null;
          },
        );
        addTearDown(() {
          tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            SystemChannels.platform,
            null,
          );
        });

        await tester.pumpWidget(
          MaterialApp(
            theme: buildNouveauTheme(
              BotanicalPalette.celadon,
              Brightness.light,
            ),
            home: Scaffold(
              body: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () => ShioriShare.showShareSheet(
                    context,
                    title: 'Frieren',
                    primaryUrl: 'https://bgm.tv/subject/425998',
                  ),
                  child: const Text('OpenShare'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('OpenShare'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Copy link'));
        await tester.pumpAndSettle();

        expect(systemClipboard, 'https://bgm.tv/subject/425998');
        final detector = ClipboardLinkDetector(
          hasStrings: () async => systemClipboard != null,
          readText: () async => systemClipboard,
        );
        expect(await detector.checkClipboard(), isEmpty);
      },
    );

    test('extracts URLs glued directly to CJK text and mobile mirror hosts', () {
      final glued = ClipboardLinkDetector.extractLinks(
        '快看https://bgm.tv/subject/458742这部番超好看，还有https://anilist.co/anime/154587强烈推荐',
      );
      expect(glued, hasLength(2));
      expect(glued[0].canonicalRoute, 'https://bgm.tv/subject/458742');
      expect(glued[1].canonicalRoute, 'https://anilist.co/anime/154587');

      final mirrors = ClipboardLinkDetector.extractLinks(
        'https://m.bangumi.tv/subject/425998 https://next.chii.in/subject/395378',
      );
      expect(mirrors, hasLength(2));
      expect(mirrors[0].canonicalRoute, 'https://bgm.tv/subject/425998');
      expect(mirrors[1].canonicalRoute, 'https://bgm.tv/subject/395378');
    });

    test(
      'pending_focus does not burn cooldown and persisted fingerprint prevents re-trigger across restarts',
      () async {
        var now = DateTime(2026, 12, 28, 15, 0, 0);
        String? storedDigest;
        String? storedToken;
        var probeToken = ClipboardLinkDetector.pendingFocusToken;
        var clip = 'https://bgm.tv/subject/458742';
        var readCount = 0;

        ClipboardLinkDetector makeDetector() => ClipboardLinkDetector(
          probeClip: (_) async => probeToken,
          readText: () async {
            readCount++;
            return clip;
          },
          loadPersistedDigest: () => storedDigest,
          loadPersistedToken: () => storedToken,
          savePersistedFingerprint: (digest, token) {
            if (digest != null) storedDigest = digest;
            if (token != null) storedToken = token;
          },
          now: () => now,
        );

        final firstSession = makeDetector();
        // During Recents animation, Activity lacks window focus -> skipped without burning cooldown.
        expect(await firstSession.checkClipboard(), isEmpty);
        expect(readCount, 0);

        // 150ms later (still within 800ms cooldown), focus settles -> succeeds immediately!
        now = now.add(const Duration(milliseconds: 150));
        probeToken = 'a:9001';
        final jumped = await firstSession.checkClipboard();
        expect(jumped, hasLength(1));
        expect(jumped.single.bangumi!.id, 458742);
        expect(readCount, 1);
        expect(storedDigest, isNotNull);
        expect(storedToken, 'a:9001');

        // Simulated cold restart (brand-new detector instance) with same link still in clipboard:
        // 1) Matching persisted token -> skips readText completely.
        final restartedSameToken = makeDetector();
        now = now.add(const Duration(hours: 2));
        expect(await restartedSameToken.checkClipboard(), isEmpty);
        expect(readCount, 1);

        // 2) Even after reboot where OS timestamp resets, persisted SHA-256 digest blocks repeat jump!
        probeToken = 'a:100';
        final restartedAfterReboot = makeDetector();
        now = now.add(const Duration(hours: 1));
        expect(await restartedAfterReboot.checkClipboard(), isEmpty);
        expect(readCount, 2);

        // 3) User copies unrelated text, then intentionally copies the link again later -> jumps once!
        probeToken = 'a:200';
        clip = '明天一起看动画';
        now = now.add(const Duration(seconds: 5));
        expect(await restartedAfterReboot.checkClipboard(), isEmpty);

        probeToken = 'a:300';
        clip = 'https://bgm.tv/subject/458742';
        now = now.add(const Duration(seconds: 5));
        final reCopied = await restartedAfterReboot.checkClipboard();
        expect(reCopied, hasLength(1));
        expect(reCopied.single.bangumi!.id, 458742);
      },
    );

    testWidgets(
      'Android Recents switch triggers jump once native windowFocused arrives and never repeats after restart',
      (tester) async {
        SharedPreferences.setMockInitialValues({
          'shiori_viewing_mode_v1': ['mainland', 'bangumi'],
        });
        var hasFocus = false;
        const clip = 'https://bgm.tv/user/sai/timeline';
        var readCount = 0;

        final controller1 = AppController(
          bangumi: BangumiSession(client: _OfflineBangumiClient()),
        );
        await tester.runAsync(() => controller1.bootstrap(fetchRemote: false));
        addTearDown(controller1.dispose);

        await tester.pumpWidget(
          ShioriApp(
            key: const ValueKey('session-1'),
            controller: controller1,
            initialize: false,
            promptModeOnFirstLaunch: false,
            clipboardCheckDelay: Duration.zero,
            clipboardProbe: (_) async =>
                hasFocus ? 'a:7777' : ClipboardLinkDetector.pendingFocusToken,
            clipboardReadText: () async {
              readCount++;
              return clip;
            },
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        // Before window focus settles, nothing jumped and readText wasn't touched.
        expect(find.byType(BgmUserPage), findsNothing);
        expect(readCount, 0);

        // Native Activity.onWindowFocusChanged(true) invokes windowFocused on the channel!
        hasFocus = true;
        final codec = const StandardMethodCodec();
        await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
          'io.shiori.nouveau.shiori/clipboard',
          codec.encodeMethodCall(const MethodCall('windowFocused')),
          (_) {},
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        await tester.pump(const Duration(milliseconds: 400));

        expect(find.byType(BgmUserPage), findsOneWidget);
        expect(readCount, 1);
        await tester.pump(const Duration(seconds: 3));

        // Simulate killing and reopening Shiori with the same link still in clipboard -> no repeat jump!
        final controller2 = AppController(
          bangumi: BangumiSession(client: _OfflineBangumiClient()),
        );
        await tester.runAsync(() => controller2.bootstrap(fetchRemote: false));
        addTearDown(controller2.dispose);

        await tester.pumpWidget(
          ShioriApp(
            key: const ValueKey('session-2'),
            controller: controller2,
            initialize: false,
            promptModeOnFirstLaunch: false,
            clipboardCheckDelay: Duration.zero,
            clipboardProbe: (_) async => 'a:7777',
            clipboardReadText: () async {
              readCount++;
              return clip;
            },
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(seconds: 3));

        expect(find.byType(BgmUserPage), findsNothing);
        expect(readCount, 1);
      },
    );
  });
}
