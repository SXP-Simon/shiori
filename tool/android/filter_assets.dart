import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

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
