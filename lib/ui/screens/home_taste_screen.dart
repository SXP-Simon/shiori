import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/services/clipboard_link_service.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/widgets/home_taste_copy.dart';
import 'package:shiori/ui/widgets/home_taste_share_dialog.dart';
import 'package:shiori/ui/widgets/shiori_toast.dart';
import 'package:shiori_recommend/shiori_recommend.dart';
import 'package:shiori_ui/shiori_ui.dart';

enum _CatalogTab { active, genre, setting, moodTheme }

/// Open-canvas sub-page presenting the interactive bookmark-mascot composition
/// ring, weighted organic pebble taste map, active manual overrides, presets,
/// pacing, and modals for single-tag tuning and browsing the 85-tag taxonomy.
class HomeTasteScreen extends StatefulWidget {
  const HomeTasteScreen({
    super.key,
    required this.controller,
    required this.portraitBuilder,
  });

  final AppController controller;
  final TastePortrait Function() portraitBuilder;

  @override
  State<HomeTasteScreen> createState() => _HomeTasteScreenState();
}

class _HomeTasteScreenState extends State<HomeTasteScreen> {
  bool _saving = false;

  AppController get app => widget.controller;

  NouveauTasteOverrideState _overrideState(FacetOverride override) =>
      switch (override) {
        FacetOverride.boost => NouveauTasteOverrideState.boost,
        FacetOverride.snooze => NouveauTasteOverrideState.snooze,
        FacetOverride.normal => NouveauTasteOverrideState.normal,
      };

  Future<void> _save(
    Future<void> Function() action, {
    required String confirmation,
    BuildContext? toastContext,
  }) async {
    if (_saving) return;
    setState(() => _saving = true);
    final messengerCtx = toastContext ?? context;
    try {
      await action();
      if (!mounted ||
          !messengerCtx.mounted ||
          ModalRoute.of(messengerCtx)?.isCurrent == false) {
        return;
      }
      showSuccessToast(messengerCtx, confirmation);
    } catch (_) {
      if (mounted &&
          messengerCtx.mounted &&
          ModalRoute.of(messengerCtx)?.isCurrent != false) {
        showErrorToast(
          messengerCtx,
          messengerCtx.tr(
            '未能保存偏好，请重试',
            'Could not save preferences. Please retry.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _copySummary(TastePortrait portrait) async {
    final summary = formatTasteShareText(context, portrait);
    try {
      ClipboardLinkDetector.ignoreText(summary);
      await Clipboard.setData(ClipboardData(text: summary));
      if (mounted && ModalRoute.of(context)?.isCurrent != false) {
        showSuccessToast(context, context.tr('已复制', 'Copied'));
      }
    } on Exception {
      if (mounted && ModalRoute.of(context)?.isCurrent != false) {
        showErrorToast(
          context,
          context.tr('无法写入剪贴板', 'Could not copy to clipboard'),
        );
      }
    }
  }

  Future<void> _openSingleFacetSheet(
    BuildContext context,
    FacetVitality item,
  ) async {
    final zh = context.isChinese;
    final label = item.facet.label(chinese: zh);
    final kind = tasteFacetKindLabel(context, item.facet.kind);
    final stage = tasteStageLabel(context, item.stage);

    await showNouveauGlassBottomSheet<void>(
      context: context,
      title: label,
      titleIcon: Icons.sell_outlined,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            context.tr('$kind · 当前：$stage', '$kind · Currently: $stage'),
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: context.nouveau.scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 12),
          for (final (override, icon, title, subtitle) in [
            (
              FacetOverride.boost,
              Icons.north_rounded,
              context.tr('多推一点', 'Show more'),
              context.tr('优先把这类作品排到前面', 'Prioritize titles like this'),
            ),
            (
              FacetOverride.normal,
              Icons.remove_rounded,
              context.tr('顺其自然', 'Default'),
              context.tr('跟随观看与收藏自动调整', 'Follow your watches and bookmarks'),
            ),
            (
              FacetOverride.snooze,
              Icons.south_rounded,
              context.tr('少推一点', 'Show less'),
              context.tr('暂时减少这类推荐的出现', 'Show fewer titles like this'),
            ),
          ])
            PrismListRow(
              padding: const EdgeInsets.symmetric(vertical: 12),
              leading: PrismGlyphBadge(icon: icon),
              title: title,
              subtitle: subtitle,
              trailing: item.override == override
                  ? Icon(
                      Icons.check_rounded,
                      size: 18,
                      color: context.nouveau.accentInk,
                    )
                  : null,
              onTap: _saving
                  ? null
                  : () async {
                      Navigator.of(context).pop();
                      if (override == item.override) return;
                      await _save(
                        () => app.setRecommendationFacetOverride(
                          item.facet,
                          override,
                        ),
                        confirmation: switch (override) {
                          FacetOverride.boost => context.tr(
                            '之后多推$label',
                            'Showing more $label',
                          ),
                          FacetOverride.snooze => context.tr(
                            '之后少推$label',
                            'Showing less $label',
                          ),
                          FacetOverride.normal => context.tr(
                            '已恢复$label默认推荐',
                            'Reset $label',
                          ),
                        },
                      );
                    },
            ),
        ],
      ),
    );
  }

  Future<void> _openCatalogSheet(BuildContext context) async {
    await showNouveauGlassBottomSheet<void>(
      context: context,
      title: context.tr('管理全部题材', 'Browse all tags'),
      titleIcon: Icons.sell_outlined,
      child: _TasteCatalogSheet(
        app: app,
        portraitBuilder: widget.portraitBuilder,
        saving: () => _saving,
        overrideState: _overrideState,
        onSave: (action, {required confirmation, required toastContext}) =>
            _save(
              action,
              confirmation: confirmation,
              toastContext: toastContext,
            ),
      ),
    );
  }

  Widget _presetChips(TastePortrait portrait) => Wrap(
    spacing: 8,
    runSpacing: 8,
    children: [
      for (final preset in AnimeTaxonomy.presets)
        NouveauChip.choice(
          label: Text(tastePresetLabel(context, preset.kind)),
          selected: portrait.activePresets.contains(preset.kind),
          onSelected: _saving
              ? null
              : (_) {
                  final label = tastePresetLabel(context, preset.kind);
                  final active = portrait.activePresets.contains(preset.kind);
                  _save(
                    () => app.toggleTastePreset(preset),
                    confirmation: active
                        ? context.tr('已取消「$label」', 'Removed $label')
                        : context.tr('已选中「$label」', 'Added $label'),
                  );
                },
        ),
    ],
  );

  Widget _divider() => const Column(
    mainAxisSize: MainAxisSize.min,
    children: [SizedBox(height: 28), NouveauDivider(), SizedBox(height: 24)],
  );

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = context.nouveau.scheme;
    final zh = context.isChinese;

    return ListenableBuilder(
      listenable: app,
      builder: (context, _) {
        final portrait = widget.portraitBuilder();
        final topical = portrait.topicalFacets;
        final nonCoolingTopical = topical
            .where((v) => v.stage != FacetLifecycleStage.cooling)
            .toList(growable: false);
        final topMapItems =
            (nonCoolingTopical.isNotEmpty ? nonCoolingTopical : topical)
                .take(7)
                .toList(growable: false);
        final topMapKeys = {for (final item in topMapItems) item.facet};
        final manualExtra = topical
            .where(
              (v) =>
                  v.override != FacetOverride.normal &&
                  !topMapKeys.contains(v.facet),
            )
            .toList(growable: false);
        final extraPreview = topical
            .skip(topMapItems.length)
            .take(3)
            .map((v) => v.facet.label(chinese: zh))
            .join('、');
        final catalogCount = AnimeTaxonomy.topicalCatalog.length;
        final guardrail = portrait.activeGuardrails
            .where((g) => g != TasteGuardrailKind.coldStart)
            .firstOrNull;
        final hasHistory =
            portrait.totalImpressions > 0 ||
            portrait.totalClicks > 0 ||
            portrait.totalConversions > 0 ||
            portrait.allFacets.any((f) => f.override != FacetOverride.normal);

        return NouveauPage.settings(
          appBar: NouveauAppBar(
            title: Text(context.tr('追番口味', 'Watching taste')),
            actions: [
              NouveauIconButton(
                tooltip: context.tr('复制', 'Copy'),
                icon: const Icon(Icons.copy_rounded, size: 20),
                onPressed: _saving ? null : () => _copySummary(portrait),
              ),
              NouveauIconButton(
                tooltip: context.tr('分享海报', 'Share poster'),
                icon: const Icon(Icons.ios_share_rounded, size: 20),
                onPressed: _saving
                    ? null
                    : () => showHomeTasteShareDialog(context, portrait),
              ),
            ],
          ),
          body: SafeArea(
            top: false,
            child: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 680),
                child: ListView(
                  physics: const BouncingScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 48),
                  children: [
                    NouveauCompositionRing(
                      semanticsLabel: context.tr('推荐比例', 'Pick mix'),
                      title: tasteSummaryTitle(context, portrait),
                      subtitle: tasteSummarySubtitle(context, portrait),
                      center: NouveauBookmarkMascot(
                        size: 62,
                        mood: tasteMascotMood(
                          portrait,
                          app.recommendationFlavor,
                        ),
                        semanticLabel: context.tr(
                          '栞灵书签小助手',
                          'Shiori bookmark companion',
                        ),
                      ),
                      slices: tasteCompositionSlices(
                        context,
                        portrait.componentShares,
                      ),
                    ),
                    if (guardrail != null) ...[
                      const SizedBox(height: 20),
                      Builder(
                        builder: (context) {
                          final copy = tasteGuardrailCopy(context, guardrail);
                          final unsnooze =
                              guardrail == TasteGuardrailKind.overFiltered;
                          return NouveauNoticeBanner(
                            icon: copy.icon,
                            title: copy.title,
                            message: copy.message,
                            actionLabel: copy.actionLabel,
                            onTap: _saving
                                ? null
                                : () => _save(
                                    () => app.relieveTasteFatigue(
                                      unsnooze: unsnooze,
                                      switchFlavor: unsnooze
                                          ? null
                                          : RecommendationFlavor.discovery,
                                    ),
                                    confirmation: unsnooze
                                        ? context.tr(
                                            '已恢复少推标签',
                                            'Genres restored',
                                          )
                                        : context.tr(
                                            '已换到尝鲜节奏',
                                            'Switched to Fresh mix',
                                          ),
                                  ),
                          );
                        },
                      ),
                    ],
                    _divider(),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Expanded(
                          child: Semantics(
                            header: true,
                            child: Text(
                              context.tr('主力口味', 'Top tastes'),
                              style: text.groupHeading,
                            ),
                          ),
                        ),
                        NouveauButton(
                          variant: NouveauButtonVariant.text,
                          size: NouveauControlSize.compact,
                          secondary: true,
                          onPressed: _saving
                              ? null
                              : () => _openCatalogSheet(context),
                          label: Text(
                            context.tr(
                              '全部题材 ($catalogCount)',
                              'All tags ($catalogCount)',
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    if (topMapItems.isNotEmpty)
                      NouveauTasteMap(
                        tiles: [
                          for (final item in topMapItems)
                            NouveauTasteTileData(
                              label: item.facet.label(chinese: zh),
                              stageLabel: tasteStageLabel(context, item.stage),
                              tone: tasteStageTone(item.stage),
                              strength: item.strength,
                              overrideState: _overrideState(item.override),
                              onTap: _saving
                                  ? null
                                  : () => _openSingleFacetSheet(context, item),
                            ),
                        ],
                      )
                    else
                      Text(
                        context.tr(
                          '选一组下面的口味预设，或点「全部题材」挑几个常看的类型。',
                          'Pick a preset below, or open All tags to choose genres.',
                        ),
                        style: text.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    if (manualExtra.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final item in manualExtra)
                            NouveauTasteTagChip(
                              label: item.facet.label(chinese: zh),
                              state: _overrideState(item.override),
                              onTap: _saving
                                  ? null
                                  : () => _openSingleFacetSheet(context, item),
                            ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 8),
                    PrismListRow(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      leading: const PrismGlyphBadge(
                        icon: Icons.sell_outlined,
                        secondary: true,
                      ),
                      title: context.tr('管理全部题材', 'Browse all tags'),
                      subtitle: topical.length > topMapItems.length
                          ? context.tr(
                              '已识别 ${topical.length} 项（含$extraPreview等）· 共 $catalogCount 项',
                              '${topical.length} active (incl. $extraPreview) · $catalogCount total',
                            )
                          : context.tr(
                              '按类型、设定、氛围挑选多推或少推（共 $catalogCount 项）',
                              'Boost or snooze across $catalogCount genres, settings, and moods',
                            ),
                      trailing: const Icon(
                        Icons.chevron_right_rounded,
                        size: 18,
                      ),
                      onTap: _saving ? null : () => _openCatalogSheet(context),
                    ),
                    _divider(),
                    Semantics(
                      header: true,
                      child: Text(
                        context.tr('口味预设', 'Presets'),
                        style: text.groupHeading,
                      ),
                    ),
                    const SizedBox(height: 12),
                    _presetChips(portrait),
                    _divider(),
                    Semantics(
                      header: true,
                      child: Text(
                        context.tr('推荐节奏', 'Pacing'),
                        style: text.groupHeading,
                      ),
                    ),
                    const SizedBox(height: 12),
                    PrismSegmentedPill<RecommendationFlavor>(
                      compact: true,
                      adaptToWidth: true,
                      enabled: !_saving,
                      selected: app.recommendationFlavor,
                      options: [
                        for (final flavor in RecommendationFlavor.values)
                          PillOption(
                            value: flavor,
                            label: tasteFlavorLabel(context, flavor),
                          ),
                      ],
                      onChanged: (flavor) => _save(
                        () => app.setRecommendationFlavor(flavor),
                        confirmation: context.tr(
                          '已切到「${tasteFlavorLabel(context, flavor)}」',
                          'Switched to ${tasteFlavorLabel(context, flavor)}',
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      tasteFlavorHint(context, app.recommendationFlavor),
                      style: text.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    _divider(),
                    Text(
                      context.tr(
                        '推荐偏好与观看记录仅保存在本机。',
                        'Preferences and history stay on this device.',
                      ),
                      style: text.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    if (hasHistory) ...[
                      const SizedBox(height: 8),
                      Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: NouveauButton(
                          variant: NouveauButtonVariant.text,
                          onPressed: _saving
                              ? null
                              : () => _save(
                                  app.resetTastePortrait,
                                  confirmation: context.tr(
                                    '已清空口味记录',
                                    'Taste history cleared',
                                  ),
                                ),
                          label: Text(
                            context.tr('重置口味记录', 'Reset taste history'),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _TasteCatalogSheet extends StatefulWidget {
  const _TasteCatalogSheet({
    required this.app,
    required this.portraitBuilder,
    required this.saving,
    required this.overrideState,
    required this.onSave,
  });

  final AppController app;
  final TastePortrait Function() portraitBuilder;
  final bool Function() saving;
  final NouveauTasteOverrideState Function(FacetOverride) overrideState;
  final Future<void> Function(
    Future<void> Function() action, {
    required String confirmation,
    required BuildContext toastContext,
  })
  onSave;

  @override
  State<_TasteCatalogSheet> createState() => _TasteCatalogSheetState();
}

class _TasteCatalogSheetState extends State<_TasteCatalogSheet> {
  final TextEditingController _search = TextEditingController();
  late _CatalogTab _tab;
  FacetOverride _mode = FacetOverride.boost;

  @override
  void initState() {
    super.initState();
    _tab = widget.portraitBuilder().topicalFacets.isNotEmpty
        ? _CatalogTab.active
        : _CatalogTab.genre;
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.app,
      builder: (sheet, _) {
        final zh = sheet.isChinese;
        final isSaving = widget.saving();
        final portrait = widget.portraitBuilder();
        final topical = portrait.topicalFacets;
        final vitalityByKey = {for (final v in topical) v.facet: v};
        final query = _search.text.trim();
        final activeTab = _tab == _CatalogTab.active && topical.isEmpty
            ? _CatalogTab.genre
            : _tab;

        final List<FacetKey> displayed;
        if (query.isNotEmpty) {
          displayed = AnimeTaxonomy.topicalCatalog
              .where((f) => f.matchesQuery(query))
              .toList(growable: false);
        } else {
          displayed = switch (activeTab) {
            _CatalogTab.active => [for (final v in topical) v.facet],
            _CatalogTab.genre => AnimeTaxonomy.facetsForKind(FacetKind.genre),
            _CatalogTab.setting => AnimeTaxonomy.facetsForKind(
              FacetKind.setting,
            ),
            _CatalogTab.moodTheme => [
              ...AnimeTaxonomy.facetsForKind(FacetKind.mood),
              ...AnimeTaxonomy.facetsForKind(FacetKind.theme),
            ],
          };
        }

        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            NouveauSearchBar(
              controller: _search,
              hintText: sheet.tr(
                '搜索题材、设定或氛围（如 轻百 / 智斗 / 赛博）',
                'Search tags (e.g. CGDCT, Mind Games, Space)',
              ),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 12),
            PrismSegmentedPill<FacetOverride>(
              compact: true,
              adaptToWidth: true,
              enabled: !isSaving,
              selected: _mode,
              options: [
                PillOption(
                  value: FacetOverride.boost,
                  label: sheet.tr('点按设为多推 ↑', 'Tap: show more ↑'),
                ),
                PillOption(
                  value: FacetOverride.snooze,
                  label: sheet.tr('点按设为少推 ↓', 'Tap: show less ↓'),
                ),
              ],
              onChanged: (next) => setState(() => _mode = next),
            ),
            if (query.isEmpty) ...[
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (topical.isNotEmpty)
                    NouveauChip.choice(
                      size: NouveauControlSize.compact,
                      label: Text(
                        sheet.tr(
                          '已识别 (${topical.length})',
                          'Active (${topical.length})',
                        ),
                      ),
                      selected: activeTab == _CatalogTab.active,
                      onSelected: (_) =>
                          setState(() => _tab = _CatalogTab.active),
                    ),
                  NouveauChip.choice(
                    size: NouveauControlSize.compact,
                    label: Text(sheet.tr('类型', 'Genre')),
                    selected: activeTab == _CatalogTab.genre,
                    onSelected: (_) => setState(() => _tab = _CatalogTab.genre),
                  ),
                  NouveauChip.choice(
                    size: NouveauControlSize.compact,
                    label: Text(sheet.tr('设定', 'Setting')),
                    selected: activeTab == _CatalogTab.setting,
                    onSelected: (_) =>
                        setState(() => _tab = _CatalogTab.setting),
                  ),
                  NouveauChip.choice(
                    size: NouveauControlSize.compact,
                    label: Text(sheet.tr('风格', 'Style')),
                    selected: activeTab == _CatalogTab.moodTheme,
                    onSelected: (_) =>
                        setState(() => _tab = _CatalogTab.moodTheme),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 14),
            if (displayed.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 18),
                child: Text(
                  sheet.tr('没有匹配的题材标签', 'No matching tags'),
                  style: Theme.of(sheet).textTheme.bodySmall?.copyWith(
                    color: sheet.nouveau.scheme.onSurfaceVariant,
                  ),
                ),
              )
            else
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final facet in displayed)
                    Builder(
                      builder: (ctx) {
                        final entry = vitalityByKey[facet];
                        final current = entry?.override ?? FacetOverride.normal;
                        final label = facet.label(chinese: zh);
                        return NouveauTasteTagChip(
                          label: label,
                          state: widget.overrideState(current),
                          subtitle:
                              entry != null && current == FacetOverride.normal
                              ? tasteStageLabel(ctx, entry.stage)
                              : null,
                          onTap: isSaving
                              ? null
                              : () {
                                  final next = current == _mode
                                      ? FacetOverride.normal
                                      : _mode;
                                  widget.onSave(
                                    () => widget.app
                                        .setRecommendationFacetOverride(
                                          facet,
                                          next,
                                        ),
                                    toastContext: sheet,
                                    confirmation: switch (next) {
                                      FacetOverride.boost => sheet.tr(
                                        '之后多推$label',
                                        'Showing more $label',
                                      ),
                                      FacetOverride.snooze => sheet.tr(
                                        '之后少推$label',
                                        'Showing less $label',
                                      ),
                                      FacetOverride.normal => sheet.tr(
                                        '已恢复$label',
                                        'Reset $label',
                                      ),
                                    },
                                  );
                                },
                        );
                      },
                    ),
                ],
              ),
            const SizedBox(height: 8),
          ],
        );
      },
    );
  }
}
