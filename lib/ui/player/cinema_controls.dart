import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart' show Player;
import 'package:media_kit_video/media_kit_video.dart';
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
    this.onSpeedStep,
    required this.seek,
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
  final ValueChanged<int>? onSpeedStep;
  final ValueChanged<int> seek;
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
  Timer? _hideFeedback;
  final _feedback = ValueNotifier<IconData?>(null);
  Timer? _tapTimeout;
  ({Offset point, TapZone zone, int? generation, Duration? target})? _lastTap;

  FocusNode get _playerFocus => widget.video.widget.focusNode ?? _focus;

  void _showBars() {
    _feedback.value = null;
    _visibleBars.value = true;
    _hideBars?.cancel();
    _hideBars = Timer(const Duration(seconds: 3), _hide);
  }

  void _hide() {
    _hideBars?.cancel();
    _visibleBars.value = false;
  }

  void _cancelTap() {
    _tapTimeout?.cancel();
    _lastTap = null;
  }

  bool get _canPlay => widget.swipeSeek?.available() ?? true;

  void _togglePlayback() {
    if (!_canPlay) return;
    _cancelTap();
    final playing = widget.player.state.playing;
    unawaited(widget.player.playOrPause());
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
        if (_canPlay) unawaited(player.pause());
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

  Widget _captions(
    bool pip, {
    required bool locked,
    required double top,
    required double bottom,
    required double previewTop,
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
            ]),
            builder: (context, _) {
              final previewing =
                  !pip && !locked && widget.swipeSeek?.visible.value == true;
              final bars = !pip && !locked && !previewing && _visibleBars.value;
              return NouveauCinemaCaption(
                cue: cue,
                style: style,
                pip: pip,
                controlsHeight: bars ? bottom : 0,
                controlsTop: previewing
                    ? previewTop
                    : bars
                    ? top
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
        final accent = NouveauPalette.of(
          context.nouveau.kind,
          Brightness.dark,
        ).cinemaAccent;
        final pip = mode == CinemaMode.floating;
        final locked = !pip && _isLocked;
        final desktop = switch (Theme.of(context).platform) {
          TargetPlatform.android || TargetPlatform.iOS => false,
          _ => true,
        };
        final safe = isFullscreen(context)
            ? MediaQuery.paddingOf(context)
            : EdgeInsets.zero;
        final width = math.max(0.0, box.maxWidth - safe.horizontal);
        final height = math.max(0.0, box.maxHeight - safe.vertical);
        final compact = width < (desktop ? 560 : 424) || height < 260;
        // Leave room above the track for a finger without pushing the
        // transport away from it. The two hit regions never overlap.
        final barHeight = (height * .23).clamp(0.0, compact ? 40.0 : 44.0);
        final seekHeight = desktop
            ? math.min(20.0, height * .13)
            : math.min(compact ? 26.0 : 36.0, height * .14);
        final inline = cinemaMobileInline(context);
        final captionTop = safe.top + barHeight;
        // The mobile track is near the bottom of its touch target. Let the
        // non-interactive subtitle plate use a little of the space above it.
        final captionBottom =
            safe.bottom +
            barHeight +
            seekHeight +
            (inline ? -math.min(4.0, seekHeight * .16) : 2);
        final margin = EdgeInsets.symmetric(horizontal: compact ? 4 : 10);
        final showEpisodes = !inline && widget.onEpisodes != null;
        final showSeekButtons = desktop && width >= 720;
        final iconOnlyEpisodes = width < (desktop ? 560 : 450);
        final moveVolume = desktop && width < 490;
        final moreButton = widget.onMore == null
            ? null
            : widget.moreActive == null
            ? NouveauCinemaMoreButton(onTap: () => widget.onMore!(context))
            : ValueListenableBuilder<bool>(
                valueListenable: widget.moreActive!,
                builder: (host, active, _) => NouveauCinemaMoreButton(
                  active: active,
                  onTap: () => widget.onMore!(host),
                ),
              );
        Widget forward(int seconds) => GestureDetector(
          onLongPress: widget.onSkipSettings == null
              ? null
              : () => widget.onSkipSettings!(context),
          child: TooltipTheme(
            data: const TooltipThemeData(
              triggerMode: TooltipTriggerMode.manual,
            ),
            child: NouveauCinemaSkipButton(
              seconds: seconds,
              tooltip: context.tr('前进 $seconds 秒', 'Skip $seconds seconds'),
              onTap: () => (widget.onForward ?? widget.seek)(seconds),
            ),
          ),
        );
        final actions = <Widget>[
          if (moveVolume) _DesktopVolume(widget.player, width: 40),
          if (widget.skipSettings case final settings?)
            ValueListenableBuilder(
              valueListenable: settings,
              builder: (_, value, _) => forward(value.forwardSeconds),
            )
          else
            forward(85),
          if (widget.sources != null && isFullscreen(context))
            IconButton(
              tooltip: context.tr('播放线路', 'Playback sources'),
              icon: const Icon(
                Icons.dns_rounded,
                size: 22,
                color: Colors.white,
              ),
              onPressed: () => widget.sources!(context),
            ),
          if (mode == CinemaMode.inline)
            IconButton(
              tooltip: context.tr('小窗播放', 'Picture-in-picture'),
              icon: const Icon(
                Icons.picture_in_picture_alt_outlined,
                size: 22,
                color: Colors.white,
              ),
              onPressed: () => widget.float(context),
            ),
          ?moreButton,
        ];
        final top = _buildTitleBar(context, actions);
        const time = TextStyle(
          fontFamily: kNouveauCjkFont,
          color: Colors.white,
          height: 1.1,
          fontSize: 13,
          fontWeight: FontWeight.w500,
          fontFeatures: [FontFeature.tabularFigures()],
        );
        final bottom = CinemaTransport(
          // Reserve room for the clock plus an optional 44px episode picker.
          minWidth: showEpisodes ? 364 : 320,
          position: desktop
              ? const MaterialDesktopPositionIndicator(style: time)
              : const MaterialPositionIndicator(style: time),
          leading: [
            SizedBox(
              width: 44,
              child: desktop
                  ? const MaterialDesktopPlayOrPauseButton(iconSize: 27)
                  : const MaterialPlayOrPauseButton(iconSize: 27),
            ),
            widget.next,
            if (desktop && !moveVolume) _DesktopVolume(widget.player),
            const SizedBox(width: 4),
          ],
          afterTime: [
            if (showSeekButtons) ...[
              const SizedBox(width: 10),
              IconButton(
                tooltip: context.tr('后退 10 秒', 'Back 10 seconds'),
                icon: const Icon(
                  Icons.replay_10_rounded,
                  color: Colors.white,
                  size: 21,
                ),
                onPressed: () => widget.seek(-10),
              ),
              IconButton(
                tooltip: context.tr('前进 10 秒', 'Forward 10 seconds'),
                icon: const Icon(
                  Icons.forward_10_rounded,
                  color: Colors.white,
                  size: 21,
                ),
                onPressed: () => widget.seek(10),
              ),
            ],
          ],
          trailing: [
            if (showEpisodes)
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: iconOnlyEpisodes ? 44 : 104,
                ),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: NouveauCinemaEpisodesButton(
                    label: iconOnlyEpisodes ? '' : null,
                    tooltip: context.tr('选集', 'Episodes'),
                    onTap: () => widget.onEpisodes!(context),
                  ),
                ),
              ),
            widget.speed,
            widget.subtitles,
            SizedBox(
              width: 44,
              child: desktop
                  ? const MaterialDesktopFullscreenButton(iconSize: 26)
                  : const MaterialFullscreenButton(iconSize: 26),
            ),
          ],
        );
        final duration = MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 180);
        final device = widget.deviceControls;
        final swipe = !pip && !locked && !desktop && mode != CinemaMode.entering
            ? widget.swipeSeek
            : null;
        final sensitivity = math.max(300.0, height * 1.6);
        final mobileTheme = MaterialVideoControlsThemeData(
          seekBarPositionColor: accent,
          seekBarThumbColor: accent,
          seekBarBufferColor: accent.withValues(alpha: 0.30),
          seekBarContainerHeight: seekHeight,
          seekBarAlignment: const Alignment(0, .58),
          seekBarHeight: 2.4,
          seekBarThumbSize: 11,
          seekBarMargin: const EdgeInsets.symmetric(horizontal: 14),
        );
        final desktopTheme = MaterialDesktopVideoControlsThemeData(
          seekBarContainerHeight: seekHeight,
          seekBarPositionColor: accent,
          seekBarThumbColor: accent,
          seekBarColor: const Color(0x4DFFFFFF),
          seekBarBufferColor: accent.withValues(alpha: 0.30),
          seekBarHeight: 2.4,
          seekBarHoverHeight: 5,
        );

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

        // Keep the public media_kit timeline and buttons. Its stock gesture
        // layer toggles on pointer down and excludes the edges even when the
        // bars are hidden. Only actual controls should block the tap surface.
        final controls = MaterialDesktopVideoControlsTheme(
          normal: desktopTheme,
          fullscreen: desktopTheme,
          child: MaterialVideoControlsTheme(
            normal: mobileTheme,
            fullscreen: mobileTheme,
            child: Directionality(
              textDirection: TextDirection.ltr,
              child: Material(
                type: MaterialType.transparency,
                child: ListenableBuilder(
                  listenable: Listenable.merge([_visibleBars, swipe?.visible]),
                  builder: (_, child) {
                    final show =
                        _visibleBars.value && swipe?.visible.value != true;
                    return IgnorePointer(
                      ignoring: !show,
                      child: AnimatedSwitcher(
                        duration: duration,
                        child: show ? child : null,
                      ),
                    );
                  },
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      const IgnorePointer(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                Color(0x99000000),
                                Colors.transparent,
                                Colors.transparent,
                                Color(0xAC000000),
                              ],
                              stops: [0, .32, .56, 1],
                            ),
                          ),
                        ),
                      ),
                      Padding(
                        padding: safe,
                        child: Listener(
                          onPointerDown: (_) {
                            _cancelTap();
                            _hideBars?.cancel();
                          },
                          onPointerUp: (_) => _showBars(),
                          onPointerCancel: (_) => _showBars(),
                          child: Column(
                            children: [
                              Container(
                                height: barHeight,
                                margin: margin,
                                child: top,
                              ),
                              const Spacer(),
                              Listener(
                                onPointerDown: (_) =>
                                    widget.skips?.manualSeek(),
                                child: desktop
                                    ? const MaterialDesktopSeekBar()
                                    : const MaterialSeekBar(),
                              ),
                              Container(
                                height: barHeight,
                                margin: margin,
                                child: bottom,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );

        final sideRight =
            safe.right +
            (height < 190
                ? 6.0
                : compact
                ? 10.0
                : 14.0);
        final sideTop = safe.top + barHeight;
        final sideBottom = safe.bottom + barHeight + seekHeight;
        final sideButtonSize = height < 190
            ? 30.0
            : compact
            ? 36.0
            : 42.0;
        final sideIconSize = height < 190
            ? 17.0
            : compact
            ? 19.0
            : 21.0;
        final sideGap = height < 190
            ? 4.0
            : compact
            ? 8.0
            : 10.0;

        Widget stage = Stack(
          fit: StackFit.expand,
          children: [
            if (!pip && device != null)
              ListenableBuilder(
                listenable: device,
                builder: (context, _) {
                  final dim = device.visualDimOpacity;
                  if (dim <= 0.001) return const SizedBox.shrink();
                  return IgnorePointer(
                    child: ColoredBox(
                      color: Colors.black.withValues(alpha: dim),
                    ),
                  );
                },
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
              Positioned.fill(
                left: safe.left + 16,
                right: safe.right + 16,
                top: safe.top + 16,
                bottom: safe.bottom + barHeight + seekHeight,
                child: _SpeedHold(
                  key: ObjectKey(widget.player),
                  player: widget.player,
                  duration: duration,
                  inset: barHeight,
                  holdRate: widget.inputs.holdRate,
                ),
              ),
            if (swipe != null)
              Positioned.fill(
                left: safe.left + 16,
                right: safe.right + 16,
                top: safe.top + 16,
                bottom: safe.bottom + barHeight + seekHeight,
                child: CinemaSwipeSurface(
                  seek: swipe,
                  size: Size(width, height),
                ),
              ),
            if (!pip && !locked && !desktop && device != null)
              Positioned.fill(
                left: safe.left + 16,
                right: safe.right + 16,
                top: safe.top + 16,
                bottom: safe.bottom + barHeight + seekHeight,
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  excludeFromSemantics: true,
                  onVerticalDragStart: (details) => device.beginGesture(
                    details.localPosition.dx < (width - 32) / 2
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
              IgnorePointer(
                child: ValueListenableBuilder(
                  valueListenable: _feedback,
                  builder: (_, icon, _) => Center(
                    child: AnimatedSwitcher(
                      duration: duration,
                      child: icon == null
                          ? null
                          : CircleAvatar(
                              key: ValueKey(icon),
                              radius: 26,
                              backgroundColor: Colors.black54,
                              child: Icon(icon, size: 34, color: Colors.white),
                            ),
                    ),
                  ),
                ),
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
              child: _captions(
                pip,
                locked: locked,
                top: captionTop,
                bottom: captionBottom,
                previewTop: box.maxHeight * .68,
              ),
            ),
            if (!pip && !locked && widget.skips != null)
              Positioned(
                top: safe.top + 5,
                left: safe.left + 10,
                right: safe.right + 10,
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
                    return Padding(
                      padding: EdgeInsets.only(
                        top: bars ? barHeight : 0,
                        right: bars && !inline ? sideButtonSize + 12 : 0,
                      ),
                      child: Align(
                        alignment: Alignment.topRight,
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
                  return Positioned(
                    top: safe.top + barHeight + 6,
                    left: safe.left + 12,
                    right: safe.right + 12,
                    bottom: safe.bottom + barHeight + 12,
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
            // Right-edge screenshot & screen-lock controls (Animeko/Kazumi style).
            if (!pip && (!inline || locked))
              Positioned(
                top: sideTop,
                bottom: sideBottom,
                right: sideRight,
                child: Align(
                  alignment: Alignment.centerRight,
                  child: ListenableBuilder(
                    listenable: Listenable.merge([
                      _visibleBars,
                      widget.swipeSeek?.visible,
                    ]),
                    builder: (host, _) {
                      final seeking = widget.swipeSeek?.visible.value == true;
                      final showRail = locked
                          ? _lockHintVisible
                          : (!seeking && _visibleBars.value);
                      return IgnorePointer(
                        ignoring: !showRail,
                        child: ExcludeSemantics(
                          excluding: !showRail,
                          child: AnimatedOpacity(
                            opacity: showRail ? 1 : 0,
                            duration: duration,
                            curve: Curves.easeOutCubic,
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Listener(
                                onPointerDown: (_) => _cancelTap(),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (!locked)
                                      _CinemaSideButton(
                                        tooltip: host.tr(
                                          '截图',
                                          'Take screenshot',
                                        ),
                                        icon: Icons.photo_camera_outlined,
                                        size: sideButtonSize,
                                        iconSize: sideIconSize,
                                        accent: accent,
                                        onPressed: () => widget.capture(host),
                                      )
                                    else
                                      SizedBox(
                                        width: sideButtonSize,
                                        height: sideButtonSize,
                                      ),
                                    SizedBox(height: sideGap),
                                    _CinemaSideButton(
                                      tooltip: locked
                                          ? host.tr('解锁屏幕', 'Unlock screen')
                                          : host.tr('锁定屏幕', 'Lock screen'),
                                      icon: locked
                                          ? Icons.lock_rounded
                                          : Icons.lock_open_rounded,
                                      size: sideButtonSize,
                                      iconSize: sideIconSize,
                                      accent: accent,
                                      active: locked,
                                      onPressed: _toggleLock,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
            if (locked && _lockHintVisible && _lockBackNotice)
              Positioned(
                top: safe.top + (compact ? 10 : 18),
                left: safe.left + 16,
                right: safe.right + 16,
                child: IgnorePointer(
                  child: Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xCC0E1116),
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: accent.withValues(alpha: 0.65),
                          width: 0.9,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.lock_rounded, size: 14, color: accent),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              context.tr(
                                '屏幕已锁定，点击右侧图标解锁',
                                'Screen locked · tap right to unlock',
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontFamily: kNouveauCjkFont,
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ],
                      ),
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
                          onExit: (_) => _hide(),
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

class _CinemaSideButton extends StatelessWidget {
  const _CinemaSideButton({
    required this.tooltip,
    required this.icon,
    required this.size,
    required this.iconSize,
    required this.accent,
    required this.onPressed,
    this.active = false,
  });

  final String tooltip;
  final IconData icon;
  final double size;
  final double iconSize;
  final Color accent;
  final VoidCallback onPressed;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(size * 0.34);
    return Tooltip(
      message: tooltip,
      child: Material(
        color: active ? const Color(0xBD0E1116) : const Color(0x7A0E1116),
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(
            color: active
                ? accent.withValues(alpha: 0.85)
                : Colors.white.withValues(alpha: 0.18),
            width: active ? 1.1 : 0.8,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onPressed,
          splashColor: Colors.white24,
          highlightColor: Colors.white12,
          child: SizedBox(
            width: size,
            height: size,
            child: Icon(
              icon,
              size: iconSize,
              color: active ? accent : Colors.white,
              shadows: const [Shadow(blurRadius: 4, color: Colors.black54)],
            ),
          ),
        ),
      ),
    );
  }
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

class _DesktopVolume extends StatefulWidget {
  const _DesktopVolume(this.player, {this.width = 52});

  final Player player;
  final double width;

  @override
  State<_DesktopVolume> createState() => _DesktopVolumeState();
}

class _DesktopVolumeState extends State<_DesktopVolume> {
  bool _hover = false;

  void _set(double value) => _setVolume(widget.player, value);

  Widget _slider(double level) => SizedBox(
    width: widget.width + 18,
    child: SliderTheme(
      data: const SliderThemeData(
        trackHeight: 1.2,
        activeTrackColor: Colors.white,
        inactiveTrackColor: Colors.white24,
        thumbColor: Colors.white,
        thumbShape: RoundSliderThumbShape(
          enabledThumbRadius: 6,
          elevation: 0,
          pressedElevation: 0,
        ),
      ),
      child: Slider(
        padding: const EdgeInsets.only(left: 6, right: 18),
        value: level,
        max: 100,
        onChanged: _set,
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final player = widget.player;
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 150);
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: Listener(
        onPointerSignal: (event) {
          if (event is PointerScrollEvent && event.scrollDelta.dy != 0) {
            _set(player.state.volume - event.scrollDelta.dy.sign * 5);
          }
        },
        child: StreamBuilder<double>(
          stream: player.stream.volume,
          initialData: player.state.volume,
          builder: (_, snapshot) {
            final level = snapshot.requireData.clamp(0.0, 100.0);
            final icon = switch (level) {
              0 => Icons.volume_off,
              < 50 => Icons.volume_down,
              _ => Icons.volume_up,
            };
            return Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(width: 4),
                IconButton(
                  tooltip: level == 0
                      ? context.tr('取消静音', 'Unmute')
                      : context.tr('静音', 'Mute'),
                  color: Colors.white,
                  iconSize: 22,
                  icon: AnimatedSwitcher(
                    duration: duration,
                    child: Icon(icon, key: ValueKey(icon)),
                  ),
                  onPressed: () => _toggleMute(player),
                ),
                const SizedBox(width: 12),
                AnimatedSize(
                  alignment: Alignment.centerLeft,
                  duration: duration,
                  child: _hover ? _slider(level) : const SizedBox.shrink(),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _SpeedHold extends StatefulWidget {
  const _SpeedHold({
    super.key,
    required this.player,
    required this.duration,
    required this.inset,
    required this.holdRate,
  });

  final Player player;
  final Duration duration;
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
    child: IgnorePointer(
      child: Padding(
        padding: EdgeInsets.only(top: widget.inset),
        child: Align(
          alignment: Alignment.topCenter,
          child: AnimatedSwitcher(
            duration: widget.duration,
            child: _previous == null
                ? null
                : FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Chip(
                      backgroundColor: const Color(0xAA121418),
                      shape: const StadiumBorder(),
                      side: BorderSide.none,
                      avatar: const Icon(
                        Icons.fast_forward,
                        color: Colors.white,
                      ),
                      label: Text(
                        '${_boostRate.toStringAsFixed(1)}×',
                        style: const TextStyle(color: Colors.white),
                      ),
                    ),
                  ),
          ),
        ),
      ),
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

/// Leave the time label flexible, including when the desktop volume slider
/// expands on hover. Only exceptionally narrow stages scale the whole row.
class CinemaTransport extends StatelessWidget {
  const CinemaTransport({
    super.key,
    required this.minWidth,
    required this.position,
    required this.afterTime,
    required this.leading,
    required this.trailing,
  });

  final double minWidth;
  final Widget position;
  final List<Widget> afterTime;
  final List<Widget> leading;
  final List<Widget> trailing;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      return FittedBox(
        fit: BoxFit.scaleDown,
        child: SizedBox(
          width: box.maxWidth.clamp(minWidth, double.infinity),
          height: box.maxHeight,
          child: Row(
            children: [
              ...leading,
              Expanded(
                child: Row(
                  children: [
                    Flexible(
                      child: FittedBox(fit: BoxFit.scaleDown, child: position),
                    ),
                    ...afterTime,
                  ],
                ),
              ),
              ...trailing,
            ],
          ),
        ),
      );
    },
  );
}
