import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/data/anilist/anilist_markup.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/anilist/community.dart';
import 'package:shiori/ui/anilist/images.dart';
import 'package:shiori/ui/anilist/rich_text.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'support/anilist_fixture.dart';

const _first = 'https://images.example.org/picture.jpg';
const _second = 'https://images.example.org/other.webp';
const _secret = 'https://images.example.org/hidden.png';

// This mirrors the markup of activity 1235238605. The old endpoint treated
// the centering markers as a code block and escaped the entire post.
const _legacy =
    '''
<pre><code class="language-credit &lt;a href=&#039;/user/Rin&#039;&gt;@Rin&lt;/a&gt;">
---
&lt;br&gt;
#&lt;a&gt;__Studio diary__&lt;/a&gt;

A &amp; B
&lt;span class='markdown_spoiler'&gt;&lt;span&gt;surprise&lt;/span&gt;&lt;/span&gt;&lt;img width='320' src='$_first'&gt;
[Source](https://example.org/artist)
---
end</code></pre>''';
const _v2 =
    '''
<center>credit <a href="/user/Rin">@Rin</a>
<hr><p><br></p>
<h1><a target="_blank" rel="noopener noreferrer"><strong>Studio diary</strong></a></h1>
<p>A &amp; B</p>
<div class="markdown-spoiler" data-label="Spoiler"><div><p>surprise</p><img src="$_secret"></div></div>
<img width="320" src="$_first">
<p><a href="https://example.org/artist" target="_blank">Source</a></p>
<hr><p>end<br></p></center>''';

Future<AppController> _boot(WidgetTester tester, {AniListFixture? api}) async {
  SharedPreferences.setMockInitialValues({'shiori_app_language_v1': 'zh'});
  final controller = AppController(anilist: (api ?? AniListFixture()).client);
  await tester.runAsync(() => controller.bootstrap(fetchRemote: false));
  tester.view.physicalSize = const Size(400, 1200);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  return controller;
}

Widget _app(Widget content) => MaterialApp(
  locale: AppLanguage.zh.locale,
  supportedLocales: AppLanguage.supportedLocales,
  localizationsDelegates: AppLanguage.localizationsDelegates,
  theme: buildNouveauTheme(BotanicalPalette.azure, Brightness.light),
  home: Scaffold(body: content),
);

Future<void> _show(
  WidgetTester tester,
  AppController controller,
  String source, {
  bool preview = false,
  VoidCallback? onTap,
}) async {
  await tester.pumpWidget(
    _app(
      SingleChildScrollView(
        child: GestureDetector(
          onTap: onTap,
          child: AniListRichText(
            controller: controller,
            source: source,
            preview: preview,
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Finder _has(String value) => find.textContaining(value, findRichText: true);
List<AniListInlineImage> _pictures(WidgetTester tester) => tester
    .widgetList<AniListInlineImage>(find.byType(AniListInlineImage))
    .toList();

void main() {
  test(
    'Automatic pictures accept web URLs and reject unsafe schemes and local addresses',
    () {
      for (final url in [
        'file:///secret',
        'javascript:alert(1)',
        'data:text/html,bad',
        'https://user:pw@example.org/a',
        'https://10.0.0.1/a.jpg',
        'http://example.org:8080/path',
        'http://[::1]/a',
        'https://host.local/x',
        'https://host.internal/x',
        'http://localhost/test',
        'https://x.org/\\file',
      ]) {
        expect(aniListMarkupUrl(url, image: true), isNull, reason: url);
      }
      expect(
        aniListMarkupUrl('/character/31'),
        'https://anilist.co/character/31',
      );
      expect(
        aniListMarkupUrl('//cdn.example.org/img.png', image: true),
        'https://cdn.example.org/img.png',
      );
      expect(aniListImageLink('$_first?size=large'), isTrue);
      expect(aniListImageLink('https://example.org/path?fake=a.jpg'), isFalse);
    },
  );

  test('Forum delimiters inside HTML attributes and code stay literal', () {
    const signed = 'https://images.example.org/a.jpg?label=~!name!~';
    final doc = parseAniListMarkup(
      '<img src="$signed" alt="A > B [b]literal[/b]">'
      '[code][img]$_secret[/img] <img src="$_first">[/code]'
      '[spoiler]hidden <b>text</b>[/spoiler]'
      '[quote]A <i>real</i> reply[/quote]',
    );
    final picture = doc.querySelectorAll('img').single;
    expect(picture.attributes['src'], signed);
    expect(picture.attributes['alt'], 'A > B [b]literal[/b]');
    expect(
      doc.querySelector('pre code')!.text,
      contains('[img]$_secret[/img]'),
    );
    expect(doc.querySelectorAll('shiori-spoiler').single.text, 'hidden text');
    expect(doc.querySelector('blockquote')!.text, 'A real reply');
  });

  test('BBCode, AniList embeds and markdown coexist with real code blocks', () {
    final doc = parseAniListMarkup('''
[center][b]title[/b] [i]note[/i][/center]
[quote=Kai]hello [url=/user/Kai]profile[/url][/quote]
[img=50%]$_first[/img] img100($_second) ![portrait]($_secret)
[spoiler=finale]secret[/spoiler]
<pre><code class="language-html">&lt;img src="$_second"&gt; [img]$_secret[/img]</code></pre>
''');
    expect(doc.querySelector('center strong')!.text, 'title');
    expect(doc.querySelector('em')!.text, 'note');
    expect(doc.querySelector('blockquote a')!.attributes['href'], '/user/Kai');
    expect(doc.querySelectorAll('img').map((e) => e.attributes['width']), [
      '50%',
      '100',
      '',
    ]);
    expect(doc.querySelector('img[alt=portrait]')!.attributes['src'], _secret);
    expect(
      doc.querySelector('shiori-spoiler')!.attributes['data-label'],
      'finale',
    );
    expect(doc.querySelector('code')!.text, contains('[img]'));
    expect(doc.querySelector('code img'), isNull);
  });

  for (final (version, source) in [('legacy', _legacy), ('v2', _v2)]) {
    testWidgets(
      '$version feed renders the linked image, title and hidden spoiler inline',
      (tester) async {
        final controller = await _boot(tester);
        var opens = 0;
        await _show(
          tester,
          controller,
          source,
          preview: true,
          onTap: () => opens++,
        );
        for (final value in [
          'Studio diary',
          'A & B',
          'Source',
          '@Rin',
          '查看剧透',
        ]) {
          expect(_has(value), findsOneWidget);
        }
        for (final value in [
          '<img',
          '查看图片',
          'markdown_spoiler',
          'surprise',
          '__Studio diary__',
        ]) {
          expect(_has(value), findsNothing);
        }
        final picture = _pictures(tester).single;
        expect(picture.centered, isTrue);
        expect(picture.width, '320');
        expect(picture.gallery, [_first]);
        expect(tester.getSize(find.byType(Image)).width, 320);
        await tester.tapOnText(find.textRange.ofSubstring('查看剧透'));
        await tester.pumpAndSettle();
        expect(_has('surprise'), findsOneWidget);
        if (version == 'v2') {
          expect(_pictures(tester).first.gallery, [_secret, _first]);
        }
        await tester.tapOnText(find.textRange.ofSubstring('收起剧透'));
        await tester.pumpAndSettle();
        expect(_pictures(tester).single.gallery, [_first]);
        expect(_has('surprise'), findsNothing);
        expect(opens, 0);
      },
    );
  }

  testWidgets(
    'Gallery stays in the app, pages with the keyboard and keeps failed images retryable',
    (tester) async {
      final controller = await _boot(tester);
      var opens = 0;
      await _show(
        tester,
        controller,
        '<img width="50%" src="$_first"><a href="$_second">$_second</a>',
        preview: true,
        onTap: () => opens++,
      );
      expect(_pictures(tester).length, 2);
      expect(tester.getSize(find.byType(Image).first).width, 200);
      expect(find.text('重试'), findsNWidgets(2));
      await tester.tap(find.text('重试').first);
      await tester.pumpAndSettle();
      expect(find.byType(InteractiveViewer), findsNothing);
      await tester.tapAt(
        tester.getTopLeft(find.byType(Image).first) + const Offset(20, 20),
      );
      await tester.pumpAndSettle();
      expect(find.byType(InteractiveViewer), findsOneWidget);
      expect(find.text('1 / 2'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(find.text('2 / 2'), findsOneWidget);
      String? copied;
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') copied = call.arguments['text'];
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      await tester.tap(find.byTooltip('复制图片链接'));
      await tester.pumpAndSettle();
      expect(copied, _second);
      expect(find.byTooltip('已复制图片链接'), findsOneWidget);
      await tester.fling(
        find.byType(InteractiveViewer),
        const Offset(500, 0),
        1200,
      );
      await tester.pumpAndSettle();
      expect(find.text('1 / 2'), findsOneWidget);
      expect(find.byTooltip('复制图片链接'), findsOneWidget);
      await tester.tap(find.byTooltip('关闭'));
      await tester.pumpAndSettle();
      expect(find.byType(InteractiveViewer), findsNothing);
      expect(opens, 0);
    },
  );

  testWidgets(
    'Long previews cap pictures and reset revealed spoilers when recycling a card',
    (tester) async {
      final controller = await _boot(tester);
      const source =
          'first<br>~!old ending!~<img src="$_first"><img src="$_second"><img src="$_secret">';
      await _show(tester, controller, source, preview: true);
      expect(_pictures(tester).length, 2);
      expect(find.text('展开全文'), findsOneWidget);
      await tester.tap(find.text('展开全文'));
      await tester.pumpAndSettle();
      expect(_pictures(tester).length, 3);
      await tester.tapOnText(find.textRange.ofSubstring('查看剧透'));
      await tester.pumpAndSettle();
      expect(_has('old ending'), findsOneWidget);
      await _show(
        tester,
        controller,
        '[spoiler]new ending[/spoiler]<script>bad</script><img src="http://localhost/a">',
        preview: true,
      );
      expect(_has('new ending'), findsNothing);
      expect(_has('bad'), findsNothing);
      expect(_pictures(tester), isEmpty);
      expect(find.text('收起'), findsNothing);
    },
  );

  testWidgets(
    'Discussion uses HTML v2 in both GraphQL requests and renders the actual replies',
    (tester) async {
      final api = AniListFixture();
      final controller = await _boot(tester, api: api);
      api.respond = (query, vars) => query.contains('activityReplies(')
          ? {
              'Page': {
                'replies': [
                  {
                    'id': 3,
                    'text':
                        '<blockquote>response</blockquote><img width="128" src="$_second">',
                  },
                  {'id': 4, 'text': '<b>second message</b>'},
                ],
              },
            }
          : {
              'Activity': {
                '__typename': 'TextActivity',
                'id': 1235238605,
                'text': _v2,
                'replyCount': 2,
              },
            };
      await tester.pumpWidget(
        _app(AniListDiscussionScreen(controller: controller, id: 1235238605)),
      );
      await tester.pumpAndSettle();
      expect(api.calls, hasLength(2));
      for (final request in api.calls) {
        expect(
          request.data['query'],
          contains('text(asHtml:true,htmlVersion:2)'),
        );
        expect(request.data['variables']['id'], 1235238605);
      }
      expect(_has('response'), findsOneWidget);
      expect(_has('second message'), findsOneWidget);
      expect(_pictures(tester).map((p) => p.url), [_first, _second]);
      expect(find.byTooltip('点赞'), findsNWidgets(3));
      expect(tester.takeException(), isNull);
    },
  );
}
