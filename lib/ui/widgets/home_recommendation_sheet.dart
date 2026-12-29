import 'package:flutter/material.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/widgets/shiori_toast.dart';
import 'package:shiori_ui/shiori_ui.dart';

/// Open from the feed header, or from a poster to dismiss that title.
Future<void> showHomeRecommendationSheet(
  BuildContext context,
  AppController app, {
  String? id,
  String? title,
}) async {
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
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (id != null && title != null) ...[
              Text(
                title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(sheet).textTheme.titleMedium,
              ),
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
                        () => app.hideRecommendation(id),
                        close: true,
                        confirmation: sheet.tr(
                          '已从推荐中隐藏',
                          'Hidden from recommendations',
                        ),
                      ),
              ),
              const Divider(),
            ],
            Material(
              type: MaterialType.transparency,
              child: SwitchListTile.adaptive(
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
            ),
            Text(
              app.personalizeHome
                  ? sheet.tr(
                      '在本机参考观看记录、书签和追番偏好。喜欢的题材会靠前，也会穿插不常看的作品。',
                      'Shiori ranks shows on this device using your history, bookmarks and list preferences. Familiar genres are mixed with new ones.',
                    )
                  : sheet.tr(
                      '只参考当季片单、热度和评分，随机穿插不同题材。',
                      'Picks use the season, popularity and ratings, with a random mix of genres.',
                    ),
            ),
            const SizedBox(height: 12),
            if (id == null)
              Text(
                sheet.tr(
                  '长按或右键点击推荐海报，选择「不感兴趣」即可隐藏。',
                  'Press and hold or right-click a recommended poster to hide it.',
                ),
                style: Theme.of(sheet).textTheme.bodySmall,
              ),
            if (hidden > 0)
              NouveauButton(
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
          ],
        );
      },
    ),
  );
}
