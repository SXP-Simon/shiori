import 'dart:convert';
import 'dart:io' show ZLibCodec, zlib;
import 'dart:typed_data';

import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/data/reading/cbz_archive.dart';
import 'package:shiori/data/reading/cbz_history.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/ui/reading/cbz_reader_screen.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'support/shiori_fonts.dart';

const _pngSignature = [137, 80, 78, 71, 13, 10, 26, 10];

Uint8List _syntheticPng(int width, int height, List<int> rgb) {
  final out = BytesBuilder(copy: false)..add(_pngSignature);
  void chunk(String tag, List<int> data) {
    final body =
        (BytesBuilder(copy: false)
              ..add(ascii.encode(tag))
              ..add(data))
            .takeBytes();
    final crc = CbzArchive.computeCrc32(body);
    out
      ..add((ByteData(4)..setUint32(0, data.length)).buffer.asUint8List())
      ..add(body)
      ..add((ByteData(4)..setUint32(0, crc)).buffer.asUint8List());
  }

  chunk('IHDR', [
    ...(ByteData(8)
          ..setUint32(0, width)
          ..setUint32(4, height))
        .buffer
        .asUint8List(),
    8,
    2,
    0,
    0,
    0,
  ]);
  final rowLength = 1 + width * 3;
  final raw = Uint8List(height * rowLength);
  for (var y = 0; y < height; y++) {
    final rowStart = y * rowLength;
    raw[rowStart] = 0;
    for (var x = 0; x < width; x++) {
      final offset = rowStart + 1 + x * 3;
      raw[offset] = rgb[0];
      raw[offset + 1] = rgb[1];
      raw[offset + 2] = rgb[2];
    }
  }
  chunk('IDAT', zlib.encode(raw));
  chunk('IEND', const []);
  return out.takeBytes();
}

class _ZipSpec {
  const _ZipSpec(
    this.name,
    this.data, {
    this.deflate = false,
    this.encrypted = false,
    this.unixSymlink = false,
    this.corruptCrc = false,
    this.overrideUncompressedSize,
    this.overrideMethod,
  });

  final String name;
  final List<int> data;
  final bool deflate;
  final bool encrypted;
  final bool unixSymlink;
  final bool corruptCrc;
  final int? overrideUncompressedSize;
  final int? overrideMethod;
}

Uint8List _buildCbz(List<_ZipSpec> specs) {
  final out = BytesBuilder(copy: false);
  final central = BytesBuilder(copy: false);
  final rawDeflate = ZLibCodec(raw: true);

  for (final spec in specs) {
    final nameBytes = utf8.encode(spec.name);
    final payload = spec.deflate
        ? Uint8List.fromList(rawDeflate.encode(spec.data))
        : Uint8List.fromList(spec.data);
    final method = spec.overrideMethod ?? (spec.deflate ? 8 : 0);
    final flags = 0x0800 | (spec.encrypted ? 0x0001 : 0);
    var crc = CbzArchive.computeCrc32(spec.data);
    if (spec.corruptCrc) crc ^= 0x0000FFFF;
    final uncompressedSize = spec.overrideUncompressedSize ?? spec.data.length;
    final localOffset = out.length;

    final lfh = ByteData(30)
      ..setUint32(0, 0x04034b50, Endian.little)
      ..setUint16(4, 20, Endian.little)
      ..setUint16(6, flags, Endian.little)
      ..setUint16(8, method, Endian.little)
      ..setUint32(14, crc, Endian.little)
      ..setUint32(18, payload.length, Endian.little)
      ..setUint32(22, uncompressedSize, Endian.little)
      ..setUint16(26, nameBytes.length, Endian.little)
      ..setUint16(28, 0, Endian.little);
    out
      ..add(lfh.buffer.asUint8List())
      ..add(nameBytes)
      ..add(payload);

    final versionMadeBy = spec.unixSymlink ? (3 << 8) | 20 : 20;
    final externalAttrs = spec.unixSymlink ? (0xA000 << 16) : 0;
    final cdfh = ByteData(46)
      ..setUint32(0, 0x02014b50, Endian.little)
      ..setUint16(4, versionMadeBy, Endian.little)
      ..setUint16(6, 20, Endian.little)
      ..setUint16(8, flags, Endian.little)
      ..setUint16(10, method, Endian.little)
      ..setUint32(16, crc, Endian.little)
      ..setUint32(20, payload.length, Endian.little)
      ..setUint32(24, uncompressedSize, Endian.little)
      ..setUint16(28, nameBytes.length, Endian.little)
      ..setUint16(30, 0, Endian.little)
      ..setUint16(32, 0, Endian.little)
      ..setUint32(38, externalAttrs, Endian.little)
      ..setUint32(42, localOffset, Endian.little);
    central
      ..add(cdfh.buffer.asUint8List())
      ..add(nameBytes);
  }

  final cdBytes = central.takeBytes();
  final cdOffset = out.length;
  out.add(cdBytes);

  final eocd = ByteData(22)
    ..setUint32(0, 0x06054b50, Endian.little)
    ..setUint16(8, specs.length, Endian.little)
    ..setUint16(10, specs.length, Endian.little)
    ..setUint32(12, cdBytes.length, Endian.little)
    ..setUint32(16, cdOffset, Endian.little)
    ..setUint16(20, 0, Endian.little);
  out.add(eocd.buffer.asUint8List());
  return out.takeBytes();
}

class _FakeSelector extends FileSelectorPlatform {
  _FakeSelector(this.file);
  final XFile? file;

  @override
  Future<XFile?> openFile({
    List<XTypeGroup>? acceptedTypeGroups,
    String? initialDirectory,
    String? confirmButtonText,
  }) async => file;
}

Widget _host(
  Widget child, {
  AppLanguage language = AppLanguage.zh,
  double scale = 1.0,
  Brightness brightness = Brightness.light,
}) => MaterialApp(
  locale: language.locale,
  localizationsDelegates: AppLanguage.localizationsDelegates,
  supportedLocales: AppLanguage.supportedLocales,
  theme: buildNouveauTheme(BotanicalPalette.azure, brightness),
  builder: (context, inner) => MediaQuery(
    data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
    child: inner!,
  ),
  home: child,
);

Matcher _cbzError(CbzErrorKind kind) =>
    throwsA(isA<CbzException>().having((e) => e.kind, 'kind', kind));

void main() {
  setUpAll(() async {
    await loadShioriFonts();
  });

  group('CbzArchive unit', () {
    test(
      'reads stored and deflated pages, skips __MACOSX/metadata, and sorts naturally',
      () {
        final p1 = _syntheticPng(20, 30, [220, 120, 90]);
        final p2 = _syntheticPng(20, 30, [90, 160, 220]);
        final p10 = _syntheticPng(20, 30, [90, 200, 140]);
        final v2 = _syntheticPng(20, 30, [180, 180, 80]);
        final v10 = _syntheticPng(20, 30, [140, 110, 220]);

        final bytes = _buildCbz([
          _ZipSpec('ComicInfo.xml', utf8.encode('<ComicInfo/>')),
          _ZipSpec('__MACOSX/._page_1.png', p1),
          _ZipSpec('ch1_v10.png', v10, deflate: true),
          _ZipSpec('page_10.png', p10, deflate: true),
          _ZipSpec('ch1_v2.png', v2, deflate: false),
          _ZipSpec('page_2.png', p2, deflate: true),
          _ZipSpec('page_1.png', p1, deflate: false),
          const _ZipSpec('extra/', []),
        ]);

        final archive = CbzArchive.fromBytes(
          bytes,
          label: '/private/path/Harbor_Vol1.cbz',
        );
        expect(archive.label, 'Harbor_Vol1.cbz');
        expect(archive.digest.length, 64);
        expect(archive.entries.map((e) => e.path), [
          'ch1_v2.png',
          'ch1_v10.png',
          'page_1.png',
          'page_2.png',
          'page_10.png',
        ]);
        expect(archive.extractPage(0), v2);
        expect(archive.extractPage(1), v10);
        expect(archive.extractPage(2), p1);
        expect(archive.extractPage(3), p2);
        expect(archive.extractPage(4), p10);
      },
    );

    test(
      'rejects zip-slip traversal, absolute paths, backslashes and Unix symlinks',
      () {
        final png = _syntheticPng(4, 4, [20, 40, 60]);
        for (final unsafe in [
          '../evil.png',
          'dir/../../evil.png',
          '/etc/passwd.png',
          r'chapter\page_1.png',
          'C:/windows/page.png',
        ]) {
          expect(
            () => CbzArchive.fromBytes(_buildCbz([_ZipSpec(unsafe, png)])),
            _cbzError(CbzErrorKind.unsafePath),
            reason: unsafe,
          );
        }

        expect(
          () => CbzArchive.fromBytes(
            _buildCbz([_ZipSpec('link.png', png, unixSymlink: true)]),
          ),
          _cbzError(CbzErrorKind.unsafePath),
        );
      },
    );

    test(
      'rejects zip-bomb ratio, oversized entry header, lying header, and CRC corruption',
      () {
        final bombData = Uint8List(256 * 1024); // compresses > 500x
        expect(
          () => CbzArchive.fromBytes(
            _buildCbz([_ZipSpec('bomb.png', bombData, deflate: true)]),
          ),
          _cbzError(CbzErrorKind.zipBomb),
        );

        final small = _syntheticPng(4, 4, [50, 50, 50]);
        expect(
          () => CbzArchive.fromBytes(
            _buildCbz([
              _ZipSpec(
                'huge.png',
                small,
                overrideUncompressedSize: CbzArchive.maxEntryBytes + 1,
              ),
            ]),
          ),
          _cbzError(CbzErrorKind.zipBomb),
        );

        final lying = CbzArchive.fromBytes(
          _buildCbz([
            _ZipSpec(
              'lying.png',
              bombData,
              deflate: true,
              overrideUncompressedSize: 1024,
            ),
          ]),
        );
        expect(() => lying.extractPage(0), _cbzError(CbzErrorKind.zipBomb));

        final corrupt = CbzArchive.fromBytes(
          _buildCbz([_ZipSpec('bad.png', small, corruptCrc: true)]),
        );
        expect(
          () => corrupt.extractPage(0),
          _cbzError(CbzErrorKind.corruptEntry),
        );
      },
    );

    test(
      'rejects encrypted entries, unsupported methods, >1024 entries and >48 MiB',
      () {
        final png = _syntheticPng(2, 2, [10, 20, 30]);
        expect(
          () => CbzArchive.fromBytes(
            _buildCbz([_ZipSpec('enc.png', png, encrypted: true)]),
          ),
          _cbzError(CbzErrorKind.encrypted),
        );
        expect(
          () => CbzArchive.fromBytes(
            _buildCbz([_ZipSpec('bzip.png', png, overrideMethod: 12)]),
          ),
          _cbzError(CbzErrorKind.unsupportedMethod),
        );
        final many = [
          for (var i = 0; i <= CbzArchive.maxEntries; i++)
            _ZipSpec('p_$i.png', const [1]),
        ];
        expect(
          () => CbzArchive.fromBytes(_buildCbz(many)),
          _cbzError(CbzErrorKind.tooManyEntries),
        );
        final tooBig = Uint8List(CbzArchive.maxArchiveBytes + 1);
        expect(
          () => CbzArchive.fromBytes(tooBig),
          _cbzError(CbzErrorKind.tooLarge),
        );
      },
    );

    test(
      'pickAndOpen reads bounded bytes and handles cancel via FileSelectorPlatform',
      () async {
        final original = FileSelectorPlatform.instance;
        addTearDown(() => FileSelectorPlatform.instance = original);

        FileSelectorPlatform.instance = _FakeSelector(null);
        expect(await CbzArchive.pickAndOpen(), isNull);

        final bytes = _buildCbz([
          _ZipSpec('page_1.png', _syntheticPng(4, 4, [100, 140, 200])),
        ]);
        FileSelectorPlatform.instance = _FakeSelector(
          XFile.fromData(bytes, name: 'sample.cbz', path: '/fake/sample.cbz'),
        );
        final picked = await CbzArchive.pickAndOpen();
        expect(picked, isNotNull);
        expect(picked!.label, 'sample.cbz');
        expect(picked.pageCount, 1);
      },
    );
  });

  group('CbzHistory', () {
    test(
      'caps at 32 entries, recovers corrupted JSON, removes single entry and clears',
      () async {
        SharedPreferences.setMockInitialValues({});
        var tick = 1;
        final history = CbzHistory(
          clock: () => DateTime.fromMillisecondsSinceEpoch(tick++ * 1000),
        );
        for (var i = 1; i <= 35; i++) {
          final digest = i.toRadixString(16).padLeft(64, '0');
          await history.save(
            archiveDigest: digest,
            label: 'vol_$i.cbz',
            pageIndex: i,
            pageCount: 50,
            stripOffsetFraction: i / 50,
            mode: i.isEven ? CbzReadMode.strip : CbzReadMode.flip,
          );
        }
        final all = await history.loadAll();
        expect(all, hasLength(CbzHistory.maxEntries));
        expect(all.first.label, 'vol_35.cbz');
        expect(all.any((e) => e.label == 'vol_1.cbz'), isFalse);

        await history.remove(all.first.archiveDigest);
        expect(await history.lookup(all.first.archiveDigest), isNull);

        await history.clear();
        expect(await history.loadAll(), isEmpty);

        SharedPreferences.setMockInitialValues({
          CbzHistory.storageKey: 'not-a-json-list',
        });
        expect(await history.loadAll(), isEmpty);
      },
    );
  });

  group('CbzReaderScreen UI', () {
    testWidgets(
      'supports keyboard navigation with boundary guard, corrupt page fallback, mode switch and resume',
      (t) async {
        SharedPreferences.setMockInitialValues({});
        final history = CbzHistory();
        final p1 = _syntheticPng(240, 340, [40, 90, 140]);
        final badImage = utf8.encode('not-a-valid-png-payload');
        final p3 = _syntheticPng(240, 340, [140, 90, 60]);
        final bytes = _buildCbz([
          _ZipSpec('page_1.png', p1, deflate: true),
          _ZipSpec('page_2.png', badImage, deflate: false),
          _ZipSpec('page_3.png', p3, deflate: true),
        ]);
        final archive = CbzArchive.fromBytes(bytes, label: 'Sample_Vol1.cbz');

        t.view.devicePixelRatio = 1;
        t.view.physicalSize = const Size(390, 844);
        addTearDown(t.view.reset);

        await t.pumpWidget(
          _host(CbzReaderScreen(initialArchive: archive, history: history)),
        );
        await t.pumpAndSettle();
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await t.pumpAndSettle();

        expect(find.text('1 / 3'), findsOneWidget);

        // Rapid backward key at start stays clamped at page 1.
        await t.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
        await t.sendKeyEvent(LogicalKeyboardKey.pageUp);
        await t.pumpAndSettle();
        expect(find.text('1 / 3'), findsOneWidget);

        // Move forward to corrupt page 2 -> inline retryable banner appears
        // while keeping previous readable page preview, without crashing.
        await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await t.pumpAndSettle();
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await t.pumpAndSettle();
        expect(find.text('2 / 3'), findsOneWidget);
        expect(find.text('第 2 页无法显示'), findsOneWidget);
        expect(find.text('继续显示上一张可读页面（第 1 页）'), findsOneWidget);

        // Move forward to page 3 with Space and clamp past the end.
        await t.sendKeyEvent(LogicalKeyboardKey.space);
        await t.sendKeyEvent(LogicalKeyboardKey.pageDown);
        await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await t.pumpAndSettle();
        expect(find.text('3 / 3'), findsOneWidget);

        // Switch to fit-width strip mode, rotate/resize, and verify page retained.
        await t.tap(find.text('条漫适宽'));
        await t.pumpAndSettle();
        t.view.physicalSize = const Size(640, 360);
        await t.pumpAndSettle();
        expect(find.text('3 / 3'), findsOneWidget);

        // Verify history persisted mode and page index.
        final saved = await history.lookup(archive.digest);
        expect(saved, isNotNull);
        expect(saved!.pageIndex, 2);
        expect(saved.mode, CbzReadMode.strip);

        // Open history sheet, delete single entry or clear all with confirm.
        await t.tap(find.byIcon(Icons.history_rounded));
        await t.pumpAndSettle();
        expect(find.text('Sample_Vol1.cbz'), findsWidgets);
        await t.tap(find.text('清空全部'));
        await t.pumpAndSettle();
        await t.tap(find.text('清空'));
        await t.pumpAndSettle();
        expect(await history.loadAll(), isEmpty);
        expect(t.takeException(), isNull);
      },
    );

    testWidgets(
      'empty state and reader chrome stay readable at 320px width and 2x text scale',
      (t) async {
        SharedPreferences.setMockInitialValues({});
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = const Size(320, 640);
        addTearDown(t.view.reset);

        await t.pumpWidget(
          _host(const CbzReaderScreen(), language: AppLanguage.en, scale: 2.0),
        );
        await t.pumpAndSettle();
        expect(find.text('Choose CBZ file'), findsOneWidget);
        expect(t.takeException(), isNull);
      },
    );
  });
}
