import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/data/reading/epub_archive.dart';
import 'package:shiori/data/reading/epub_book.dart';
import 'package:shiori/data/reading/epub_history.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/ui/reading/epub_reader_screen.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'support/shiori_fonts.dart';

// 1x1 transparent PNG encoded in base64 (generated synthetic fixture).
final Uint8List _onePixelPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
);

/// Pure-Dart synthetic ZIP builder using stored (0) or raw-DEFLATE (8).
Uint8List _buildZip(
  Map<String, Uint8List> files, {
  Set<String> deflate = const {},
  int? gpFlagOverride,
  int Function(String name, int actualUncompressed)? reportedUncompressed,
}) {
  final localBuf = BytesBuilder(copy: false);
  final cdBuf = BytesBuilder(copy: false);
  var count = 0;

  for (final entry in files.entries) {
    final nameBytes = utf8.encode(entry.key);
    final raw = entry.value;
    final useDeflate = deflate.contains(entry.key);
    final payload = useDeflate
        ? Uint8List.fromList(ZLibCodec(raw: true).encode(raw))
        : raw;
    final method = useDeflate ? 8 : 0;
    final gpFlag = gpFlagOverride ?? 0x0800; // UTF-8 filename flag
    final localOffset = localBuf.length;
    final headerUncompressed =
        reportedUncompressed?.call(entry.key, raw.length) ?? raw.length;

    final local = ByteData(30);
    local.setUint32(0, 0x04034b50, Endian.little);
    local.setUint16(4, 20, Endian.little);
    local.setUint16(6, gpFlag, Endian.little);
    local.setUint16(8, method, Endian.little);
    local.setUint32(18, payload.length, Endian.little);
    local.setUint32(22, headerUncompressed, Endian.little);
    local.setUint16(26, nameBytes.length, Endian.little);
    localBuf.add(local.buffer.asUint8List());
    localBuf.add(nameBytes);
    localBuf.add(payload);

    final cd = ByteData(46);
    cd.setUint32(0, 0x02014b50, Endian.little);
    cd.setUint16(4, 20, Endian.little);
    cd.setUint16(6, 20, Endian.little);
    cd.setUint16(8, gpFlag, Endian.little);
    cd.setUint16(10, method, Endian.little);
    cd.setUint32(20, payload.length, Endian.little);
    cd.setUint32(24, headerUncompressed, Endian.little);
    cd.setUint16(28, nameBytes.length, Endian.little);
    cd.setUint32(42, localOffset, Endian.little);
    cdBuf.add(cd.buffer.asUint8List());
    cdBuf.add(nameBytes);
    count++;
  }

  final cdOffset = localBuf.length;
  final cdBytes = cdBuf.takeBytes();
  final eocd = ByteData(22);
  eocd.setUint32(0, 0x06054b50, Endian.little);
  eocd.setUint16(8, count, Endian.little);
  eocd.setUint16(10, count, Endian.little);
  eocd.setUint32(12, cdBytes.length, Endian.little);
  eocd.setUint32(16, cdOffset, Endian.little);

  return Uint8List.fromList([
    ...localBuf.takeBytes(),
    ...cdBytes,
    ...eocd.buffer.asUint8List(),
  ]);
}

Uint8List _buildSampleEpub({bool useNcx = false, String? injectIntoOpf}) {
  final container = '''<?xml version="1.0" encoding="UTF-8"?>
<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
  <rootfiles>
    <rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/>
  </rootfiles>
</container>''';

  final opf =
      injectIntoOpf ??
      '''<?xml version="1.0" encoding="UTF-8"?>
<package xmlns="http://www.idpf.org/2007/opf" version="3.0">
  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
    <dc:title>星灯旅馆夜行记</dc:title>
    <dc:creator>森野灯</dc:creator>
    <dc:language>zh-CN</dc:language>
  </metadata>
  <manifest>
    ${useNcx ? '<item id="toc" href="toc.ncx" media-type="application/x-dtbncx+xml"/>' : '<item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>'}
    <item id="ch0" href="text/prologue.xhtml" media-type="application/xhtml+xml"/>
    <item id="ch1" href="text/chapter1.xhtml" media-type="application/xhtml+xml"/>
    <item id="ch2" href="text/afterword.xhtml" media-type="application/xhtml+xml"/>
    <item id="fig1" href="images/station.png" media-type="image/png"/>
  </manifest>
  <spine${useNcx ? ' toc="toc"' : ''}>
    <itemref idref="ch0"/>
    <itemref idref="ch1"/>
    <itemref idref="ch2"/>
  </spine>
</package>''';

  final nav = '''<?xml version="1.0" encoding="UTF-8"?>
<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops">
  <body>
    <nav epub:type="toc">
      <ol>
        <li><a href="text/prologue.xhtml">序章</a></li>
        <li>
          <a href="text/chapter1.xhtml">第一章</a>
          <ol>
            <li><a href="text/chapter1.xhtml#interlude">幕间</a></li>
            <li><a href="text/chapter1.xhtml#deep">深处锚点段落</a></li>
          </ol>
        </li>
        <li><a href="text/afterword.xhtml">后记</a></li>
        <li><a href="text/afterword.xhtml#extra">番外</a></li>
      </ol>
    </nav>
  </body>
</html>''';

  final ncx = '''<?xml version="1.0" encoding="UTF-8"?>
<ncx xmlns="http://www.daisy.org/z3986/2005/ncx/" version="2005-1">
  <navMap>
    <navPoint id="p0"><navLabel><text>序章</text></navLabel><content src="text/prologue.xhtml"/></navPoint>
    <navPoint id="p1"><navLabel><text>第一章</text></navLabel><content src="text/chapter1.xhtml#interlude"/></navPoint>
    <navPoint id="p2"><navLabel><text>后记</text></navLabel><content src="text/afterword.xhtml"/></navPoint>
  </navMap>
</ncx>''';

  final prologue = '''<?xml version="1.0" encoding="UTF-8"?>
<html xmlns="http://www.w3.org/1999/xhtml">
  <head><title>序章</title></head>
  <body>
    <h1>序章</h1>
    <p>窗外的<ruby>星灯<rp>（</rp><rt>ほしあかり</rt><rp>）</rp></ruby>轻轻摇晃，夜风穿过玻璃廊道。</p>
    <p>第一行短诗<br/>第二行余韵<br/>第三行晨光</p>
    <img src="../images/station.png" alt="晨汐车站插图"/>
  </body>
</html>''';

  final chapter1Buf = StringBuffer()
    ..writeln('<?xml version="1.0" encoding="UTF-8"?>')
    ..writeln('<html xmlns="http://www.w3.org/1999/xhtml">')
    ..writeln('<head><title>第一章</title></head><body>')
    ..writeln('<h1>第一章 晨汐列车</h1>');
  for (var i = 1; i <= 18; i++) {
    if (i == 6) {
      chapter1Buf.writeln('<h2 id="interlude">幕间 · 站台时钟</h2>');
    } else if (i == 14) {
      chapter1Buf.writeln(
        '<p id="deep">【锚点目标】第 14 段：站长递来一张写着<ruby>夜<rt>よる</rt>駅<rt>えき</rt></ruby>的车票，提醒旅客留意末班铃声。</p>',
      );
    } else {
      chapter1Buf.writeln(
        '<p>第 $i 段：沿着青瓷色的旧铁轨散步，空气里有雨后青苔与热茶的香气，远处的信号灯在薄雾中慢慢亮起。</p>',
      );
    }
  }
  chapter1Buf.writeln('</body></html>');

  final afterword = '''<?xml version="1.0" encoding="UTF-8"?>
<html xmlns="http://www.w3.org/1999/xhtml">
  <head><title>后记</title></head>
  <body>
    <h1>后记</h1>
    <p>感谢阅读这本虚构轻小说测试样本。</p>
    <h2 id="extra">番外 · 黎明便签</h2>
    <p>桌上的车票还夹在书页中间。</p>
  </body>
</html>''';

  final files = <String, Uint8List>{
    'META-INF/container.xml': Uint8List.fromList(utf8.encode(container)),
    'OEBPS/content.opf': Uint8List.fromList(utf8.encode(opf)),
    if (useNcx)
      'OEBPS/toc.ncx': Uint8List.fromList(utf8.encode(ncx))
    else
      'OEBPS/nav.xhtml': Uint8List.fromList(utf8.encode(nav)),
    'OEBPS/text/prologue.xhtml': Uint8List.fromList(utf8.encode(prologue)),
    'OEBPS/text/chapter1.xhtml': Uint8List.fromList(
      utf8.encode(chapter1Buf.toString()),
    ),
    'OEBPS/text/afterword.xhtml': Uint8List.fromList(utf8.encode(afterword)),
    'OEBPS/images/station.png': _onePixelPng,
  };

  return _buildZip(
    files,
    deflate: {'OEBPS/text/chapter1.xhtml', 'OEBPS/text/prologue.xhtml'},
  );
}

Widget _host(
  Widget child, {
  Key? appKey,
  AppLanguage language = AppLanguage.zh,
  double textScale = 1.0,
}) => MaterialApp(
  key: appKey,
  locale: language.locale,
  localizationsDelegates: AppLanguage.localizationsDelegates,
  supportedLocales: AppLanguage.supportedLocales,
  theme: buildNouveauTheme(BotanicalPalette.celadon, Brightness.light),
  builder: (context, inner) => MediaQuery(
    data: MediaQuery.of(
      context,
    ).copyWith(textScaler: TextScaler.linear(textScale)),
    child: inner!,
  ),
  home: child,
);

void main() {
  setUpAll(loadShioriFonts);

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('EpubArchive security & bounds', () {
    test('rejects zip-slip, backslashes, absolute paths, and duplicates', () {
      for (final badPath in [
        '../evil.xhtml',
        'OEBPS/../../secret.txt',
        '/etc/passwd',
        r'OEBPS\evil.xhtml',
        'C:/windows/win.ini',
      ]) {
        final zip = _buildZip({
          badPath: Uint8List.fromList([1, 2, 3]),
        });
        expect(
          () => EpubArchive.open(zip),
          throwsA(
            isA<EpubException>().having(
              (e) => e.kind,
              'kind',
              EpubErrorKind.unsafePath,
            ),
          ),
          reason: badPath,
        );
      }
      expect(
        resolveEpubPath('OEBPS/text/ch1.xhtml', '../images/station.png'),
        'OEBPS/images/station.png',
      );
      expect(
        resolveEpubPath('OEBPS/text/ch1.xhtml', '../../../etc/passwd'),
        isNull,
      );
      expect(
        resolveEpubPath('OEBPS/text/ch1.xhtml', 'https://evil.test/x'),
        isNull,
      );
    });

    test('rejects DTD/entity expansion attacks and encrypted entries', () {
      const entityBomb = '''<?xml version="1.0"?>
<!DOCTYPE lolz [ <!ENTITY lol "lol"> ]>
<package/>''';
      final epub = _buildSampleEpub(injectIntoOpf: entityBomb);
      expect(
        () => EpubBook.parseBytes(epub),
        throwsA(
          isA<EpubException>().having(
            (e) => e.kind,
            'kind',
            EpubErrorKind.entityAttack,
          ),
        ),
      );

      final encryptedZip = _buildZip({
        'a.txt': Uint8List.fromList([1, 2, 3]),
      }, gpFlagOverride: 0x1);
      expect(
        () => EpubArchive.open(encryptedZip),
        throwsA(
          isA<EpubException>().having(
            (e) => e.kind,
            'kind',
            EpubErrorKind.encrypted,
          ),
        ),
      );
    });

    test('blocks honest and forged-header compression ratio zip bombs', () {
      final hugeRepetitive = Uint8List.fromList(List.filled(200 * 1024, 65));
      final honestBomb = _buildZip(
        {'bomb.xhtml': hugeRepetitive},
        deflate: {'bomb.xhtml'},
      );
      expect(
        () => EpubArchive.open(honestBomb),
        throwsA(
          isA<EpubException>().having(
            (e) => e.kind,
            'kind',
            EpubErrorKind.zipBomb,
          ),
        ),
      );

      final forgedBomb = _buildZip(
        {'bomb.xhtml': hugeRepetitive},
        deflate: {'bomb.xhtml'},
        reportedUncompressed: (_, _) => 64,
      );
      final archive = EpubArchive.open(forgedBomb);
      expect(
        () => archive.readBytes('bomb.xhtml'),
        throwsA(
          isA<EpubException>().having(
            (e) => e.kind,
            'kind',
            EpubErrorKind.zipBomb,
          ),
        ),
      );
    });

    test(
      'enforces archive size, entry count, and uncompressed entry limits',
      () {
        final many = {
          for (var i = 0; i < 6; i++) 'f$i.txt': Uint8List.fromList([i]),
        };
        final zip = _buildZip(many);
        expect(
          () => EpubArchive.open(zip, maxEntries: 5),
          throwsA(
            isA<EpubException>().having(
              (e) => e.kind,
              'kind',
              EpubErrorKind.tooManyEntries,
            ),
          ),
        );
        expect(
          () => EpubArchive.open(zip, maxArchiveBytes: 24),
          throwsA(
            isA<EpubException>().having(
              (e) => e.kind,
              'kind',
              EpubErrorKind.tooLarge,
            ),
          ),
        );
        expect(
          () => EpubArchive.open(
            _buildZip({'big.txt': Uint8List(64)}),
            maxEntryBytes: 32,
          ),
          throwsA(
            isA<EpubException>().having(
              (e) => e.kind,
              'kind',
              EpubErrorKind.entryTooLarge,
            ),
          ),
        );
      },
    );
  });

  group('EpubBook parsing', () {
    test(
      'parses EPUB3 TOC anchors, ruby furigana, <br> verses, and images',
      () {
        final bytes = _buildSampleEpub();
        final book = EpubBook.parseBytes(bytes);

        expect(book.title, '星灯旅馆夜行记');
        expect(book.author, '森野灯');
        expect(book.chapters, hasLength(3));
        expect(book.toc.map((e) => e.title), [
          '序章',
          '第一章',
          '幕间',
          '深处锚点段落',
          '后记',
          '番外',
        ]);

        final prologue = book.chapters[0];
        final rubyBlock = prologue.blocks[1];
        expect(rubyBlock.plainText, '窗外的星灯轻轻摇晃，夜风穿过玻璃廊道。');
        expect(rubyBlock.accessibleText, contains('星灯（ほしあかり）'));
        expect(rubyBlock.accessibleText, isNot(contains('（ほしあかり）（')));
        expect(rubyBlock.spans.any((s) => s.ruby == 'ほしあかり'), isTrue);

        final verseBlock = prologue.blocks[2];
        expect(verseBlock.plainText, '第一行短诗\n第二行余韵\n第三行晨光');

        final imageBlock = prologue.blocks[3];
        expect(imageBlock.kind, EpubBlockKind.image);
        expect(imageBlock.imagePath, 'OEBPS/images/station.png');
        expect(book.readImageBytes(imageBlock.imagePath), _onePixelPng);

        final deepToc = book.toc.firstWhere((e) => e.fragment == 'deep');
        expect(deepToc.chapterIndex, 1);
        expect(
          book.chapters[1].blocks[deepToc.blockIndex].plainText,
          contains('【锚点目标】'),
        );

        final extraToc = book.toc.firstWhere((e) => e.fragment == 'extra');
        expect(extraToc.chapterIndex, 2);
        expect(
          book.chapters[2].blocks[extraToc.blockIndex].plainText,
          contains('番外'),
        );
      },
    );

    test('falls back cleanly to EPUB2 NCX TOC with anchors', () {
      final book = EpubBook.parseBytes(_buildSampleEpub(useNcx: true));
      expect(book.toc.map((e) => e.title), ['序章', '第一章', '后记']);
      expect(book.toc[1].chapterIndex, 1);
      expect(book.toc[1].blockIndex, greaterThan(0));
    });
  });

  group('EpubHistoryStore', () {
    test('stores per-digest paragraph positions capped at 32 books', () async {
      final store = EpubHistoryStore();
      for (var i = 0; i < 36; i++) {
        final digest = i.toRadixString(16).padLeft(64, '0');
        await store.savePosition(
          digest: digest,
          chapterIndex: i % 3,
          blockIndex: i,
          title: 'Book $i',
        );
      }
      final all = await store.loadAll();
      expect(all, hasLength(32));
      final newest = 35.toRadixString(16).padLeft(64, '0');
      final evicted = 0.toRadixString(16).padLeft(64, '0');
      expect((await store.loadPosition(newest))?.blockIndex, 35);
      expect(await store.loadPosition(evicted), isNull);

      await store.clearBook(newest);
      expect(await store.loadPosition(newest), isNull);
    });
  });

  group('EpubReaderScreen UI', () {
    testWidgets(
      'supports TOC anchor jump, filter clear return, rapid-tap guards, and keyboard scroll',
      (t) async {
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = const Size(390, 844);
        addTearDown(t.view.reset);

        final epub = _buildSampleEpub();
        final store = EpubHistoryStore();

        await t.pumpWidget(
          _host(EpubReaderScreen(initialBytes: epub, historyStore: store)),
        );
        await t.pumpAndSettle();

        // Starts at chapter 0: ruby base + furigana + <br> verse + image visible.
        expect(find.text('星灯'), findsOneWidget);
        expect(find.text('ほしあかり'), findsOneWidget);
        expect(find.text('晨汐车站插图'), findsOneWidget);
        expect(
          t
              .widget<NouveauButton>(
                find.byKey(const ValueKey('epub_prev_chapter')),
              )
              .onPressed,
          isNull,
        );

        // Rapid-tap Next chapter past end never goes out of bounds.
        final nextBtn = find.byKey(const ValueKey('epub_next_chapter'));
        await t.tap(nextBtn);
        await t.tap(nextBtn);
        await t.tap(nextBtn);
        await t.tap(nextBtn);
        await t.pumpAndSettle();
        expect(find.text('TOC (3/3)'), findsNothing);
        expect(find.text('目录（3/3）'), findsOneWidget);
        expect(t.widget<NouveauButton>(nextBtn).onPressed, isNull);

        // Open TOC, filter to anchor, clear filter, then select anchor.
        await t.tap(find.byTooltip('目录'));
        await t.pumpAndSettle();
        final searchInput = find.descendant(
          of: find.byKey(const ValueKey('epub_toc_search')),
          matching: find.byType(TextField),
        );
        await t.enterText(searchInput, '深处');
        await t.pumpAndSettle();
        expect(find.text('深处锚点段落'), findsOneWidget);
        expect(find.text('序章'), findsNothing);

        await t.tap(find.byTooltip('清空筛选'));
        await t.pumpAndSettle();
        expect(find.text('序章'), findsOneWidget);
        expect(find.text('后记'), findsWidgets);

        await t.tap(find.text('深处锚点段落'));
        await t.pumpAndSettle();
        expect(find.text('目录（2/3）'), findsOneWidget);
        expect(find.textContaining('【锚点目标】'), findsOneWidget);

        // Keyboard PageUp scrolls the chapter body.
        final bodyScroll = t.state<ScrollableState>(
          find.byType(Scrollable).first,
        );
        final before = bodyScroll.position.pixels;
        await t.sendKeyDownEvent(LogicalKeyboardKey.pageUp);
        await t.sendKeyUpEvent(LogicalKeyboardKey.pageUp);
        await t.pumpAndSettle();
        expect(bodyScroll.position.pixels, lessThanOrEqualTo(before));

        expect(t.takeException(), isNull);
      },
    );

    testWidgets(
      'resumes exact paragraph across reopen, rotation, and 2x narrow 320px Chinese layout',
      (t) async {
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = const Size(390, 844);
        addTearDown(t.view.reset);

        final epub = _buildSampleEpub();
        final digest = EpubArchive.open(epub).digest;
        final store = EpubHistoryStore();
        await store.savePosition(
          digest: digest,
          chapterIndex: 1,
          blockIndex: 14,
          title: '星灯旅馆夜行记',
        );

        await t.pumpWidget(
          _host(
            EpubReaderScreen(initialBytes: epub, historyStore: store),
            appKey: const ValueKey('portrait'),
          ),
        );
        await t.pumpAndSettle();
        expect(find.text('目录（2/3）'), findsOneWidget);
        expect(find.textContaining('【锚点目标】'), findsOneWidget);

        // Rotate to landscape.
        t.view.physicalSize = const Size(844, 390);
        await t.pumpAndSettle();
        expect(find.textContaining('【锚点目标】'), findsOneWidget);

        // Narrow 320px with 2x system text scaling.
        t.view.physicalSize = const Size(320, 568);
        await t.pumpWidget(
          _host(
            EpubReaderScreen(initialBytes: epub, historyStore: store),
            appKey: const ValueKey('narrow-2x'),
            textScale: 2.0,
          ),
        );
        await t.pumpAndSettle();
        expect(find.textContaining('【锚点目标】'), findsOneWidget);

        // Clear progress requires confirmation.
        await t.tap(find.byTooltip('清除续读记录'));
        await t.pumpAndSettle();
        expect(find.text('清除阅读进度？'), findsOneWidget);
        await t.tap(find.text('清除'));
        await t.pumpAndSettle();
        expect(await store.loadPosition(digest), isNull);
        expect(t.takeException(), isNull);
      },
    );
  });
}
