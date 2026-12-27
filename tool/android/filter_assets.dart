import 'dart:io';
import 'dart:typed_data';

import 'package:standard_message_codec/standard_message_codec.dart';

/// media_kit 1.2.6 declares its web-only HLS shim for every target. Filter the
/// Android, Windows and Linux release copies together with their manifests.
/// Later releases that declare the asset only for web need no filtering.
void main(List<String> args) {
  final assets = Directory(args.single);
  const key = 'packages/media_kit/assets/web/hls1.4.10.js';
  final shim = File.fromUri(assets.uri.resolve(key));
  if (!shim.existsSync()) return;

  const codec = StandardMessageCodec();
  final manifest = File.fromUri(assets.uri.resolve('AssetManifest.bin'));
  final bytes = ByteData.sublistView(manifest.readAsBytesSync());
  final entries = codec.decodeMessage(bytes) as Map;
  if (entries.remove(key) == null) {
    throw StateError('Missing entry for $key in the Flutter asset manifest');
  }
  final encoded = codec.encodeMessage(entries)!;
  manifest.writeAsBytesSync(Uint8List.sublistView(encoded));
  shim.deleteSync();
}
