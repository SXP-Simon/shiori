import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shiori/core/rules/kazumi_rule.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/services/watch_network.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/bangumi/hub.dart';
import 'package:shiori/ui/screens/anilist_screen.dart';
import 'package:shiori/ui/screens/settings_subpages.dart'
    show RuleSourcesSettingsScreen;
import 'package:shiori/ui/sources/source_settings.dart';
import 'package:shiori/ui/widgets/anilist_icon.dart';
import 'package:shiori/ui/widgets/ecosystem_icons.dart';
import 'package:shiori/ui/widgets/shiori_toast.dart';
import 'package:shiori_ui/shiori_ui.dart';

String modeName(BuildContext context, AppController app) => app.isMainland
    ? context.tr('大陆追番', 'Mainland')
    : context.tr('英配动漫', 'English catalog');

String trackingName(AppController app) =>
    app.useBangumi ? 'Bangumi' : 'AniList';

Future<void> openSources(BuildContext context, AppController app) =>
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            SourceSettingsScreen(library: app.sources, legacyRules: app.rules),
      ),
    );

Future<void> openConnections(BuildContext context, AppController app) =>
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ConnectionSettings(controller: app),
      ),
    );

Future<void> showViewingPreferences(
  BuildContext context,
  AppController app,
) async {
  await showModalBottomSheet<void>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    showDragHandle: true,
    constraints: const BoxConstraints(maxWidth: 560),
    builder: (_) => _ViewingPicker(app: app),
  );
}

/// First-install prompt letting new users pick between Mainland China
/// (Bangumi + local playback sources) and English catalog (9anime + AniList/Bangumi).
Future<void> showFirstLaunchModeDialog(
  BuildContext context,
  AppController app,
) async {
  final saved = await showDialog<bool>(
    context: context,
    barrierDismissible: true,
    builder: (_) => _FirstLaunchModeDialog(app: app),
  );
  if (saved != true && app.needsViewingModeSelection) {
    try {
      await app.setViewingMode(app.viewingMode, tracker: app.englishTracker);
    } catch (_) {
      // Do not block startup if persistence fails on dismissal.
    }
  }
}

/// The same control is used in the phone header and the desktop rail.
class ViewingBrand extends StatelessWidget {
  const ViewingBrand({super.key, required this.controller});
  final AppController controller;
  @override
  Widget build(BuildContext context) {
    final label =
        '${context.tr('切换追番模式', 'Switch viewing mode')} · ${modeName(context, controller)}';
    return Tooltip(
      message: label,
      child: Semantics(
        button: true,
        label: label,
        child: InkWell(
          borderRadius: BorderRadius.circular(22),
          onTap: () => showViewingPreferences(context, controller),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: ShioriWordmark(),
                ),
              ),
              Icon(
                Icons.expand_more_rounded,
                size: 20,
                color: Theme.of(context).colorScheme.primary,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class ViewingRow extends StatelessWidget {
  const ViewingRow({super.key, required this.controller});
  final AppController controller;
  @override
  Widget build(BuildContext context) => PrismListRow(
    onTap: () => showViewingPreferences(context, controller),
    leading: const PrismGlyphBadge(icon: Icons.swap_horiz_rounded),
    title: context.tr('追番模式', 'Viewing mode'),
    subtitle: '${modeName(context, controller)} · ${trackingName(controller)}',
    trailing: const Icon(Icons.chevron_right_rounded, size: 18),
  );
}

class ServicesCard extends StatelessWidget {
  const ServicesCard({
    super.key,
    required this.controller,
    this.onOpenRuleSheet,
  });
  final AppController controller;
  final void Function({KazumiRule? existing})? onOpenRuleSheet;

  @override
  Widget build(BuildContext context) {
    final app = controller;
    const next = Icon(Icons.chevron_right_rounded, size: 18);
    return ListenableBuilder(
      listenable: Listenable.merge([app, app.sources, app.bangumi]),
      builder: (context, _) {
        final viewer = app.bangumi.viewer;
        final user = app.anilistUser;
        return PrismGroupedCard(
          header: PrismSectionHeader(
            title: context.tr('追番与生态', 'Watching & ecosystem'),
            icon: Icons.local_florist_outlined,
          ),
          children: [
            ViewingRow(controller: app),
            if (app.useBangumi)
              PrismListRow(
                leading: viewer != null && viewer.avatarUrl.isNotEmpty
                    ? ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: SizedBox(
                          width: 38,
                          height: 38,
                          child: NouveauNetworkImage(
                            url: viewer.avatarUrl,
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                      )
                    : const BangumiGlyphBadge(),
                title: context.tr('Bangumi 生态', 'Bangumi'),
                subtitle: app.bangumi.authorizationExpired
                    ? context.tr(
                        '授权已过期，重新连接后继续同步',
                        'Token expired. Reconnect to resume syncing.',
                      )
                    : viewer != null
                    ? context.tr(
                        '已连接 · ${viewer.displayName}',
                        'Connected · ${viewer.displayName}',
                      )
                    : context.tr(
                        '本机追番 · 可选令牌同步',
                        'Local list · Optional token sync',
                      ),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => BangumiHub(controller: app),
                  ),
                ),
                trailing: next,
              )
            else
              PrismListRow(
                leading: user != null && user.avatarUrl.isNotEmpty
                    ? ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: SizedBox(
                          width: 38,
                          height: 38,
                          child: NouveauNetworkImage(
                            url: user.avatarUrl,
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                      )
                    : const AniListGlyphBadge(),
                title: context.tr('AniList 生态', 'AniList account'),
                subtitle: user != null
                    ? [
                        if (app.isAniListAuthenticated)
                          context.tr('已授权', 'Connected'),
                        context.tr(
                          '${user.name} · ${user.animeCount} 部 · ${user.episodesWatched} 集',
                          '${user.name} · ${user.animeCount} ${user.animeCount == 1 ? 'title' : 'titles'} · ${user.episodesWatched} ${user.episodesWatched == 1 ? 'episode' : 'episodes'}',
                        ),
                      ].join(' · ')
                    : app.isAniListAuthenticated
                    ? context.tr(
                        '已授权 · 追番列表、公开动态与热播发现',
                        'Connected · Lists, activity and trending anime',
                      )
                    : context.tr(
                        '追番列表、公开动态与热播发现',
                        'Lists, activity and trending anime',
                      ),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => AniListScreen(controller: app),
                  ),
                ),
                trailing: next,
              ),
            if (!app.isMainland)
              PrismListRow(
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => RuleSourcesSettingsScreen(
                      controller: app,
                      onOpenRuleSheet: onOpenRuleSheet ?? ({existing}) {},
                    ),
                  ),
                ),
                leading: const PrismGlyphBadge(icon: Icons.extension_rounded),
                title: context.tr('英配动漫源', 'English anime sources'),
                subtitle: context.tr(
                  '${app.activeRule?.name ?? '默认规则'} · 共 ${app.rules.length} 条',
                  '${app.activeRule?.name ?? 'Default'} · ${app.rules.length} ${app.rules.length == 1 ? 'rule' : 'rules'}',
                ),
                trailing: next,
              ),
            PrismListRow(
              leading: const SourceEcosystemGlyphBadge(),
              title: context.tr('追番动漫源', 'Playback sources'),
              subtitle: app.isMainland
                  ? (app.sources.enabledCount == 0
                        ? context.tr(
                            '从 Kazumi 或 Animeko 仓库导入',
                            'Import from Kazumi or Animeko',
                          )
                        : context.tr(
                            '已启用 ${app.sources.enabledCount} 个源 · 自动选线',
                            '${app.sources.enabledCount} enabled · Automatic selection',
                          ))
                  : (app.sources.enabledCount == 0
                        ? context.tr(
                            '可选 · 为原声剧集添加备用订阅源',
                            'Optional · Extra sources for SUB episodes',
                          )
                        : context.tr(
                            '原声备用 · 已启用 ${app.sources.enabledCount} 个源',
                            'SUB backup · ${app.sources.enabledCount} enabled',
                          )),
              onTap: () => openSources(context, app),
              trailing: next,
            ),
          ],
        );
      },
    );
  }
}

class _ViewingPicker extends StatefulWidget {
  const _ViewingPicker({required this.app});
  final AppController app;
  @override
  State<_ViewingPicker> createState() => _ViewingPickerState();
}

class _ViewingPickerState extends State<_ViewingPicker> {
  late ViewingMode mode = widget.app.viewingMode;
  late TrackingService service = widget.app.englishTracker;
  bool saving = false;
  bool failed = false;

  Future<void> _save() async {
    if (saving) return;
    setState(() {
      saving = true;
      failed = false;
    });
    try {
      await widget.app.setViewingMode(mode, tracker: service);
      if (mounted && ModalRoute.of(context)?.isCurrent == true) {
        final name = modeName(context, widget.app);
        final tracker = trackingName(widget.app);
        showSuccessToast(
          context,
          context.tr(
            '追番模式已更新 · $name / $tracker',
            'Viewing mode · $name / $tracker',
          ),
        );
        Navigator.pop(context);
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          saving = false;
          failed = true;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final mainland = mode == ViewingMode.mainland;
    Widget choice(
      ViewingMode value,
      IconData icon,
      String name,
      String caption,
    ) {
      final active = mode == value;
      return Semantics(
        selected: active,
        button: true,
        child: Material(
          color: active
              ? scheme.primaryContainer.withValues(alpha: .58)
              : scheme.surfaceContainerLow,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: BorderSide(
              color: active ? scheme.primary : context.nouveau.hairline,
            ),
          ),
          child: PrismListRow(
            title: name,
            subtitle: caption,
            leading: Icon(icon, color: scheme.primary),
            trailing: Icon(
              active ? Icons.check_circle_rounded : Icons.circle_outlined,
              color: active ? scheme.primary : scheme.outline,
            ),
            onTap: saving ? null : () => setState(() => mode = value),
          ),
        ),
      );
    }

    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 22),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            PrismSectionHeader(
              title: context.tr('追番模式', 'Viewing mode'),
              large: true,
            ),
            const SizedBox(height: 16),
            choice(
              ViewingMode.english,
              Icons.translate_rounded,
              context.tr('英配动漫', 'English catalog'),
              context.tr(
                '浏览 9anime，选择原声或英配。追番记录可关联 AniList 或 Bangumi。',
                'Browse 9anime in sub or dub. Track with AniList or Bangumi.',
              ),
            ),
            const SizedBox(height: 10),
            choice(
              ViewingMode.mainland,
              Icons.local_florist_outlined,
              context.tr('大陆追番', 'Mainland'),
              context.tr(
                '看 Bangumi 放送表，从本机订阅选源。免登录记录，令牌同步可选。',
                'Use the Bangumi schedule and your own sources. Keep a local list or sync with a token.',
              ),
            ),
            const SizedBox(height: 16),
            if (!mainland) ...[
              Text(
                context.tr('追番服务', 'Tracking service'),
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final v in TrackingService.values)
                    NouveauSelectablePill(
                      label: v == TrackingService.aniList
                          ? 'AniList'
                          : 'Bangumi',
                      selected: v == service,
                      onTap: () => setState(() => service = v),
                    ),
                ],
              ),
            ] else if (widget.app.sources.enabledCount == 0)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  icon: const Icon(Icons.add_rounded),
                  label: Text(context.tr('添加追番动漫源', 'Add playback sources')),
                  onPressed: () async {
                    await openSources(context, widget.app);
                    if (mounted) setState(() {});
                  },
                ),
              ),
            const SizedBox(height: 12),
            Text(
              context.tr(
                '切换后保留账号、书签、历史和缓存。两个服务之间不会自动搬运记录。',
                'Accounts, bookmarks, history and downloads stay on this device. Changing services does not copy your list.',
              ),
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
            ),
            if (failed)
              Text(
                context.tr('无法保存设置，请重试。', 'Could not save. Please retry.'),
                style: TextStyle(color: scheme.error),
              ),
            const SizedBox(height: 18),
            FilledButton(
              onPressed: saving ? null : _save,
              child: Text(context.tr('使用此模式', 'Use this mode')),
            ),
          ],
        ),
      ),
    );
  }
}

class _FirstLaunchModeDialog extends StatefulWidget {
  const _FirstLaunchModeDialog({required this.app});
  final AppController app;

  @override
  State<_FirstLaunchModeDialog> createState() => _FirstLaunchModeDialogState();
}

class _FirstLaunchModeDialogState extends State<_FirstLaunchModeDialog> {
  late ViewingMode _mode = widget.app.viewingMode;
  late TrackingService _service = widget.app.englishTracker;
  bool _saving = false;
  bool _failed = false;

  Future<void> _confirm() async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _failed = false;
    });
    try {
      await widget.app.setViewingMode(
        _mode,
        tracker: _mode == ViewingMode.english ? _service : null,
      );
      if (mounted) Navigator.of(context).pop(true);
    } catch (_) {
      if (mounted) {
        setState(() {
          _saving = false;
          _failed = true;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.app,
      builder: (context, _) {
        final scheme = context.nouveau.scheme;
        final textTheme = Theme.of(context).textTheme;
        final isMainland = _mode == ViewingMode.mainland;

        Widget optionCard({
          required ViewingMode value,
          required Widget leading,
          required String title,
          required String subtitle,
        }) {
          final active = _mode == value;
          return Material(
            color: active
                ? scheme.primaryContainer.withValues(alpha: .42)
                : scheme.surfaceContainerLow,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(18),
              side: BorderSide(
                color: active ? scheme.primary : scheme.outlineVariant,
                width: active ? 1.5 : 1,
              ),
            ),
            child: InkWell(
              borderRadius: BorderRadius.circular(18),
              onTap: _saving ? null : () => setState(() => _mode = value),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 1),
                      child: leading,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            style: textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            subtitle,
                            style: textTheme.bodySmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (active)
                      Icon(
                        Icons.check_circle_rounded,
                        size: 20,
                        color: scheme.primary,
                      ),
                  ],
                ),
              ),
            ),
          );
        }

        return AlertDialog(
          key: const ValueKey('first-launch-mode-dialog'),
          scrollable: true,
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 20,
            vertical: 24,
          ),
          titlePadding: const EdgeInsets.fromLTRB(20, 20, 16, 8),
          contentPadding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
          actionsPadding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
          title: Row(
            children: [
              Expanded(
                child: Text(
                  context.tr('选择追番模式', 'Choose watching mode'),
                  style: textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              PrismSegmentedPill<AppLanguage>(
                key: const ValueKey('first-launch-language-toggle'),
                compact: true,
                selected: widget.app.appLanguage,
                onChanged: (lang) => unawaited(widget.app.setAppLanguage(lang)),
                options: const [
                  PillOption(value: AppLanguage.zh, label: '中文'),
                  PillOption(value: AppLanguage.en, label: 'EN'),
                ],
              ),
            ],
          ),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  context.tr(
                    '欢迎使用 Shiori，先选择适合你的番剧目录与追番生态，之后随时可在左上角标题或设置中切换。',
                    'Welcome to Shiori. Pick the catalog and tracking ecosystem you prefer. You can switch anytime from the header or Settings.',
                  ),
                  style: textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 14),
                optionCard(
                  value: ViewingMode.mainland,
                  leading: BangumiIcon(size: 22, muted: !isMainland),
                  title: context.tr('大陆追番', 'Mainland'),
                  subtitle: context.tr(
                    'Bangumi 放送表、每集评论区与追番动漫源，国内网络直连可用。',
                    'Bangumi schedule, per-episode comments and your own playback sources.',
                  ),
                ),
                const SizedBox(height: 10),
                optionCard(
                  value: ViewingMode.english,
                  leading: Icon(
                    Icons.public_rounded,
                    size: 22,
                    color: !isMainland
                        ? scheme.primary
                        : scheme.onSurfaceVariant,
                  ),
                  title: context.tr('英配动漫', 'English catalog'),
                  subtitle: context.tr(
                    '9anime 原声与英配目录，支持 AniList 或 Bangumi 同步与讨论。',
                    '9anime sub & dub catalog with AniList or Bangumi tracking and discussions.',
                  ),
                ),
                if (!isMainland) ...[
                  const SizedBox(height: 14),
                  Text(
                    context.tr('追番服务', 'Tracking service'),
                    style: textTheme.labelLarge,
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final v in TrackingService.values)
                        NouveauSelectablePill(
                          label: v == TrackingService.aniList
                              ? 'AniList'
                              : 'Bangumi',
                          selected: v == _service,
                          onTap: () => setState(() => _service = v),
                        ),
                    ],
                  ),
                ],
                if (_failed) ...[
                  const SizedBox(height: 10),
                  Text(
                    context.tr('无法保存设置，请重试。', 'Could not save. Please retry.'),
                    style: TextStyle(color: scheme.error),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            FilledButton(
              key: const ValueKey('first-launch-mode-confirm'),
              onPressed: _saving ? null : _confirm,
              child: Text(context.tr('开始使用', 'Get started')),
            ),
          ],
        );
      },
    );
  }
}

class ConnectionSettings extends StatefulWidget {
  const ConnectionSettings({super.key, required this.controller});
  final AppController controller;
  @override
  State<ConnectionSettings> createState() => _ConnectionSettingsState();
}

class _ConnectionSettingsState extends State<ConnectionSettings> {
  late BangumiConnection _mode = widget.controller.network.bangumiConnection;
  late final _bgmApi = TextEditingController(
    text: widget.controller.network.bangumiEndpoints.api,
  );
  late final _bgmNext = TextEditingController(
    text: widget.controller.network.bangumiEndpoints.next,
  );
  late final _bgmImage = TextEditingController(
    text: widget.controller.network.bangumiEndpoints.image,
  );
  late bool _showEndpoints =
      widget.controller.network.bangumiEndpoints.hasCustom;
  late final _address = TextEditingController(
    text: widget.controller.network.address,
  );
  late final _selected = <NetworkService>{
    if (widget.controller.network.address.isEmpty) ...{
      NetworkService.aniList,
      NetworkService.nineAnime,
    } else
      ...widget.controller.network.services,
  };
  final _scroll = ScrollController();
  final _results = <WatchProbe, ProbeResult>{};
  final _pending = <WatchProbe>{};
  bool _changed = false, _failed = false, _saving = false;

  @override
  void dispose() {
    _scroll.dispose();
    _bgmApi.dispose();
    _bgmNext.dispose();
    _bgmImage.dispose();
    _address.dispose();
    super.dispose();
  }

  void _edit() {
    setState(() {
      _changed = true;
      _failed = false;
      _results.clear();
    });
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _failed = false;
    });
    try {
      final endpoints = BangumiEndpoints.tryParse(
        api: _bgmApi.text,
        next: _bgmNext.text,
        image: _bgmImage.text,
      );
      if (endpoints == null) {
        _failed = true;
        return;
      }
      await widget.controller.setNetwork(
        _address.text,
        _selected,
        bangumiConnection: _mode,
        bangumiEndpoints: endpoints,
      );
      if (!mounted) return;
      _address.text = widget.controller.network.address;
      _bgmApi.text = widget.controller.network.bangumiEndpoints.api;
      _bgmNext.text = widget.controller.network.bangumiEndpoints.next;
      _bgmImage.text = widget.controller.network.bangumiEndpoints.image;
      _changed = false;
      showSuccessToast(
        context,
        context.tr('连接设置已保存', 'Connection settings saved.'),
      );
    } catch (_) {
      _failed = true;
      if (mounted) {
        showErrorToast(
          context,
          context.tr(
            '未能保存连接设置，请重试',
            'Could not save connection settings. Try again.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _testAll(WatchNetwork network) {
    FocusScope.of(context).unfocus();
    if (_scroll.hasClients && _scroll.offset > 0) {
      if (MediaQuery.disableAnimationsOf(context)) {
        _scroll.jumpTo(0);
      } else {
        unawaited(
          _scroll.animateTo(
            0,
            duration: const Duration(milliseconds: 240),
            curve: Curves.easeOut,
          ),
        );
      }
    }
    for (final probe in WatchProbe.values) {
      unawaited(_run(probe, network));
    }
  }

  Future<void> _run(WatchProbe p, WatchNetwork network) async {
    if (!_pending.add(p)) return;
    setState(() => _results.remove(p));
    final result = await p.check(network);
    if (!mounted) return;
    setState(() {
      _results[p] = result;
      _pending.remove(p);
    });
  }

  String _modeName(BangumiConnection mode) => switch (mode) {
    BangumiConnection.auto => context.tr('自动', 'Auto'),
    BangumiConnection.direct => context.tr('直连', 'Direct'),
    BangumiConnection.ech => 'ECH',
  };

  String _description() => switch (_mode) {
    BangumiConnection.auto => context.tr(
      '优先直连，连接失败或响应过慢时尝试 ECH 加密握手。',
      'Try direct first. If it fails or is slow, try ECH.',
    ),
    BangumiConnection.direct => context.tr(
      '使用普通 HTTPS 连接，不尝试 ECH。',
      'Use standard HTTPS without ECH.',
    ),
    BangumiConnection.ech => context.tr(
      '只用 ECH 加密握手。网络不支持时，连接会失败。',
      'Connect only if ECH encrypts the handshake.',
    ),
  };

  String? _route(WatchProbe probe, WatchNetwork network) {
    final proxy = context.tr('代理', 'Proxy');
    if (network.service(probe.uri) != NetworkService.bangumi) {
      return network.routed(probe.uri) ? proxy : context.tr('默认', 'Default');
    }
    final target = network.bangumiEndpoints.resolve(probe.uri);
    final custom = target != probe.uri;
    if (custom) {
      return network.routed(target)
          ? context.tr('自定义 · 代理', 'Custom · Proxy')
          : context.tr('自定义', 'Custom');
    }
    final result = _results[probe];
    if (result == null) {
      return network.routed(probe.uri)
          ? proxy
          : _modeName(network.bangumiConnection);
    }
    if (result.route case final route?) return _modeName(route);
    // A failure before any HTTP response may not have selected a route.
    return result.status != null ? proxy : null;
  }

  String _label(ProbeResult v) {
    final status = switch (v.state) {
      ProbeState.reachable => context.tr('可用', 'Available'),
      ProbeState.timeout => context.tr('连接超时', 'Timed out'),
      ProbeState.tls => context.tr('TLS 连接失败', 'TLS failed'),
      ProbeState.blocked => context.tr('访问受限或需要验证', 'Access restricted'),
      ProbeState.limited => context.tr('请求过于频繁', 'Rate limited'),
      ProbeState.invalid => context.tr('响应格式异常', 'Unexpected response'),
      ProbeState.unavailable => context.tr('无法连接', 'Unavailable'),
    };
    return [
      status,
      if (v.status != null) 'HTTP ${v.status}',
      '${v.elapsed} ms',
    ].join(' · ');
  }

  Widget _endpointField({
    required TextEditingController controller,
    required String label,
    required String hint,
    required bool invalid,
    required bool ready,
  }) => TextField(
    controller: controller,
    enabled: ready,
    autocorrect: false,
    keyboardType: TextInputType.url,
    onChanged: (_) => _edit(),
    decoration: InputDecoration(
      labelText: label,
      hintText: hint,
      errorText: invalid
          ? context.tr(
              '请输入公开 HTTPS 地址，不含参数或账号信息',
              'Enter a public HTTPS URL without query or credentials',
            )
          : null,
      suffixIcon: controller.text.isEmpty
          ? null
          : IconButton(
              tooltip: context.tr('恢复官方地址', 'Reset to official'),
              onPressed: ready
                  ? () {
                      controller.clear();
                      _edit();
                    }
                  : null,
              icon: const Icon(Icons.clear_rounded),
            ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final ready = _pending.isEmpty && !_saving;
    final parsed = WatchNetwork.parse(_address.text);
    final invalid = _changed && parsed == null;
    final parsedApi = BangumiEndpoints.parse(
      _bgmApi.text,
      defaultHost: 'api.bgm.tv',
    );
    final parsedNext = BangumiEndpoints.parse(
      _bgmNext.text,
      defaultHost: 'next.bgm.tv',
    );
    final parsedImage = BangumiEndpoints.parse(
      _bgmImage.text,
      defaultHost: 'lain.bgm.tv',
    );
    final invalidApi = _changed && parsedApi == null;
    final invalidNext = _changed && parsedNext == null;
    final invalidImage = _changed && parsedImage == null;
    final invalidEndpoints = invalidApi || invalidNext || invalidImage;
    final noServices = _address.text.trim().isNotEmpty && _selected.isEmpty;
    final checkable = !_saving && !invalid && !invalidEndpoints && !noServices;
    final draftEndpoints = invalidEndpoints
        ? widget.controller.network.bangumiEndpoints
        : BangumiEndpoints(
            api: parsedApi ?? '',
            next: parsedNext ?? '',
            image: parsedImage ?? '',
          );
    final orderedProbes = widget.controller.isMainland
        ? const [
            WatchProbe.bangumi,
            WatchProbe.recommendations,
            WatchProbe.bangumiCover,
            WatchProbe.animekoSubs,
            WatchProbe.kazumiRules,
            WatchProbe.aniList,
            WatchProbe.nineAnime,
          ]
        : const [
            WatchProbe.nineAnime,
            WatchProbe.aniList,
            WatchProbe.bangumi,
            WatchProbe.recommendations,
            WatchProbe.bangumiCover,
            WatchProbe.animekoSubs,
            WatchProbe.kazumiRules,
          ];
    // A trial must never reconfigure the active account or player transports.
    final network = _changed && checkable
        ? (WatchNetwork()..configure(
            parsed!,
            _selected,
            bangumiConnection: _mode,
            bangumiEndpoints: draftEndpoints,
          ))
        : widget.controller.network;
    String probeTitle(WatchProbe p) {
      final name = switch (p) {
        WatchProbe.bangumi => context.tr('Bangumi API', 'Bangumi API'),
        WatchProbe.recommendations => context.tr('推荐索引', 'Recommendations'),
        WatchProbe.bangumiCover => context.tr('番剧封面', 'Covers'),
        WatchProbe.animekoSubs => context.tr('Animeko 订阅目录', 'Animeko catalog'),
        WatchProbe.kazumiRules => context.tr('Kazumi 规则目录', 'Kazumi catalog'),
        WatchProbe.aniList => 'AniList',
        WatchProbe.nineAnime => '9anime',
      };
      final host = network.service(p.uri) == NetworkService.bangumi
          ? network.bangumiEndpoints.resolve(p.uri).host
          : p.uri.host;
      return '$name · $host';
    }

    final customSummary = [
      if (draftEndpoints.api.isNotEmpty) Uri.parse(draftEndpoints.api).host,
      if (draftEndpoints.next.isNotEmpty) Uri.parse(draftEndpoints.next).host,
      if (draftEndpoints.image.isNotEmpty) Uri.parse(draftEndpoints.image).host,
    ];
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(context.tr('连接与诊断', 'Connections')),
        actions: [
          if (_changed)
            TextButton(
              onPressed: ready && checkable ? _save : null,
              child: Text(context.tr('保存', 'Save')),
            ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: ListView(
              controller: _scroll,
              padding: const EdgeInsets.all(18),
              children: [
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const BangumiIcon(size: 22),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            context.tr('Bangumi 连接', 'Bangumi connection'),
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: IgnorePointer(
                        ignoring: !ready,
                        child: PrismSegmentedPill<BangumiConnection>(
                          compact: true,
                          options: [
                            for (final mode in BangumiConnection.values)
                              PillOption(value: mode, label: _modeName(mode)),
                          ],
                          selected: _mode,
                          onChanged: (mode) {
                            if (!ready) return;
                            _mode = mode;
                            _edit();
                          },
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(_description()),
                const SizedBox(height: 6),
                Text(
                  [
                    context.tr(
                      '手动代理和环境代理优先。始终验证 HTTPS 证书。',
                      'Manual and environment proxies take priority. TLS checks stay on.',
                    ),
                    if (_mode != BangumiConnection.direct)
                      context.tr(
                        'ECH 仅向阿里公共 DNS 查询 Cloudflare 的公开握手配置。账号数据只发送给 Bangumi。',
                        'ECH gets only public Cloudflare settings from AliDNS. Only Bangumi receives account data.',
                      ),
                  ].join(' '),
                  style: theme.textTheme.bodySmall,
                ),
                const SizedBox(height: 18),
                PrismGroupedCard(
                  header: PrismSectionHeader(
                    title: _changed && checkable
                        ? context.tr('测试中使用未保存的设置', 'Testing unsaved settings')
                        : context.tr('服务检测', 'Check services'),
                    icon: Icons.network_check_rounded,
                  ),
                  children: [
                    for (final p in orderedProbes)
                      PrismListRow(
                        keepTrailingInline: true,
                        leading: switch (p) {
                          WatchProbe.bangumi ||
                          WatchProbe.recommendations ||
                          WatchProbe.bangumiCover => const BangumiGlyphBadge(
                            size: 34,
                          ),
                          WatchProbe.animekoSubs => const AnimekoGlyphBadge(
                            size: 34,
                          ),
                          WatchProbe.kazumiRules => const KazumiGlyphBadge(
                            size: 34,
                          ),
                          WatchProbe.aniList => const AniListGlyphBadge(
                            size: 34,
                          ),
                          WatchProbe.nineAnime => const PrismGlyphBadge(
                            icon: Icons.public_rounded,
                          ),
                        },
                        title: probeTitle(p),
                        subtitle: [
                          ?_route(p, network),
                          if (_results[p] case final r?) _label(r),
                        ].join(' · '),
                        onTap: checkable && !_pending.contains(p)
                            ? () => _run(p, network)
                            : null,
                        trailing: _pending.contains(p)
                            ? NouveauCinemaSpinner(
                                size: 24,
                                icon: Icons.radar_rounded,
                                color: context.nouveau.accentInk,
                              )
                            : Icon(
                                _results[p]?.state == ProbeState.reachable
                                    ? Icons.check_circle_outline_rounded
                                    : Icons.replay_rounded,
                                size: 24,
                                color: theme.colorScheme.primary,
                              ),
                      ),
                  ],
                ),
                if (_results[WatchProbe.kazumiRules] case final result?
                    when result.state != ProbeState.reachable)
                  TextButton.icon(
                    onPressed: () => openSources(context, widget.controller),
                    icon: const Icon(Icons.chevron_right_rounded),
                    iconAlignment: IconAlignment.end,
                    label: Text(
                      context.tr(
                        '已安装的 Kazumi 规则仍可使用。可在「追番动漫源」选择「通过 jsDelivr 浏览」。',
                        'Installed Kazumi rules still work. Open Playback sources and choose “Browse via jsDelivr”.',
                      ),
                    ),
                  ),
                const SizedBox(height: 10),
                Text(
                  context.tr(
                    '仅在点按时请求公开内容，不携带账号信息。可用仅代表当前网络能读取接口或首页。',
                    'Checks run only on request, with no account information. They test a public API or page on this network.',
                  ),
                  style: theme.textTheme.bodySmall,
                ),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton.icon(
                    onPressed: checkable && ready
                        ? () => _testAll(network)
                        : null,
                    icon: const Icon(Icons.network_ping_rounded),
                    label: Text(context.tr('检测全部', 'Test all')),
                  ),
                ),
                const SizedBox(height: 18),
                PrismGroupedCard(
                  children: [
                    PrismListRow(
                      leading: const BangumiGlyphBadge(),
                      title: context.tr(
                        '自定义 Bangumi 端点',
                        'Custom Bangumi endpoints',
                      ),
                      subtitle: customSummary.isEmpty
                          ? context.tr(
                              '默认使用官方 API 与图床，可填写自建 HTTPS 反代或镜像',
                              'Uses official API and image host. Tap to set HTTPS mirrors.',
                            )
                          : customSummary.join(' · '),
                      trailing: Icon(
                        _showEndpoints
                            ? Icons.expand_less_rounded
                            : Icons.expand_more_rounded,
                      ),
                      onTap: () =>
                          setState(() => _showEndpoints = !_showEndpoints),
                    ),
                    if (_showEndpoints)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                              context.tr(
                                '仅填写你自建或完全信任的 HTTPS 反代/镜像，留空恢复官方地址。自定义端点不走 ECH，个人令牌只会发往 API 端点。',
                                'Only enter HTTPS mirrors you run or trust. Leave blank for official hosts. Custom endpoints bypass ECH; your token is sent only to the API endpoint.',
                              ),
                              style: theme.textTheme.bodySmall,
                            ),
                            const SizedBox(height: 12),
                            _endpointField(
                              controller: _bgmApi,
                              label: context.tr(
                                'Bangumi API (api.bgm.tv)',
                                'Bangumi API (api.bgm.tv)',
                              ),
                              hint: 'https://bgm-api.example.com',
                              invalid: invalidApi,
                              ready: ready,
                            ),
                            const SizedBox(height: 12),
                            _endpointField(
                              controller: _bgmNext,
                              label: context.tr(
                                '推荐与社区接口 (next.bgm.tv)',
                                'Public web API (next.bgm.tv)',
                              ),
                              hint: 'https://bgm-next.example.com',
                              invalid: invalidNext,
                              ready: ready,
                            ),
                            const SizedBox(height: 12),
                            _endpointField(
                              controller: _bgmImage,
                              label: context.tr(
                                'Bangumi 图床 (lain.bgm.tv)',
                                'Bangumi image host (lain.bgm.tv)',
                              ),
                              hint: 'https://bgm-img.example.com',
                              invalid: invalidImage,
                              ready: ready,
                            ),
                            if (_bgmApi.text.trim().isNotEmpty ||
                                _bgmNext.text.trim().isNotEmpty ||
                                _bgmImage.text.trim().isNotEmpty) ...[
                              const SizedBox(height: 8),
                              Align(
                                alignment: Alignment.centerRight,
                                child: TextButton(
                                  onPressed: ready
                                      ? () {
                                          _bgmApi.clear();
                                          _bgmNext.clear();
                                          _bgmImage.clear();
                                          _edit();
                                        }
                                      : null,
                                  child: Text(
                                    context.tr('恢复官方默认', 'Reset to official'),
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 18),
                PrismSectionHeader(
                  title: context.tr('自选 HTTP 代理', 'Your HTTP proxy'),
                  icon: Icons.settings_ethernet_rounded,
                ),
                const SizedBox(height: 10),
                Text(
                  context.tr(
                    '只填写你信任的代理。代理能看到连接的域名。留空可停用手动代理。',
                    'Use a trusted proxy. It can see destination domains. Clear the field to disable the manual proxy.',
                  ),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: _address,
                  enabled: ready,
                  autocorrect: false,
                  keyboardType: TextInputType.url,
                  onChanged: (_) => _edit(),
                  decoration: InputDecoration(
                    labelText: context.tr('主机和端口', 'Host and port'),
                    hintText: '127.0.0.1:7890',
                    errorText: invalid
                        ? context.tr(
                            '示例 127.0.0.1:7890，不含密码',
                            'Use host:port, without a password',
                          )
                        : null,
                    suffixIcon: IconButton(
                      tooltip: context.tr('恢复默认', 'Reset'),
                      onPressed: ready
                          ? () {
                              _address.clear();
                              _edit();
                            }
                          : null,
                      icon: const Icon(Icons.clear_rounded),
                    ),
                  ),
                ),
                if (_address.text.trim().isNotEmpty)
                  for (final service in NetworkService.values)
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      value: _selected.contains(service),
                      title: Text(switch (service) {
                        NetworkService.bangumi => 'Bangumi',
                        NetworkService.aniList => 'AniList',
                        NetworkService.sourceCatalogs => context.tr(
                          '内置订阅目录与规则文件',
                          'Built-in catalogs and rule files',
                        ),
                        NetworkService.nineAnime => context.tr(
                          '9anime、原生播放与缓存',
                          '9anime, native playback and downloads',
                        ),
                        NetworkService.imageSearch => context.tr(
                          '以图搜番 (trace.moe)',
                          'Image search (trace.moe)',
                        ),
                        NetworkService.appUpdates => context.tr(
                          'GitHub 应用更新',
                          'GitHub app updates',
                        ),
                      }),
                      onChanged: ready
                          ? (v) {
                              if (v == true) {
                                _selected.add(service);
                              } else {
                                _selected.remove(service);
                              }
                              _edit();
                            }
                          : null,
                    ),
                const SizedBox(height: 12),
                Text(
                  context.tr(
                    '自定义订阅、规则内的站点、网页播放器和系统浏览器仍按各自的网络设置连接。',
                    'Custom subscriptions, sites in rules, web players and browsers use their own network settings.',
                  ),
                  style: theme.textTheme.bodySmall,
                ),
                if (noServices)
                  Text(
                    context.tr(
                      '选择至少一项服务，或清空地址恢复默认连接。',
                      'Select a service or clear the address to restore defaults.',
                    ),
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
                if (_failed)
                  Text(
                    context.tr('保存失败，请重试', 'Could not save. Try again.'),
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
                const SizedBox(height: 18),
                if (_changed && checkable)
                  OutlinedButton.icon(
                    onPressed: ready ? () => _testAll(network) : null,
                    icon: const Icon(Icons.network_check_rounded),
                    label: Text(context.tr('试用新设置，不保存', 'Test without saving')),
                  ),
                FilledButton(
                  onPressed: ready && _changed && checkable ? _save : null,
                  child: Text(context.tr('保存连接设置', 'Save connection settings')),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
