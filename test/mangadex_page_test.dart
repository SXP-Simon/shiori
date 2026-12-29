import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shiori/data/reading/mangadex.dart';
import 'package:shiori/data/reading/reading_title.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/ui/reading/mangadex.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'support/shiori_fonts.dart';

const _work = '00000000-0000-4000-8000-000000000001';
const _variant = '00000000-0000-4000-8000-000000000002';
const _viewer = 'https://mangaplus.shueisha.co.jp/viewer/1234';

Map<String, Object?> _edition(
  String name, {
  String id = _work,
  List<String> languages = const ['en', 'zh-hk'],
  String? series,
  String? english,
  String? raw,
  String original = 'ja',
}) => {
  'id': id,
  'type': 'manga',
  'attributes': {
    'title': {'ja-ro': name},
    'contentRating': 'safe',
    'state': 'published',
    if (raw != null) 'originalLanguage': original,
    'links': {'al': '9', 'bw': ?series, 'engtl': ?english, 'raw': ?raw},
    'availableTranslatedLanguages': languages,
  },
};

Map<String, Object?> _chapter(
  String language, {
  bool external = false,
  String? id,
  String? number,
  String group = 'Team A',
}) => {
  'id': id ?? (external ? _work : _variant),
  'type': 'chapter',
  'attributes': {
    'isUnavailable': false,
    'translatedLanguage': language,
    'volume': '1',
    'chapter': number ?? (external ? '3' : '2'),
    'pages': external ? 0 : 10,
    'readableAt': '2021-01-01T00:00:00Z',
    if (external) 'externalUrl': _viewer,
  },
  'relationships': [
    {'type': 'manga', 'id': _work},
    if (!external)
      {
        'type': 'scanlation_group',
        'attributes': {'name': group},
      },
  ],
};

http.Response _page(Uri uri, List<Object?> data, {int? total}) =>
    http.Response.bytes(
      utf8.encode(
        jsonEncode({
          'result': 'ok',
          'response': 'collection',
          'data': data,
          'offset': int.parse(uri.queryParameters['offset']!),
          'limit': int.parse(uri.queryParameters['limit']!),
          'total': total ?? data.length,
        }),
      ),
      200,
    );

class _Harness {
  final calls = <Uri>[];
  final opened = <String>[];
  Future<bool> Function()? launch;
  Future<http.Response> Function(Uri)? reply;

  Future<void> show(
    WidgetTester tester, {
    AppLanguage language = AppLanguage.en,
    Size size = const Size(320, 720),
    double scale = 1,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    const channel = MethodChannel('plugins.flutter.io/url_launcher');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      opened.add(call.arguments['url'] as String);
      return await launch?.call() ?? true;
    });
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: buildNouveauTheme(BotanicalPalette.celadon, Brightness.light),
        locale: language.locale,
        supportedLocales: AppLanguage.supportedLocales,
        localizationsDelegates: AppLanguage.localizationsDelegates,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: MangaDexSearchPage(
          title: const ReadingTitle(
            name: '书名',
            names: ['书名', 'Another name'],
            aniListId: 9,
          ),
          createClient: () => MangaDexClient(
            now: tester.binding.clock.now,
            client: MockClient((request) async {
              final uri = request.url;
              calls.add(uri);
              if (reply != null) return reply!(uri);
              if (uri.path == '/manga') {
                return _page(uri, [_edition('Edition A')]);
              }
              final code = uri.queryParameters['translatedLanguage[]']!;
              return _page(uri, [
                _chapter(code),
                _chapter(code, external: true),
              ]);
            }),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(loadShioriFonts);

  testWidgets('alias selection, editing and rejected pastes stay local', (
    tester,
  ) async {
    final app = _Harness();
    await app.show(tester, language: AppLanguage.zh, scale: 1.5);
    final field = find.byType(TextField);
    await _tap(tester, find.text('切换书名'));
    await _tap(tester, find.text('Another name'));
    expect(tester.widget<TextField>(field).controller!.text, 'Another name');
    expect(app.calls, isEmpty);
    await tester.enterText(field, 'https://bgm.tv/oauth?code=fixture');
    await _tap(tester, find.byTooltip('搜索'));
    expect(find.textContaining('授权信息'), findsOneWidget);
    await tester.enterText(field, ' 探索 ');
    expect(app.calls, isEmpty);
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(app.calls.single.queryParameters['title'], '探索');
    expect(find.text('AniList 编号相同'), findsOneWidget);
    await tester.enterText(field, '新关键词');
    await tester.pumpAndSettle();
    expect(find.text('Edition A'), findsNothing);
    expect(app.calls, hasLength(1));
    expect(app.opened, isEmpty);
  });

  testWidgets(
    'page keys follow results, the chapter list and a submitted lookup',
    (tester) async {
      final app = _Harness();
      String id(int i) =>
          '00000000-0000-4000-8000-${i.toString().padLeft(12, '0')}';
      app.reply = (uri) async => _page(uri, [
        for (var i = 1; i <= 20; i++)
          if (uri.path == '/manga')
            _edition('Edition $i', id: id(i))
          else
            _chapter(
              'en',
              id: id(i),
              number: uri.queryParameters['chapter'] ?? '$i',
            ),
      ]);
      await app.show(tester, size: const Size(900, 600));

      Future<void> submit(String text) async {
        await tester.enterText(find.byType(TextField), text);
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pumpAndSettle();
      }

      Future<void> page(String title) async {
        final list = Scrollable.of(
          tester.element(find.text(title).first),
        ).position;
        await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
        await tester.pumpAndSettle();
        expect(list.pixels, greaterThan(0));
        await tester.sendKeyEvent(LogicalKeyboardKey.pageUp);
        await tester.pumpAndSettle();
        expect(list.pixels, 0);
      }

      await submit('Edition');
      await page('Edition 1');
      await _tap(tester, find.text('Edition 1'));
      await page('Vol. 1 · Ch. 1');
      await _tap(tester, find.text('Find chapter'));
      await submit('7');
      await page('Vol. 1 · Ch. 7');
      expect(app.calls, hasLength(3));
      expect(app.opened, isEmpty);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'chooses an edition and displays the target before opening a chapter',
    (tester) async {
      final app = _Harness();
      await app.show(tester, language: AppLanguage.zh, scale: 1.35);
      await _tap(tester, find.byTooltip('搜索'));
      expect(app.calls.single.path, '/manga');
      await _tap(tester, find.text('Edition A'));
      expect(app.calls.last.queryParameters['translatedLanguage[]'], 'zh-hk');
      expect(find.text('MangaDex · Team A'), findsOneWidget);
      expect(find.text('MANGA Plus'), findsOneWidget);
      expect(app.opened, isEmpty);
      await _tap(tester, find.text('第 1 卷 · 第 2 话'));
      await _tap(tester, find.text('第 1 卷 · 第 3 话'));
      await _tap(tester, find.byTooltip('在 MangaDex 查看作品'));
      expect(app.opened, [
        'https://mangadex.org/chapter/$_variant',
        _viewer,
        'https://mangadex.org/title/$_work',
      ]);
      await _tap(tester, find.text('简中'));
      expect(app.calls.last.queryParameters['translatedLanguage[]'], 'zh');
      await _tap(tester, find.text('正序'));
      expect(app.calls.last.queryParameters['order[chapter]'], 'desc');
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(find.text('Edition A'), findsOneWidget);
      expect(app.calls.where((url) => url.path == '/manga'), hasLength(1));
    },
  );

  testWidgets(
    'combined Chinese keeps variants across retries and reuses the first page',
    (tester) async {
      final app = _Harness();
      var failed = false;
      final traditional = {..._chapter('zh-hk'), 'id': _work};
      app.reply = (uri) async {
        if (uri.path == '/manga') {
          return _page(uri, [
            _edition('作品', languages: ['zh', 'zh-hk', 'en']),
          ]);
        }
        final codes = uri.queryParametersAll['translatedLanguage[]']!;
        if (codes.length == 1) return _page(uri, [_chapter(codes.single)]);
        if (uri.queryParameters['offset'] == '50') {
          if (!failed) {
            failed = true;
            return http.Response('busy', 503);
          }
          return _page(uri, [
            traditional,
            {..._chapter('zh'), 'id': '00000000-0000-4000-8000-000000000003'},
          ], total: 51);
        }
        return _page(uri, [_chapter('zh'), traditional], total: 51);
      };
      await app.show(
        tester,
        language: AppLanguage.zh,
        size: const Size(390, 790),
      );
      await _tap(tester, find.byTooltip('搜索'));
      await _tap(tester, find.text('作品'));
      expect(app.calls.last.queryParametersAll['translatedLanguage[]'], [
        'zh',
        'zh-hk',
      ]);
      expect(find.text('第 1 卷 · 第 2 话'), findsNWidgets(2));
      expect(find.text('简中 · MangaDex · Team A'), findsOneWidget);
      expect(find.text('繁中 · MangaDex · Team A'), findsOneWidget);
      expect(app.opened, isEmpty);
      await _tap(tester, find.text('加载更多'));
      expect(find.text('第 1 卷 · 第 2 话'), findsNWidgets(2));
      await _tap(tester, find.text('重试'));
      expect(app.calls[2], app.calls[3]);
      expect(app.calls.last.queryParameters['offset'], '50');
      expect(find.text('第 1 卷 · 第 2 话'), findsNWidgets(3));
      expect(find.text('繁中 · MangaDex · Team A'), findsOneWidget);
      await _tap(tester, find.text('繁中 · MangaDex · Team A'));
      expect(app.opened, ['https://mangadex.org/chapter/$_work']);
      await _tap(tester, find.text('简中'));
      expect(app.calls.last.queryParametersAll['translatedLanguage[]'], ['zh']);
      await _tap(tester, find.text('简繁合看'));
      expect(app.calls, hasLength(5));
      expect(find.text('加载更多'), findsOneWidget);
      await _tap(tester, find.text('正序'));
      expect(app.calls.last.queryParameters['order[chapter]'], 'desc');
      await _tap(tester, find.text('倒序'));
      expect(app.calls, hasLength(6));
      expect(find.text('第 1 卷 · 第 2 话'), findsNWidgets(2));
    },
  );

  testWidgets(
    'lookup waits for submission, retries and returns to the loaded directory',
    (tester) async {
      final app = _Harness();
      var failed = false;
      app.reply = (uri) async {
        if (uri.path == '/manga') return _page(uri, [_edition('Series')]);
        if (uri.path != '/chapter') {
          return _page(uri, [
            _chapter('en', external: uri.queryParameters['offset'] == '50'),
          ], total: 51);
        }
        if (!failed) {
          failed = true;
          return http.Response('busy', 503);
        }
        return _page(uri, [
          _chapter('en', number: '80'),
          _chapter('en', number: '80', id: _work, group: 'Team B'),
        ]);
      };
      await app.show(tester, size: const Size(1100, 800));
      await _tap(tester, find.byTooltip('Search'));
      await _tap(tester, find.text('Series'));
      await _tap(tester, find.text('Load more'));
      expect(find.text('MANGA Plus'), findsOneWidget);
      await _tap(tester, find.text('Find chapter'));
      final field = find.byType(TextField);
      await tester.enterText(field, 'https://bgm.tv/subject/1');
      await _tap(tester, find.byTooltip('Search'));
      expect(find.textContaining('8 characters'), findsOneWidget);
      await tester.enterText(field, '80');
      expect(app.calls, hasLength(3));
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      await _tap(tester, find.text('Retry'));
      expect(app.calls[3], app.calls[4]);
      expect(app.calls.last.queryParameters['chapter'], '80');
      expect(app.calls.last.queryParameters['manga'], _work);
      expect(find.text('Vol. 1 · Ch. 80'), findsNWidgets(2));
      expect(find.text('English · MangaDex · Team A'), findsOneWidget);
      expect(app.opened, isEmpty);
      await _tap(tester, find.text('English · MangaDex · Team B'));
      expect(app.opened, ['https://mangadex.org/chapter/$_work']);
      await _tap(tester, find.byType(BackButton));
      expect(find.text('MANGA Plus'), findsOneWidget);
      expect(find.text('Load more'), findsNothing);
      expect(app.calls, hasLength(5));
    },
  );

  testWidgets('last opened identifies one translation in this directory only', (
    tester,
  ) async {
    final app = _Harness();
    app.reply = (uri) async {
      if (uri.path == '/manga') return _page(uri, [_edition('Series')]);
      return _page(uri, [
        _chapter('en'),
        _chapter('en', id: _work, group: 'Team B'),
      ]);
    };
    await app.show(tester);
    await _tap(tester, find.byTooltip('Search'));
    await _tap(tester, find.text('Series'));
    await _tap(tester, find.text('Find chapter'));
    await tester.enterText(find.byType(TextField), '2');
    await _tap(tester, find.byTooltip('Search'));
    final last = find.textContaining('Last opened');
    expect(last, findsNothing);
    final first = Completer<bool>();
    app.launch = () => first.future;
    await _tap(tester, find.textContaining('Team A'));
    expect(last, findsNothing);
    app.launch = null;
    await _tap(tester, find.textContaining('Team B'));
    first.complete(true);
    await tester.pumpAndSettle();
    void expectTeam(String team) {
      expect(last, findsOneWidget);
      expect(tester.widget<Text>(last).data, contains(team));
    }

    expectTeam('Team B');
    app.launch = () async => false;
    await _tap(tester, find.textContaining('Team A'));
    expectTeam('Team B');

    // Returning to the directory keeps pending handoffs in this edition.
    final returning = Completer<bool>();
    app.launch = () => returning.future;
    await _tap(tester, find.textContaining('Team A'));
    await tester.pageBack();
    await tester.pumpAndSettle();
    expectTeam('Team B');
    returning.complete(true);
    await tester.pumpAndSettle();
    expectTeam('Team A');
    expect(app.calls, hasLength(3));
    expect(app.opened, hasLength(4));

    // Closing the edition invalidates even a successful late reply.
    final closing = Completer<bool>();
    app.launch = () => closing.future;
    await _tap(tester, find.textContaining('Team B'));
    await tester.pageBack();
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Series'));
    closing.complete(true);
    await tester.pumpAndSettle();
    expect(last, findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('chapter lookup accepts the label shown in either language', (
    tester,
  ) async {
    final app = _Harness();
    app.reply = (uri) async {
      if (uri.path == '/manga') return _page(uri, [_edition('Series')]);
      return _page(uri, []);
    };
    await app.show(tester);
    await _tap(tester, find.byTooltip('Search'));
    await _tap(tester, find.text('Series'));
    await _tap(tester, find.text('Find chapter'));
    final field = find.byType(TextField);
    for (final label in [
      '第 1 卷',
      '第 1 卷 · 第 2 话',
      'Ch. 1-2',
      '第０１話',
      '第１２３４５６７８９話',
      '７' * 4096,
    ]) {
      await tester.enterText(field, label);
      await _tap(tester, find.byTooltip('Search'));
      expect(app.calls, hasLength(2));
    }
    for (final (label, number) in [
      ('第 0 话', '0'),
      ('第１．２０話', '1.20'),
      ('Ch. 12A', '12a'),
      ('  Ｃｈ． １２３４５６７Ａ  ', '1234567a'),
      ('７６．２', '76.2'),
    ]) {
      final before = app.calls.length;
      await tester.enterText(field, label);
      expect(app.calls, hasLength(before));
      await _tap(tester, find.byTooltip('Search'));
      expect(app.calls, hasLength(before + 1));
      expect(app.calls.last.queryParameters['chapter'], number);
    }
    expect(app.opened, isEmpty);
  });

  testWidgets(
    'editing cancels lookup, then a language change reuses the submitted number',
    (tester) async {
      final app = _Harness();
      final late = Completer<http.Response>();
      app.reply = (uri) async {
        if (uri.path == '/manga') return _page(uri, [_edition('作品')]);
        if (uri.path != '/chapter') return _page(uri, []);
        if (uri.queryParameters['chapter'] == '1') return late.future;
        final codes = uri.queryParametersAll['translatedLanguage[]']!;
        if (codes.contains('en')) return _page(uri, []);
        return _page(uri, [
          _chapter('zh', number: '0'),
          _chapter('zh-hk', number: '0', id: _work),
        ]);
      };
      await app.show(
        tester,
        language: AppLanguage.zh,
        size: const Size(390, 790),
      );
      await _tap(tester, find.byTooltip('搜索'));
      await _tap(tester, find.text('作品'));
      await _tap(tester, find.text('按话查找'));
      await _tap(tester, find.text('英文'));
      expect(app.calls, hasLength(2));
      final field = find.byType(TextField);
      await tester.enterText(field, '1');
      await tester.tap(find.byTooltip('搜索'));
      await tester.pump();
      final previous = app.calls.last;
      expect(previous.queryParameters['chapter'], '1');
      await tester.enterText(field, '0');
      await _tap(tester, find.byTooltip('搜索'));
      expect(find.textContaining('没有找到这一话'), findsOneWidget);
      await _tap(tester, find.text('简繁合看'));
      expect(app.calls.last.queryParameters['chapter'], '0');
      expect(app.calls.last.queryParametersAll['translatedLanguage[]'], [
        'zh',
        'zh-hk',
      ]);
      late.complete(_page(previous, [_chapter('en', number: '1')]));
      await tester.pumpAndSettle();
      expect(find.text('第 1 卷 · 第 0 话'), findsNWidgets(2));
      expect(find.text('第 1 卷 · 第 1 话'), findsNothing);
      await _tap(tester, find.byTooltip('清除'));
      expect(find.text('第 1 卷 · 第 0 话'), findsNothing);
      expect(app.calls, hasLength(5));
    },
  );

  testWidgets('English publisher appears only for an empty English result', (
    tester,
  ) async {
    const link =
        'https://www.viz.com/vizmanga/chapters/frieren-the-journeys-end';
    final app = _Harness();
    app.reply = (uri) async {
      if (uri.path == '/manga') {
        return _page(uri, [
          _edition('Frieren', english: link, series: 'series/260459/list'),
          _edition('Other', id: _variant),
        ]);
      }
      return _page(uri, []);
    };
    await app.show(tester, scale: 1.6);
    final publisher = find.text('VIZ Manga');
    final volumes = find.text('BOOK☆WALKER');
    await _tap(tester, find.byTooltip('Search'));
    expect(publisher, findsNothing);
    await _tap(tester, find.text('Frieren'));
    expect(app.opened, isEmpty);
    expect(volumes, findsOneWidget);
    await _tap(tester, publisher);
    expect(app.opened, [link]);
    expect(app.calls, hasLength(2));
    // At large text sizes the language chips scroll out of the sliver.
    await tester.drag(publisher, const Offset(0, 700));
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Japanese'));
    expect(publisher, findsNothing);
    expect(volumes, findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Other'));
    expect(publisher, findsNothing);
    expect(volumes, findsNothing);
  });

  testWidgets('Chinese originals keep the advertised language and edition', (
    tester,
  ) async {
    const topic = 'https://www.kuaikanmanhua.com/web/topic/1329';
    final app = _Harness();
    app.reply = (uri) async {
      if (uri.path == '/manga') {
        return _page(uri, [
          _edition(
            'Manhua',
            original: 'zh',
            raw: topic,
            english: 'https://tapas.io/series/another-edition/info',
          ),
          _edition('Other', id: _variant),
        ]);
      }
      return _page(uri, []);
    };
    await app.show(tester);
    final publisher = find.text('快看漫画');
    await _tap(tester, find.byTooltip('Search'));
    await _tap(tester, find.text('Manhua'));
    expect(find.text('Tapas'), findsOneWidget);
    expect(publisher, findsNothing);
    await _tap(tester, find.text('Chinese (both)'));
    expect(find.text('Tapas'), findsNothing);
    expect(publisher, findsOneWidget);
    await _tap(tester, find.text('Traditional Chinese'));
    expect(publisher, findsNothing);
    await _tap(tester, find.text('Japanese'));
    expect(publisher, findsNothing);
    await _tap(tester, find.text('Simplified Chinese'));
    expect(app.opened, isEmpty);
    final requests = app.calls.length;
    await _tap(tester, publisher);
    expect(app.opened, ['$topic/']);
    expect(app.calls, hasLength(requests));
    await tester.pageBack();
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Other'));
    await _tap(tester, find.text('Simplified Chinese'));
    expect(publisher, findsNothing);
  });

  testWidgets('empty results offer the publisher of the selected language', (
    tester,
  ) async {
    const link = 'https://comic-walker.com/detail/KC_000393_S';
    final app = _Harness();
    app.reply = (uri) async {
      if (uri.path == '/manga') {
        return _page(uri, [
          _edition(
            'Dungeon',
            raw: '$link?episodeType=first',
            english: 'https://yenpress.com/series/delicious-in-dungeon',
          ),
        ]);
      }
      return _page(uri, []);
    };
    await app.show(tester);
    final japanese = find.text('ComicWalker');
    final english = find.text('Yen Press');
    await _tap(tester, find.byTooltip('Search'));
    await _tap(tester, find.text('Dungeon'));
    expect(english, findsOneWidget);
    expect(japanese, findsNothing);
    await _tap(tester, find.text('Japanese'));
    expect(english, findsNothing);
    expect(app.opened, isEmpty);
    expect(japanese, findsOneWidget);
    await _tap(tester, japanese);
    expect(app.opened, [link]);
    expect(app.calls, hasLength(3));
    await _tap(tester, find.text('Simplified Chinese'));
    expect(japanese, findsNothing);
    expect(english, findsNothing);
  });

  testWidgets(
    'a missing Japanese chapter offers the series after the last page',
    (tester) async {
      const link = 'https://www.manga-up.com/titles/1026';
      final app = _Harness();
      app.reply = (uri) async => switch (uri.path) {
        '/manga' => _page(uri, [
          _edition('Series', languages: ['ja'], raw: '$link/'),
        ]),
        '/chapter' => _page(uri, [], total: 51),
        _ => _page(uri, [_chapter('ja')]),
      };
      await app.show(tester);
      final publisher = find.text('Manga UP!');
      await _tap(tester, find.byTooltip('Search'));
      await _tap(tester, find.text('Series'));
      expect(publisher, findsNothing);
      await _tap(tester, find.text('Find chapter'));
      await tester.enterText(find.byType(TextField), '5');
      await _tap(tester, find.byTooltip('Search'));
      expect(publisher, findsNothing);
      await _tap(tester, find.text('Load more'));
      expect(app.opened, isEmpty);
      expect(publisher, findsOneWidget);
      await _tap(tester, publisher);
      expect(app.opened, [link]);
      expect(app.calls, hasLength(4));
    },
  );

  testWidgets('an exact English chapter can be missing from a nonempty feed', (
    tester,
  ) async {
    const link = 'https://mangaplus.shueisha.co.jp/titles/100056';
    final app = _Harness();
    app.reply = (uri) async => switch (uri.path) {
      '/manga' => _page(uri, [_edition('Spies', english: link)]),
      '/chapter' => _page(uri, [], total: 51),
      _ => _page(uri, [_chapter('en')]),
    };
    await app.show(tester);
    final publisher = find.text('MANGA Plus');
    await _tap(tester, find.byTooltip('Search'));
    await _tap(tester, find.text('Spies'));
    expect(publisher, findsNothing);
    await _tap(tester, find.text('Find chapter'));
    await tester.enterText(find.byType(TextField), '5');
    await _tap(tester, find.byTooltip('Search'));
    expect(publisher, findsNothing);
    await _tap(tester, find.text('Load more'));
    expect(app.opened, isEmpty);
    await _tap(tester, publisher);
    expect(app.opened, [link]);
    expect(app.calls, hasLength(4));
    await _tap(tester, find.text('Japanese'));
    expect(publisher, findsNothing);
  });

  testWidgets('only an empty chapter list offers the chosen Japanese series', (
    tester,
  ) async {
    final app = _Harness();
    app.reply = (uri) async {
      if (uri.path == '/manga') {
        return _page(uri, [
          _edition('Spies', series: 'series/206645'),
          _edition('Color edition', id: _variant),
        ]);
      }
      return _page(uri, [
        if (uri.queryParameters['translatedLanguage[]'] == 'en') _chapter('en'),
      ]);
    };
    await app.show(tester, scale: 1.55);
    final store = find.text('BOOK☆WALKER');
    await _tap(tester, find.byTooltip('Search'));
    expect(store, findsNothing);
    await _tap(tester, find.text('Spies'));
    expect(store, findsNothing);
    await _tap(tester, find.text('Japanese'));
    expect(find.textContaining('No available chapters'), findsOneWidget);
    expect(store, findsOneWidget);
    expect(app.opened, isEmpty);
    await _tap(tester, store);
    expect(app.opened, ['https://bookwalker.jp/series/206645/list/']);
    expect(app.calls, hasLength(3));
    await tester.pageBack();
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Color edition'));
    await _tap(tester, find.text('Japanese'));
    expect(find.textContaining('No available chapters'), findsOneWidget);
    expect(store, findsNothing);
  });

  testWidgets('a missing chapter offers volumes only after a complete search', (
    tester,
  ) async {
    final app = _Harness();
    app.reply = (uri) async {
      if (uri.path == '/manga') {
        return _page(uri, [_edition('芙莉莲', series: 'series/260459/list')]);
      }
      if (uri.path != '/chapter') return _page(uri, [_chapter('zh-hk')]);
      return _page(uri, [], total: 51);
    };
    await app.show(tester, language: AppLanguage.zh);
    await _tap(tester, find.byTooltip('搜索'));
    await _tap(tester, find.text('芙莉莲'));
    await _tap(tester, find.text('按话查找'));
    final store = find.text('BOOK☆WALKER');
    expect(store, findsNothing);
    await tester.enterText(find.byType(TextField), '33');
    await _tap(tester, find.byTooltip('搜索'));
    expect(store, findsNothing);
    await _tap(tester, find.text('加载更多'));
    expect(find.textContaining('没有找到这一话'), findsOneWidget);
    expect(app.opened, isEmpty);
    await _tap(tester, store);
    expect(app.opened, ['https://bookwalker.jp/series/260459/list/']);
    await _tap(tester, find.byTooltip('清除'));
    expect(store, findsNothing);
  });

  testWidgets('a failed next page retains rows and retries the same offset', (
    tester,
  ) async {
    final app = _Harness();
    app.reply = (uri) async => switch (app.calls.length) {
      1 => _page(uri, [_edition('First')], total: 22),
      2 => http.Response('service unavailable', 503),
      _ => _page(uri, [
        _edition('First'),
        _edition('Second', id: _variant),
      ], total: 22),
    };
    await app.show(tester, size: const Size(1250, 800));
    await _tap(tester, find.byTooltip('Search'));
    await _tap(tester, find.text('Load more'));
    expect(find.text('First'), findsOneWidget);
    await _tap(tester, find.text('Retry'));
    expect(find.text('First'), findsOneWidget);
    expect(find.text('Second'), findsOneWidget);
    expect(find.text('Load more'), findsNothing);
    expect(app.calls.map((uri) => uri.queryParameters['offset']), [
      '0',
      '20',
      '20',
    ]);
  });

  testWidgets('a late result cannot overwrite a new language or query', (
    tester,
  ) async {
    final old = Completer<http.Response>();
    final en = Completer<http.Response>();
    final app = _Harness();
    app.reply = (uri) async {
      if (uri.queryParameters['title'] == '书名') return old.future;
      if (uri.path == '/manga') return _page(uri, [_edition('Current')]);
      if (uri.queryParameters['translatedLanguage[]'] == 'en') return en.future;
      return _page(uri, []);
    };
    await app.show(tester);
    await tester.tap(find.byTooltip('Search'));
    await tester.pump();
    final first = app.calls.single;
    await tester.enterText(find.byType(TextField), 'Updated');
    await _tap(tester, find.byTooltip('Search'));
    old.complete(_page(first, [_edition('Stale')]));
    await tester.pumpAndSettle();
    expect(find.text('Stale'), findsNothing);
    await tester.tap(find.text('Current'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    final english = app.calls.last;
    expect(english.queryParameters['translatedLanguage[]'], 'en');
    await tester.tap(find.text('Japanese'));
    await tester.pumpAndSettle();
    en.complete(_page(english, [_chapter('en')]));
    await tester.pumpAndSettle();
    expect(find.textContaining('No available chapters'), findsOneWidget);
    expect(find.textContaining('Team A'), findsNothing);
  });

  testWidgets('a filtered page keeps the next page under user control', (
    tester,
  ) async {
    final app = _Harness();
    app.reply = (uri) async => switch (uri.queryParameters['offset']) {
      '0' => _page(uri, [_edition('Excluded', id: '')], total: 21),
      _ => _page(uri, [_edition('Next')], total: 21),
    };
    await app.show(tester);
    await _tap(tester, find.byTooltip('Search'));
    expect(find.textContaining('on this page'), findsOneWidget);
    expect(app.calls, hasLength(1));
    await _tap(tester, find.text('Load more'));
    expect(find.text('Next'), findsOneWidget);
    expect(find.text('Load more'), findsNothing);
  });

  testWidgets('a rate limit shows the retry time without a dead button', (
    tester,
  ) async {
    final app = _Harness()
      ..reply = (uri) async =>
          http.Response('limited', 429, headers: {'retry-after': '60'});
    await app.show(tester, scale: 1.6);
    await _tap(tester, find.byTooltip('Search'));
    expect(find.textContaining('rate limit'), findsOneWidget);
    expect(find.text('Retry'), findsNothing);
    expect(
      find.textContaining(RegExp(r'\d{1,2}/\d{1,2} \d\d:\d\d:\d\d')),
      findsOneWidget,
    );
    await tester.pump(const Duration(seconds: 58));
    expect(find.text('Retry'), findsNothing);
    await tester.pump(const Duration(seconds: 3));
    expect(find.text('Retry'), findsOneWidget);
    expect(app.calls, hasLength(1));
    app.reply = null;
    await _tap(tester, find.text('Retry'));
    expect(app.calls, hasLength(2));
    expect(find.text('Edition A'), findsOneWidget);
  });

  testWidgets('a limited next page preserves results until a manual retry', (
    tester,
  ) async {
    final app = _Harness();
    app.reply = (uri) async => switch (app.calls.length) {
      1 => _page(uri, [_edition('星图')], total: 21),
      2 => http.Response('', 429, headers: {'retry-after': '30'}),
      _ => _page(uri, [_edition('星图 · 全彩版', id: _variant)], total: 21),
    };
    await app.show(tester, language: AppLanguage.zh);
    await _tap(tester, find.byTooltip('搜索'));
    await _tap(tester, find.text('加载更多'));
    expect(find.text('星图'), findsOneWidget);
    expect(find.text('重试'), findsNothing);
    await tester.pump(const Duration(seconds: 31));
    expect(app.calls, hasLength(2));
    await _tap(tester, find.text('重试'));
    expect(app.calls.map((u) => u.queryParameters['offset']), [
      '0',
      '20',
      '20',
    ]);
    expect(find.text('星图'), findsOneWidget);
    expect(find.text('星图 · 全彩版'), findsOneWidget);
  });

  testWidgets('leaving a limited search cancels the pending UI timer', (
    tester,
  ) async {
    final app = _Harness()..reply = (uri) async => http.Response('', 429);
    await app.show(tester);
    await _tap(tester, find.byTooltip('Search'));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(minutes: 2));
    expect(tester.takeException(), isNull);
    expect(app.calls, hasLength(1));
  });

  testWidgets('narrow edition rows preserve the suffix at large text sizes', (
    tester,
  ) async {
    const name = 'Stargazer’s Journal (Full Color Edition)';
    final app = _Harness()..reply = (uri) async => _page(uri, [_edition(name)]);
    await app.show(tester, scale: 1.6, size: const Size(300, 720));
    await _tap(tester, find.byTooltip('Search'));
    final title = tester.renderObject<RenderParagraph>(find.text(name));
    expect(title.didExceedMaxLines, isFalse);
    expect(title.size.height, greaterThan(40));
    app.reply = null;
    await _tap(tester, find.text(name));
    await _tap(tester, find.text('Japanese'));
    expect(app.calls.last.queryParameters['translatedLanguage[]'], 'ja');
  });

  testWidgets('selecting aliases fits on a short narrow screen', (
    tester,
  ) async {
    final app = _Harness();
    await app.show(tester, scale: 1.8, size: const Size(320, 480));
    await _tap(tester, find.text('Other titles'));
    await _tap(tester, find.text('Another name'));
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      'Another name',
    );
    expect(app.calls, isEmpty);
  });

  testWidgets(
    'user resubmission refreshes the same title after an empty result',
    (tester) async {
      final app = _Harness();
      app.reply = (uri) async =>
          _page(uri, app.calls.length == 1 ? [] : [_edition('New')]);
      await app.show(tester);
      await _tap(tester, find.byTooltip('Search'));
      expect(find.textContaining('No matching'), findsOneWidget);
      await _tap(tester, find.byTooltip('Search'));
      expect(find.text('New'), findsOneWidget);
      expect(app.calls, hasLength(2));
    },
  );
}
