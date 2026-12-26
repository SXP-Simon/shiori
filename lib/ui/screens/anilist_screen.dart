import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/screens/anilist_media_detail_screen.dart';
import 'package:shiori/ui/widgets/anilist_icon.dart';
import 'package:shiori/ui/widgets/anilist_sheets.dart';

/// 100% native in-app AniList ecosystem hub (no embedded WebView):
/// - 列表: user's anime list with status filter, progress bar, quick +1
/// - 动态: personal & global AniList activity feed with in-app likes & post composer
/// - 发现: native AniList Trending / Seasonal / Top Rated & live search
/// - 同步: auto-sync & public activity controls
class AniListScreen extends StatefulWidget {
  const AniListScreen({
    super.key,
    required this.controller,
    this.embedded = false,
  });

  final AppController controller;
  final bool embedded;

  @override
  State<AniListScreen> createState() => _AniListScreenState();
}

class _AniListScreenState extends State<AniListScreen> {
  int _tab = 0; // 0: 列表, 1: 动态, 2: 发现, 3: 同步
  AniListMediaStatus? _statusFilter;
  bool _globalActivities = false;

  bool _loading = false;
  String? _error;
  List<AniListListItem> _entries = const [];
  List<AniListActivityItem> _activities = const [];

  // Native AniList Discover state
  int _discoverMode = 0; // 0: 热播, 1: 本季, 2: 高分
  final TextEditingController _searchCtrl = TextEditingController();
  Timer? _searchDebounce;
  bool _discoverLoading = false;
  String? _discoverError;
  List<AniListMediaInfo> _discoverItems = const [];
  bool _discoverLoadedOnce = false;

  @override
  void initState() {
    super.initState();
    // When opened as a primary tab without a linked account, land directly on
    // native AniList Discover so the screen feels rich and immediately usable.
    if (widget.embedded && widget.controller.anilistUser == null) {
      _tab = 2;
      _loadDiscover();
    } else {
      _loadUserData();
    }
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  ({String season, int year}) _currentSeason() {
    final now = DateTime.now();
    final season = switch (now.month) {
      1 || 2 || 3 => 'WINTER',
      4 || 5 || 6 => 'SPRING',
      7 || 8 || 9 => 'SUMMER',
      _ => 'FALL',
    };
    return (season: season, year: now.year);
  }

  Future<void> _loadUserData() async {
    final user = widget.controller.anilistUser;
    if (user == null && !_globalActivities) {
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
      final futures = <Future<Object>>[
        if (user != null)
          widget.controller.anilist.fetchUserAnimeList(
            userId: user.id,
            token: token.isNotEmpty ? token : null,
          )
        else
          Future.value(const <AniListListItem>[]),
        widget.controller.anilist.fetchUserActivities(
          userId: _globalActivities ? null : user?.id,
          token: token.isNotEmpty ? token : null,
          perPage: 20,
        ),
      ];
      final results = await Future.wait<Object>(futures);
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

  Future<void> _loadDiscover() async {
    setState(() {
      _discoverLoading = true;
      _discoverError = null;
      _discoverLoadedOnce = true;
    });
    try {
      final q = _searchCtrl.text.trim();
      final token = widget.controller.anilistToken;
      final cur = _currentSeason();
      final items = await widget.controller.anilist.browseAnime(
        sort: switch (_discoverMode) {
          0 => 'TRENDING_DESC',
          1 => 'POPULARITY_DESC',
          _ => 'SCORE_DESC',
        },
        search: q.isNotEmpty ? q : null,
        season: (q.isEmpty && _discoverMode == 1) ? cur.season : null,
        seasonYear: (q.isEmpty && _discoverMode == 1) ? cur.year : null,
        token: token.isNotEmpty ? token : null,
      );
      if (!mounted) return;
      setState(() {
        _discoverItems = items;
        _discoverLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _discoverError = e.toString().replaceFirst('Bad state: ', '');
        _discoverLoading = false;
      });
    }
  }

  void _openMediaDetail(int mediaId, {String title = '', String cover = ''}) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => AniListMediaDetailScreen(
          controller: widget.controller,
          mediaId: mediaId,
          initialTitle: title,
          initialCoverUrl: cover,
        ),
      ),
    );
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
      await _loadUserData();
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

  Future<void> _toggleLike(int index) async {
    if (!widget.controller.isAniListAuthenticated) return;
    final act = _activities[index];
    try {
      final res = await widget.controller.anilist.toggleActivityLike(
        token: widget.controller.anilistToken,
        activityId: act.id,
      );
      if (!mounted) return;
      setState(() {
        final copy = List<AniListActivityItem>.from(_activities);
        copy[index] = act.copyWith(
          isLiked: res.isLiked,
          likeCount: res.likeCount,
        );
        _activities = copy;
      });
    } catch (_) {}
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
      await _loadUserData();
    }
  }

  double get _bottomClearance =>
      widget.embedded ? 112.0 : MediaQuery.paddingOf(context).bottom + 24.0;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final scheme = Theme.of(context).colorScheme;
        final textTheme = Theme.of(context).textTheme;
        final user = widget.controller.anilistUser;

        final bodyContent = LayoutBuilder(
          builder: (context, constraints) {
            final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
            final compactHeight = constraints.maxHeight < 460 ||
                (constraints.maxHeight < 660 && textScale >= 1.8);
            return Column(
              children: [
                if (widget.embedded && !compactHeight)
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                      16,
                      MediaQuery.paddingOf(context).top + 14,
                      12,
                      8,
                    ),
                    child: Row(
                      children: [
                        AniListIcon(size: 22, color: scheme.primary),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            'AniList',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.headlineSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        if (widget.controller.isAniListAuthenticated)
                          IconButton(
                            tooltip: '发布公开动态',
                            onPressed: _openComposer,
                            icon: Icon(
                              Icons.edit_note_rounded,
                              color: scheme.primary,
                            ),
                          ),
                        IconButton(
                          tooltip: '刷新数据',
                          onPressed: (_loading || _discoverLoading)
                              ? null
                              : () async {
                                  if (_tab == 2) {
                                    await _loadDiscover();
                                  } else {
                                    await widget.controller
                                        .refreshAniListProfile();
                                    await _loadUserData();
                                  }
                                },
                          icon: const Icon(Icons.refresh_rounded, size: 20),
                        ),
                      ],
                    ),
                  ),
                if (!compactHeight)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                    child: user != null
                        ? _buildProfileHeader(context, user)
                        : _buildUnconnectedHero(context),
                  ),
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    16,
                    compactHeight
                        ? (widget.embedded
                            ? MediaQuery.paddingOf(context).top + 8
                            : 4)
                        : 0,
                    16,
                    10,
                  ),
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: PrismSegmentedPill<int>(
                      compact: true,
                      selected: _tab,
                      onChanged: (v) {
                        setState(() => _tab = v);
                        if (v == 2 && !_discoverLoadedOnce) {
                          _loadDiscover();
                        } else if ((v == 0 || v == 1) &&
                            _entries.isEmpty &&
                            _activities.isEmpty &&
                            !_loading) {
                          _loadUserData();
                        }
                      },
                      options: const [
                        PillOption(value: 0, label: '列表'),
                        PillOption(value: 1, label: '动态'),
                        PillOption(value: 2, label: '发现'),
                        PillOption(value: 3, label: '同步'),
                      ],
                    ),
                  ),
                ),
                Expanded(
                  child: IndexedStack(
                    index: _tab,
                    children: [
                      _buildListTab(context),
                      _buildActivitiesTab(context),
                      _buildDiscoverTab(context),
                      _buildSyncSettingsTab(context),
                    ],
                  ),
                ),
              ],
            );
          },
        );

        if (widget.embedded) {
          return bodyContent;
        }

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
              IconButton(
                tooltip: '刷新数据',
                onPressed: (_loading || _discoverLoading)
                    ? null
                    : () async {
                        if (_tab == 2) {
                          await _loadDiscover();
                        } else {
                          await widget.controller.refreshAniListProfile();
                          await _loadUserData();
                        }
                      },
                icon: const Icon(Icons.refresh_rounded, size: 20),
              ),
              const SizedBox(width: 4),
            ],
          ),
          body: bodyContent,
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
                width: 54,
                height: 54,
                child: NouveauNetworkImage(
                  url: user.avatarUrl,
                  borderRadius: BorderRadius.circular(18),
                ),
              ),
            )
          else
            const AniListGlyphBadge(size: 54),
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
                    if (user.daysWatched >= 0.1)
                      _statSpan(
                        context,
                        user.daysWatched.toStringAsFixed(1),
                        '天',
                      ),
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
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  '同步追番进度、公布动态与原生热播发现',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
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
              if (mounted) await _loadUserData();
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
        subtitle: '连接后即可在这里管理追番列表、查看作品档案并一键 +1 追更',
        actionIcon: Icons.link_rounded,
        actionLabel: '连接 AniList',
        onAction: () async {
          await showAniListConnectSheet(context, widget.controller);
          if (mounted) await _loadUserData();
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
          child: Text(
            _error!,
            style: textTheme.bodySmall?.copyWith(color: scheme.error),
          ),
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
              _filterChip(null, '全部 (${_entries.length})'),
              for (final st in AniListMediaStatus.values)
                _filterChip(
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
                  onRefresh: _loadUserData,
                  child: ListView.separated(
                    physics: const BouncingScrollPhysics(
                      parent: AlwaysScrollableScrollPhysics(),
                    ),
                    padding: EdgeInsets.fromLTRB(
                      16,
                      4,
                      16,
                      _bottomClearance,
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
                          onTap: () => _openMediaDetail(
                            item.mediaId,
                            title: item.title,
                            cover: item.coverUrl,
                          ),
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

  Widget _filterChip(AniListMediaStatus? status, String label) {
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: ChoiceChip(
        label: Text(label),
        selected: _statusFilter == status,
        onSelected: (_) => setState(() => _statusFilter = status),
      ),
    );
  }

  Widget _buildActivitiesTab(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final hasUser = widget.controller.anilistUser != null;

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
          child: Align(
            alignment: Alignment.centerLeft,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  ChoiceChip(
                    label: const Text('我的动态'),
                    selected: !_globalActivities,
                    onSelected: (_) {
                      if (!_globalActivities) return;
                      setState(() => _globalActivities = false);
                      _loadUserData();
                    },
                  ),
                  const SizedBox(width: 8),
                  ChoiceChip(
                    label: const Text('全站广场'),
                    selected: _globalActivities,
                    onSelected: (_) {
                      if (_globalActivities) return;
                      setState(() => _globalActivities = true);
                      _loadUserData();
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
        Expanded(
          child: (!_globalActivities && !hasUser)
              ? const NouveauCrestEmptyState(
                  title: '连接后可查看个人动态',
                  subtitle: '或者切换到「全站广场」直接浏览社区最新追番动态',
                )
              : (_loading && _activities.isEmpty)
                  ? const Center(
                      child: CircularProgressIndicator(strokeWidth: 2.2),
                    )
                  : _activities.isEmpty
                      ? NouveauCrestEmptyState(
                          title: '暂无公开动态',
                          subtitle: '同步番剧进度或手动发布动态后将展示在这里',
                          actionIcon: widget.controller.isAniListAuthenticated
                              ? Icons.edit_note_rounded
                              : null,
                          actionLabel: widget.controller.isAniListAuthenticated
                              ? '发布第一条动态'
                              : null,
                          onAction: widget.controller.isAniListAuthenticated
                              ? _openComposer
                              : null,
                        )
                      : RefreshIndicator(
                          onRefresh: _loadUserData,
                          child: ListView.separated(
                            physics: const BouncingScrollPhysics(
                              parent: AlwaysScrollableScrollPhysics(),
                            ),
                            padding: EdgeInsets.fromLTRB(
                              16,
                              2,
                              16,
                              _bottomClearance,
                            ),
                            itemCount: _activities.length,
                            separatorBuilder: (_, _) =>
                                const SizedBox(height: 10),
                            itemBuilder: (context, index) {
                              final act = _activities[index];
                              return Container(
                                padding: const EdgeInsets.all(14),
                                decoration: BoxDecoration(
                                  color: scheme.surfaceContainerLow,
                                  borderRadius: BorderRadius.circular(20),
                                  border: Border.all(
                                    color: context.nouveau.goldStroke,
                                    width: 0.8,
                                  ),
                                ),
                                child: InkWell(
                                  borderRadius: BorderRadius.circular(14),
                                  onTap: act.mediaId != null && act.mediaId! > 0
                                      ? () => _openMediaDetail(
                                            act.mediaId!,
                                            title: act.mediaTitle,
                                            cover: act.mediaCoverUrl,
                                          )
                                      : null,
                                  child: Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      if (act.mediaCoverUrl.isNotEmpty)
                                        SizedBox(
                                          width: 40,
                                          height: 54,
                                          child: NouveauNetworkImage(
                                            url: act.mediaCoverUrl,
                                            borderRadius:
                                                BorderRadius.circular(8),
                                          ),
                                        )
                                      else
                                        PrismGlyphBadge(
                                          icon: act.kind == 'list'
                                              ? Icons.play_arrow_rounded
                                              : Icons
                                                  .chat_bubble_outline_rounded,
                                          color: scheme.primary,
                                        ),
                                      const SizedBox(width: 12),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            if (_globalActivities &&
                                                act.userName.isNotEmpty)
                                              Padding(
                                                padding: const EdgeInsets.only(
                                                  bottom: 2,
                                                ),
                                                child: Text(
                                                  act.userName,
                                                  style: textTheme.labelSmall
                                                      ?.copyWith(
                                                    color: scheme.primary,
                                                    fontWeight: FontWeight.w600,
                                                  ),
                                                ),
                                              ),
                                            Text(
                                              act.mediaTitle.isNotEmpty
                                                  ? act.mediaTitle
                                                  : '公开动态',
                                              style: textTheme.titleSmall
                                                  ?.copyWith(
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                            const SizedBox(height: 4),
                                            Text(
                                              act.summary,
                                              style: textTheme.bodySmall
                                                  ?.copyWith(
                                                color: scheme.onSurfaceVariant,
                                                height: 1.45,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      if (widget
                                          .controller.isAniListAuthenticated)
                                        InkWell(
                                          borderRadius:
                                              BorderRadius.circular(999),
                                          onTap: () => _toggleLike(index),
                                          child: Padding(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 6,
                                              vertical: 4,
                                            ),
                                            child: Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                Icon(
                                                  act.isLiked
                                                      ? Icons.favorite_rounded
                                                      : Icons
                                                          .favorite_border_rounded,
                                                  size: 16,
                                                  color: act.isLiked
                                                      ? scheme.primary
                                                      : scheme.onSurfaceVariant,
                                                ),
                                                if (act.likeCount > 0) ...[
                                                  const SizedBox(width: 3),
                                                  Text(
                                                    '${act.likeCount}',
                                                    style: textTheme.labelSmall
                                                        ?.copyWith(
                                                      color: act.isLiked
                                                          ? scheme.primary
                                                          : scheme
                                                              .onSurfaceVariant,
                                                    ),
                                                  ),
                                                ],
                                              ],
                                            ),
                                          ),
                                        ),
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

  Widget _buildDiscoverTab(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
          child: NouveauPillFieldSurface(
            child: Row(
              children: [
                Icon(
                  Icons.search_rounded,
                  size: 18,
                  color: scheme.onSurfaceVariant,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: _searchCtrl,
                    onChanged: (_) {
                      _searchDebounce?.cancel();
                      _searchDebounce = Timer(
                        const Duration(milliseconds: 420),
                        _loadDiscover,
                      );
                    },
                    onSubmitted: (_) => _loadDiscover(),
                    style: textTheme.labelMedium,
                    decoration: const InputDecoration(
                      isDense: true,
                      hintText: '搜索 AniList 番剧…',
                      filled: false,
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      contentPadding: EdgeInsets.zero,
                    ),
                  ),
                ),
                if (_searchCtrl.text.isNotEmpty)
                  GestureDetector(
                    onTap: () {
                      _searchCtrl.clear();
                      _loadDiscover();
                    },
                    child: Icon(
                      Icons.close_rounded,
                      size: 18,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
          ),
        ),
        if (_searchCtrl.text.trim().isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
            child: Align(
              alignment: Alignment.centerLeft,
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final pair in const [
                      (0, '正在热播'),
                      (1, '本季人气'),
                      (2, '高分殿堂'),
                    ])
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: ChoiceChip(
                          label: Text(pair.$2),
                          selected: _discoverMode == pair.$1,
                          onSelected: (_) {
                            if (_discoverMode == pair.$1) return;
                            setState(() => _discoverMode = pair.$1);
                            _loadDiscover();
                          },
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        Expanded(
          child: _discoverLoading && _discoverItems.isEmpty
              ? const Center(child: CircularProgressIndicator(strokeWidth: 2.2))
              : _discoverError != null && _discoverItems.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          _discoverError!,
                          style: textTheme.bodySmall?.copyWith(
                            color: scheme.error,
                          ),
                        ),
                      ),
                    )
                  : _discoverItems.isEmpty
                      ? const NouveauCrestEmptyState(
                          title: '没有找到匹配作品',
                          subtitle: '试试换一个英文或罗马音关键词',
                        )
                      : LayoutBuilder(
                          builder: (context, constraints) {
                            final layout = NouveauPosterLayout.of(
                              context,
                              constraints.maxWidth,
                            );
                            return RefreshIndicator(
                              onRefresh: _loadDiscover,
                              child: GridView.builder(
                                physics: const BouncingScrollPhysics(
                                  parent: AlwaysScrollableScrollPhysics(),
                                ),
                                padding: EdgeInsets.fromLTRB(
                                  layout.padding,
                                  4,
                                  layout.padding,
                                  _bottomClearance,
                                ),
                                itemCount: _discoverItems.length,
                                gridDelegate: layout.grid,
                                itemBuilder: (context, index) {
                                  final m = _discoverItems[index];
                                  final badge = m.averageScore != null
                                      ? '★ ${m.averageScore}%'
                                      : (m.episodes != null
                                          ? '${m.episodes} 集'
                                          : m.format);
                                  return NouveauPosterCard(
                                    title: m.bestTitle,
                                    posterUrl: m.coverUrl,
                                    fallbackUrl: m.bannerUrl,
                                    badgeFallback: badge,
                                    onTap: () => _openMediaDetail(
                                      m.id,
                                      title: m.bestTitle,
                                      cover: m.coverUrl,
                                    ),
                                  );
                                },
                              ),
                            );
                          },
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
        _bottomClearance + 8,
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
                if (mounted) await _loadUserData();
              },
              leading: const AniListGlyphBadge(),
              title: controller.anilistUser == null
                  ? '连接 AniList 账号'
                  : '切换账号或更新 Token',
              subtitle: controller.isAniListAuthenticated
                  ? '已授权同步与公开动态权限'
                  : '支持 OAuth2 Token 授权或公开用户名只读绑定',
              trailing: const Icon(Icons.chevron_right_rounded, size: 18),
            ),
            if (controller.anilistUser != null)
              PrismListRow(
                onTap: () async {
                  await controller.disconnectAniList();
                  if (mounted) await _loadUserData();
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
