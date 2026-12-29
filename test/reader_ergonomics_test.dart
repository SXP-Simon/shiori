import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/data/reading/cbz_archive.dart';
import 'package:shiori/data/reading/cbz_history.dart';
import 'package:shiori/data/reading/epub_book.dart';
import 'package:shiori/data/reading/epub_history.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/ui/reading/cbz_reader_screen.dart';
import 'package:shiori/ui/reading/epub_reader_screen.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'support/shiori_fonts.dart';

final Uint8List _onePixelPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
);

Uint8List _buildZip(Map<String, Uint8List> files) {
  final localBuf = BytesBuilder(copy: false);
  final cdBuf = BytesBuilder(copy: false);
  var count = 0;
  for (final entry in files.entries) {
    final nameBytes = utf8.encode(entry.key);
    final raw = entry.value;
    final payload = Uint8List.fromList(ZLibCodec(raw: true).encode(raw));
    final offset = localBuf.length;
    final local = ByteData(30)
      ..setUint32(0, 0x04034b50, Endian.little)
      ..setUint16(4, 20, Endian.little)
      ..setUint16(6, 0x0800, Endian.little)
      ..setUint16(8, 8, Endian.little)
      ..setUint32(18, payload.length, Endian.little)
      ..setUint32(22, raw.length, Endian.little)
      ..setUint16(26, nameBytes.length, Endian.little);
    localBuf
      ..add(local.buffer.asUint8List())
      ..add(nameBytes)
      ..add(payload);

    final cd = ByteData(46)
      ..setUint32(0, 0x02014b50, Endian.little)
      ..setUint16(4, 20, Endian.little)
      ..setUint16(6, 20, Endian.little)
      ..setUint16(8, 0x0800, Endian.little)
      ..setUint16(10, 8, Endian.little)
      ..setUint32(20, payload.length, Endian.little)
      ..setUint32(24, raw.length, Endian.little)
      ..setUint16(28, nameBytes.length, Endian.little)
      ..setUint32(42, offset, Endian.little);
    cdBuf
      ..add(cd.buffer.asUint8List())
      ..add(nameBytes);
    count++;
  }
  final cdOffset = localBuf.length;
  final cdBytes = cdBuf.takeBytes();
  final eocd = ByteData(22)
    ..setUint32(0, 0x06054b50, Endian.little)
    ..setUint16(8, count, Endian.little)
    ..setUint16(10, count, Endian.little)
    ..setUint32(12, cdBytes.length, Endian.little)
    ..setUint32(16, cdOffset, Endian.little);
  return Uint8List.fromList([
    ...localBuf.takeBytes(),
    ...cdBytes,
    ...eocd.buffer.asUint8List(),
  ]);
}

Uint8List _svgIllustratedEpub() {
  const container = '''<?xml version="1.0" encoding="UTF-8"?>
<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
  <rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles>
</container>''';
  const opf = '''<?xml version="1.0" encoding="UTF-8"?>
<package version="3.0" xmlns="http://www.idpf.org/2007/opf">
  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
    <dc:title>月光口绘集</dc:title>
  </metadata>
  <manifest>
    <item id="c1" href="c1.xhtml" media-type="application/xhtml+xml"/>
    <item id="c2" href="c2.xhtml" media-type="application/xhtml+xml"/>
    <item id="img1" href="images/front.png" media-type="image/png"/>
    <item id="img2" href="images/inline.png" media-type="image/png"/>
  </manifest>
  <spine><itemref idref="c1"/><itemref idref="c2"/></spine>
</package>''';
  const c1 = '''<?xml version="1.0" encoding="UTF-8"?>
<html xmlns="http://www.w3.org/1999/xhtml" xmlns:xlink="http://www.w3.org/1999/xlink">
  <head><title>口绘页</title></head>
  <body>
    <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100" aria-label="彩页口绘">
      <title>彩页口绘</title>
      <image xlink:href="images/front.png" width="100" height="100"/>
    </svg>
    <p>第一章的引子：玻璃灯塔闪烁微光。</p>
  </body>
</html>''';
  const c2 = '''<?xml version="1.0" encoding="UTF-8"?>
<html xmlns="http://www.w3.org/1999/xhtml">
  <head><title>第二章 潮汐</title></head>
  <body>
    <h1>第二章 潮汐</h1>
    <p><span><svg xmlns="http://www.w3.org/2000/svg" aria-label="内嵌插图"><image href="images/inline.png"/></svg></span>秘密暗号就藏在旧书签背面。</p>
  </body>
</html>''';
  return _buildZip({
    'META-INF/container.xml': Uint8List.fromList(utf8.encode(container)),
    'OEBPS/content.opf': Uint8List.fromList(utf8.encode(opf)),
    'OEBPS/c1.xhtml': Uint8List.fromList(utf8.encode(c1)),
    'OEBPS/c2.xhtml': Uint8List.fromList(utf8.encode(c2)),
    'OEBPS/images/front.png': _onePixelPng,
    'OEBPS/images/inline.png': _onePixelPng,
  });
}

Widget _app(Widget home, {double systemScale = 1.0}) => MaterialApp(
  locale: AppLanguage.zh.locale,
  localizationsDelegates: AppLanguage.localizationsDelegates,
  supportedLocales: AppLanguage.supportedLocales,
  theme: buildNouveauTheme(BotanicalPalette.celadon, Brightness.light),
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(
      context,
    ).copyWith(textScaler: TextScaler.linear(systemScale)),
    child: child!,
  ),
  home: home,
);

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('Lunar-inspired EPUB ergonomics', () {
    test('extracts both block and inline <svg><image href/xlink:href>', () {
      final book = EpubBook.parseBytes(_svgIllustratedEpub());
      expect(book.chapters, hasLength(2));
      final ch1Img = book.chapters[0].blocks
          .where((b) => b.kind == EpubBlockKind.image)
          .single;
      expect(ch1Img.imagePath, 'OEBPS/images/front.png');
      expect(ch1Img.alt, '彩页口绘');

      final ch2Img = book.chapters[1].blocks
          .where((b) => b.kind == EpubBlockKind.image)
          .single;
      expect(ch2Img.imagePath, 'OEBPS/images/inline.png');
      expect(ch2Img.alt, '内嵌插图');
    });

    test('persists typography prefs clamped to bounds and bookmarks', () async {
      final store = EpubHistoryStore();
      await store.savePrefs(
        const EpubTypographyPrefs(
          fontScale: 2.0, // clamped to 1.40
          lineHeight: 1.9,
          paragraphSpacing: 22.0,
        ),
      );
      final prefs = await store.loadPrefs();
      expect(prefs.fontScale, 1.40);
      expect(prefs.lineHeight, 1.9);
      expect(prefs.paragraphSpacing, 22.0);

      final digest = 'a' * 64;
      await store.addBookmark(
        digest: digest,
        chapterIndex: 1,
        blockIndex: 2,
        chapterTitle: '第二章',
        excerpt: '秘密暗号',
      );
      final list = await store.loadBookmarks(digest);
      expect(list, hasLength(1));
      expect(list.first.excerpt, '秘密暗号');
      await store.removeBookmark(
        digest: digest,
        chapterIndex: 1,
        blockIndex: 2,
      );
      expect(await store.loadBookmarks(digest), isEmpty);
    });

    testWidgets(
      'tapping SVG illustration opens zoomable InteractiveViewer dialog and closes',
      (tester) async {
        await loadShioriFonts();
        await tester.pumpWidget(
          _app(EpubReaderScreen(initialBytes: _svgIllustratedEpub())),
        );
        await tester.pumpAndSettle();

        final imgFinder = find.byKey(const ValueKey('epub_inline_image_0'));
        await tester.ensureVisible(imgFinder);
        await tester.pumpAndSettle();
        await tester.tap(imgFinder);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('epub_image_interactive_viewer')),
          findsOneWidget,
        );
        expect(find.text('彩页口绘'), findsWidgets);

        await tester.tap(find.byKey(const ValueKey('epub_image_zoom_close')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('epub_image_interactive_viewer')),
          findsNothing,
        );
      },
    );

    testWidgets(
      'typography prefs compose multiplicatively with system text scale and keyword search/bookmark jump across chapters',
      (tester) async {
        await loadShioriFonts();
        final store = EpubHistoryStore();
        await store.savePrefs(const EpubTypographyPrefs(fontScale: 1.25));

        await tester.pumpWidget(
          _app(
            EpubReaderScreen(
              initialBytes: _svgIllustratedEpub(),
              historyStore: store,
            ),
            systemScale: 1.5,
          ),
        );
        await tester.pumpAndSettle();

        final textContext = tester.element(find.text('第一章的引子：玻璃灯塔闪烁微光。'));
        final effectiveScale =
            MediaQuery.textScalerOf(textContext).scale(16) / 16.0;
        expect(effectiveScale, closeTo(1.875, 0.01));

        // Open search & bookmarks sheet, search across chapters and jump to chapter 2.
        await tester.tap(find.byKey(const ValueKey('epub_search_bookmarks')));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(EditableText).first, '秘密暗号');
        await tester.pumpAndSettle();
        expect(find.text('第二章 潮汐'), findsOneWidget);
        await tester.tap(find.text('第二章 潮汐'));
        await tester.pumpAndSettle();
        expect(find.textContaining('秘密暗号就藏在旧书签背面'), findsOneWidget);

        // Save bookmark at chapter 2 and verify persisted.
        await tester.tap(find.byKey(const ValueKey('epub_search_bookmarks')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('书签 (0)'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('epub_add_bookmark')));
        await tester.pumpAndSettle();
        expect(find.text('书签 (1)'), findsOneWidget);
      },
    );
  });

  group('Mihon-inspired CBZ ergonomics', () {
    test('CbzSpreadLayout honors cover-alone offset cleanly', () {
      expect(CbzSpreadLayout.buildSpreads(5, coverAlone: true), [
        [0],
        [1, 2],
        [3, 4],
      ]);
      expect(CbzSpreadLayout.buildSpreads(5, coverAlone: false), [
        [0, 1],
        [2, 3],
        [4],
      ]);
      final spreads = CbzSpreadLayout.buildSpreads(5, coverAlone: true);
      expect(CbzSpreadLayout.spreadIndexForPage(spreads, 0), 0);
      expect(CbzSpreadLayout.spreadIndexForPage(spreads, 2), 1);
      expect(CbzSpreadLayout.spreadIndexForPage(spreads, 4), 2);
    });

    testWidgets(
      'RTL mode reverses PageView & arrow keys, and landscape spread pairs pages with cover-alone toggle',
      (tester) async {
        await loadShioriFonts();
        final archive = CbzArchive.fromBytes(
          _buildZip({
            '001.png': _onePixelPng,
            '002.png': _onePixelPng,
            '003.png': _onePixelPng,
            '004.png': _onePixelPng,
          }),
          label: 'manga_rtl.cbz',
        );
        final history = CbzHistory();

        tester.view.devicePixelRatio = 1.0;
        tester.view.physicalSize = const Size(900, 500);
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          _app(CbzReaderScreen(initialArchive: archive, history: history)),
        );
        await tester.pumpAndSettle();

        // Switch to RTL mode.
        await tester.tap(find.text('右翻'));
        await tester.pumpAndSettle();
        final pageView = tester.widget<PageView>(find.byType(PageView));
        expect(pageView.reverse, isTrue);

        // In RTL, left arrow advances forward to page 2.
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
        await tester.pumpAndSettle();
        expect(find.text('2 / 4'), findsOneWidget);

        // Enable landscape double-page spread.
        await tester.tap(find.byKey(const ValueKey('cbz_spread_chip')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('cbz_cover_alone_chip')),
          findsOneWidget,
        );

        // With coverAlone=true, page 2 (idx 1) pairs with page 3 (idx 2): in RTL
        // page 3 (idx 2) renders left, page 2 (idx 1) renders right.
        final row = tester.widget<Row>(
          find.byKey(const ValueKey('cbz_spread_row_1')),
        );
        expect(row.children, hasLength(2));

        // Toggle coverAlone off -> persists cleanly.
        await tester.tap(find.byKey(const ValueKey('cbz_cover_alone_chip')));
        await tester.pumpAndSettle();
        final prefs = await history.loadPrefs();
        expect(prefs.defaultMode, CbzReadMode.rtl);
        expect(prefs.landscapeSpread, isTrue);
        expect(prefs.coverAlone, isFalse);
      },
    );
  });
}
