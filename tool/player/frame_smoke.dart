import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:shiori/services/player/cinema_host.dart';
import 'package:shiori/services/player/video_frame.dart';
import 'package:shiori_ui/shiori_ui.dart';

/// Check decoded pixels through the platform player and Flutter compositor.
Future<void> verifyVideoFrame(
  OverlayState overlay, {
  required File Function(String) file,
  required void Function(String) onStage,
}) async {
  var stage = '';
  void enter(String value) {
    stage = value;
    onStage(value);
  }

  enter('initialize media_kit');
  MediaKit.ensureInitialized();
  final player = Player();
  OverlayEntry? entry;
  VideoFrame? frame;
  try {
    // On a virtual Mac, use the same graphics capability check as the app.
    final configuration = Platform.isMacOS
        ? await macOSVideoConfiguration()
        : const VideoControllerConfiguration(hwdec: 'no');
    onStage(
      'hardware acceleration: ${configuration.enableHardwareAcceleration}',
    );
    final controller = VideoController(player, configuration: configuration);
    overlay.insert(
      entry = OverlayEntry(
        builder: (_) => Positioned.fill(
          child: Video(
            controller: controller,
            controls: NoVideoControls,
            wakelock: false,
          ),
        ),
      ),
    );

    enter('open local H.264 fixture');
    await player.open(Media(file('fixture.mp4').path), play: false);
    await player.setSubtitleTrack(
      SubtitleTrack.data(
        '1\n00:00:00,000 --> 00:00:07,500\nSmoke subtitle\n中文测试\n\n',
      ),
    );
    await player.play();
    enter('wait for the first video frame and bilingual cue');
    await controller.waitUntilFirstFrameRendered.timeout(
      const Duration(seconds: 12),
    );
    await _waitFor(
      () =>
          player.state.position.inMilliseconds >= 300 &&
          _isBilingual(visibleCue(player.state.subtitle)),
    );
    enter('pause on the cue');
    await player.pause();
    await _waitFor(() => !player.state.playing);
    final cue = visibleCue(player.state.subtitle);
    if (!_isBilingual(cue)) throw StateError('Paused cue was "$cue"');

    enter('capture the paused video at its original resolution');
    frame = await VideoFrame.capture(
      player: player,
      cue: cue,
      style: const NouveauCaptionStyle(),
      locale: const Locale('zh', 'CN'),
      direction: TextDirection.ltr,
    );
    await frame.original.copy(file('original.png').path);
    final captioned = await frame.export(captions: true);
    await captioned.copy(file('captioned.png').path);
    enter('check PNG dimensions, video colors and rendered captions');
    await _checkEvidence(frame, captioned);
    enter('resume, switch off the subtitles and seek');
    await player.setSubtitleTrack(SubtitleTrack.no());
    await player.seek(const Duration(seconds: 4));
    await player.play();
    await _waitFor(
      () =>
          player.state.position.inMilliseconds > 4300 &&
          visibleCue(player.state.subtitle).isEmpty,
    );
  } catch (error) {
    throw StateError('$stage: $error (player state: ${player.state})');
  } finally {
    entry?.remove();
    entry?.dispose();
    await frame?.dispose();
    await player.dispose();
  }
}

bool _isBilingual(String cue) =>
    cue.contains('Smoke subtitle') && cue.contains('中文测试');

Future<void> _waitFor(bool Function() ready) async {
  for (var attempt = 0; attempt < 60; attempt++) {
    if (ready()) return;
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  throw TimeoutException('Expected player state was never reached');
}

Future<void> _checkEvidence(VideoFrame frame, File captioned) async {
  const width = 320;
  const height = 180;
  if (frame.image.width != width || frame.image.height != height) {
    throw StateError('Unexpected original size: ${frame.size}');
  }
  final original = (await frame.image.toByteData())!;
  final red = (30 * width + 40) * 4;
  final blue = (30 * width + 280) * 4;
  if (original.getUint8(red) < original.getUint8(red + 2) + 100 ||
      original.getUint8(blue + 2) < original.getUint8(blue) + 100 ||
      original.getUint8(red + 3) != 255) {
    throw StateError('Raw capture did not preserve the fixture color bars');
  }

  final codec = await ui.instantiateImageCodec(await captioned.readAsBytes());
  final image = (await codec.getNextFrame()).image;
  try {
    if (image.width != width || image.height != height) {
      throw StateError('Caption export changed image dimensions');
    }
    final output = (await image.toByteData())!;
    var changed = 0;
    for (var i = 0; i < original.lengthInBytes; i += 4) {
      if (original.getUint32(i) == output.getUint32(i)) continue;
      if (i < width * height * 2) {
        throw StateError('Pixels changed above the caption region');
      }
      changed++;
    }
    if (changed < 25) {
      throw StateError('Bilingual captions did not change pixels');
    }
  } finally {
    image.dispose();
    codec.dispose();
  }
}
