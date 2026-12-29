import 'package:flutter/material.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/anilist/airing.dart';
import 'package:shiori/ui/anilist/cast.dart';
import 'package:shiori/ui/anilist/common.dart';
import 'package:shiori/ui/anilist/community.dart';
import 'package:shiori/ui/anilist/discover.dart';
import 'package:shiori/ui/anilist/library.dart';
import 'package:shiori/ui/anilist/navigation.dart';
import 'package:shiori/ui/anilist/notifications.dart';
import 'package:shiori/ui/anilist/profile_editor.dart';
import 'package:shiori/ui/widgets/anilist_icon.dart';
import 'package:shiori/ui/widgets/shiori_toast.dart';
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
      if (mounted) showErrorToast(context, aniListError(context, e));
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
        if (_tab == _Pane.library || _tab == _Pane.discover)
          NouveauIconButton(
            tooltip: context.tr('追番日程', 'Airing calendar'),
            icon: const Icon(Icons.calendar_month_outlined, size: 21),
            onPressed: () => pushAniListPage(
              context,
              AniListAiringScreen(controller: controller),
            ),
          ),
        if (user != null && controller.isAniListAuthenticated)
          NouveauIconButton(
            tooltip: context.tr('通知', 'Notifications'),
            icon: Badge.count(
              count: user.unreadNotifications,
              isLabelVisible: user.unreadNotifications > 0,
              child: const Icon(Icons.notifications_outlined, size: 21),
            ),
            onPressed: _notifications,
          ),
        if (user != null)
          Tooltip(
            message: (context.isChinese
                ? '查看 ${user.name} 的主页'
                : 'View ${user.name}’s profile'),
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
          NouveauButton(
            variant: NouveauButtonVariant.text,
            onPressed: () => showAniListConnectSheet(context, controller),
            label: Text(context.tr('连接', 'Connect')),
          ),
        NouveauIconButton(
          tooltip: context.tr('刷新数据', 'Refresh'),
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
                NouveauTabs<_Pane>.segmented(
                  padding: EdgeInsets.fromLTRB(
                    inset,
                    compact ? 4 : 6,
                    inset,
                    12,
                  ),

                  selected: _tab,
                  onSelect: _select,
                  options: {
                    _Pane.discover: context.tr('发现', 'Discover'),
                    _Pane.library: context.tr('列表', 'Lists'),
                    _Pane.favourites: context.tr('喜欢', 'Favorites'),
                    _Pane.activity: context.tr('动态', 'Activity'),
                    _Pane.sync: context.tr('同步', 'Sync'),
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
        title: tab == _Pane.library
            ? context.tr('连接后管理你的列表', 'Connect to manage your lists')
            : context.tr('查看喜欢的作品与人物', 'Explore your favorites'),
        subtitle: context.tr(
          '可授权同步，也可输入用户名只读浏览',
          'Sign in to sync, or browse a public profile by username.',
        ),
        actionLabel: context.tr('连接 AniList', 'Connect AniList'),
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
                PrismSectionHeader(
                  title: context.tr('连接 AniList 生态', 'Connect AniList'),
                  icon: ShioriIcons.anilist,
                ),
                const SizedBox(height: 10),
                Text(
                  controller.store.aniListAccountUnavailable
                      ? context.tr(
                          '本机未能恢复上次的授权。请解锁设备后重新打开，或重新连接 AniList。',
                          'Couldn’t restore your session. Unlock your device and try again, or reconnect AniList.',
                        )
                      : context.tr(
                          '授权后可以同步进度、喜欢角色和作品、参与讨论。只看公开主页也可以用用户名连接。',
                          'Sign in to sync progress, add favorites and join discussions. Enter a username to browse a public profile.',
                        ),
                  style: text.bodyMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 16),
                NouveauVineButton(
                  label: context.tr('连接 AniList', 'Connect AniList'),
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
                                  ? context.tr('已授权', 'Connected')
                                  : controller.aniListAuthorizationExpired
                                  ? context.tr(
                                      '授权已过期 · 公开只读',
                                      'Session expired · Read-only',
                                    )
                                  : context.tr('公开只读', 'Read-only'),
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
                      NouveauFactPill(
                        label: (context.isChinese
                            ? '${user.animeCount} 部动画'
                            : '${user.animeCount} anime'),
                      ),
                      NouveauFactPill(
                        label: (context.isChinese
                            ? '${user.episodesWatched} 集已看'
                            : '${user.episodesWatched} episodes watched'),
                      ),
                      NouveauFactPill(
                        label: (context.isChinese
                            ? '${user.daysWatched.toStringAsFixed(1)} 天'
                            : '${user.daysWatched.toStringAsFixed(1)} days'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 20),
          PrismGroupedCard(
            header: PrismSectionHeader(
              title: context.tr('同步偏好', 'Sync preferences'),
              icon: Icons.tune_rounded,
            ),
            children: [
              if (auth) ...[
                PrismListRow(
                  leading: const PrismGlyphBadge(
                    icon: Icons.manage_accounts_outlined,
                  ),
                  title: context.tr('编辑资料', 'Edit profile'),
                  subtitle: context.tr(
                    '主页、显示语言、留言与通知',
                    'Profile, languages, messages and alerts',
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded, size: 18),
                  onTap: () => openAniListEditor(context, controller),
                ),
                PrismListRow(
                  leading: const PrismGlyphBadge(
                    icon: Icons.notifications_outlined,
                  ),
                  title: context.tr('AniList 通知', 'AniList notifications'),
                  subtitle: user.unreadNotifications > 0
                      ? (context.isChinese
                            ? '${user.unreadNotifications} 条未读'
                            : '${user.unreadNotifications} unread')
                      : context.tr(
                          '查看互动、开播和作品更新',
                          'Social activity, airing alerts and title updates',
                        ),
                  trailing: const Icon(Icons.chevron_right_rounded, size: 18),
                  onTap: _notifications,
                ),
                PrismListRow(
                  leading: const PrismGlyphBadge(icon: Icons.auto_mode_rounded),
                  title: context.tr('播放自动同步进度', 'Sync watch progress'),
                  subtitle: context.tr(
                    '观看超过 80% 后更新 AniList，保留更高的进度',
                    'Update AniList after watching 80% of an episode. Keep any higher progress.',
                  ),
                  trailing: Switch.adaptive(
                    value: controller.anilistAutoSync,
                    onChanged: (value) => reportAction(
                      context,
                      () => controller.setAniListAutoSync(value),
                      isRelevant: () => controller.anilistAutoSync == value,
                      success: value
                          ? context.tr(
                              '已开启 AniList 自动同步',
                              'AniList auto-sync enabled',
                            )
                          : context.tr(
                              '已暂停 AniList 自动同步',
                              'AniList auto-sync paused',
                            ),
                      failure: context.tr(
                        '自动同步设置仅本次有效',
                        'Auto-sync settings apply to this session only.',
                      ),
                    ),
                  ),
                ),
                PrismListRow(
                  leading: const PrismGlyphBadge(icon: Icons.public_rounded),
                  title: context.tr('默认公开记录', 'Make new entries public'),
                  subtitle: context.tr(
                    '新记录默认设为公开，已有私密条目保持私密',
                    'Existing private entries will stay private.',
                  ),
                  trailing: Switch.adaptive(
                    value: controller.anilistPublicUpdates,
                    onChanged: (value) => reportAction(
                      context,
                      () => controller.setAniListPublicUpdates(value),
                      isRelevant: () =>
                          controller.anilistPublicUpdates == value,
                      success: value
                          ? context.tr('新记录将默认公开', 'New entries will be public')
                          : context.tr(
                              '新记录将默认设为私密',
                              'New entries will be private',
                            ),
                      failure: context.tr(
                        '隐私设置仅本次有效，重启后请再次确认',
                        'Privacy settings apply to this session only. Check them after restarting.',
                      ),
                    ),
                  ),
                ),
              ],
              PrismListRow(
                leading: const AniListGlyphBadge(),
                title: auth
                    ? context.tr(
                        '切换账号或更新 Token',
                        'Switch accounts or update token',
                      )
                    : controller.aniListAuthorizationExpired
                    ? context.tr('重新授权 AniList', 'Reconnect AniList')
                    : context.tr(
                        '授权同步或切换账号',
                        'Sign in to sync or switch accounts',
                      ),
                trailing: const Icon(Icons.chevron_right_rounded, size: 18),
                onTap: () => showAniListConnectSheet(context, controller),
              ),
              PrismListRow(
                leading: PrismGlyphBadge(
                  icon: Icons.logout_rounded,
                  color: scheme.error,
                ),
                title: context.tr('断开当前连接', 'Disconnect'),
                subtitle: context.tr(
                  '只清除本地的授权与绑定信息',
                  'Remove credentials and account links from this device.',
                ),
                onTap: () => reportAction(
                  context,
                  controller.disconnectAniList,
                  success: context.tr(
                    '已断开 AniList 连接',
                    'Disconnected from AniList',
                  ),
                  failure: context.tr(
                    '断开连接时出错，请重试',
                    'Could not disconnect. Try again.',
                  ),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }
}
