import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:shiori_ui/shiori_ui.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'package:shiori/core/share/shiori_share.dart';
import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/widgets/anilist_icon.dart';
import 'package:shiori/ui/widgets/anilist_sheets.dart';

/// Full-page AniList ecosystem hub: profile overview, anime list with quick +1
/// progress, public activity feed, in-app AniList web experience, and sync controls.
class AniListScreen extends StatefulWidget {
  const AniListScreen({
    super.key,
    required this.controller,
  });

  final AppController controller;

  @override
  State<AniListScreen> createState() => _AniListScreenState();
}

class _AniListScreenState extends State<AniListScreen> {
  int _tab = 0; // 0: 追番列表, 1: 公开动态, 2: AniList 网页, 3: 同步设置
  AniListMediaStatus? _statusFilter;
  bool _loading = false;
  String? _error;
  List<AniListListItem> _entries = const [];
  List<AniListActivityItem> _activities = const [];

  WebViewController? _webController;
  String _currentWebUrl = 'https://anilist.co/';
  bool _webLoading = false;

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  String get _defaultWebUrl {
    final user = widget.controller.anilistUser;
    if (user != null && user.siteUrl.isNotEmpty) return user.siteUrl;
    return 'https://anilist.co/home';
  }

  void _ensureWebInitialized() {
    if (_webController != null || !Platform.isAndroid) return;
    final target = _defaultWebUrl;
    _currentWebUrl = target;
    final ctrl = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(Colors.transparent)
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageStarted: (url) {
            if (!mounted) return;
            setState(() {
              _currentWebUrl = url;
              _webLoading = true;
            });
          },
          onPageFinished: (url) {
            if (!mounted) return;
            setState(() {
              _currentWebUrl = url;
              _webLoading = false;
            });
          },
        ),
      )
      ..loadRequest(Uri.parse(target));
    _webController = ctrl;
  }

  Future<void> _loadData() async {
    final user = widget.controller.anilistUser;
    if (user == null) {
      setState(() {
        _entries = const [];
        _activities = const [];
        _loading = false;
        _error = null;
      });
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final token = widget.controller.anilistToken;
      final results = await Future.wait<Object>([
        widget.controller.anilist.fetchUserAnimeList(
          userId: user.id,
          token: token.isNotEmpty ? token : null,
        ),
        widget.controller.anilist.fetchUserActivities(
          userId: user.id,
          token: token.isNotEmpty ? token : null,
          perPage: 20,
        ),
      ]);
      if (!mounted) return;
      setState(() {
        _entries = results[0] as List<AniListListItem>;
        _activities = results[1] as List<AniListActivityItem>;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString().replaceFirst('Bad state: ', '');
        _loading = false;
      });
    }
  }

  Future<void> _incrementEpisode(AniListListItem item) async {
    if (!widget.controller.isAniListAuthenticated) return;
    final nextEp = item.progress + 1;
    try {
      await widget.controller.syncAniListProgress(
        mediaId: item.mediaId,
        episodeNumber: nextEp,
        totalEpisodes: item.totalEpisodes,
      );
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text('已同步 ${item.title} 至 EP $nextEp'),
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 2),
        ),
      );
      await _loadData();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text('同步失败：$e'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Future<void> _openComposer() async {
    final posted = await showAniListPostActivitySheet(
      context,
      widget.controller,
      defaultText: '',
    );
    if (posted == true && mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(
          content: Text('已发布到 AniList 公开动态'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      await _loadData();
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final scheme = Theme.of(context).colorScheme;
        final textTheme = Theme.of(context).textTheme;
        final user = widget.controller.anilistUser;

        return Scaffold(
          backgroundColor: scheme.surface,
          appBar: AppBar(
            backgroundColor: Colors.transparent,
            elevation: 0,
            scrolledUnderElevation: 0,
            titleSpacing: 0,
            title: Row(
              children: [
                AniListIcon(size: 20, color: scheme.primary),
                const SizedBox(width: 8),
                Text('AniList', style: textTheme.titleMedium),
              ],
            ),
            actions: [
              if (widget.controller.isAniListAuthenticated)
                IconButton(
                  tooltip: '发布公开动态',
                  onPressed: _openComposer,
                  icon: Icon(Icons.edit_note_rounded, color: scheme.primary),
                ),
              if (user != null)
                IconButton(
                  tooltip: '刷新数据',
                  onPressed: _loading
                      ? null
                      : () async {
                          await widget.controller.refreshAniListProfile();
                          await _loadData();
                        },
                  icon: const Icon(Icons.refresh_rounded, size: 20),
                ),
              const SizedBox(width: 4),
            ],
          ),
          body: Column(
            children: [
              if (user != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                  child: _buildProfileHeader(context, user),
                )
              else
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                  child: _buildUnconnectedHero(context),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                child: PrismSegmentedPill<int>(
                  compact: true,
                  selected: _tab,
                  onChanged: (v) {
                    if (v == 2) _ensureWebInitialized();
                    setState(() => _tab = v);
                  },
                  options: const [
                    PillOption(value: 0, label: '列表'),
                    PillOption(value: 1, label: '动态'),
                    PillOption(value: 2, label: '网页'),
                    PillOption(value: 3, label: '同步'),
                  ],
                ),
              ),
              Expanded(
                child: IndexedStack(
                  index: _tab,
                  children: [
                    _buildListTab(context),
                    _buildActivitiesTab(context),
                    _buildWebTab(context),
                    _buildSyncSettingsTab(context),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildProfileHeader(BuildContext context, AniListUser user) {
    final palette = context.nouveau;
    final scheme = palette.scheme;
    final textTheme = Theme.of(context).textTheme;
    final authBadge = widget.controller.isAniListAuthenticated ? '已授权' : '公开只读';

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: palette.goldStroke, width: 0.9),
      ),
      child: Row(
        children: [
          if (user.avatarUrl.isNotEmpty)
            ClipRRect(
              borderRadius: BorderRadius.circular(18),
              child: SizedBox(
                width: 56,
                height: 56,
                child: NouveauNetworkImage(
                  url: user.avatarUrl,
                  borderRadius: BorderRadius.circular(18),
                ),
              ),
            )
          else
            const AniListGlyphBadge(size: 56),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        user.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    NouveauFactPill(label: authBadge),
                  ],
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 12,
                  runSpacing: 4,
                  children: [
                    _statSpan(context, '${user.animeCount}', '部作品'),
                    _statSpan(context, '${user.episodesWatched}', '集已看'),
                    if (user.meanScore > 0)
                      _statSpan(
                        context,
                        user.meanScore.toStringAsFixed(0),
                        '均分',
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _statSpan(BuildContext context, String value, String unit) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Text.rich(
      TextSpan(
        children: [
          TextSpan(
            text: value,
            style: textTheme.labelLarge?.copyWith(
              color: scheme.primary,
              fontWeight: FontWeight.w700,
            ),
          ),
          TextSpan(
            text: ' $unit',
            style: textTheme.labelSmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildUnconnectedHero(BuildContext context) {
    final palette = context.nouveau;
    final scheme = palette.scheme;
    final textTheme = Theme.of(context).textTheme;

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: palette.goldStroke, width: 0.9),
      ),
      child: Row(
        children: [
          const AniListGlyphBadge(size: 50),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '连接 AniList 生态',
                  style: textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  '同步追番进度、公布观看动态，或在应用内直接浏览 AniList',
                  style: textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          NouveauTheaterPrimaryPill(
            label: '连接',
            onTap: () async {
              await showAniListConnectSheet(context, widget.controller);
              if (mounted) await _loadData();
            },
          ),
        ],
      ),
    );
  }

  Widget _buildListTab(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    if (widget.controller.anilistUser == null) {
      return NouveauCrestEmptyState(
        title: '尚未绑定 AniList 账号',
        subtitle: '连接后即可在这里管理追番列表与一键 +1 进度',
        actionIcon: Icons.link_rounded,
        actionLabel: '连接 AniList',
        onAction: () async {
          await showAniListConnectSheet(context, widget.controller);
          if (mounted) await _loadData();
        },
      );
    }

    if (_loading && _entries.isEmpty) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2.2));
    }
    if (_error != null && _entries.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(_error!, style: textTheme.bodySmall?.copyWith(color: scheme.error)),
        ),
      );
    }

    final filtered = _statusFilter == null
        ? _entries
        : _entries.where((e) => e.status == _statusFilter).toList();

    return Column(
      children: [
        SizedBox(
          height: 38,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            children: [
              _filterChip(context, null, '全部 (${_entries.length})'),
              for (final st in AniListMediaStatus.values)
                _filterChip(
                  context,
                  st,
                  '${st.labelZh} (${_entries.where((e) => e.status == st).length})',
                ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Expanded(
          child: filtered.isEmpty
              ? const NouveauCrestEmptyState(
                  title: '该分类下暂无作品',
                  subtitle: '切换状态筛选或在番剧详情页同步记录',
                )
              : RefreshIndicator(
                  onRefresh: _loadData,
                  child: ListView.separated(
                    physics: const BouncingScrollPhysics(
                      parent: AlwaysScrollableScrollPhysics(),
                    ),
                    padding: EdgeInsets.fromLTRB(
                      16,
                      4,
                      16,
                      MediaQuery.paddingOf(context).bottom + 24,
                    ),
                    itemCount: filtered.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 10),
                    itemBuilder: (context, index) {
                      final item = filtered[index];
                      final ratio = (item.totalEpisodes != null &&
                              item.totalEpisodes! > 0)
                          ? (item.progress / item.totalEpisodes!).clamp(0.0, 1.0)
                          : null;
                      final epLabel = item.totalEpisodes != null
                          ? '${item.progress} / ${item.totalEpisodes} 集'
                          : 'EP ${item.progress}';
                      return Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: scheme.surfaceContainerLow,
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(
                            color: context.nouveau.goldStroke,
                            width: 0.8,
                          ),
                        ),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(16),
                          onTap: () {
                            if (Platform.isAndroid) {
                              _ensureWebInitialized();
                              _webController?.loadRequest(
                                Uri.parse(item.siteUrl),
                              );
                              setState(() => _tab = 2);
                            } else {
                              ShioriShare.openExternalUrl(item.siteUrl);
                            }
                          },
                          child: Row(
                            children: [
                              SizedBox(
                                width: 46,
                                height: 64,
                                child: NouveauNetworkImage(
                                  url: item.coverUrl,
                                  borderRadius: BorderRadius.circular(10),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      item.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: textTheme.titleSmall?.copyWith(
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      [
                                        item.status.labelZh,
                                        epLabel,
                                        if (item.score > 0)
                                          '★ ${item.score.toStringAsFixed(1)}',
                                      ].join(' · '),
                                      style: textTheme.labelSmall?.copyWith(
                                        color: scheme.onSurfaceVariant,
                                      ),
                                    ),
                                    if (ratio != null) ...[
                                      const SizedBox(height: 8),
                                      ClipRRect(
                                        borderRadius:
                                            BorderRadius.circular(999),
                                        child: LinearProgressIndicator(
                                          value: ratio,
                                          minHeight: 3.5,
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                              if (widget.controller.isAniListAuthenticated &&
                                  (item.totalEpisodes == null ||
                                      item.progress < item.totalEpisodes!)) ...[
                                const SizedBox(width: 8),
                                NouveauTheaterRoutePill(
                                  label: '+1',
                                  onTap: () => _incrementEpisode(item),
                                ),
                              ],
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
        ),
      ],
    );
  }

  Widget _filterChip(
    BuildContext context,
    AniListMediaStatus? status,
    String label,
  ) {
    final selected = _statusFilter == status;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: ChoiceChip(
        label: Text(label),
        selected: selected,
        onSelected: (_) => setState(() => _statusFilter = status),
      ),
    );
  }

  Widget _buildActivitiesTab(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    if (widget.controller.anilistUser == null) {
      return const NouveauCrestEmptyState(
        title: '连接后可查看公开动态',
        subtitle: '展示你的 AniList 追番记录流与公开发布的观影动态',
      );
    }
    if (_loading && _activities.isEmpty) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2.2));
    }
    if (_activities.isEmpty) {
      return NouveauCrestEmptyState(
        title: '暂无公开动态',
        subtitle: '同步番剧进度或手动发布动态后将展示在这里',
        actionIcon: widget.controller.isAniListAuthenticated
            ? Icons.edit_note_rounded
            : null,
        actionLabel:
            widget.controller.isAniListAuthenticated ? '发布第一条动态' : null,
        onAction: widget.controller.isAniListAuthenticated ? _openComposer : null,
      );
    }

    return RefreshIndicator(
      onRefresh: _loadData,
      child: ListView.separated(
        physics: const BouncingScrollPhysics(
          parent: AlwaysScrollableScrollPhysics(),
        ),
        padding: EdgeInsets.fromLTRB(
          16,
          4,
          16,
          MediaQuery.paddingOf(context).bottom + 24,
        ),
        itemCount: _activities.length,
        separatorBuilder: (_, _) => const SizedBox(height: 10),
        itemBuilder: (context, index) {
          final act = _activities[index];
          return Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerLow,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: context.nouveau.goldStroke, width: 0.8),
            ),
            child: InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: act.siteUrl.isEmpty
                  ? null
                  : () {
                      if (Platform.isAndroid) {
                        _ensureWebInitialized();
                        _webController?.loadRequest(Uri.parse(act.siteUrl));
                        setState(() => _tab = 2);
                      } else {
                        ShioriShare.openExternalUrl(act.siteUrl);
                      }
                    },
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (act.mediaCoverUrl.isNotEmpty)
                    SizedBox(
                      width: 38,
                      height: 52,
                      child: NouveauNetworkImage(
                        url: act.mediaCoverUrl,
                        borderRadius: BorderRadius.circular(8),
                      ),
                    )
                  else
                    PrismGlyphBadge(
                      icon: act.kind == 'list'
                          ? Icons.play_arrow_rounded
                          : Icons.chat_bubble_outline_rounded,
                      color: scheme.primary,
                    ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          act.mediaTitle.isNotEmpty ? act.mediaTitle : '公开动态',
                          style: textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          act.summary,
                          style: textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                            height: 1.45,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildWebTab(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final user = widget.controller.anilistUser;

    if (!Platform.isAndroid) {
      final links = <({String label, String url, IconData icon})>[
        (
          label: user != null ? '个人主页 (${user.name})' : 'AniList 首页',
          url: _defaultWebUrl,
          icon: Icons.person_outline_rounded,
        ),
        (
          label: '我的动画列表',
          url: user != null
              ? 'https://anilist.co/user/${user.name}/animelist'
              : 'https://anilist.co/search/anime',
          icon: Icons.list_alt_rounded,
        ),
        (
          label: '发现与当季新番',
          url: 'https://anilist.co/search/anime/trending',
          icon: Icons.explore_outlined,
        ),
        (
          label: 'AniList 开发者设置',
          url: 'https://anilist.co/settings/developer',
          icon: Icons.key_rounded,
        ),
      ];
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
        children: [
          PrismGroupedCard(
            header: const PrismSectionHeader(
              title: 'AniList 网页直达',
              icon: Icons.public_rounded,
            ),
            children: [
              for (final link in links)
                PrismListRow(
                  onTap: () => ShioriShare.openExternalUrl(link.url),
                  leading: PrismGlyphBadge(icon: link.icon),
                  title: link.label,
                  subtitle: link.url,
                  trailing: const Icon(Icons.open_in_new_rounded, size: 18),
                ),
            ],
          ),
        ],
      );
    }

    _ensureWebInitialized();
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: Row(
            children: [
              IconButton(
                tooltip: '后退',
                onPressed: () async {
                  if (await _webController?.canGoBack() == true) {
                    await _webController?.goBack();
                  }
                },
                icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 16),
              ),
              IconButton(
                tooltip: '首页',
                onPressed: () => _webController?.loadRequest(
                  Uri.parse(_defaultWebUrl),
                ),
                icon: const Icon(Icons.home_outlined, size: 18),
              ),
              IconButton(
                tooltip: '刷新',
                onPressed: () => _webController?.reload(),
                icon: const Icon(Icons.refresh_rounded, size: 18),
              ),
              const Spacer(),
              if (_webLoading)
                const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              const SizedBox(width: 8),
              NouveauTheaterRoutePill(
                icon: Icons.open_in_new_rounded,
                iconColor: scheme.primary,
                label: '外部浏览器',
                onTap: () => ShioriShare.openExternalUrl(_currentWebUrl),
              ),
            ],
          ),
        ),
        Expanded(
          child: ClipRRect(
            borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
            child: _webController != null
                ? WebViewWidget(controller: _webController!)
                : const SizedBox.shrink(),
          ),
        ),
      ],
    );
  }

  Widget _buildSyncSettingsTab(BuildContext context) {
    final controller = widget.controller;
    final scheme = Theme.of(context).colorScheme;

    return ListView(
      physics: const BouncingScrollPhysics(),
      padding: EdgeInsets.fromLTRB(
        16,
        4,
        16,
        MediaQuery.paddingOf(context).bottom + 32,
      ),
      children: [
        PrismGroupedCard(
          header: const PrismSectionHeader(
            title: '同步偏好',
            icon: Icons.tune_rounded,
          ),
          children: [
            if (controller.isAniListAuthenticated) ...[
              PrismListRow(
                leading: const PrismGlyphBadge(icon: Icons.auto_mode_rounded),
                title: '播放自动同步进度',
                subtitle: '观看超过 80% 时自动更新 AniList 集数',
                trailing: Switch.adaptive(
                  value: controller.anilistAutoSync,
                  onChanged: controller.setAniListAutoSync,
                ),
              ),
              PrismListRow(
                leading: const PrismGlyphBadge(icon: Icons.public_rounded),
                title: '同步时公开到动态流',
                subtitle: '关闭后仅更新列表，不公开展示观看动态',
                trailing: Switch.adaptive(
                  value: controller.anilistPublicUpdates,
                  onChanged: controller.setAniListPublicUpdates,
                ),
              ),
            ],
            PrismListRow(
              onTap: () async {
                await showAniListConnectSheet(context, controller);
                if (mounted) await _loadData();
              },
              leading: const AniListGlyphBadge(),
              title: controller.anilistUser == null ? '连接 AniList 账号' : '切换账号或更新 Token',
              subtitle: controller.isAniListAuthenticated
                  ? '已授权同步与公开动态权限'
                  : '支持 OAuth2 Token 授权或公开用户名只读绑定',
              trailing: const Icon(Icons.chevron_right_rounded, size: 18),
            ),
            if (controller.anilistUser != null)
              PrismListRow(
                onTap: () async {
                  await controller.disconnectAniList();
                  if (mounted) await _loadData();
                },
                leading: PrismGlyphBadge(
                  icon: Icons.logout_rounded,
                  color: scheme.error,
                ),
                title: '断开当前连接',
                subtitle: '仅清除本地保存的 Token 与绑定信息',
              ),
          ],
        ),
      ],
    );
  }
}
