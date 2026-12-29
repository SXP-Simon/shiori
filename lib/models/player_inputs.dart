import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Logical keys keep bindings independent of the keyboard's physical layout.
/// Store modifiers separately so a bare key never matches a modified chord.
@immutable
class PlayerKey {
  const PlayerKey(this.key, [this.modifiers = 0]);

  final LogicalKeyboardKey key;
  final int modifiers;
  static const ctrl = 1, alt = 2, shift = 4, meta = 8;

  static PlayerKey? capture(LogicalKeyboardKey key) {
    if (!_valid(key)) return null;
    final keyboard = HardwareKeyboard.instance;
    return PlayerKey(
      key,
      (keyboard.isControlPressed ? ctrl : 0) |
          (keyboard.isAltPressed ? alt : 0) |
          (keyboard.isShiftPressed ? shift : 0) |
          (keyboard.isMetaPressed ? meta : 0),
    );
  }

  // Reserve Tab for focus traversal and never bind a modifier by itself.
  static bool _valid(LogicalKeyboardKey key) =>
      key.keyLabel.isNotEmpty &&
      !const [
        LogicalKeyboardKey.unidentified,
        LogicalKeyboardKey.tab,
        LogicalKeyboardKey.control,
        LogicalKeyboardKey.controlLeft,
        LogicalKeyboardKey.controlRight,
        LogicalKeyboardKey.alt,
        LogicalKeyboardKey.altLeft,
        LogicalKeyboardKey.altRight,
        LogicalKeyboardKey.altGraph,
        LogicalKeyboardKey.meta,
        LogicalKeyboardKey.metaLeft,
        LogicalKeyboardKey.metaRight,
        LogicalKeyboardKey.shift,
        LogicalKeyboardKey.shiftLeft,
        LogicalKeyboardKey.shiftRight,
        LogicalKeyboardKey.capsLock,
        LogicalKeyboardKey.numLock,
        LogicalKeyboardKey.scrollLock,
        LogicalKeyboardKey.fn,
        LogicalKeyboardKey.fnLock,
      ].contains(key);

  static PlayerKey? _read(Object? raw) {
    if (raw case [int id, int flags] when id > 0 && flags >= 0 && flags < 16) {
      final key =
          LogicalKeyboardKey.findKeyByKeyId(id) ??
          (id <= 0x10ffff ? LogicalKeyboardKey(id) : null);
      if (key != null && _valid(key)) return PlayerKey(key, flags);
    }
    return null;
  }

  @override
  bool operator ==(Object other) =>
      other is PlayerKey && key == other.key && modifiers == other.modifiers;
  @override
  int get hashCode => Object.hash(key, modifiers);
}

enum PlayerCommand {
  toggle([
    PlayerKey(LogicalKeyboardKey.space),
    PlayerKey(LogicalKeyboardKey.keyK),
    PlayerKey(LogicalKeyboardKey.mediaPlayPause),
  ]),
  play([PlayerKey(LogicalKeyboardKey.mediaPlay)]),
  pause([PlayerKey(LogicalKeyboardKey.mediaPause)]),
  backward([
    PlayerKey(LogicalKeyboardKey.arrowLeft),
    PlayerKey(LogicalKeyboardKey.keyJ),
  ], repeat: true),
  forward([PlayerKey(LogicalKeyboardKey.arrowRight)], repeat: true),
  skipSection([PlayerKey(LogicalKeyboardKey.keyO)]),
  next([
    PlayerKey(LogicalKeyboardKey.keyN),
    PlayerKey(LogicalKeyboardKey.mediaTrackNext),
  ]),
  louder([PlayerKey(LogicalKeyboardKey.arrowUp)], repeat: true),
  quieter([PlayerKey(LogicalKeyboardKey.arrowDown)], repeat: true),
  mute([PlayerKey(LogicalKeyboardKey.keyM)]),
  slower([PlayerKey(LogicalKeyboardKey.keyA)]),
  normal([PlayerKey(LogicalKeyboardKey.keyS)]),
  faster([PlayerKey(LogicalKeyboardKey.keyD)]),
  fullscreen([PlayerKey(LogicalKeyboardKey.keyF)]),
  exitFullscreen([PlayerKey(LogicalKeyboardKey.escape)]),
  info([PlayerKey(LogicalKeyboardKey.keyI)]),
  lock([PlayerKey(LogicalKeyboardKey.keyL)]);

  const PlayerCommand(this.defaults, {this.repeat = false});
  final List<PlayerKey> defaults;
  final bool repeat;
}

enum DoubleTapAction { toggle, backward, forward, fullscreen, none }

enum TapZone {
  left(DoubleTapAction.backward),
  center(DoubleTapAction.toggle),
  right(DoubleTapAction.forward),
  mouse(DoubleTapAction.fullscreen);

  const TapZone(this.initial);
  final DoubleTapAction initial;
}

@immutable
class PlayerInputs {
  const PlayerInputs._(
    this._bindings,
    this._taps,
    this.seekSeconds,
    this.holdRate,
  );
  static const defaults = PlayerInputs._({}, {}, 10, 0);
  static const seekOptions = [5, 10, 15, 30, 60];
  // Zero selects the adaptive speed. A negative value disables the hold.
  static const holdOptions = <double>[0, 1.5, 2, 2.5, 3, 4, -1];

  final Map<PlayerCommand, List<PlayerKey>> _bindings;
  final Map<TapZone, DoubleTapAction> _taps;
  final int seekSeconds;
  final double holdRate;

  List<PlayerKey> keys(PlayerCommand action) =>
      _bindings[action] ?? action.defaults;
  DoubleTapAction tap(TapZone zone) => _taps[zone] ?? zone.initial;

  PlayerCommand? owner(PlayerKey key) {
    for (final command in PlayerCommand.values) {
      if (keys(command).contains(key)) return command;
    }
    return null;
  }

  /// Apply the complete edit in one step, including confirmed transfers.
  PlayerInputs rebind(PlayerCommand command, Iterable<PlayerKey> replacement) {
    final next = replacement.toSet();
    final bindings = {..._bindings};
    for (final other in PlayerCommand.values) {
      final current = keys(other);
      if (other == command) {
        bindings[command] = List.unmodifiable(next);
      } else if (current.any(next.contains)) {
        bindings[other] = List.unmodifiable(
          current.where((k) => !next.contains(k)),
        );
      }
    }
    return PlayerInputs._(bindings, _taps, seekSeconds, holdRate);
  }

  PlayerInputs gestures({
    Map<TapZone, DoubleTapAction>? taps,
    int? seconds,
    double? rate,
  }) => PlayerInputs._(
    _bindings,
    {..._taps, ...?taps},
    seconds ?? seekSeconds,
    rate ?? holdRate,
  );

  String encode() => jsonEncode({
    'bindings': {
      for (final entry in _bindings.entries)
        entry.key.name: [
          for (final chord in entry.value) [chord.key.keyId, chord.modifiers],
        ],
    },
    'taps': {
      for (final entry in _taps.entries) entry.key.name: entry.value.name,
    },
    'seek': seekSeconds,
    'hold': holdRate,
  });

  static PlayerInputs decode(String? raw) {
    if (raw == null) return defaults;
    final Object? data;
    try {
      data = jsonDecode(raw);
    } on FormatException {
      return defaults;
    }
    if (data is! Map) return defaults;
    var result = defaults;
    if (data['bindings'] case final Map bindings) {
      for (final command in PlayerCommand.values) {
        final saved = bindings[command.name];
        if (saved is! List) continue;
        final keys = saved.map(PlayerKey._read).nonNulls.toList();
        // An intentionally empty list disables the command.
        if (keys.isNotEmpty || saved.isEmpty) {
          result = result.rebind(command, keys);
        }
      }
    }
    final taps = <TapZone, DoubleTapAction>{};
    if (data['taps'] case final Map saved) {
      for (final zone in TapZone.values) {
        final action = DoubleTapAction.values.asNameMap()[saved[zone.name]];
        if (action != null) taps[zone] = action;
      }
    }
    final seek = data['seek'];
    final hold = data['hold'];
    return result.gestures(
      taps: taps,
      seconds: seekOptions.where((n) => n == seek).firstOrNull,
      rate: holdOptions.where((n) => n == hold).firstOrNull,
    );
  }
}
