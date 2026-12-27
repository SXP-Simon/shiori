import 'package:flutter/material.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/l10n/app_language.dart';

/// Display data only. A tap uses the route once. Pinning is an independent,
/// explicit action and never a consequence of automatic failover.
class PlayerSourceItem {
  const PlayerSourceItem({
    required this.label,
    required this.description,
    required this.icon,
    this.active = false,
    this.pinned = false,
    this.failed = false,
    this.onPlay,
    this.onPin,
    this.onPage,
  });

  final String label;
  final String description;
  final IconData icon;
  final bool active;
  final bool pinned;
  final bool failed;
  final VoidCallback? onPlay;
  final VoidCallback? onPin;
  final VoidCallback? onPage;
}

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
  Widget build(BuildContext context) {
    final palette = context.nouveau;
    final scheme = palette.scheme;
    final text = Theme.of(context).textTheme;
    final narrow =
        MediaQuery.sizeOf(context).width < 340 ||
        MediaQuery.textScalerOf(context).scale(16) > 21;
    return SafeArea(
      top: false,
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(18, 0, 18, 20),
        children: [
          Row(
            children: [
              if (pending)
                NouveauCinemaSpinner(
                  icon: Icons.radar_rounded,
                  size: 32,
                  color: palette.accentInk,
                )
              else
                const PrismGlyphBadge(icon: Icons.dns_rounded),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  context.tr('播放线路', 'Playback sources'),
                  style: text.titleLarge,
                ),
              ),
              IconButton(
                tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
                onPressed: () => Navigator.maybePop(context),
                icon: const Icon(Icons.close_rounded),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Semantics(
            liveRegion: true,
            child: Text(
              status,
              style: text.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
            ),
          ),
          if (pending) ...[
            const SizedBox(height: 10),
            const NouveauStreamingShimmer(
              width: double.infinity,
              height: 4,
              radius: 2,
            ),
          ],
          ?audioTracks,
          const SizedBox(height: 12),
          Wrap(
            spacing: 6,
            runSpacing: 2,
            children: [
              if (onOnline != null)
                _action(
                  context,
                  Icons.cloud_outlined,
                  context.tr('查找在线线路', 'Find online sources'),
                  onOnline!,
                )
              else
                _action(
                  context,
                  Icons.refresh_rounded,
                  context.tr('重新检测', 'Recheck sources'),
                  onRecheck,
                ),
              if (onManage != null)
                _action(
                  context,
                  Icons.tune_rounded,
                  context.tr('管理订阅源', 'Manage sources'),
                  onManage!,
                ),
              if (onMatch != null)
                _action(
                  context,
                  Icons.link_rounded,
                  context.tr('校正番名', 'Match titles'),
                  onMatch!,
                ),
              if (onClearPin != null)
                _action(
                  context,
                  Icons.push_pin_outlined,
                  context.tr('取消本番偏好', 'Clear preference'),
                  onClearPin!,
                ),
              if (onTrySub != null)
                _action(
                  context,
                  Icons.subtitles_rounded,
                  context.tr('切换至原声 SUB 试试', 'Try SUB original audio'),
                  onTrySub!,
                ),
            ],
          ),
          if (items.isNotEmpty) ...[
            const SizedBox(height: 8),
            if (items.any((option) => option.onPin != null))
              Text(
                context.tr(
                  '点选可立即切换或重试。固定的线路会优先用于这部番。',
                  'Tap to switch or retry. Pin a source to prefer it for this title.',
                ),
                style: text.labelMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            const SizedBox(height: 8),
            for (final item in items) _SourceRow(item: item, narrow: narrow),
          ],
          if (problems.isNotEmpty) ...[
            const SizedBox(height: 6),
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              childrenPadding: const EdgeInsets.only(bottom: 12),
              title: Text(
                context.tr(
                  '未匹配的来源（${problems.length}）',
                  'Unmatched sources (${problems.length})',
                ),
                style: text.titleSmall,
              ),
              expandedCrossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final problem in problems)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: SizedBox(
                      width: double.infinity,
                      child: Text(problem, style: text.bodyMedium),
                    ),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 6),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            value: autoNext,
            onChanged: onAutoNext,
            title: Text(
              context.tr('自动连播', 'Autoplay next episode'),
              style: text.titleMedium,
            ),
            subtitle: Text(
              context.tr(
                '播完后自动切到下一集，优先使用本地缓存。',
                'Continue after the episode ends, using downloads first.',
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _action(
    BuildContext context,
    IconData icon,
    String title,
    VoidCallback onTap,
  ) => TextButton.icon(
    onPressed: onTap,
    icon: Icon(icon, size: 18),
    label: Text(title),
    style: TextButton.styleFrom(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      backgroundColor: context.nouveau.accentFill,
      foregroundColor: context.nouveau.accentInk,
    ),
  );
}

class _SourceRow extends StatelessWidget {
  const _SourceRow({required this.item, required this.narrow});

  final PlayerSourceItem item;
  final bool narrow;

  @override
  Widget build(BuildContext context) {
    final palette = context.nouveau;
    final scheme = palette.scheme;
    final text = Theme.of(context).textTheme;
    final color = item.active ? palette.accentInk : scheme.onSurface;
    final labels = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          item.label,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: text.titleSmall?.copyWith(color: color),
        ),
        const SizedBox(height: 3),
        Text(
          item.description,
          style: text.bodySmall?.copyWith(
            color: item.failed && !item.active
                ? scheme.error
                : scheme.onSurfaceVariant,
          ),
        ),
      ],
    );
    final actions = <Widget>[
      if (item.onPage != null)
        IconButton(
          tooltip: context.tr('用浏览器打开播放页', 'Open page in browser'),
          icon: const Icon(Icons.open_in_new_rounded, size: 20),
          onPressed: item.onPage,
        ),
      if (item.onPin != null)
        IconButton(
          tooltip: item.pinned
              ? context.tr('取消固定', 'Unpin')
              : context.tr('固定为本番偏好', 'Prefer for this title'),
          icon: Icon(
            item.pinned ? Icons.push_pin_rounded : Icons.push_pin_outlined,
            size: 20,
            color: item.pinned ? palette.accentInk : scheme.onSurfaceVariant,
          ),
          onPressed: item.onPin,
        ),
    ];
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Material(
        color: item.active ? palette.accentFill : scheme.surfaceContainerLow,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(
            color: item.active ? palette.accentStroke : palette.hairline,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: Semantics(
          selected: item.active,
          child: InkWell(
            onTap: item.onPlay,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(13, 11, 6, 11),
              child: Row(
                children: [
                  if (!narrow) ...[
                    PrismGlyphBadge(
                      icon: item.active ? Icons.play_arrow_rounded : item.icon,
                      color: item.active
                          ? palette.accentInk
                          : scheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: 10),
                  ],
                  Expanded(
                    child: narrow && actions.length > 1
                        ? Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              labels,
                              Wrap(children: actions),
                            ],
                          )
                        : labels,
                  ),
                  if (!narrow || actions.length == 1) ...actions,
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
