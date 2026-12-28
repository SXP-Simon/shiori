import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shiori/data/reading/local_archive.dart';

Uint8List _zip(List<ArchiveFile> files) {
  final archive = Archive();
  for (final file in files) {
    archive.add(file);
  }
  return ZipEncoder().encodeBytes(archive);
}

LocalArchive _open(
  Uint8List data, {
  int maxBytes = 4096,
  int maxEntryBytes = 4096,
  int maxExpandedBytes = 8192,
  int maxEntries = 8,
}) => LocalArchive.open(
  data,
  maxBytes: maxBytes,
  maxEntryBytes: maxEntryBytes,
  maxExpandedBytes: maxExpandedBytes,
  maxEntries: maxEntries,
);

int _central(Uint8List bytes) =>
    ByteData.sublistView(bytes).getUint32(bytes.length - 6, Endian.little);

void main() {
  const invalid = LocalArchiveFailure.invalid;
  const tooLarge = LocalArchiveFailure.tooLarge;

  test('preserves files in directory order and exposes read-only views', () {
    final zip = _zip([
      ArchiveFile.directory('卷'),
      ArchiveFile.string('卷/10.txt', '月夜')..compression = CompressionType.none,
      ArchiveFile.string('卷/2.txt', '朝星' * 20),
      ArchiveFile.string('empty', ''),
    ]);
    final data = Uint8List.fromList([1, ...zip, 2]);
    final archive = _open(Uint8List.sublistView(data, 1, data.length - 1));
    expect(archive.entries.map((e) => e.name), [
      '卷/10.txt',
      '卷/2.txt',
      'empty',
    ]);
    expect(archive.entry('卷/'), isNull);
    expect(archive.entry('missing'), isNull);
    final first = archive.entries.first;
    expect(first.size, 6);
    expect(first.stored, isTrue);
    final bytes = first.read(maxBytes: 6);
    expect(utf8.decode(bytes), '月夜');
    expect(bytes.buffer.lengthInBytes, data.length);
    expect(() => bytes[0] = 0, throwsUnsupportedError);
    expect(() => archive.entries.clear(), throwsUnsupportedError);
    final second = archive.entry('卷/2.txt')!;
    expect(second.stored, isFalse);
    expect(utf8.decode(second.read()), '朝星' * 20);
    expect(second.read(), second.read());
    expect(archive.entry('empty')!.read(), isEmpty);
  });

  test(
    'bounds input, entry count including directories, and expanded sizes',
    () {
      final bytes = _zip([
        ArchiveFile.directory('a'),
        ArchiveFile.string('a/1.txt', 'abc'),
        ArchiveFile.string('a/2.txt', 'de'),
      ]);
      expect(() => _open(bytes, maxBytes: bytes.length - 1), throwsA(tooLarge));
      expect(() => _open(bytes, maxEntries: 2), throwsA(tooLarge));
      expect(() => _open(bytes, maxExpandedBytes: 4), throwsA(tooLarge));
      expect(() => _open(bytes, maxEntryBytes: 2), throwsA(tooLarge));
      final archive = _open(
        bytes,
        maxBytes: bytes.length,
        maxEntries: 3,
        maxEntryBytes: 3,
        maxExpandedBytes: 5,
      );
      expect(() => archive.entries.first.read(maxBytes: 2), throwsA(tooLarge));
      expect(archive.entries.first.read(maxBytes: 3), utf8.encode('abc'));
    },
  );

  test('stops deflate output at the claimed size before CRC checking', () {
    final bytes = _zip([ArchiveFile.string('body.txt', 'a' * 65536)]);
    // Simulate inconsistent metadata on a small, in-memory fixture.
    final view = ByteData.sublistView(bytes);
    view.setUint32(22, 16, Endian.little);
    view.setUint32(_central(bytes) + 24, 16, Endian.little);
    final entry = _open(bytes, maxEntryBytes: 16).entries.single;
    expect(entry.size, 16);
    expect(entry.stored, isFalse);
    expect(entry.read, throwsA(tooLarge));
  });

  test(
    'checks each CRC on demand and rejects truncated or malformed input',
    () {
      final bytes = _zip([
        ArchiveFile.string('one', 'abc')..compression = CompressionType.none,
        ArchiveFile.string('two', 'xyz'),
      ]);
      bytes[33] ^= 1;
      final archive = _open(bytes);
      expect(archive.entries.first.read, throwsA(invalid));
      expect(utf8.decode(archive.entries.last.read()), 'xyz');
      expect(
        () => _open(Uint8List.sublistView(bytes, 0, 37)),
        throwsA(invalid),
      );
      expect(() => _open(Uint8List(4)), throwsA(invalid));
      expect(() => _open(_zip([])), throwsA(invalid));
    },
  );

  test('rejects duplicate, absolute, ambiguous and escaping names', () {
    for (final name in [
      '/abs',
      'C:/drive',
      'https://example.com/book',
      'a/./b',
      'a//b',
      'a/../b',
      'a/\u0000b',
      'a/\u202eb',
      'a' * 1025,
    ]) {
      expect(
        () => _open(_zip([ArchiveFile.string(name, 'x')])),
        throwsA(invalid),
        reason: name,
      );
    }
    final bytes = _zip([
      ArchiveFile.string('a', 'first'),
      ArchiveFile.string('b', 'second'),
    ]);
    bytes[_central(bytes) + 46] = 'b'.codeUnitAt(0);
    expect(() => _open(bytes), throwsA(invalid));
    final slash = _zip([ArchiveFile.string('a/b', 'x')]);
    slash[_central(slash) + 47] = 92;
    expect(() => _open(slash), throwsA(invalid));
  });

  test(
    'rejects links, encryption in either header and unsupported methods',
    () {
      final link = _zip([ArchiveFile.symlink('link', 'target')]);
      expect(() => _open(link), throwsA(LocalArchiveFailure.unsupported));
      Uint8List sample() => _zip([ArchiveFile.string('x', 'hello')]);
      final local = sample();
      local[6] |= 1;
      expect(() => _open(local), throwsA(LocalArchiveFailure.encrypted));
      final central = sample();
      central[_central(central) + 8] |= 1;
      expect(() => _open(central), throwsA(LocalArchiveFailure.encrypted));
      final method = sample();
      method[_central(method) + 10] = 12;
      expect(() => _open(method), throwsA(LocalArchiveFailure.unsupported));
      final mismatch = sample();
      mismatch[8] = 0;
      expect(() => _open(mismatch), throwsA(invalid));
    },
  );
}
