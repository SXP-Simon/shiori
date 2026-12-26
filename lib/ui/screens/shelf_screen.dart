import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/core/rules/kazumi_rule.dart';
import 'package:shiori/core/share/shiori_share.dart';
import 'package:shiori/data/downloads/download_models.dart';
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/screens/anime_detail_screen.dart';
import 'package:shiori/ui/screens/theater_screen.dart';
import 'package:shiori/ui/widgets/anilist_sheets.dart';
import 'package:shiori/ui/widgets/app_update_card.dart';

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

class _ShelfScreenState extends State<ShelfScreen> {
  int _pane = 0;
  late final Future<PackageInfo> _package = PackageInfo.fromPlatform();

  @override
  void initState() {
    super.initState();
    _pane = widget.paneNotifier?.value.clamp(0, 2) ?? 0;
    widget.paneNotifier?.addListener(_onExternalPaneChanged);
  }

  @override
  void didUpdateWidget(covariant ShelfScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.paneNotifier != widget.paneNotifier) {
      oldWidget.paneNotifier?.removeListener(_onExternalPaneChanged);
      widget.paneNotifier?.addListener(_onExternalPaneChanged);
    }
  }

  @override
  void dispose() {
    widget.paneNotifier?.removeListener(_onExternalPaneChanged);
    super.dispose();
  }

  void _onExternalPaneChanged() {
    final target = widget.paneNotifier?.value;
    if (target != null && target != _pane && mounted) {
      setState(() => _pane = target.clamp(0, 2));
    }
  }

  void _setPane(int value) {
    setState(() => _pane = value);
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
                  padding: EdgeInsets.fromLTRB(inset, topInset + 18, inset, 12),
                  child: PrismSectionHeader(
                    title: '书签匣',
                    large: true,
                    trailing: PrismSegmentedPill<int>(
                      compact: compact,
                      selected: _pane.clamp(0, 2),
                      onChanged: _setPane,
                      options: const [
                        PillOption(
                          value: 0,
                          icon: Icons.bookmark_rounded,
                          label: '我的追番',
                        ),
                        PillOption(
                          value: 1,
                          icon: Icons.history_rounded,
                          label: '观看历史',
                        ),
                        PillOption(
                          value: 2,
                          icon: Icons.download_done_rounded,
                          label: '离线缓存',
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
            Expanded(
              child: IndexedStack(
                index: _pane.clamp(0, 2),
                children: [
                  _buildBookmarksPane(context),
                  _buildHistoryPane(context),
                  _buildDownloadsPane(context),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildBookmarksPane(BuildContext context) {
    final bookmarks = widget.controller.bookmarks;
    final lang = widget.controller.titleLanguage;

    if (bookmarks.isEmpty) {
      return NouveauCrestEmptyState(
        title: '暂无追番收藏',
        subtitle: '在番剧详情页点击书签按钮即可加入',
        bottomPadding: 112,
        actionIcon: Icons.explore_rounded,
        actionLabel: widget.onGoDiscover != null ? '去探索' : null,
        onAction: widget.onGoDiscover,
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final layout = NouveauPosterLayout.of(context, constraints.maxWidth);
        return GridView.builder(
          physics: const BouncingScrollPhysics(),
          padding: EdgeInsets.fromLTRB(layout.padding, 6, layout.padding, 112),
          itemCount: bookmarks.length,
          gridDelegate: layout.grid,
          itemBuilder: (context, index) {
            final item = bookmarks[index];
            return NouveauPosterCard(
              title: item.titleFor(lang),
              posterUrl: item.posterUrl,
              fallbackUrl: item.backdropUrl,
              subCount: item.subCount,
              dubCount: item.dubCount,
              badgeFallback: item.latestEp,
              onTap: () => _openDetail(item),
            );
          },
        );
      },
    );
  }

  Widget _buildHistoryPane(BuildContext context) {
    final history = widget.controller.resumeList;
    final lang = widget.controller.titleLanguage;

    if (history.isEmpty) {
      return const NouveauCrestEmptyState(
        title: '暂无观看记录',
        subtitle: '播放过的番剧会自动记录进度，随时续播',
        bottomPadding: 112,
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final hPad = NouveauPosterLayout.inset(width);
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
        final tileHeight =
            tileWidth * 9 / 16 +
            MediaQuery.textScalerOf(context).scale(15) * 1.28 +
            12;

        return GridView.builder(
          physics: const BouncingScrollPhysics(),
          padding: EdgeInsets.fromLTRB(hPad, 6, hPad, 112),
          itemCount: history.length,
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: cols,
            crossAxisSpacing: spacing,
            mainAxisSpacing: 16,
            mainAxisExtent: tileHeight,
          ),
          itemBuilder: (context, index) {
            final progress = history[index];
            return ResumeBackdropCard(
              title: progress.titleFor(lang),
              backdropUrl: progress.backdropUrl,
              posterUrl: progress.posterUrl,
              statusLabel:
                  'EP ${progress.episodeNumber} · ${progress.formattedPosition}',
              progressRatio: progress.progressRatio,
              width: double.infinity,
              onTap: () => _openTheater(progress),
              onDismiss: () => widget.controller.removeProgress(progress.slug),
            );
          },
        );
      },
    );
  }

  Widget _buildDownloadsPane(BuildContext context) {
    final tasks = widget.controller.downloads.allTasks;
    final lang = widget.controller.titleLanguage;
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    if (tasks.isEmpty) {
      return const NouveauCrestEmptyState(
        title: '暂无离线缓存',
        subtitle: '在番剧详情页或播放控制台点击「离线缓存」即可下载剧集',
        bottomPadding: 112,
      );
    }

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 860),
        child: ListView(
          physics: const BouncingScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 112),
          children: [
            PrismGroupedCard(
              header: PrismSectionHeader(
                title: '已缓存与下载队列',
                icon: Icons.download_for_offline_rounded,
                badge:
                    '${widget.controller.downloads.completedTasks.length} 集 · ${widget.controller.downloads.formattedTotalSize}',
              ),
              children: [
                for (final task in tasks)
                  _DownloadTaskRow(
                    task: task,
                    title: task.titleFor(lang),
                    onPlay: task.isCompleted
                        ? () {
                            Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                builder: (_) => TheaterScreen(
                                  controller: widget.controller,
                                  watchUrl: task.watchUrl,
                                  infoUrl: task.infoUrl,
                                  initialAudio: task.audio,
                                  initialProgress: WatchProgress(
                                    slug: task.animeSlug,
                                    infoUrl: task.infoUrl,
                                    enTitle: task.enTitle,
                                    jpTitle: task.jpTitle,
                                    posterUrl: task.posterUrl,
                                    backdropUrl: task.backdropUrl,
                                    episodeNumber: task.episodeNumber,
                                    episodeWatchUrl: task.watchUrl,
                                    positionSeconds: 0,
                                    durationSeconds: 0,
                                    audio: task.audio,
                                    updatedAtMs: task.updatedAtMs,
                                  ),
                                ),
                              ),
                            );
                          }
                        : null,
                    onCancel: task.isActive
                        ? () => widget.controller.downloads.cancelTask(task.id)
                        : null,
                    onRetry: (task.status == DownloadStatus.failed ||
                            task.status == DownloadStatus.canceled)
                        ? () => widget.controller.downloads.retryTask(task.id)
                        : null,
                    onDelete: () =>
                        widget.controller.downloads.deleteTask(task.id),
                  ),
              ],
            ),
            if (widget.controller.downloads.completedTasks.isNotEmpty) ...[
              const SizedBox(height: 12),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: widget.controller.downloads.clearAllDownloads,
                  icon: Icon(
                    Icons.delete_sweep_rounded,
                    size: 18,
                    color: scheme.error,
                  ),
                  label: Text(
                    '清空全部离线缓存',
                    style: textTheme.labelMedium?.copyWith(color: scheme.error),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildAtelierPane(BuildContext context) {
    final controller = widget.controller;
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760),
        child: ListView(
          physics: const BouncingScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 112),
          children: [
            PrismSectionHeader(
              title: '偏好设置',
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
                        ? '预发布 · v$version'
                        : 'v$version',
                  );
                },
              ),
            ),
            const SizedBox(height: 24),
            PrismGroupedCard(
              header: const PrismSectionHeader(
                title: '外观与主题',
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
                            label: kind.displayLabelZh,
                            color: NouveauPalette.of(
                              kind,
                              scheme.brightness,
                            ).scheme.primary,
                            selected: controller.palette == kind,
                            onTap: () => controller.setPalette(kind),
                          ),
                        ),
                    ],
                  ),
                ),
                PrismListRow(
                  leading: const PrismGlyphBadge(icon: Icons.contrast_rounded),
                  title: '明暗模式',
                  trailing: PrismSegmentedPill<ThemeMode>(
                    compact: true,
                    selected: controller.themeMode,
                    onChanged: controller.setThemeMode,
                    options: const [
                      PillOption(value: ThemeMode.light, label: '浅色'),
                      PillOption(value: ThemeMode.system, label: '系统'),
                      PillOption(value: ThemeMode.dark, label: '深色'),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 20),
            PrismGroupedCard(
              header: const PrismSectionHeader(
                title: '播放与语言',
                icon: Icons.play_circle_outline_rounded,
              ),
              children: [
                PrismListRow(
                  leading: const PrismGlyphBadge(
                    icon: Icons.headphones_rounded,
                  ),
                  title: '默认音轨',
                  subtitle: '优先加载原声字幕或英语配音',
                  trailing: PrismSegmentedPill<AudioTrack>(
                    compact: true,
                    selected: controller.preferredAudio,
                    onChanged: controller.setPreferredAudio,
                    options: const [
                      PillOption(value: AudioTrack.sub, label: 'SUB'),
                      PillOption(value: AudioTrack.dub, label: 'DUB'),
                    ],
                  ),
                ),
                PrismListRow(
                  leading: const PrismGlyphBadge(icon: Icons.translate_rounded),
                  title: '标题语言',
                  subtitle: '英文译名 / 日语罗马音',
                  trailing: PrismSegmentedPill<TitleLanguage>(
                    compact: true,
                    selected: controller.titleLanguage,
                    onChanged: controller.setTitleLanguage,
                    options: const [
                      PillOption(value: TitleLanguage.en, label: 'EN'),
                      PillOption(value: TitleLanguage.jp, label: '日本語'),
                    ],
                  ),
                ),
                PrismListRow(
                  leading: const PrismGlyphBadge(
                    icon: Icons.download_for_offline_rounded,
                  ),
                  title: '离线缓存空间',
                  subtitle:
                      '已缓存 ${controller.downloads.completedTasks.length} 集 · ${controller.downloads.formattedTotalSize}',
                  trailing: controller.downloads.allTasks.isEmpty
                      ? null
                      : TextButton(
                          onPressed: controller.downloads.clearAllDownloads,
                          child: Text(
                            '清空',
                            style: TextStyle(color: scheme.error),
                          ),
                        ),
                ),
              ],
            ),
            const SizedBox(height: 20),
            PrismGroupedCard(
              header: PrismSectionHeader(
                title: 'AniList 生态与同步',
                icon: Icons.sync_rounded,
                iconColor: NouveauColors.gold,
                badge: controller.isAniListAuthenticated
                    ? '已授权'
                    : controller.hasAniListProfile
                        ? '公开主页'
                        : null,
              ),
              children: [
                if (controller.anilistUser != null) ...[
                  PrismListRow(
                    onTap: () => showAniListHubSheet(context, controller),
                    leading: controller.anilistUser!.avatarUrl.isNotEmpty
                        ? ClipOval(
                            child: SizedBox(
                              width: 36,
                              height: 36,
                              child: NouveauNetworkImage(
                                url: controller.anilistUser!.avatarUrl,
                                borderRadius: BorderRadius.circular(18),
                              ),
                            ),
                          )
                        : const PrismGlyphBadge(
                            icon: Icons.person_rounded,
                            color: NouveauColors.gold,
                          ),
                    title: controller.anilistUser!.name,
                    subtitle:
                        '已看 ${controller.anilistUser!.animeCount} 部 · ${controller.anilistUser!.episodesWatched} 集 · 均分 ${controller.anilistUser!.meanScore.toStringAsFixed(0)}',
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (controller.anilistUser!.siteUrl.isNotEmpty)
                          IconButton(
                            tooltip: '打开 AniList 主页',
                            onPressed: () => ShioriShare.openExternalUrl(
                              controller.anilistUser!.siteUrl,
                            ),
                            icon: const Icon(
                              Icons.open_in_new_rounded,
                              size: 18,
                            ),
                          ),
                        const Icon(Icons.chevron_right_rounded, size: 18),
                      ],
                    ),
                  ),
                  if (controller.isAniListAuthenticated) ...[
                    PrismListRow(
                      leading: const PrismGlyphBadge(
                        icon: Icons.auto_mode_rounded,
                      ),
                      title: '播放自动同步进度',
                      subtitle: '观看超过 80% 时自动更新 AniList 集数',
                      trailing: Switch.adaptive(
                        value: controller.anilistAutoSync,
                        onChanged: controller.setAniListAutoSync,
                      ),
                    ),
                    PrismListRow(
                      leading: const PrismGlyphBadge(
                        icon: Icons.public_rounded,
                      ),
                      title: '同步时公开到动态流',
                      subtitle: '关闭后仅更新列表，不公开展示观看动态',
                      trailing: Switch.adaptive(
                        value: controller.anilistPublicUpdates,
                        onChanged: controller.setAniListPublicUpdates,
                      ),
                    ),
                  ],
                  PrismListRow(
                    leading: const PrismGlyphBadge(
                      icon: Icons.logout_rounded,
                    ),
                    title: '切换或断开 AniList',
                    subtitle: controller.isAniListAuthenticated
                        ? '清除本地 Access Token'
                        : '绑定授权 Token 以启用进度与动态同步',
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        TextButton(
                          onPressed: () =>
                              showAniListConnectSheet(context, controller),
                          child: const Text('重新连接'),
                        ),
                        TextButton(
                          onPressed: controller.disconnectAniList,
                          child: Text(
                            '断开',
                            style: TextStyle(color: scheme.error),
                          ),
                        ),
                      ],
                    ),
                  ),
                ] else
                  PrismListRow(
                    onTap: () => showAniListConnectSheet(context, controller),
                    leading: const PrismGlyphBadge(
                      icon: Icons.link_rounded,
                      color: NouveauColors.gold,
                    ),
                    title: '连接 AniList 账号',
                    subtitle: '同步追番列表、公布观看记录与动态',
                    trailing: const Icon(Icons.chevron_right_rounded, size: 18),
                  ),
              ],
            ),
            const SizedBox(height: 20),
            PrismGroupedCard(
              header: PrismSectionHeader(
                title: '规则源管理',
                icon: Icons.extension_rounded,
                iconColor: NouveauColors.gold,
                badge: '${controller.rules.length}',
                trailing: PrismPress(
                  onTap: () => _openRuleSheet(),
                  scaleDown: 0.94,
                  borderRadius: BorderRadius.circular(999),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: scheme.primary,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                        color: NouveauColors.gold.withValues(alpha: 0.6),
                        width: 0.9,
                      ),
                    ),
                    child: Text(
                      '+ 导入规则',
                      style: textTheme.labelSmall?.copyWith(
                        color: scheme.onPrimary,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ),
              children: [
                for (var i = 0; i < controller.rules.length; i++)
                  _RuleListRow(
                    rule: controller.rules[i],
                    active: i == controller.activeRuleIndex,
                    onTap: () {
                      controller.selectRule(i);
                      _openRuleSheet(existing: controller.rules[i]);
                    },
                    onDelete: controller.rules[i].builtIn
                        ? null
                        : () => controller.removeCustomRule(
                            controller.rules[i].name,
                          ),
                  ),
              ],
            ),
            const SizedBox(height: 20),
            AppUpdateCard(controller: controller.updates),
          ],
        ),
      ),
    );
  }
}

class _RuleListRow extends StatelessWidget {
  const _RuleListRow({
    required this.rule,
    required this.active,
    required this.onTap,
    this.onDelete,
  });

  final KazumiRule rule;
  final bool active;
  final VoidCallback onTap;
  final VoidCallback? onDelete;

  String get _cleanDomain {
    final uri = Uri.tryParse(rule.baseURL);
    if (uri != null && uri.host.isNotEmpty) {
      return uri.host;
    }
    return rule.baseURL;
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.nouveau;
    final scheme = palette.scheme;
    final textTheme = Theme.of(context).textTheme;

    return PrismListRow(
      onTap: onTap,
      leading: Stack(
        clipBehavior: Clip.none,
        children: [
          PrismGlyphBadge(
            icon: rule.builtIn
                ? Icons.auto_awesome_rounded
                : Icons.extension_rounded,
            color: active ? NouveauColors.gold : scheme.primary,
          ),
          if (active)
            Positioned(
              right: -2,
              top: -2,
              child: Container(
                width: 9,
                height: 9,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: NouveauColors.gold,
                  border: Border.all(
                    color: scheme.surfaceContainerLow,
                    width: 1.5,
                  ),
                ),
              ),
            ),
        ],
      ),
      title: rule.name,
      subtitle: '$_cleanDomain · v${rule.version}',
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: active
                  ? NouveauColors.gold.withValues(alpha: 0.16)
                  : scheme.surfaceContainer,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: active
                    ? NouveauColors.gold.withValues(alpha: 0.58)
                    : palette.goldStroke,
                width: 0.8,
              ),
            ),
            child: Text(
              'XPath + HLS',
              maxLines: 1,
              style: textTheme.labelSmall?.copyWith(
                color: active ? palette.brassInk : scheme.onSurfaceVariant,
                fontSize: 10.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          if (onDelete != null) ...[
            const SizedBox(width: 4),
            Tooltip(
              message: '删除规则',
              child: PrismPress(
                onTap: onDelete,
                scaleDown: 0.9,
                borderRadius: BorderRadius.circular(999),
                child: Padding(
                  padding: const EdgeInsets.all(6),
                  child: Icon(
                    Icons.delete_outline_rounded,
                    size: 18,
                    color: scheme.error,
                  ),
                ),
              ),
            ),
          ] else ...[
            const SizedBox(width: 4),
            Icon(
              Icons.chevron_right_rounded,
              size: 18,
              color: scheme.onSurfaceVariant.withValues(alpha: 0.6),
            ),
          ],
        ],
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
    await widget.controller.addCustomRule(rule);
    if (!mounted) return;
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.nouveau;
    final scheme = palette.scheme;
    final textTheme = Theme.of(context).textTheme;
    final canSave = widget.existing == null || !widget.existing!.builtIn;
    final sheetTitle = widget.existing != null
        ? '规则名称 · ${widget.existing!.name}'
        : '导入 KazumiRules 规则';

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
              '规则 JSON 格式无效或测试请求失败',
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
                      hintText: '测试关键词',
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
                  label: _testing ? '测试中…' : '测试 XPath',
                  secondary: true,
                ),
              ),
              if (canSave) ...[
                const SizedBox(width: 10),
                Expanded(
                  child: NouveauVineButton(
                    onPressed: _saveRule,
                    icon: Icons.check_rounded,
                    label: '保存规则',
                  ),
                ),
              ],
            ],
          ),
          if (_testResults.isNotEmpty) ...[
            const SizedBox(height: 14),
            Text(
              '测试结果 (${_testResults.length})',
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

class _DownloadTaskRow extends StatelessWidget {
  const _DownloadTaskRow({
    required this.task,
    required this.title,
    this.onPlay,
    this.onCancel,
    this.onRetry,
    required this.onDelete,
  });

  final DownloadTaskRecord task;
  final String title;
  final VoidCallback? onPlay;
  final VoidCallback? onCancel;
  final VoidCallback? onRetry;
  final VoidCallback onDelete;

  String get _statusLine {
    final audioTag = task.audio.name.toUpperCase();
    switch (task.status) {
      case DownloadStatus.queued:
        return 'EP ${task.episodeNumber} · $audioTag · 排队中';
      case DownloadStatus.resolving:
        return 'EP ${task.episodeNumber} · $audioTag · 解析播放源…';
      case DownloadStatus.downloading:
        final pct = (task.progress * 100).round();
        return 'EP ${task.episodeNumber} · $audioTag · $pct% (${task.downloadedSegments}/${task.totalSegments})';
      case DownloadStatus.completed:
        return 'EP ${task.episodeNumber} · $audioTag · 已缓存 · ${task.formattedSize}';
      case DownloadStatus.failed:
        final err = task.errorMessage.isNotEmpty ? ' · ${task.errorMessage}' : '';
        return 'EP ${task.episodeNumber} · $audioTag · 下载失败$err';
      case DownloadStatus.canceled:
        return 'EP ${task.episodeNumber} · $audioTag · 已取消';
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        PrismListRow(
          onTap: onPlay,
          leading: SizedBox(
            width: 36,
            height: 48,
            child: NouveauNetworkImage(
              url: task.posterUrl,
              borderRadius: BorderRadius.circular(8),
            ),
          ),
          title: title,
          subtitle: _statusLine,
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (onPlay != null)
                IconButton(
                  tooltip: '离线播放',
                  onPressed: onPlay,
                  icon: Icon(
                    Icons.play_circle_filled_rounded,
                    color: scheme.primary,
                    size: 22,
                  ),
                ),
              if (onCancel != null)
                IconButton(
                  tooltip: '取消下载',
                  onPressed: onCancel,
                  icon: const Icon(Icons.stop_circle_outlined, size: 20),
                ),
              if (onRetry != null)
                IconButton(
                  tooltip: '重试下载',
                  onPressed: onRetry,
                  icon: Icon(
                    Icons.refresh_rounded,
                    color: scheme.primary,
                    size: 20,
                  ),
                ),
              IconButton(
                tooltip: '删除缓存',
                onPressed: onDelete,
                icon: Icon(
                  Icons.delete_outline_rounded,
                  color: scheme.error,
                  size: 20,
                ),
              ),
            ],
          ),
        ),
        if (task.isActive)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(999),
              child: LinearProgressIndicator(
                value: task.status == DownloadStatus.downloading
                    ? task.progress.clamp(0.0, 1.0)
                    : null,
                minHeight: 3,
              ),
            ),
          ),
      ],
    );
  }
}
