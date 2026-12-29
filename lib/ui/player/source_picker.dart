import 'package:flutter/material.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/l10n/app_language.dart';

/// Playback commands remain independent from the current pin.
typedef PlayerSourceItem = NouveauTheaterSourceItem;

class PlayerSourcePicker extends StatelessWidget {
  const PlayerSourcePicker({
    super.key,
    required this.items,
    required this.status,
    required this.pending,
    required this.autoNext,
    required this.onAutoNext,
    required this.onRecheck,
    this.audioTracks,
    this.onClearPin,
    this.onManage,
    this.onMatch,
    this.onOnline,
    this.onTrySub,
    this.problems = const [],
  });

  final List<PlayerSourceItem> items;
  final String status;
  final bool pending;
  final bool autoNext;
  final ValueChanged<bool> onAutoNext;
  final VoidCallback onRecheck;
  final Widget? audioTracks;
  final VoidCallback? onClearPin;
  final VoidCallback? onManage;
  final VoidCallback? onMatch;
  final VoidCallback? onOnline;
  final VoidCallback? onTrySub;
  final List<String> problems;

  @override
  Widget build(BuildContext context) => NouveauTheaterSourcePicker(
    title: context.tr('播放线路', 'Playback sources'),
    onClose: () => Navigator.maybePop(context),
    items: items,
    status: status,
    pending: pending,
    audioTracks: audioTracks,
    openPageTooltip: context.tr('用浏览器打开播放页', 'Open page in browser'),
    pinTooltip: context.tr('固定为本番偏好', 'Prefer for this title'),
    unpinTooltip: context.tr('取消固定', 'Unpin'),
    pinHint: context.tr(
      '点选可立即切换或重试。固定的线路会优先用于这部番。',
      'Tap to switch or retry. Pin a source to prefer it for this title.',
    ),
    actions: [
      if (onOnline != null)
        (
          Icons.cloud_outlined,
          context.tr('查找在线线路', 'Find online sources'),
          onOnline!,
        )
      else
        (
          Icons.refresh_rounded,
          context.tr('重新检测', 'Recheck sources'),
          onRecheck,
        ),
      if (onManage != null)
        (Icons.tune_rounded, context.tr('管理订阅源', 'Manage sources'), onManage!),
      if (onMatch != null)
        (Icons.link_rounded, context.tr('校正番名', 'Match titles'), onMatch!),
      if (onClearPin != null)
        (
          Icons.push_pin_outlined,
          context.tr('取消本番偏好', 'Clear preference'),
          onClearPin!,
        ),
      if (onTrySub != null)
        (
          Icons.subtitles_rounded,
          context.tr('切换至原声 SUB 试试', 'Try SUB original audio'),
          onTrySub!,
        ),
    ],
    problems: problems,
    problemsTitle: context.tr(
      '未匹配的来源（${problems.length}）',
      'Unmatched sources (${problems.length})',
    ),
    autoNext: (
      title: context.tr('自动连播', 'Autoplay next episode'),
      subtitle: context.tr(
        '播完后自动切到下一集，优先使用本地缓存。',
        'Continue after the episode ends, using downloads first.',
      ),
      value: autoNext,
      onChanged: onAutoNext,
    ),
  );
}
