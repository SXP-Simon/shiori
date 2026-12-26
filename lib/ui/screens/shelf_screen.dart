import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/core/rules/kazumi_rule.dart';
import 'package:shiori/data/downloads/download_models.dart';
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/screens/anilist_screen.dart';
import 'package:shiori/ui/screens/anime_detail_screen.dart';
import 'package:shiori/ui/screens/settings_subpages.dart';
import 'package:shiori/ui/screens/theater_screen.dart';
import 'package:shiori/ui/widgets/anilist_icon.dart';
import 'package:shiori/ui/widgets/download_batch_sheet.dart';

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
                    onDelete: () => confirmRemoveDownloads(
                      context, widget.controller, task: task,
                    ),
                  ),
              ],
            ),
            if (tasks.isNotEmpty) ...[
              const SizedBox(height: 12),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: () => confirmRemoveDownloads(context, widget.controller),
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
    final user = controller.anilistUser;
    final cachedCount = controller.downloads.completedTasks.length;
    final activeCount = controller.downloads.activeTasks.length;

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
            const SizedBox(height: 20),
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
                            ).swatchColor,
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
                title: '功能与生态',
                icon: Icons.tune_rounded,
              ),
              children: [
                PrismListRow(
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) =>
                          PlaybackStorageSettingsScreen(controller: controller),
                    ),
                  ),
                  leading: const PrismGlyphBadge(
                    icon: Icons.play_circle_outline_rounded,
                  ),
                  title: '播放与缓存',
                  subtitle: [
                    controller.preferredAudio.name.toUpperCase(),
                    controller.titleLanguage == TitleLanguage.en ? 'EN' : '日本語',
                    if (activeCount > 0)
                      '缓存中 $activeCount 集'
                    else if (cachedCount > 0)
                      '已缓存 $cachedCount 集',
                  ].join(' · '),
                  trailing: const Icon(Icons.chevron_right_rounded, size: 18),
                ),
                PrismListRow(
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => AniListScreen(controller: controller),
                    ),
                  ),
                  leading: user != null && user.avatarUrl.isNotEmpty
                      ? ClipRRect(
                          borderRadius: BorderRadius.circular(12),
                          child: SizedBox(
                            width: 38,
                            height: 38,
                            child: NouveauNetworkImage(
                              url: user.avatarUrl,
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                        )
                      : const AniListGlyphBadge(),
                  title: 'AniList 生态',
                  subtitle: user != null
                      ? '${user.name} · ${user.animeCount} 部 · ${user.episodesWatched} 集'
                      : '追番列表、公开动态与热播发现',
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (controller.isAniListAuthenticated)
                        const NouveauFactPill(label: '已授权'),
                      const SizedBox(width: 4),
                      const Icon(Icons.chevron_right_rounded, size: 18),
                    ],
                  ),
                ),
                PrismListRow(
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => RuleSourcesSettingsScreen(
                        controller: controller,
                        onOpenRuleSheet: _openRuleSheet,
                      ),
                    ),
                  ),
                  leading: const PrismGlyphBadge(
                    icon: Icons.extension_rounded,
                  ),
                  title: '规则源管理',
                  subtitle:
                      '${controller.activeRule?.name ?? '默认规则'} · 共 ${controller.rules.length} 条',
                  trailing: const Icon(Icons.chevron_right_rounded, size: 18),
                ),
                PrismListRow(
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) =>
                          AppUpdatesSettingsScreen(controller: controller),
                    ),
                  ),
                  leading: const PrismGlyphBadge(
                    icon: Icons.system_update_rounded,
                  ),
                  title: '版本与更新',
                  subtitle: controller.updates.hasAvailableUpdate
                      ? '发现新版本 ${controller.updates.release!.tagName}'
                      : '检查更新日志与安装包校验',
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (controller.updates.hasAvailableUpdate)
                        const NouveauFactPill(label: '新版本'),
                      const SizedBox(width: 4),
                      const Icon(Icons.chevron_right_rounded, size: 18),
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
