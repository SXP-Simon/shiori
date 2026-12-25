import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/material.dart';

import 'package:shiori/core/rules/kazumi_rule.dart';
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/theme/nouveau_ornaments.dart';
import 'package:shiori/theme/nouveau_palette.dart';
import 'package:shiori/theme/nouveau_theme.dart';
import 'package:shiori/ui/screens/anime_detail_screen.dart';
import 'package:shiori/ui/screens/theater_screen.dart';
import 'package:shiori/ui/widgets/anime_poster_card.dart';
import 'package:shiori/ui/widgets/nouveau_network_image.dart';
import 'package:shiori/ui/widgets/prism_kits.dart';
import 'package:shiori/ui/widgets/prism_press.dart';
import 'package:shiori/ui/widgets/prism_segmented_pill.dart';
import 'package:shiori/ui/widgets/resume_backdrop_card.dart';

class ShelfScreen extends StatefulWidget {
  const ShelfScreen({
    super.key,
    required this.controller,
    this.onGoDiscover,
    this.paneNotifier,
  });

  final AppController controller;
  final VoidCallback? onGoDiscover;
  final ValueNotifier<int>? paneNotifier;

  @override
  State<ShelfScreen> createState() => _ShelfScreenState();
}

class _ShelfScreenState extends State<ShelfScreen> {
  int _pane = 0;

  @override
  void initState() {
    super.initState();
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
      builder: (_) => _KazumiRuleSheet(
        controller: widget.controller,
        existing: existing,
      ),
    );
  }

  int _columnsForWidth(double width) {
    if (width < 520) return 2;
    if (width < 820) return 3;
    if (width < 1120) return 4;
    return 5;
  }

  @override
  Widget build(BuildContext context) {
    final topInset = MediaQuery.paddingOf(context).top;

    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        return Column(
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(16, topInset + 14, 16, 12),
              child: Center(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  physics: const BouncingScrollPhysics(),
                  child: PrismSegmentedPill<int>(
                    selected: _pane,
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
                        icon: Icons.tune_rounded,
                        label: '偏好与规则',
                      ),
                    ],
                  ),
                ),
              ),
            ),
            Expanded(
              child: IndexedStack(
                index: _pane,
                children: [
                  _buildBookmarksPane(context),
                  _buildHistoryPane(context),
                  _buildAtelierPane(context),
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
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    if (bookmarks.isEmpty) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(28, 0, 28, 112),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const ShioriCrest(size: 84),
              const SizedBox(height: 16),
              Text(
                '暂无追番收藏',
                style: textTheme.titleMedium?.copyWith(
                  color: scheme.onSurface,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                '在番剧详情页点击书签按钮即可加入',
                textAlign: TextAlign.center,
                style: textTheme.bodyMedium?.copyWith(
                  fontSize: 13.5,
                  color: scheme.onSurfaceVariant,
                ),
              ),
              if (widget.onGoDiscover != null) ...[
                const SizedBox(height: 20),
                NouveauVineButton(
                  onPressed: widget.onGoDiscover!,
                  icon: Icons.explore_rounded,
                  label: '去探索',
                ),
              ],
            ],
          ),
        ),
      );
    }

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1180),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            final hPad = width >= 820 ? 24.0 : 16.0;
            final gridWidth = math.max(200.0, width - hPad * 2);
            final cols = _columnsForWidth(width);
            const spacing = 14.0;
            final tileWidth = (gridWidth - (cols - 1) * spacing) / cols;
            final tileHeight = (tileWidth / 0.67) + 52.0;

            return GridView.builder(
              physics: const BouncingScrollPhysics(),
              padding: EdgeInsets.fromLTRB(hPad, 6, hPad, 112),
              itemCount: bookmarks.length,
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: cols,
                crossAxisSpacing: spacing,
                mainAxisSpacing: 16,
                mainAxisExtent: tileHeight,
              ),
              itemBuilder: (context, index) {
                final item = bookmarks[index];
                return AnimePosterCard(
                  item: item,
                  titleLanguage: lang,
                  onTap: () => _openDetail(item),
                );
              },
            );
          },
        ),
      ),
    );
  }

  Widget _buildHistoryPane(BuildContext context) {
    final history = widget.controller.resumeList;
    final lang = widget.controller.titleLanguage;
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    if (history.isEmpty) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(28, 0, 28, 112),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const ShioriCrest(size: 84),
              const SizedBox(height: 16),
              Text(
                '暂无观看记录',
                style: textTheme.titleMedium?.copyWith(
                  color: scheme.onSurface,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                '播放过的番剧会自动记录进度，随时续播',
                textAlign: TextAlign.center,
                style: textTheme.bodyMedium?.copyWith(
                  fontSize: 13.5,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1180),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            final hPad = width >= 820 ? 24.0 : 16.0;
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
            final tileHeight = (tileWidth * 9 / 16) + 46.0;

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
                  progress: progress,
                  titleLanguage: lang,
                  width: double.infinity,
                  onTap: () => _openTheater(progress),
                  onDismiss: () =>
                      widget.controller.removeProgress(progress.slug),
                );
              },
            );
          },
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
        PrismGroupedCard(
          header: const PrismSectionHeader(
            title: '外观与主题',
            icon: Icons.palette_rounded,
          ),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 18, 16, 16),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  _BotanicalOrb(
                    label: '青瓷森林',
                    color: NouveauColors.forest,
                    selected: controller.palette == BotanicalPalette.celadon,
                    onTap: () =>
                        controller.setPalette(BotanicalPalette.celadon),
                  ),
                  _BotanicalOrb(
                    label: '紫藤鸢尾',
                    color: NouveauColors.wisteria,
                    selected: controller.palette == BotanicalPalette.iris,
                    onTap: () => controller.setPalette(BotanicalPalette.iris),
                  ),
                  _BotanicalOrb(
                    label: '珊瑚玫瑰',
                    color: NouveauColors.coralRose,
                    selected: controller.palette == BotanicalPalette.coralRose,
                    onTap: () =>
                        controller.setPalette(BotanicalPalette.coralRose),
                  ),
                  _BotanicalOrb(
                    label: '天青蓝',
                    color: NouveauColors.azure,
                    selected: controller.palette == BotanicalPalette.azure,
                    onTap: () => controller.setPalette(BotanicalPalette.azure),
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
              leading: const PrismGlyphBadge(icon: Icons.headphones_rounded),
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
              title: '番剧标题语言',
              subtitle: '切换英文译名或日语罗马音',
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
                    : () => controller
                        .removeCustomRule(controller.rules[i].name),
              ),
          ],
        ),
      ],
        ),
      ),
    );
  }
}

class _BotanicalOrb extends StatelessWidget {
  const _BotanicalOrb({
    required this.label,
    required this.color,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final Color color;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final disableMotion = MediaQuery.disableAnimationsOf(context);
    final duration = disableMotion
        ? Duration.zero
        : const Duration(milliseconds: 340);

    return PrismPress(
      onTap: onTap,
      scaleDown: 0.93,
      borderRadius: BorderRadius.circular(18),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Stack(
            clipBehavior: Clip.none,
            children: [
              AnimatedContainer(
                duration: duration,
                curve: NouveauMotion.curve,
                width: 56,
                height: 56,
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: selected
                        ? NouveauColors.gold
                        : NouveauColors.gold.withValues(alpha: 0.25),
                    width: selected ? 1.8 : 1.0,
                  ),
                  boxShadow: selected
                      ? [
                          BoxShadow(
                            color: NouveauColors.gold.withValues(alpha: 0.36),
                            blurRadius: 12,
                          ),
                        ]
                      : const [],
                ),
                child: Container(
                  padding: const EdgeInsets.all(3),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: selected
                          ? NouveauColors.gold.withValues(alpha: 0.65)
                          : Colors.transparent,
                      width: 1.0,
                    ),
                  ),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: color,
                    ),
                  ),
                ),
              ),
              if (selected)
                Positioned(
                  right: -2,
                  bottom: -2,
                  child: Container(
                    width: 20,
                    height: 20,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: NouveauColors.gold,
                      border: Border.all(
                        color: scheme.surfaceContainerLow,
                        width: 2,
                      ),
                    ),
                    child: const Icon(
                      Icons.check_rounded,
                      size: 12,
                      color: Color(0xFF0A0A0D),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            label,
            style: textTheme.labelSmall?.copyWith(
              fontSize: 12,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              color: selected ? scheme.primary : scheme.onSurfaceVariant,
            ),
          ),
        ],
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
                color: active ? NouveauColors.gold : scheme.onSurfaceVariant,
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
  const _KazumiRuleSheet({
    required this.controller,
    this.existing,
  });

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
  final TextEditingController _testQueryController =
      TextEditingController(text: 'frieren');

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
    final dark = palette.brightness == Brightness.dark;
    final textTheme = Theme.of(context).textTheme;
    final insetBottom = MediaQuery.viewInsetsOf(context).bottom;
    final canSave = widget.existing == null || !widget.existing!.builtIn;
    final sheetTitle = widget.existing != null
        ? '规则名称 · ${widget.existing!.name}'
        : '导入 KazumiRules 规则';
    const sheetRadius = BorderRadius.vertical(top: Radius.circular(28));

    return ClipRRect(
      borderRadius: sheetRadius,
      child: BackdropFilter(
        filter: ImageFilter.blur(
          sigmaX: dark ? 24 : 0,
          sigmaY: dark ? 24 : 0,
        ),
        child: Container(
          decoration: BoxDecoration(
            color: dark ? const Color(0xCC0D0D11) : scheme.surface,
            borderRadius: sheetRadius,
            border: Border.all(
              color: palette.glassBorder,
              width: 1,
            ),
          ),
          child: Padding(
            padding: EdgeInsets.fromLTRB(20, 14, 20, insetBottom + 20),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: NouveauColors.gold.withValues(alpha: 0.45),
                        borderRadius: BorderRadius.circular(999),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  PrismSectionHeader(
                    title: sheetTitle,
                    icon: Icons.extension_rounded,
                    iconColor: NouveauColors.gold,
                  ),
                  const SizedBox(height: 12),
                  Container(
                    height: 210,
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: dark
                          ? const Color(0xB308080B)
                          : scheme.surfaceContainer,
                      borderRadius: BorderRadius.circular(24),
                      border: Border.all(
                        color: _parseError ? scheme.error : palette.goldStroke,
                        width: 1,
                      ),
                    ),
              child: TextField(
                controller: _jsonController,
                maxLines: null,
                expands: true,
                textAlignVertical: TextAlignVertical.top,
                style: TextStyle(
                  fontFamily: 'monospace',
                  fontFamilyFallback: const ['LXGWWenKai'],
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
            Container(
              height: 44,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              decoration: BoxDecoration(
                color: scheme.surfaceContainer,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: palette.goldStroke, width: 1),
              ),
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
                        border: Border.all(
                          color: palette.goldStroke,
                          width: 0.8,
                        ),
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
      ),
          ),
        ),
      ),
    );
  }
}
