import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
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

/// Opens the episode selector without leaving fullscreen.
Future<void> showCinemaEpisodesSheet(
  BuildContext context, {
  required List<EpisodeItem> episodes,
  required int currentEpisode,
  required Set<int> watchedEpisodes,
  required ValueChanged<String> onSelect,
}) {
  String episodeTitle(BuildContext context, EpisodeItem episode) {
    final title = episode.title.trim();
    if (title.isNotEmpty &&
        title.toLowerCase() != 'episode ${episode.number}') {
      return title;
    }
    return context.tr('第 ${episode.number} 集', 'Episode ${episode.number}');
  }

  return showNouveauCinemaPanel<void>(
    context: context,
    drawerWidth: NouveauCinemaEpisodeList.drawerWidth,
    builder: (sheet) => NouveauCinemaEpisodeList(
      title: sheet.tr(
        '选集 · 共 ${episodes.length} 集',
        'Episodes · ${episodes.length}',
      ),
      episodes: [
        for (final episode in episodes)
          NouveauEpisodeItem(
            number: episode.number,
            title: episodeTitle(sheet, episode),
          ),
      ],
      currentEpisodeNumber: currentEpisode,
      watchedEpisodes: watchedEpisodes,
      watchedLabel: sheet.tr('已看', 'Watched'),
      closeTooltip: sheet.tr('关闭', 'Close'),
      onClose: () => Navigator.of(sheet).pop(),
      onSelectIndex: (index) {
        Navigator.of(sheet).pop();
        onSelect(episodes[index].watchUrl);
      },
    ),
  );
}

Future<void> showCinemaSkipSettings(
  BuildContext context, {
  required ValueListenable<SkipSettings> settings,
  required ValueChanged<SkipSettings> onChanged,
}) => showNouveauCinemaPanel<void>(
  context: context,
  drawerWidth: NouveauCinemaSettingsPanel.formDrawerWidth,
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
  return showNouveauCinemaPanel<void>(
    context: context,
    drawerWidth: NouveauCinemaSettingsPanel.drawerWidth,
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
    final picked = await showNouveauDialog<int>(
      context: context,
      builder: (context) => NouveauCinemaNumberDialog(
        min: 1,
        max: 180,
        initialValue: 45,
        title: context.tr('自定义定时关闭', 'Custom sleep timer'),
        presets: {
          for (final preset in [10, 20, 45, 90, 120])
            preset: '$preset ${context.tr('分', 'm')}',
        },
        fieldLabel: context.tr('分钟（1–180）', 'Minutes (1–180)'),
        errorMessage: context.tr('请输入 1–180 的整数', 'Enter 1 to 180 minutes'),
        cancelLabel: context.tr('取消', 'Cancel'),
        confirmLabel: context.tr('开启', 'Start'),
      ),
    );
    if (picked != null && mounted) {
      widget.onSelectSleepTimer(
        SleepTimerMode.custom,
        customDuration: Duration(minutes: picked),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return NouveauCinemaSettingsPanel(
      title: context.tr('更多与播放设置', 'More & playback'),
      icon: Icons.tune_rounded,
      closeTooltip: context.tr('关闭', 'Close'),
      onClose: () => Navigator.of(context).pop(),
      actions: [
        if (widget.inlineActions case final actions?)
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
            NouveauCinemaIconButton(
              tooltip: label,
              icon: icon,
              onPressed: () {
                Navigator.pop(context);
                run();
              },
            ),
      ],
      children: [
        ValueListenableBuilder<SleepTimerState>(
          valueListenable: widget.sleepTimer,
          builder: (context, timer, _) => NouveauCinemaSetting.expandable(
            icon: Icons.bedtime_outlined,
            title: context.tr('定时关闭', 'Sleep timer'),
            subtitle: timer.summary(context),
            highlighted: timer.active,
            expanded: _sleepExpanded,
            onTap: () => setState(() => _sleepExpanded = !_sleepExpanded),
            child: NouveauCinemaChoices<SleepTimerMode>(
              value: timer.mode,
              options: {
                SleepTimerMode.off: context.tr('不开启', 'Off'),
                SleepTimerMode.afterEpisode: context.tr('播完本集', 'After ep'),
                SleepTimerMode.minutes15: context.tr('15 分钟', '15 min'),
                SleepTimerMode.minutes30: context.tr('30 分钟', '30 min'),
                SleepTimerMode.minutes60: context.tr('60 分钟', '60 min'),
                SleepTimerMode.custom: context.tr('自定义', 'Custom'),
              },
              onChanged: (mode) {
                if (mode == SleepTimerMode.custom) {
                  _pickCustomMinutes(context);
                } else {
                  widget.onSelectSleepTimer(mode);
                }
              },
            ),
          ),
        ),
        ValueListenableBuilder<bool>(
          valueListenable: widget.showInfo,
          builder: (context, active, _) => NouveauCinemaSetting.toggle(
            icon: Icons.analytics_outlined,
            title: context.tr('播放信息', 'Player info'),
            subtitle: context.tr(
              '显示解码、分辨率、码率等状态',
              'Show codec, resolution and bitrate',
            ),
            value: active,
            onChanged: widget.onShowInfoChanged,
          ),
        ),
        if (widget.onAutoNextChanged != null)
          NouveauCinemaSetting.toggle(
            icon: Icons.playlist_play_rounded,
            title: context.tr('自动连播', 'Autoplay next'),
            value: _autoNext,
            onChanged: (v) {
              setState(() => _autoNext = v);
              widget.onAutoNextChanged!(v);
            },
          ),
        if (widget.autoPip != null)
          NouveauCinemaSetting.toggle(
            icon: Icons.picture_in_picture_alt_outlined,
            title: context.tr('自动小窗播放', 'Automatic picture-in-picture'),
            subtitle: context.tr(
              '播放时回到桌面，自动进入小窗',
              'Enter PiP when going Home during playback',
            ),
            value: _autoPip,
            onChanged: _setAutoPip,
          ),
        if (widget.onRememberSpeedChanged != null)
          NouveauCinemaSetting.toggle(
            icon: Icons.speed_rounded,
            title: context.tr('记忆倍速', 'Remember speed'),
            subtitle: context.tr(
              '跨剧集与番剧保持上次倍速',
              'Keep speed across episodes & anime',
            ),
            value: _rememberSpeed,
            onChanged: (v) {
              setState(() => _rememberSpeed = v);
              widget.onRememberSpeedChanged!(v);
            },
          ),
        if (widget.onSkips != null)
          NouveauCinemaSetting.link(
            icon: Icons.fast_forward_rounded,
            title: context.tr('跳过设置', 'Skip settings'),
            subtitle: context.tr(
              '片头片尾、广告与快进按钮',
              'Intros, endings, ads and forward button',
            ),
            onTap: () => widget.onSkips!(context),
          ),
        if (widget.onInputs != null)
          NouveauCinemaSetting.link(
            icon: Icons.tune_rounded,
            title: context.tr('快捷键与手势', 'Shortcuts & gestures'),
            onTap: () => widget.onInputs!(context),
          ),
        ValueListenableBuilder<BoxFit>(
          valueListenable: widget.videoFit,
          builder: (context, fit, _) => NouveauCinemaChoices<BoxFit>(
            icon: Icons.aspect_ratio_rounded,
            title: context.tr('画面比例', 'Aspect ratio'),
            value: fit,
            options: {
              BoxFit.contain: context.tr('适应', 'Fit'),
              BoxFit.cover: context.tr('铺满', 'Crop'),
              BoxFit.fill: context.tr('拉伸', 'Stretch'),
            },
            onChanged: widget.onVideoFitChanged,
          ),
        ),
        ?widget.audioTracksMenu,
      ],
    );
  }
}
