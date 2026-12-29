import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shiori/core/rules/kazumi_rule.dart';
import 'package:shiori/core/share/shiori_share.dart';
import 'package:shiori/data/sources/source_library.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/services/clipboard_link_service.dart';
import 'package:shiori/ui/widgets/ecosystem_icons.dart';
import 'package:shiori/ui/widgets/shiori_toast.dart';
import 'package:shiori_ui/shiori_ui.dart';

part 'source_match.dart';
part 'source_review.dart';

String _error(BuildContext context, Object error) => error is SourceFailure
    ? error.message(context.appLanguage)
    : context.tr('保存失败，请重试', 'Could not save. Please try again.');

Future<void> _save(
  BuildContext context,
  Future<void> action, {
  String? message,
}) async {
  try {
    await action;
    if (context.mounted) {
      showSuccessToast(
        context,
        message ?? context.tr('已更新播放源顺序', 'Source order updated'),
      );
    }
  } catch (error) {
    if (context.mounted) showErrorToast(context, _error(context, error));
  }
}

Future<void> _enable(
  BuildContext context,
  SourceLibrary library,
  SourceEntry entry,
  bool value,
) => _save(
  context,
  library.setEnabled(entry.id, value),
  message: value
      ? context.tr('已启用 ${entry.name}', 'Enabled ${entry.name}')
      : context.tr('已停用 ${entry.name}', 'Disabled ${entry.name}'),
);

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
            leading: const SourceEcosystemGlyphBadge(),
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

String? _tierBadge(SourceEntry e) =>
    e.recommendedTier != null || e.upstreamTier != null
    ? formatSourceTier(e.effectiveTier)
    : null;

String _uaModeLabel(BuildContext context, SourceUserAgentMode mode) =>
    switch (mode) {
      SourceUserAgentMode.auto => context.tr('自动（默认桌面）', 'Auto (Desktop)'),
      SourceUserAgentMode.desktop => context.tr('桌面 UA', 'Desktop UA'),
      SourceUserAgentMode.mobile => context.tr('移动 UA', 'Mobile UA'),
    };

SourceUserAgentMode _nextUaMode(SourceUserAgentMode current) =>
    switch (current) {
      SourceUserAgentMode.auto => SourceUserAgentMode.desktop,
      SourceUserAgentMode.desktop => SourceUserAgentMode.mobile,
      SourceUserAgentMode.mobile => SourceUserAgentMode.auto,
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
      showSuccessToast(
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

  Future<void> _export(BuildContext context) async {
    await showNouveauGlassBottomSheet<void>(
      context: context,
      title: context.tr('导出配置文件', 'Export configs'),
      titleIcon: Icons.ios_share_rounded,
      child: _ExportSheet(entries: library.entries),
    );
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
      await _save(
        context,
        library.remove(e.id),
        message: context.tr('已移除播放源', 'Playback source removed'),
      );
    }
  }

  void _options(BuildContext host, SourceEntry entry, int index) {
    dismissToast(host);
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
          final tier = _tierBadge(entry);
          final nextUa = _nextUaMode(entry.userAgentMode);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text([?tier, _kind(entry), 'v${entry.version}'].join('  ·  ')),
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
                  action(
                    Icons.devices_rounded,
                    context.tr(
                      'User-Agent：${_uaModeLabel(context, entry.userAgentMode)} → ${_uaModeLabel(context, nextUa)}',
                      'User-Agent: ${_uaModeLabel(context, entry.userAgentMode)} → ${_uaModeLabel(context, nextUa)}',
                    ),
                    () => _save(
                      host,
                      library.setUserAgentMode(entry.id, nextUa),
                      message: host.tr(
                        '已切换至 ${_uaModeLabel(host, nextUa)}',
                        'Switched to ${_uaModeLabel(host, nextUa)}',
                      ),
                    ),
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

  static const int _previewCount = 5;

  void _openAllSources(BuildContext context) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _AllSourcesPage(library: library, onOptions: _options),
      ),
    );
  }

  Widget _buildSourceRow(BuildContext context, SourceEntry e, int i) =>
      PrismListRow(
        keepTrailingInline: true,
        leading: switch (e.format) {
          SourceFormat.api ||
          SourceFormat.xpath => KazumiGlyphBadge(muted: !e.enabled),
          SourceFormat.animeko ||
          SourceFormat.jsonApi => AnimekoGlyphBadge(muted: !e.enabled),
        },
        title: '${i + 1}. ${e.name}',
        subtitle: [
          ?_tierBadge(e),
          e.base.host,
          _kind(e),
          if (e.userAgentMode != SourceUserAgentMode.auto)
            _uaModeLabel(context, e.userAgentMode),
        ].join('  ·  '),
        trailing: Semantics(
          label: e.name,
          child: Switch(
            value: e.enabled,
            onChanged: (value) => _enable(context, library, e, value),
          ),
        ),
        onTap: () => _options(context, e, i),
      );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: library,
    builder: (context, _) {
      final entries = library.entries;
      final previewEntries = entries.take(_previewCount).toList();
      final remaining = entries.length - previewEntries.length;
      final disabledCount = entries.length - library.enabledCount;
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
                  trailing: entries.length > 1
                      ? TextButton(
                          onPressed: () => _save(context, library.sortByTier()),
                          child: Text(context.tr('按等级排序', 'Sort by tier')),
                        )
                      : null,
                ),
                children: [
                  for (final (i, e) in previewEntries.indexed)
                    _buildSourceRow(context, e, i),
                  if (remaining > 0)
                    PrismListRow(
                      key: const ValueKey('sources-manage-all'),
                      leading: const PrismGlyphBadge(
                        icon: Icons.view_list_rounded,
                      ),
                      title: context.tr(
                        '管理全部 ${entries.length} 个播放源',
                        'Manage all ${entries.length} sources',
                      ),
                      subtitle: disabledCount > 0
                          ? context.tr(
                              '还有 $remaining 个未展示 · 已停用 $disabledCount 个，点此搜索与筛选',
                              '$remaining more · $disabledCount disabled. Search & filter',
                            )
                          : context.tr(
                              '还有 $remaining 个未展示，点此搜索、筛选或调序',
                              '$remaining more. Search, filter or reorder',
                            ),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () => _openAllSources(context),
                    ),
                  PrismListRow(
                    leading: const PrismGlyphBadge(
                      icon: Icons.ios_share_rounded,
                    ),
                    title: context.tr('导出配置文件', 'Export configs'),
                    subtitle: context.tr(
                      '按 T0–T6 等级导出 Animeko v2 或 Kazumi JSON',
                      'Export Animeko v2 or Kazumi JSON ranked by tier',
                    ),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => _export(context),
                  ),
                ],
              ),
              _Guide(
                context.tr(
                  '点击站点可测试、切换 UA 或调整优先级。连续观看时，先尝试上一集播成功的线路，并优先跳过 T5/T6 降权线路。',
                  'Tap a site to test it, switch User-Agent, or change its priority. Playback tries the last working line first and defers T5/T6 demoted channels.',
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
                  leading: const KazumiGlyphBadge(),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => _review(context, kazumiDirectory),
                ),
                PrismListRow(
                  title: context.tr('通过 jsDelivr 浏览', 'Browse via jsDelivr'),
                  subtitle: context.tr(
                    '国内网络推荐，无需连接 GitHub，更新可能稍有延迟',
                    'An alternate CDN. Updates may arrive later.',
                  ),
                  leading: const KazumiGlyphBadge(cdn: true),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => _review(context, kazumiCdnDirectory),
                ),
                PrismListRow(
                  title: context.tr('浏览 Animeko 订阅源', 'Browse Animeko sources'),
                  subtitle: context.tr(
                    'creamycake-anime · 国内可直连的分级片源目录',
                    'creamycake-anime · T0–T4 tiered feed',
                  ),
                  leading: const AnimekoGlyphBadge(),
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

class _ExportSheet extends StatefulWidget {
  const _ExportSheet({required this.entries});
  final List<SourceEntry> entries;

  @override
  State<_ExportSheet> createState() => _ExportSheetState();
}

class _ExportSheetState extends State<_ExportSheet> {
  late SourceExportFormat _format = _initialFormat();
  bool _enabledOnly = true;
  bool _sortByTier = true;
  bool _sharing = false;

  SourceExportFormat _initialFormat() {
    final hasAnimeko = widget.entries.any(
      (e) =>
          e.format == SourceFormat.animeko || e.format == SourceFormat.jsonApi,
    );
    return hasAnimeko ? SourceExportFormat.animeko : SourceExportFormat.kazumi;
  }

  SourceExportResult _buildExport() => exportSources(
    widget.entries,
    format: _format,
    enabledOnly: _enabledOnly,
    sortByTier: _sortByTier,
  );

  Future<void> _copy(BuildContext context, SourceExportResult result) async {
    ClipboardLinkDetector.ignoreText(result.json);
    try {
      await Clipboard.setData(ClipboardData(text: result.json));
    } on Exception {
      if (context.mounted) {
        showErrorToast(
          context,
          context.tr('无法复制播放源配置', 'Could not copy the source settings.'),
        );
      }
      return;
    }
    if (!context.mounted) return;
    Navigator.of(context).pop();
    showSuccessToast(
      context,
      context.tr(
        '已复制 ${result.exportedCount} 个源配置到剪贴板',
        'Copied ${result.exportedCount} source(s) to clipboard',
      ),
    );
  }

  Future<void> _shareFile(
    BuildContext context,
    SourceExportResult result,
  ) async {
    if (_sharing) return;
    setState(() => _sharing = true);
    try {
      final dir = await getTemporaryDirectory();
      final file = File(
        '${dir.path}${Platform.pathSeparator}${result.filename}',
      );
      await file.writeAsString(result.json);
      if (!context.mounted) return;
      final outcome = await SharePlus.instance.share(
        ShareParams(
          files: [XFile(file.path, mimeType: 'application/json')],
          sharePositionOrigin: ShioriShare.origin(context),
        ),
      );
      if (!context.mounted) return;
      if (outcome.status == ShareResultStatus.unavailable) {
        await _copy(context, result);
      } else {
        Navigator.of(context).pop();
      }
    } catch (_) {
      if (context.mounted) {
        showErrorToast(
          context,
          context.tr(
            '导出文件失败，请改用复制 JSON',
            'File share failed. Copy JSON instead.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final result = _buildExport();
    final empty = result.isEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            ChoiceChip(
              avatar: const AnimekoGlyphBadge(size: 18),
              label: const Text('Animeko JSON'),
              selected: _format == SourceExportFormat.animeko,
              onSelected: (_) =>
                  setState(() => _format = SourceExportFormat.animeko),
            ),
            ChoiceChip(
              avatar: const KazumiGlyphBadge(size: 18),
              label: const Text('Kazumi JSON'),
              selected: _format == SourceExportFormat.kazumi,
              onSelected: (_) =>
                  setState(() => _format = SourceExportFormat.kazumi),
            ),
          ],
        ),
        const SizedBox(height: 10),
        PrismGroupedCard(
          children: [
            PrismListRow(
              title: context.tr('仅导出已启用源', 'Enabled sources only'),
              trailing: Switch(
                value: _enabledOnly,
                onChanged: (v) => setState(() => _enabledOnly = v),
              ),
              onTap: () => setState(() => _enabledOnly = !_enabledOnly),
            ),
            PrismListRow(
              title: context.tr('按 T0–T6 等级排序', 'Sort by T0–T6 tier'),
              trailing: Switch(
                value: _sortByTier,
                onChanged: (v) => setState(() => _sortByTier = v),
              ),
              onTap: () => setState(() => _sortByTier = !_sortByTier),
            ),
          ],
        ),
        _Guide(
          empty
              ? context.tr(
                  '当前筛选下没有可导出的对应格式规则。请切换格式或关闭「仅导出已启用源」。',
                  'No matching rules in this format. Switch format or include disabled sources.',
                )
              : result.skippedCount > 0
              ? context.tr(
                  '将导出 ${result.exportedCount} 个兼容规则（自动跳过 ${result.skippedCount} 个另一格式规则），不含任何令牌或 Cookie。',
                  'Ready to export ${result.exportedCount} compatible rule(s) (${result.skippedCount} in the other format skipped). No tokens or cookies included.',
                )
              : context.tr(
                  '将导出 ${result.exportedCount} 个规则（${result.filename}），不含任何令牌或 Cookie。',
                  'Ready to export ${result.exportedCount} rule(s) (${result.filename}). No tokens or cookies included.',
                ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: empty ? null : () => _copy(context, result),
                icon: const Icon(Icons.copy_rounded, size: 18),
                label: Text(context.tr('复制 JSON', 'Copy JSON')),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: NouveauVineButton(
                label: context.tr('分享文件', 'Share file'),
                icon: Icons.ios_share_rounded,
                onPressed: empty || _sharing
                    ? null
                    : () => _shareFile(context, result),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

enum _SourceFilter { all, enabled, disabled, animeko, kazumi, topTier }

class _AllSourcesPage extends StatefulWidget {
  const _AllSourcesPage({required this.library, required this.onOptions});

  final SourceLibrary library;
  final void Function(BuildContext context, SourceEntry entry, int index)
  onOptions;

  @override
  State<_AllSourcesPage> createState() => _AllSourcesPageState();
}

class _AllSourcesPageState extends State<_AllSourcesPage> {
  final _search = TextEditingController();
  String _query = '';
  _SourceFilter _filter = _SourceFilter.all;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  bool _matches(SourceEntry e) {
    final filterOk = switch (_filter) {
      _SourceFilter.all => true,
      _SourceFilter.enabled => e.enabled,
      _SourceFilter.disabled => !e.enabled,
      _SourceFilter.animeko =>
        e.format == SourceFormat.animeko || e.format == SourceFormat.jsonApi,
      _SourceFilter.kazumi =>
        e.format == SourceFormat.api || e.format == SourceFormat.xpath,
      _SourceFilter.topTier => e.effectiveTier <= 1,
    };
    if (!filterOk) return false;
    if (_query.isEmpty) return true;
    final tier = _tierBadge(e)?.toLowerCase() ?? '';
    return e.name.toLowerCase().contains(_query) ||
        e.base.host.toLowerCase().contains(_query) ||
        tier.contains(_query) ||
        _kind(e).toLowerCase().contains(_query);
  }

  String _filterLabel(BuildContext context, _SourceFilter f) => switch (f) {
    _SourceFilter.all => context.tr('全部', 'All'),
    _SourceFilter.enabled => context.tr('已启用', 'Enabled'),
    _SourceFilter.disabled => context.tr('已停用', 'Disabled'),
    _SourceFilter.animeko => 'Animeko',
    _SourceFilter.kazumi => 'Kazumi',
    _SourceFilter.topTier => 'T0–T1',
  };

  @override
  Widget build(BuildContext context) {
    final library = widget.library;
    return ListenableBuilder(
      listenable: library,
      builder: (context, _) {
        final entries = library.entries;
        final indexed = [
          for (final (i, e) in entries.indexed)
            if (_matches(e)) (i, e),
        ];

        return _SourcePage(
          title: context.tr(
            '全部播放源 (${library.enabledCount}/${entries.length})',
            'All sources (${library.enabledCount}/${entries.length})',
          ),
          body: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: TextField(
                  key: const ValueKey('all-sources-search'),
                  controller: _search,
                  onChanged: (v) =>
                      setState(() => _query = v.trim().toLowerCase()),
                  decoration: InputDecoration(
                    isDense: true,
                    prefixIcon: const Icon(Icons.search_rounded, size: 20),
                    hintText: context.tr(
                      '搜索名称、域名或等级（如 T0）',
                      'Search name, host or tier (e.g. T0)',
                    ),
                    suffixIcon: _query.isNotEmpty
                        ? IconButton(
                            tooltip: context.tr('清空', 'Clear'),
                            icon: const Icon(Icons.close_rounded, size: 18),
                            onPressed: () {
                              _search.clear();
                              setState(() => _query = '');
                            },
                          )
                        : null,
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            for (final f in _SourceFilter.values) ...[
                              if (f != _SourceFilter.all)
                                const SizedBox(width: 6),
                              NouveauSelectablePill(
                                label: _filterLabel(context, f),
                                selected: _filter == f,
                                onTap: () => setState(() => _filter = f),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                    if (entries.length > 1) ...[
                      const SizedBox(width: 6),
                      IconButton.filledTonal(
                        visualDensity: VisualDensity.compact,
                        tooltip: context.tr('按等级排序', 'Sort by tier'),
                        icon: const Icon(Icons.sort_rounded, size: 20),
                        onPressed: () => _save(context, library.sortByTier()),
                      ),
                    ],
                  ],
                ),
              ),
              Expanded(
                child: indexed.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Text(
                            context.tr('没有匹配的播放源', 'No matching sources'),
                            style: Theme.of(context).textTheme.bodyMedium
                                ?.copyWith(
                                  color: Theme.of(
                                    context,
                                  ).colorScheme.onSurfaceVariant,
                                ),
                          ),
                        ),
                      )
                    : ListView(
                        padding: _padding,
                        children: [
                          PrismGroupedCard(
                            children: [
                              for (final (i, e) in indexed)
                                PrismListRow(
                                  keepTrailingInline: true,
                                  leading: switch (e.format) {
                                    SourceFormat.api || SourceFormat.xpath =>
                                      KazumiGlyphBadge(muted: !e.enabled),
                                    SourceFormat.animeko ||
                                    SourceFormat.jsonApi => AnimekoGlyphBadge(
                                      muted: !e.enabled,
                                    ),
                                  },
                                  title: '${i + 1}. ${e.name}',
                                  subtitle: [
                                    ?_tierBadge(e),
                                    e.base.host,
                                    _kind(e),
                                    if (e.userAgentMode !=
                                        SourceUserAgentMode.auto)
                                      _uaModeLabel(context, e.userAgentMode),
                                  ].join('  ·  '),
                                  trailing: Semantics(
                                    label: e.name,
                                    child: Switch(
                                      value: e.enabled,
                                      onChanged: (value) =>
                                          _enable(context, library, e, value),
                                    ),
                                  ),
                                  onTap: () => widget.onOptions(context, e, i),
                                ),
                            ],
                          ),
                        ],
                      ),
              ),
            ],
          ),
        );
      },
    );
  }
}
