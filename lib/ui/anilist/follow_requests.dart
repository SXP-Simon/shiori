import 'package:flutter/material.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/state/app_controller.dart';

import 'cast.dart';
import 'common.dart';
import 'navigation.dart';

enum AniListFollowAction {
  send('发送申请', Icons.send_outlined),
  approve('接受申请', Icons.person_add_alt_rounded),
  decline('拒绝申请', Icons.person_off_outlined),
  cancel('撤回申请', Icons.undo_rounded),
  unfollow('取消关注', Icons.person_remove_outlined);

  const AniListFollowAction(this.label, this.icon);
  final String label;
  final IconData icon;
}

/// Keep the draft and retry button in the sheet on failure. A sheet lives on
/// its own route, so replacing the profile underneath must also hide its data.
Future<void> showAniListFollowAction({
  required BuildContext context,
  required AppController controller,
  required AniListRef user,
  required AniListFollowAction action,
  required Future<void> Function(String note) submit,
}) async {
  final session = controller.aniListSession;
  final epoch = session.epoch;
  final name = user.name;
  final prompt = switch (action) {
    AniListFollowAction.send => '向 $name 发送关注申请。对方可以看到你的备注。',
    AniListFollowAction.approve => '允许 $name 关注你？',
    AniListFollowAction.decline => '拒绝 $name 的关注申请？',
    AniListFollowAction.cancel => '撤回你发给 $name 的关注申请？',
    AniListFollowAction.unfollow => '不再关注 $name？',
  };
  var busy = false;
  var note = '';
  String? error;
  await showNouveauGlassBottomSheet<void>(
    context: context,
    title: action.label,
    titleIcon: action.icon,
    child: ListenableBuilder(
      listenable: session,
      builder: (sheet, _) {
        if (epoch != session.epoch || !context.mounted) {
          return NouveauVineButton(
            label: '账号已变更，关闭',
            onPressed: () => Navigator.pop(sheet),
          );
        }
        return StatefulBuilder(
          builder: (body, update) {
            Future<void> confirm() async {
              if (busy || epoch != session.epoch || !context.mounted) return;
              update(() {
                busy = true;
                error = null;
              });
              try {
                await submit(note.trim());
                if (body.mounted &&
                    epoch == session.epoch &&
                    ModalRoute.of(body)?.isCurrent == true) {
                  Navigator.pop(body);
                }
              } catch (e) {
                if (!body.mounted || epoch != session.epoch) return;
                update(() {
                  error = aniListError(e);
                  busy = false;
                });
              }
            }

            return PopScope(
              canPop: !busy,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(prompt),
                  if (action == AniListFollowAction.send) ...[
                    const SizedBox(height: 12),
                    TextField(
                      enabled: !busy,
                      minLines: 2,
                      maxLines: 4,
                      enableIMEPersonalizedLearning: false,
                      decoration: const InputDecoration(labelText: '申请备注（选填）'),
                      onChanged: (value) => note = value,
                    ),
                  ],
                  if (error != null) ...[
                    const SizedBox(height: 10),
                    Text(
                      error!,
                      style: TextStyle(color: body.nouveau.scheme.error),
                    ),
                  ],
                  const SizedBox(height: 16),
                  NouveauVineButton(
                    label: busy ? '正在提交…' : '确认${action.label}',
                    onPressed: busy ? null : confirm,
                  ),
                  const SizedBox(height: 8),
                  NouveauVineButton(
                    label: '返回',
                    secondary: true,
                    onPressed: busy ? null : () => Navigator.pop(body),
                  ),
                ],
              ),
            );
          },
        );
      },
    ),
  );
}

/// Notifications are history. Only a live request list can offer a decision.
class AniListFollowRequests extends StatefulWidget {
  const AniListFollowRequests({
    super.key,
    required this.controller,
    required this.viewerId,
    required this.header,
    this.sent = false,
  });
  final AppController controller;
  final int viewerId;
  final Widget header;
  final bool sent;

  @override
  State<AniListFollowRequests> createState() => _AniListFollowRequestsState();
}

class _AniListFollowRequestsState extends State<AniListFollowRequests> {
  AppController get controller => widget.controller;
  int _revision = 0;
  bool _deciding = false;

  bool get _ownsList =>
      controller.isAniListAuthenticated &&
      widget.viewerId > 0 &&
      controller.anilistUser?.id == widget.viewerId;

  Future<void> _decide(AniListRef user, AniListFollowAction action) async {
    if (_deciding ||
        !_ownsList ||
        widget.sent != (action == AniListFollowAction.cancel)) {
      return;
    }
    final account = controller;
    final epoch = account.aniListSession.epoch;
    final sent = widget.sent;
    bool active() =>
        mounted &&
        account == controller &&
        epoch == account.aniListSession.epoch &&
        sent == widget.sent &&
        _ownsList;
    _deciding = true;
    try {
      await showAniListFollowAction(
        context: context,
        controller: account,
        user: user,
        action: action,
        submit: (_) async {
          if (!active()) throw StateError('账号已变更，请重新打开');
          if (sent) {
            await account.anilist.cancelFollowRequest(
              userId: user.id,
              token: account.anilistToken,
            );
          } else {
            await account.anilist.respondToFollowRequest(
              userId: user.id,
              token: account.anilistToken,
              approve: action == AniListFollowAction.approve,
            );
          }
          // Removing a row shifts the next page. Restart pagination from the
          // server so a stale "load more" response cannot put it back.
          if (active()) setState(() => _revision++);
        },
      );
    } finally {
      _deciding = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_ownsList) return const SizedBox.shrink();
    final sent = widget.sent;
    final viewer = widget.viewerId;
    final epoch = controller.aniListSession.epoch;
    final token = controller.anilistToken;
    return AniListPagedView<({AniListRef user, String note})>(
      requestKey: (controller, epoch, viewer, sent, _revision),
      header: widget.header,
      columns: true,
      emptyLabel: sent ? '暂无等待回复的申请' : '暂无待处理的关注申请',
      load: (page) => controller.anilist.fetchFollowRequests(
        token: token,
        viewerId: viewer,
        sent: sent,
        page: page,
      ),
      itemBuilder: (context, item) {
        final user = item.user;
        final text = Theme.of(context).textTheme;
        return AniListPanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              PrismPress(
                onTap: () async {
                  await openAniListRef(context, controller, user);
                  // The recipient's profile can also cancel a sent request.
                  if (mounted &&
                      sent &&
                      epoch == controller.aniListSession.epoch) {
                    setState(() => _revision++);
                  }
                },
                child: Row(
                  children: [
                    AniListPortrait(user, width: 46, height: 46),
                    const SizedBox(width: 12),
                    Expanded(child: Text(user.name, style: text.titleSmall)),
                    const Icon(Icons.chevron_right_rounded, size: 18),
                  ],
                ),
              ),
              if (item.note.isNotEmpty) ...[
                const SizedBox(height: 10),
                Text(item.note, style: text.bodyMedium),
              ],
              const SizedBox(height: 10),
              Wrap(
                alignment: WrapAlignment.end,
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final action in [
                    if (sent)
                      AniListFollowAction.cancel
                    else ...[
                      AniListFollowAction.decline,
                      AniListFollowAction.approve,
                    ],
                  ])
                    NouveauTheaterRoutePill(
                      label: action.label,
                      icon: action.icon,
                      highlighted: action == AniListFollowAction.approve,
                      onTap: () => _decide(user, action),
                    ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}
