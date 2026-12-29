import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/data/reading/cbz_archive.dart';
import 'package:shiori/data/reading/reading_title.dart';
import 'package:shiori/data/reading/reading_tracker_target.dart';
import 'package:shiori/data/title_index.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/state/bangumi_session.dart';
import 'package:shiori/ui/reading/cbz_reader_screen.dart';
import 'package:shiori/ui/reading/epub_reader_screen.dart';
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

Uint8List _twoChapterEpub() {
  const container = '''<?xml version="1.0" encoding="UTF-8"?>
<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
  <rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles>
</container>''';
  const opf = '''<?xml version="1.0" encoding="UTF-8"?>
<package version="3.0" xmlns="http://www.idpf.org/2007/opf">
  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
    <dc:title>星港漂流记 第03卷</dc:title>
    <meta property="belongs-to-collection">星港漂流记</meta>
    <meta property="group-position">3</meta>
  </metadata>
  <manifest>
    <item id="c1" href="c1.xhtml" media-type="application/xhtml+xml"/>
    <item id="c2" href="c2.xhtml" media-type="application/xhtml+xml"/>
  </manifest>
  <spine><itemref idref="c1"/><itemref idref="c2"/></spine>
</package>''';
  const c1 = '''<?xml version="1.0" encoding="UTF-8"?>
<html xmlns="http://www.w3.org/1999/xhtml"><head><title>第一章</title></head><body><h1>第一章</h1><p>序幕。</p></body></html>''';
  const c2 = '''<?xml version="1.0" encoding="UTF-8"?>
<html xmlns="http://www.w3.org/1999/xhtml"><head><title>终章</title></head><body><h1>终章</h1><p>尾声。</p></body></html>''';
  return _buildZip({
    'META-INF/container.xml': Uint8List.fromList(utf8.encode(container)),
    'OEBPS/content.opf': Uint8List.fromList(utf8.encode(opf)),
    'OEBPS/c1.xhtml': Uint8List.fromList(utf8.encode(c1)),
    'OEBPS/c2.xhtml': Uint8List.fromList(utf8.encode(c2)),
  });
}

class _DualFixture {
  final api = AniListFixture();
  final bgmWrites = <RequestOptions>[];
  final alWrites = <Map<String, dynamic>>[];
  int bgmEp = 11;
  int bgmVol = 2;
  int alProgress = 11;
  int alVol = 2;
  late AppController app;

  Future<void> start(WidgetTester tester) async {
    mockCredentials();
    SharedPreferences.setMockInitialValues({});
    final dio = Dio()
      ..interceptors.add(
        InterceptorsWrapper(
          onRequest: (request, handler) {
            final path = request.uri.path;
            if (path == '/v0/me') {
              handler.resolve(
                Response(
                  requestOptions: request,
                  statusCode: 200,
                  data: {
                    'id': 7,
                    'username': 'reader',
                    'nickname': 'Shiori Reader',
                    'avatar': {'large': '', 'medium': '', 'small': ''},
                  },
                ),
              );
              return;
            }
            if (path == '/v0/users/-/collections/42' ||
                path == '/v0/users/reader/collections/42') {
              if (request.method == 'PATCH' || request.method == 'POST') {
                bgmWrites.add(request);
                final data = request.data as Map<String, dynamic>;
                if (data['ep_status'] is int) {
                  bgmEp = data['ep_status'] as int;
                }
                if (data['vol_status'] is int) {
                  bgmVol = data['vol_status'] as int;
                }
                handler.resolve(
                  Response(
                    requestOptions: request,
                    statusCode: 204,
                    data: null,
                  ),
                );
                return;
              }
              handler.resolve(
                Response(
                  requestOptions: request,
                  statusCode: 200,
                  data: {
                    'subject_id': 42,
                    'type': 3,
                    'rate': 8,
                    'ep_status': bgmEp,
                    'vol_status': bgmVol,
                    'comment': 'keep me',
                    'private': true,
                    'tags': ['sci-fi'],
                    'updated_at': '2026-12-01T00:00:00Z',
                    'subject': {
                      'id': 42,
                      'type': 1,
                      'name': '星港漂流记',
                      'name_cn': '星港漂流记',
                      'eps': 20,
                      'volumes': 6,
                    },
                  },
                ),
              );
              return;
            }
            handler.resolve(
              Response(requestOptions: request, statusCode: 200, data: {}),
            );
          },
        ),
      );
    addTearDown(() => dio.close(force: true));

    api.respond = (query, variables) {
      if (query.contains('Viewer')) {
        return {
          'Viewer': {
            'id': 9,
            'name': 'Shiori Reader',
            'mediaListOptions': {'scoreFormat': 'POINT_10'},
          },
        };
      }
      if (query.contains('SaveMediaListEntry')) {
        alWrites.add(Map<String, dynamic>.from(variables));
        if (variables['progress'] is int) {
          alProgress = variables['progress'] as int;
        }
        if (variables['progressVolumes'] is int) {
          alVol = variables['progressVolumes'] as int;
        }
        return {
          'SaveMediaListEntry': {
            'id': 501,
            'mediaId': 88,
            'status': 'CURRENT',
            'progress': alProgress,
            'progressVolumes': alVol,
            'score': 8,
            'repeat': 0,
            'private': true,
            'notes': 'keep me',
            'priority': 0,
            'updatedAt': 1700000000,
          },
        };
      }
      if (query.contains('Media(')) {
        return {
          'Media': {
            'id': 88,
            'type': 'MANGA',
            'format': 'NOVEL',
            'title': {'romaji': 'Starport Drift', 'native': '星港漂流记'},
            'chapters': 20,
            'volumes': 6,
            'mediaListEntry': {
              'id': 501,
              'mediaId': 88,
              'status': 'CURRENT',
              'progress': alProgress,
              'progressVolumes': alVol,
              'score': 8,
              'repeat': 0,
              'private': true,
              'notes': 'keep me',
              'priority': 0,
              'updatedAt': 1700000000,
            },
          },
        };
      }
      return {};
    };

    app = AppController(
      anilist: api.client,
      bangumi: BangumiSession(client: BangumiClient(dio: dio)),
      titleIndex: TitleIndex(load: () async => ''),
    );
    addTearDown(app.dispose);
    await tester.runAsync(() async {
      await app.bootstrap(fetchRemote: false);
      await app.bangumi.login('bgm-token-demo');
      await app.connectAniListWithToken('al-token-demo');
    });
  }
}

Widget _wrap(Widget child) => MaterialApp(
  locale: AppLanguage.zh.locale,
  localizationsDelegates: AppLanguage.localizationsDelegates,
  supportedLocales: AppLanguage.supportedLocales,
  theme: buildNouveauTheme(BotanicalPalette.celadon, Brightness.light),
  home: child,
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

  group('inferReadingUnit', () {
    test(
      'parses unambiguous volume/chapter hints and ignores prose numbers',
      () {
        final u1 = inferReadingUnit(title: '星港漂流记 第03卷');
        expect(u1.volume, 3);
        expect(u1.chapter, isNull);

        final u2 = inferReadingUnit(filename: 'fog_vol.12_ch.45.cbz');
        expect(u2.volume, 12);
        expect(u2.chapter, 45);

        final u3 = inferReadingUnit(seriesIndex: 4.0, numberLabel: '4');
        expect(u3.volume, 4);

        final u4 = inferReadingUnit(title: '86 -不存在的战区-');
        expect(u4.isEmpty, isTrue);
      },
    );
  });

  testWidgets(
    'EPUB end-of-book sync updates Bangumi and AniList only on explicit confirm, preserving privacy & untouched counts',
    (tester) async {
      await loadShioriFonts();
      final f = _DualFixture();
      await f.start(tester);

      const target = ReadingTrackerTarget(
        title: ReadingTitle(
          name: '星港漂流记',
          names: ['星港漂流记'],
          format: ReadingFormat.novel,
          bangumiId: 42,
          aniListId: 88,
        ),
      );

      await tester.pumpWidget(
        _wrap(
          EpubReaderScreen(
            initialBytes: _twoChapterEpub(),
            controller: f.app,
            trackerTarget: target,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Chapter 1: no end banner yet, zero writes.
      expect(find.byKey(const ValueKey('epub_end_sync_banner')), findsNothing);
      expect(f.bgmWrites, isEmpty);
      expect(f.alWrites, isEmpty);

      // Move to final chapter: still ZERO automatic writes.
      await tester.tap(find.byKey(const ValueKey('epub_next_chapter')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('epub_end_sync_banner')),
        findsOneWidget,
      );
      expect(f.bgmWrites, isEmpty);
      expect(f.alWrites, isEmpty);

      // Open sheet and cancel -> ZERO writes.
      await tester.tap(find.byKey(const ValueKey('epub_sync_progress')));
      await tester.pumpAndSettle();
      expect(find.text('回写阅读进度'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(f.bgmWrites, isEmpty);
      expect(f.alWrites, isEmpty);

      // Reopen sheet, enter invalid decimal -> stays editable, ZERO writes.
      await tester.tap(find.byKey(const ValueKey('epub_sync_progress')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('sync_volume_input')),
        '3.5',
      );
      final confirmBtn = find.byKey(const ValueKey('sync_confirm_button'));
      await tester.ensureVisible(confirmBtn);
      await tester.pumpAndSettle();
      await tester.tap(confirmBtn);
      await tester.pumpAndSettle();
      expect(find.textContaining('不含小数'), findsOneWidget);
      expect(find.text('3.5'), findsOneWidget);
      expect(f.bgmWrites, isEmpty);
      expect(f.alWrites, isEmpty);

      // Enter valid full-width/ASCII volume 3, leave chapter empty -> sparse write preserving privacy!
      await tester.ensureVisible(
        find.byKey(const ValueKey('sync_volume_input')),
      );
      await tester.enterText(
        find.byKey(const ValueKey('sync_volume_input')),
        '３',
      );
      await tester.ensureVisible(confirmBtn);
      await tester.pumpAndSettle();
      await tester.tap(confirmBtn);
      await tester.pumpAndSettle();

      expect(f.bgmWrites, hasLength(1));
      final bgmBody = f.bgmWrites.single.data as Map<String, dynamic>;
      expect(bgmBody['vol_status'], 3);
      expect(bgmBody.containsKey('ep_status'), isFalse);
      expect(bgmBody['private'], isTrue);

      expect(f.alWrites, hasLength(1));
      expect(f.alWrites.single['progressVolumes'], 3);
      expect(f.alWrites.single.containsKey('progress'), isFalse);
      expect(f.alWrites.single['private'], isTrue);
    },
  );

  testWidgets('account switch while sync sheet is open aborts write cleanly', (
    tester,
  ) async {
    await loadShioriFonts();
    final f = _DualFixture();
    await f.start(tester);

    const target = ReadingTrackerTarget(
      title: ReadingTitle(
        name: '星港漂流记',
        names: ['星港漂流记'],
        format: ReadingFormat.novel,
        bangumiId: 42,
        aniListId: 88,
      ),
      suggestedVolume: 3,
    );

    await tester.pumpWidget(
      _wrap(
        EpubReaderScreen(
          initialBytes: _twoChapterEpub(),
          controller: f.app,
          trackerTarget: target,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('epub_sync_progress')));
    await tester.pumpAndSettle();

    // Switch/logout accounts before confirming.
    await tester.runAsync(() async {
      await f.app.bangumi.logout();
      await f.app.disconnectAniList();
    });

    final confirmBtn = find.byKey(const ValueKey('sync_confirm_button'));
    await tester.ensureVisible(confirmBtn);
    await tester.pumpAndSettle();
    await tester.tap(confirmBtn);
    await tester.pumpAndSettle();
    expect(find.textContaining('账号已切换'), findsOneWidget);
    expect(f.bgmWrites, isEmpty);
    expect(f.alWrites, isEmpty);
  });

  testWidgets(
    'CBZ final page shows unobtrusive sync banner without auto-write',
    (tester) async {
      await loadShioriFonts();
      final f = _DualFixture();
      await f.start(tester);

      final archive = CbzArchive.fromBytes(
        _buildZip({'001.png': _onePixelPng, '002.png': _onePixelPng}),
        label: 'fog_vol02.cbz',
      );
      await tester.pumpWidget(
        _wrap(
          CbzReaderScreen(
            title: '雾都侦探手记 Vol.2',
            initialArchive: archive,
            controller: f.app,
            trackerTarget: const ReadingTrackerTarget(
              title: ReadingTitle(
                name: '雾都侦探手记',
                names: ['雾都侦探手记'],
                format: ReadingFormat.manga,
                bangumiId: 42,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('cbz_end_sync_banner')), findsNothing);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('cbz_end_sync_banner')), findsOneWidget);
      expect(f.bgmWrites, isEmpty);
    },
  );
}
