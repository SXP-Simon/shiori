import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart' as zip;
import 'package:standard_message_codec/standard_message_codec.dart';

const _shim = 'packages/media_kit/assets/web/hls1.4.10.js';
const _fonts = 'packages/shiori_ui/assets/fonts/PlayfairDisplay';
const _upright = '$_fonts-Variable.ttf';
const _italic = '$_fonts-Italic-Variable.ttf';

/// Remove media_kit's web HLS shim from the Android, Linux and Windows
/// staging copies. Only Android also opts out of an unused display face.
void main(List<String> args) {
  final assets = Directory(args.first);
  File staged(String key) => File.fromUri(assets.uri.resolve(key));
  final align = args.indexOf('--zipalign');
  if (align >= 0) {
    compactNotices(staged('NOTICES.Z'), (input, output) {
      final result = Process.runSync(args[align + 1], [
        '-f',
        '-z',
        '4',
        input.path,
        output.path,
      ]);
      if (result.exitCode != 0) {
        throw StateError(
          'zipalign failed on Flutter notices: ${result.stderr}',
        );
      }
    });
  }
  final fonts = staged('FontManifest.json');
  final updatedFonts =
      args.skip(1).contains('--omit-display-italic') &&
          staged(_italic).existsSync() &&
          staged(_upright).existsSync() &&
          fonts.existsSync()
      ? _withoutDisplayItalic(fonts)
      : null;
  final remove = [
    if (staged(_shim).existsSync()) _shim,
    if (updatedFonts != null) _italic,
  ];
  if (remove.isEmpty) return;

  const codec = StandardMessageCodec();
  final manifest = staged('AssetManifest.bin');
  final bytes = ByteData.sublistView(manifest.readAsBytesSync());
  final entries = codec.decodeMessage(bytes) as Map;
  for (final key in remove) {
    if (entries.remove(key) == null) {
      throw StateError('Missing entry for $key in the Flutter asset manifest');
    }
  }
  final encoded = codec.encodeMessage(entries)!;
  manifest.writeAsBytesSync(Uint8List.sublistView(encoded));
  if (updatedFonts != null) fonts.writeAsStringSync(updatedFonts);
  for (final key in remove) {
    staged(key).deleteSync();
  }
}

/// Headings use upright Playfair. Styled user text (including italics) uses
/// the body family or monospace. Keep the full package if registration changes.
String? _withoutDisplayItalic(File manifest) {
  final families = jsonDecode(manifest.readAsStringSync()) as List;
  List? display;
  for (final family in families) {
    final fonts = family['fonts'] as List;
    if (family['family'] == 'packages/shiori_ui/PlayfairDisplay') {
      if (display != null) return null;
      display = fonts;
    } else if (fonts.any((face) => face['asset'] == _italic)) {
      return null;
    }
  }
  if (display == null ||
      display.length != 2 ||
      !display.any((f) => f['asset'] == _upright && f['style'] == null) ||
      !display.any((f) => f['asset'] == _italic && f['style'] == 'italic')) {
    return null;
  }
  display.removeWhere((face) => face['asset'] == _italic);
  return jsonEncode(families);
}

/// Flutter already gzips NOTICES.Z. Optimize its inner Deflate stream with
/// the SDK's ZIP compressor and preserve the original header, CRC and length.
void compactNotices(File notices, void Function(File, File) compress) {
  if (!notices.existsSync()) return;
  final source = notices.readAsBytesSync();
  // Only the known, single-member gzip format without optional fields.
  if (source.length < 18 ||
      ByteData.sublistView(source).getUint32(0) != 0x1f8b0800) {
    return;
  }
  final original = gzip.decode(source);
  final scratch = Directory.systemTemp.createTempSync('shiori-notices-');
  try {
    final input = File.fromUri(scratch.uri.resolve('input.zip'));
    final output = File.fromUri(scratch.uri.resolve('output.zip'));
    final archive = zip.Archive()
      ..addFile(zip.ArchiveFile.bytes('NOTICES', original));
    input.writeAsBytesSync(zip.ZipEncoder().encodeBytes(archive));
    compress(input, output);
    final entry = zip.ZipDecoder()
        .decodeBytes(output.readAsBytesSync())
        .single
        .rawContent;
    if (entry is! zip.ZipFile ||
        entry.compressionMethod != zip.CompressionType.deflate) {
      return;
    }
    final encoded = entry.getRawContent();
    if (encoded.length + 18 >= source.length) return;
    final candidate = Uint8List.fromList([
      ...source.take(10),
      ...encoded,
      ...source.skip(source.length - 8),
    ]);
    final check = gzip.decode(candidate);
    if (original.length != check.length) {
      throw StateError('Recompression changed the license length');
    }
    for (var i = 0; i < check.length; i++) {
      if (check[i] != original[i]) {
        throw StateError('Recompression changed Flutter license text');
      }
    }
    notices.writeAsBytesSync(candidate);
  } finally {
    scratch.deleteSync(recursive: true);
  }
}
