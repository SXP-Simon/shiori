import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:shiori/core/rules/kazumi_rule.dart';
import 'package:shiori/data/sources/source_library.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori_ui/shiori_ui.dart';

part 'source_match.dart';
part 'source_review.dart';

String _error(BuildContext context, Object error) => error is SourceFailure
    ? error.message(context.appLanguage)
    : context.tr('保存失败，请重试', 'Could not save. Please try again.');

void _notice(BuildContext context, String message) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}

Future<void> _save(BuildContext context, Future<void> action) async {
  try {
    await action;
  } catch (error) {
    if (context.mounted) _notice(context, _error(context, error));
  }
}

class SourceSetupCard extends StatelessWidget {
  const SourceSetupCard({
    super.key,
    required this.library,
    this.legacyRules = const [],
  });
  final SourceLibrary library;
  final List<KazumiRule> legacyRules;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: library,
    builder: (context, _) {
      if (library.enabledCount > 0) return const SizedBox.shrink();
      return PrismGroupedCard(
        children: [
          PrismListRow(
            leading: const PrismGlyphBadge(icon: Icons.playlist_add_rounded),
            title: library.entries.isEmpty
                ? context.tr('添加播放源', 'Add playback sources')
                : context.tr('启用播放源', 'Enable playback sources'),
            subtitle: context.tr(
              '选择信任的站点，播放时自动查找可用线路',
              'Choose trusted sites to find playable episodes automatically.',
            ),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => SourceSettingsScreen(
                  library: library,
                  legacyRules: legacyRules,
                ),
              ),
            ),
          ),
        ],
      );
    },
  );
}

class _SourcePage extends StatelessWidget {
  const _SourcePage({required this.title, required this.body, this.footer});
  final String title;
  final Widget body;
  final Widget? footer;

  Widget _panel(Widget child) => Align(
    alignment: Alignment.topCenter,
    heightFactor: 1,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 760),
      child: child,
    ),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Theme.of(context).colorScheme.surface,
    appBar: AppBar(
      backgroundColor: Colors.transparent,
      scrolledUnderElevation: 0,
      title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
    ),
    body: SafeArea(top: false, child: _panel(body)),
    bottomNavigationBar: footer == null
        ? null
        : SafeArea(
            top: false,
            child: _panel(
              Padding(
                padding: const EdgeInsets.all(16),
                child: SizedBox(width: double.infinity, child: footer),
              ),
            ),
          ),
  );
}

class _Guide extends StatelessWidget {
  const _Guide(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
    child: Text(
      text,
      style: Theme.of(context).textTheme.bodySmall?.copyWith(
        color: Theme.of(context).colorScheme.onSurfaceVariant,
        height: 1.55,
      ),
    ),
  );
}

class _LoadingRows extends StatelessWidget {
  const _LoadingRows();
  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: PrismGroupedCard(
      children: [
        for (int i = 0; i < 5; i++)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
            child: Row(
              children: [
                const NouveauStreamingShimmer(
                  width: 28,
                  height: 28,
                  radius: 8,
                  emphasized: true,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      FractionallySizedBox(
                        widthFactor: i.isEven ? .38 : .52,
                        child: const NouveauStreamingShimmer(
                          height: 15,
                          radius: 7,
                        ),
                      ),
                      const SizedBox(height: 8),
                      FractionallySizedBox(
                        widthFactor: i.isEven ? .78 : .65,
                        child: const NouveauStreamingShimmer(
                          height: 12,
                          radius: 6,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
      ],
    ),
  );
}

const _padding = EdgeInsets.fromLTRB(16, 8, 16, 40);

String _kind(SourceEntry e) => switch (e.format) {
  SourceFormat.api => 'Kazumi API',
  SourceFormat.xpath => 'Kazumi XPath',
  SourceFormat.jsonApi => 'Animeko API',
  SourceFormat.animeko =>
    e.data['subjectFormatId'] == 'json-path-indexed'
        ? 'Animeko JSONPath'
        : 'Animeko CSS',
};

class SourceSettingsScreen extends StatelessWidget {
  const SourceSettingsScreen({
    super.key,
    required this.library,
    this.legacyRules = const [],
  });
  final SourceLibrary library;
  final List<KazumiRule> legacyRules;

  Future<void> _review(BuildContext context, String input) async {
    final installed = await Navigator.of(context).push<int>(
      MaterialPageRoute(
        builder: (_) => _SourceReview(library: library, input: input),
      ),
    );
    if (installed != null && context.mounted) {
      _notice(
        context,
        context.tr(
          '已保存 $installed 个播放源',
          installed == 1 ? 'Saved 1 source' : 'Saved $installed sources',
        ),
      );
    }
  }

  Future<void> _paste(BuildContext context) async {
    final raw = await showNouveauGlassBottomSheet<String>(
      context: context,
      title: context.tr('订阅或导入', 'Subscribe or import'),
      titleIcon: Icons.add_link_rounded,
      child: const _Input(),
    );
    if (raw != null && context.mounted) await _review(context, raw);
  }

  Future<void> _remove(BuildContext context, SourceEntry e) async {
    final remove = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.tr('移除 ${e.name}？', 'Remove ${e.name}?')),
        content: Text(
          context.tr(
            '此源的手动匹配也会移除。观看进度和下载将保留。',
            'This also removes its title matches. Watch progress and downloads stay on your device.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(context.tr('取消', 'Cancel')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(
              context.tr('移除', 'Remove'),
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        ],
      ),
    );
    if (remove == true && context.mounted) {
      await _save(context, library.remove(e.id));
    }
  }

  void _options(BuildContext host, SourceEntry entry, int index) {
    ScaffoldMessenger.of(host).hideCurrentSnackBar();
    showNouveauGlassBottomSheet<void>(
      context: host,
      title: entry.name,
      titleIcon: Icons.dns_rounded,
      child: Builder(
        builder: (context) {
          Widget action(IconData icon, String text, VoidCallback callback) =>
              PrismListRow(
                leading: PrismGlyphBadge(icon: icon),
                title: text,
                onTap: () {
                  Navigator.pop(context);
                  if (host.mounted) callback();
                },
              );
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('${_kind(entry)}  ·  v${entry.version}'),
              _Guide(entry.domains.join('  ·  ')),
              if (entry.directory != null)
                SelectableText(
                  entry.directory.toString(),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              const SizedBox(height: 14),
              PrismGroupedCard(
                children: [
                  if (entry.enabled)
                    action(
                      Icons.manage_search_rounded,
                      context.tr('测试搜索与选集', 'Check search and episodes'),
                      () {
                        Navigator.of(host).push(
                          MaterialPageRoute<void>(
                            builder: (_) => SourceMatchScreen(
                              library: library,
                              initialSourceId: entry.id,
                            ),
                          ),
                        );
                      },
                    ),
                  if (index > 0) ...[
                    action(
                      Icons.vertical_align_top_rounded,
                      context.tr('移到最前', 'Move to top'),
                      () => _save(host, library.move(entry.id, 0)),
                    ),
                    if (index > 1)
                      action(
                        Icons.arrow_upward_rounded,
                        context.tr('上移', 'Move up'),
                        () => _save(host, library.move(entry.id, index - 1)),
                      ),
                  ],
                  if (index < library.entries.length - 1)
                    action(
                      Icons.arrow_downward_rounded,
                      context.tr('下移', 'Move down'),
                      () => _save(host, library.move(entry.id, index + 1)),
                    ),
                  action(
                    Icons.delete_outline_rounded,
                    context.tr('移除播放源', 'Remove source'),
                    () => _remove(host, entry),
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: library,
    builder: (context, _) {
      final entries = library.entries;
      final saved = entries.map((e) => e.directory).whereType<Uri>().toSet();
      final legacy = (legacyRules.isEmpty ? library.legacyRules : legacyRules)
          .where((e) => !e.builtIn)
          .toList();
      return _SourcePage(
        title: context.tr('追番动漫源', 'Playback sources'),
        body: ListView(
          padding: _padding,
          children: [
            if (entries.isNotEmpty) ...[
              PrismGroupedCard(
                header: PrismSectionHeader(
                  title: context.tr('自动选源', 'Automatic selection'),
                  icon: Icons.play_circle_outline_rounded,
                  badge: '${library.enabledCount} / ${entries.length}',
                ),
                children: [
                  for (final (i, e) in entries.indexed)
                    PrismListRow(
                      leading: PrismGlyphBadge(
                        icon: Icons.dns_rounded,
                        color: e.enabled
                            ? null
                            : Theme.of(context).colorScheme.outline,
                      ),
                      title: '${i + 1}. ${e.name}',
                      subtitle: '${e.base.host}  ·  ${_kind(e)}',
                      trailing: Semantics(
                        label: e.name,
                        child: Switch(
                          value: e.enabled,
                          onChanged: (value) =>
                              _save(context, library.setEnabled(e.id, value)),
                        ),
                      ),
                      onTap: () => _options(context, e, i),
                    ),
                ],
              ),
              _Guide(
                context.tr(
                  '点击站点可测试或调整优先级。连续观看时，先尝试上一集播成功的线路。',
                  'Tap a site to test it or change its priority. The next episode tries the last working channel first.',
                ),
              ),
              const SizedBox(height: 12),
            ],
            if (saved.isNotEmpty) ...[
              PrismGroupedCard(
                header: PrismSectionHeader(
                  title: context.tr('订阅更新', 'Subscriptions'),
                  icon: Icons.refresh_rounded,
                ),
                children: [
                  for (final location in saved)
                    PrismListRow(
                      title: location.host,
                      subtitle: location.path,
                      trailing: const Icon(Icons.refresh_rounded),
                      onTap: () => _review(context, location.toString()),
                    ),
                ],
              ),
              _Guide(
                context.tr(
                  '点击订阅检查更新。确认后才会替换，保留你的启用状态和顺序。',
                  'Tap a subscription to review changes. Updates keep your order and switches.',
                ),
              ),
              const SizedBox(height: 12),
            ],
            PrismGroupedCard(
              header: PrismSectionHeader(
                title: context.tr('添加播放源', 'Add sources'),
                icon: Icons.playlist_add_rounded,
              ),
              children: [
                PrismListRow(
                  title: context.tr('浏览 KazumiRules', 'Browse KazumiRules'),
                  subtitle: context.tr(
                    '从 GitHub 官方仓库选择规则',
                    'Choose rules from the official GitHub repository',
                  ),
                  leading: const PrismGlyphBadge(
                    icon: Icons.auto_stories_outlined,
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => _review(context, kazumiDirectory),
                ),
                PrismListRow(
                  title: context.tr('通过 jsDelivr 浏览', 'Browse via jsDelivr'),
                  subtitle: context.tr(
                    '国内网络推荐，无需连接 GitHub，更新可能稍有延迟',
                    'An alternate CDN. Updates may arrive later.',
                  ),
                  leading: const PrismGlyphBadge(icon: Icons.cloud_outlined),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => _review(context, kazumiCdnDirectory),
                ),
                PrismListRow(
                  title: context.tr('浏览 Animeko 订阅源', 'Browse Animeko sources'),
                  subtitle: context.tr(
                    'creamycake-anime · 国内可直连的分级片源目录',
                    'creamycake-anime · T0–T4 tiered feed',
                  ),
                  leading: const PrismGlyphBadge(icon: Icons.layers_outlined),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => _review(context, animekoSubsDirectory),
                ),
                PrismListRow(
                  title: context.tr('粘贴订阅链接或 JSON', 'Paste URL or JSON'),
                  subtitle: 'Kazumi · Animeko web-selector / json-api',
                  leading: const PrismGlyphBadge(icon: Icons.add_link_rounded),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => _paste(context),
                ),
                if (legacy.isNotEmpty)
                  PrismListRow(
                    title: context.tr('从已有规则中选择', 'Choose existing rules'),
                    subtitle: context.tr(
                      '复制自定义规则，保留原设置',
                      'Copy custom rules without changing the originals.',
                    ),
                    leading: const PrismGlyphBadge(icon: Icons.copy_rounded),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => _review(
                      context,
                      jsonEncode(legacy.map((e) => e.toJson()).toList()),
                    ),
                  ),
              ],
            ),
            _Guide(
              context.tr(
                '仅添加你信任且有权使用的站点。Shiori 在本机解析公开的 HTTPS 页面，支持部分 Kazumi 和 Animeko 规则。播放时若找不到直链，支持的设备会尝试用系统网页组件加载该集，可能运行站点脚本。不支持 BT、登录或验证码。',
                'Only add trusted sites you may use. Shiori reads public HTTPS pages using compatible Kazumi and Animeko rules. If no direct stream is found during playback, supported devices may run the episode page’s scripts in a web view. Torrents, sign-in and verification are unsupported.',
              ),
            ),
          ],
        ),
      );
    },
  );
}

class _Input extends StatefulWidget {
  const _Input();
  @override
  State<_Input> createState() => _InputState();
}

class _InputState extends State<_Input> {
  final _value = TextEditingController();

  @override
  void dispose() {
    _value.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    children: [
      _Guide(
        context.tr(
          '支持公开 HTTPS 订阅、GitHub 仓库、单条规则或 JSON 列表。请勿粘贴密码、令牌或私有链接。',
          'Use a public HTTPS feed, GitHub repository, one rule or a JSON list. Do not paste tokens, passwords or private links.',
        ),
      ),
      TextField(
        controller: _value,
        minLines: 3,
        maxLines: 6,
        autocorrect: false,
        enableSuggestions: false,
        keyboardType: TextInputType.multiline,
        decoration: InputDecoration(
          hintText: 'https://…/index.json',
          labelText: context.tr('链接或 JSON', 'URL or JSON'),
        ),
      ),
      const SizedBox(height: 14),
      ValueListenableBuilder(
        valueListenable: _value,
        builder: (context, value, _) => NouveauVineButton(
          label: context.tr('检查规则', 'Review rules'),
          onPressed: value.text.trim().isEmpty
              ? null
              : () => Navigator.pop(context, value.text.trim()),
        ),
      ),
    ],
  );
}
