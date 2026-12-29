import 'package:flutter/material.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori_recommend/shiori_recommend.dart';
import 'package:shiori_ui/shiori_ui.dart';

/// Everyday genre-bucket filter shown on [HomeTasteScreen].
enum TasteFacetBucket { all, core, recent, occasional, less }

String tastePresetLabel(BuildContext context, TastePresetKind kind) =>
    switch (kind) {
      TastePresetKind.cozyEveryday => context.tr('轻松日常', 'Cozy everyday'),
      TastePresetKind.actionHype => context.tr('热血战斗', 'Action & hype'),
      TastePresetKind.mysteryTwists => context.tr('烧脑悬疑', 'Mystery & twists'),
      TastePresetKind.sciFiFantasy => context.tr('科幻奇幻', 'Sci-Fi & fantasy'),
      TastePresetKind.youthRomance => context.tr('青春恋爱', 'Youth & romance'),
    };

String tasteFlavorLabel(BuildContext context, RecommendationFlavor flavor) =>
    switch (flavor) {
      RecommendationFlavor.balanced => context.tr('均衡', 'Balanced'),
      RecommendationFlavor.comfort => context.tr('常看', 'Familiar'),
      RecommendationFlavor.discovery => context.tr('尝鲜', 'Fresh'),
      RecommendationFlavor.revival => context.tr('拾遗', 'Revisit'),
    };

String tasteFlavorHint(BuildContext context, RecommendationFlavor flavor) =>
    switch (flavor) {
      RecommendationFlavor.balanced => context.tr(
        '常看题材为主，顺带穿插几部高分新作。',
        'Mostly familiar genres with a few acclaimed newcomers.',
      ),
      RecommendationFlavor.comfort => context.tr(
        '尽量推你平时爱看的类型。',
        'Sticks close to the genres you usually watch.',
      ),
      RecommendationFlavor.discovery => context.tr(
        '多放些平时少碰的高口碑作品。',
        'More well-rated picks outside your usual genres.',
      ),
      RecommendationFlavor.revival => context.tr(
        '翻一翻以前爱看、最近没怎么点开的类型。',
        'Brings back favorites you have not watched in a while.',
      ),
    };

String tasteStageLabel(BuildContext context, FacetLifecycleStage stage) =>
    switch (stage) {
      FacetLifecycleStage.core => context.tr('常看', 'Core'),
      FacetLifecycleStage.rising => context.tr('最近', 'Recent'),
      FacetLifecycleStage.reviving => context.tr('重温', 'Again'),
      FacetLifecycleStage.sprouting => context.tr('尝鲜', 'New'),
      FacetLifecycleStage.cooling => context.tr('少推', 'Less'),
    };

NouveauVitalityTone tasteStageTone(FacetLifecycleStage stage) =>
    switch (stage) {
      FacetLifecycleStage.sprouting => NouveauVitalityTone.sprouting,
      FacetLifecycleStage.rising => NouveauVitalityTone.rising,
      FacetLifecycleStage.core => NouveauVitalityTone.core,
      FacetLifecycleStage.cooling => NouveauVitalityTone.cooling,
      FacetLifecycleStage.reviving => NouveauVitalityTone.reviving,
    };

NouveauMascotMood tasteMascotMood(
  TastePortrait portrait,
  RecommendationFlavor flavor,
) {
  if (portrait.persona.archetype == TasteArchetypeKind.coldStart &&
      portrait.topicalFacets.isEmpty) {
    return NouveauMascotMood.curious;
  }
  if (flavor == RecommendationFlavor.revival ||
      portrait.persona.archetype == TasteArchetypeKind.revivalist) {
    return NouveauMascotMood.nostalgic;
  }
  if (flavor == RecommendationFlavor.discovery ||
      portrait.persona.archetype == TasteArchetypeKind.explorer) {
    return NouveauMascotMood.explorer;
  }
  if (flavor == RecommendationFlavor.comfort) {
    return NouveauMascotMood.cozy;
  }
  return NouveauMascotMood.balanced;
}

String tasteBucketLabel(BuildContext context, TasteFacetBucket bucket) =>
    switch (bucket) {
      TasteFacetBucket.all => context.tr('全部', 'All'),
      TasteFacetBucket.core => context.tr('常看', 'Core'),
      TasteFacetBucket.recent => context.tr('最近爱看', 'Lately'),
      TasteFacetBucket.occasional => context.tr('偶尔看看', 'Sometimes'),
      TasteFacetBucket.less => context.tr('少推', 'Less'),
    };

bool _matchesBucket(FacetLifecycleStage stage, TasteFacetBucket bucket) =>
    switch (bucket) {
      TasteFacetBucket.all => true,
      TasteFacetBucket.core => stage == FacetLifecycleStage.core,
      TasteFacetBucket.recent =>
        stage == FacetLifecycleStage.rising ||
            stage == FacetLifecycleStage.reviving,
      TasteFacetBucket.occasional => stage == FacetLifecycleStage.sprouting,
      TasteFacetBucket.less => stage == FacetLifecycleStage.cooling,
    };

List<FacetVitality> tasteFacetsForBucket(
  TastePortrait portrait,
  TasteFacetBucket bucket,
) {
  final list = portrait.allFacets
      .where((f) => _matchesBucket(f.stage, bucket))
      .toList(growable: false);
  list.sort((a, b) => b.strength.compareTo(a.strength));
  return list;
}

String tastePercent(double value) =>
    '${(value.isFinite ? value.clamp(0.0, 1.0) * 100 : 0).round()}%';

String tasteFacetKindLabel(BuildContext context, FacetKind kind) =>
    switch (kind) {
      FacetKind.genre => context.tr('类型', 'Genre'),
      FacetKind.setting => context.tr('设定', 'Setting'),
      FacetKind.mood => context.tr('氛围', 'Mood'),
      FacetKind.theme => context.tr('特色', 'Theme'),
      FacetKind.origin => context.tr('原作', 'Origin'),
      FacetKind.format => context.tr('形式', 'Format'),
      FacetKind.era => context.tr('年代', 'Era'),
      FacetKind.studio => context.tr('制作', 'Studio'),
    };

List<NouveauCompositionSlice> tasteCompositionSlices(
  BuildContext context,
  Map<RecommendationComponent, double> shares,
) {
  final palette = context.nouveau;
  final total = shares.values.fold(
    0.0,
    (sum, v) => sum + (v.isFinite && v > 0 ? v : 0),
  );
  double norm(RecommendationComponent c) {
    final raw = shares[c] ?? 0.0;
    if (!raw.isFinite || raw <= 0 || total <= 0) return 0;
    return (raw / total).clamp(0.0, 1.0);
  }

  return [
    NouveauCompositionSlice(
      label: context.tr('常看', 'Core'),
      fraction: norm(RecommendationComponent.affinity),
      color: palette.compositionAnchor,
      valueLabel: tastePercent(norm(RecommendationComponent.affinity)),
    ),
    NouveauCompositionSlice(
      label: context.tr('近期', 'Recent'),
      fraction: norm(RecommendationComponent.vitality),
      color: palette.compositionMomentum,
      valueLabel: tastePercent(norm(RecommendationComponent.vitality)),
    ),
    NouveauCompositionSlice(
      label: context.tr('口碑', 'Acclaim'),
      fraction: norm(RecommendationComponent.qualityHeat),
      color: palette.compositionSupport,
      valueLabel: tastePercent(norm(RecommendationComponent.qualityHeat)),
    ),
    NouveauCompositionSlice(
      label: context.tr('尝鲜', 'Fresh'),
      fraction: norm(RecommendationComponent.exploration),
      color: palette.compositionSpark,
      valueLabel: tastePercent(norm(RecommendationComponent.exploration)),
    ),
  ];
}

String tasteReasonSummary(BuildContext context, PickReasonKind reason) =>
    switch (reason) {
      PickReasonKind.risingMatch => context.tr(
        '你最近常点开这类题材',
        'You have been picking this genre lately',
      ),
      PickReasonKind.revivingMatch => context.tr(
        '你以前爱看过这类作品',
        'Similar to something you used to enjoy',
      ),
      PickReasonKind.coreFavorite => context.tr(
        '符合你平时常看的类型',
        'Matches what you usually watch',
      ),
      PickReasonKind.highConversion => context.tr(
        '之前推过类似的，你看得挺久',
        'Similar picks held your attention',
      ),
      PickReasonKind.sproutingExplore => context.tr(
        '平时少看的高口碑作品，换换口味',
        'A well-rated pick outside your usual list',
      ),
      PickReasonKind.seasonalPopular => context.tr(
        '这季讨论度挺高的作品',
        'Popular this season',
      ),
      PickReasonKind.acclaimedGem => context.tr(
        '评分不错，先拿出来试试',
        'Highly rated pick to try',
      ),
    };

List<FacetVitality> _topActiveFacets(TastePortrait portrait, {int limit = 2}) =>
    portrait.topicalFacets
        .where((f) => f.stage != FacetLifecycleStage.cooling)
        .take(limit)
        .toList(growable: false);

String tasteSummaryTitle(BuildContext context, TastePortrait portrait) {
  final zh = context.isChinese;
  final active = _topActiveFacets(portrait, limit: 2);
  if (portrait.persona.archetype == TasteArchetypeKind.coldStart &&
      active.isEmpty) {
    return context.tr('还没摸清你的口味', 'Still learning your taste');
  }
  if (active.length >= 2) {
    final first = active[0].facet.label(chinese: zh);
    final second = active[1].facet.label(chinese: zh);
    return context.tr('常看$first与$second', '$first & $second');
  }
  if (active.length == 1) {
    final only = active.first.facet.label(chinese: zh);
    return context.tr('最近常看$only', 'Mostly $only');
  }
  return context.tr('还没摸清你的口味', 'Still learning your taste');
}

String tasteSummarySubtitle(BuildContext context, TastePortrait portrait) {
  final zh = context.isChinese;
  final persona = portrait.persona;
  final primary = persona.primaryFacet?.facet.kind.isTopical == true
      ? persona.primaryFacet?.facet.label(chinese: zh)
      : null;
  final secondary = persona.secondaryFacet?.facet.kind.isTopical == true
      ? persona.secondaryFacet?.facet.label(chinese: zh)
      : null;
  return switch (persona.archetype) {
    TasteArchetypeKind.coldStart when portrait.topicalFacets.isEmpty =>
      context.tr(
        '选个口味预设，或者收藏几部番，推荐很快就会准起来。',
        'Pick a preset or bookmark a few shows to shape your picks.',
      ),
    TasteArchetypeKind.revivalist when primary != null && secondary != null =>
      context.tr(
        '最近又翻回$primary了，平时也常看$secondary。',
        'Coming back to $primary, with $secondary on the side.',
      ),
    TasteArchetypeKind.explorer when primary != null => context.tr(
      '除了$primary，最近也挺爱尝鲜。',
      'Enjoying fresh picks alongside $primary.',
    ),
    TasteArchetypeKind.trendsetter when primary != null && secondary != null =>
      context.tr(
        '这段时间点开$primary和$secondary最多。',
        'Lately opening $primary and $secondary most.',
      ),
    TasteArchetypeKind.polymath when primary != null && secondary != null =>
      context.tr(
        '涉猎挺广，$primary、$secondary都会看看。',
        'Wide range — from $primary to $secondary.',
      ),
    _ when primary != null && secondary != null => context.tr(
      '平时爱看$primary，偶尔也会翻到$secondary。',
      'Mostly $primary, with $secondary mixed in.',
    ),
    _ => context.tr(
      '平时收藏和看过的内容都会慢慢影响推荐。',
      'Bookmarks and watches gradually shape your picks.',
    ),
  };
}

({IconData icon, String title, String message, String actionLabel})
tasteGuardrailCopy(BuildContext context, TasteGuardrailKind kind) =>
    switch (kind) {
      TasteGuardrailKind.coldStart => (
        icon: Icons.spa_outlined,
        title: context.tr('挑个口味预设', 'Pick a preset'),
        message: context.tr(
          '选好后推荐会马上按你的口味排序。',
          'Picks will follow your choice right away.',
        ),
        actionLabel: context.tr('去挑题材', 'Pick genres'),
      ),
      TasteGuardrailKind.echoChamber => (
        icon: Icons.air_rounded,
        title: context.tr('最近推得有点重复', 'Picks feel repetitive'),
        message: context.tr(
          '点一下切到「尝鲜」，换点没见过的。',
          'Tap to switch to Fresh for more variety.',
        ),
        actionLabel: context.tr('换换口味', 'Mix it up'),
      ),
      TasteGuardrailKind.browsingFatigue => (
        icon: Icons.refresh_rounded,
        title: context.tr('刷了挺多没点开', 'Skipping a lot lately?'),
        message: context.tr(
          '清掉跳过记录，推些新鲜作品。',
          'Clear recent skips to bring in fresh picks.',
        ),
        actionLabel: context.tr('换一批新风格', 'Refresh'),
      ),
      TasteGuardrailKind.overFiltered => (
        icon: Icons.restore_rounded,
        title: context.tr('少推的标签有点多', 'Many genres set to Less'),
        message: context.tr(
          '恢复之后片单会宽裕不少。',
          'Restoring them opens up more picks.',
        ),
        actionLabel: context.tr('全部恢复', 'Restore all'),
      ),
    };

/// Concise, anonymized summary text for copying or sharing.
String formatTasteShareText(BuildContext context, TastePortrait portrait) {
  final zh = context.isChinese;
  final mix = tasteCompositionSlices(
    context,
    portrait.componentShares,
  ).map((s) => '${s.label} ${s.valueLabel ?? ''}').join(' · ');
  final top = portrait.topicalFacets
      .where((f) => f.stage != FacetLifecycleStage.cooling)
      .take(4)
      .map((f) => f.facet.label(chinese: zh))
      .join(' · ');
  final lines = <String>[
    'Shiori · ${tasteSummaryTitle(context, portrait)}',
    if (top.isNotEmpty) top,
    context.tr('推荐比例：$mix', 'Mix: $mix'),
  ];
  return lines.join('\n');
}
