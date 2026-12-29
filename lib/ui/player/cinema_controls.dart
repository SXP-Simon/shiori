import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart' show Player;
import 'package:media_kit_video/media_kit_video.dart'
    show VideoState, exitFullscreen, isFullscreen, toggleFullscreen;
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/models/player_inputs.dart';
import 'package:shiori/models/playback_sections.dart';
import 'package:shiori/services/player/section_skip.dart';
import 'package:shiori/ui/player/skip_controls.dart';
import 'package:shiori/services/player/cinema_host.dart';
import 'package:shiori/services/player/video_frame.dart';
import 'package:shiori/ui/player/cinema_swipe_seek.dart';
import 'package:shiori/ui/player/player_key_label.dart';
import 'package:shiori/ui/player/player_overlays.dart';

bool cinemaMobileInline(BuildContext context) =>
    !isFullscreen(context) &&
    (Theme.of(context).platform == TargetPlatform.android ||
        Theme.of(context).platform == TargetPlatform.iOS);

/// Built inside each Video route so layout follows the actual surface, not
/// the size of the underlying screen or a desktop window including its rail.
class CinemaControls extends StatefulWidget {
  const CinemaControls({
    super.key,
    required this.video,
    this.inputs = PlayerInputs.defaults,
    required this.player,
    required this.window,
    required this.style,
    required this.title,
    this.subtitle,
    this.showAmbientClock = true,
    this.clockText,
    required this.speed,
    required this.subtitles,
    required this.next,
    this.onNext,
    this.onPauseRequested,
    this.onSpeedStep,
    required this.seek,
    required this.seekTo,
    this.skipSettings,
    this.onForward,
    this.onSkipSettings,
    this.skips,
    this.onSection,
    required this.capture,
    required this.float,
    this.sources,
    this.onEpisodes,
    this.onMore,
    this.moreActive,
    this.showInfo,
    this.onToggleInfo,
    this.sourceLabelBuilder,
    this.deviceControls,
    this.swipeSeek,
    this.locked,
    this.onLockChanged,
  });

  final VideoState video;
  final PlayerInputs inputs;
  final Player player;
  final ValueListenable<CinemaMode> window;
  final ValueListenable<NouveauCaptionStyle> style;
  final ValueListenable<String> title;
  final ValueListenable<String>? subtitle;
  final bool showAmbientClock;
  final String? clockText;
  final Widget speed;
  final Widget subtitles;
  final Widget next;
  final VoidCallback? onNext;

  /// Notifies the host before a user pause, independently of the player's
  /// playing stream, which also stops at the end of a file.
  final VoidCallback? onPauseRequested;
  final ValueChanged<int>? onSpeedStep;
  final ValueChanged<int> seek;
  final ValueChanged<Duration> seekTo;
  final ValueListenable<SkipSettings>? skipSettings;
  final ValueChanged<int>? onForward;
  final ValueChanged<BuildContext>? onSkipSettings;
  final SectionSkip? skips;
  final VoidCallback? onSection;
  final ValueChanged<BuildContext> capture;
  final ValueChanged<BuildContext> float;
  final ValueChanged<BuildContext>? sources;
  final ValueChanged<BuildContext>? onEpisodes;
  final ValueChanged<BuildContext>? onMore;
  final ValueListenable<bool>? moreActive;
  final ValueListenable<bool>? showInfo;
  final VoidCallback? onToggleInfo;
  final String Function(BuildContext)? sourceLabelBuilder;
  final CinemaDeviceControls? deviceControls;
  final CinemaSwipeSeek? swipeSeek;
  final ValueListenable<bool>? locked;
  final ValueChanged<bool>? onLockChanged;

  @override
  State<CinemaControls> createState() => _CinemaControlsState();
}

class _CinemaControlsState extends State<CinemaControls> {
  final _visibleBars = ValueNotifier(false);
  final _localLocked = ValueNotifier(false);
  Timer? _lockHintTimer;
  bool _lockHintVisible = false;
  bool _lockBackNotice = false;
  final _focus = FocusNode(debugLabel: 'CinemaControls');
  Timer? _hideBars;
  bool _holdingBars = false;
  int? _seekGeneration;
  Timer? _hideFeedback;
  final _feedback = ValueNotifier<IconData?>(null);
  Timer? _tapTimeout;
  ({Offset point, TapZone zone, int? generation, Duration? target})? _lastTap;

  FocusNode get _playerFocus => widget.video.widget.focusNode ?? _focus;

  void _showBars() {
    _feedback.value = null;
    _visibleBars.value = true;
    _hideBars?.cancel();
    _hideBars = Timer(const Duration(seconds: 3), () {
      final focus = FocusManager.instance.primaryFocus?.context;
      if (_holdingBars ||
          MediaQuery.accessibleNavigationOf(context) ||
          focus?.findAncestorWidgetOfExactType<NouveauCinemaSeekBar>() !=
              null) {
        return;
      }
      _hide();
    });
  }

  void _hide() {
    _holdingBars = false;
    _hideBars?.cancel();
    _visibleBars.value = false;
  }

  void _cancelTap() {
    _tapTimeout?.cancel();
    _lastTap = null;
  }

  bool get _canPlay => widget.swipeSeek?.available() ?? true;

  void _playOrPause() {
    if (widget.player.state.playing) widget.onPauseRequested?.call();
    unawaited(widget.player.playOrPause());
  }

  void _togglePlayback() {
    if (!_canPlay) return;
    _cancelTap();
    final playing = widget.player.state.playing;
    _playOrPause();
    if (_visibleBars.value) return;
    _feedback.value = playing ? Icons.pause_rounded : Icons.play_arrow_rounded;
    _hideFeedback?.cancel();
    _hideFeedback = Timer(const Duration(milliseconds: 450), () {
      _feedback.value = null;
    });
  }

  // Only the empty surface receives taps. Wait for the second tap before
  // mounting buttons, so the first tap cannot put a button under the finger.
  void _tap(TapUpDetails tap, double width, bool desktop) {
    final point = tap.localPosition;
    final zone = switch (point.dx / width) {
      _ when desktop && tap.kind == PointerDeviceKind.mouse => TapZone.mouse,
      < 1 / 3 => TapZone.left,
      > 2 / 3 => TapZone.right,
      _ => TapZone.center,
    };
    final seek = widget.swipeSeek;
    final generation = seek?.generation;
    final previous = _lastTap;
    _cancelTap();
    Duration? target;
    if (previous != null &&
        previous.generation == generation &&
        previous.zone == zone &&
        (previous.point - point).distance <= kDoubleTapSlop) {
      final action = widget.inputs.tap(zone);
      if (action == DoubleTapAction.none) return;
      if (action == DoubleTapAction.fullscreen) {
        unawaited(toggleFullscreen(context));
        return;
      }
      if (action == DoubleTapAction.toggle) {
        _togglePlayback();
        return;
      }
      final seconds = widget.inputs.seekSeconds;
      final delta = action == DoubleTapAction.backward ? -seconds : seconds;
      if (seek == null) {
        widget.seek(delta);
        return;
      }
      target = seek.skip(delta, from: previous.target);
      if (target == null) return;
    }
    _lastTap = (
      point: point,
      zone: zone,
      generation: generation,
      target: target,
    );
    _tapTimeout = Timer(kDoubleTapTimeout, () {
      _lastTap = null;
      if (target != null ||
          generation != widget.swipeSeek?.generation ||
          widget.window.value == CinemaMode.floating ||
          _isLocked ||
          ModalRoute.of(context)?.isCurrent == false) {
        return;
      }
      if (zone == TapZone.mouse) {
        _togglePlayback();
      } else if (_visibleBars.value) {
        _hide();
      } else {
        _showBars();
      }
    });
  }

  // Resolve shortcuts before a focused button consumes Space. Stay within the
  // active player route and leave text input, dialogs and menus alone.
  final _pressed = <PhysicalKeyboardKey, PlayerKey>{};

  KeyEventResult _handleKey(KeyEvent event) {
    final physical = event.physicalKey;
    if (event is KeyUpEvent) {
      _pressed.remove(physical);
      return KeyEventResult.ignored;
    }
    final focus = FocusManager.instance.primaryFocus?.context;
    if (event.synthesized ||
        !_playerFocus.hasFocus ||
        widget.window.value == CinemaMode.floating ||
        widget.window.value == CinemaMode.entering ||
        ModalRoute.isCurrentOf(context) == false ||
        focus == null ||
        focus.widget is EditableText ||
        focus.findAncestorWidgetOfExactType<EditableText>() != null) {
      _pressed.remove(physical);
      return KeyEventResult.ignored;
    }

    final key = PlayerKey.capture(event.logicalKey);
    if (key == null) return KeyEventResult.ignored;
    final command = widget.inputs.owner(key);
    if (command == null || (_isLocked && command != PlayerCommand.lock)) {
      return KeyEventResult.ignored;
    }
    // Releasing Ctrl while holding an ignored Ctrl+Right must not start a seek.
    if (event is KeyRepeatEvent) {
      if (_pressed[physical] != key) return KeyEventResult.ignored;
      if (!command.repeat) return KeyEventResult.handled;
    }
    final player = widget.player;
    final action = switch (command) {
      PlayerCommand.toggle => _togglePlayback,
      PlayerCommand.play => () {
        if (_canPlay) unawaited(player.play());
      },
      PlayerCommand.pause => () {
        if (!_canPlay) return;
        widget.onPauseRequested?.call();
        unawaited(player.pause());
      },
      PlayerCommand.backward => () => widget.seek(-widget.inputs.seekSeconds),
      PlayerCommand.forward => () => widget.seek(widget.inputs.seekSeconds),
      PlayerCommand.next => widget.onNext,
      PlayerCommand.skipSection => switch (widget.skips?.value?.notice) {
        SkipNotice.offer || SkipNotice.undo => widget.onSection,
        SkipNotice.countdown => widget.skips?.dismiss,
        _ => null,
      },
      PlayerCommand.louder => () => _setVolume(player, player.state.volume + 5),
      PlayerCommand.quieter => () => _setVolume(
        player,
        player.state.volume - 5,
      ),
      PlayerCommand.mute => () => _toggleMute(player),
      PlayerCommand.slower => () => widget.onSpeedStep?.call(-1),
      PlayerCommand.normal => () => widget.onSpeedStep?.call(0),
      PlayerCommand.faster => () => widget.onSpeedStep?.call(1),
      PlayerCommand.fullscreen => () => toggleFullscreen(context),
      PlayerCommand.exitFullscreen =>
        isFullscreen(context) ? () => exitFullscreen(context) : null,
      PlayerCommand.info => widget.onToggleInfo,
      PlayerCommand.lock => _toggleLock,
    };
    if (action == null) return KeyEventResult.ignored;
    _pressed[physical] = key;
    _cancelTap();
    if (command.repeat ||
        command == PlayerCommand.mute ||
        command == PlayerCommand.slower ||
        command == PlayerCommand.normal ||
        command == PlayerCommand.faster) {
      _showBars();
    }
    action();
    return KeyEventResult.handled;
  }

  ValueListenable<bool> get _lockListenable => widget.locked ?? _localLocked;
  bool get _isLocked => _lockListenable.value;

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addEarlyKeyEventHandler(_handleKey);
    _lockListenable.addListener(_handleLockStateChanged);
    if (_isLocked) {
      _lockHintVisible = true;
      _scheduleLockHintHide(const Duration(seconds: 2));
    }
  }

  @override
  void didUpdateWidget(covariant CinemaControls oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.inputs != oldWidget.inputs) {
      _cancelTap();
      _pressed.clear();
    }
    final oldLock = oldWidget.locked ?? _localLocked;
    final newLock = _lockListenable;
    if (oldLock != newLock) {
      oldLock.removeListener(_handleLockStateChanged);
      newLock.addListener(_handleLockStateChanged);
      _handleLockStateChanged();
    }
  }

  @override
  void dispose() {
    FocusManager.instance.removeEarlyKeyEventHandler(_handleKey);
    _lockListenable.removeListener(_handleLockStateChanged);
    _lockHintTimer?.cancel();
    _cancelTap();
    _hideBars?.cancel();
    _hideFeedback?.cancel();
    _feedback.dispose();
    _focus.dispose();
    _visibleBars.dispose();
    _localLocked.dispose();
    super.dispose();
  }

  void _setLocked(bool value) {
    if (_isLocked == value) return;
    if (widget.onLockChanged != null) {
      widget.onLockChanged!(value);
    } else if (widget.locked == null) {
      _localLocked.value = value;
    }
  }

  void _toggleLock() => _setLocked(!_isLocked);

  void _handleLockStateChanged() {
    if (!mounted) return;
    _lockHintTimer?.cancel();
    _cancelTap();
    if (_isLocked) {
      widget.swipeSeek?.cancel();
      setState(() {
        _hide();
        _lockHintVisible = true;
        _lockBackNotice = false;
      });
      _scheduleLockHintHide(const Duration(seconds: 2));
    } else {
      setState(() {
        _lockHintVisible = false;
        _lockBackNotice = false;
        _showBars();
      });
    }
  }

  void _scheduleLockHintHide(Duration delay) {
    _lockHintTimer?.cancel();
    _lockHintTimer = Timer(delay, () {
      if (!mounted) return;
      setState(() {
        _lockHintVisible = false;
        _lockBackNotice = false;
      });
    });
  }

  void _revealLockHint({bool backNotice = false}) {
    if (!_isLocked) return;
    setState(() {
      _lockHintVisible = true;
      if (backNotice) _lockBackNotice = true;
    });
    _scheduleLockHintHide(const Duration(seconds: 3));
  }

  void _toggleLockHint() {
    if (!_isLocked) return;
    if (_lockHintVisible) {
      _lockHintTimer?.cancel();
      setState(() {
        _lockHintVisible = false;
        _lockBackNotice = false;
      });
    } else {
      _revealLockHint();
    }
  }

  // Subscribe only while the bars are visible. Decoder ticks should never
  // rebuild the title, captions, or the rest of the transport controls.
  Widget _clock(
    Widget Function(Duration position, Duration duration) builder, {
    bool secondsOnly = false,
  }) {
    final player = widget.player;
    final positions = secondsOnly
        ? player.stream.position.distinct((a, b) => a.inSeconds == b.inSeconds)
        : player.stream.position;
    return StreamBuilder<Duration>(
      key: ObjectKey(player),
      stream: player.stream.duration,
      initialData: player.state.duration,
      builder: (_, duration) => StreamBuilder<Duration>(
        stream: positions,
        initialData: player.state.position,
        builder: (_, clock) => builder(
          clock.data ?? Duration.zero,
          duration.data ?? Duration.zero,
        ),
      ),
    );
  }

  Widget _timeline(
    NouveauCinemaLayout layout,
    NouveauCinemaControlsStyle style,
  ) {
    final player = widget.player;
    final seek = widget.swipeSeek;
    final timeline = _clock(
      (position, duration) => StreamBuilder<Duration>(
        stream: player.stream.buffer,
        initialData: player.state.buffer,
        builder: (context, buffer) => NouveauCinemaSeekBar(
          style: style,
          height: layout.seekHeight,
          desktop: layout.desktop,
          duration: duration,
          buffered: buffer.data ?? Duration.zero,
          position: position,
          step: Duration(seconds: widget.inputs.seekSeconds),
          semanticLabel: context.tr('播放进度', 'Playback position'),
          onSeekStart: () {
            _seekGeneration = widget.swipeSeek?.generation;
            widget.skips?.manualSeek();
          },
          onSeek: (target) {
            // The player is reused for every episode and source. An old
            // pointer release must never seek the newly opened stream.
            if (!_visibleBars.value ||
                _isLocked ||
                !_canPlay ||
                _seekGeneration != widget.swipeSeek?.generation) {
              return;
            }
            widget.seekTo(target);
            _showBars();
          },
        ),
      ),
    );
    if (seek == null) return timeline;
    // A cancelled preview has no onSeek callback. Track raw contact only
    // for the host's section policy, leaving gesture handling to the bar.
    return Listener(
      onPointerDown: (event) => seek.beginTimeline(event.pointer),
      onPointerUp: (event) => seek.endTimeline(event.pointer),
      onPointerCancel: (event) => seek.endTimeline(event.pointer),
      child: timeline,
    );
  }

  Widget _captions(
    bool pip, {
    required bool locked,
    required NouveauCinemaLayout layout,
  }) {
    final player = widget.player;
    return StreamBuilder<List<String>>(
      stream: player.stream.subtitle,
      initialData: player.state.subtitle,
      builder: (_, snapshot) {
        final cue = visibleCue(snapshot.data ?? const []);
        if (cue.isEmpty) return const SizedBox.shrink();
        return ValueListenableBuilder(
          valueListenable: widget.style,
          builder: (context, style, _) => ListenableBuilder(
            listenable: Listenable.merge([
              _visibleBars,
              widget.swipeSeek?.visible,
              widget.skips,
              widget.showInfo,
            ]),
            builder: (context, _) {
              final previewing =
                  !pip && !locked && widget.swipeSeek?.visible.value == true;
              final bars = !pip && !locked && !previewing && _visibleBars.value;
              final hint = widget.skips?.value;
              final noticeVisible =
                  !pip &&
                  !locked &&
                  !previewing &&
                  widget.showInfo?.value != true &&
                  hint != null &&
                  (!hint.controlsOnly || bars);
              return NouveauCinemaCaption(
                cue: cue,
                style: style,
                pip: pip,
                controlsHeight: previewing
                    ? 0
                    : layout.captionBottomFor(
                        barsVisible: bars,
                        noticeVisible: noticeVisible,
                      ),
                controlsTop: previewing
                    ? layout.previewCaptionTop
                    : bars
                    ? layout.captionTop
                    : 0,
              );
            },
          ),
        );
      },
    );
  }

  Widget _buildTitleBar(BuildContext context, List<Widget> actions) {
    final subtitleListenable = widget.subtitle;
    void onBack() {
      if (isFullscreen(context)) {
        exitFullscreen(context);
      } else {
        Navigator.of(context).maybePop();
      }
    }

    if (cinemaMobileInline(context)) {
      // The inline workbench already shows title, episode and episode list.
      return NouveauCinemaTopBar(title: '', onBack: onBack, trailing: actions);
    }
    return ValueListenableBuilder<String>(
      valueListenable: widget.title,
      builder: (context, title, _) {
        if (subtitleListenable == null) {
          return NouveauCinemaTopBar(
            title: title,
            showAmbientClock: widget.showAmbientClock,
            clockText: widget.clockText,
            trailing: actions,
            onBack: onBack,
          );
        }
        return ValueListenableBuilder<String>(
          valueListenable: subtitleListenable,
          builder: (context, subtitle, _) => NouveauCinemaTopBar(
            title: title,
            subtitle: subtitle,
            showAmbientClock: widget.showAmbientClock,
            clockText: widget.clockText,
            trailing: actions,
            onBack: onBack,
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: widget.window,
    builder: (context, mode, _) => LayoutBuilder(
      builder: (context, box) {
        final style = NouveauCinemaControlsStyle.of(context);
        final pip = mode == CinemaMode.floating;
        final locked = !pip && _isLocked;
        final desktop = switch (Theme.of(context).platform) {
          TargetPlatform.android || TargetPlatform.iOS => false,
          _ => true,
        };
        final inline = cinemaMobileInline(context);
        final layout = NouveauCinemaLayout(
          size: box.biggest,
          desktop: desktop,
          inline: inline,
          safeArea: isFullscreen(context)
              ? MediaQuery.paddingOf(context)
              : EdgeInsets.zero,
        );
        final showEpisodes = !inline && widget.onEpisodes != null;
        // The toolbar unmounts after three seconds. A menu can outlive it
        // and open the capture dialog, which checks the player's route on
        // dismissal before resuming playback. Keep the surface context.
        final moreButton = widget.onMore == null
            ? null
            : widget.moreActive == null
            ? NouveauCinemaMoreButton(onTap: () => widget.onMore!(context))
            : ValueListenableBuilder<bool>(
                valueListenable: widget.moreActive!,
                builder: (_, active, _) => NouveauCinemaMoreButton(
                  active: active,
                  onTap: () => widget.onMore!(context),
                ),
              );
        Widget forward(int seconds) => NouveauCinemaSkipButton(
          seconds: seconds,
          tooltip: context.tr('前进 $seconds 秒', 'Skip $seconds seconds'),
          onTap: () => (widget.onForward ?? widget.seek)(seconds),
          onLongPress: widget.onSkipSettings == null
              ? null
              : () => widget.onSkipSettings!(context),
        );
        final actions = <Widget>[
          if (layout.volumeInTopBar)
            _DesktopVolume(widget.player, compact: true),
          if (widget.skipSettings case final settings?)
            ValueListenableBuilder(
              valueListenable: settings,
              builder: (_, value, _) => forward(value.forwardSeconds),
            )
          else
            forward(85),
          if (widget.sources != null && isFullscreen(context))
            NouveauCinemaIconButton(
              tooltip: context.tr('播放线路', 'Playback sources'),
              icon: Icons.dns_rounded,
              onPressed: () => widget.sources!(context),
            ),
          if (mode == CinemaMode.inline)
            NouveauCinemaIconButton(
              tooltip: context.tr('小窗播放', 'Picture-in-picture'),
              icon: Icons.picture_in_picture_alt_outlined,
              onPressed: () => widget.float(context),
            ),
          ?moreButton,
        ];
        final top = _buildTitleBar(context, actions);
        // Read the latest player snapshot when the controls reappear. There
        // are no stream subscriptions while these actions are offstage.
        Widget bottom() => NouveauCinemaTransport(
          playPause: StreamBuilder<bool>(
            key: ObjectKey(widget.player),
            stream: widget.player.stream.playing,
            initialData: widget.player.state.playing,
            builder: (_, playing) => NouveauCinemaPlayPauseButton(
              playing: playing.data ?? false,
              onPressed: _playOrPause,
              style: style,
            ),
          ),
          next: widget.next,
          volume: desktop && !layout.volumeInTopBar
              ? _DesktopVolume(widget.player)
              : null,
          position: _clock(
            (position, duration) => NouveauCinemaPositionIndicator(
              position: position,
              duration: duration,
              style: style,
            ),
            secondsOnly: true,
          ),
          afterTime: [
            if (layout.showSeekButtons) ...[
              NouveauCinemaIconButton(
                tooltip: context.tr('后退 10 秒', 'Back 10 seconds'),
                icon: Icons.replay_10_rounded,
                onPressed: () => widget.seek(-10),
              ),
              NouveauCinemaIconButton(
                tooltip: context.tr('前进 10 秒', 'Forward 10 seconds'),
                icon: Icons.forward_10_rounded,
                onPressed: () => widget.seek(10),
              ),
            ],
          ],
          iconOnlyEpisodes: layout.iconOnlyEpisodes,
          episodes: showEpisodes
              ? NouveauCinemaEpisodesButton(
                  label: layout.iconOnlyEpisodes ? '' : null,
                  tooltip: context.tr('选集', 'Episodes'),
                  onTap: () => widget.onEpisodes!(context),
                )
              : null,
          speed: widget.speed,
          subtitles: widget.subtitles,
          fullscreen: NouveauCinemaFullscreenButton(
            fullscreen: isFullscreen(context),
            onPressed: () => toggleFullscreen(context),
            style: style,
          ),
        );
        final device = widget.deviceControls;
        final swipe = !pip && !locked && !desktop && mode != CinemaMode.entering
            ? widget.swipeSeek
            : null;
        final sensitivity = math.max(300.0, layout.height * 1.6);
        final deviceHud = pip || locked || device == null
            ? null
            : ListenableBuilder(
                listenable: device,
                builder: (context, _) {
                  final kind = device.activeKind;
                  if (kind == null) return const SizedBox.shrink();
                  final value = device.activeValue;
                  final icon = switch (kind) {
                    CinemaGestureKind.brightness =>
                      value < 0.35
                          ? Icons.brightness_low_rounded
                          : value < 0.7
                          ? Icons.brightness_medium_rounded
                          : Icons.brightness_high_rounded,
                    CinemaGestureKind.volume =>
                      value <= 0.005
                          ? Icons.volume_off_rounded
                          : value < 0.5
                          ? Icons.volume_down_rounded
                          : Icons.volume_up_rounded,
                  };
                  return NouveauCinemaGestureHud(
                    icon: icon,
                    value: value,
                    label: kind == CinemaGestureKind.brightness
                        ? context.tr('亮度', 'Brightness')
                        : context.tr('音量', 'Volume'),
                  );
                },
              );

        final controls = ListenableBuilder(
          listenable: Listenable.merge([_visibleBars, swipe?.visible]),
          builder: (_, _) => NouveauCinemaBars(
            visible: _visibleBars.value && swipe?.visible.value != true,
            layout: layout,
            top: top,
            timeline: _timeline(layout, style),
            bottom: bottom(),
            onInteractionStart: () {
              _holdingBars = true;
              _cancelTap();
              _hideBars?.cancel();
            },
            onInteractionEnd: () {
              _holdingBars = false;
              _showBars();
            },
          ),
        );

        final gestureInsets = layout.gestureInsets;
        Widget gesture(Widget child) => Positioned.fill(
          left: gestureInsets.left,
          right: gestureInsets.right,
          top: gestureInsets.top,
          bottom: gestureInsets.bottom,
          child: child,
        );

        Widget stage = Stack(
          fit: StackFit.expand,
          children: [
            if (!pip && device != null)
              ListenableBuilder(
                listenable: device,
                builder: (context, _) =>
                    NouveauCinemaDimmer(opacity: device.visualDimOpacity),
              ),
            if (!pip && !locked)
              Listener(
                onPointerSignal: (event) {
                  if (desktop &&
                      event is PointerScrollEvent &&
                      event.scrollDelta.dy != 0) {
                    _setVolume(
                      widget.player,
                      widget.player.state.volume -
                          event.scrollDelta.dy.sign * 5,
                    );
                  }
                },
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  excludeFromSemantics: true,
                  onTapUp: (tap) => _tap(tap, box.maxWidth, desktop),
                  onTapCancel: _cancelTap,
                ),
              ),
            // Limit drags and holds, never taps, to the inset area.
            if (!pip && !locked && !desktop && widget.inputs.holdRate >= 0)
              gesture(
                _SpeedHold(
                  key: ObjectKey(widget.player),
                  player: widget.player,
                  inset: layout.barHeight,
                  holdRate: widget.inputs.holdRate,
                ),
              ),
            if (swipe != null)
              gesture(
                CinemaSwipeSurface(
                  seek: swipe,
                  size: Size(layout.width, layout.height),
                ),
              ),
            if (!pip && !locked && !desktop && device != null)
              gesture(
                GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  excludeFromSemantics: true,
                  onVerticalDragStart: (details) => device.beginGesture(
                    details.localPosition.dx <
                            (box.maxWidth - gestureInsets.horizontal) / 2
                        ? CinemaGestureKind.brightness
                        : CinemaGestureKind.volume,
                    widget.player,
                  ),
                  onVerticalDragUpdate: (details) => device.updateGesture(
                    -details.delta.dy / sensitivity,
                    widget.player,
                  ),
                ),
              ),
            if (!pip && !locked) ...[
              ValueListenableBuilder(
                valueListenable: _feedback,
                builder: (_, icon, _) =>
                    NouveauCinemaPlaybackFeedback(icon: icon),
              ),
              controls,
            ],
            // While locked, absorb all stage gestures and toggle only the
            // right-edge unlock button on tap.
            if (locked)
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  excludeFromSemantics: true,
                  onTap: _toggleLockHint,
                  onDoubleTap: _revealLockHint,
                  onLongPress: _revealLockHint,
                  onHorizontalDragStart: (_) => _revealLockHint(),
                  onVerticalDragStart: (_) => _revealLockHint(),
                ),
              ),
            // Keep the cue's own bounds when the shortcut Focus surrounds
            // the video. Otherwise the entire player is labelled as a cue.
            Semantics(
              explicitChildNodes: true,
              child: _captions(pip, locked: locked, layout: layout),
            ),
            if (!pip && !locked && widget.skips != null)
              Positioned.fill(
                child: ListenableBuilder(
                  listenable: Listenable.merge([
                    widget.skips,
                    _visibleBars,
                    swipe?.visible,
                    widget.showInfo,
                  ]),
                  builder: (host, _) {
                    final hint = widget.skips!.value;
                    final bars = _visibleBars.value;
                    if (hint == null ||
                        hint.controlsOnly && !bars ||
                        swipe?.visible.value == true ||
                        widget.showInfo?.value == true) {
                      return const SizedBox.shrink();
                    }
                    return AnimatedPadding(
                      duration: NouveauCinemaControlsStyle.transitionDuration(
                        host,
                      ),
                      curve: NouveauMotion.ease,
                      padding: layout.noticeInsets(barsVisible: bars),
                      child: Align(
                        alignment: layout.noticeAlignment,
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Listener(
                            onPointerDown: (_) => _cancelTap(),
                            child: CinemaSkipHint(
                              prompt: hint,
                              onActivate: widget.onSection ?? () {},
                              onDismiss: widget.skips!.dismiss,
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            if (!pip && widget.showInfo != null)
              ValueListenableBuilder<bool>(
                valueListenable: widget.showInfo!,
                builder: (context, visible, _) {
                  if (!visible) return const SizedBox.shrink();
                  return Padding(
                    padding: layout.infoInsets,
                    child: Align(
                      alignment: Alignment.topLeft,
                      child: IgnorePointer(
                        ignoring: locked,
                        child: _LivePlayerInfoCard(
                          player: widget.player,
                          sourceLabelBuilder: widget.sourceLabelBuilder,
                          infoKey: desktop
                              ? widget.inputs
                                    .keys(PlayerCommand.info)
                                    .firstOrNull
                              : null,
                          onClose: widget.onToggleInfo ?? () {},
                        ),
                      ),
                    ),
                  );
                },
              ),
            if (!pip && (!inline || locked))
              Padding(
                padding: layout.railInsets,
                child: ListenableBuilder(
                  listenable: Listenable.merge([
                    _visibleBars,
                    widget.swipeSeek?.visible,
                  ]),
                  builder: (host, _) => NouveauCinemaSideRail(
                    layout: layout,
                    visible: locked
                        ? _lockHintVisible
                        : widget.swipeSeek?.visible.value != true &&
                              _visibleBars.value,
                    locked: locked,
                    onPointerDown: _cancelTap,
                    captureTooltip: host.tr('截图', 'Take screenshot'),
                    lockTooltip: locked
                        ? host.tr('解锁屏幕', 'Unlock screen')
                        : host.tr('锁定屏幕', 'Lock screen'),
                    onCapture: () => widget.capture(context),
                    onToggleLock: _toggleLock,
                  ),
                ),
              ),
            if (locked && _lockHintVisible && _lockBackNotice)
              Padding(
                padding: layout.lockNoticeInsets,
                child: Align(
                  alignment: Alignment.topCenter,
                  child: NouveauCinemaNotice(
                    icon: Icons.lock_rounded,
                    emphasized: true,
                    label: context.tr(
                      '屏幕已锁定，点击右侧图标解锁',
                      'Screen locked · tap right to unlock',
                    ),
                  ),
                ),
              ),
            if (swipe != null)
              CinemaSwipeFeedback(seek: swipe, child: deviceHud)
            else
              ?deviceHud,
          ],
        );

        if (!pip) {
          stage = PopScope(
            canPop: !locked,
            onPopInvokedWithResult: (didPop, _) {
              if (!didPop && _isLocked) {
                _revealLockHint(backNotice: true);
              }
            },
            child: Focus(
              focusNode: _playerFocus,
              autofocus: true,
              child: Listener(
                onPointerDown: (_) => _playerFocus.requestFocus(),
                child: !desktop || locked
                    ? stage
                    : ValueListenableBuilder(
                        valueListenable: _visibleBars,
                        child: stage,
                        builder: (_, visible, child) => MouseRegion(
                          cursor: visible
                              ? MouseCursor.defer
                              : SystemMouseCursors.none,
                          onEnter: (e) {
                            if (e.kind == PointerDeviceKind.mouse) {
                              _showBars();
                            }
                          },
                          onHover: (_) => _showBars(),
                          onExit: (_) {
                            if (!_holdingBars) _hide();
                          },
                          child: child,
                        ),
                      ),
              ),
            ),
          );
        }
        return stage;
      },
    ),
  );
}

// The button and keyboard share the last audible gain across HUD rebuilds.
final _beforeMute = Expando<double>();

void _setVolume(Player player, double value) {
  final level = value.clamp(0.0, 100.0);
  if (level == 0 && player.state.volume > 0) {
    _beforeMute[player] = player.state.volume;
  }
  unawaited(player.setVolume(level).catchError((_) {}));
}

void _toggleMute(Player player) => _setVolume(
  player,
  player.state.volume == 0 ? _beforeMute[player] ?? 100 : 0,
);

class _DesktopVolume extends StatelessWidget {
  const _DesktopVolume(this.player, {this.compact = false});

  final Player player;
  final bool compact;

  @override
  Widget build(BuildContext context) => StreamBuilder<double>(
    stream: player.stream.volume,
    initialData: player.state.volume,
    builder: (context, snapshot) {
      final level = snapshot.requireData.clamp(0.0, 100.0);
      return NouveauCinemaVolumeControl(
        value: level,
        compact: compact,
        tooltip: level == 0
            ? context.tr('取消静音', 'Unmute')
            : context.tr('静音', 'Mute'),
        onToggleMute: () => _toggleMute(player),
        onChanged: (v) => _setVolume(player, v),
        onScroll: (steps) =>
            _setVolume(player, player.state.volume + steps * 5),
      );
    },
  );
}

class _SpeedHold extends StatefulWidget {
  const _SpeedHold({
    super.key,
    required this.player,
    required this.inset,
    required this.holdRate,
  });

  final Player player;
  final double inset;
  final double holdRate;

  @override
  State<_SpeedHold> createState() => _SpeedHoldState();
}

class _SpeedHoldState extends State<_SpeedHold> {
  double? _previous;
  double _boostRate = 2.0;

  static double _targetFor(double rate) {
    if (rate < 2.0) return 2.0;
    if (rate < 3.0) return 3.0;
    return 4.0;
  }

  void _start() {
    final rate = widget.player.state.rate;
    if (_previous != null) return;
    final target = widget.holdRate == 0 ? _targetFor(rate) : widget.holdRate;
    setState(() {
      _previous = rate;
      _boostRate = target;
    });
    if (rate != target) {
      unawaited(widget.player.setRate(target).catchError((_) {}));
    }
  }

  void _restore() {
    final rate = _previous;
    final target = _boostRate;
    _previous = null;
    if (rate == null || rate == target) return;
    final current = widget.player.state.rate;
    // Native setRate calls are serialized. Restore even if the temporary
    // change is still queued, but respect a newly selected speed.
    if (current == target || current == rate) {
      unawaited(widget.player.setRate(rate).catchError((_) {}));
    }
  }

  void _end() {
    if (_previous != null) setState(_restore);
  }

  @override
  void dispose() {
    _restore();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.translucent,
    excludeFromSemantics: true,
    onLongPress: _start,
    onLongPressCancel: _end,
    onLongPressEnd: (_) => _end(),
    child: NouveauCinemaPlaybackFeedback(
      alignment: Alignment.topCenter,
      padding: EdgeInsets.only(top: widget.inset),
      icon: _previous == null ? null : Icons.fast_forward,
      label: '${_boostRate.toStringAsFixed(1)}×',
    ),
  );
}

class _LivePlayerInfoCard extends StatefulWidget {
  const _LivePlayerInfoCard({
    required this.player,
    required this.onClose,
    required this.infoKey,
    this.sourceLabelBuilder,
  });

  final Player player;
  final VoidCallback onClose;
  final PlayerKey? infoKey;
  final String Function(BuildContext)? sourceLabelBuilder;

  @override
  State<_LivePlayerInfoCard> createState() => _LivePlayerInfoCardState();
}

class _LivePlayerInfoCardState extends State<_LivePlayerInfoCard> {
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(milliseconds: 500), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final rows = collectPlayerInfoRows(
      context,
      state: widget.player.state,
      sourceLabel: widget.sourceLabelBuilder?.call(context) ?? '',
    );
    final key = widget.infoKey?.label(context);
    return NouveauCinemaInfoOverlay(
      title: context.tr('播放信息', 'Player info'),
      hint: key == null ? null : context.tr('按 $key 隐藏', 'Press $key to hide'),
      rows: rows,
      onClose: widget.onClose,
    );
  }
}

/// Compatibility name for the shared transport row.
typedef CinemaTransport = NouveauCinemaTransport;
