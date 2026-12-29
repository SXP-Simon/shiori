import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart' show PlayerState;
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/models/playback_sections.dart';
import 'package:shiori/ui/player/skip_controls.dart';

/// Sleep timer presets inspired by Kazumi's player overflow menu.
enum SleepTimerMode {
  off,
  afterEpisode,
  minutes15,
  minutes30,
  minutes60,
  custom;

  Duration? get presetDuration => switch (this) {
    SleepTimerMode.minutes15 => const Duration(minutes: 15),
    SleepTimerMode.minutes30 => const Duration(minutes: 30),
    SleepTimerMode.minutes60 => const Duration(minutes: 60),
    _ => null,
  };
}

@immutable
class SleepTimerState {
  const SleepTimerState({this.mode = SleepTimerMode.off, this.remaining});

  final SleepTimerMode mode;
  final Duration? remaining;

  bool get active => mode != SleepTimerMode.off;

  static String formatCountdown(Duration d) {
    final total = d.inSeconds < 0 ? 0 : d.inSeconds;
    final h = total ~/ 3600;
    final m = (total % 3600) ~/ 60;
    final s = total % 60;
    if (h > 0) {
      return '$h:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
    }
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  String summary(BuildContext context) => switch (mode) {
    SleepTimerMode.off => context.tr('不开启', 'Off'),
    SleepTimerMode.afterEpisode => context.tr('播完本集', 'After episode'),
    _ when remaining != null => formatCountdown(remaining!),
    SleepTimerMode.minutes15 => context.tr('15 分钟', '15 min'),
    SleepTimerMode.minutes30 => context.tr('30 分钟', '30 min'),
    SleepTimerMode.minutes60 => context.tr('60 分钟', '60 min'),
    SleepTimerMode.custom => context.tr('自定义', 'Custom'),
  };
}

String _formatBitrate(num bps) {
  if (bps >= 1000000) return '${(bps / 1000000).toStringAsFixed(2)} Mbps';
  if (bps >= 1000) return '${(bps / 1000).round()} kbps';
  return '${bps.round()} bps';
}

/// Builds concise, tabular playback statistics for [NouveauCinemaInfoOverlay].
List<(String, String)> collectPlayerInfoRows(
  BuildContext context, {
  required PlayerState state,
  required String sourceLabel,
  bool webView = false,
}) {
  final vTrack = state.track.video;
  final aTrack = state.track.audio;
  final vParams = state.videoParams;
  final aParams = state.audioParams;

  final status = state.buffering
      ? context.tr('缓冲中', 'Buffering')
      : state.playing
      ? context.tr('播放中', 'Playing')
      : context.tr('已暂停', 'Paused');

  final bufferAhead = state.buffer - state.position;
  final progressText = [
    '${SleepTimerState.formatCountdown(state.position)} / ${SleepTimerState.formatCountdown(state.duration)}',
    if (bufferAhead > const Duration(milliseconds: 500))
      context.tr(
        '缓冲 +${bufferAhead.inSeconds}s',
        'buf +${bufferAhead.inSeconds}s',
      ),
  ].join(' · ');

  final w = state.width ?? vParams.w ?? vTrack.w;
  final h = state.height ?? vParams.h ?? vTrack.h;
  final pix = (vParams.hwPixelformat?.isNotEmpty == true)
      ? vParams.hwPixelformat!
      : (vParams.pixelformat ?? '');
  final resText = w != null && h != null && w > 0 && h > 0
      ? ['$w×$h', if (pix.isNotEmpty) pix].join(' · ')
      : '';

  final videoCodec = [
    if (vTrack.codec?.isNotEmpty == true) vTrack.codec!,
    if (vTrack.decoder?.isNotEmpty == true) '[${vTrack.decoder!}]',
    if (vParams.colormatrix?.isNotEmpty == true) vParams.colormatrix!,
  ].join(' ');

  final audioCodec = [
    if (aTrack.codec?.isNotEmpty == true) aTrack.codec!,
    if (aTrack.decoder?.isNotEmpty == true) '[${aTrack.decoder!}]',
  ].join(' ');

  final audioFormat = [
    if ((aParams.sampleRate ?? aTrack.samplerate) case final sr? when sr > 0)
      '$sr Hz',
    if (aParams.hrChannels?.isNotEmpty == true)
      aParams.hrChannels!
    else if (aParams.channels?.isNotEmpty == true)
      aParams.channels!
    else if ((aParams.channelCount ?? aTrack.channelscount) case final ch?
        when ch > 0)
      '$ch ch',
    if (state.audioBitrate != null && state.audioBitrate! > 0)
      _formatBitrate(state.audioBitrate!)
    else if (aTrack.bitrate != null && aTrack.bitrate! > 0)
      _formatBitrate(aTrack.bitrate!),
  ].join(' · ');

  return <(String, String)>[
    (context.tr('后端', 'Engine'), webView ? 'WebView' : 'media_kit · libmpv'),
    if (sourceLabel.trim().isNotEmpty)
      (context.tr('线路', 'Source'), sourceLabel.trim()),
    (context.tr('状态', 'State'), status),
    (context.tr('进度', 'Progress'), progressText),
    if (resText.isNotEmpty) (context.tr('分辨率', 'Resolution'), resText),
    if (vTrack.fps != null && vTrack.fps! > 0)
      (context.tr('帧率', 'FPS'), '${vTrack.fps!.toStringAsFixed(2)} fps'),
    if (videoCodec.isNotEmpty) (context.tr('视频编码', 'Video'), videoCodec),
    if (vTrack.bitrate != null && vTrack.bitrate! > 0)
      (context.tr('视频码率', 'V-Bitrate'), _formatBitrate(vTrack.bitrate!)),
    if (audioCodec.isNotEmpty) (context.tr('音频编码', 'Audio'), audioCodec),
    if (audioFormat.isNotEmpty) (context.tr('音频格式', 'A-Format'), audioFormat),
    (
      context.tr('播放速度', 'Speed'),
      '${state.rate == state.rate.roundToDouble() ? state.rate.toStringAsFixed(1) : state.rate}×',
    ),
  ];
}

Future<T?> _showDarkCinemaPanel<T>(
  BuildContext context, {
  required WidgetBuilder builder,
  double drawerWidth = 360,
  double maxBottomHeightFraction = 0.78,
}) {
  final size = MediaQuery.sizeOf(context);
  final wide = size.width >= 560;
  final reduceMotion = MediaQuery.disableAnimationsOf(context);

  // A chip paints its translucent ink on a Material canvas. Keep that canvas,
  // the switches and nested dialogs on the same dark surface as the player.
  Widget panel(BuildContext routeContext) {
    final dark = buildNouveauTheme(routeContext.nouveauKind, Brightness.dark);
    return Theme(
      data: dark.copyWith(
        canvasColor: NouveauColors.cinemaPopup,
        chipTheme: dark.chipTheme.copyWith(
          checkmarkColor: dark.colorScheme.onPrimary,
        ),
      ),
      child: Builder(builder: builder),
    );
  }

  final bars = nouveauSystemBars(Brightness.dark);
  if (wide) {
    return showGeneralDialog<T>(
      context: context,
      barrierDismissible: true,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      barrierColor: Colors.black54,
      transitionDuration: reduceMotion
          ? Duration.zero
          : const Duration(milliseconds: 220),
      pageBuilder: (dialogContext, _, _) =>
          AnnotatedRegion<SystemUiOverlayStyle>(
            value: bars,
            child: SafeArea(
              child: Align(
                alignment: AlignmentDirectional.centerEnd,
                child: Padding(
                  padding: const EdgeInsets.all(10),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: drawerWidth),
                    child: Material(
                      color: NouveauColors.cinemaPopup,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(22),
                        side: BorderSide(
                          color: dialogContext.nouveau.cinemaAccent.withValues(
                            alpha: 0.24,
                          ),
                        ),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: panel(dialogContext),
                    ),
                  ),
                ),
              ),
            ),
          ),
      transitionBuilder: (_, animation, _, child) {
        if (reduceMotion) return child;
        final curved = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
        );
        return SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(0.18, 0),
            end: Offset.zero,
          ).animate(curved),
          child: FadeTransition(opacity: curved, child: child),
        );
      },
    );
  }

  return showModalBottomSheet<T>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    backgroundColor: NouveauColors.cinemaPopup,
    shape: RoundedRectangleBorder(
      borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      side: BorderSide(
        color: context.nouveau.cinemaAccent.withValues(alpha: 0.22),
      ),
    ),
    constraints: BoxConstraints(
      maxWidth: 560,
      maxHeight: size.height * maxBottomHeightFraction,
    ),
    builder: (context) => AnnotatedRegion<SystemUiOverlayStyle>(
      value: bars,
      child: panel(context),
    ),
  );
}

/// Opens an in-player dark-glass episode selector drawer/sheet without exiting fullscreen.
Future<void> showCinemaEpisodesSheet(
  BuildContext context, {
  required List<EpisodeItem> episodes,
  required int currentEpisode,
  required Set<int> watchedEpisodes,
  required ValueChanged<String> onSelect,
}) {
  return _showDarkCinemaPanel<void>(
    context,
    drawerWidth: 380,
    builder: (sheet) => _CinemaEpisodesPanel(
      episodes: episodes,
      currentEpisode: currentEpisode,
      watchedEpisodes: watchedEpisodes,
      onSelect: (watchUrl) {
        Navigator.of(sheet).pop();
        onSelect(watchUrl);
      },
    ),
  );
}

class _CinemaEpisodesPanel extends StatefulWidget {
  const _CinemaEpisodesPanel({
    required this.episodes,
    required this.currentEpisode,
    required this.watchedEpisodes,
    required this.onSelect,
  });

  final List<EpisodeItem> episodes;
  final int currentEpisode;
  final Set<int> watchedEpisodes;
  final ValueChanged<String> onSelect;

  @override
  State<_CinemaEpisodesPanel> createState() => _CinemaEpisodesPanelState();
}

class _CinemaEpisodesPanelState extends State<_CinemaEpisodesPanel> {
  static const int _pageSize = 30;
  final _ranges = ScrollController();
  final _list = ScrollController();
  late final _current = widget.episodes.indexWhere(
    (e) => e.number == widget.currentEpisode,
  );
  late int _pageIndex = _current ~/ _pageSize;
  late double _rangeExtent;
  late double _episodeExtent;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scale = MediaQuery.textScalerOf(context);
    _rangeExtent = 60 + scale.scale(12) * 5;
    _episodeExtent = 32 + scale.scale(14) * 1.5;
    _revealSelection();
  }

  void _revealSelection() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      void center(ScrollController controller, int index, double extent) {
        if (!controller.hasClients) return;
        final position = controller.position;
        final target = (index + 0.5) * extent - position.viewportDimension / 2;
        controller.jumpTo(target.clamp(0.0, position.maxScrollExtent));
      }

      center(_ranges, _pageIndex, _rangeExtent);
      final index = _current - _pageIndex * _pageSize;
      center(
        _list,
        index >= 0 && index < _pageSize ? index : 0,
        _episodeExtent,
      );
    });
  }

  @override
  void dispose() {
    _ranges.dispose();
    _list.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final accent = context.nouveau.cinemaAccent;
    final total = widget.episodes.length;
    final pageCount = (total / _pageSize).ceil();
    final start = (_pageIndex * _pageSize).clamp(0, total);
    final end = (start + _pageSize).clamp(start, total);
    final slice = widget.episodes.sublist(start, end);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 14, 10, 10),
          child: Row(
            children: [
              Icon(Icons.playlist_play_rounded, color: accent, size: 22),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  context.isChinese ? '选集 · 共 $total 集' : 'Episodes · $total',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    fontFamilyFallback: kNouveauCjkFallback,
                  ),
                ),
              ),
              IconButton(
                tooltip: context.tr('关闭', 'Close'),
                icon: const Icon(
                  Icons.close_rounded,
                  color: Colors.white70,
                  size: 20,
                ),
                onPressed: () => Navigator.of(context).pop(),
              ),
            ],
          ),
        ),
        if (pageCount > 1)
          SizedBox(
            height: 30 + MediaQuery.textScalerOf(context).scale(12) * 1.5,
            child: ListView.builder(
              controller: _ranges,
              itemExtent: _rangeExtent,
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              itemCount: pageCount,
              itemBuilder: (_, i) {
                final first = i * _pageSize;
                final last = (first + _pageSize - 1).clamp(first, total - 1);
                final lo = widget.episodes[first].number;
                final hi = widget.episodes[last].number;
                final selected = i == _pageIndex;
                return Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: ChoiceChip(
                    selected: selected,
                    showCheckmark: false,
                    label: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        lo == hi ? '$lo' : '$lo–$hi',
                        style: TextStyle(
                          color: selected ? Colors.black : Colors.white70,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                    selectedColor: accent,
                    backgroundColor: Colors.white.withValues(alpha: 0.08),
                    side: BorderSide(
                      color: selected
                          ? accent
                          : Colors.white.withValues(alpha: 0.14),
                    ),
                    onSelected: (_) {
                      setState(() => _pageIndex = i);
                      _revealSelection();
                    },
                  ),
                );
              },
            ),
          ),
        const SizedBox(height: 6),
        Flexible(
          child: ListView.builder(
            controller: _list,
            itemExtent: _episodeExtent,
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 16),
            itemCount: slice.length,
            itemBuilder: (_, index) {
              final ep = slice[index];
              final active = ep.number == widget.currentEpisode;
              final watched = widget.watchedEpisodes.contains(ep.number);
              final distinctTitle =
                  ep.title.trim().isNotEmpty &&
                  ep.title.trim().toLowerCase() != 'episode ${ep.number}';
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Material(
                  color: active
                      ? accent.withValues(alpha: 0.18)
                      : Colors.white.withValues(alpha: 0.05),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                    side: BorderSide(
                      color: active
                          ? accent
                          : Colors.white.withValues(alpha: 0.08),
                      width: active ? 1.2 : 0.8,
                    ),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: () => widget.onSelect(ep.watchUrl),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 11,
                      ),
                      child: Row(
                        children: [
                          SizedBox(
                            width: _episodeExtent - 14,
                            child: FittedBox(
                              alignment: AlignmentDirectional.centerStart,
                              fit: BoxFit.scaleDown,
                              child: Text(
                                ep.number.toString().padLeft(2, '0'),
                                style: TextStyle(
                                  color: active
                                      ? accent
                                      : watched
                                      ? Colors.white60
                                      : Colors.white,
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w700,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          Expanded(
                            child: Text(
                              distinctTitle
                                  ? ep.title.trim()
                                  : (context.isChinese
                                        ? '第 ${ep.number} 集'
                                        : 'Episode ${ep.number}'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: active
                                    ? accent
                                    : watched
                                    ? Colors.white70
                                    : Colors.white,
                                fontSize: 13,
                                fontWeight: active
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                                fontFamilyFallback: kNouveauCjkFallback,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          if (active)
                            Icon(
                              Icons.graphic_eq_rounded,
                              color: accent,
                              size: 18,
                            )
                          else if (watched)
                            Icon(
                              Icons.check_circle_outline_rounded,
                              color: Colors.white38,
                              size: 16,
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

/// Opens the extensible top-right `⋮` misc player settings panel.
Future<void> showCinemaSkipSettings(
  BuildContext context, {
  required ValueListenable<SkipSettings> settings,
  required ValueChanged<SkipSettings> onChanged,
}) => _showDarkCinemaPanel<void>(
  context,
  drawerWidth: 390,
  builder: (_) => SkipSettingsPanel(settings: settings, onChanged: onChanged),
);

typedef CinemaInlineActions = ({VoidCallback capture, VoidCallback lock});

Future<void> showCinemaMoreSheet(
  BuildContext context, {
  required ValueListenable<SleepTimerState> sleepTimer,
  required void Function(SleepTimerMode mode, {Duration? customDuration})
  onSelectSleepTimer,
  required ValueListenable<bool> showInfo,
  required ValueChanged<bool> onShowInfoChanged,
  required ValueListenable<BoxFit> videoFit,
  required ValueChanged<BoxFit> onVideoFitChanged,
  bool? autoNext,
  ValueChanged<bool>? onAutoNextChanged,
  bool? rememberSpeed,
  ValueChanged<bool>? onRememberSpeedChanged,
  Widget? audioTracksMenu,
  ValueChanged<BuildContext>? onInputs,
  ValueChanged<BuildContext>? onSkips,
  CinemaInlineActions? inlineActions,
  bool? autoPip,
  ValueChanged<bool>? onAutoPipChanged,
}) {
  return _showDarkCinemaPanel<void>(
    context,
    drawerWidth: 350,
    builder: (sheet) => _CinemaMorePanel(
      sleepTimer: sleepTimer,
      onSelectSleepTimer: onSelectSleepTimer,
      showInfo: showInfo,
      onShowInfoChanged: onShowInfoChanged,
      videoFit: videoFit,
      onVideoFitChanged: onVideoFitChanged,
      autoNext: autoNext,
      onAutoNextChanged: onAutoNextChanged,
      rememberSpeed: rememberSpeed,
      onRememberSpeedChanged: onRememberSpeedChanged,
      audioTracksMenu: audioTracksMenu,
      onInputs: onInputs,
      onSkips: onSkips,
      inlineActions: inlineActions,
      autoPip: autoPip,
      onAutoPipChanged: onAutoPipChanged,
    ),
  );
}

class _CinemaMorePanel extends StatefulWidget {
  const _CinemaMorePanel({
    required this.sleepTimer,
    required this.onSelectSleepTimer,
    required this.showInfo,
    required this.onShowInfoChanged,
    required this.videoFit,
    required this.onVideoFitChanged,
    this.autoNext,
    this.onAutoNextChanged,
    this.rememberSpeed,
    this.onRememberSpeedChanged,
    this.audioTracksMenu,
    this.onInputs,
    this.onSkips,
    this.inlineActions,
    this.autoPip,
    this.onAutoPipChanged,
  });

  final ValueListenable<SleepTimerState> sleepTimer;
  final void Function(SleepTimerMode mode, {Duration? customDuration})
  onSelectSleepTimer;
  final ValueListenable<bool> showInfo;
  final ValueChanged<bool> onShowInfoChanged;
  final ValueListenable<BoxFit> videoFit;
  final ValueChanged<BoxFit> onVideoFitChanged;
  final bool? autoNext;
  final ValueChanged<bool>? onAutoNextChanged;
  final bool? rememberSpeed;
  final ValueChanged<bool>? onRememberSpeedChanged;
  final Widget? audioTracksMenu;
  final ValueChanged<BuildContext>? onInputs;
  final ValueChanged<BuildContext>? onSkips;
  final CinemaInlineActions? inlineActions;
  final bool? autoPip;
  final ValueChanged<bool>? onAutoPipChanged;

  @override
  State<_CinemaMorePanel> createState() => _CinemaMorePanelState();
}

class _CinemaMorePanelState extends State<_CinemaMorePanel> {
  bool _sleepExpanded = false;
  late bool _autoPip = widget.autoPip ?? true;

  void _setAutoPip(bool value) {
    setState(() => _autoPip = value);
    widget.onAutoPipChanged?.call(value);
  }

  late bool _autoNext = widget.autoNext ?? false;
  late bool _rememberSpeed = widget.rememberSpeed ?? true;

  Future<void> _pickCustomMinutes(BuildContext context) async {
    final picked = await showDialog<int>(
      context: context,
      builder: (_) => const _CustomSleepMinutesDialog(),
    );
    if (picked != null && mounted) {
      widget.onSelectSleepTimer(
        SleepTimerMode.custom,
        customDuration: Duration(minutes: picked),
      );
    }
  }

  Widget _tile({
    required IconData icon,
    required String title,
    String? subtitle,
    Widget? trailing,
    VoidCallback? onTap,
    bool highlighted = false,
  }) {
    final accent = context.nouveau.cinemaAccent;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        child: Row(
          children: [
            Icon(icon, size: 20, color: highlighted ? accent : Colors.white70),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      color: highlighted ? accent : Colors.white,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      fontFamilyFallback: kNouveauCjkFallback,
                    ),
                  ),
                  if (subtitle != null && subtitle.isNotEmpty)
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: highlighted
                            ? accent.withValues(alpha: 0.85)
                            : Colors.white54,
                        fontSize: 11.5,
                        fontFeatures: const [FontFeature.tabularFigures()],
                        fontFamilyFallback: kNouveauCjkFallback,
                      ),
                    ),
                ],
              ),
            ),
            ?trailing,
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final accent = context.nouveau.cinemaAccent;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(8, 12, 8, 18),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 0, 2, 6),
            child: Row(
              children: [
                Icon(Icons.tune_rounded, color: accent, size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    context.tr('更多与播放设置', 'More & playback'),
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      fontFamilyFallback: kNouveauCjkFallback,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: context.tr('关闭', 'Close'),
                  icon: const Icon(
                    Icons.close_rounded,
                    color: Colors.white70,
                    size: 20,
                  ),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
          ),
          if (widget.inlineActions case final actions?)
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                for (final (icon, label, run) in [
                  (
                    Icons.photo_camera_outlined,
                    context.tr('截图', 'Take screenshot'),
                    actions.capture,
                  ),
                  (
                    Icons.lock_open_rounded,
                    context.tr('锁定屏幕', 'Lock screen'),
                    actions.lock,
                  ),
                ])
                  IconButton(
                    tooltip: label,
                    color: Colors.white,
                    icon: Icon(icon),
                    onPressed: () {
                      Navigator.pop(context);
                      run();
                    },
                  ),
              ],
            ),
          ValueListenableBuilder<SleepTimerState>(
            valueListenable: widget.sleepTimer,
            builder: (context, timer, _) => Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _tile(
                  icon: Icons.bedtime_outlined,
                  title: context.tr('定时关闭', 'Sleep timer'),
                  subtitle: timer.summary(context),
                  highlighted: timer.active,
                  trailing: Icon(
                    _sleepExpanded
                        ? Icons.expand_less_rounded
                        : Icons.expand_more_rounded,
                    color: Colors.white70,
                    size: 20,
                  ),
                  onTap: () => setState(() => _sleepExpanded = !_sleepExpanded),
                ),
                if (_sleepExpanded)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        for (final (mode, label) in [
                          (SleepTimerMode.off, context.tr('不开启', 'Off')),
                          (
                            SleepTimerMode.afterEpisode,
                            context.tr('播完本集', 'After ep'),
                          ),
                          (
                            SleepTimerMode.minutes15,
                            context.tr('15 分钟', '15 min'),
                          ),
                          (
                            SleepTimerMode.minutes30,
                            context.tr('30 分钟', '30 min'),
                          ),
                          (
                            SleepTimerMode.minutes60,
                            context.tr('60 分钟', '60 min'),
                          ),
                        ])
                          ChoiceChip(
                            label: Text(label),
                            selected: timer.mode == mode,
                            selectedColor: accent,
                            backgroundColor: Colors.white.withValues(
                              alpha: 0.08,
                            ),
                            side: BorderSide(
                              color: timer.mode == mode
                                  ? accent
                                  : Colors.white.withValues(alpha: 0.14),
                            ),
                            labelStyle: TextStyle(
                              color: timer.mode == mode
                                  ? Colors.black
                                  : Colors.white,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              fontFamilyFallback: kNouveauCjkFallback,
                            ),
                            onSelected: (_) => widget.onSelectSleepTimer(mode),
                          ),
                        ActionChip(
                          label: Text(context.tr('自定义', 'Custom')),
                          backgroundColor: timer.mode == SleepTimerMode.custom
                              ? accent
                              : Colors.white.withValues(alpha: 0.08),
                          side: BorderSide(
                            color: timer.mode == SleepTimerMode.custom
                                ? accent
                                : Colors.white.withValues(alpha: 0.14),
                          ),
                          labelStyle: TextStyle(
                            color: timer.mode == SleepTimerMode.custom
                                ? Colors.black
                                : Colors.white,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            fontFamilyFallback: kNouveauCjkFallback,
                          ),
                          onPressed: () => _pickCustomMinutes(context),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          ValueListenableBuilder<bool>(
            valueListenable: widget.showInfo,
            builder: (context, active, _) => _tile(
              icon: Icons.analytics_outlined,
              title: context.tr('播放信息', 'Player info'),
              subtitle: context.tr(
                '显示解码、分辨率、码率等状态',
                'Show codec, resolution and bitrate',
              ),
              highlighted: active,
              trailing: Switch(
                value: active,
                activeThumbColor: accent,
                onChanged: widget.onShowInfoChanged,
              ),
              onTap: () => widget.onShowInfoChanged(!active),
            ),
          ),
          if (widget.onAutoNextChanged != null)
            _tile(
              icon: Icons.playlist_play_rounded,
              title: context.tr('自动连播', 'Autoplay next'),
              highlighted: _autoNext,
              trailing: Switch(
                value: _autoNext,
                activeThumbColor: accent,
                onChanged: (v) {
                  setState(() => _autoNext = v);
                  widget.onAutoNextChanged!(v);
                },
              ),
              onTap: () {
                final next = !_autoNext;
                setState(() => _autoNext = next);
                widget.onAutoNextChanged!(next);
              },
            ),
          if (widget.autoPip != null)
            _tile(
              icon: Icons.picture_in_picture_alt_outlined,
              title: context.tr('自动小窗播放', 'Automatic picture-in-picture'),
              subtitle: context.tr(
                '播放时回到桌面，自动进入小窗',
                'Enter PiP when going Home during playback',
              ),
              highlighted: _autoPip,
              trailing: Switch(
                value: _autoPip,
                activeThumbColor: accent,
                onChanged: _setAutoPip,
              ),
              onTap: () => _setAutoPip(!_autoPip),
            ),
          if (widget.onRememberSpeedChanged != null)
            _tile(
              icon: Icons.speed_rounded,
              title: context.tr('记忆倍速', 'Remember speed'),
              subtitle: context.tr(
                '跨剧集与番剧保持上次倍速',
                'Keep speed across episodes & anime',
              ),
              highlighted: _rememberSpeed,
              trailing: Switch(
                value: _rememberSpeed,
                activeThumbColor: accent,
                onChanged: (v) {
                  setState(() => _rememberSpeed = v);
                  widget.onRememberSpeedChanged!(v);
                },
              ),
              onTap: () {
                final next = !_rememberSpeed;
                setState(() => _rememberSpeed = next);
                widget.onRememberSpeedChanged!(next);
              },
            ),
          if (widget.onSkips != null)
            _tile(
              icon: Icons.fast_forward_rounded,
              title: context.tr('跳过设置', 'Skip settings'),
              subtitle: context.tr(
                '片头片尾、广告与快进按钮',
                'Intros, endings, ads and forward button',
              ),
              trailing: const Icon(
                Icons.chevron_right_rounded,
                color: Colors.white70,
              ),
              onTap: () => widget.onSkips!(context),
            ),
          if (widget.onInputs != null)
            _tile(
              icon: Icons.tune_rounded,
              title: context.tr('快捷键与手势', 'Shortcuts & gestures'),
              trailing: const Icon(
                Icons.chevron_right_rounded,
                color: Colors.white70,
              ),
              onTap: () => widget.onInputs!(context),
            ),
          ValueListenableBuilder<BoxFit>(
            valueListenable: widget.videoFit,
            builder: (context, fit, _) => Padding(
              padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(
                        Icons.aspect_ratio_rounded,
                        size: 19,
                        color: Colors.white70,
                      ),
                      const SizedBox(width: 12),
                      Flexible(
                        child: Text(
                          context.tr('画面比例', 'Aspect ratio'),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            fontFamilyFallback: kNouveauCjkFallback,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      for (final (value, label) in [
                        (BoxFit.contain, context.tr('适应', 'Fit')),
                        (BoxFit.cover, context.tr('铺满', 'Crop')),
                        (BoxFit.fill, context.tr('拉伸', 'Stretch')),
                      ])
                        ChoiceChip(
                          label: Text(label),
                          selected: fit == value,
                          selectedColor: accent,
                          backgroundColor: Colors.white.withValues(alpha: 0.08),
                          side: BorderSide(
                            color: fit == value
                                ? accent
                                : Colors.white.withValues(alpha: 0.14),
                          ),
                          labelStyle: TextStyle(
                            color: fit == value ? Colors.black : Colors.white,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            fontFamilyFallback: kNouveauCjkFallback,
                          ),
                          onSelected: (_) => widget.onVideoFitChanged(value),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          ?widget.audioTracksMenu,
        ],
      ),
    );
  }
}

class _CustomSleepMinutesDialog extends StatefulWidget {
  const _CustomSleepMinutesDialog();

  @override
  State<_CustomSleepMinutesDialog> createState() =>
      _CustomSleepMinutesDialogState();
}

class _CustomSleepMinutesDialogState extends State<_CustomSleepMinutesDialog> {
  final _textController = TextEditingController(text: '45');
  int? _minutes = 45;

  void _submit() {
    final value = _minutes;
    if (value != null) Navigator.of(context).pop(value);
  }

  @override
  void dispose() {
    _textController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final accent = context.nouveau.cinemaAccent;
    return AlertDialog(
      scrollable: true,
      backgroundColor: NouveauColors.cinemaPopup,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: accent.withValues(alpha: 0.30)),
      ),
      title: Text(
        context.tr('自定义定时关闭', 'Custom sleep timer'),
        style: const TextStyle(color: Colors.white, fontSize: 16),
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              for (final preset in [10, 20, 45, 90, 120])
                ChoiceChip(
                  label: Text('$preset ${context.tr('分', 'm')}'),
                  selected: _minutes == preset,
                  selectedColor: accent,
                  backgroundColor: Colors.white.withValues(alpha: 0.08),
                  labelStyle: TextStyle(
                    color: _minutes == preset ? Colors.black : Colors.white70,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                  onSelected: (_) => setState(() {
                    _minutes = preset;
                    _textController.text = '$preset';
                  }),
                ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _textController,
            keyboardType: TextInputType.number,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _submit(),
            style: const TextStyle(color: Colors.white),
            decoration: InputDecoration(
              labelText: context.tr('分钟（1–180）', 'Minutes (1–180)'),
              errorText: _minutes == null
                  ? context.tr('请输入 1–180 的整数', 'Enter 1 to 180 minutes')
                  : null,
              labelStyle: const TextStyle(color: Colors.white70),
            ),
            onChanged: (v) {
              final parsed = int.tryParse(v.trim(), radix: 10);
              setState(() {
                _minutes = parsed != null && parsed >= 1 && parsed <= 180
                    ? parsed
                    : null;
              });
            },
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(
            context.tr('取消', 'Cancel'),
            style: const TextStyle(color: Colors.white70),
          ),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: accent,
            foregroundColor: Colors.black,
          ),
          onPressed: _minutes == null ? null : _submit,
          child: Text(context.tr('开启', 'Start')),
        ),
      ],
    );
  }
}
