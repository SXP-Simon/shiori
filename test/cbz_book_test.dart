import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shiori/data/reading/cbz_book.dart';

Uint8List _zip(List<ArchiveFile> entries) {
  final archive = Archive();
  for (final entry in entries) {
    archive.add(entry);
  }
  return ZipEncoder().encodeBytes(archive);
}

// A one-bit page can describe a large display surface in a tiny archive.
Uint8List _png(int width, int height) {
  final bytes = BytesBuilder()..add([137, 80, 78, 71, 13, 10, 26, 10]);
  Uint8List word(int n) => (ByteData(4)..setUint32(0, n)).buffer.asUint8List();
  void chunk(String name, List<int> data) {
    final payload = [...ascii.encode(name), ...data];
    bytes
      ..add(word(data.length))
      ..add(payload)
      ..add(word(getCrc32(payload)));
  }

  chunk('IHDR', [...word(width), ...word(height), 1, 0, 0, 0, 0]);
  chunk('IDAT', zlib.encode(Uint8List(height * (1 + (width + 7) ~/ 8))));
  chunk('IEND', []);
  return bytes.takeBytes();
}

ArchiveFile _page(String name, int width, [int height = 4]) =>
    ArchiveFile.bytes(name, _png(width, height));

Future<(int, int)> _size(CbzBook book, int index) async {
  final image = await book.page(index);
  try {
    return (image.width, image.height);
  } finally {
    image.dispose();
  }
}

CbzBook _book() {
  final book = CbzBook();
  addTearDown(book.close);
  return book;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'orders numeric folders and pages without parsing unbounded integers',
    () async {
      final zip = _zip([
        _page('Vol10/page2.png', 6),
        _page('vol2/Page${'9' * 40}.png', 5),
        _page('vol2/page10.png', 4),
        _page('Vol2/PAGE02.PNG', 3)..compression = CompressionType.none,
        _page('Vol2/Page01.png', 2),
        _page('__MACOSX/123.png', 1),
        _page('folder/.hidden.png', 1),
        _page('.folder/extra.png', 1),
        ArchiveFile.string('ComicInfo.xml', '<ComicInfo/>'),
        ArchiveFile.string('cover.svg', '<svg/>'),
      ]);
      final book = _book();
      expect(await book.open(zip), 5);
      for (final index in [0, 1, 2, 3, 4, 0]) {
        expect(await _size(book, index), (index + 2, 4));
      }
    },
  );

  test(
    'stored page ranges are relative to a selected slice, not its backing buffer',
    () async {
      final bytes = _zip([
        _page('1.png', 13)..compression = CompressionType.none,
        _page('2.png', 20),
        _page('3.png', 37)..compression = CompressionType.none,
      ]);
      final padded = Uint8List.fromList([1, 2, 3, ...bytes, 4]);
      final selected = Uint8List.sublistView(padded, 3, 3 + bytes.length);
      final book = _book();
      expect(await book.open(selected.asUnmodifiableView()), 3);
      expect(await _size(book, 2), (37, 4));
      expect(await _size(book, 1), (20, 4));
      expect(await _size(book, 0), (13, 4));
    },
  );

  test('unreadable data and a damaged page do not block later pages', () async {
    final book = _book();
    final bytes = _zip([
      _page('1.png', 1)..compression = CompressionType.none,
      ArchiveFile.string('2.jpg', '<svg/>'),
      ArchiveFile.bytes('3.jpg', [255, 216, 255, 0]),
      _page('4.png', 4),
    ]);
    bytes[35] ^= 1; // Corrupt only the stored first page, not its ZIP header.
    expect(await book.open(bytes), 4);
    for (final i in [0, 1, 2]) {
      await expectLater(book.page(i), throwsA(CbzFailure.damagedPage));
    }
    expect(await _size(book, 3), (4, 4));
  });

  test(
    'rejects oversized input, invalid archives and books with no image pages',
    () async {
      await expectLater(
        _book().open(Uint8List(32 * 1024 * 1024 + 1)),
        throwsA(CbzFailure.tooLarge),
      );
      await expectLater(
        _book().open(Uint8List(20)),
        throwsA(CbzFailure.invalid),
      );
      await expectLater(
        _book().open(_zip([ArchiveFile.string('private.html', 'text')])),
        throwsA(CbzFailure.noPages),
      );
      final encrypted = _zip([_page('1.png', 1)]);
      final view = ByteData.sublistView(encrypted);
      final central = view.getUint32(encrypted.length - 6, Endian.little);
      encrypted[6] |= 1;
      encrypted[central + 8] |= 1;
      await expectLater(_book().open(encrypted), throwsA(CbzFailure.encrypted));
    },
  );

  test(
    'limits expanded bytes and dimensions before decoding a frame',
    () async {
      final book = _book();
      final original = ui.Image.onCreate;
      var created = 0;
      ui.Image.onCreate = (_) => created++;
      addTearDown(() => ui.Image.onCreate = original);
      expect(
        await book.open(
          _zip([
            ArchiveFile.bytes('1.png', Uint8List(12 * 1024 * 1024 + 1)),
            _page('2.png', 8193, 1),
            _page('3.png', 5000, 4000),
            _page('4.png', 2048, 3072),
          ]),
        ),
        4,
      );
      for (var i = 0; i < 3; i++) {
        await expectLater(book.page(i), throwsA(CbzFailure.tooLarge));
      }
      expect(created, 0);
      final (width, height) = await _size(book, 3);
      expect(width * height, lessThanOrEqualTo(3 * 1024 * 1024));
      expect(width / height, closeTo(2 / 3, .001));
      expect(created, greaterThan(0));
    },
  );

  test(
    'displays oriented JPEG and still WebP but skips animated WebP',
    () async {
      // Synthetic 4x2 pixels and two frames from the scene image fixtures.
      final jpeg = base64Decode(
        '/9j/4AAQSkZJRgABAQAAAQABAAD/4QBGRXhpZgAATU0AKgAAAAgAAgEOAAIAAAAXAAAAJg'
        'ESAAMAAAABAAYAAAAAAABzZWNyZXQtY2FtZXJhLWxvY2F0aW9uAAD/2wBDAAgGBgcGBQgH'
        'BwcJCQgKDBQNDAsLDBkSEw8UHRofHh0aHBwgJC4nICIsIxwcKDcpLDAxNDQ0Hyc5PTgyPC'
        '4zNDL/2wBDAQkJCQwLDBgNDRgyIRwhMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIy'
        'MjIyMjIyMjIyMjIyMjIyMjIyMjL/wAARCAACAAQDASIAAhEBAxEB/8QAFQABAQAAAAAAAA'
        'AAAAAAAAAAAAX/xAAUEAEAAAAAAAAAAAAAAAAAAAAA/8QAFQEBAQAAAAAAAAAAAAAAAAAA'
        'BAb/xAAUEQEAAAAAAAAAAAAAAAAAAAAA/9oADAMBAAIRAxEAPwCsAMrn/9k=',
      );
      final still = base64Decode(
        'UklGRjYAAABXRUJQVlA4ICoAAABwAQCdASoEAAIAAUAmJaACdAFAAAD+6SIa4ubIij/6En'
        '//BJ//wSfwDAA=',
      );
      final animated = base64Decode(
        'UklGRoQAAABXRUJQVlA4WAoAAAACAAAAAwAAAQAAQU5JTQYAAAAAAAAAAABBTk1G'
        'KAAAAAAAAAAAAAMAAAEAAGQAAAJWUDhMDwAAAC8DQAAABxD9j/4HIqL/AQBBTk1G'
        'KAAAAAAAAAAAAAMAAAEAAGQAAABWUDhMDwAAAC8DQAAABxDR//4HIqL/AQA=',
      );
      final book = _book();
      expect(
        await book.open(
          _zip([
            ArchiveFile.bytes('1.webp', animated),
            ArchiveFile.bytes('2.WEBP', still),
            ArchiveFile.bytes('3.jpeg', jpeg),
          ]),
        ),
        3,
      );
      await expectLater(book.page(0), throwsA(CbzFailure.damagedPage));
      expect(await _size(book, 1), (4, 2));
      expect(await _size(book, 2), (2, 4));
    },
  );

  test(
    'closing during opening or reading settles work and is idempotent',
    () async {
      final archive = _zip([_page('1.png', 4)]);
      final first = _book();
      final pending = first.open(archive);
      first.close();
      await expectLater(pending, throwsA(CbzFailure.closed));

      final second = _book();
      expect(await second.open(archive), 1);
      final page = second.page(0);
      second.close();
      await expectLater(page, throwsA(CbzFailure.closed));
      await expectLater(second.page(0), throwsA(CbzFailure.closed));
      second.close();
    },
  );
}
