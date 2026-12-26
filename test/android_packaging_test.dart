import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../tool/android/filter_assets.dart' as assets;
import '../tool/android/pack_libraries.dart' as libraries;

void main() {
  late Directory staging;

  setUp(() {
    staging = Directory.systemTemp.createTempSync('shiori-android-');
    addTearDown(() => staging.deleteSync(recursive: true));
  });

  File file(String name) =>
      File.fromUri(staging.uri.resolve(name))..createSync(recursive: true);

  const shim = 'packages/media_kit/assets/web/hls1.4.10.js';
  const codec = StandardMessageCodec();

  test(
    'removes only the web HLS shim from Android assets and their manifest',
    () {
      final web = file(shim);
      final other = file('assets/rules/9anime_ms.json');
      final manifest = file('AssetManifest.bin');
      final keep = {
        'assets/rules/9anime_ms.json': [
          {'asset': 'assets/rules/9anime_ms.json'},
        ],
        'picture.png': [
          {'asset': 'picture.png'},
          {'asset': '2.0x/picture.png', 'dpr': 2.0},
        ],
      };
      final encoded = codec.encodeMessage({
        shim: [
          {'asset': shim},
        ],
        ...keep,
      })!;
      manifest.writeAsBytesSync(Uint8List.sublistView(encoded));
      assets.main([staging.path]);
      expect(web.existsSync(), isFalse);
      expect(other.existsSync(), isTrue);
      final result = manifest.readAsBytesSync();
      expect(codec.decodeMessage(ByteData.sublistView(result)), keep);
      assets.main([staging.path]);
      expect(manifest.readAsBytesSync(), result);
    },
  );

  test('keeps the staged files if the asset manifest is inconsistent', () {
    final web = file(shim);
    final manifest = file('AssetManifest.bin');
    final encoded = codec.encodeMessage({'test': []})!;
    final before = Uint8List.sublistView(encoded);
    manifest.writeAsBytesSync(before);
    expect(() => assets.main([staging.path]), throwsStateError);
    expect(web.existsSync(), isTrue);
    expect(manifest.readAsBytesSync(), before);
  });

  test('a new Flutter or plugin binary is never rewritten speculatively', () {
    const bytes = [0x7f, 0x45, 0x4c, 0x46, 2, 1, 1, 0];
    final lib = file('arm64-v8a/libflutter.so')..writeAsBytesSync(bytes);
    libraries.main([lib.path]);
    expect(lib.readAsBytesSync(), bytes);
  });

  for (final (abi, flag) in [
    ('armeabi-v7a', '--mpv-arm'),
    ('x86_64', '--mpv-x64'),
    ('arm64-v8a', '--mpv-arm64'),
  ]) {
    test('an explicit $abi fix cannot silently replace a new mpv version', () {
      final lib = file('$abi/libmpv.so')..writeAsStringSync('new version');
      final patch = file('fallback.so');
      expect(
        () => libraries.main(['$flag=${patch.path}', lib.path]),
        throwsStateError,
      );
      expect(lib.readAsStringSync(), 'new version');
    });
  }

  test('a player override is confined to its own ABI', () {
    final lib = file('armeabi-v7a/libmpv.so')..writeAsStringSync('other ABI');
    libraries.main(['--mpv-arm64=unused.so', '--mpv-x64=unused.so', lib.path]);
    expect(lib.readAsStringSync(), 'other ABI');
    expect(() => libraries.main(['--mpv-arm64=']), throwsArgumentError);
  });
}
