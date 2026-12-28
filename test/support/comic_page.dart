import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';

// A one-bit page can describe a large display surface in a tiny archive.
Uint8List comicPageBytes(int width, int height) {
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
