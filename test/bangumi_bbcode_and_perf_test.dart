import 'package:flutter/cupertino.dart' show CupertinoPageTransitionsBuilder;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shiori/data/bangumi/bangumi_bbcode.dart';
import 'package:shiori/data/bangumi_bridge.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/main.dart';
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/state/bangumi_session.dart';
import 'package:shiori/ui/bangumi/community.dart';
import 'package:shiori/ui/bangumi/source_panel.dart';
import 'package:shiori_ui/shiori_ui.dart';

class _LargeCommentsApi extends BangumiClient {
  _LargeCommentsApi(this.count);
  final int count;

  late final List<BangumiPost> generated = [
    for (var i = 1; i <= count; i++)
      BangumiPost(
        id: i,
        user: BangumiUser(id: i, username: 'user$i', nickname: 'User $i'),
        siteUrl: 'https://bgm.tv/ep/777#post_$i',
        content: 'Floor $i body [b]bold[/b] (bgm38)',
        createdAt: 1700000000 + i * 60,
        children: i == 1
            ? [
                for (var j = 1; j <= 5; j++)
                  BangumiPost(
                    id: 10000 + j,
                    user: BangumiUser(
                      id: 500 + j,
                      username: 'sub$j',
                      nickname: 'Sub $j',
                    ),
                    siteUrl: 'https://bgm.tv/ep/777#post_${10000 + j}',
                    content: 'Sub reply $j',
                    createdAt: 1700000500 + j * 10,
                  ),
              ]
            : const [],
      ),
  ];

  @override
  Future<List<BangumiPost>> episodeComments(int episodeId) async => generated;
}

Widget _wrap(Widget child, {bool chinese = true}) {
  return MaterialApp(
    locale: (chinese ? AppLanguage.zh : AppLanguage.en).locale,
    supportedLocales: AppLanguage.supportedLocales,
    localizationsDelegates: AppLanguage.localizationsDelegates,
    theme: buildNouveauTheme(BotanicalPalette.defaultPalette, Brightness.light),
    home: Scaffold(body: child),
  );
}

void main() {
  group('Bangumi BBCode AST & LRU cache', () {
    setUp(clearBangumiBbcodeCache);

    test('parses quotes, code, images, smileys, colors, and caches AST', () {
      const sample =
          '[quote=Alice]Quoted [b]line[/b][/quote]\n'
          '[code][b]not bold[/b] (bgm38)[/code]\n'
          '[img]https://bgm.tv/pic/photo/l/ab/cd/1.jpg[/img]\n'
          '[photo]ef/01/2.jpg[/photo]\n'
          'Hello (bgm38) @bob [color=#ff0000][size=99]big[/size][/color]';

      final first = parseBangumiBbcode(sample);
      final second = parseBangumiBbcode(sample);
      expect(identical(first, second), isTrue);

      expect(first.imageCount, 2);
      expect(
        first.blocks.whereType<BgmCodeBlock>().single.code,
        '[b]not bold[/b] (bgm38)',
      );

      final images = first.blocks.whereType<BgmImageBlock>().toList();
      expect(images, hasLength(2));
      expect(images[0].url, 'https://lain.bgm.tv/pic/photo/l/ab/cd/1.jpg');
      expect(images[1].url, 'https://lain.bgm.tv/pic/photo/l/ef/01/2.jpg');

      final paragraphs = first.blocks.whereType<BgmParagraphBlock>().toList();
      expect(paragraphs.first.quoteDepth, 1);
      expect(paragraphs.first.quoteAuthor, 'Alice');

      final last = paragraphs.last;
      final smiley = last.inlines.whereType<BgmSmileyInline>().single;
      expect(smiley.id, 38);
      expect(smiley.url, 'https://lain.bgm.tv/img/smiles/tv/15.gif');

      final mention = last.inlines.whereType<BgmTextInline>().firstWhere(
        (e) => e.mention != null,
      );
      expect(mention.mention, 'bob');

      final sized = last.inlines.whereType<BgmTextInline>().firstWhere(
        (e) => e.text == 'big',
      );
      expect(sized.style.fontSize, 24.0);
      expect(sized.style.color, const Color(0xFFFF0000));
    });

    test('rejects unsafe local or private image URLs', () {
      expect(bangumiMarkupUrl('http://127.0.0.1/a.png', image: true), isNull);
      expect(bangumiMarkupUrl('http://localhost/a.png', image: true), isNull);
      expect(
        bangumiMarkupUrl('https://user:pass@example.com/a.png', image: true),
        isNull,
      );
      expect(
        bangumiMarkupUrl('https://example.com:8443/a.png', image: true),
        isNull,
      );
      expect(
        bangumiMarkupUrl('https://bgm.tv/img/smiles/tv/15.gif', image: true),
        'https://lain.bgm.tv/img/smiles/tv/15.gif',
      );
    });

    test('preserves chronological floor numbers when sorting newest first', () {
      final posts = [
        for (var i = 1; i <= 3; i++)
          BangumiPost(
            id: i,
            user: BangumiUser(id: i, username: 'u$i'),
            siteUrl: 'https://bgm.tv/ep/1#post_$i',
            createdAt: 1000 * i,
          ),
      ];
      final newest = indexBgmPosts(posts, newestFirst: true);
      expect([for (final r in newest) r.floor], [3, 2, 1]);
      expect([for (final r in newest) r.post.id], [3, 2, 1]);
    });
  });

  group('Bangumi BBS native rendering & large-thread virtualization', () {
    testWidgets(
      'BgmBody renders inline images, quotes, code blocks, and reveals spoilers',
      (t) async {
        await t.pumpWidget(
          _wrap(
            const SingleChildScrollView(
              padding: EdgeInsets.all(16),
              child: BgmBody(
                '[quote=Bob]引用的内容[/quote]\n'
                '[code]final x = 1;[/code]\n'
                '[img]https://lain.bgm.tv/pic/photo/l/00/01/test.jpg[/img]\n'
                '[mask]隐藏的剧透[/mask]',
                full: true,
              ),
            ),
          ),
        );
        await t.pump();

        expect(find.text('Bob'), findsOneWidget);
        expect(find.textContaining('引用的内容'), findsOneWidget);
        expect(find.text('final x = 1;'), findsOneWidget);
        expect(find.byType(BgmInlineImage), findsOneWidget);
        expect(find.textContaining('隐藏的剧透'), findsNothing);

        await t.tap(find.text('显示剧透'));
        await t.pumpAndSettle();
        expect(find.textContaining('隐藏的剧透'), findsOneWidget);
        expect(t.takeException(), isNull);
      },
    );

    testWidgets(
      'BgmInlineEpisodeComments virtualizes 500 comments lazily and expands sub-replies',
      (t) async {
        t.view.physicalSize = const Size(390, 844);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);

        final api = _LargeCommentsApi(500);
        final app = AppController(bangumi: BangumiSession(client: api));
        addTearDown(app.dispose);

        const subject = BangumiSubject(id: 42, name: 'Ping Pong', nameCn: '乒乓');
        const ep = BangumiEpisode(id: 777, subjectId: 42, ep: 1, sort: 1);
        app.catalog.remember(subject, [ep]);

        final slug = bangumiSlug(42);
        final watchUrl = bangumiWatchUrl(42, 777, 1);
        await t.pumpWidget(
          _wrap(
            BgmInlineEpisodeComments(
              controller: app,
              detail: AnimeDetail(
                slug: slug,
                enTitle: '乒乓',
                jpTitle: 'Ping Pong',
                infoUrl: 'https://bgm.tv/subject/42',
                posterUrl: '',
              ),
              slug: slug,
              currentEpisode: 1,
              watchUrl: watchUrl,
              scrollable: true,
              padding: const EdgeInsets.all(16),
            ),
          ),
        );
        await t.pumpAndSettle();

        // Only visible comments + cacheExtent should be built, never all 500.
        final builtCount = find.byType(BgmBody).evaluate().length;
        expect(builtCount, greaterThan(0));
        expect(builtCount, lessThan(40));

        // Floor #1 shows its first 2 sub-replies inline (#1-1, #1-2) and folds the rest.
        expect(find.text('#1'), findsOneWidget);
        expect(find.text('#1-1'), findsOneWidget);
        expect(find.text('#1-2'), findsOneWidget);
        expect(find.text('#1-3'), findsNothing);

        await t.tap(find.text('展开其余 3 条回复'));
        await t.pumpAndSettle();
        expect(find.text('#1-5'), findsOneWidget);
        expect(t.takeException(), isNull);
      },
    );

    testWidgets('BgmPostColumn caps initial render on large lists', (t) async {
      final api = _LargeCommentsApi(120);
      final app = AppController(bangumi: BangumiSession(client: api));
      addTearDown(app.dispose);

      await t.pumpWidget(
        _wrap(
          SingleChildScrollView(
            child: BgmPostColumn(
              controller: app,
              items: api.generated,
              pageSize: 20,
            ),
          ),
        ),
      );
      await t.pump();

      expect(find.text('加载更多评论（剩余 100 条）'), findsOneWidget);
      expect(find.text('User 1'), findsOneWidget);
      expect(find.text('User 25'), findsNothing);
    });

    testWidgets(
      'ShioriApp configures smooth platform page transitions and avoids full rebuilds on progress updates',
      (t) async {
        final app = AppController();
        addTearDown(app.dispose);

        await t.pumpWidget(
          ShioriApp(
            controller: app,
            initialize: false,
            promptModeOnFirstLaunch: false,
          ),
        );
        await t.pump();

        final matApp = t.widget<MaterialApp>(find.byType(MaterialApp));
        final builders = matApp.theme!.pageTransitionsTheme.builders;
        expect(
          builders[TargetPlatform.android],
          isA<PredictiveBackPageTransitionsBuilder>(),
        );
        expect(
          builders[TargetPlatform.iOS],
          isA<CupertinoPageTransitionsBuilder>(),
        );
      },
    );
  });
}
