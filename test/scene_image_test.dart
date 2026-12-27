import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shiori/data/scene_image.dart';

const _signature = [137, 80, 78, 71, 13, 10, 26, 10];
const _secret = 'secret-camera-location';
const _limit = 12 * 1024 * 1024;

// Synthetic 4x2 pixels. The JPEG has EXIF orientation 6 and an image description.
const _jpeg =
    '/9j/4AAQSkZJRgABAQAAAQABAAD/4QBGRXhpZgAATU0AKgAAAAgAAgEOAAIAAAAXAAAAJg'
    'ESAAMAAAABAAYAAAAAAABzZWNyZXQtY2FtZXJhLWxvY2F0aW9uAAD/2wBDAAgGBgcGBQgH'
    'BwcJCQgKDBQNDAsLDBkSEw8UHRofHh0aHBwgJC4nICIsIxwcKDcpLDAxNDQ0Hyc5PTgyPC'
    '4zNDL/2wBDAQkJCQwLDBgNDRgyIRwhMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIy'
    'MjIyMjIyMjIyMjIyMjIyMjIyMjL/wAARCAACAAQDASIAAhEBAxEB/8QAFQABAQAAAAAAAA'
    'AAAAAAAAAAAAX/xAAUEAEAAAAAAAAAAAAAAAAAAAAA/8QAFQEBAQAAAAAAAAAAAAAAAAAA'
    'BAb/xAAUEQEAAAAAAAAAAAAAAAAAAAAA/9oADAMBAAIRAxEAPwCsAMrn/9k=';
const _webp =
    'UklGRjYAAABXRUJQVlA4ICoAAABwAQCdASoEAAIAAUAmJaACdAFAAAD+6SIa4ubIij/6En'
    '//BJ//wSfwDAA=';

// A 1-bit PNG can describe a huge surface with a very small input.
Uint8List _png(int width, int height, {bool rgba = false}) {
  final bytes = BytesBuilder()..add(_signature);
  void chunk(String tag, List<int> data) {
    final contents =
        (BytesBuilder(copy: false)
              ..add(ascii.encode(tag))
              ..add(data))
            .takeBytes();
    var crc = 0xffffffff;
    for (final byte in contents) {
      crc ^= byte;
      for (var i = 0; i < 8; i++) {
        crc = (crc >> 1) ^ (crc.isOdd ? 0xedb88320 : 0);
      }
    }
    bytes
      ..add((ByteData(4)..setUint32(0, data.length)).buffer.asUint8List())
      ..add(contents)
      ..add((ByteData(4)..setUint32(0, crc ^ 0xffffffff)).buffer.asUint8List());
  }

  chunk('IHDR', [
    ...(ByteData(8)
          ..setUint32(0, width)
          ..setUint32(4, height))
        .buffer
        .asUint8List(),
    if (rgba) ...[8, 6] else ...[1, 0],
    0,
    0,
    0,
  ]);
  chunk('tEXt', ascii.encode('Comment\x00$_secret'));
  final stride = 1 + (rgba ? width * 4 : (width + 7) ~/ 8);
  final pixels = Uint8List(height * stride);
  if (rgba) {
    final random = Random(721);
    for (var i = 0; i < pixels.length; i++) {
      if (i % stride != 0) pixels[i] = random.nextInt(256);
    }
  }
  chunk('IDAT', zlib.encode(pixels));
  chunk('IEND', []);
  return bytes.takeBytes();
}

Matcher _issue(SceneImageIssue issue) =>
    throwsA(isA<SceneImageException>().having((e) => e.issue, 'issue', issue));

(int, int) _dimensions(Uint8List png) {
  expect(png.take(8), _signature);
  final data = ByteData.sublistView(png);
  return (data.getUint32(16), data.getUint32(20));
}

class _Selector extends FileSelectorPlatform {
  XFile? file;
  int calls = 0;
  List<XTypeGroup>? types;

  @override
  Future<XFile?> openFile({
    List<XTypeGroup>? acceptedTypeGroups,
    String? initialDirectory,
    String? confirmButtonText,
  }) async {
    calls++;
    types = acceptedTypeGroups;
    return file;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'small PNG, JPEG and WebP are re-encoded and metadata stays local',
    () async {
      final png = _png(8, 4);
      final jpeg = base64Decode(_jpeg);
      expect(latin1.decode(png), contains(_secret));
      expect(latin1.decode(jpeg), contains(_secret));
      for (final (bytes, dimensions) in [
        (png, (8, 4)),
        (jpeg, (2, 4)),
        (base64Decode(_webp), (4, 2)),
      ]) {
        final result = await prepareSceneImage(bytes);
        expect(_dimensions(result), dimensions);
        expect(latin1.decode(result), isNot(contains(_secret)));
        expect(identical(result, bytes), isFalse);
      }
    },
  );

  test(
    'downscales with the source aspect ratio and releases decoded frames',
    () async {
      final created = <ui.Image>[];
      final original = ui.Image.onCreate;
      ui.Image.onCreate = created.add;
      addTearDown(() => ui.Image.onCreate = original);
      for (final (w, h, x, y) in [
        (1920, 1080, 960, 540),
        (1080, 1920, 540, 960),
        (1, 8192, 1, 960),
      ]) {
        expect(_dimensions(await prepareSceneImage(_png(w, h))), (x, y));
      }
      expect(created, isNotEmpty);
      expect(created.every((image) => image.debugDisposed), isTrue);
    },
  );

  test('incompressible RGBA pixels still fit in a 3 MB request', () async {
    final bytes = _png(960, 960, rgba: true);
    expect(bytes.length, greaterThan(3000000));
    final result = await prepareSceneImage(bytes);
    expect(result.length, lessThanOrEqualTo(3000000));
    final (w, h) = _dimensions(result);
    expect(w, h);
    expect(w, inInclusiveRange(640, 960));
  });

  test(
    'rejects excessive bytes and dimensions before allocating a frame',
    () async {
      final original = ui.Image.onCreate;
      var frames = 0;
      ui.Image.onCreate = (_) => frames++;
      addTearDown(() => ui.Image.onCreate = original);
      for (final bytes in [
        Uint8List(_limit + 1),
        _png(8193, 1),
        _png(5000, 4000),
      ]) {
        await expectLater(
          prepareSceneImage(bytes),
          _issue(SceneImageIssue.tooLarge),
        );
      }
      expect(frames, 0);
    },
  );

  test(
    'rejects damaged data, unknown signatures and multi-frame WebP',
    () async {
      for (final bytes in <List<int>>[
        [],
        ascii.encode('<svg/>'),
        _signature,
        [255, 216, 255, 0],
        base64Decode(
          'UklGRoQAAABXRUJQVlA4WAoAAAACAAAAAwAAAQAAQU5JTQYAAAAAAAAAAABBTk1G'
          'KAAAAAAAAAAAAAMAAAEAAGQAAAJWUDhMDwAAAC8DQAAABxD9j/4HIqL/AQBBTk1G'
          'KAAAAAAAAAAAAAMAAAEAAGQAAABWUDhMDwAAAC8DQAAABxDR//4HIqL/AQA=',
        ),
      ]) {
        await expectLater(
          prepareSceneImage(Uint8List.fromList(bytes)),
          _issue(SceneImageIssue.invalid),
        );
      }
    },
  );

  test(
    'file dialog requests one image, respects cancel and limits a growing file',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      final original = FileSelectorPlatform.instance;
      final selector = _Selector();
      FileSelectorPlatform.instance = selector;
      addTearDown(() {
        FileSelectorPlatform.instance = original;
        debugDefaultTargetPlatformOverride = null;
      });
      expect(await SceneImagePicker.pick(), isNull);
      final group = selector.types!.single;
      expect(group.extensions, containsAll(['jpg', 'jpeg', 'png', 'webp']));
      expect(group.uniformTypeIdentifiers, contains('public.jpeg'));
      selector.file = XFile.fromData(_png(24, 12), path: '$_secret.png');
      final result = await SceneImagePicker.pick();
      expect(_dimensions(result!), (24, 12));
      expect(latin1.decode(result), isNot(contains(_secret)));
      selector.file = XFile.fromData(Uint8List(_limit + 1), length: 1);
      await expectLater(
        SceneImagePicker.pick(),
        _issue(SceneImageIssue.tooLarge),
      );
      expect(selector.calls, 3);
    },
  );

  test(
    'Android keeps one dialog and maps cancellation and private provider failures',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      const channel = MethodChannel('io.shiori.nouveau.shiori/scene_image');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      addTearDown(() {
        messenger.setMockMethodCallHandler(channel, null);
        debugDefaultTargetPlatformOverride = null;
      });
      final dialog = Completer<Uint8List?>();
      var calls = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'pick');
        expect(call.arguments, isNull);
        calls++;
        return dialog.future;
      });
      final first = SceneImagePicker.pick();
      expect(await SceneImagePicker.pick(), isNull);
      dialog.complete(null);
      expect(await first, isNull);
      expect(calls, 1);
      for (final (code, issue) in [
        ('too_large', SceneImageIssue.tooLarge),
        ('unavailable', SceneImageIssue.pickerFailed),
      ]) {
        messenger.setMockMethodCallHandler(
          channel,
          (_) async => throw PlatformException(code: code, message: _secret),
        );
        await expectLater(SceneImagePicker.pick(), _issue(issue));
      }
      messenger.setMockMethodCallHandler(
        channel,
        (_) async => base64Decode(_jpeg),
      );
      final result = await SceneImagePicker.pick();
      expect(_dimensions(result!), (2, 4));
      expect(latin1.decode(result), isNot(contains(_secret)));
    },
  );
}
