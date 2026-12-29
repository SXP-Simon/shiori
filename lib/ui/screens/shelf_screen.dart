import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/core/rules/kazumi_rule.dart';
import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/anilist/library.dart';
import 'package:shiori/ui/bangumi/common.dart';
import 'package:shiori/ui/bangumi/shelf_pane.dart';
import 'package:shiori/ui/bangumi/watch_settings.dart';
import 'package:shiori/ui/screens/anime_detail_screen.dart';
import 'package:shiori/ui/screens/settings_subpages.dart';
import 'package:shiori/ui/screens/theater_screen.dart';
import 'package:shiori/ui/widgets/anilist_icon.dart';
import 'package:shiori/ui/widgets/anilist_sheets.dart';
import 'package:shiori/ui/widgets/download_library.dart';
import 'package:shiori/ui/widgets/shelf_connect_banner.dart';
import 'package:shiori/ui/widgets/shiori_toast.dart';

class ShelfScreen extends StatefulWidget {
  const ShelfScreen({
    super.key,
    required this.controller,
    this.onGoDiscover,
    this.paneNotifier,
    this.settingsOnly = false,
  });

  final AppController controller;
  final VoidCallback? onGoDiscover;
  final ValueNotifier<int>? paneNotifier;
  final bool settingsOnly;

  @override
  State<ShelfScreen> createState() => _ShelfScreenState();
}

enum _HistoryModeFilter { all, mainland, english }

class _ShelfScreenState extends State<ShelfScreen> {
  late int _pane;
  final _visited = <int>{};
  _HistoryModeFilter _historyFilter = _HistoryModeFilter.all;
  late final Future<PackageInfo> _package = PackageInfo.fromPlatform();

  @override
  void initState() {
    super.initState();
    _visit(widget.paneNotifier?.value ?? 0);
    widget.paneNotifier?.addListener(_onExternalPaneChanged);
  }

  @override
  void didUpdateWidget(covariant ShelfScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.paneNotifier != widget.paneNotifier) {
      oldWidget.paneNotifier?.removeListener(_onExternalPaneChanged);
      widget.paneNotifier?.addListener(_onExternalPaneChanged);
      _visit(widget.paneNotifier?.value ?? _pane);
    }
  }

  @override
  void dispose() {
    widget.paneNotifier?.removeListener(_onExternalPaneChanged);
    super.dispose();
  }

  void _visit(int value) {
    _pane = value.clamp(0, 2);
    _visited.add(_pane);
  }

  void _onExternalPaneChanged() {
    final target = widget.paneNotifier?.value;
    if (target != null && target != _pane && mounted) {
      setState(() => _visit(target));
    }
  }

  void _setPane(int value) {
    setState(() => _visit(value));
    if (widget.paneNotifier != null && widget.paneNotifier!.value != value) {
      widget.paneNotifier!.value = value;
    }
  }

  void _openDetail(AnimeCardItem item) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => AnimeDetailScreen(
          controller: widget.controller,
          infoUrl: item.infoUrl,
          initialItem: item,
        ),
      ),
    );
  }

  void _openTheater(WatchProgress progress) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => TheaterScreen(
          controller: widget.controller,
          watchUrl: progress.episodeWatchUrl,
          infoUrl: progress.infoUrl,
          initialProgress: progress,
          initialAudio: progress.audio,
        ),
      ),
    );
  }

  void _openRuleSheet({KazumiRule? existing}) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) =>
          _KazumiRuleSheet(controller: widget.controller, existing: existing),
    );
  }

  @override
  Widget build(BuildContext context) {
    final topInset = MediaQuery.paddingOf(context).top;

    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        if (widget.settingsOnly) {
          return Padding(
            padding: EdgeInsets.only(top: topInset + 6),
            child: _buildAtelierPane(context),
          );
        }

        return Column(
          children: [
            LayoutBuilder(
              builder: (context, constraints) {
                final inset = NouveauPosterLayout.inset(constraints.maxWidth);
                final compact = constraints.maxWidth < 520;
                return Padding(
                  padding: EdgeInsets.fromLTRB(inset, topInset + 10, inset, 8),
                  child: PrismSectionHeader(
                    title: context.tr('书签匣', 'Library'),
                    large: true,
                    trailing: _paneTabs(
                      context,
                      constraints.maxWidth - inset * 2,
                      compact: compact,
                    ),
                  ),
                );
              },
            ),
            Expanded(
              child: IndexedStack(
                index: _pane,
                children: [
                  // Keep each scroll position after the pane's first visit.
                  for (var index = 0; index < 3; index++)
                    if (_visited.contains(index))
                      TickerMode(
                        enabled: _pane == index,
                        child: switch (index) {
                          0 => _buildBookmarksPane(context),
                          1 => _buildHistoryPane(context),
                          _ => DownloadLibrary(controller: widget.controller),
                        },
                      )
                    else
                      const SizedBox.shrink(),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _paneTabs(
    BuildContext context,
    double width, {
    required bool compact,
  }) {
    const icons = [
      Icons.bookmark_rounded,
      Icons.history_rounded,
      Icons.download_done_rounded,
    ];
    var labels = [
      context.tr('我的追番', 'Saved'),
      context.tr('观看历史', 'History'),
      context.tr('离线缓存', 'Offline'),
    ];
    var showIcons = true;
    if (compact) {
      // PrismSegmentedPill splits the line evenly. Allow 8 px for its frame,
      // 12 px per slot for padding, and 15 + 4 px for each icon and gap.
      final available = (width - 8) / labels.length - 12;
      final style = Theme.of(context).textTheme.labelMedium?.copyWith(
        fontSize: 12.5,
        fontWeight: FontWeight.w700,
      );
      final painter = TextPainter(
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
        maxLines: 1,
      );
      double measure(String label) {
        painter.text = TextSpan(text: label, style: style);
        painter.layout();
        return painter.width.ceilToDouble();
      }

      var widest = labels.map(measure).reduce(math.max);
      showIcons = widest + 19 <= available;
      if (widest > available && context.isChinese) {
        labels = const ['追番', '历史', '离线'];
        widest = labels.map(measure).reduce(math.max);
      }
      painter.dispose();
      if (widest > available) {
        return Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final (index, label) in labels.indexed)
              NouveauSelectablePill(
                label: label,
                selected: _pane == index,
                onTap: () {
                  if (_pane == index) return;
                  HapticFeedback.selectionClick();
                  _setPane(index);
                },
              ),
          ],
        );
      }
    }
    return PrismSegmentedPill<int>(
      compact: compact,
      selected: _pane,
      onChanged: _setPane,
      options: [
        for (final (index, label) in labels.indexed)
          PillOption(
            value: index,
            icon: showIcons ? icons[index] : null,
            label: label,
          ),
      ],
    );
  }

  Widget _buildBookmarksPane(BuildContext context) {
    final app = widget.controller;
    if (app.useBangumi) {
      return BangumiShelfPane(
        controller: app,
        onGoDiscover: widget.onGoDiscover,
        onOpenLegacyCard: _openDetail,
      );
    }
    return _AniListShelfPane(
      controller: app,
      onGoDiscover: widget.onGoDiscover,
      onOpenDetail: _openDetail,
    );
  }

  ViewingMode? get _selectedHistoryMode => switch (_historyFilter) {
    _HistoryModeFilter.all => null,
    _HistoryModeFilter.mainland => ViewingMode.mainland,
    _HistoryModeFilter.english => ViewingMode.english,
  };

  void _openHistoryDetail(WatchProgress progress) {
    if (progress.infoUrl.isEmpty) {
      _openTheater(progress);
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => AnimeDetailScreen(
          controller: widget.controller,
          infoUrl: progress.infoUrl,
          initialItem: AnimeCardItem(
            slug: progress.slug,
            infoUrl: progress.infoUrl,
            enTitle: progress.enTitle,
            jpTitle: progress.jpTitle,
            posterUrl: progress.posterUrl,
            backdropUrl: progress.backdropUrl,
          ),
        ),
      ),
    );
  }

  Future<void> _setClipboard(bool enabled) => reportAction(
    context,
    () => widget.controller.setClipboardLinkDetect(enabled),
    success: enabled
        ? context.tr('已开启剪贴板链接直达', 'Clipboard quick jump enabled')
        : context.tr('已关闭剪贴板链接直达', 'Clipboard quick jump disabled'),
    failure: context.tr('未能保存剪贴板设置', 'Could not save clipboard settings.'),
    icon: Icons.content_paste_go_rounded,
  );

  Future<void> _deleteHistory(WatchProgress progress) async {
    final app = widget.controller;
    try {
      await app.removeProgress(progress.slug);
      if (!mounted) return;
      showSuccessToast(
        context,
        context.tr('已删除一条观看记录', 'History entry removed'),
        icon: Icons.history_rounded,
        action: (
          label: context.tr('撤销', 'Undo'),
          onTap: () async {
            if (!mounted || app != widget.controller) return;
            try {
              final restored = await app.restoreProgress(progress);
              if (!mounted) return;
              showToast(
                context,
                restored
                    ? context.tr('已恢复观看记录', 'History entry restored')
                    : context.tr('已保留更新的观看进度', 'Kept the newer watch progress'),
                tone: restored ? ToastTone.success : ToastTone.info,
              );
            } catch (_) {
              if (mounted) {
                showErrorToast(
                  context,
                  context.tr(
                    '无法恢复观看记录',
                    'Could not restore the history entry.',
                  ),
                );
              }
            }
          },
        ),
      );
    } catch (_) {
      if (mounted) {
        showErrorToast(
          context,
          context.tr(
            '未能删除观看记录，请重试',
            'Could not remove the history entry. Try again.',
          ),
        );
      }
    }
  }

  Future<void> _confirmClearHistory(ViewingMode? mode) async {
    final label = switch (mode) {
      ViewingMode.mainland => context.tr('大陆追番观看历史', 'Mainland watch history'),
      ViewingMode.english => context.tr('英配动漫观看历史', 'English catalog history'),
      null => context.tr('全部观看历史', 'all watch history'),
    };
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(context.tr('清空观看历史', 'Clear watch history')),
        content: Text(
          context.tr(
            '确认清空$label？不会影响追番收藏与离线缓存。',
            'Clear $label? Bookmarks and offline downloads will stay on this device.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(context.tr('取消', 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(context.tr('确认清空', 'Clear')),
          ),
        ],
      ),
    );
    if (ok == true && mounted) {
      try {
        await widget.controller.clearProgress(mode: mode);
        if (mounted) {
          showSuccessToast(context, context.tr('已清空$label', 'Cleared $label'));
        }
      } catch (_) {
        if (mounted) {
          showErrorToast(
            context,
            context.tr('未能清空观看历史，请重试', 'Could not clear history. Try again.'),
          );
        }
      }
    }
  }

  String _bucketLabel(BuildContext context, WatchHistoryBucket bucket) =>
      switch (bucket) {
        WatchHistoryBucket.today => context.tr('今天', 'Today'),
        WatchHistoryBucket.yesterday => context.tr('昨天', 'Yesterday'),
        WatchHistoryBucket.thisWeek => context.tr('近 7 天', 'Past 7 days'),
        WatchHistoryBucket.earlier => context.tr('更早', 'Earlier'),
      };

  Widget _buildHistoryPane(BuildContext context) {
    final controller = widget.controller;
    final allHistory = controller.resumeList;
    final lang = controller.titleLanguage;
    final scheme = context.nouveau.scheme;
    final textTheme = Theme.of(context).textTheme;

    if (allHistory.isEmpty) {
      return NouveauCrestEmptyState(
        title: context.tr('暂无观看记录', 'No watch history yet'),
        subtitle: context.tr(
          '播放过的番剧会自动记录进度与观看时间，随时续播',
          'Start an episode to record your progress and watch time here.',
        ),
        bottomPadding: 112,
      );
    }

    final mainlandCount = allHistory.where((p) => p.isMainland).length;
    final englishCount = allHistory.length - mainlandCount;
    final mode = _selectedHistoryMode;
    final history = mode == null
        ? allHistory
        : allHistory.where((p) => p.effectiveMode == mode).toList();
    final totalWatchedSec = controller.totalWatchedSeconds(mode: mode);
    final totalWatchedLabel = WatchProgress.formatDurationCompact(
      totalWatchedSec,
      chinese: context.isChinese,
    );

    final now = DateTime.now();
    final grouped = <WatchHistoryBucket, List<WatchProgress>>{};
    for (final entry in history) {
      final bucket = entry.historyBucket(now: now);
      (grouped[bucket] ??= <WatchProgress>[]).add(entry);
    }
    const bucketOrder = [
      WatchHistoryBucket.today,
      WatchHistoryBucket.yesterday,
      WatchHistoryBucket.thisWeek,
      WatchHistoryBucket.earlier,
    ];

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final hPad = NouveauPosterLayout.inset(width);
        final compact = width < 520;
        final gridWidth = math.max(200.0, width - hPad * 2);
        final cols = width < 560
            ? 1
            : width < 900
            ? 2
            : width < 1200
            ? 3
            : 4;
        const spacing = 16.0;
        final tileWidth = (gridWidth - (cols - 1) * spacing) / cols;
        final textScale = MediaQuery.textScalerOf(context).scale(15);
        final metaHeight =
            MediaQuery.textScalerOf(context).scale(12) * 3.8 + 14;
        final tileHeight =
            tileWidth * 9 / 16 + textScale * 1.28 + 10 + metaHeight;

        return CustomScrollView(
          key: const PageStorageKey('shelf.history'),
          physics: const BouncingScrollPhysics(),
          slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.fromLTRB(hPad, 4, hPad, 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: PrismSegmentedPill<_HistoryModeFilter>(
                        key: const ValueKey('history-mode-filter'),
                        compact: compact,
                        selected: _historyFilter,
                        onChanged: (value) =>
                            setState(() => _historyFilter = value),
                        options: [
                          PillOption(
                            value: _HistoryModeFilter.all,
                            label: context.tr(
                              '全部 (${allHistory.length})',
                              'All (${allHistory.length})',
                            ),
                          ),
                          PillOption(
                            value: _HistoryModeFilter.mainland,
                            label: context.tr(
                              '大陆追番 ($mainlandCount)',
                              'Mainland ($mainlandCount)',
                            ),
                          ),
                          PillOption(
                            value: _HistoryModeFilter.english,
                            label: context.tr(
                              '英配动漫 ($englishCount)',
                              'English ($englishCount)',
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Icon(
                          Icons.schedule_rounded,
                          size: 15,
                          color: scheme.onSurfaceVariant,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            totalWatchedLabel.isNotEmpty
                                ? context.tr(
                                    '共 ${history.length} 部 · 累计观看 $totalWatchedLabel',
                                    '${history.length} titles · $totalWatchedLabel watched',
                                  )
                                : context.tr(
                                    '共 ${history.length} 部观看记录',
                                    '${history.length} watch history ${history.length == 1 ? 'entry' : 'entries'}',
                                  ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.labelMedium?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                        if (history.isNotEmpty)
                          TextButton.icon(
                            key: const ValueKey('history-clear-button'),
                            onPressed: () => _confirmClearHistory(mode),
                            icon: const Icon(
                              Icons.delete_sweep_outlined,
                              size: 17,
                            ),
                            label: Text(context.tr('清空', 'Clear')),
                            style: TextButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 4,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            if (history.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: NouveauCrestEmptyState(
                  title: mode == ViewingMode.mainland
                      ? context.tr('暂无大陆追番记录', 'No Mainland history yet')
                      : context.tr(
                          '暂无英配动漫记录',
                          'No English catalog history yet',
                        ),
                  subtitle: context.tr(
                    '切换上方筛选可查看另一模式的观看记录',
                    'Switch the filter above to inspect records from the other mode.',
                  ),
                  bottomPadding: 112,
                ),
              )
            else ...[
              for (final bucket in bucketOrder)
                if (grouped[bucket] case final items?
                    when items.isNotEmpty) ...[
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(hPad, 10, hPad, 10),
                      child: Row(
                        children: [
                          Text(
                            _bucketLabel(context, bucket),
                            style: textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            '${items.length}',
                            style: textTheme.labelSmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(hPad, 0, hPad, 8),
                    sliver: SliverGrid(
                      delegate: SliverChildBuilderDelegate((context, index) {
                        final progress = items[index];
                        return _HistoryRecordCard(
                          progress: progress,
                          title: progress.titleFor(lang),
                          now: now,
                          onResume: () => _openTheater(progress),
                          onOpenDetail: progress.infoUrl.isNotEmpty
                              ? () => _openHistoryDetail(progress)
                              : null,
                          onDelete: () => _deleteHistory(progress),
                        );
                      }, childCount: items.length),
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: cols,
                        crossAxisSpacing: spacing,
                        mainAxisSpacing: 14,
                        mainAxisExtent: tileHeight,
                      ),
                    ),
                  ),
                ],
              const SliverToBoxAdapter(child: SizedBox(height: 108)),
            ],
          ],
        );
      },
    );
  }

  Widget _buildAtelierPane(BuildContext context) {
    final controller = widget.controller;
    final scheme = Theme.of(context).colorScheme;

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760),
        child: ListView(
          physics: const BouncingScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 112),
          children: [
            PrismSectionHeader(
              title: context.tr('偏好设置', 'Preferences'),
              large: true,
              trailing: FutureBuilder<PackageInfo>(
                future: _package,
                builder: (context, snapshot) {
                  final version = snapshot.data?.version;
                  if (version == null || version.isEmpty) {
                    return const SizedBox.shrink();
                  }
                  return NouveauFactPill(
                    label: version.contains('-')
                        ? context.tr('预发布 · v$version', 'Preview · v$version')
                        : 'v$version',
                  );
                },
              ),
            ),
            const SizedBox(height: 20),
            ServicesCard(
              controller: controller,
              onOpenRuleSheet: _openRuleSheet,
            ),
            const SizedBox(height: 20),
            PrismGroupedCard(
              header: PrismSectionHeader(
                title: context.tr('播放与连接', 'Playback & system'),
                icon: Icons.tune_rounded,
              ),
              children: [
                ListenableBuilder(
                  listenable: controller.downloads.libraryChanges,
                  builder: (context, _) {
                    final cachedCount = controller.downloads.completedCount;
                    final activeCount = controller.downloads.activeCount;
                    final subtitle = controller.isMainland
                        ? (activeCount > 0
                              ? context.tr(
                                  '缓存中 $activeCount 集',
                                  '$activeCount downloading',
                                )
                              : cachedCount > 0
                              ? context.tr(
                                  '已缓存 $cachedCount 集',
                                  '$cachedCount downloaded',
                                )
                              : context.tr(
                                  '离线缓存与存储空间管理',
                                  'Offline cache and storage',
                                ))
                        : [
                            controller.preferredAudio.name.toUpperCase(),
                            controller.titleLanguage == TitleLanguage.en
                                ? 'EN'
                                : context.tr('日本語', 'Romaji'),
                            if (activeCount > 0)
                              context.tr(
                                '缓存中 $activeCount 集',
                                '$activeCount downloading',
                              )
                            else if (cachedCount > 0)
                              context.tr(
                                '已缓存 $cachedCount 集',
                                '$cachedCount downloaded',
                              ),
                          ].join(' · ');
                    return PrismListRow(
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => PlaybackStorageSettingsScreen(
                            controller: controller,
                          ),
                        ),
                      ),
                      leading: const PrismGlyphBadge(
                        icon: Icons.play_circle_outline_rounded,
                      ),
                      title: context.tr('播放与缓存', 'Playback & downloads'),
                      subtitle: subtitle,
                      trailing: const Icon(
                        Icons.chevron_right_rounded,
                        size: 18,
                      ),
                    );
                  },
                ),
                PrismListRow(
                  leading: const PrismGlyphBadge(
                    icon: Icons.network_check_rounded,
                  ),
                  title: context.tr('连接与诊断', 'Connections'),
                  subtitle: controller.network.address.isNotEmpty
                      ? context.tr(
                          '已为 ${controller.network.services.length} 项服务设置代理',
                          'Proxy for ${controller.network.services.length} services',
                        )
                      : controller.network.bangumiEndpoints.hasCustom
                      ? context.tr(
                          '已启用自定义 Bangumi 端点',
                          'Custom Bangumi endpoints active',
                        )
                      : context.tr(
                          '检测服务可用性，配置代理与自定义端点',
                          'Check availability, proxy or custom endpoints',
                        ),
                  onTap: () => openConnections(context, controller),
                  trailing: const Icon(Icons.chevron_right_rounded, size: 18),
                ),
                PrismListRow(
                  keepTrailingInline: true,
                  leading: const PrismGlyphBadge(
                    icon: Icons.content_paste_go_rounded,
                  ),
                  title: context.tr('剪贴板链接直达', 'Clipboard quick jump'),
                  subtitle: context.tr(
                    '打开时自动识别 Bangumi / AniList 链接并跳转',
                    'Detect copied Bangumi or AniList links on open',
                  ),
                  onTap: () => _setClipboard(!controller.clipboardLinkDetect),
                  trailing: Switch(
                    value: controller.clipboardLinkDetect,
                    onChanged: _setClipboard,
                  ),
                ),
                ListenableBuilder(
                  listenable: controller.updates,
                  builder: (context, _) {
                    return PrismListRow(
                      keepTrailingInline: true,
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) =>
                              AppUpdatesSettingsScreen(controller: controller),
                        ),
                      ),
                      leading: const PrismGlyphBadge(
                        icon: Icons.system_update_rounded,
                      ),
                      title: context.tr('版本与更新', 'App updates'),
                      subtitle: controller.updates.hasAvailableUpdate
                          ? context.tr(
                              '发现新版本 ${controller.updates.release!.tagName}',
                              '${controller.updates.release!.tagName} is available',
                            )
                          : context.tr(
                              '检查更新日志与安装包校验',
                              'Release notes and installer verification',
                            ),
                      trailing: controller.updates.hasAvailableUpdate
                          ? Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                NouveauFactPill(
                                  label: context.tr('新版本', 'Update'),
                                ),
                                const SizedBox(width: 4),
                                const Icon(
                                  Icons.chevron_right_rounded,
                                  size: 18,
                                ),
                              ],
                            )
                          : const Icon(Icons.chevron_right_rounded, size: 18),
                    );
                  },
                ),
              ],
            ),
            const SizedBox(height: 20),
            PrismGroupedCard(
              header: PrismSectionHeader(
                title: context.tr('外观与主题', 'Appearance'),
                icon: Icons.palette_rounded,
              ),
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 18, 16, 16),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (final kind in BotanicalPalette.values)
                        Expanded(
                          child: NouveauBotanicalOrb(
                            label: context.tr(
                              kind.displayLabelZh,
                              kind.displayLabelEn,
                            ),
                            color: NouveauPalette.of(
                              kind,
                              scheme.brightness,
                            ).swatchColor,
                            selected: controller.palette == kind,
                            onTap: () => controller.setPalette(kind),
                          ),
                        ),
                    ],
                  ),
                ),
                PrismListRow(
                  leading: const PrismGlyphBadge(icon: Icons.language_rounded),
                  title: context.tr('界面语言', 'Language'),
                  trailing: PrismSegmentedPill<AppLanguage>(
                    compact: true,
                    selected: controller.appLanguage,
                    onChanged: controller.setAppLanguage,
                    options: [
                      for (final language in AppLanguage.values)
                        PillOption(value: language, label: language.nativeName),
                    ],
                  ),
                ),
                PrismListRow(
                  leading: const PrismGlyphBadge(icon: Icons.contrast_rounded),
                  title: context.tr('明暗模式', 'Theme'),
                  trailing: PrismSegmentedPill<ThemeMode>(
                    compact: true,
                    selected: controller.themeMode,
                    onChanged: controller.setThemeMode,
                    options: [
                      PillOption(
                        value: ThemeMode.light,
                        label: context.tr('浅色', 'Light'),
                      ),
                      PillOption(
                        value: ThemeMode.system,
                        label: context.tr('系统', 'System'),
                      ),
                      PillOption(
                        value: ThemeMode.dark,
                        label: context.tr('深色', 'Dark'),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _KazumiRuleSheet extends StatefulWidget {
  const _KazumiRuleSheet({required this.controller, this.existing});

  final AppController controller;
  final KazumiRule? existing;

  @override
  State<_KazumiRuleSheet> createState() => _KazumiRuleSheetState();
}

class _KazumiRuleSheetState extends State<_KazumiRuleSheet> {
  static const String _templateJson = '''{
  "api": "5",
  "type": "anime",
  "name": "",
  "version": "1.0",
  "baseURL": "https://",
  "searchURL": "https://.../search?q=@keyword",
  "searchList": "//article",
  "searchName": ".//h3/a",
  "searchResult": ".//h3/a",
  "searchCover": ".//img",
  "chapterRoads": "//div[@class='ep-list']",
  "chapterResult": ".//a"
}''';

  late final TextEditingController _jsonController;
  final TextEditingController _testQueryController = TextEditingController(
    text: 'frieren',
  );

  bool _testing = false;
  bool _parseError = false;
  List<RuleSearchResult> _testResults = const <RuleSearchResult>[];

  @override
  void initState() {
    super.initState();
    _jsonController = TextEditingController(
      text: widget.existing?.toPrettyJson() ?? _templateJson,
    );
  }

  @override
  void dispose() {
    _jsonController.dispose();
    _testQueryController.dispose();
    super.dispose();
  }

  KazumiRule? _parseRule() {
    try {
      final decoded = jsonDecode(_jsonController.text.trim());
      if (decoded is! Map<String, dynamic>) return null;
      final rule = KazumiRule.fromJson(decoded);
      if (rule.name.trim().isEmpty || rule.searchURL.trim().isEmpty) {
        return null;
      }
      return rule;
    } catch (_) {
      return null;
    }
  }

  Future<void> _runTest() async {
    final rule = _parseRule();
    if (rule == null) {
      setState(() => _parseError = true);
      return;
    }
    setState(() {
      _parseError = false;
      _testing = true;
    });
    try {
      final results = await widget.controller.ruleEngine.search(
        rule,
        _testQueryController.text.trim(),
      );
      if (!mounted) return;
      setState(() {
        _testResults = results;
        _testing = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _testResults = const <RuleSearchResult>[];
        _testing = false;
        _parseError = true;
      });
    }
  }

  Future<void> _saveRule() async {
    final rule = _parseRule();
    if (rule == null) {
      setState(() => _parseError = true);
      return;
    }
    try {
      await widget.controller.addCustomRule(rule);
      if (!mounted) return;
      showSuccessToast(context, context.tr('已保存规则源', 'Source rule saved'));
      Navigator.of(context).pop();
    } catch (_) {
      if (mounted) {
        showErrorToast(
          context,
          context.tr('未能保存规则源，请重试', 'Could not save this source. Try again.'),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.nouveau;
    final scheme = palette.scheme;
    final textTheme = Theme.of(context).textTheme;
    final canSave = widget.existing == null || !widget.existing!.builtIn;
    final sheetTitle = widget.existing != null
        ? context.tr(
            '规则名称 · ${widget.existing!.name}',
            'Rule · ${widget.existing!.name}',
          )
        : context.tr('导入 KazumiRules 规则', 'Import a KazumiRules source');

    return NouveauGlassBottomSheet(
      title: sheetTitle,
      titleIcon: Icons.extension_rounded,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          NouveauEditorSurface(
            height: 210,
            hasError: _parseError,
            child: TextField(
              controller: _jsonController,
              maxLines: null,
              expands: true,
              textAlignVertical: TextAlignVertical.top,
              style: TextStyle(
                fontFamily: 'monospace',
                fontFamilyFallback: kNouveauCjkFallback,
                fontSize: 12,
                color: scheme.onSurface,
                height: 1.38,
              ),
              decoration: const InputDecoration(
                isDense: true,
                filled: false,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                contentPadding: EdgeInsets.zero,
              ),
            ),
          ),
          if (_parseError) ...[
            const SizedBox(height: 6),
            Text(
              context.tr(
                '规则 JSON 格式无效或测试请求失败',
                'Check the rule JSON and your connection, then try again.',
              ),
              style: textTheme.labelSmall?.copyWith(color: scheme.error),
            ),
          ],
          const SizedBox(height: 12),
          NouveauPillFieldSurface(
            child: Row(
              children: [
                const Icon(
                  Icons.science_rounded,
                  size: 18,
                  color: NouveauColors.gold,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: _testQueryController,
                    onSubmitted: (_) => _runTest(),
                    style: textTheme.labelMedium,
                    decoration: InputDecoration(
                      isDense: true,
                      hintText: context.tr('测试关键词', 'Search term'),
                      hintStyle: textTheme.labelMedium?.copyWith(
                        color: scheme.onSurfaceVariant.withValues(alpha: 0.6),
                      ),
                      filled: false,
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      contentPadding: EdgeInsets.zero,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: NouveauVineButton(
                  onPressed: _testing ? null : _runTest,
                  icon: _testing ? null : Icons.play_arrow_rounded,
                  label: _testing
                      ? context.tr('测试中…', 'Testing…')
                      : context.tr('测试 XPath', 'Test XPath'),
                  secondary: true,
                ),
              ),
              if (canSave) ...[
                const SizedBox(width: 10),
                Expanded(
                  child: NouveauVineButton(
                    onPressed: _saveRule,
                    icon: Icons.check_rounded,
                    label: context.tr('保存规则', 'Save rule'),
                  ),
                ),
              ],
            ],
          ),
          if (_testResults.isNotEmpty) ...[
            const SizedBox(height: 14),
            Text(
              context.tr(
                '测试结果 (${_testResults.length})',
                'Results (${_testResults.length})',
              ),
              style: textTheme.labelSmall?.copyWith(
                color: scheme.onSurfaceVariant,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: 148,
              child: ListView.separated(
                physics: const BouncingScrollPhysics(),
                itemCount: math.min(_testResults.length, 8),
                separatorBuilder: (_, _) => const SizedBox(height: 8),
                itemBuilder: (context, index) {
                  final r = _testResults[index];
                  return Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: scheme.surfaceContainer,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: palette.goldStroke, width: 0.8),
                    ),
                    child: Row(
                      children: [
                        SizedBox(
                          width: 34,
                          height: 46,
                          child: NouveauNetworkImage(
                            url: r.coverUrl,
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            r.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.labelMedium,
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _HistoryRecordCard extends StatelessWidget {
  const _HistoryRecordCard({
    required this.progress,
    required this.title,
    required this.now,
    required this.onResume,
    required this.onDelete,
    this.onOpenDetail,
  });

  final WatchProgress progress;
  final String title;
  final DateTime now;
  final VoidCallback onResume;
  final VoidCallback onDelete;
  final VoidCallback? onOpenDetail;

  @override
  Widget build(BuildContext context) {
    final scheme = context.nouveau.scheme;
    final textTheme = Theme.of(context).textTheme;
    final isMainland = progress.isMainland;
    final epLabel = context.isChinese
        ? '第 ${progress.episodeNumber} 集'
        : 'EP ${progress.episodeNumber}';
    final progressLabel = progress.isFinished
        ? context.tr('$epLabel · 已看完', '$epLabel · Watched')
        : '$epLabel · ${progress.formattedProgress}';
    final modeLabel = isMainland
        ? context.tr('大陆追番', 'Mainland')
        : context.tr(
            '英配动漫 · ${progress.audio.name.toUpperCase()}',
            'English · ${progress.audio.name.toUpperCase()}',
          );
    final watchedAt = progress.formatWatchedAt(
      chinese: context.isChinese,
      now: now,
    );
    final watchedDuration = progress.watchedSeconds >= 60
        ? WatchProgress.formatDurationCompact(
            progress.watchedSeconds,
            chinese: context.isChinese,
          )
        : '';
    final timeSummary = [
      if (watchedAt.isNotEmpty) watchedAt,
      if (watchedDuration.isNotEmpty)
        context.tr('已看 $watchedDuration', '$watchedDuration watched'),
      if (progress.watchedEpisodes.length > 1)
        context.tr(
          '${progress.watchedEpisodes.length} 集记录',
          '${progress.watchedEpisodes.length} eps',
        ),
    ].join(' · ');

    Widget badge(
      String label, {
      required Color bg,
      required Color fg,
      IconData? icon,
    }) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 11, color: fg),
            const SizedBox(width: 3),
          ],
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: textTheme.labelSmall?.copyWith(
                color: fg,
                fontWeight: FontWeight.w600,
                fontSize: 11,
              ),
            ),
          ),
        ],
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        ResumeBackdropCard(
          title: title,
          backdropUrl: progress.backdropUrl,
          posterUrl: progress.posterUrl,
          statusLabel: progressLabel,
          progressRatio: progress.progressRatio,
          width: double.infinity,
          onTap: onResume,
          onDismiss: onDelete,
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            Flexible(
              child: badge(
                modeLabel,
                icon: isMainland
                    ? Icons.local_florist_outlined
                    : Icons.public_rounded,
                bg: isMainland
                    ? scheme.primaryContainer.withValues(alpha: .72)
                    : scheme.secondaryContainer.withValues(alpha: .78),
                fg: isMainland
                    ? scheme.onPrimaryContainer
                    : scheme.onSecondaryContainer,
              ),
            ),
            if (progress.sourceName.isNotEmpty) ...[
              const SizedBox(width: 6),
              Flexible(
                child: badge(
                  progress.sourceName,
                  bg: scheme.surfaceContainerHighest.withValues(alpha: .85),
                  fg: scheme.onSurfaceVariant,
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 4),
        Row(
          children: [
            Icon(
              Icons.access_time_rounded,
              size: 13,
              color: scheme.onSurfaceVariant,
            ),
            const SizedBox(width: 4),
            Expanded(
              child: Text(
                timeSummary.isNotEmpty
                    ? timeSummary
                    : context.tr('最近观看', 'Recently watched'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: textTheme.labelSmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
            if (onOpenDetail != null)
              Tooltip(
                message: context.tr('查看详情', 'Details'),
                child: InkWell(
                  borderRadius: BorderRadius.circular(999),
                  onTap: onOpenDetail,
                  child: Padding(
                    padding: const EdgeInsets.all(4),
                    child: Icon(
                      Icons.info_outline_rounded,
                      size: 16,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
            Tooltip(
              message: context.tr('删除记录', 'Remove'),
              child: InkWell(
                borderRadius: BorderRadius.circular(999),
                onTap: onDelete,
                child: Padding(
                  padding: const EdgeInsets.all(4),
                  child: Icon(
                    Icons.delete_outline_rounded,
                    size: 16,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _AniListShelfPane extends StatefulWidget {
  const _AniListShelfPane({
    required this.controller,
    this.onGoDiscover,
    required this.onOpenDetail,
  });

  final AppController controller;
  final VoidCallback? onGoDiscover;
  final ValueChanged<AnimeCardItem> onOpenDetail;

  @override
  State<_AniListShelfPane> createState() => _AniListShelfPaneState();
}

class _AniListShelfPaneState extends State<_AniListShelfPane> {
  bool _showLocal = false;

  AppController get app => widget.controller;

  Widget _buildConnectBanner(BuildContext context, double inset) {
    return Padding(
      padding: EdgeInsets.fromLTRB(inset, 6, inset, 10),
      child: ShelfConnectBanner(
        key: const ValueKey('shelf-connect-anilist'),
        service: 'AniList',
        leading: const AniListGlyphBadge(size: 32),
        title: context.tr('同步 AniList 追番列表', 'Sync your AniList'),
        message: context.tr(
          '登录后自动复用在看 / 想看 / 看过 / 搁置 / 抛弃列表',
          'Manage Watching, Planning, Completed, Paused & Dropped directly.',
        ),
        onTap: () => showAniListConnectSheet(context, app),
      ),
    );
  }

  Widget _buildLocalGrid(
    BuildContext context,
    List<AnimeCardItem> bookmarks, {
    bool showConnectBanner = false,
  }) {
    final lang = app.titleLanguage;
    return LayoutBuilder(
      builder: (context, constraints) {
        final layout = NouveauPosterLayout.of(context, constraints.maxWidth);
        return CustomScrollView(
          key: const PageStorageKey('shelf.saved'),
          physics: const BouncingScrollPhysics(),
          slivers: [
            if (showConnectBanner)
              SliverToBoxAdapter(
                child: _buildConnectBanner(context, layout.padding),
              ),
            SliverPadding(
              padding: EdgeInsets.fromLTRB(
                layout.padding,
                6,
                layout.padding,
                112,
              ),
              sliver: SliverGrid(
                gridDelegate: layout.grid,
                delegate: SliverChildBuilderDelegate((context, index) {
                  final item = bookmarks[index];
                  return NouveauPosterCard(
                    title: item.titleFor(lang),
                    posterUrl: item.posterUrl,
                    fallbackUrl: item.backdropUrl,
                    subCount: item.subCount,
                    dubCount: item.dubCount,
                    badgeFallback: item.latestEp,
                    onTap: () => widget.onOpenDetail(item),
                  );
                }, childCount: bookmarks.length),
              ),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final bookmarks = app.bookmarks;
    final viewer = app.anilistUser;
    final authenticated = app.isAniListAuthenticated && viewer != null;

    if (authenticated) {
      if (bookmarks.isEmpty) {
        return AniListLibrary(
          key: ValueKey('shelf.anilist.${viewer.id}'),
          controller: app,
          userId: viewer.id,
          initialStatus: AniListMediaStatus.current,
          bottom: 112,
        );
      }
      final x = bgmInset(context);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          BgmUnderlineTabs<bool>(
            padding: EdgeInsets.symmetric(horizontal: x > 10 ? x - 10 : 6),
            options: {
              false: context.tr('AniList 追番', 'AniList'),
              true: '${context.tr('本机书签', 'Local')} ${bookmarks.length}',
            },
            selected: _showLocal,
            onSelect: (v) => setState(() => _showLocal = v),
          ),
          Expanded(
            child: _showLocal
                ? _buildLocalGrid(context, bookmarks)
                : AniListLibrary(
                    key: ValueKey('shelf.anilist.${viewer.id}'),
                    controller: app,
                    userId: viewer.id,
                    initialStatus: AniListMediaStatus.current,
                    bottom: 112,
                  ),
          ),
        ],
      );
    }

    if (bookmarks.isEmpty) {
      return LayoutBuilder(
        builder: (context, constraints) {
          final inset = NouveauPosterLayout.inset(constraints.maxWidth);
          return ListView(
            key: const PageStorageKey('shelf.saved.empty'),
            padding: const EdgeInsets.only(bottom: 112),
            children: [
              _buildConnectBanner(context, inset),
              NouveauCrestEmptyState(
                title: context.tr('暂无追番收藏', 'No anime tracked yet'),
                subtitle: context.tr(
                  '连接 AniList 即可直接同步追番列表，或在番剧页加入本机书签',
                  'Connect AniList to sync your list, or bookmark a show locally.',
                ),
                bottomPadding: 24,
                actionIcon: Icons.explore_rounded,
                actionLabel: widget.onGoDiscover != null
                    ? context.tr('去探索', 'Explore')
                    : null,
                onAction: widget.onGoDiscover,
              ),
            ],
          );
        },
      );
    }
    return _buildLocalGrid(context, bookmarks, showConnectBanner: true);
  }
}
