import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart' show Player;
import 'package:media_kit_video/media_kit_video.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/services/player/cinema_host.dart';
import 'package:shiori/services/player/video_frame.dart';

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
    required this.speed,
    required this.subtitles,
    required this.next,
    required this.seek,
    required this.capture,
    required this.float,
    this.sources,
  });

  final VideoState video;
  final Player player;
  final ValueListenable<CinemaMode> window;
  final ValueListenable<NouveauCaptionStyle> style;
  final ValueListenable<String> title;
  final Widget speed;
  final Widget subtitles;
  final Widget next;
  final ValueChanged<int> seek;
  final ValueChanged<BuildContext> capture;
  final ValueChanged<BuildContext> float;
  final ValueChanged<BuildContext>? sources;

  @override
  State<CinemaControls> createState() => _CinemaControlsState();
}

class _CinemaControlsState extends State<CinemaControls> {
  final _visibleBars = ValueNotifier(0);

  @override
  void dispose() {
    _visibleBars.dispose();
    super.dispose();
  }

  Widget _captions(bool pip, {required double top, required double bottom}) {
    final player = widget.player;
    return StreamBuilder<List<String>>(
      stream: player.stream.subtitle,
      initialData: player.state.subtitle,
      builder: (_, snapshot) {
        final cue = visibleCue(snapshot.data ?? const []);
        if (cue.isEmpty) return const SizedBox.shrink();
        return ValueListenableBuilder(
          valueListenable: widget.style,
          builder: (context, style, _) => ValueListenableBuilder(
            valueListenable: _visibleBars,
            builder: (context, bars, _) => NouveauCinemaCaption(
              cue: cue,
              style: style,
              pip: pip,
              controlsHeight: bars > 0 && !pip ? bottom : 0,
              controlsTop: bars > 0 && !pip ? top : 0,
            ),
          ),
        );
      },
    );
  }

  Widget _buffering(BuildContext context) =>
      NouveauCinemaLoadingOverlay(label: context.tr('正在缓冲', 'Buffering'));

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: widget.window,
    builder: (context, mode, _) => LayoutBuilder(
      builder: (context, box) {
        final pip = mode == CinemaMode.floating;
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
        final actions = <Widget>[
          if (moveVolume) const MaterialDesktopVolumeButton(sliderWidth: 40),
          if (compact) skip,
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
          IconButton(
            tooltip: context.tr('截图', 'Take screenshot'),
            icon: const Icon(
              Icons.photo_camera_outlined,
              size: 22,
              color: Colors.white,
            ),
            onPressed: () => widget.capture(context),
          ),
        ];
        final top = [
          Expanded(
            child: _HudLifetime(
              onChanged: (visible) {
                if (mounted) _visibleBars.value += visible ? 1 : -1;
              },
              child: ValueListenableBuilder(
                valueListenable: widget.title,
                builder: (context, title, _) => NouveauCinemaTopBar(
                  title: title,
                  trailing: actions,
                  onBack: () {
                    if (isFullscreen(context)) {
                      exitFullscreen(context);
                    } else {
                      Navigator.of(context).maybePop();
                    }
                  },
                ),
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
                if (desktop && !moveVolume) const MaterialDesktopVolumeButton(),
              ],
              trailing: [
                if (!compact) skip,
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
        final mobileTheme = MaterialVideoControlsThemeData(
          visibleOnMount: _visibleBars.value > 0,
          volumeGesture: true,
          brightnessGesture: true,
          seekGesture: true,
          seekOnDoubleTap: true,
          speedUpOnLongPress: true,
          speedUpFactor: 2,
          controlsTransitionDuration: duration,
          backdropColor: const Color(0x66000000),
          seekBarPositionColor: NouveauColors.cinemaGold,
          seekBarThumbColor: NouveauColors.cinemaGold,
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
          ],
        );
        final desktopTheme = MaterialDesktopVideoControlsThemeData(
          visibleOnMount: _visibleBars.value > 0,
          playAndPauseOnTap: true,
          toggleFullscreenOnDoublePress: true,
          modifyVolumeOnScroll: true,
          hideMouseOnControlsRemoval: true,
          controlsTransitionDuration: duration,
          seekBarPositionColor: NouveauColors.cinemaGold,
          seekBarThumbColor: NouveauColors.cinemaGold,
          seekBarColor: const Color(0x4DFFFFFF),
          seekBarBufferColor: const Color(0x66FFFFFF),
          seekBarHeight: 3,
          seekBarHoverHeight: 5,
          buttonBarHeight: barHeight,
          topButtonBarMargin: margin,
          bottomButtonBarMargin: margin,
          topButtonBar: top,
          bottomButtonBar: bottom,
          bufferingIndicatorBuilder: _buffering,
        );
        return Stack(
          fit: StackFit.expand,
          children: [
            if (!pip)
              // media_kit_video 2.0.1 caches the first theme in its injector.
              // Replace only the controls at breakpoints, never the video.
              MaterialDesktopVideoControlsTheme(
                key: ValueKey((
                  desktop,
                  compact,
                  moveNext,
                  moveVolume,
                  barHeight,
                  mode,
                  duration,
                  Localizations.localeOf(context),
                )),
                normal: desktopTheme,
                fullscreen: desktopTheme,
                child: MaterialVideoControlsTheme(
                  normal: mobileTheme,
                  fullscreen: mobileTheme,
                  child: AdaptiveVideoControls(widget.video),
                ),
              ),
            _captions(pip, top: captionTop, bottom: captionBottom),
          ],
        );
      },
    ),
  );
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
      final minWidth = leading.isEmpty ? 224.0 : 270.0;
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
