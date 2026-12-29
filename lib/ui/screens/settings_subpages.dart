import 'package:flutter/material.dart';
import 'package:shiori_ui/shiori_ui.dart';
import 'package:shiori/ui/widgets/shiori_toast.dart';

import 'package:shiori/core/rules/kazumi_rule.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/player/player_input_settings.dart';
import 'package:shiori/ui/widgets/app_update_card.dart';
import 'package:shiori/ui/widgets/download_actions.dart';

/// Dedicated sub-page for playback defaults & offline storage management.
class PlaybackStorageSettingsScreen extends StatelessWidget {
  const PlaybackStorageSettingsScreen({super.key, required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        controller,
        controller.downloads.libraryChanges,
      ]),
      builder: (context, _) {
        final scheme = Theme.of(context).colorScheme;
        final complete = controller.downloads.completedCount;
        final active = controller.downloads.activeCount;
        final size = controller.downloads.formattedTotalSize;
        return Scaffold(
          backgroundColor: scheme.surface,
          appBar: AppBar(
            backgroundColor: Colors.transparent,
            elevation: 0,
            scrolledUnderElevation: 0,
            title: Text(context.tr('播放与缓存', 'Playback & downloads')),
          ),
          body: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: ListView(
                physics: const BouncingScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 48),
                children: [
                  PrismGroupedCard(
                    children: [
                      PrismListRow(
                        leading: const PrismGlyphBadge(
                          icon: Icons.tune_rounded,
                        ),
                        title: context.tr('快捷键与手势', 'Shortcuts & gestures'),
                        subtitle: context.tr(
                          '原生播放器的按键、双击和长按操作',
                          'Keyboard, double taps and holds in the native player',
                        ),
                        trailing: const Icon(
                          Icons.chevron_right_rounded,
                          size: 18,
                        ),
                        onTap: () =>
                            showPlayerInputSettings(context, controller.store),
                      ),
                    ],
                  ),
                  const SizedBox(height: 20),
                  if (controller.isMainland)
                    PrismGroupedCard(
                      header: PrismSectionHeader(
                        title: context.tr('大陆追番播放', 'Mainland playback'),
                        icon: Icons.play_circle_outline_rounded,
                      ),
                      children: [
                        PrismListRow(
                          leading: const PrismGlyphBadge(
                            icon: Icons.subtitles_outlined,
                          ),
                          title: context.tr(
                            '音轨、字幕与番名',
                            'Audio, captions & titles',
                          ),
                          subtitle: context.tr(
                            '原声与中文字幕由所选聚合片源决定，番名跟随 Bangumi 中文优先显示',
                            'Audio, subtitles and titles follow Bangumi and your subscribed sources',
                          ),
                        ),
                      ],
                    )
                  else
                    PrismGroupedCard(
                      header: PrismSectionHeader(
                        title: context.tr('语言与音轨', 'Titles & audio'),
                        icon: Icons.play_circle_outline_rounded,
                      ),
                      children: [
                        PrismListRow(
                          leading: const PrismGlyphBadge(
                            icon: Icons.headphones_rounded,
                          ),
                          title: context.tr('默认音轨', 'Default audio'),
                          subtitle: context.tr(
                            '优先加载原声字幕或英语配音',
                            'Subtitled or dubbed in English',
                          ),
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
                          leading: const PrismGlyphBadge(
                            icon: Icons.translate_rounded,
                          ),
                          title: context.tr('标题语言', 'Title language'),
                          subtitle: context.tr(
                            '英文译名 / 日语罗马音',
                            'English or romanized Japanese',
                          ),
                          trailing: PrismSegmentedPill<TitleLanguage>(
                            compact: true,
                            selected: controller.titleLanguage,
                            onChanged: controller.setTitleLanguage,
                            options: [
                              const PillOption(
                                value: TitleLanguage.en,
                                label: 'EN',
                              ),
                              PillOption(
                                value: TitleLanguage.jp,
                                label: context.tr('日本語', 'Romaji'),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  const SizedBox(height: 20),
                  PrismGroupedCard(
                    header: PrismSectionHeader(
                      title: context.tr('离线缓存空间', 'Offline storage'),
                      icon: Icons.download_for_offline_rounded,
                    ),
                    children: [
                      PrismListRow(
                        leading: const PrismGlyphBadge(
                          icon: Icons.folder_zip_rounded,
                        ),
                        title: context.tr('已缓存剧集', 'Downloaded episodes'),
                        subtitle: context.tr(
                          '$complete 集已完成 · $active 集进行中 · 共 $size',
                          '$complete saved · $active in progress · $size',
                        ),
                        trailing: controller.downloads.totalCount == 0
                            ? null
                            : NouveauButton(
                                variant: NouveauButtonVariant.text,
                                onPressed: () =>
                                    confirmRemoveDownloads(context, controller),
                                label: Text(
                                  context.tr('清空', 'Clear all'),
                                  style: TextStyle(color: scheme.error),
                                ),
                              ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Dedicated sub-page for KazumiRules rule source management.
class RuleSourcesSettingsScreen extends StatelessWidget {
  const RuleSourcesSettingsScreen({
    super.key,
    required this.controller,
    required this.onOpenRuleSheet,
  });

  final AppController controller;
  final void Function({KazumiRule? existing}) onOpenRuleSheet;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final palette = context.nouveau;
        final scheme = palette.scheme;
        final textTheme = Theme.of(context).textTheme;

        return Scaffold(
          backgroundColor: scheme.surface,
          appBar: AppBar(
            backgroundColor: Colors.transparent,
            elevation: 0,
            scrolledUnderElevation: 0,
            title: Text(context.tr('英配动漫源', 'English anime sources')),
            actions: [
              Padding(
                padding: const EdgeInsets.only(right: 12),
                child: NouveauTheaterPrimaryPill(
                  label: context.tr('+ 导入规则', '+ Import'),
                  onTap: () => onOpenRuleSheet(),
                ),
              ),
            ],
          ),
          body: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: ListView(
                physics: const BouncingScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 48),
                children: [
                  PrismGroupedCard(
                    header: PrismSectionHeader(
                      title: context.tr('已加载规则源', 'Available rules'),
                      icon: Icons.extension_rounded,
                      badge: '${controller.rules.length}',
                    ),
                    children: [
                      for (var i = 0; i < controller.rules.length; i++)
                        _RuleEntryRow(
                          rule: controller.rules[i],
                          active: i == controller.activeRuleIndex,
                          palette: palette,
                          textTheme: textTheme,
                          onTap: () {
                            controller.selectRule(i);
                            onOpenRuleSheet(existing: controller.rules[i]);
                          },
                          onDelete: controller.rules[i].builtIn
                              ? null
                              : () => reportAction(
                                  context,
                                  () => controller.removeCustomRule(
                                    controller.rules[i].name,
                                  ),
                                  success: context.tr(
                                    '已移除规则源',
                                    'Source rule removed',
                                  ),
                                  failure: context.tr(
                                    '未能移除规则源',
                                    'Could not remove this source.',
                                  ),
                                ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _RuleEntryRow extends StatelessWidget {
  const _RuleEntryRow({
    required this.rule,
    required this.active,
    required this.palette,
    required this.textTheme,
    required this.onTap,
    this.onDelete,
  });

  final KazumiRule rule;
  final bool active;
  final NouveauPalette palette;
  final TextTheme textTheme;
  final VoidCallback onTap;
  final VoidCallback? onDelete;

  String get _cleanDomain {
    final uri = Uri.tryParse(rule.baseURL);
    return (uri != null && uri.host.isNotEmpty) ? uri.host : rule.baseURL;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = palette.scheme;
    return PrismListRow(
      onTap: onTap,
      leading: PrismGlyphBadge(
        icon: rule.builtIn
            ? Icons.auto_awesome_rounded
            : Icons.extension_rounded,
        color: scheme.primary,
      ),
      title: rule.name,
      subtitle: '$_cleanDomain · v${rule.version}',
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          NouveauFactPill(
            label: active ? context.tr('当前启用', 'Active') : 'XPath',
          ),
          if (onDelete != null) ...[
            const SizedBox(width: 4),
            NouveauIconButton(
              tooltip: context.tr('删除规则', 'Delete rule'),
              onPressed: onDelete,
              icon: Icon(
                Icons.delete_outline_rounded,
                size: 18,
                color: scheme.error,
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

/// Dedicated sub-page for version info, changelog, and release updates.
class AppUpdatesSettingsScreen extends StatelessWidget {
  const AppUpdatesSettingsScreen({super.key, required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      backgroundColor: scheme.surface,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        title: Text(context.tr('版本与更新', 'App updates')),
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: ListView(
            physics: const BouncingScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 48),
            children: [
              AppUpdateCard(controller: controller.updates),
              NouveauButton(
                variant: NouveauButtonVariant.text,
                onPressed: () => showLicensePage(
                  context: context,
                  applicationName: 'Shiori',
                ),
                icon: const Icon(Icons.description_outlined),
                label: Text(context.tr('开源许可', 'Open-source licenses')),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
