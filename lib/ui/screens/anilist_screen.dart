import 'package:flutter/material.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/anilist/cast.dart';
import 'package:shiori/ui/anilist/common.dart';
import 'package:shiori/ui/anilist/community.dart';
import 'package:shiori/ui/anilist/discover.dart';
import 'package:shiori/ui/anilist/library.dart';
import 'package:shiori/ui/anilist/navigation.dart';
import 'package:shiori/ui/anilist/notifications.dart';
import 'package:shiori/ui/widgets/anilist_icon.dart';
import 'package:shiori/ui/widgets/anilist_sheets.dart';

enum _Pane { discover, library, favourites, activity, sync }

/// Native AniList hub shared by the dock and settings. Each pane is visited
/// lazily and retains its own filters and scroll offset for the same viewer.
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
  late _Pane _tab;
  final _visited = <_Pane>{};
  final _refresh = <_Pane, int>{};
  late int _epoch;
  bool _refreshing = false;
  AppController get controller => widget.controller;

  @override
  void initState() {
    super.initState();
    _epoch = controller.aniListSession.epoch;
    _tab = widget.embedded
        ? (controller.hasAniListProfile ? _Pane.library : _Pane.discover)
        : _Pane.sync;
    _visited.add(_tab);
    controller.aniListSession.addListener(_accountChanged);
  }

  @override
  void dispose() {
    controller.aniListSession.removeListener(_accountChanged);
    super.dispose();
  }

  void _accountChanged() {
    if (_epoch == controller.aniListSession.epoch) return;
    setState(() {
      _epoch = controller.aniListSession.epoch;
      _visited
        ..clear()
        ..add(_tab);
    });
  }

  void _select(_Pane tab) {
    if (tab == _tab) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _tab = tab;
      _visited.add(tab);
    });
  }

  void _notifications() => pushAniListPage(
    context,
    AniListNotificationsScreen(controller: controller),
  );

  Future<void> _reload() async {
    if (_refreshing) return;
    final tab = _tab;
    setState(() {
      _refreshing = true;
      _refresh[tab] = (_refresh[tab] ?? 0) + 1;
    });
    try {
      if (tab != _Pane.discover && controller.hasAniListProfile) {
        await controller.refreshAniListProfile();
      }
    } catch (e) {
      if (mounted) aniListToast(context, aniListError(e));
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  AniListRef _userRef(AniListUser user) => AniListRef(
    kind: AniListKind.user,
    id: user.id,
    name: user.name,
    imageUrl: user.avatarUrl,
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final user = controller.anilistUser;
      final scheme = context.nouveau.scheme;
      final actions = <Widget>[
        if (user != null && controller.isAniListAuthenticated)
          IconButton(
            tooltip: '通知',
            icon: Badge.count(
              count: user.unreadNotifications,
              isLabelVisible: user.unreadNotifications > 0,
              child: const Icon(Icons.notifications_outlined, size: 21),
            ),
            onPressed: _notifications,
          ),
        if (user != null)
          Tooltip(
            message: '查看 ${user.name} 的主页',
            child: PrismPress(
              onTap: () => openAniListRef(context, controller, _userRef(user)),
              child: Padding(
                padding: const EdgeInsets.all(6),
                child: AniListPortrait(
                  _userRef(user),
                  width: 34,
                  height: 34,
                  radius: 12,
                ),
              ),
            ),
          )
        else if (_tab != _Pane.sync)
          TextButton(
            onPressed: () => showAniListConnectSheet(context, controller),
            child: const Text('连接'),
          ),
        IconButton(
          tooltip: '刷新数据',
          onPressed: _refreshing ? null : _reload,
          icon: const Icon(Icons.refresh_rounded, size: 20),
        ),
      ];
      final title = Row(
        children: [
          AniListIcon(size: 22, color: scheme.primary),
          const SizedBox(width: 9),
          Flexible(
            child: Text(
              'AniList',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(
                context,
              ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
            ),
          ),
        ],
      );
      final body = LayoutBuilder(
        builder: (context, box) {
          final compact =
              box.maxHeight < 440 ||
              MediaQuery.viewInsetsOf(context).bottom > 0;
          final inset = NouveauPosterLayout.inset(box.maxWidth);
          final clearance =
              widget.embedded && MediaQuery.sizeOf(context).width < 840
              ? 116.0
              : 32.0;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (widget.embedded && !compact)
                Padding(
                  padding: EdgeInsets.fromLTRB(inset, 8, inset - 6, 4),
                  child: Row(
                    children: [
                      Expanded(child: title),
                      ...actions,
                    ],
                  ),
                ),
              if (box.maxHeight > 180)
                AniListTabs<_Pane>(
                  padding: EdgeInsets.fromLTRB(
                    inset,
                    compact ? 4 : 6,
                    inset,
                    12,
                  ),
                  segmented: true,
                  value: _tab,
                  onChanged: _select,
                  values: const {
                    _Pane.discover: '发现',
                    _Pane.library: '列表',
                    _Pane.favourites: '喜欢',
                    _Pane.activity: '动态',
                    _Pane.sync: '同步',
                  },
                ),
              Expanded(
                child: IndexedStack(
                  index: _tab.index,
                  sizing: StackFit.expand,
                  children: [
                    for (final tab in _Pane.values)
                      if (_visited.contains(tab))
                        TickerMode(
                          key: ValueKey((
                            tab,
                            tab == _Pane.discover ? 0 : _epoch,
                          )),
                          enabled: tab == _tab,
                          child: _page(tab, user, inset, clearance),
                        )
                      else
                        const SizedBox.shrink(),
                  ],
                ),
              ),
            ],
          );
        },
      );
      if (widget.embedded) return body;
      return Scaffold(
        backgroundColor: scheme.surface,
        appBar: AppBar(
          titleSpacing: 0,
          backgroundColor: scheme.surface,
          scrolledUnderElevation: 0,
          title: title,
          actions: actions,
        ),
        body: SafeArea(top: false, child: body),
      );
    },
  );

  Widget _page(_Pane tab, AniListUser? user, double inset, double bottom) {
    final refresh = _refresh[tab] ?? 0;
    if (user == null && (tab == _Pane.library || tab == _Pane.favourites)) {
      return NouveauCrestEmptyState(
        title: tab == _Pane.library ? '连接后管理你的列表' : '查看喜欢的作品与人物',
        subtitle: '可授权同步，也可输入用户名只读浏览',
        actionLabel: '连接 AniList',
        actionIcon: Icons.link_rounded,
        onAction: () => showAniListConnectSheet(context, controller),
        bottomPadding: bottom,
        crestSize: 68,
      );
    }
    return switch (tab) {
      _Pane.discover => AniListDiscover(
        controller: controller,
        bottom: bottom,
        refresh: refresh,
      ),
      _Pane.library => AniListLibrary(
        controller: controller,
        userId: user!.id,
        bottom: bottom,
        refresh: refresh,
      ),
      _Pane.favourites => AniListFavourites(
        controller: controller,
        userId: user!.id,
        bottom: bottom,
        refresh: refresh,
      ),
      _Pane.activity => AniListFeed(
        controller: controller,
        bottom: bottom,
        refresh: refresh,
      ),
      _Pane.sync => _settings(user, inset, bottom),
    };
  }

  Widget _settings(AniListUser? user, double inset, double bottom) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final auth = controller.isAniListAuthenticated;
    return ListView(
      padding: EdgeInsets.fromLTRB(inset, 4, inset, bottom),
      physics: const AlwaysScrollableScrollPhysics(),
      children: [
        if (user == null)
          NouveauVineCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const PrismSectionHeader(
                  title: '连接 AniList 生态',
                  icon: ShioriIcons.anilist,
                ),
                const SizedBox(height: 10),
                Text(
                  controller.store.aniListAccountUnavailable
                      ? '本机未能恢复上次的授权。请解锁设备后重新打开，或重新连接 AniList。'
                      : '授权后可以同步进度、喜欢角色和作品、参与讨论。只看公开主页也可以用用户名连接。',
                  style: text.bodyMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 16),
                NouveauVineButton(
                  label: '连接 AniList',
                  icon: Icons.link_rounded,
                  onPressed: () => showAniListConnectSheet(context, controller),
                ),
              ],
            ),
          )
        else ...[
          PrismPress(
            onTap: () => openAniListRef(context, controller, _userRef(user)),
            child: NouveauVineCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      AniListPortrait(
                        _userRef(user),
                        width: 54,
                        height: 54,
                        radius: 18,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              user.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: text.titleMedium,
                            ),
                            Text(
                              auth
                                  ? '已授权'
                                  : controller.aniListAuthorizationExpired
                                  ? '授权已过期 · 公开只读'
                                  : '公开只读',
                              style: text.labelSmall?.copyWith(
                                color: scheme.primary,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const Icon(Icons.chevron_right_rounded),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      NouveauFactPill(label: '${user.animeCount} 部动画'),
                      NouveauFactPill(label: '${user.episodesWatched} 集已看'),
                      NouveauFactPill(
                        label: '${user.daysWatched.toStringAsFixed(1)} 天',
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 20),
          PrismGroupedCard(
            header: const PrismSectionHeader(
              title: '同步偏好',
              icon: Icons.tune_rounded,
            ),
            children: [
              if (auth) ...[
                PrismListRow(
                  leading: const PrismGlyphBadge(
                    icon: Icons.notifications_outlined,
                  ),
                  title: 'AniList 通知',
                  subtitle: user.unreadNotifications > 0
                      ? '${user.unreadNotifications} 条未读'
                      : '查看互动、开播和作品更新',
                  trailing: const Icon(Icons.chevron_right_rounded, size: 18),
                  onTap: _notifications,
                ),
                PrismListRow(
                  leading: const PrismGlyphBadge(icon: Icons.auto_mode_rounded),
                  title: '播放自动同步进度',
                  subtitle: '观看超过 80% 后更新 AniList，保留更高的进度',
                  trailing: Switch.adaptive(
                    value: controller.anilistAutoSync,
                    onChanged: controller.setAniListAutoSync,
                  ),
                ),
                PrismListRow(
                  leading: const PrismGlyphBadge(icon: Icons.public_rounded),
                  title: '默认公开记录',
                  subtitle: '新记录默认设为公开，已有私密条目保持私密',
                  trailing: Switch.adaptive(
                    value: controller.anilistPublicUpdates,
                    onChanged: controller.setAniListPublicUpdates,
                  ),
                ),
              ],
              PrismListRow(
                leading: const AniListGlyphBadge(),
                title: auth
                    ? '切换账号或更新 Token'
                    : controller.aniListAuthorizationExpired
                    ? '重新授权 AniList'
                    : '授权同步或切换账号',
                trailing: const Icon(Icons.chevron_right_rounded, size: 18),
                onTap: () => showAniListConnectSheet(context, controller),
              ),
              PrismListRow(
                leading: PrismGlyphBadge(
                  icon: Icons.logout_rounded,
                  color: scheme.error,
                ),
                title: '断开当前连接',
                subtitle: '只清除本地的授权与绑定信息',
                onTap: controller.disconnectAniList,
              ),
            ],
          ),
        ],
      ],
    );
  }
}
