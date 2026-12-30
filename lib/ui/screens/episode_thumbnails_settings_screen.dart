import 'package:flutter/material.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/data/episode_thumbnails.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/widgets/shiori_toast.dart';

/// Concise summary text for the current episode still configuration.
String episodeThumbnailSettingsSummary(
  BuildContext context,
  EpisodeThumbnailSettings settings,
) {
  if (!settings.enabled) return context.tr('已关闭', 'Off');
  return switch (settings.provider) {
    EpisodeThumbnailProvider.none => context.tr('仅 AniList', 'AniList only'),
    EpisodeThumbnailProvider.aniZip => context.tr(
      'AniList 优先 · AniZip 补充',
      'AniList first · AniZip fallback',
    ),
    EpisodeThumbnailProvider.tmdb =>
      settings.hasTmdbKey
          ? context.tr(
              'AniList 优先 · TMDB 补充',
              'AniList first · TMDB fallback',
            )
          : context.tr(
              'TMDB 未填写密钥（仅 AniList）',
              'TMDB key missing (AniList only)',
            ),
  };
}

/// Settings sub-page allowing users to disable episode stills or choose the
/// fallback provider queried after AniList `streamingEpisodes`.
class EpisodeThumbnailsSettingsScreen extends StatefulWidget {
  const EpisodeThumbnailsSettingsScreen({
    super.key,
    required this.controller,
  });

  final AppController controller;

  @override
  State<EpisodeThumbnailsSettingsScreen> createState() =>
      _EpisodeThumbnailsSettingsScreenState();
}

class _EpisodeThumbnailsSettingsScreenState
    extends State<EpisodeThumbnailsSettingsScreen> {
  late final TextEditingController _tmdbController;
  bool _testing = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _tmdbController = TextEditingController(
      text: widget.controller.episodeThumbnailSettings.tmdbApiKey,
    );
  }

  @override
  void dispose() {
    _tmdbController.dispose();
    super.dispose();
  }

  Future<void> _update(EpisodeThumbnailSettings next) async {
    await widget.controller.setEpisodeThumbnailSettings(next);
  }

  Future<void> _saveTmdbKey() async {
    if (_saving || _testing) return;
    setState(() => _saving = true);
    try {
      final key = _tmdbController.text.trim();
      final next = widget.controller.episodeThumbnailSettings.copyWith(
        tmdbApiKey: key,
      );
      await _update(next);
      if (!mounted) return;
      showToast(
        context,
        key.isEmpty
            ? context.tr('已清除 TMDB 密钥', 'TMDB key cleared')
            : context.tr('已保存 TMDB 密钥', 'TMDB key saved'),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _testTmdbKey() async {
    if (_testing || _saving) return;
    final key = _tmdbController.text.trim();
    if (key.isEmpty) {
      showErrorToast(
        context,
        context.tr('请先填写 TMDB 密钥', 'Enter a TMDB key first'),
      );
      return;
    }
    setState(() => _testing = true);
    try {
      final ok = await EpisodeThumbnailService.shared.testTmdbKey(key);
      if (!mounted) return;
      if (ok) {
        showToast(context, context.tr('TMDB 连接正常', 'TMDB key verified'));
      } else {
        showErrorToast(
          context,
          context.tr(
            'TMDB 校验失败，请检查密钥或网络',
            'Could not verify TMDB key. Check the key or network.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final settings = widget.controller.episodeThumbnailSettings;
        final scheme = context.nouveau.scheme;
        final textTheme = Theme.of(context).textTheme;
        final busy = _testing || _saving;

        return NouveauPage.settings(
          appBar: NouveauAppBar(
            title: Text(context.tr('剧集剧照', 'Episode stills')),
          ),
          body: ListView(
            physics: const BouncingScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 48),
            children: [
              PrismGroupedCard(
                children: [
                  PrismListRow(
                    leading: const PrismGlyphBadge(
                      icon: Icons.photo_library_outlined,
                    ),
                    title: context.tr('显示剧集剧照', 'Show episode stills'),
                    subtitle: context.tr(
                      '开启时优先读取 AniList，关闭后不再请求剧照',
                      'Queries AniList first; turn off to skip all still requests',
                    ),
                    trailing: NouveauSwitch(
                      value: settings.enabled,
                      onChanged: (value) =>
                          _update(settings.copyWith(enabled: value)),
                    ),
                    onTap: () =>
                        _update(settings.copyWith(enabled: !settings.enabled)),
                  ),
                ],
              ),
              if (settings.enabled) ...[
                const SizedBox(height: 20),
                PrismGroupedCard(
                  header: PrismSectionHeader(
                    title: context.tr('第三方补充源', 'Fallback provider'),
                    icon: Icons.cloud_outlined,
                  ),
                  children: [
                    _providerRow(
                      settings: settings,
                      value: EpisodeThumbnailProvider.none,
                      icon: Icons.block_rounded,
                      title: context.tr('仅 AniList', 'AniList only'),
                      subtitle: context.tr(
                        '只使用 AniList 流媒体剧照，不连接第三方服务',
                        'Uses AniList streaming episodes only',
                      ),
                    ),
                    _providerRow(
                      settings: settings,
                      value: EpisodeThumbnailProvider.aniZip,
                      icon: Icons.public_rounded,
                      title: context.tr('AniZip 社区映射', 'AniZip community'),
                      subtitle: context.tr(
                        '免密钥，AniList 缺失时用 api.ani.zip 补充（非官方社区服务）',
                        'No key required; unofficial community fallback via api.ani.zip',
                      ),
                    ),
                    _providerRow(
                      settings: settings,
                      value: EpisodeThumbnailProvider.tmdb,
                      icon: Icons.movie_filter_outlined,
                      title: 'TMDB',
                      subtitle: context.tr(
                        'AniList 缺失时使用自备 TMDB API 密钥补充剧照',
                        'Use your own TMDB API key when AniList stills are missing',
                      ),
                    ),
                  ],
                ),
                if (settings.provider == EpisodeThumbnailProvider.tmdb) ...[
                  const SizedBox(height: 20),
                  PrismGroupedCard(
                    header: PrismSectionHeader(
                      title: context.tr('TMDB 密钥', 'TMDB credentials'),
                      icon: Icons.key_outlined,
                    ),
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            NouveauTextField(
                              controller: _tmdbController,
                              sensitive: true,
                              label: context.tr(
                                'API Key 或 Read Access Token',
                                'API key or Read Access Token',
                              ),
                              hint: context.tr(
                                '支持 TMDB v3 密钥或 v4 Bearer Token',
                                'Supports TMDB v3 key or v4 Bearer token',
                              ),
                            ),
                            const SizedBox(height: 12),
                            Wrap(
                              spacing: 10,
                              runSpacing: 8,
                              children: [
                                NouveauButton(
                                  onPressed: busy ? null : _saveTmdbKey,
                                  icon: const Icon(Icons.save_outlined),
                                  label: Text(context.tr('保存', 'Save')),
                                ),
                                NouveauButton(
                                  variant: NouveauButtonVariant.outlined,
                                  onPressed: busy ? null : _testTmdbKey,
                                  icon: const Icon(Icons.verified_outlined),
                                  label: Text(
                                    _testing
                                        ? context.tr('测试中…', 'Testing…')
                                        : context.tr('测试连接', 'Test'),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            Text(
                              context.tr(
                                '密钥仅保存在本机，仅在补充剧照时发送给 api.themoviedb.org。',
                                'Stored locally on device and sent only to api.themoviedb.org.',
                              ),
                              style: textTheme.bodySmall?.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _providerRow({
    required EpisodeThumbnailSettings settings,
    required EpisodeThumbnailProvider value,
    required IconData icon,
    required String title,
    required String subtitle,
  }) {
    final selected = settings.provider == value;
    final palette = context.nouveau;
    return Semantics(
      selected: selected,
      child: PrismListRow(
        leading: PrismGlyphBadge(
          icon: icon,
          color: selected ? palette.accentInk : palette.scheme.onSurfaceVariant,
        ),
        title: title,
        subtitle: subtitle,
        trailing: Icon(
          selected
              ? Icons.check_circle_rounded
              : Icons.radio_button_unchecked_rounded,
          size: 20,
          color: selected ? palette.accentInk : palette.scheme.onSurfaceVariant,
        ),
        onTap: () => _update(settings.copyWith(provider: value)),
      ),
    );
  }
}
