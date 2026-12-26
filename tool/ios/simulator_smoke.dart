import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/main.dart' as shiori;
import 'package:shiori/services/player/video_frame.dart';
import 'package:shiori/ui/anilist/profile.dart';
import 'package:shiori/ui/screens/anilist_media_detail_screen.dart';
import 'package:shiori_ui/shiori_ui.dart';

void main(List<String> arguments) {
  if (!kDebugMode || !Platform.isIOS) {
    throw UnsupportedError('This target is for debug iOS simulator builds.');
  }

  shiori.main(arguments);
  _record('started');
  var coldShown = false;
  var warmShown = false;
  Timer.periodic(const Duration(milliseconds: 250), (timer) {
    final root = WidgetsBinding.instance.rootElement;
    if (root == null) return;
    if (!coldShown && _findRoute(root, _coldRoute) != null) {
      _record('cold');
      coldShown = true;
    } else if (coldShown) {
      final warm = _findRoute(root, _warmRoute);
      if (warm == null) return;
      if (!warmShown) {
        _record('warm');
        warmShown = true;
      }
      // The host requests capture after it has collected the warm screenshot.
      if (_file('capture-request').existsSync()) {
        timer.cancel();
        unawaited(_captureFixture(Overlay.of(warm, rootOverlay: true)));
      }
    }
  });
}

bool _coldRoute(Widget widget) =>
    widget is AniListMediaDetailScreen && widget.mediaId == 1;

bool _warmRoute(Widget widget) =>
    widget is AniListProfileScreen &&
    widget.initial.kind == AniListKind.character &&
    widget.initial.id == 1;

Element? _findRoute(Element element, bool Function(Widget) matches) {
  if (matches(element.widget)) {
    final route = ModalRoute.of(element);
    if (route?.isCurrent == true && route?.animation?.isCompleted == true) {
      return element;
    }
  }

  Element? found;
  element.debugVisitOnstageChildren((child) {
    found ??= _findRoute(child, matches);
  });
  return found;
}

Future<void> _captureFixture(OverlayState overlay) async {
  var stage = '';
  void enter(String value) {
    stage = value;
    _writeEvidence('capture-stage', '$value\n');
  }

  try {
    enter('initialize media_kit');
    MediaKit.ensureInitialized();
    final player = Player();
    OverlayEntry? entry;
    VideoFrame? frame;
    try {
      // The simulator uses software output. Force software H.264 decoding too.
      final controller = VideoController(
        player,
        configuration: const VideoControllerConfiguration(hwdec: 'no'),
      );
      overlay.insert(
        entry = OverlayEntry(
          builder: (_) => Positioned.fill(
            child: Video(controller: controller, controls: NoVideoControls),
          ),
        ),
      );

      enter('open local H.264 fixture');
      await player.open(Media(_file('fixture.mp4').path), play: false);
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

      enter('capture the paused video through the Darwin raw path');
      frame = await VideoFrame.capture(
        player: player,
        cue: cue,
        style: const NouveauCaptionStyle(),
        locale: const Locale('zh', 'CN'),
        direction: TextDirection.ltr,
      );
      await frame.original.copy(_file('original.png').path);
      final captioned = await frame.export(captions: true);
      await captioned.copy(_file('captioned.png').path);
      enter('check PNG dimensions, video colors and rendered captions');
      await _checkEvidence(frame, captioned);
    } catch (error) {
      throw StateError('$stage: $error (player state: ${player.state})');
    } finally {
      entry?.remove();
      entry?.dispose();
      await frame?.dispose();
      await player.dispose();
    }
    _record('capture');
  } catch (error, stack) {
    _writeEvidence('capture-error', '$error\n$stack\n');
    debugPrint('Shiori iOS smoke: capture failed: $error');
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
    for (var i = width * height * 2; i < original.lengthInBytes; i += 4) {
      if (original.getUint32(i) != output.getUint32(i)) changed++;
    }
    if (changed < 25) {
      throw StateError('Bilingual captions did not change pixels');
    }
  } finally {
    image.dispose();
    codec.dispose();
  }
}

File _file(String name) =>
    File('${Directory.systemTemp.path}/shiori-smoke-$name');

void _writeEvidence(String event, String value) {
  final file = _file(event);
  File('${file.path}.tmp').writeAsStringSync(value, flush: true);
  File('${file.path}.tmp').renameSync(file.path);
}

void _record(String event) {
  _writeEvidence(event, '$pid\n');
  debugPrint('Shiori iOS smoke: $event (pid $pid)');
}
