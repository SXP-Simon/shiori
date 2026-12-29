import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/data/reading/komga_client.dart';
import 'package:shiori/data/reading/komga_store.dart';
import 'package:shiori/data/reading/opds_client.dart';
import 'package:shiori/data/reading/opds_store.dart';
import 'package:shiori/data/reading/reading_title.dart';
import 'package:shiori/data/title_index.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/state/bangumi_session.dart';
import 'package:shiori/ui/reading/book_finder.dart';
import 'package:shiori/ui/reading/cbz_reader_screen.dart';
import 'package:shiori/ui/reading/epub_reader_screen.dart';
import 'package:shiori/ui/reading/komga_screen.dart';
import 'package:shiori/ui/reading/opds_screen.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'support/anilist_fixture.dart';
import 'support/credential_fixture.dart';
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
  <rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles>
</container>''';
  const opf = '''<?xml version="1.0" encoding="UTF-8"?>
<package version="3.0" xmlns="http://www.idpf.org/2007/opf">
  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>星港轻小说 Vol.1</dc:title></metadata>
  <manifest><item id="c1" href="c1.xhtml" media-type="application/xhtml+xml"/></manifest>
  <spine><itemref idref="c1"/></spine>
</package>''';
  const ch1 = '''<?xml version="1.0" encoding="UTF-8"?>
<html xmlns="http://www.w3.org/1999/xhtml"><head><title>序章</title></head><body><h1>序章</h1><p>来自 Komga 的轻小说正文。</p></body></html>''';
  return _buildZip({
    'META-INF/container.xml': Uint8List.fromList(utf8.encode(container)),
    'OEBPS/content.opf': Uint8List.fromList(utf8.encode(opf)),
    'OEBPS/c1.xhtml': Uint8List.fromList(utf8.encode(ch1)),
  });
}

Uint8List _sampleCbz() =>
    _buildZip({'001.png': _onePixelPng, '002.png': _onePixelPng});

Widget _app(
  Widget home, {
  AppLanguage language = AppLanguage.zh,
  double textScale = 1.0,
}) => MaterialApp(
  locale: language.locale,
  localizationsDelegates: AppLanguage.localizationsDelegates,
  supportedLocales: AppLanguage.supportedLocales,
  theme: buildNouveauTheme(BotanicalPalette.celadon, Brightness.light),
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(
      context,
    ).copyWith(textScaler: TextScaler.linear(textScale)),
    child: child!,
  ),
  home: home,
);

void main() {
  setUpAll(() {
    PackageInfo.setMockInitialValues(
      appName: 'Shiori',
      packageName: 'io.shiori.nouveau.shiori',
      version: '0.0.9',
      buildNumber: '1',
      buildSignature: '',
    );
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('Komga gates Read in Shiori strictly on FILE_DOWNLOAD', (
    tester,
  ) async {
    await loadShioriFonts();
    mockCredentials();
    final mock = MockClient((request) async {
      if (request.url.path == '/api/v1/series/s1/books') {
        return http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'content': [
                {
                  'id': 'b1',
                  'seriesId': 's1',
                  'name': 'Vol 1.cbz',
                  'number': 1,
                  'metadata': {'title': '雾都漫画 第1卷', 'number': '1'},
                  'media': {
                    'mediaProfile': 'DIVINA',
                    'mediaType': 'application/zip',
                    'pagesCount': 2,
                  },
                },
              ],
            }),
          ),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      return http.Response('not found', 404);
    });
    final origin = KomgaOrigin.parse('https://komga.example');
    final client = KomgaClient(
      origin: origin,
      apiKey: 'secret-key',
      httpClient: mock,
    );
    addTearDown(client.close);

    await tester.pumpWidget(
      _app(
        KomgaVolumesScreen(
          origin: origin,
          client: client,
          user: const KomgaUser(id: 'u1', roles: {'USER'}),
          series: const KomgaSeries(
            id: 's1',
            name: '雾都漫画',
            displayTitle: '雾都漫画',
            booksCount: 1,
          ),
          store: KomgaStore(),
          onOpenUrl: (_, _) async => true,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('雾都漫画 第1卷'), findsOneWidget);
    expect(find.text('在应用内阅读'), findsNothing);
    expect(find.text('下载原文件'), findsNothing);
    expect(find.text('网页阅读'), findsOneWidget);
  });

  testWidgets(
    'Komga streams EPUB into EpubReaderScreen and CBZ into CbzReaderScreen',
    (tester) async {
      await loadShioriFonts();
      mockCredentials();
      final epubBytes = _sampleEpub();
      final cbzBytes = _sampleCbz();
      final mock = MockClient((request) async {
        expect(request.followRedirects, isFalse);
        expect(request.headers['X-API-Key'], 'secret-key');
        if (request.url.path == '/api/v1/series/s1/books') {
          return http.Response.bytes(
            utf8.encode(
              jsonEncode({
                'content': [
                  {
                    'id': 'b-epub',
                    'seriesId': 's1',
                    'name': 'novel_01.epub',
                    'number': 1,
                    'metadata': {'title': '星港轻小说 第1卷', 'number': '1'},
                    'media': {
                      'mediaProfile': 'EPUB',
                      'mediaType': 'application/epub+zip',
                    },
                  },
                  {
                    'id': 'b-cbz',
                    'seriesId': 's1',
                    'name': 'comic_02.cbz',
                    'number': 2,
                    'metadata': {'title': '雾都漫画 第2卷', 'number': '2'},
                    'media': {
                      'mediaProfile': 'DIVINA',
                      'mediaType': 'application/vnd.comicbook+zip',
                      'pagesCount': 2,
                    },
                  },
                ],
              }),
            ),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path == '/api/v1/books/b-epub/file') {
          return http.Response.bytes(
            epubBytes,
            200,
            headers: {'content-type': 'application/epub+zip'},
          );
        }
        if (request.url.path == '/api/v1/books/b-cbz/file') {
          return http.Response.bytes(
            cbzBytes,
            200,
            headers: {'content-type': 'application/vnd.comicbook+zip'},
          );
        }
        return http.Response('not found', 404);
      });
      final origin = KomgaOrigin.parse('https://komga.example');
      final client = KomgaClient(
        origin: origin,
        apiKey: 'secret-key',
        httpClient: mock,
      );
      addTearDown(client.close);

      await tester.pumpWidget(
        _app(
          KomgaVolumesScreen(
            origin: origin,
            client: client,
            user: const KomgaUser(id: 'u1', roles: {'USER', 'FILE_DOWNLOAD'}),
            series: const KomgaSeries(
              id: 's1',
              name: '混合系列',
              displayTitle: '混合系列',
              booksCount: 2,
            ),
            store: KomgaStore(),
            onOpenUrl: (_, _) async => true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('在应用内阅读').first);
      await tester.pumpAndSettle();
      expect(find.byType(EpubReaderScreen), findsOneWidget);
      expect(find.text('序章'), findsWidgets);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      await tester.tap(find.text('在应用内阅读').at(1));
      await tester.pumpAndSettle();
      expect(find.byType(CbzReaderScreen), findsOneWidget);
      expect(find.text('雾都漫画 第2卷'), findsWidgets);
    },
  );

  test('Komga download honors cancellation token', () async {
    final streamController = StreamController<List<int>>();
    final mock = MockClient.streaming((request, body) async {
      return http.StreamedResponse(streamController.stream, 200);
    });
    final client = KomgaClient(
      origin: KomgaOrigin.parse('https://komga.example'),
      apiKey: 'secret-key',
      httpClient: mock,
    );
    addTearDown(client.close);
    final token = KomgaCancelToken();
    final future = client.downloadBookBytes('b1', cancelToken: token);
    streamController.add([1, 2, 3]);
    token.cancel();
    await expectLater(
      future,
      throwsA(
        isA<KomgaException>().having(
          (e) => e.kind,
          'kind',
          KomgaErrorKind.cancelled,
        ),
      ),
    );
    await streamController.close();
  });

  testWidgets('OPDS streams CBZ directly into CbzReaderScreen', (tester) async {
    await loadShioriFonts();
    mockCredentials();
    final cbzBytes = _sampleCbz();
    final mock = MockClient((request) async {
      if (request.url.path == '/opds/catalog') {
        return http.Response.bytes(
          utf8.encode('''<?xml version="1.0" encoding="UTF-8"?>
<feed xmlns="http://www.w3.org/2005/Atom">
  <title>漫画目录</title>
  <entry>
    <id>c1</id>
    <title>雾都漫画 第1卷</title>
    <link rel="http://opds-spec.org/acquisition" type="application/vnd.comicbook+zip" href="/books/1.cbz"/>
  </entry>
</feed>'''),
          200,
          headers: {
            'content-type': 'application/atom+xml;profile=opds-catalog',
          },
        );
      }
      if (request.url.path == '/books/1.cbz') {
        return http.Response.bytes(
          cbzBytes,
          200,
          headers: {'content-type': 'application/vnd.comicbook+zip'},
        );
      }
      return http.Response('not found', 404);
    });

    final store = OpdsStore();
    await store.saveServer(
      const OpdsServerProfile(
        url: 'https://books.example/opds/catalog',
        originKey: 'https://books.example',
        name: '漫画目录',
      ),
      const OpdsAuth.none(),
    );

    await tester.pumpWidget(
      _app(
        OpdsLibraryScreen(
          store: store,
          clientFactory: (endpoint, auth) =>
              OpdsClient(endpoint: endpoint, auth: auth, httpClient: mock),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('在应用内阅读').first);
    await tester.pumpAndSettle();
    expect(find.byType(CbzReaderScreen), findsOneWidget);
    expect(find.text('雾都漫画 第1卷'), findsWidgets);
  });

  testWidgets(
    'BookFinderButton renders unified two-section hub cleanly at 320px @ 2.0x',
    (tester) async {
      await loadShioriFonts();
      final api = AniListFixture();
      final dio = Dio();
      addTearDown(() => dio.close(force: true));
      final app = AppController(
        anilist: api.client,
        bangumi: BangumiSession(client: BangumiClient(dio: dio)),
        titleIndex: TitleIndex(load: () async => ''),
      );
      addTearDown(app.dispose);
      await tester.runAsync(() => app.bootstrap(fetchRemote: false));

      tester.view.devicePixelRatio = 2.0;
      tester.view.physicalSize = const Size(640, 1480);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        _app(
          NouveauPage(
            body: Center(
              child: BookFinderButton(
                controller: app,
                title: const ReadingTitle(
                  name: '星港漂流记',
                  names: ['星港漂流记'],
                  format: ReadingFormat.manga,
                  bangumiId: 42,
                ),
              ),
            ),
          ),
          textScale: 2.0,
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byType(BookFinderButton));
      await tester.pumpAndSettle();

      expect(find.text('自备书库与本机阅读'), findsOneWidget);
      expect(find.text('跨站书目与正版试读'), findsOneWidget);
      expect(find.text('OPDS 通用书库'), findsOneWidget);
      expect(find.text('Komga 自建书库'), findsOneWidget);
      expect(find.text('本机 EPUB 轻小说'), findsOneWidget);
      expect(find.text('本机 CBZ 漫画'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
