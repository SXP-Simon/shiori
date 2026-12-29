import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart' show compute;
import 'package:flutter_test/flutter_test.dart';
import 'package:shiori/data/reading/epub_book.dart';

const _container = '''
<container xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
  <rootfiles>
    <rootfile full-path="OPS/book.opf" media-type="application/oebps-package+xml"/>
  </rootfiles>
</container>''';

String _html(String body) =>
    '<!DOCTYPE html><html xmlns="http://www.w3.org/1999/xhtml">'
    '<head><title>Metadata only</title></head><body>$body</body></html>';

Uint8List _book({
  String version = '3.0',
  String mime = 'application/epub+zip',
  String container = _container,
  String manifest =
      '<item id="ch" href="text/page.xhtml" media-type="application/xhtml+xml"/>',
  String spine = '<itemref idref="ch"/>',
  String? body,
  Map<String, String> files = const {},
}) {
  final archive = Archive()
    ..add(
      ArchiveFile.string('mimetype', mime)..compression = CompressionType.none,
    )
    ..add(ArchiveFile.string('META-INF/container.xml', container))
    ..add(
      ArchiveFile.string('OPS/book.opf', '''
      <p:package xmlns:p="http://www.idpf.org/2007/opf" version="$version">
      <p:metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
        <dc:title>夜 航</dc:title>
        <dc:creator>林海</dc:creator>
        <dc:creator>林海</dc:creator>
        <dc:creator>长帆</dc:creator>
      </p:metadata>
      <p:manifest>$manifest</p:manifest>
      <p:spine toc="ncx">$spine</p:spine>
      </p:package>'''),
    );
  if (body != null) {
    archive.add(ArchiveFile.string('OPS/text/page.xhtml', _html(body)));
  }
  for (final entry in files.entries) {
    archive.add(ArchiveFile.string(entry.key, entry.value));
  }
  return ZipEncoder().encodeBytes(archive);
}

void main() {
  test(
    'EPUB 3 follows the linear spine, splits anchored sections, and skips cover and nav',
    () async {
      final bytes = _book(
        manifest: '''
        <item id="extra" href="extra.xhtml" media-type="application/xhtml+xml"/>
        <item id="cover" href="cover.xhtml" media-type="application/xhtml+xml"/>
        <item id="nav" properties="nav" href="toc/toc.xhtml" media-type="application/xhtml+xml"/>
        <item id="end" href="text/end.xhtml" media-type="application/xhtml+xml"/>
        <item id="start" href="text/part%201.xhtml" media-type="application/xhtml+xml"/>
      ''',
        spine: '''
        <itemref idref="cover"/><itemref idref="nav"/>
        <itemref idref="start"/><itemref idref="extra" linear="no"/>
        <itemref idref="end"/>
      ''',
        files: {
          'OPS/text/end.xhtml': _html('<p>岸上灯亮了。</p>'),
          'OPS/toc/toc.xhtml': _html('''
          <nav epub:type="landmarks"><a href="../text/end.xhtml">错</a></nav>
          <nav epub:type="toc" xmlns:epub="http://www.idpf.org/2007/ops"><ol>
          <li><a href="../text/end.xhtml">归港</a></li>
          <li><a href="../text/part%201.xhtml#first"><span>出发</span><script>ignore</script></a>
          <ol><li><a href="../text/part%201.xhtml#%E9%9B%A8">夜雨</a></li></ol></li>
          </ol></nav>'''),
          'OPS/text/part 1.xhtml': _html('''
          <section id="first"><p>启程。</p></section>
          <a name="雨"/><p>海面有雨点。</p>'''),
          'OPS/cover.xhtml': _html('<img src="cover.jpg" alt="Cover"/>'),
        },
      );
      final book = await compute(parseEpub, bytes);
      expect(book.title, '夜 航');
      expect(book.author, '林海 · 长帆');
      expect(book.sections.map((s) => s.title), ['出发', '夜雨', '归港']);
      expect(book.sections.expand((s) => s.paragraphs), [
        '启程。',
        '海面有雨点。',
        '岸上灯亮了。',
      ]);
      expect(() => book.sections.clear(), throwsUnsupportedError);
      expect(
        () => book.sections.first.paragraphs.clear(),
        throwsUnsupportedError,
      );
    },
  );

  test('keeps non-linear text separate without changing the reading order', () {
    final book = parseEpub(
      _book(
        manifest: '''
          <item id="nav" properties="nav" href="toc.xhtml" media-type="application/xhtml+xml"/>
          <item id="ch" href="text/page.xhtml" media-type="application/xhtml+xml"/>
          <item id="end" href="end.xhtml" media-type="application/xhtml+xml"/>
          <item id="notes" href="notes.xhtml" media-type="application/xhtml+xml"/>
          <item id="missing" href="unknown.xhtml" media-type="application/xhtml+xml"/>
          <item id="broken" href="broken.xhtml" media-type="application/xhtml+xml"/>
          <item id="remote" href="https://example.org/text.xhtml" media-type="application/xhtml+xml"/>''',
        spine: '''
          <itemref idref="end" linear="no"/><itemref idref="ch"/>
          <itemref idref="missing" linear="no"/><itemref idref="broken" linear="no"/>
          <itemref idref="remote" linear="no"/><itemref idref="notes" linear="no"/>
          <itemref idref="end"/>''',
        body: '<h1>出发</h1><p>离港。</p>',
        files: {
          'OPS/toc.xhtml': _html('''
            <nav role="doc-toc">
              <a href="text/page.xhtml">第一章</a>
              <a href="notes.xhtml#甲">地图说明</a>
              <a href="notes.xhtml#乙">后记</a>
              <a href="end.xhtml">第二章</a>
            </nav>'''),
          'OPS/end.xhtml': _html('<p>归港。</p>'),
          'OPS/notes.xhtml': _html('<p id="甲">山。</p><p id="乙">海。</p>'),
          'OPS/broken.xhtml': '<html><broken>',
        },
      ),
    );
    expect(book.sections.map((s) => s.title), ['第一章', '第二章']);
    expect(book.supplements.map((s) => s.title), ['地图说明', '后记']);
    expect(book.supplements.expand((s) => s.paragraphs), ['山。', '海。']);
    expect(() => book.supplements.clear(), throwsUnsupportedError);
  });

  test(
    'can read a misplaced non-linear story when the spine has no other text',
    () {
      final book = parseEpub(
        _book(spine: '<itemref idref="ch" linear="no"/>', body: '<p>唯一一章。</p>'),
      );
      expect(book.sections.single.paragraphs, ['唯一一章。']);
      expect(book.supplements, isEmpty);
    },
  );

  test('EPUB 2 uses NCX labels for nested points and internal anchors', () {
    final bytes = _book(
      version: '2.0',
      manifest: '''
      <item id="ncx" href="toc.ncx" media-type="application/x-dtbncx+xml"/>
      <item id="ch" href="text/page.xhtml" media-type="application/xhtml+xml"/>''',
      body: '<p>Setting out</p><h2 xml:id="part2">A storm</h2><p>Rain</p>',
      files: {
        'OPS/toc.ncx': '''
        <ncx><navMap><navPoint><navLabel><text>Beginning</text></navLabel>
          <content src="text/page.xhtml"/>
          <navPoint><navLabel><text>At sea</text></navLabel>
          <content src="text/page.xhtml#part2"/></navPoint>
        </navPoint></navMap></ncx>''',
      },
    );
    final sections = parseEpub(bytes).sections;
    expect(sections.map((s) => s.title), ['Beginning', 'At sea']);
    expect(sections.last.paragraphs, ['A storm', 'Rain']);
  });

  test(
    'keeps readable text without loading markup, hidden content or remote resources',
    () {
      final book = parseEpub(
        _book(
          body: '''
      <h1>  夜空 </h1>
      <p>在<ruby>海<rp>(</rp><rt>うみ</rt><rp>)</rp></ruby>上 <em>看</em>星。<br/>🌊</p>
      <p>A&nbsp; &amp; B <a href="https://example.org/">Link</a></p>
      <div><![CDATA[<one>]]></div>
      <script>invisible</script><style>more</style>
      <aside hidden="hidden">hidden</aside><span aria-hidden="true">skip</span>
      <iframe src="https://example.org/">skip</iframe>
      <img src="file:///tmp/image.jpg"/><svg><text>skip</text></svg>
      <nav>navigation</nav><object>skip</object>''',
        ),
      );
      final section = book.sections.single;
      expect(section.title, '夜空');
      expect(section.paragraphs, [
        '夜空',
        '在海上 看星。',
        '🌊',
        'A & B Link',
        '<one>',
      ]);
    },
  );

  test('keeps ruby base text together in the contents, heading and body', () {
    const station = '''
      <x:ruby xmlns:x="http://www.w3.org/1999/xhtml">
        <x:rb>東</x:rb>
        <x:rt>とう</x:rt>
        <x:rb>京</x:rb>
        <x:rt>きょう</x:rt>
      </x:ruby>駅''';
    final section = parseEpub(
      _book(
        manifest:
            '<item id="ch" properties="nav" href="text/page.xhtml" media-type="application/xhtml+xml"/>',
        body:
            '''
          <nav role="doc-toc"><a href="#station">$station</a></nav>
          <h1 id="station">$station</h1>
          <p>$stationを出た。</p>''',
      ),
    ).sections.single;
    expect(section.title, '東京駅');
    expect(section.paragraphs, ['東京駅', '東京駅を出た。']);
  });

  test('skips ruby annotations without merging words or halfwidth text', () {
    final section = parseEpub(
      _book(
        body: '''
        <p>届先は<ruby><rb>白波</rb><rtc><rt>しらなみ</rt></rtc><rtc>白浪</rtc></ruby>町。</p>
        <p>At <ruby>New York<rt>ニューヨーク</rt></ruby> City.</p>
        <p>半角 <ruby><rb>ｶﾀｶﾅ</rb> <rt>片仮名</rt></ruby> ABC</p>''',
      ),
    ).sections.single;
    expect(section.paragraphs, ['届先は白波町。', 'At New York City.', '半角 ｶﾀｶﾅ ABC']);
  });

  test('preserves verse lines and indentation only inside pre', () {
    final section = parseEpub(
      _book(
        body:
            '<p>第一行\n  第二行</p>'
            '<pre><code>　潮来。\r\n  <span>风起。</span>\n\n'
            '<script>hidden</script>月落。<br/>　船归。\u202e</code></pre>'
            '<p>At\n  sea.</p>',
      ),
    ).sections.single;
    expect(section.paragraphs, [
      '第一行 第二行',
      '　潮来。\n  风起。\n\n月落。\n　船归。',
      'At sea.',
    ]);
    expect(
      () => parseEpub(_book(body: '<pre>　 \n<br/> \r\n</pre>')),
      throwsA(EpubFailure.noText),
    );
  });

  test(
    'long preformatted text keeps paragraph limits and whole characters',
    () {
      final line = '星' * 2046;
      final parts = parseEpub(
        _book(body: '<pre>$line\n🌙  海。</pre>'),
      ).sections.single.paragraphs;
      expect(parts, ['$line\n', '🌙  海。']);
    },
  );

  test('a later heading does not jump ahead of the opening paragraph', () {
    final section = parseEpub(
      _book(body: '<p>海边的邮局。</p><h2>第九封来信</h2><p>猫来了。</p>'),
    ).sections.single;
    expect(section.title, isEmpty);
    expect(section.paragraphs, ['海边的邮局。', '第九封来信', '猫来了。']);
  });

  test(
    'multi-line headings match their TOC labels but body lines stay separate',
    () {
      const body = '<h1>第一巻<em><br/>雨上がり</em></h1><p>海辺。<br/>船。</p>';
      for (final source in [
        _book(body: body),
        _book(
          manifest: '''
          <item id="nav" properties="nav" href="toc.xhtml" media-type="application/xhtml+xml"/>
          <item id="ch" href="text/page.xhtml" media-type="application/xhtml+xml"/>''',
          files: {
            'OPS/toc.xhtml': _html(
              '''
          <nav role="doc-toc"><a href="text/page.xhtml">第一巻<br/>雨上がり</a></nav>''',
            ),
          },
          body: body,
        ),
        _book(
          version: '2.0',
          manifest: '''
          <item id="ncx" href="toc.ncx" media-type="application/x-dtbncx+xml"/>
          <item id="ch" href="text/page.xhtml" media-type="application/xhtml+xml"/>''',
          files: {
            'OPS/toc.ncx': '''
          <ncx><navMap><navPoint><navLabel><text>第一巻 雨上がり</text></navLabel>
          <content src="text/page.xhtml"/></navPoint></navMap></ncx>''',
          },
          body: body,
        ),
      ]) {
        final section = parseEpub(source).sections.single;
        expect(section.title, '第一巻 雨上がり');
        expect(section.paragraphs, [section.title, '海辺。', '船。']);
      }
    },
  );

  test('keeps book text sharing a spine document with its navigation', () {
    final book = parseEpub(
      _book(
        manifest:
            '<item id="ch" properties="nav" href="text/page.xhtml" media-type="application/xhtml+xml"/>',
        body: '''
          <nav role="doc-toc"><h2>目录</h2>
            <a href="#start">离岸</a>
            <a href="#end">归来</a>
          </nav>
          <p id="start">我们走了。</p>
          <p id="end">我们回来了。</p>''',
      ),
    );
    expect(book.sections.map((s) => s.title), ['离岸', '归来']);
    expect(book.sections.expand((s) => s.paragraphs), ['我们走了。', '我们回来了。']);
  });

  test('falls back to headings when optional navigation is malformed', () {
    final book = parseEpub(
      _book(
        manifest: '''
        <item id="toc" properties="nav" href="toc.xhtml" media-type="application/xhtml+xml"/>
        <item id="ch" href="text/page.xhtml" media-type="application/xhtml+xml"/>''',
        spine: '<itemref idref="toc"/><itemref idref="ch"/>',
        files: {'OPS/toc.xhtml': '<html><body>'},
        body: '<h2>Out to sea</h2><p>Stars</p>',
      ),
    );
    expect(book.sections.single.title, 'Out to sea');
  });

  test('a misplaced declaration in optional navigation cannot mask limits', () {
    for (final (tail, failure) in [
      ('<br/>' * 32000, EpubFailure.tooLarge),
      ('<!DOCTYPE html []>', EpubFailure.unsupported),
    ]) {
      final bytes = _book(
        manifest: '''
          <item id="toc" properties="nav" href="toc.xhtml" media-type="application/xhtml+xml"/>
          <item id="ch" href="text/page.xhtml" media-type="application/xhtml+xml"/>''',
        files: {'OPS/toc.xhtml': _html('<?xml version="1.0"?>$tail')},
        body: '<p>Out to sea</p>',
      );
      expect(() => parseEpub(bytes), throwsA(failure));
    }
  });

  test(
    'splits a long unbroken paragraph without damaging a surrogate pair',
    () {
      final text = '${'x' * 2047}🌙${'y' * 3210}';
      final parts = parseEpub(
        _book(body: '<p>$text</p>'),
      ).sections.single.paragraphs;
      expect(parts.first, 'x' * 2047);
      expect(parts[1], startsWith('🌙'));
      expect(parts.join(), text);
    },
  );

  test('keeps mixed text and CDATA in order under prefixed elements', () {
    final book = parseEpub(
      _book(
        manifest: '''
          <item id="toc" properties="nav" href="toc.xhtml" media-type="application/xhtml+xml"/>
          <item id="ch" href="text/page.xhtml" media-type="application/xhtml+xml"/>''',
        files: {
          'OPS/toc.xhtml': _html('''
            <nav xmlns:epub="http://www.idpf.org/2007/ops" epub:type="toc">
              <a href="text/page.xhtml#pier">第<![CDATA[一]]>章</a>
            </nav>'''),
        },
        body: '''
          <x:p xmlns:x="http://www.w3.org/1999/xhtml" xml:id="pier">桟橋<!--忽略--><?pi ignored?>から<x:i/>海<![CDATA[<波>&]]>へ。</x:p>''',
      ),
    );
    expect(book.sections.single.title, '第一章');
    expect(book.sections.single.paragraphs, ['桟橋から海<波>&へ。']);
  });

  test('resolves Unicode paths and anchors with a single percent decoding', () {
    for (final (href, file) in [
      ('海边.xhtml', '海边.xhtml'),
      ('巻一/第１話.xhtml', '巻一/第１話.xhtml'),
      ('übersicht.xhtml', 'übersicht.xhtml'),
      ('海边%2002.xhtml', '海边 02.xhtml'),
      ('%E6%B5%B7%E8%BE%B9%2002.xhtml', '海边 02.xhtml'),
      ('星%2520雨.xhtml', '星%20雨.xhtml'),
    ]) {
      final book = parseEpub(
        _book(
          manifest: '''
          <item id="toc" properties="nav" href="目录.xhtml" media-type="application/xhtml+xml"/>
          <item id="ch" href="$href" media-type="application/xhtml+xml"/>''',
          files: {
            'OPS/目录.xhtml': _html('''
              <nav role="doc-toc">
                <a href="$href#第壹章">出发</a>
                <a href="$href#第%E4%BA%8C章">到达</a>
              </nav>'''),
            'OPS/$file': _html('<p id="第壹章">开船。</p><p id="第二章">靠岸。</p>'),
          },
        ),
      );
      expect(book.sections.map((s) => s.title), ['出发', '到达'], reason: href);
      expect(book.sections.last.paragraphs, ['靠岸。'], reason: href);
    }
  });

  test('only resolves manifest paths inside this archive', () {
    for (final href in [
      '/text/page.xhtml',
      '../../OPS/text/page.xhtml',
      '%2e%2e/%2e%2e/OPS/text/page.xhtml',
      'text%2fpage.xhtml',
      'text%5Cpage.xhtml',
      'text/page.xhtml?q=1',
      'text/page%0.xhtml',
      '海边%zz.xhtml',
      '海边%2Fpage.xhtml',
      '海边%5Cpage.xhtml',
      '海边%00page.xhtml',
      '海边%3Apage.xhtml',
      '海边%ffpage.xhtml',
      'https://example.org/text/page.xhtml',
      'file:///text/page.xhtml',
    ]) {
      final bytes = _book(
        manifest:
            '<item id="ch" href="$href" media-type="application/xhtml+xml"/>',
        body: 'unreachable',
        files: {
          'OPS/海边/page.xhtml': _html('unreachable'),
          'OPS/海边%zz.xhtml': _html('unreachable'),
        },
      );
      expect(
        () => parseEpub(bytes),
        throwsA(EpubFailure.invalid),
        reason: href,
      );
    }
  });

  test(
    'separates missing, damaged, encrypted, unsupported and image-only books',
    () {
      void failure(Uint8List bytes, EpubFailure reason) =>
          expect(() => parseEpub(bytes), throwsA(reason));
      failure(_book(), EpubFailure.invalid);
      failure(_book(body: '<broken>'), EpubFailure.invalid);
      failure(_book(body: '<?xml version="1.0"?>text'), EpubFailure.invalid);
      failure(_book(body: '<!DOCTYPE html>text'), EpubFailure.invalid);
      failure(_book(mime: 'text/plain'), EpubFailure.unsupported);
      failure(_book(version: '4.0'), EpubFailure.unsupported);
      failure(
        _book(files: {'META-INF/encryption.xml': 'protected'}),
        EpubFailure.encrypted,
      );
      failure(_book(body: '<img src="cover.jpg"/>'), EpubFailure.noText);
      failure(_book(body: '<h1> </h1>'), EpubFailure.noText);
      failure(
        _book(
          container: '<!DOCTYPE container [<!ENTITY name "hello">]>$_container',
        ),
        EpubFailure.unsupported,
      );
    },
  );

  test('caps the file, XML document bytes, nesting and event count', () {
    void tooLarge(Uint8List bytes) =>
        expect(() => parseEpub(bytes), throwsA(EpubFailure.tooLarge));
    tooLarge(Uint8List(maxEpubBytes + 1));
    tooLarge(_book(body: 'a' * (1 << 20)));
    tooLarge(
      _book(
        manifest: '''
          <item id="ch" href="text/page.xhtml" media-type="application/xhtml+xml"/>
          <item id="extra" href="notes.xhtml" media-type="application/xhtml+xml"/>''',
        spine: '<itemref idref="ch"/><itemref idref="extra" linear="no"/>',
        body: 'Main story.',
        files: {'OPS/notes.xhtml': _html('a' * (1 << 20))},
      ),
    );
    tooLarge(_book(body: '${'<div>' * 70}text${'</div>' * 70}'));
    tooLarge(_book(body: '<br/>' * 32010));
    tooLarge(_book(body: '<br class="break"/>' * 16000));
  });
}
