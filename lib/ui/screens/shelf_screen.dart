import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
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
import 'package:shiori/ui/widgets/shiori_toast.dart';

class ShelfScreen extends StatefulWidget {
  const ShelfScreen({
    super.key,
    required this.controller,
    this.onGoDiscover,
    this.paneNotifier,
    this.settingsOnly = false,
    this.historyNow = DateTime.now,
  });

  final AppController controller;
  final VoidCallback? onGoDiscover;
  final ValueNotifier<int>? paneNotifier;
  final bool settingsOnly;
  final DateTime Function() historyNow;

  @override
  State<ShelfScreen> createState() => _ShelfScreenState();
}

enum _HistoryModeFilter { all, mainland, english }

class _ShelfScreenState extends State<ShelfScreen> {
  late int _pane;
  late final NouveauPagerController _pager;
  final _visited = <int>{};
  _HistoryModeFilter _historyFilter = _HistoryModeFilter.all;
  late final Future<PackageInfo> _package = PackageInfo.fromPlatform();

  @override
  void initState() {
    super.initState();
    _visit(widget.paneNotifier?.value ?? 0);
    _pager = NouveauPagerController(initialPage: _pane);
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
    _pager.dispose();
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
    showNouveauModalSheet<void>(
      context: context,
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
                    trailing: PrismSegmentedPill<int>(
                      compact: compact,
                      adaptToWidth: true,
                      selected: _pane,
                      progress: _pager,
                      onChanged: _setPane,
                      options: [
                        PillOption(
                          value: 0,
                          icon: Icons.bookmark_rounded,
                          label: context.tr('我的追番', 'Saved'),
                          shortLabel: context.isChinese ? '追番' : null,
                        ),
                        PillOption(
                          value: 1,
                          icon: Icons.history_rounded,
                          label: context.tr('观看历史', 'History'),
                          shortLabel: context.isChinese ? '历史' : null,
                        ),
                        PillOption(
                          value: 2,
                          icon: Icons.download_done_rounded,
                          label: context.tr('离线缓存', 'Offline'),
                          shortLabel: context.isChinese ? '离线' : null,
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
            Expanded(
              child: NouveauSwipePager(
                controller: _pager,
                count: 3,
                index: _pane,
                onIndexChanged: _setPane,
                itemBuilder: (context, index) => switch (index) {
                  0 => _buildBookmarksPane(context),
                  1 => _buildHistoryPane(context),
                  _ => DownloadLibrary(controller: widget.controller),
                },
              ),
            ),
          ],
        );
      },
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
      key: ValueKey((app, app.aniListSession.epoch)),
      controller: app,
      bookmarks: app.bookmarks,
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
    isRelevant: () => widget.controller.clipboardLinkDetect == enabled,
    success: enabled
        ? context.tr('已开启剪贴板链接直达', 'Clipboard quick jump enabled')
        : context.tr('已关闭剪贴板链接直达', 'Clipboard quick jump disabled'),
    failure: context.tr(
      '剪贴板设置仅本次有效',
      'Clipboard settings apply to this session only.',
    ),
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
    final ok = await showNouveauConfirmation(
      context: context,
      title: context.tr('清空观看历史', 'Clear watch history'),
      message: context.tr(
        '确认清空$label？不会影响追番收藏与离线缓存。',
        'Clear $label? Bookmarks and offline downloads will stay on this device.',
      ),
      confirmLabel: context.tr('确认清空', 'Clear'),
      destructive: true,
    );
    if (ok && mounted) {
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
        bottomPadding: NouveauAdaptiveShell.bottomInsetOf(context),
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

    final now = widget.historyNow();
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
        final historyGrid = NouveauHistoryCard.gridDelegate(
          context,
          width: width,
          horizontalInset: hPad,
        );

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
                          NouveauButton(
                            variant: NouveauButtonVariant.text,
                            key: const ValueKey('history-clear-button'),
                            onPressed: () => _confirmClearHistory(mode),
                            icon: const Icon(
                              Icons.delete_sweep_outlined,
                              size: 17,
                            ),
                            label: Text(context.tr('清空', 'Clear')),
                            size: NouveauControlSize.compact,
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            if (history.isEmpty)
              NouveauCrestEmptyState.sliver(
                title: mode == ViewingMode.mainland
                    ? context.tr('暂无大陆追番记录', 'No Mainland history yet')
                    : context.tr('暂无英配动漫记录', 'No English catalog history yet'),
                subtitle: context.tr(
                  '切换上方筛选可查看另一模式的观看记录',
                  'Switch the filter above to inspect records from the other mode.',
                ),
                bottomPadding: NouveauAdaptiveShell.bottomInsetOf(context),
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
                            style: textTheme.groupHeading,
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
                      gridDelegate: historyGrid,
                    ),
                  ),
                ],
              SliverToBoxAdapter(
                child: SizedBox(
                  height: NouveauAdaptiveShell.scrollPaddingOf(context),
                ),
              ),
            ],
          ],
        );
      },
    );
  }

  Future<void> _openNsfwModeSheet(BuildContext context) async {
    final controller = widget.controller;
    final picked = await showNouveauModalSheet<NsfwMode>(
      context: context,
      builder: (ctx) => NouveauGlassBottomSheet(
        title: ctx.tr('R18 内容限制', 'R18 content filter'),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              ctx.tr(
                '默认开启隐藏限制；放宽分级前需确认年满 18 周岁',
                'Hidden by default. Relaxing this filter requires 18+ confirmation.',
              ),
              style: Theme.of(ctx).textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            for (final mode in NsfwMode.values) ...[
              NouveauChoiceCard(
                selected: controller.nsfwMode == mode,
                leading: Icon(switch (mode) {
                  NsfwMode.hide => Icons.shield_outlined,
                  NsfwMode.blur => Icons.blur_on_rounded,
                  NsfwMode.show => Icons.visibility_outlined,
                }),
                title: switch (mode) {
                  NsfwMode.hide => ctx.tr('隐藏（默认）', 'Hide (Default)'),
                  NsfwMode.blur => ctx.tr('模糊封面', 'Blur covers'),
                  NsfwMode.show => ctx.tr('直接显示', 'Show directly'),
                },
                subtitle: switch (mode) {
                  NsfwMode.hide => ctx.tr(
                    '屏蔽所有 R18 条目，并隐藏搜索与探索中的分级筛选',
                    'Exclude all R18 entries and hide rating filters in search',
                  ),
                  NsfwMode.blur => ctx.tr(
                    '允许搜索与查看 R18 条目，封面默认覆盖毛玻璃与 R18 遮罩',
                    'Allow R18 search and details with frosted cover blur',
                  ),
                  NsfwMode.show => ctx.tr(
                    '直接显示 R18 条目与原图封面（保留 R18 标签提示）',
                    'Display R18 entries and artwork directly with an R18 tag',
                  ),
                },
                onTap: () => Navigator.of(ctx).pop(mode),
              ),
              const SizedBox(height: 8),
            ],
          ],
        ),
      ),
    );
    if (picked == null || picked == controller.nsfwMode || !context.mounted) {
      return;
    }
    if (controller.nsfwMode.restricted && picked.allowAdult) {
      final confirmed = await showNouveauConfirmation(
        context: context,
        title: context.tr('年满 18 周岁确认', 'Age confirmation (18+)'),
        message: context.tr(
          '放宽 R18 内容限制后，搜索与探索页面将展示可能包含成人向内容的条目。请确认你已年满 18 周岁。',
          'Relaxing the R18 filter allows adult entries in search and explore. Please confirm that you are 18 or older.',
        ),
        confirmLabel: context.tr('我已年满 18 周岁', 'I am 18 or older'),
        cancelLabel: context.tr('保持隐藏', 'Keep hidden'),
      );
      if (confirmed != true || !context.mounted) return;
    }
    await controller.setNsfwMode(picked);
  }

  Widget _buildAtelierPane(BuildContext context) {
    final controller = widget.controller;
    final scheme = Theme.of(context).colorScheme;

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760),
        child: ListView(
          physics: const BouncingScrollPhysics(),
          padding: EdgeInsets.fromLTRB(
            16,
            8,
            16,
            NouveauAdaptiveShell.scrollPaddingOf(context),
          ),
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
                  trailing: NouveauSwitch(
                    adaptive: false,
                    value: controller.clipboardLinkDetect,
                    onChanged: _setClipboard,
                  ),
                ),
                PrismListRow(
                  key: const ValueKey('settings-r18-row'),
                  leading: const PrismGlyphBadge(icon: Icons.shield_outlined),
                  title: context.tr('R18 内容限制', 'R18 content filter'),
                  subtitle: switch (controller.nsfwMode) {
                    NsfwMode.hide => context.tr(
                      '隐藏（默认）· 屏蔽 R18 条目与搜索分级筛选',
                      'Hide (default) · Excludes R18 titles and rating filters',
                    ),
                    NsfwMode.blur => context.tr(
                      '模糊封面 · 允许搜索 R18，封面默认毛玻璃模糊',
                      'Blur covers · R18 allowed with frosted cover veil',
                    ),
                    NsfwMode.show => context.tr(
                      '直接显示 · 显示 R18 条目与原图封面',
                      'Show · Displays R18 titles and covers directly',
                    ),
                  },
                  onTap: () => _openNsfwModeSheet(context),
                  trailing: const Icon(Icons.chevron_right_rounded, size: 18),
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
                          child: Builder(
                            builder: (context) {
                              final preset = NouveauPalette.of(
                                kind,
                                scheme.brightness,
                              );
                              return NouveauBotanicalOrb(
                                label: context.tr(
                                  kind.displayLabelZh,
                                  kind.displayLabelEn,
                                ),
                                color: preset.swatchColor,
                                secondaryColor: preset.companionAccent,
                                selected:
                                    !controller.hasCustomBrandColors &&
                                    controller.palette == kind,
                                onTap: () => controller.setPalette(kind),
                              );
                            },
                          ),
                        ),
                    ],
                  ),
                ),
                PrismListRow(
                  leading: const PrismGlyphBadge(
                    icon: Icons.colorize_rounded,
                    secondary: true,
                  ),
                  title: context.tr('自定义双色主题', 'Custom dual-token colors'),
                  subtitle: context.tr(
                    '自由设定主色（核心操作）与辅助色（筛选探索）',
                    'Customize primary (core actions) & secondary (cues)',
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Builder(
                        builder: (context) {
                          final (pSeed, sSeed) = controller.activeBrandSeeds(
                            scheme.brightness,
                          );
                          return Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              NouveauDualTokenSwatch(
                                primary: pSeed,
                                secondary: sSeed,
                              ),
                              if (controller.hasCustomBrandColors) ...[
                                const SizedBox(width: 8),
                                NouveauFactPill(
                                  label: context.tr('自定义', 'Custom'),
                                  tone: NouveauFactTone.secondary,
                                ),
                              ],
                              const SizedBox(width: 4),
                              const Icon(Icons.chevron_right_rounded, size: 18),
                            ],
                          );
                        },
                      ),
                    ],
                  ),
                  onTap: () => _openDualTokenCustomizer(context, controller),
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

Future<void> _openDualTokenCustomizer(
  BuildContext context,
  AppController controller,
) {
  return showNouveauGlassBottomSheet<void>(
    context: context,
    title: context.tr('自定义双色品牌主题', 'Custom dual-token theme'),
    titleIcon: Icons.palette_rounded,
    child: ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final brightness = Theme.of(context).brightness;
        final (primary, secondary) = controller.activeBrandSeeds(brightness);
        return Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.viewInsetsOf(context).bottom,
          ),
          child: SingleChildScrollView(
            child: NouveauDualTokenEditor(
              primary: primary,
              secondary: secondary,
              isCustom: controller.hasCustomBrandColors,
              onChanged: (p, s) => controller.setCustomBrandColors(p, s),
              onReset: controller.clearCustomBrandColors,
            ),
          ),
        );
      },
    ),
  );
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
            child: NouveauTextField(
              controller: _jsonController,
              maxLines: null,
              expands: true,
              textAlignVertical: TextAlignVertical.top,
              monospace: true,
              variant: NouveauFieldStyle.embedded,
            ),
          ),
          if (_parseError) ...[
            const SizedBox(height: 6),
            NouveauFormMessage.error(
              context.tr(
                '规则 JSON 格式无效或测试请求失败',
                'Check the rule JSON and your connection, then try again.',
              ),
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
                  child: NouveauTextField(
                    controller: _testQueryController,
                    onSubmitted: (_) => _runTest(),
                    style: textTheme.labelMedium,
                    variant: NouveauFieldStyle.embedded,
                    hint: context.tr('测试关键词', 'Search term'),
                    hintStyle: textTheme.labelMedium?.copyWith(
                      color: scheme.onSurfaceVariant,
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
              style: textTheme.metadataLabel?.copyWith(
                color: scheme.onSurfaceVariant,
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
                  return NouveauPosterResult(
                    title: r.title,
                    posterUrl: r.coverUrl,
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

    return NouveauHistoryCard(
      title: title,
      backdropUrl: progress.backdropUrl,
      posterUrl: progress.posterUrl,
      statusLabel: progressLabel,
      progressRatio: progress.progressRatio,
      modeLabel: modeLabel,
      modeIcon: isMainland
          ? Icons.local_florist_outlined
          : Icons.public_rounded,
      secondary: !isMainland,
      sourceLabel: progress.sourceName,
      summary: timeSummary.isNotEmpty
          ? timeSummary
          : context.tr('最近观看', 'Recently watched'),
      onResume: onResume,
      onDelete: onDelete,
      onOpenDetail: onOpenDetail,
      detailTooltip: context.tr('查看详情', 'Details'),
      deleteTooltip: context.tr('移除记录', 'Remove from history'),
    );
  }
}

class _AniListShelfPane extends StatefulWidget {
  const _AniListShelfPane({
    super.key,
    required this.controller,
    required this.bookmarks,
    this.onGoDiscover,
    required this.onOpenDetail,
  });

  final AppController controller;
  final VoidCallback? onGoDiscover;
  final ValueChanged<AnimeCardItem> onOpenDetail;
  final List<AnimeCardItem> bookmarks;

  @override
  State<_AniListShelfPane> createState() => _AniListShelfPaneState();
}

class _AniListShelfPaneState extends State<_AniListShelfPane> {
  bool _showLocal = false;
  late final NouveauPagerController _subPager = NouveauPagerController();

  AppController get app => widget.controller;

  @override
  void dispose() {
    _subPager.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(_AniListShelfPane oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.bookmarks.isEmpty) _showLocal = false;
  }

  Widget _buildConnectBanner(BuildContext context, double inset) {
    return Padding(
      padding: EdgeInsets.fromLTRB(inset, 6, inset, 10),
      child: NouveauNoticeBanner(
        key: const ValueKey('shelf-connect-anilist'),
        compactMessage: context.tr('连接 AniList', 'Connect AniList'),
        actionLabel: context.tr('连接', 'Connect'),
        trailingIcon: Icons.chevron_right_rounded,
        actionTooltip: context.tr('跨设备同步追番', 'Sync your list across devices'),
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
                NouveauAdaptiveShell.scrollPaddingOf(context),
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
    final bookmarks = widget.bookmarks;
    final viewer = app.anilistUser;
    final authenticated = app.isAniListAuthenticated && viewer != null;

    if (authenticated) {
      final x = bgmInset(context);
      final hasLocal = bookmarks.isNotEmpty;
      final library = AniListLibrary(
        key: ValueKey('shelf.anilist.${viewer.id}'),
        controller: app,
        userId: viewer.id,
        initialStatus: AniListMediaStatus.current,
        bottom: NouveauAdaptiveShell.scrollPaddingOf(context),
      );
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (hasLocal)
            NouveauTabs<bool>.underlined(
              padding: EdgeInsets.symmetric(horizontal: x > 10 ? x - 10 : 6),
              progress: _subPager,
              options: {
                false: context.tr('AniList 追番', 'AniList'),
                true: '${context.tr('本机书签', 'Local')} ${bookmarks.length}',
              },
              selected: _showLocal,
              onSelect: (v) => setState(() => _showLocal = v),
            ),
          Expanded(
            // Keep the same collection, filters and scroll position even when
            // the first or last local bookmark changes the tab bar.
            child: NouveauSwipePager(
              controller: _subPager,
              count: hasLocal ? 2 : 1,
              index: hasLocal && _showLocal ? 1 : 0,
              onIndexChanged: (i) => setState(() => _showLocal = i == 1),
              itemBuilder: (context, index) =>
                  index == 0 ? library : _buildLocalGrid(context, bookmarks),
            ),
          ),
        ],
      );
    }

    if (bookmarks.isEmpty) {
      return LayoutBuilder(
        builder: (context, constraints) {
          final inset = NouveauPosterLayout.inset(constraints.maxWidth);
          return CustomScrollView(
            key: const PageStorageKey('shelf.saved.empty'),
            slivers: [
              SliverToBoxAdapter(child: _buildConnectBanner(context, inset)),
              NouveauCrestEmptyState.sliver(
                title: context.tr('暂无追番收藏', 'No anime tracked yet'),
                subtitle: context.tr(
                  '在番剧详情页添加书签，就能在这里找到。',
                  'Bookmark a show on its details page to see it here.',
                ),
                bottomPadding: NouveauAdaptiveShell.bottomInsetOf(context),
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
