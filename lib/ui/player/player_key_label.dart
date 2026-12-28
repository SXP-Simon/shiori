import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/models/player_inputs.dart';

extension PlayerKeyLabel on PlayerKey {
  String label(BuildContext context) => [
    if (modifiers & PlayerKey.ctrl != 0) 'Ctrl',
    if (modifiers & PlayerKey.alt != 0) 'Alt',
    if (modifiers & PlayerKey.shift != 0) 'Shift',
    if (modifiers & PlayerKey.meta != 0) 'Meta',
    switch (key) {
      LogicalKeyboardKey.space => context.tr('空格', 'Space'),
      LogicalKeyboardKey.escape => 'Esc',
      LogicalKeyboardKey.arrowLeft => '←',
      LogicalKeyboardKey.arrowRight => '→',
      LogicalKeyboardKey.arrowUp => '↑',
      LogicalKeyboardKey.arrowDown => '↓',
      LogicalKeyboardKey.mediaPlayPause => context.tr(
        '媒体播放/暂停',
        'Media play/pause',
      ),
      LogicalKeyboardKey.mediaPlay => context.tr('媒体播放', 'Media play'),
      LogicalKeyboardKey.mediaPause => context.tr('媒体暂停', 'Media pause'),
      LogicalKeyboardKey.mediaTrackNext => context.tr('下一曲', 'Next track'),
      _ => key.keyLabel,
    },
  ].join(' + ');
}
