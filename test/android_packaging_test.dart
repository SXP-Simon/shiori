import 'dart:convert';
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
    'the notices remain a byte-identical gzip payload after recompression',
    () {
      final file = File.fromUri(staging.uri.resolve('NOTICES.Z'));
      final data = utf8.encode('License · 示例 · ライセンス\n' * 500);
      final original = GZipCodec(level: 0).encode(data);
      file.writeAsBytesSync(original);
      void compress(File input, File output) => input.copySync(output.path);
      assets.compactNotices(file, compress);
      final result = file.readAsBytesSync();
      expect(result.length, lessThan(original.length));
      expect(gzip.decode(result), data);
      assets.compactNotices(file, compress);
      expect(file.readAsBytesSync(), result);
    },
  );

  test(
    'a rejected license archive leaves the original staging copy intact',
    () {
      final notices = file('NOTICES.Z');
      final original = gzip.encode(utf8.encode('License'));
      notices.writeAsBytesSync(original);
      expect(
        () => assets.compactNotices(notices, (input, output) {
          throw StateError('zipalign failed');
        }),
        throwsStateError,
      );
      expect(notices.readAsBytesSync(), original);
      notices.writeAsStringSync('Other format');
      assets.compactNotices(
        notices,
        (_, _) => fail('unexpected zipalign call'),
      );
      expect(notices.readAsStringSync(), 'Other format');
    },
  );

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

  const italic =
      'packages/shiori_ui/assets/fonts/PlayfairDisplay-Italic-Variable.ttf';
  const upright =
      'packages/shiori_ui/assets/fonts/PlayfairDisplay-Variable.ttf';
  const playfair = 'packages/shiori_ui/PlayfairDisplay';
  const android = '--omit-display-italic';

  void stageFonts({bool alsoRegistered = false}) {
    final entries = {
      for (final asset in [italic, upright, 'other.ttf'])
        asset: [
          {'asset': asset},
        ],
    };
    for (final asset in entries.keys) {
      file(asset).writeAsStringSync(asset);
    }
    file(
      'AssetManifest.bin',
    ).writeAsBytesSync(Uint8List.sublistView(codec.encodeMessage(entries)!));
    file('FontManifest.json').writeAsStringSync(
      jsonEncode([
        {
          'family': playfair,
          'fonts': [
            {'asset': upright},
            {'style': 'italic', 'asset': italic},
          ],
        },
        {
          'family': 'Other',
          'fonts': [
            {'asset': 'other.ttf'},
            if (alsoRegistered) {'asset': italic},
          ],
        },
      ]),
    );
  }

  test('only Android may drop the unreferenced display italic face', () {
    stageFonts();
    final staged = File.fromUri(staging.uri.resolve(italic));
    final manifest = File.fromUri(staging.uri.resolve('FontManifest.json'));
    final before = manifest.readAsStringSync();
    assets.main([staging.path]);
    expect(staged.existsSync(), isTrue);
    expect(manifest.readAsStringSync(), before);
    for (var run = 0; run < 2; run++) {
      assets.main([staging.path, android]);
      expect(staged.existsSync(), isFalse);
      expect(
        File.fromUri(staging.uri.resolve(upright)).readAsStringSync(),
        upright,
      );
      final fonts = jsonDecode(manifest.readAsStringSync()) as List;
      expect(fonts[0]['fonts'], [
        {'asset': upright},
      ]);
      expect(fonts[1]['fonts'], [
        {'asset': 'other.ttf'},
      ]);
      final data = File.fromUri(
        staging.uri.resolve('AssetManifest.bin'),
      ).readAsBytesSync();
      final entries = codec.decodeMessage(ByteData.sublistView(data)) as Map;
      expect(entries.keys, unorderedEquals([upright, 'other.ttf']));
    }
  });

  test('keeps a display face also registered by a second family', () {
    stageFonts(alsoRegistered: true);
    final manifest = File.fromUri(staging.uri.resolve('FontManifest.json'));
    final before = manifest.readAsStringSync();
    assets.main([staging.path, android]);
    expect(File.fromUri(staging.uri.resolve(italic)).existsSync(), isTrue);
    expect(manifest.readAsStringSync(), before);
  });

  test('validates both manifests before changing either one', () {
    stageFonts();
    final shimFile = file(shim);
    final fonts = File.fromUri(staging.uri.resolve('FontManifest.json'));
    final before = fonts.readAsStringSync();
    expect(() => assets.main([staging.path, android]), throwsStateError);
    expect(shimFile.existsSync(), isTrue);
    expect(fonts.readAsStringSync(), before);
    expect(File.fromUri(staging.uri.resolve(italic)).existsSync(), isTrue);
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
