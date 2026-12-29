import 'package:flutter/material.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/widgets/anilist_sheets.dart';

import 'cast.dart';
import 'common.dart';
import 'follow_requests.dart';
import 'navigation.dart';
import 'notification_types.dart';
import 'package:shiori/ui/widgets/shiori_toast.dart';
import 'profile_editor.dart';

class AniListNotificationsScreen extends StatefulWidget {
  const AniListNotificationsScreen({super.key, required this.controller});
  final AppController controller;

  @override
  State<AniListNotificationsScreen> createState() =>
      _AniListNotificationsScreenState();
}

class _AniListNotificationsScreenState
    extends State<AniListNotificationsScreen> {
  static const _requests = 'requests';
  String _filter = 'all';
  Object? _markingFor;
  AppController get controller => widget.controller;
  Object get _account => (controller, controller.aniListSession.epoch);

  Future<void> _markRead() async {
    final account = _account;
    if (_markingFor == account || !controller.isAniListAuthenticated) return;
    setState(() => _markingFor = account);
    try {
      await controller.markAniListNotificationsRead();
      if (mounted && account == _account) {
        showSuccessToast(
          context,
          context.tr('已将全部通知标为已读', 'Marked all notifications as read'),
        );
      }
    } catch (e) {
      if (mounted && account == _account) {
        showErrorToast(context, aniListError(context, e));
      }
    } finally {
      if (mounted && _markingFor == account) setState(() => _markingFor = null);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final signedIn = controller.isAniListAuthenticated;
      return AniListPageScaffold(
        title: context.tr('通知', 'Notifications'),
        actions: [
          if (signedIn)
            NouveauIconButton(
              tooltip: context.tr('通知偏好', 'Notification settings'),
              icon: const Icon(Icons.tune_rounded),
              onPressed: () => openAniListEditor(
                context,
                controller,
                initial: AniListEditTab.notifications,
              ),
            ),
          if (signedIn)
            NouveauIconButton(
              tooltip: context.tr('全部标为已读', 'Mark all as read'),
              onPressed: _markingFor == _account ? null : _markRead,
              icon: const Icon(Icons.done_all_rounded),
            ),
        ],
        child: !signedIn
            ? NouveauCrestEmptyState(
                title: context.tr('授权后查看通知', 'Sign in to see notifications'),
                actionLabel: context.tr('连接 AniList', 'Connect AniList'),
                actionIcon: Icons.link_rounded,
                onAction: () => showAniListConnectSheet(context, controller),
              )
            : LayoutBuilder(
                builder: (context, box) {
                  final viewer = controller.anilistUser?.id ?? 0;
                  final options = {
                    'all': context.tr('全部', 'All'),
                    if (viewer > 0)
                      _requests: context.tr('关注申请', 'Follow requests'),
                    'social': context.tr('互动', 'Social'),
                    'likes': context.tr('点赞', 'Likes'),
                    'following': context.tr('关注', 'Follows'),
                    'airing': context.tr('开播', 'Airing'),
                    'moderation': context.tr('资料审核', 'Moderation'),
                    'titles': context.tr('作品更新', 'Title updates'),
                  };
                  final filter = options.containsKey(_filter) ? _filter : 'all';
                  final tabs = NouveauTabs<String>(
                    key: const PageStorageKey('notificationCategories'),
                    padding: EdgeInsets.fromLTRB(
                      aniListInset(box.maxWidth),
                      4,
                      16,
                      12,
                    ),
                    options: options,
                    selected: filter,
                    onSelect: (v) => setState(() => _filter = v),
                  );
                  if (filter == _requests) {
                    return AniListFollowRequests(
                      key: ValueKey(_account),
                      controller: controller,
                      viewerId: viewer,
                      header: tabs,
                    );
                  }
                  return AniListPagedView<AniListNotification>(
                    skeleton: const AniListSkeleton.notification(),
                    requestKey: (_account, filter),
                    emptyLabel: context.tr('暂无此类通知', 'No notifications here'),
                    header: tabs,
                    load: (page) => controller.anilist.fetchNotifications(
                      token: controller.anilistToken,
                      page: page,
                      types: aniListNotificationGroups[filter],
                    ),
                    itemBuilder: (context, item) {
                      final target = item.destination;
                      final entity = item.entity;
                      final text = Theme.of(context).textTheme;
                      return AniListPanel(
                        onTap: target == null
                            ? null
                            : () => openAniListUrl(context, controller, target),
                        child: Row(
                          children: [
                            if (entity != null)
                              PrismPress(
                                onTap: () =>
                                    openAniListRef(context, controller, entity),
                                child: AniListPortrait(
                                  entity,
                                  width: 46,
                                  height: entity.kind.isMedia ? 62 : 46,
                                ),
                              )
                            else
                              const PrismGlyphBadge(
                                icon: Icons.notifications_none_rounded,
                              ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    item.textFor(chinese: context.isChinese),
                                    style: text.titleSmall,
                                  ),
                                  if (item.detail.isNotEmpty) ...[
                                    const SizedBox(height: 5),
                                    Text(
                                      item.detail,
                                      style: text.bodySmall,
                                      maxLines: 4,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ],
                                  const SizedBox(height: 5),
                                  Text(
                                    aniListTime(context, item.createdAt),
                                    style: text.labelSmall?.copyWith(
                                      color: context
                                          .nouveau
                                          .scheme
                                          .onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (target != null)
                              const Icon(Icons.chevron_right_rounded, size: 18),
                          ],
                        ),
                      );
                    },
                  );
                },
              ),
      );
    },
  );
}
