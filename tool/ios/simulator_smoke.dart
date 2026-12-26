import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/main.dart' as shiori;
import 'package:shiori/ui/anilist/profile.dart';
import 'package:shiori/ui/screens/anilist_media_detail_screen.dart';

void main(List<String> arguments) {
  if (!kDebugMode || !Platform.isIOS) {
    throw UnsupportedError('This target is for debug iOS simulator builds.');
  }

  shiori.main(arguments);
  _record('started');
  var coldShown = false;
  Timer.periodic(const Duration(milliseconds: 250), (timer) {
    final root = WidgetsBinding.instance.rootElement;
    if (root == null) return;
    if (!coldShown && _showsRoute(root, _coldRoute)) {
      _record('cold');
      coldShown = true;
    } else if (coldShown && _showsRoute(root, _warmRoute)) {
      _record('warm');
      timer.cancel();
    }
  });
}

bool _coldRoute(Widget widget) =>
    widget is AniListMediaDetailScreen && widget.mediaId == 1;

bool _warmRoute(Widget widget) =>
    widget is AniListProfileScreen &&
    widget.initial.kind == AniListKind.character &&
    widget.initial.id == 1;

bool _showsRoute(Element element, bool Function(Widget) matches) {
  if (matches(element.widget)) {
    final route = ModalRoute.of(element);
    return route?.isCurrent == true && route?.animation?.isCompleted == true;
  }

  var found = false;
  element.debugVisitOnstageChildren((child) {
    if (!found) found = _showsRoute(child, matches);
  });
  return found;
}

void _record(String event) {
  final name = '${Directory.systemTemp.path}/shiori-smoke-$event';
  File('$name.tmp').writeAsStringSync('$pid\n', flush: true);
  File('$name.tmp').renameSync(name);
  debugPrint('Shiori iOS smoke: $event (pid $pid)');
}
