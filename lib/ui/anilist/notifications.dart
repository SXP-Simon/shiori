import 'package:flutter/material.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/widgets/anilist_sheets.dart';

import 'cast.dart';
import 'common.dart';
import 'follow_requests.dart';
import 'navigation.dart';

class AniListNotificationsScreen extends StatefulWidget {
  const AniListNotificationsScreen({super.key, required this.controller});
  final AppController controller;

  @override
  State<AniListNotificationsScreen> createState() =>
      _AniListNotificationsScreenState();
}

class _AniListNotificationsScreenState
    extends State<AniListNotificationsScreen> {
  static const _types = <String, List<String>>{
    '互动': [
      'ACTIVITY_REPLY',
      'ACTIVITY_MESSAGE',
      'ACTIVITY_MENTION',
      'ACTIVITY_REPLY_SUBSCRIBED',
      'THREAD_COMMENT_MENTION',
      'THREAD_SUBSCRIBED',
      'THREAD_COMMENT_REPLY',
    ],
    '点赞': [
      'ACTIVITY_LIKE',
      'ACTIVITY_REPLY_LIKE',
      'THREAD_LIKE',
      'THREAD_COMMENT_LIKE',
    ],
    '关注': ['FOLLOWING', 'FOLLOW_REQUEST', 'FOLLOW_REQUEST_ACCEPTED'],
    '开播': ['AIRING'],
    '资料审核': [
      'MEDIA_SUBMISSION_UPDATE',
      'STAFF_SUBMISSION_UPDATE',
      'CHARACTER_SUBMISSION_UPDATE',
    ],
    '作品更新': [
      'RELATED_MEDIA_ADDITION',
      'MEDIA_DATA_CHANGE',
      'MEDIA_MERGE',
      'MEDIA_DELETION',
    ],
  };
  static const _requests = '关注申请';
  String _filter = '全部';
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
        aniListToast(context, '已将全部通知标为已读');
      }
    } catch (e) {
      if (mounted && account == _account) {
        aniListToast(context, aniListError(e));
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
        title: '通知',
        actions: [
          if (signedIn)
            IconButton(
              tooltip: '全部标为已读',
              onPressed: _markingFor == _account ? null : _markRead,
              icon: const Icon(Icons.done_all_rounded),
            ),
        ],
        child: !signedIn
            ? NouveauCrestEmptyState(
                title: '授权后查看通知',
                actionLabel: '连接 AniList',
                actionIcon: Icons.link_rounded,
                onAction: () => showAniListConnectSheet(context, controller),
              )
            : LayoutBuilder(
                builder: (context, box) {
                  final viewer = controller.anilistUser?.id ?? 0;
                  final options = {
                    '全部': '全部',
                    if (viewer > 0) _requests: _requests,
                    for (final key in _types.keys) key: key,
                  };
                  final filter = options.containsKey(_filter) ? _filter : '全部';
                  final tabs = AniListTabs<String>(
                    key: const PageStorageKey('notificationCategories'),
                    padding: EdgeInsets.fromLTRB(
                      aniListInset(box.maxWidth),
                      4,
                      16,
                      12,
                    ),
                    values: options,
                    value: filter,
                    onChanged: (v) => setState(() => _filter = v),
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
                    requestKey: (_account, filter),
                    emptyLabel: '暂无此类通知',
                    header: tabs,
                    load: (page) => controller.anilist.fetchNotifications(
                      token: controller.anilistToken,
                      page: page,
                      types: _types[filter],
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
                                  Text(item.text, style: text.titleSmall),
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
                                    aniListTime(item.createdAt),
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
