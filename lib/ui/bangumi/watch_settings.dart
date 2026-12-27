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
                    : const PrismGlyphBadge(icon: Icons.live_tv_rounded),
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
                title: context.tr('规则源管理', 'Source rules'),
                subtitle: context.tr(
                  '${app.activeRule?.name ?? '默认规则'} · 共 ${app.rules.length} 条',
                  '${app.activeRule?.name ?? 'Default'} · ${app.rules.length} ${app.rules.length == 1 ? 'rule' : 'rules'}',
                ),
                trailing: next,
              ),
            PrismListRow(
              leading: const PrismGlyphBadge(icon: Icons.dynamic_feed_rounded),
              title: context.tr('聚合片源', 'Playback sources'),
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
                  label: Text(context.tr('添加聚合片源', 'Add playback sources')),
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

class ConnectionSettings extends StatefulWidget {
  const ConnectionSettings({super.key, required this.controller});
  final AppController controller;
  @override
  State<ConnectionSettings> createState() => _ConnectionSettingsState();
}

class _ConnectionSettingsState extends State<ConnectionSettings> {
  late BangumiConnection _mode = widget.controller.network.bangumiConnection;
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
      await widget.controller.setNetwork(
        _address.text,
        _selected,
        bangumiConnection: _mode,
      );
      if (!mounted) return;
      _address.text = widget.controller.network.address;
      _changed = false;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(context.tr('连接设置已保存', 'Connection settings saved.')),
        ),
      );
    } catch (_) {
      _failed = true;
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

  @override
  Widget build(BuildContext context) {
    final ready = _pending.isEmpty && !_saving;
    final parsed = WatchNetwork.parse(_address.text);
    final invalid = _changed && parsed == null;
    final noServices = _address.text.trim().isNotEmpty && _selected.isEmpty;
    final checkable = !_saving && !invalid && !noServices;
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
      return '$name · ${p.uri.host}';
    }

    // A trial must never reconfigure the active account or player transports.
    final network = _changed && checkable
        ? (WatchNetwork()
            ..configure(parsed!, _selected, bangumiConnection: _mode))
        : widget.controller.network;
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
                PrismSectionHeader(
                  title: context.tr('Bangumi 连接', 'Bangumi connection'),
                  icon: Icons.lock_outline_rounded,
                  trailing: IgnorePointer(
                    ignoring: !ready,
                    child: PrismSegmentedPill<BangumiConnection>(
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
                        '已安装的 Kazumi 规则仍可使用。可在「播放源」选择「通过 jsDelivr 浏览」。',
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
                  enableSuggestions: false,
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
