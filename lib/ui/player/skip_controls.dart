import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/models/playback_sections.dart';
import 'package:shiori/services/player/section_skip.dart';

/// All skip messages occupy the same small area, outside the caption band.
/// A passive acknowledgement never consumes a tap on the video.
class CinemaSkipHint extends StatelessWidget {
  const CinemaSkipHint({
    super.key,
    required this.prompt,
    required this.onActivate,
    required this.onDismiss,
  });

  final SkipPrompt prompt;
  final VoidCallback onActivate;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final kind = switch (prompt.kind) {
      SectionKind.opening => context.tr('片头', 'intro'),
      SectionKind.ending => context.tr('片尾', 'ending'),
      SectionKind.ad => context.tr('广告', 'ad'),
      null => '',
    };
    final seconds = prompt.seconds;
    final (label, action, icon) = switch (prompt.notice) {
      SkipNotice.offer => (
        context.tr('跳过$kind', 'Skip $kind'),
        null,
        Icons.fast_forward_rounded,
      ),
      SkipNotice.countdown => (
        context.tr('$seconds 秒后跳过$kind', 'Skipping $kind in ${seconds}s'),
        context.tr('取消', 'Cancel'),
        null,
      ),
      SkipNotice.undo => (
        context.tr('已跳过$kind', 'Skipped $kind'),
        context.tr('撤销', 'Undo'),
        null,
      ),
      SkipNotice.filtered => (
        context.tr('已过滤广告', 'Ad filtered'),
        null,
        Icons.check_rounded,
      ),
      SkipNotice.forwarded => (
        context.tr('前进 $seconds 秒', 'Forward ${seconds}s'),
        null,
        Icons.fast_forward_rounded,
      ),
    };
    final interactive = action != null || prompt.notice == SkipNotice.offer;
    return NouveauCinemaNotice(
      label: label,
      actionLabel: action,
      icon: icon,
      emphasized: interactive,
      onTap: !interactive
          ? null
          : prompt.notice == SkipNotice.countdown
          ? onDismiss
          : onActivate,
    );
  }
}

class SkipSettingsPanel extends StatelessWidget {
  const SkipSettingsPanel({
    super.key,
    required this.settings,
    required this.onChanged,
  });

  final ValueListenable<SkipSettings> settings;
  final ValueChanged<SkipSettings> onChanged;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: settings,
    builder: (context, value, _) => NouveauCinemaSettingsPanel(
      inset: true,
      icon: Icons.fast_forward_rounded,
      title: context.tr('跳过设置', 'Skip settings'),
      closeTooltip: context.tr('关闭', 'Close'),
      onClose: () => Navigator.pop(context),
      children: [
        NouveauCinemaChoices<SkipMode>(
          title: context.tr('片头片尾', 'Intros and endings'),
          value: value.songs,
          options: {
            SkipMode.off: context.tr('关闭', 'Off'),
            SkipMode.prompt: context.tr('仅提示', 'Ask'),
            SkipMode.automatic: context.tr('自动跳过', 'Auto-skip'),
          },
          showCheckmark: false,
          onChanged: (mode) => onChanged(value.copyWith(songs: mode)),
          description: context.tr(
            '优先使用视频章节和片源标记。自动跳过前有 5 秒可取消，只有时长线索时仅提示。',
            'Uses chapters and source markers first. You have 5 seconds to cancel. Length estimates only show a button.',
          ),
        ),
        const NouveauCinemaDivider(),
        NouveauCinemaSetting.toggle(
          title: context.tr('补充社区时间点', 'Community timings'),
          subtitle: context.tr(
            '在线播放时向 AniSkip 查询，只发送 MyAnimeList 编号、集数和视频时长。',
            'For online playback, share only the MyAnimeList ID, episode number and duration with AniSkip.',
          ),
          value: value.community,
          onChanged: (v) => onChanged(value.copyWith(community: v)),
        ),
        NouveauCinemaSetting.toggle(
          title: context.tr('过滤 HLS 广告', 'Filter HLS ads'),
          subtitle: context.tr(
            '下次打开订阅源时过滤已确认的插播。保留原时间轴时可点提示跳过。',
            'Applies the next time you open a subscription stream. When the timeline must stay intact, tap to skip marked ads.',
          ),
          value: value.filterAds,
          onChanged: (v) => onChanged(value.copyWith(filterAds: v)),
        ),
        const NouveauCinemaDivider(),
        NouveauCinemaStepper(
          min: 5,
          max: 180,
          value: value.forwardSeconds,
          resetValue: const SkipSettings().forwardSeconds,
          resetLabel: context.tr('恢复 85 秒', 'Reset to 85s'),
          decreaseTooltip: context.tr('减少一秒', 'One second less'),
          increaseTooltip: context.tr('增加一秒', 'One second more'),
          labelBuilder: (seconds) =>
              context.tr('快进按钮 · $seconds 秒', 'Forward button · ${seconds}s'),
          onChanged: (v) => onChanged(value.copyWith(forwardSeconds: v)),
        ),
      ],
    ),
  );
}
