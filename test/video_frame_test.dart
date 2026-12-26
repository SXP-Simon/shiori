import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart'
    show MethodChannel, MissingPluginException, PlatformException;
import 'package:flutter_test/flutter_test.dart';
import 'package:shiori/services/player/cinema_host.dart';
import 'package:shiori/services/player/video_frame.dart';
import 'package:shiori/ui/player/frame_dialog.dart';
import 'package:shiori_ui/shiori_ui.dart';

Future<Uint8List> _background() async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawColor(const Color(0xFF36565B), BlendMode.src);
  canvas.drawRect(
    const Rect.fromLTWH(0, 0, 152, 360),
    Paint()..color = Colors.amber,
  );
  final picture = recorder.endRecording();
  final image = await picture.toImage(640, 360);
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  picture.dispose();
  return png!.buffer.asUint8List();
}

Future<VideoFrame> _frame(
  Directory root,
  Uint8List png, {
  String cue = 'Shiori · 字幕 · テスト',
}) => VideoFrame.prepare(
  root: root,
  cue: cue,
  style: const NouveauCaptionStyle(),
  locale: const Locale('zh'),
  direction: TextDirection.ltr,
  write: (path) async {
    await File(path).writeAsBytes(png);
  },
);

Future<Uint8List> _pixels(ui.Image image) async =>
    (await image.toByteData())!.buffer.asUint8List();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('only known screenshot errors are kept local to the capture', () {
    expect(isFrameCaptureError('Error writing screenshot!'), isTrue);
    expect(isFrameCaptureError('Taking screenshot failed.'), isTrue);
    expect(isFrameCaptureError('Error when converting image.'), isTrue);
    expect(isFrameCaptureError('Error opening file'), isFalse);
    expect(
      isFrameCaptureError('Failed to initialize a video decoder'),
      isFalse,
    );
  });
  testWidgets(
    'macOS keeps video acceleration only with a usable graphics context',
    (tester) async {
      const cinema = MethodChannel('io.shiori.nouveau.shiori/cinema');
      final messenger = tester.binding.defaultBinaryMessenger;
      addTearDown(() => messenger.setMockMethodCallHandler(cinema, null));
      // Custom hosts can omit the native method altogether.
      messenger.setMockMethodCallHandler(
        cinema,
        (_) async => throw MissingPluginException(),
      );
      expect(
        (await macOSVideoConfiguration()).enableHardwareAcceleration,
        isFalse,
      );
      for (final available in [true, false, null]) {
        messenger.setMockMethodCallHandler(cinema, (call) async {
          expect(call.method, 'supportsAcceleratedVideo');
          if (available == null) throw PlatformException(code: 'no_context');
          return available;
        });
        final config = await macOSVideoConfiguration();
        expect(config.enableHardwareAcceleration, available == true);
        expect(config.hwdec, available == true ? isNull : 'no');
      }
    },
  );

  test(
    'one native frame yields two lossless variants and no retained preview',
    () async {
      final root = await Directory.systemTemp.createTemp('shiori-test-');
      addTearDown(() => root.delete(recursive: true));
      final png = await _background();
      final frame = await _frame(root, png);
      final raw = await frame.export(captions: false);
      final captioned = await frame.export(captions: true);
      expect(await raw.readAsBytes(), orderedEquals(png));
      expect(frame.size, const Size(640, 360));
      expect(captioned.path, endsWith('-cc.png'));
      expect(await frame.export(captions: true), same(captioned));
      final codec = await ui.instantiateImageCodec(
        await captioned.readAsBytes(),
      );
      final image = (await codec.getNextFrame()).image;
      expect((image.width, image.height), (640, 360));
      final before = await _pixels(frame.image);
      final after = await _pixels(image);
      var changed = 0;
      var white = 0;
      for (var i = 0; i < before.length; i += 4) {
        if (after[i] == before[i] &&
            after[i + 1] == before[i + 1] &&
            after[i + 2] == before[i + 2]) {
          continue;
        }
        final x = i ~/ 4 % 640;
        final y = i ~/ 4 ~/ 640;
        if (x < 22 || x > 618 || y < 280 || y > 348) {
          fail('Changed a non-caption pixel at ($x, $y)');
        }
        changed++;
        if (after[i] >= 220 && after[i + 1] >= 220 && after[i + 2] >= 220) {
          white++;
        }
      }
      expect(changed, greaterThan(250));
      expect(white, greaterThan(50));
      image.dispose();
      codec.dispose();
      await frame.dispose();
      expect(await root.list().isEmpty, isTrue);
    },
  );

  test('empty and whitespace-only cues leave the original intact', () async {
    expect(visibleCue(['  ', '\n', '']), '');
    expect(visibleCue(['  first ', '   ', '第二行']), 'first\n第二行');
    final root = await Directory.systemTemp.createTemp('shiori-test-');
    addTearDown(() => root.delete(recursive: true));
    final frame = await _frame(root, await _background(), cue: '');
    expect(await frame.export(captions: true), same(frame.original));
    await frame.dispose();
    await expectLater(_frame(root, Uint8List(0)), throwsA(anything));
    expect(await root.list().isEmpty, isTrue);
  });

  for (final (size, cue) in [
    (const Size(320, 570), '一句字幕'),
    (const Size(770, 320), 'Shiori · テスト'),
    (const Size(384, 680), ''),
  ]) {
    testWidgets('preview at $size saves exactly the selected image', (
      tester,
    ) async {
      final root = Directory.systemTemp.createTempSync('shiori-test-');
      addTearDown(() => root.deleteSync(recursive: true));
      final frame = (await tester.runAsync(() async {
        final snapshot = await _frame(root, await _background(), cue: cue);
        await snapshot.export(captions: true);
        return snapshot;
      }))!;
      final saved = <String>[];
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: buildNouveauTheme(BotanicalPalette.celadon, Brightness.dark),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (_) => FrameDialog(
                    position: const Duration(seconds: 127),
                    capture: () async => frame,
                    save: (file) async {
                      saved.add(file.path);
                      return true;
                    },
                  ),
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(find.textContaining('640 × 360'), findsOneWidget);
      expect(find.textContaining('02:07'), findsOneWidget);
      expect(
        find.text('With subtitles'),
        cue.isEmpty ? findsNothing : findsOneWidget,
      );
      await tester.ensureVisible(find.text('Save image'));
      await tester.tap(find.text('Save image'));
      await tester.pumpAndSettle();
      expect(saved, hasLength(1));
      expect(saved.first.endsWith('-cc.png'), cue.isNotEmpty);
      if (cue.isNotEmpty) {
        await tester.tap(find.text('Original'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Save image'));
        await tester.tap(find.text('Save image'));
        await tester.pumpAndSettle();
        expect(saved.last, frame.original.path);
        expect(saved, hasLength(2));
      }
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }
}
