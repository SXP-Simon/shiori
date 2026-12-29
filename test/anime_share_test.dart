import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qr/qr.dart';
import 'package:shiori/core/share/shiori_share.dart';
import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/data/bangumi/bangumi_models.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/services/clipboard_link_service.dart';
import 'package:shiori_ui/shiori_ui.dart';

const _show = BangumiSubject(
  id: 93739,
  name: 'ピンポン THE ANIMATION',
  nameCn: '乒乓',
  platform: 'TV',
  date: '2014-04-10',
  eps: 11,
  totalEpisodes: 14,
  score: 8.7,
  summary: '两个少年从小一起练球。球台两侧，迎接他们的是不同的挑战。',
  metaTags: ['TV', '日本', '运动', '漫画改'],
  tags: ['运动', '2014年', '热血', 'spoiler'],
  info: {'导演': '湯浅政明', '官方网站': 'https://example.org/private'},
);

final _intro = AnimeShare(title: '乒乓', chinese: true, bangumi: _show);

class _CardSavePicker extends FileSelectorPlatform {
  String? destination;
  String? name;
  @override
  Future<FileSaveLocation?> getSaveLocation({
    List<XTypeGroup>? acceptedTypeGroups,
    SaveDialogOptions options = const SaveDialogOptions(),
  }) async {
    name = options.suggestedName;
    return destination == null ? null : FileSaveLocation(destination!);
  }
}

Future<void> _export(WidgetTester t, String label) async {
  final action = t.widget<FilledButton>(
    find.ancestor(
      of: find.text(label),
      matching: find.byWidgetPredicate((widget) => widget is FilledButton),
    ),
  );
  // Rasterization, PNG encoding and the share plugin's real temporary file
  // write need an IO event loop. The OS dialogs are intercepted in the tests.
  await t.runAsync(() async {
    await (action.onPressed as Future<void> Function())();
  });
  await t.pumpAndSettle();
}

typedef _CodeLayout = ({double canvasWidth, Rect bounds});

_CodeLayout _codeLayout(WidgetTester tester) {
  final card = tester.widget<NouveauShareCard>(find.byType(NouveauShareCard));
  final boundary = tester.renderObject<RenderBox>(find.byKey(card.captureKey!));
  final code = tester.renderObject<RenderBox>(find.byType(NouveauMatrixCode));
  final offset = code.localToGlobal(Offset.zero, ancestor: boundary);
  return (canvasWidth: boundary.size.width, bounds: offset & code.size);
}

// Inspect the actual bytes sent to the OS. Sampling the rendered modules also
// catches a clipped quiet zone, transposed matrix or accidentally encoded token.
Future<void> _expectPublicCode(
  WidgetTester tester,
  _CodeLayout layout,
  Uint8List png,
  String url,
) async {
  final offset = layout.bounds.topLeft;
  final width = ByteData.sublistView(png).getUint32(16);
  final scale = width / layout.canvasWidth;
  final qr = QrImage(
    QrCode.fromData(data: url, errorCorrectLevel: QrErrorCorrectLevel.M),
  );
  final pitch = layout.bounds.width * scale / (qr.moduleCount + 8);
  expect(pitch, greaterThanOrEqualTo(3));
  final pixels = await tester.runAsync(() async {
    final codec = await ui.instantiateImageCodec(png);
    try {
      final frame = await codec.getNextFrame();
      try {
        return await frame.image.toByteData(format: ui.ImageByteFormat.rawRgba);
      } finally {
        frame.image.dispose();
      }
    } finally {
      codec.dispose();
    }
  });
  bool inside(int index) => index >= 0 && index < qr.moduleCount;
  final colors = <int>{};
  for (var row = -4; row < qr.moduleCount + 4; row++) {
    for (var column = -4; column < qr.moduleCount + 4; column++) {
      if (!inside(row) && !inside(column)) continue; // Rounded outer corners.
      final y = (offset.dy * scale + (row + 4.5) * pitch).floor();
      final x = (offset.dx * scale + (column + 4.5) * pitch).floor();
      final rgba = pixels!.getUint32((y * width + x) * 4);
      colors.add(rgba);
      final dark = inside(row) && inside(column) && qr.isDark(row, column);
      final rgb = [rgba >> 24, rgba >> 16 & 255, rgba >> 8 & 255];
      if ((rgba & 255) != 255 ||
          rgb.any((value) => dark ? value > 40 : value < 245)) {
        fail(
          'Unexpected QR pixel at ($row, $column) = ${rgba.toRadixString(16)}',
        );
      }
    }
  }
  expect(colors, hasLength(2));
}

void main() {
  test('a summary cannot redirect clipboard jump to an unrelated title', () {
    final info = AnimeShare(
      title: '乒乓',
      chinese: true,
      bangumi: const BangumiSubject(
        id: 93739,
        summary: '少年们走到球台边。bgm.tv/subject/1 next.anilist.co/anime/99',
      ),
    );
    final text = info.text(_show.siteUrl);
    expect(info.summary, '少年们走到球台边。');
    expect(ClipboardLinkDetector.extractLinks(text), hasLength(1));
    expect(text, endsWith(_show.siteUrl));
  });

  test(
    'Bangumi text includes its original title, main episode count, genre, credit and synopsis',
    () {
      final text = _intro.text(_show.siteUrl);
      expect(text, '''《乒乓》
ピンポン THE ANIMATION
2014 年 4 月 · TV · 11 集 · ★ 8.7
运动 / 漫画改 / 热血 · 导演 湯浅政明

${_show.summary}
https://bgm.tv/subject/93739''');
      expect(ClipboardLinkDetector.extractLinks(text), hasLength(1));
      expect(
        ClipboardLinkDetector.extractLinks(text.replaceAll('\n', '')),
        hasLength(1),
      );
    },
  );

  test(
    'AniList uses public percent, avoids private list fields, markup, extra URLs and spoilers',
    () {
      final media = AniListMediaInfo.fromGraphQl({
        'id': 20607,
        'type': 'ANIME',
        'title': {'english': 'Ping Pong', 'native': 'ピンポン'},
        'seasonYear': 2014,
        'season': 'SPRING',
        'averageScore': 85,
        'format': 'TV',
        'episodes': 11,
        'genres': ['Sports', 'Drama'],
        'description':
            '<p>Friends &amp; rivals.<br>Matches begin.</p>'
            '<span class="spoiler">SECRET</span> https://example.com/hidden ~!the final result!~',
        'mediaListEntry': {
          'id': 12,
          'mediaId': 20607,
          'status': 'CURRENT',
          'progress': 4,
          'private': true,
          'score': 2,
          'notes': 'private note',
        },
      });
      expect(media.mediaListEntry?.isPrivate, isTrue);
      final intro = AnimeShare(
        title: 'Ping Pong',
        chinese: false,
        aniList: media,
      );
      expect(intro.facts, 'Spring 2014 · TV · 11 episodes · ★ 85%');
      expect(intro.summary, 'Friends & rivals. Matches begin.');
      expect(intro.credits, 'Sports / Drama');
      expect(intro.text(media.siteUrl), isNot(contains('private')));
      expect(
        ClipboardLinkDetector.extractLinks(intro.text(media.siteUrl)),
        hasLength(1),
      );
      final zh = AnimeShare(title: 'Ping Pong', chinese: true, aniList: media);
      expect(zh.facts, '2014 年春季 · TV · 11 集 · ★ 85%');
      expect(zh.credits, '运动 / 剧情');
    },
  );

  test(
    'one episode shares the series facts and does not invent an episode count or a score',
    () {
      const source = AnimeDetail(
        slug: 's',
        enTitle: 'First Serve',
        jpTitle: 'First Serve',
        posterUrl: '',
        infoUrl: 'https://9anime.ms/info/s',
        year: '2023',
        season: 'Fall 2023',
        type: 'TV',
        synopsis: 'A new player takes the court. (Source: Example)',
        score: '7.4 of 10',
        episodesCount: '?',
        genres: ['Sports'],
        studios: ['Studio 1'],
      );
      final item = AnimeShare(
        title: 'First Serve',
        chinese: false,
        source: source,
        episode: 'Episode 3',
      );
      expect(item.text(source.infoUrl), '''First Serve · Episode 3
Fall 2023 · TV · ★ 7.4
Sports · Studio 1

A new player takes the court.
https://9anime.ms/info/s''');
      expect(AnimeShare(title: 'Title', chinese: false).text(''), 'Title');
      expect(
        AnimeShare(
          title: '小书',
          chinese: true,
          bangumi: const BangumiSubject(id: 1, type: 1, eps: 30),
        ).text(''),
        '《小书》',
      );
    },
  );

  test(
    'manga chapter units, Unicode boundaries and short complete sentences',
    () {
      final media = AniListMediaInfo(
        id: 123,
        kind: AniListKind.manga,
        format: 'MANGA',
        siteUrl: 'https://anilist.co/manga/123',
        details: const AniListMediaDetails(chapters: 36),
        description:
            'After a long journey a traveler returns to an empty village. ${'x' * 220}',
      );
      final item = AnimeShare(title: 'A', chinese: false, aniList: media);
      expect(item.facts, 'Manga · 36 chapters');
      expect(
        item.summary,
        'After a long journey a traveler returns to an empty village.',
      );
      final long = AnimeShare(
        title: '小书',
        chinese: true,
        bangumi: BangumiSubject(id: 1, summary: '球台${'🧑‍🤝‍🧑' * 120}'),
      );
      expect(long.summary.characters.length, 80);
      expect(long.summary.endsWith('🧑‍🤝‍🧑…'), isTrue);
    },
  );

  testWidgets(
    'Link feedback reports platform acceptance without a second error path',
    (t) async {
      const launcher = MethodChannel('plugins.flutter.io/url_launcher');
      final messenger = t.binding.defaultBinaryMessenger;
      final delayed = Completer<bool>();
      var accepted = true;
      var attempts = 0;
      messenger.setMockMethodCallHandler(launcher, (call) async {
        if (call.method != 'launch') return false;
        attempts++;
        if (attempts == 3) return delayed.future;
        return accepted;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(launcher, null));
      await t.pumpWidget(
        MaterialApp(
          theme: buildNouveauTheme(
            BotanicalPalette.coralRose,
            Brightness.light,
          ),
          locale: AppLanguage.en.locale,
          supportedLocales: AppLanguage.supportedLocales,
          localizationsDelegates: AppLanguage.localizationsDelegates,
          home: const Text('Home'),
        ),
      );
      final context = t.element(find.text('Home'));
      const url = 'https://example.org/book';
      final error = find.text('Could not open this link');
      expect(await ShioriShare.openWithFeedback(context, url), isTrue);
      await t.pumpAndSettle();
      expect(error, findsNothing);
      accepted = false;
      expect(
        await ShioriShare.openWithFeedback(t.element(find.text('Home')), url),
        isFalse,
      );
      await t.pumpAndSettle();
      expect(error, findsOneWidget);
      expect(attempts, 2);
      await t.pump(const Duration(seconds: 5));
      await t.pumpAndSettle();
      expect(error, findsNothing);

      // A handoff may finish after a different details page is in front.
      final result = ShioriShare.openWithFeedback(
        t.element(find.text('Home')),
        url,
      );
      final navigator = t.state<NavigatorState>(find.byType(Navigator));
      unawaited(
        navigator.push<void>(
          MaterialPageRoute(builder: (_) => const Text('Another title')),
        ),
      );
      await t.pumpAndSettle();
      delayed.complete(false);
      expect(await result, isFalse);
      await t.pumpAndSettle();
      expect(find.text('Another title'), findsOneWidget);
      expect(attempts, 3);
      expect(error, findsNothing);
    },
  );

  const shareChannel = MethodChannel('dev.fluttercommunity.plus/share');
  String? copied, shared, draft;
  Future<void> open(
    WidgetTester t, {
    String? url,
    bool small = false,
    AnimeShare? anime,
  }) async {
    final intro = anime ?? _intro;
    final messenger = t.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied = call.arguments['text'] as String;
      }
      return null;
    });
    messenger.setMockMethodCallHandler(shareChannel, (call) async {
      shared = call.arguments['text'] as String;
      return 'test';
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(SystemChannels.platform, null);
      messenger.setMockMethodCallHandler(shareChannel, null);
      t.view.reset();
    });
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = small ? const Size(320, 568) : const Size(390, 844);
    await t.pumpWidget(
      MaterialApp(
        theme: buildNouveauTheme(
          BotanicalPalette.coralRose,
          small ? Brightness.dark : Brightness.light,
        ),
        locale: AppLanguage.zh.locale,
        supportedLocales: AppLanguage.supportedLocales,
        localizationsDelegates: AppLanguage.localizationsDelegates,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(small ? 1.8 : 1)),
          child: child!,
        ),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => ShioriShare.showShareSheet(
                context,
                title: '乒乓',
                primaryUrl: url ?? _show.siteUrl,
                anime: intro,
                onPostToAniList: (text) => draft = text,
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('Open'));
    await t.pumpAndSettle();
    expect(find.text(intro.facts), findsOneWidget);
    expect(find.text(intro.summary), findsOneWidget);
    expect(t.takeException(), isNull);
  }

  testWidgets(
    'image export sends a standalone PNG, stays open on cancellation and lets the viewer retry',
    (t) async {
      await open(t, url: 'https://bgm.tv/subject/93739?token=secret');
      final messenger = t.binding.defaultBinaryMessenger;
      final dir = Directory.systemTemp.createTempSync('shiori-card-test-');
      const paths = MethodChannel('plugins.flutter.io/path_provider');
      messenger.setMockMethodCallHandler(paths, (_) async => dir.path);
      addTearDown(() {
        messenger.setMockMethodCallHandler(paths, null);
        dir.deleteSync(recursive: true);
      });
      final sends = <Map<Object?, Object?>>[];
      messenger.setMockMethodCallHandler(shareChannel, (call) async {
        sends.add(call.arguments as Map<Object?, Object?>);
        if (sends.length == 1) return '';
        if (sends.length == 2) throw PlatformException(code: 'no-handler');
        return 'selected';
      });
      await t.tap(find.text('分享图卡'));
      await t.pumpAndSettle();
      final art = find.byKey(const ValueKey('shiori-share-artwork'));
      expect(art, findsOneWidget);
      expect(
        find.descendant(of: art, matching: find.byType(ShioriWordmark)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: art, matching: find.text('栞')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: art,
          matching: find.byIcon(Icons.expand_more_rounded),
        ),
        findsNothing,
      );
      expect(
        find.descendant(of: art, matching: find.text(_show.siteUrl)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: art, matching: find.text(_intro.summary)),
        findsOneWidget,
      );
      expect(find.textContaining('secret'), findsNothing);
      expect(sends, isEmpty);
      Future<void> send() => _export(t, '发送图片');
      await send();
      expect(sends, hasLength(1));
      final args = sends.single;
      expect(args['text'], isNull);
      expect(args['mimeTypes'], ['image/png']);
      expect(args['title'], _intro.title);
      expect(args['originWidth'], greaterThan(0));
      final file = File((args['paths'] as List).single as String);
      expect(file.uri.pathSegments.last, 'Shiori-card.png');
      final bytes = file.readAsBytesSync();
      expect(bytes.take(8), [137, 80, 78, 71, 13, 10, 26, 10]);
      final header = ByteData.sublistView(bytes);
      expect(header.getUint32(16), 1080);
      expect(header.getUint32(20), inInclusiveRange(420, 2700));
      await _expectPublicCode(t, _codeLayout(t), bytes, _show.siteUrl);
      expect(art, findsOneWidget);
      await send();
      expect(art, findsOneWidget);
      expect(find.text('无法分享图卡，可改用文字分享'), findsOneWidget);
      await send();
      expect(sends, hasLength(3));
      expect(find.text('无法分享图卡，可改用文字分享'), findsNothing);
      expect(art, findsNothing);
      expect(find.text('分享图卡'), findsNothing);
    },
  );

  testWidgets('a compact, large-type preview excludes invalid source links', (
    t,
  ) async {
    await open(
      t,
      small: true,
      url: 'https://9anime.ms/watch/hidden?token=user',
    );
    final action = find.text('分享图卡');
    await t.ensureVisible(action);
    await t.tap(action);
    await t.pumpAndSettle();
    expect(find.text('发送图片'), findsOneWidget);
    expect(find.textContaining('hidden'), findsNothing);
    expect(find.byType(NouveauMatrixCode), findsNothing);
    expect(find.byKey(const ValueKey('shiori-share-artwork')), findsOneWidget);
    expect(t.takeException(), isNull);
    await t.tap(find.text('返回').last);
    await t.pumpAndSettle();
    expect(find.text('分享图卡'), findsOneWidget);
  });

  for (final available in [true, false]) {
    testWidgets('a pending cover keeps its metadata (loaded: $available)', (
      t,
    ) async {
      const cover = 'https://example.invalid/share-cover.jpg';
      final intro = AnimeShare(
        title: '乒乓',
        chinese: true,
        bangumi: const BangumiSubject(
          id: 93739,
          platform: 'TV',
          score: 8.7,
          summary: '从小一起练球。',
          coverUrl: cover,
        ),
      );
      const key = NetworkImage(cover);
      final frame = Completer<ImageInfo>();
      final cache = PaintingBinding.instance.imageCache;
      cache.putIfAbsent(key, () => OneFrameImageStreamCompleter(frame.future));
      addTearDown(() => cache.evict(key));
      await open(t, small: true, anime: intro);
      final action = find.text('分享图卡');
      await t.ensureVisible(action);
      await t.tap(action);
      await t.pumpAndSettle();
      final card = find.byType(NouveauShareCard);
      Finder onCard(Finder target) =>
          find.descendant(of: card, matching: target);
      expect(onCard(find.text(intro.facts)), findsOneWidget);
      if (available) {
        final image = await t.runAsync(() => createTestImage(cache: false));
        frame.complete(ImageInfo(image: image!));
      } else {
        frame.completeError(StateError('offline'));
      }
      await t.pumpAndSettle();
      if (available) {
        expect(onCard(find.text(intro.release)), findsOneWidget);
        expect(onCard(find.text('★ 8.7')), findsOneWidget);
        expect(onCard(find.text(intro.facts)), findsNothing);
        final frames = t.widgetList<RawImage>(onCard(find.byType(RawImage)));
        expect(frames, hasLength(2));
        expect(frames.first.image, same(frames.last.image));
      } else {
        expect(onCard(find.text(intro.facts)), findsOneWidget);
        expect(onCard(find.byType(RawImage)), findsNothing);
      }
      expect(onCard(find.text(intro.summary)), findsOneWidget);
      expect(onCard(find.byType(NouveauMatrixCode)), findsOneWidget);
      expect(onCard(find.byType(ShioriWordmark)), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  }

  testWidgets(
    'Linux offers a local file chooser and cancellation leaves no exported file',
    (t) async {
      final before = FileSelectorPlatform.instance;
      final picker = _CardSavePicker();
      FileSelectorPlatform.instance = picker;
      final dir = Directory.systemTemp.createTempSync('shiori-save-card-');
      addTearDown(() {
        FileSelectorPlatform.instance = before;
        dir.deleteSync(recursive: true);
      });
      // Exercise the densest accepted code on a narrow, dark preview.
      const prefix = 'https://9anime.ms/info/';
      final url = '$prefix${'a' * (180 - prefix.length)}';
      await open(t, small: true, url: '$url?token=private');
      await t.ensureVisible(find.text('分享图卡'));
      await t.tap(find.text('分享图卡'));
      await t.pumpAndSettle();
      expect(find.textContaining('private'), findsNothing);
      await _export(t, '保存图片');
      expect(picker.name, 'Shiori-card.png');
      expect(dir.listSync(), isEmpty);
      expect(find.text('保存图片'), findsOneWidget);
      final file = File('${dir.path}/preview.png');
      picker.destination = file.path;
      final artwork = t.widget<NouveauShareCard>(find.byType(NouveauShareCard));
      expect(artwork.content.linkLabel, url);
      final layout = _codeLayout(t);
      await _export(t, '保存图片');
      expect(find.text('图卡已保存'), findsOneWidget);
      final bytes = file.readAsBytesSync();
      expect(bytes.take(8), [137, 80, 78, 71, 13, 10, 26, 10]);
      await _expectPublicCode(t, layout, bytes, url);
      expect(find.text('保存图片'), findsNothing);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
  );

  testWidgets(
    'OS share, copy details and the optional draft all receive the same preview',
    (t) async {
      await open(t);
      final expected = _intro.text(_show.siteUrl);
      for (final action in ['系统分享', '复制番剧信息', '复制链接', '发布到 AniList 公开动态']) {
        if (action != '系统分享') {
          await t.tap(find.text('Open'));
          await t.pumpAndSettle();
        }
        final target = find.text(action);
        await t.ensureVisible(target);
        await t.pumpAndSettle();
        await t.tap(target);
        await t.pumpAndSettle();
        switch (action) {
          case '系统分享':
            expect(shared, expected);
          case '复制番剧信息':
            expect(copied, expected);
          case '复制链接':
            expect(copied, _show.siteUrl);
          case '发布到 AniList 公开动态':
            expect(draft, expected);
        }
        expect(t.takeException(), isNull);
      }
    },
  );

  testWidgets(
    'on compact screens an unsafe stream address is omitted even if the user copies the details',
    (t) async {
      await open(
        t,
        url: 'http://127.0.0.1:5000/secret.m3u8?token=xxx',
        small: true,
      );
      expect(find.text('复制链接'), findsNothing);
      final tap = find.text('复制番剧信息');
      await t.ensureVisible(tap);
      await t.pumpAndSettle();
      await t.tap(tap);
      await t.pumpAndSettle();
      expect(copied, _intro.text(''));
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'AniList slugs do not leak extra parameters into the public link',
    (t) async {
      await open(
        t,
        url: 'https://anilist.co/anime/20607/Ping-Pong-THE-ANIMATION/',
      );
      await t.tap(find.text('复制链接'));
      await t.pumpAndSettle();
      expect(copied, 'https://anilist.co/anime/20607');
    },
  );
}
