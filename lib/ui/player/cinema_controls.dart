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
import 'package:shiori/services/player/cinema_host.dart';
import 'package:shiori/services/player/video_frame.dart';
import 'package:shiori/ui/player/cinema_swipe_seek.dart';
import 'package:shiori/ui/player/player_overlays.dart';

/// Built inside each Video route so layout follows the actual surface, not
/// the size of the underlying screen or a desktop window including its rail.
class CinemaControls extends StatefulWidget {
  const CinemaControls({
    super.key,
    required this.video,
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
    required this.seek,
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
  final ValueChanged<int> seek;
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
  final _visibleBars = ValueNotifier(0);
  final _localLocked = ValueNotifier(false);
  Timer? _lockHintTimer;
  bool _lockHintVisible = false;
  bool _lockBackNotice = false;
  bool _showHudOnUnlock = false;

  ValueListenable<bool> get _lockListenable => widget.locked ?? _localLocked;
  bool get _isLocked => _lockListenable.value;

  @override
  void initState() {
    super.initState();
    _lockListenable.addListener(_handleLockStateChanged);
    if (_isLocked) {
      _lockHintVisible = true;
      _scheduleLockHintHide(const Duration(seconds: 2));
    }
  }

  @override
  void didUpdateWidget(covariant CinemaControls oldWidget) {
    super.didUpdateWidget(oldWidget);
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
    _lockListenable.removeListener(_handleLockStateChanged);
    _lockHintTimer?.cancel();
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
    if (_isLocked) {
      widget.swipeSeek?.cancel();
      setState(() {
        _showHudOnUnlock = false;
        _lockHintVisible = true;
        _lockBackNotice = false;
      });
      _scheduleLockHintHide(const Duration(seconds: 2));
    } else {
      setState(() {
        _lockHintVisible = false;
        _lockBackNotice = false;
        _showHudOnUnlock = true;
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
              final bars =
                  !pip && !locked && !previewing && _visibleBars.value > 0;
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

  // The stage owns a continuous status from discovery through buffering.
  // Drawing a second indicator here would obscure it during source changes.
  Widget _buffering(BuildContext _) => const SizedBox.shrink();

  Widget _buildTitleBar(BuildContext context, List<Widget> actions) {
    final subtitleListenable = widget.subtitle;
    void onBack() {
      if (isFullscreen(context)) {
        exitFullscreen(context);
      } else {
        Navigator.of(context).maybePop();
      }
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
        final (barHeight, seekHeight, primaryHeight) = switch (height) {
          < 140 => (height * .23, height * .13, height * .22),
          < 170 => (36.0, 20.0, 35.0),
          < 194 => (42.0, 22.0, 40.0),
          _ when compact => (44.0, 26.0, 46.0),
          _ => (52.0, 36.0, 64.0),
        };
        // Reserve the scrubber's own hit area between the controls and the
        // clock. Keep a separate strip for bilingual cues below play/pause.
        final middle = height - 2 * barHeight - seekHeight;
        double inset(double space) =>
            math.max(0.0, (space - primaryHeight) / 2 - 22);
        final captionTop =
            safe.top +
            barHeight +
            (desktop ? 0 : inset(middle) + primaryHeight + 2);
        final captionBottom =
            safe.bottom + barHeight + (desktop ? 18 : seekHeight + 2);
        final margin = EdgeInsets.symmetric(horizontal: compact ? 6 : 14);
        final moveNext = width < (desktop ? 414 : 286);
        final moveVolume = desktop && width < 490;
        final skip = NouveauCinemaSkipButton(onTap: () => widget.seek(85));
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
        final actions = <Widget>[
          if (moveVolume) _DesktopVolume(widget.player, width: 40),
          skip,
          if (moveNext) widget.next,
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
        final top = [
          Expanded(
            child: _HudLifetime(
              onChanged: (visible) {
                if (mounted) {
                  _visibleBars.value += visible ? 1 : -1;
                  if (visible && _showHudOnUnlock) _showHudOnUnlock = false;
                }
              },
              child: Listener(
                onPointerDown: (_) => widget.swipeSeek?.buttonDown(),
                child: _buildTitleBar(context, actions),
              ),
            ),
          ),
        ];
        const time = TextStyle(
          fontFamily: kNouveauCjkFont,
          color: Colors.white,
          height: 1.1,
          fontSize: 13.5,
          fontWeight: FontWeight.w500,
          fontFeatures: [FontFeature.tabularFigures()],
        );
        final bottom = [
          Expanded(
            child: CinemaTransport(
              position: desktop
                  ? const MaterialDesktopPositionIndicator(style: time)
                  : const MaterialPositionIndicator(style: time),
              leading: [
                if (desktop) const MaterialDesktopPlayOrPauseButton(),
                if (desktop && !moveVolume) _DesktopVolume(widget.player),
              ],
              trailing: [
                if (widget.onEpisodes != null)
                  NouveauCinemaEpisodesButton(
                    onTap: () => widget.onEpisodes!(context),
                  ),
                widget.speed,
                widget.subtitles,
                if (!moveNext) widget.next,
                if (desktop)
                  const MaterialDesktopFullscreenButton()
                else
                  const MaterialFullscreenButton(),
              ],
            ),
          ),
        ];
        final duration = MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 180);
        final device = widget.deviceControls;
        final swipe = !pip && !locked && !desktop && mode != CinemaMode.entering
            ? widget.swipeSeek
            : null;
        final sensitivity = math.max(300.0, height * 1.6);
        final showOnMount = _visibleBars.value > 0 || _showHudOnUnlock;
        final mobileTheme = MaterialVideoControlsThemeData(
          visibleOnMount: showOnMount,
          volumeGesture: false,
          brightnessGesture: false,
          // The stock gesture scales each pixel by the entire movie length.
          // Keep the timeline, and coordinate swipes with double taps.
          seekGesture: false,
          seekOnDoubleTap: swipe == null,
          speedUpOnLongPress: false,
          controlsTransitionDuration: duration,
          backdropColor: const Color(0x66000000),
          seekBarPositionColor: accent,
          seekBarThumbColor: accent,
          seekBarBufferColor: accent.withValues(alpha: 0.30),
          seekBarContainerHeight: seekHeight,
          seekBarAlignment: Alignment.center,
          seekBarMargin: EdgeInsets.only(
            left: 14,
            right: 14,
            bottom: barHeight,
          ),
          buttonBarHeight: barHeight,
          topButtonBarMargin: margin,
          bottomButtonBarMargin: margin,
          topButtonBar: top,
          bottomButtonBar: bottom,
          bufferingIndicatorBuilder: _buffering,
          primaryButtonBar: [
            Expanded(
              child: LayoutBuilder(
                builder: (_, bounds) => Align(
                  alignment: Alignment.topCenter,
                  child: Padding(
                    padding: EdgeInsets.only(top: inset(bounds.maxHeight)),
                    child: SizedBox(
                      height: primaryHeight,
                      child: Listener(
                        onPointerDown: (_) => swipe?.buttonDown(),
                        child: Row(
                          children: [
                            const Spacer(flex: 2),
                            IconButton(
                              tooltip: context.tr('后退 10 秒', 'Back 10 seconds'),
                              icon: const Icon(
                                Icons.replay_10_rounded,
                                color: Colors.white,
                              ),
                              onPressed: () => widget.seek(-10),
                            ),
                            const Spacer(),
                            MaterialPlayOrPauseButton(
                              iconSize: compact ? 36 : 48,
                            ),
                            const Spacer(),
                            IconButton(
                              tooltip: context.tr(
                                '前进 10 秒',
                                'Forward 10 seconds',
                              ),
                              icon: const Icon(
                                Icons.forward_10_rounded,
                                color: Colors.white,
                              ),
                              onPressed: () => widget.seek(10),
                            ),
                            const Spacer(flex: 2),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
        final desktopTheme = MaterialDesktopVideoControlsThemeData(
          visibleOnMount: showOnMount,
          playAndPauseOnTap: true,
          toggleFullscreenOnDoublePress: true,
          modifyVolumeOnScroll: true,
          hideMouseOnControlsRemoval: true,
          controlsTransitionDuration: duration,
          seekBarPositionColor: accent,
          seekBarThumbColor: accent,
          seekBarColor: const Color(0x4DFFFFFF),
          seekBarBufferColor: accent.withValues(alpha: 0.30),
          seekBarHeight: 3,
          seekBarHoverHeight: 5,
          buttonBarHeight: barHeight,
          topButtonBarMargin: margin,
          bottomButtonBarMargin: margin,
          topButtonBar: top,
          bottomButtonBar: bottom,
          bufferingIndicatorBuilder: _buffering,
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

        // media_kit_video 2.0.1 caches the first theme in its injector.
        // Replace only the controls at breakpoints or palette switches.
        final controls = MaterialDesktopVideoControlsTheme(
          key: ValueKey((
            context.nouveau.kind,
            desktop,
            compact,
            moveNext,
            moveVolume,
            barHeight,
            mode,
            duration,
            Localizations.localeOf(context),
            widget.onEpisodes != null,
            widget.onMore != null,
            widget.subtitle != null,
            device != null,
          )),
          normal: desktopTheme,
          fullscreen: desktopTheme,
          child: MaterialVideoControlsTheme(
            normal: mobileTheme,
            fullscreen: mobileTheme,
            child: AdaptiveVideoControls(widget.video),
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
        final sideBottom =
            safe.bottom + barHeight + (desktop ? 8.0 : seekHeight);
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
              if (swipe == null)
                controls
              else
                ValueListenableBuilder(
                  valueListenable: swipe.visible,
                  child: controls,
                  builder: (_, seeking, controls) =>
                      Offstage(offstage: seeking, child: controls),
                ),
            // Keep the hold outside the keyed media_kit controls. A resize
            // may replace those controls before the user's finger lifts.
            if (!pip && !locked && !desktop)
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
            // Leave taps and the seek bar to media_kit.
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
                          desktop: desktop,
                          onClose: widget.onToggleInfo ?? () {},
                        ),
                      ),
                    ),
                  );
                },
              ),
            // Right-edge screenshot & screen-lock controls (Animeko/Kazumi style).
            if (!pip)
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
                          : (!seeking && _visibleBars.value > 0);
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
                                onPointerDown: (_) =>
                                    widget.swipeSeek?.buttonDown(),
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
            child: CallbackShortcuts(
              bindings: {
                const SingleActivator(LogicalKeyboardKey.keyL): _toggleLock,
                if (widget.onToggleInfo != null)
                  const SingleActivator(LogicalKeyboardKey.keyI):
                      widget.onToggleInfo!,
              },
              child: stage,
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

// media_kit removes the volume button when its bars fade. Keep the gain on
// the player so unmuting after a fade, resize or fullscreen switch is safe.
class _DesktopVolume extends StatefulWidget {
  const _DesktopVolume(this.player, {this.width = 52});

  final Player player;
  final double width;

  @override
  State<_DesktopVolume> createState() => _DesktopVolumeState();
}

class _DesktopVolumeState extends State<_DesktopVolume> {
  static final _beforeMute = Expando<double>();
  bool _hover = false;

  void _set(double value) {
    final player = widget.player;
    final level = value.clamp(0.0, 100.0);
    if (level == 0 && player.state.volume > 0) {
      _beforeMute[player] = player.state.volume;
    }
    unawaited(player.setVolume(level).catchError((_) {}));
  }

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
                  onPressed: () =>
                      _set(level == 0 ? _beforeMute[player] ?? 100 : 0),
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
  });

  final Player player;
  final Duration duration;
  final double inset;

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
    final target = _targetFor(rate);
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
    required this.desktop,
    this.sourceLabelBuilder,
  });

  final Player player;
  final VoidCallback onClose;
  final bool desktop;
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
    return NouveauCinemaInfoOverlay(
      title: context.tr('播放信息', 'Player info'),
      hint: widget.desktop ? context.tr('按 I 隐藏', 'Press I to hide') : null,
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
    required this.position,
    required this.leading,
    required this.trailing,
  });

  final Widget position;
  final List<Widget> leading;
  final List<Widget> trailing;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final minWidth = leading.isEmpty ? 248.0 : 292.0;
      return FittedBox(
        fit: BoxFit.scaleDown,
        child: SizedBox(
          width: box.maxWidth.clamp(minWidth, double.infinity),
          height: box.maxHeight,
          child: Row(
            children: [
              ...leading,
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: FittedBox(fit: BoxFit.scaleDown, child: position),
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

/// media_kit mounts the bars only while the overlay is showing. Track that
/// lifetime rather than running a separate hide timer for the captions.
class _HudLifetime extends StatefulWidget {
  const _HudLifetime({required this.onChanged, required this.child});
  final ValueChanged<bool> onChanged;
  final Widget child;

  @override
  State<_HudLifetime> createState() => _HudLifetimeState();
}

class _HudLifetimeState extends State<_HudLifetime> {
  bool _reported = false;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _reported = true;
        widget.onChanged(true);
      }
    });
  }

  @override
  void dispose() {
    if (_reported) {
      final notify = widget.onChanged;
      WidgetsBinding.instance.addPostFrameCallback((_) => notify(false));
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
