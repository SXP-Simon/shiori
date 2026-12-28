import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/core/rules/kazumi_rule.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/bangumi/watch_settings.dart';
import 'package:shiori/ui/screens/anime_detail_screen.dart';
import 'package:shiori/ui/screens/settings_subpages.dart';
import 'package:shiori/ui/screens/theater_screen.dart';
import 'package:shiori/ui/widgets/download_library.dart';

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
  late int _pane;
  final _visited = <int>{};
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
                  padding: EdgeInsets.fromLTRB(inset, topInset + 18, inset, 12),
                  child: PrismSectionHeader(
                    title: context.tr('书签匣', 'Library'),
                    large: true,
                    trailing: PrismSegmentedPill<int>(
                      compact: compact,
                      selected: _pane,
                      onChanged: _setPane,
                      options: [
                        PillOption(
                          value: 0,
                          icon: Icons.bookmark_rounded,
                          label: context.tr('我的追番', 'Saved'),
                        ),
                        PillOption(
                          value: 1,
                          icon: Icons.history_rounded,
                          label: context.tr('观看历史', 'History'),
                        ),
                        PillOption(
                          value: 2,
                          icon: Icons.download_done_rounded,
                          label: context.tr('离线缓存', 'Offline'),
                        ),
                      ],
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

  Widget _buildBookmarksPane(BuildContext context) {
    final bookmarks = widget.controller.bookmarks;
    final lang = widget.controller.titleLanguage;

    if (bookmarks.isEmpty) {
      return NouveauCrestEmptyState(
        title: context.tr('暂无追番收藏', 'No bookmarks yet'),
        subtitle: context.tr(
          '在番剧详情页点击书签按钮即可加入',
          'Tap the bookmark on a show’s page to save it here.',
        ),
        bottomPadding: 112,
        actionIcon: Icons.explore_rounded,
        actionLabel: widget.onGoDiscover != null
            ? context.tr('去探索', 'Explore')
            : null,
        onAction: widget.onGoDiscover,
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final layout = NouveauPosterLayout.of(context, constraints.maxWidth);
        return GridView.builder(
          key: const PageStorageKey('shelf.saved'),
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
      return NouveauCrestEmptyState(
        title: context.tr('暂无观看记录', 'No watch history yet'),
        subtitle: context.tr(
          '播放过的番剧会自动记录进度，随时续播',
          'Start an episode and your progress will appear here.',
        ),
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
          key: const PageStorageKey('shelf.history'),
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
