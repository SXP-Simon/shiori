import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/data/reading/opds_client.dart';
import 'package:shiori/data/reading/opds_store.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/ui/reading/epub_reader_screen.dart';
import 'package:shiori/ui/reading/opds_screen.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'support/credential_fixture.dart';
import 'support/shiori_fonts.dart';

Uint8List _buildZip(Map<String, Uint8List> files) {
  final localBuf = BytesBuilder(copy: false);
  final cdBuf = BytesBuilder(copy: false);
  var count = 0;

  for (final entry in files.entries) {
    final nameBytes = utf8.encode(entry.key);
    final raw = entry.value;
    final payload = Uint8List.fromList(ZLibCodec(raw: true).encode(raw));
    final localOffset = localBuf.length;

    final local = ByteData(30);
    local.setUint32(0, 0x04034b50, Endian.little);
    local.setUint16(4, 20, Endian.little);
    local.setUint16(6, 0x0800, Endian.little);
    local.setUint16(8, 8, Endian.little);
    local.setUint32(18, payload.length, Endian.little);
    local.setUint32(22, raw.length, Endian.little);
    local.setUint16(26, nameBytes.length, Endian.little);
    localBuf.add(local.buffer.asUint8List());
    localBuf.add(nameBytes);
    localBuf.add(payload);

    final cd = ByteData(46);
    cd.setUint32(0, 0x02014b50, Endian.little);
    cd.setUint16(4, 20, Endian.little);
    cd.setUint16(6, 20, Endian.little);
    cd.setUint16(8, 0x0800, Endian.little);
    cd.setUint16(10, 8, Endian.little);
    cd.setUint32(20, payload.length, Endian.little);
    cd.setUint32(24, raw.length, Endian.little);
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

Uint8List _sampleEpub() {
  const container = '''<?xml version="1.0" encoding="UTF-8"?>
<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
  <rootfiles>
    <rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/>
  </rootfiles>
</container>''';
  const opf = '''<?xml version="1.0" encoding="UTF-8"?>
<package version="3.0" xmlns="http://www.idpf.org/2007/opf">
  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
    <dc:title>星港漂流记 Vol.1</dc:title>
    <dc:creator>栞田 悠</dc:creator>
    <meta property="belongs-to-collection">星港漂流记</meta>
    <meta property="group-position">1</meta>
  </metadata>
  <manifest>
    <item id="ch1" href="ch1.xhtml" media-type="application/xhtml+xml"/>
    <item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>
  </manifest>
  <spine>
    <itemref idref="ch1"/>
  </spine>
</package>''';
  const nav = '''<?xml version="1.0" encoding="UTF-8"?>
<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops">
  <body><nav epub:type="toc"><ol><li><a href="ch1.xhtml">第一章 启程</a></li></ol></nav></body>
</html>''';
  const ch1 = '''<?xml version="1.0" encoding="UTF-8"?>
<html xmlns="http://www.w3.org/1999/xhtml">
  <head><title>第一章 启程</title></head>
  <body><h1>第一章 启程</h1><p>星光落在旧书店的玻璃穹顶上，OPDS 直传阅读器已准备就绪。</p></body>
</html>''';

  return _buildZip({
    'META-INF/container.xml': Uint8List.fromList(utf8.encode(container)),
    'OEBPS/content.opf': Uint8List.fromList(utf8.encode(opf)),
    'OEBPS/nav.xhtml': Uint8List.fromList(utf8.encode(nav)),
    'OEBPS/ch1.xhtml': Uint8List.fromList(utf8.encode(ch1)),
  });
}

const _sampleOpds1Xml = '''<?xml version="1.0" encoding="UTF-8"?>
<feed xmlns="http://www.w3.org/2005/Atom"
      xmlns:opds="http://opds-spec.org/2010/catalog"
      xmlns:calibre="http://calibre.kovidgoyal.net/2009/metadata"
      xmlns:dcterms="http://purl.org/dc/terms/">
  <id>urn:uuid:shiori-opds-root</id>
  <title>栞自建书库</title>
  <subtitle>OPDS 1.2 示例目录</subtitle>
  <link rel="search" type="application/opensearchdescription+xml" href="/opds/opensearch.xml"/>
  <link rel="next" type="application/atom+xml;profile=opds-catalog" href="/opds/catalog?page=2"/>
  <entry>
    <id>nav-novels</id>
    <title>轻小说分区</title>
    <link rel="subsection" type="application/atom+xml;profile=opds-catalog" href="/opds/novels"/>
  </entry>
  <entry>
    <id>book-1</id>
    <title>星港漂流记 Vol.1</title>
    <author><name>栞田 悠</name></author>
    <dcterms:publisher>新星社</dcterms:publisher>
    <summary><![CDATA[<p>跨越星海的<strong>轻小说</strong>旅途。</p>]]></summary>
    <calibre:series>星港漂流记</calibre:series>
    <calibre:series_index>1.0</calibre:series_index>
    <link rel="http://opds-spec.org/image/thumbnail" type="image/jpeg" href="/covers/1.jpg"/>
    <link rel="http://opds-spec.org/acquisition/open-access" type="application/epub+zip" href="/books/1.epub"/>
  </entry>
  <entry>
    <id>comic-2</id>
    <title>雾都侦探手记 #2</title>
    <author><name>白川 凛</name></author>
    <meta name="calibre:series" content="雾都侦探手记"/>
    <meta name="calibre:series_index" content="2"/>
    <link rel="http://opds-spec.org/acquisition" type="application/vnd.comicbook+zip" href="/books/2.cbz"/>
  </entry>
</feed>''';

const _sampleOpenSearchXml = '''<?xml version="1.0" encoding="UTF-8"?>
<OpenSearchDescription xmlns="http://a9.com/-/spec/opensearch/1.1/">
  <ShortName>Shiori OPDS</ShortName>
  <Url type="application/atom+xml;profile=opds-catalog" template="/opds/search?q={searchTerms}&amp;page={startPage?}"/>
</OpenSearchDescription>''';

const _sampleOpds2Json = '''{
  "metadata": {
    "title": "Shiori OPDS 2.0",
    "subtitle": "JSON Catalog"
  },
  "links": [
    {"rel": "self", "href": "/opds/v2/catalog", "type": "application/opds+json"},
    {"rel": "next", "href": "/opds/v2/catalog?page=2", "type": "application/opds+json"},
    {"rel": "search", "href": "/opds/v2/search?q={searchTerms}", "type": "application/opds+json", "templated": true}
  ],
  "navigation": [
    {"title": "All Series", "href": "/opds/v2/series", "type": "application/opds+json"}
  ],
  "publications": [
    {
      "metadata": {
        "identifier": "pub-101",
        "title": "月夜图书馆 第3卷",
        "author": [{"name": "青山 澪"}],
        "publisher": "星栞文库",
        "language": "zh-CN",
        "belongsTo": {
          "series": {"name": "月夜图书馆", "position": 3}
        }
      },
      "images": [
        {"href": "/covers/101.png", "type": "image/png"}
      ],
      "links": [
        {"rel": "http://opds-spec.org/acquisition/open-access", "href": "/books/101.epub", "type": "application/epub+zip"},
        {"rel": "http://opds-spec.org/acquisition", "href": "/books/101.cbz", "type": "application/x-cbz"}
      ]
    }
  ]
}''';

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
  });

  group('OpdsEndpoint validation', () {
    test('rejects remote HTTP unconditionally and gates LAN HTTP opt-in', () {
      expect(
        OpdsEndpoint.validate('http://example.com/opds').error,
        OpdsUrlError.remoteHttpNotAllowed,
      );
      expect(
        OpdsEndpoint.validate(
          'http://example.com/opds',
          allowLanHttp: true,
        ).error,
        OpdsUrlError.remoteHttpNotAllowed,
      );
      expect(
        OpdsEndpoint.validate('http://192.168.1.25:25600/opds').error,
        OpdsUrlError.lanHttpNotEnabled,
      );
      final lanOk = OpdsEndpoint.validate(
        'http://192.168.1.25:25600/opds/v1.2/catalog',
        allowLanHttp: true,
      );
      expect(lanOk.endpoint?.isLocalHttp, isTrue);
      expect(lanOk.endpoint?.originKey, 'http://192.168.1.25:25600');
      expect(
        OpdsEndpoint.validate('https://user:pass@books.example/opds').error,
        OpdsUrlError.credentialsInUrl,
      );
      expect(
        OpdsEndpoint.validate('https://books.example/opds#frag').error,
        OpdsUrlError.fragmentNotAllowed,
      );
      expect(
        OpdsEndpoint.validate('ftp://books.example/opds').error,
        OpdsUrlError.invalidScheme,
      );
    });
  });

  group('OPDS 1.2 & 2.0 parsing and security', () {
    test('parses OPDS 1.2 Atom XML with series, pagination and OpenSearch', () {
      final feed = OpdsClient.parseFeedBytes(
        Uint8List.fromList(utf8.encode(_sampleOpds1Xml)),
        baseUrl: 'https://books.example/opds/catalog',
        contentType: 'application/atom+xml;profile=opds-catalog',
      );
      expect(feed.format, OpdsFeedFormat.opds1);
      expect(feed.title, '栞自建书库');
      expect(feed.nextPageUrl, 'https://books.example/opds/catalog?page=2');
      expect(
        feed.openSearchDescriptionUrl,
        'https://books.example/opds/opensearch.xml',
      );
      expect(feed.entries, hasLength(3));
      expect(feed.entries[0].isNavigation, isTrue);
      expect(
        feed.entries[0].navigationUrl,
        'https://books.example/opds/novels',
      );
      expect(feed.entries[1].seriesName, '星港漂流记');
      expect(feed.entries[1].seriesIndex, 1.0);
      expect(feed.entries[1].seriesPositionLabel, '1');
      expect(
        feed.entries[1].epubAcquisition?.href,
        'https://books.example/books/1.epub',
      );
      expect(feed.entries[1].summary, '跨越星海的 轻小说 旅途。');
      expect(feed.entries[2].seriesName, '雾都侦探手记');
      expect(feed.entries[2].seriesIndex, 2.0);
      expect(
        feed.entries[2].cbzAcquisition?.href,
        'https://books.example/books/2.cbz',
      );

      final template = OpdsClient.parseOpenSearchTemplate(
        Uint8List.fromList(utf8.encode(_sampleOpenSearchXml)),
        baseUrl: 'https://books.example/opds/opensearch.xml',
      );
      expect(template, isNotNull);
      expect(
        substituteOpenSearchTemplate(template!, '星港 漂流'),
        'https://books.example/opds/search?q=%E6%98%9F%E6%B8%AF+%E6%BC%82%E6%B5%81',
      );
    });

    test('parses OPDS 2.0 JSON with belongsTo.series and templated search', () {
      final feed = OpdsClient.parseFeedBytes(
        Uint8List.fromList(utf8.encode(_sampleOpds2Json)),
        baseUrl: 'https://books.example/opds/v2/catalog',
        contentType: 'application/opds+json',
      );
      expect(feed.format, OpdsFeedFormat.opds2);
      expect(feed.nextPageUrl, 'https://books.example/opds/v2/catalog?page=2');
      expect(
        feed.buildSearchUrl('月夜'),
        'https://books.example/opds/v2/search?q=%E6%9C%88%E5%A4%9C',
      );
      expect(feed.entries, hasLength(2));
      expect(feed.entries[0].isNavigation, isTrue);
      final pub = feed.entries[1];
      expect(pub.seriesName, '月夜图书馆');
      expect(pub.seriesIndex, 3);
      expect(pub.authors, ['青山 澪']);
      expect(pub.coverUrl, 'https://books.example/covers/101.png');
      expect(pub.epubAcquisition?.href, 'https://books.example/books/101.epub');
      expect(pub.cbzAcquisition?.href, 'https://books.example/books/101.cbz');
    });

    test('rejects DTD, entity bombs, null bytes, and unknown XML entities', () {
      const bombs = [
        '<?xml version="1.0"?><!DOCTYPE feed [<!ENTITY lol "lol">]><feed><title>&lol;</title></feed>',
        '<!entity x "boom"><feed><title>ok</title></feed>',
        '<feed><title>&custom;</title></feed>',
        '<feed>\u0000<title>bad</title></feed>',
      ];
      for (final bomb in bombs) {
        expect(
          () => OpdsClient.parseFeedBytes(
            Uint8List.fromList(utf8.encode(bomb)),
            baseUrl: 'https://books.example/opds',
          ),
          throwsA(
            isA<OpdsException>().having(
              (e) => e.kind,
              'kind',
              OpdsErrorKind.unsafeXml,
            ),
          ),
        );
      }
    });

    test('blocks 302 redirect when Authorization header is attached', () async {
      final seen = <http.BaseRequest>[];
      final mock = MockClient((request) async {
        seen.add(request);
        expect(request.followRedirects, isFalse);
        expect(request.headers['Authorization'], startsWith('Basic '));
        return http.Response(
          '',
          302,
          headers: {'location': 'https://evil.example/steal'},
        );
      });
      final client = OpdsClient(
        endpoint: OpdsEndpoint.parse('https://books.example/opds'),
        auth: const OpdsAuth.basic(username: 'reader', password: 'secret'),
        httpClient: mock,
      );
      addTearDown(client.close);

      await expectLater(
        client.fetchFeed(),
        throwsA(
          isA<OpdsException>().having(
            (e) => e.kind,
            'kind',
            OpdsErrorKind.redirectBlocked,
          ),
        ),
      );
      expect(seen, hasLength(1));
    });

    test('enforces byte cap and cancellation on book downloads', () async {
      final mockLarge = MockClient((_) async {
        return http.Response.bytes(
          Uint8List(128),
          200,
          headers: {'content-length': '128'},
        );
      });
      final client = OpdsClient(
        endpoint: OpdsEndpoint.parse('https://books.example/opds'),
        httpClient: mockLarge,
        maxBookBytes: 64,
      );
      addTearDown(client.close);

      await expectLater(
        client.downloadBook('https://books.example/books/big.epub'),
        throwsA(
          isA<OpdsException>().having(
            (e) => e.kind,
            'kind',
            OpdsErrorKind.responseTooLarge,
          ),
        ),
      );

      final streamController = StreamController<List<int>>();
      final mockStream = MockClient.streaming((request, body) async {
        return http.StreamedResponse(streamController.stream, 200);
      });
      final streamClient = OpdsClient(
        endpoint: OpdsEndpoint.parse('https://books.example/opds'),
        httpClient: mockStream,
      );
      addTearDown(streamClient.close);
      final token = OpdsCancelToken();
      final future = streamClient.downloadBook(
        'https://books.example/books/slow.epub',
        cancelToken: token,
      );
      streamController.add([1, 2, 3, 4]);
      token.cancel();
      await expectLater(
        future,
        throwsA(
          isA<OpdsException>().having(
            (e) => e.kind,
            'kind',
            OpdsErrorKind.cancelled,
          ),
        ),
      );
      await streamController.close();
    });
  });

  group('OpdsStore encryption and limits', () {
    test('isolates Basic/Bearer credentials and enforces 16/32 caps', () async {
      mockCredentials();
      final store = OpdsStore();

      final p1 = OpdsServerProfile(
        url: 'https://a.example/opds',
        originKey: 'https://a.example',
        name: 'Server A',
        authKind: OpdsAuthKind.basic,
      );
      final p2 = OpdsServerProfile(
        url: 'https://b.example/opds',
        originKey: 'https://b.example',
        name: 'Server B',
        authKind: OpdsAuthKind.bearer,
      );
      await store.saveServer(
        p1,
        const OpdsAuth.basic(username: 'alice', password: 'pw1'),
      );
      await store.saveServer(p2, const OpdsAuth.bearer('tok-2'));

      final loaded1 = await store.loadAuth(p1);
      expect(loaded1.kind, OpdsAuthKind.basic);
      expect(loaded1.username, 'alice');
      expect(loaded1.secret, 'pw1');

      final loaded2 = await store.loadAuth(p2);
      expect(loaded2.kind, OpdsAuthKind.bearer);
      expect(loaded2.secret, 'tok-2');

      // Ensure raw plaintext secret is NOT stored in SharedPreferences.
      final prefs = await SharedPreferences.getInstance();
      final dumped = prefs.getKeys().map((k) => '${prefs.get(k)}').join('\n');
      expect(dumped, isNot(contains('pw1')));
      expect(dumped, isNot(contains('tok-2')));

      // Fill beyond 16 servers and verify oldest evicted.
      for (var i = 0; i < 18; i++) {
        await store.saveServer(
          OpdsServerProfile(
            url: 'https://s$i.example/opds',
            originKey: 'https://s$i.example',
            name: 'S$i',
          ),
          const OpdsAuth.none(),
        );
      }
      expect(await store.loadServers(), hasLength(16));

      // Fill beyond 32 history records.
      for (var i = 0; i < 40; i++) {
        await store.recordOpened(
          serverUrl: p1.url,
          entry: OpdsEntry(id: 'e-$i', title: 'Book $i'),
          acquisition: OpdsAcquisition(
            href: 'https://a.example/b/$i.epub',
            mimeType: 'application/epub+zip',
            kind: OpdsMediaKind.epub,
          ),
        );
      }
      expect(await store.loadHistory(), hasLength(32));
    });
  });

  testWidgets(
    'OpdsLibraryScreen searches via OpenSearch and opens EPUB directly in EpubReaderScreen',
    (tester) async {
      await loadShioriFonts();
      mockCredentials();
      final epubBytes = _sampleEpub();
      final requestedUrls = <String>[];

      final mock = MockClient((request) async {
        final path = request.url.path;
        requestedUrls.add(request.url.toString());
        if (path == '/opds/catalog') {
          return http.Response.bytes(
            utf8.encode(_sampleOpds1Xml),
            200,
            headers: {
              'content-type': 'application/atom+xml;profile=opds-catalog',
            },
          );
        }
        if (path == '/opds/opensearch.xml') {
          return http.Response.bytes(
            utf8.encode(_sampleOpenSearchXml),
            200,
            headers: {'content-type': 'application/opensearchdescription+xml'},
          );
        }
        if (path == '/opds/search') {
          return http.Response.bytes(
            utf8.encode(_sampleOpds1Xml),
            200,
            headers: {
              'content-type': 'application/atom+xml;profile=opds-catalog',
            },
          );
        }
        if (path == '/books/1.epub') {
          return http.Response.bytes(
            epubBytes,
            200,
            headers: {'content-type': 'application/epub+zip'},
          );
        }
        return http.Response('not found', 404);
      });

      final store = OpdsStore();
      await store.saveServer(
        const OpdsServerProfile(
          url: 'https://books.example/opds/catalog',
          originKey: 'https://books.example',
          name: '栞自建书库',
        ),
        const OpdsAuth.none(),
      );

      await tester.pumpWidget(
        MaterialApp(
          locale: AppLanguage.zh.locale,
          localizationsDelegates: AppLanguage.localizationsDelegates,
          supportedLocales: AppLanguage.supportedLocales,
          theme: buildNouveauTheme(BotanicalPalette.celadon, Brightness.light),
          home: OpdsLibraryScreen(
            store: store,
            clientFactory: (endpoint, auth) =>
                OpdsClient(endpoint: endpoint, auth: auth, httpClient: mock),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('星港漂流记 Vol.1'), findsOneWidget);
      expect(find.text('星港漂流记 #1'), findsOneWidget);

      await tester.enterText(find.byType(EditableText).first, '星港');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(requestedUrls.any((u) => u.contains('/opds/search?q=')), isTrue);

      await tester.tap(find.text('在应用内阅读').first);
      await tester.pumpAndSettle();

      expect(find.byType(EpubReaderScreen), findsOneWidget);
      expect(find.text('第一章 启程'), findsWidgets);
    },
  );
}
