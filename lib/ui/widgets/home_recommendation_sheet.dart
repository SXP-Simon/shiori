import 'package:flutter/material.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/services/home_recommendations.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/screens/home_taste_screen.dart';
import 'package:shiori/ui/widgets/home_taste_copy.dart';
import 'package:shiori/ui/widgets/shiori_toast.dart';
import 'package:shiori_recommend/shiori_recommend.dart';
import 'package:shiori_ui/shiori_ui.dart';

/// Compact quick-settings sheet opened from the Home feed header or by
/// long-pressing, right-clicking, or pressing Shift+F10 on a recommended card.
Future<void> showHomeRecommendationSheet(
  BuildContext context,
  AppController app, {
  String? id,
  String? title,
  HomeCandidate? candidate,
  ScoreBreakdown? breakdown,
  TastePortrait? Function()? portraitBuilder,
}) async {
  final outerNavigator = Navigator.of(context);
  var saving = false;

  await showNouveauGlassBottomSheet<void>(
    context: context,
    title: context.tr('推荐偏好', 'Recommendation preferences'),
    titleIcon: Icons.tune_rounded,
    child: StatefulBuilder(
      builder: (sheet, refresh) {
        Future<void> save(
          Future<void> Function() action, {
          bool close = false,
          required String confirmation,
        }) async {
          if (saving) return;
          refresh(() => saving = true);
          try {
            await action();
            if (!sheet.mounted || ModalRoute.of(sheet)?.isCurrent == false) {
              return;
            }
            if (close) {
              showSuccessToast(sheet, confirmation);
              Navigator.of(sheet).pop();
              return;
            }
            showSuccessToast(sheet, confirmation);
          } catch (_) {
            if (sheet.mounted && ModalRoute.of(sheet)?.isCurrent != false) {
              showErrorToast(
                sheet,
                sheet.tr(
                  '未能保存偏好，请重试',
                  'Could not save preferences. Please retry.',
                ),
              );
            }
          } finally {
            if (sheet.mounted) refresh(() => saving = false);
          }
        }

        final hidden = app.hiddenRecommendations.length;
        final portrait = portraitBuilder?.call();
        final zh = sheet.isChinese;
        final text = Theme.of(sheet).textTheme;
        final scheme = sheet.nouveau.scheme;

        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (id != null && title != null) ...[
              Text(
                title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: text.titleMedium,
              ),
              // Keep "Not interested" as the first focusable control for
              // Shift+F10 -> Tab -> Enter keyboard dismissal.
              PrismListRow(
                padding: const EdgeInsets.symmetric(vertical: 12),
                leading: const PrismGlyphBadge(
                  icon: Icons.visibility_off_outlined,
                ),
                title: sheet.tr('不感兴趣', 'Not interested'),
                subtitle: sheet.tr(
                  '从推荐中隐藏，仍可在搜索和榜单中找到',
                  'Hide from recommendations. Search and charts stay the same.',
                ),
                onTap: saving
                    ? null
                    : () => save(
                        () => app.hideRecommendation(
                          id,
                          facets: candidate?.facets ?? const {},
                        ),
                        close: true,
                        confirmation: sheet.tr(
                          '已从推荐中隐藏',
                          'Hidden from recommendations',
                        ),
                      ),
              ),
              if (candidate != null &&
                  breakdown != null &&
                  app.personalizeHome) ...[
                const SizedBox(height: 2),
                Text(
                  tasteReasonSummary(sheet, breakdown.reasonKind),
                  style: text.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                if (breakdown.matchedFacets.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final facet in breakdown.matchedFacets)
                        NouveauTokenPill(label: facet.facet.label(chinese: zh)),
                    ],
                  ),
                ],
                const SizedBox(height: 12),
              ],
              const NouveauDivider(),
            ],
            NouveauSwitchTile(
              contentPadding: EdgeInsets.zero,
              title: Text(sheet.tr('个性化推荐', 'Personalized picks')),
              value: app.personalizeHome,
              onChanged: saving
                  ? null
                  : (value) => save(
                      () => app.setPersonalizeHome(value),
                      confirmation: value
                          ? sheet.tr('已开启个性化推荐', 'Personalized picks enabled')
                          : sheet.tr(
                              '推荐将不再参考个人记录',
                              'Picks will no longer use your activity',
                            ),
                    ),
            ),
            Text(
              app.personalizeHome
                  ? sheet.tr(
                      '根据观看、收藏和口味预设排序。',
                      'Ranks picks by watches, bookmarks, and presets.',
                    )
                  : sheet.tr(
                      '只按当季热度和评分排序。',
                      'Ranks picks by season popularity and ratings.',
                    ),
              style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
            ),
            if (hidden > 0)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: NouveauButton(
                  variant: NouveauButtonVariant.text,
                  onPressed: saving
                      ? null
                      : () => save(
                          app.restoreRecommendations,
                          confirmation: sheet.tr(
                            '已恢复 $hidden 部作品的推荐资格',
                            '$hidden hidden titles can appear again',
                          ),
                        ),
                  icon: const Icon(Icons.restore_rounded),
                  label: Text(
                    sheet.tr(
                      '恢复 $hidden 部已隐藏的作品',
                      'Restore hidden titles ($hidden)',
                    ),
                  ),
                ),
              ),
            if (app.personalizeHome && portrait != null) ...[
              const SizedBox(height: 20),
              Text(sheet.tr('口味预设', 'Presets'), style: text.groupHeading),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final preset in AnimeTaxonomy.presets)
                    NouveauChip.choice(
                      size: NouveauControlSize.compact,
                      label: Text(tastePresetLabel(sheet, preset.kind)),
                      selected: portrait.activePresets.contains(preset.kind),
                      onSelected: saving
                          ? null
                          : (_) {
                              final label = tastePresetLabel(
                                sheet,
                                preset.kind,
                              );
                              final active = portrait.activePresets.contains(
                                preset.kind,
                              );
                              save(
                                () => app.toggleTastePreset(preset),
                                confirmation: active
                                    ? sheet.tr('已取消「$label」', 'Removed $label')
                                    : sheet.tr('已选中「$label」', 'Added $label'),
                              );
                            },
                    ),
                ],
              ),
              const SizedBox(height: 20),
              Text(sheet.tr('推荐节奏', 'Pacing'), style: text.groupHeading),
              const SizedBox(height: 10),
              PrismSegmentedPill<RecommendationFlavor>(
                compact: true,
                adaptToWidth: true,
                enabled: !saving,
                selected: app.recommendationFlavor,
                options: [
                  for (final flavor in RecommendationFlavor.values)
                    PillOption(
                      value: flavor,
                      label: tasteFlavorLabel(sheet, flavor),
                    ),
                ],
                onChanged: (flavor) => save(
                  () => app.setRecommendationFlavor(flavor),
                  confirmation: sheet.tr(
                    '已切到「${tasteFlavorLabel(sheet, flavor)}」',
                    'Switched to ${tasteFlavorLabel(sheet, flavor)}',
                  ),
                ),
              ),
              const SizedBox(height: 16),
              const NouveauDivider(),
              PrismListRow(
                padding: const EdgeInsets.symmetric(vertical: 12),
                leading: const PrismGlyphBadge(icon: Icons.tune_rounded),
                title: sheet.tr('追番口味', 'Watching taste'),
                subtitle: portrait.topicalFacets.isEmpty
                    ? sheet.tr(
                        '挑题材、看推荐比例、分享海报',
                        'Pick genres, view mix, share poster',
                      )
                    : tasteSummaryTitle(sheet, portrait),
                trailing: const Icon(Icons.chevron_right_rounded, size: 18),
                onTap: saving || portraitBuilder == null
                    ? null
                    : () {
                        Navigator.of(sheet).pop();
                        outerNavigator.push(
                          MaterialPageRoute<void>(
                            builder: (_) => HomeTasteScreen(
                              controller: app,
                              portraitBuilder: () =>
                                  portraitBuilder() ?? portrait,
                            ),
                          ),
                        );
                      },
              ),
            ],
          ],
        );
      },
    ),
  );
}
