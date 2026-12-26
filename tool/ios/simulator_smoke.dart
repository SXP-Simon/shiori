import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/main.dart' as shiori;
import 'package:shiori/ui/anilist/profile.dart';
import 'package:shiori/ui/screens/anilist_media_detail_screen.dart';

import '../player/frame_smoke.dart';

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
  try {
    await verifyVideoFrame(
      overlay,
      file: _file,
      onStage: (stage) => _writeEvidence('capture-stage', '$stage\n'),
    );
    _record('capture');
  } catch (error, stack) {
    _writeEvidence('capture-error', '$error\n$stack\n');
    debugPrint('Shiori iOS smoke: capture failed: $error');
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
