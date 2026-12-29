import 'package:flutter/material.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/l10n/localized_error.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/widgets/shiori_toast.dart';

import 'cast.dart';
import 'common.dart';
import 'navigation.dart';

enum AniListFollowAction {
  send('发送申请', 'Send request', Icons.send_outlined),
  approve('接受申请', 'Accept request', Icons.person_add_alt_rounded),
  decline('拒绝申请', 'Decline request', Icons.person_off_outlined),
  cancel('撤回申请', 'Withdraw request', Icons.undo_rounded),
  remove('移除关注者', 'Remove follower', Icons.person_off_outlined),
  unfollow('取消关注', 'Unfollow', Icons.person_remove_outlined);

  const AniListFollowAction(this._zh, this._en, this.icon);
  final String _zh;
  final String _en;
  String label(BuildContext context) => context.tr(_zh, _en);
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
    AniListFollowAction.send =>
      (context.isChinese
          ? '向 $name 发送关注申请。对方可以看到你的备注。'
          : 'Send $name a follow request? They can see your note.'),
    AniListFollowAction.approve =>
      (context.isChinese ? '允许 $name 关注你？' : 'Allow $name to follow you?'),
    AniListFollowAction.decline =>
      (context.isChinese
          ? '拒绝 $name 的关注申请？'
          : 'Decline the request from $name?'),
    AniListFollowAction.cancel =>
      (context.isChinese
          ? '撤回你发给 $name 的关注申请？'
          : 'Withdraw your request to follow $name?'),
    AniListFollowAction.remove =>
      context.isChinese
          ? '将 $name 从你的关注者中移除？你对对方的关注不会改变。'
          : 'Remove $name from your followers? This keeps your own follows unchanged.',
    AniListFollowAction.unfollow =>
      (context.isChinese ? '不再关注 $name？' : 'Unfollow $name?'),
  };
  var busy = false;
  var note = '';
  String? error;
  await showNouveauGlassBottomSheet<void>(
    context: context,
    title: action.label(context),
    titleIcon: action.icon,
    child: ListenableBuilder(
      listenable: session,
      builder: (sheet, _) {
        if (epoch != session.epoch || !context.mounted) {
          return NouveauVineButton(
            label: context.tr('账号已变更，关闭', 'Account changed. Close'),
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
                  final message = switch (action) {
                    AniListFollowAction.send => body.tr(
                      '已提交关注申请',
                      'Follow request submitted',
                    ),
                    AniListFollowAction.approve => body.tr(
                      '已接受关注申请',
                      'Follow request accepted',
                    ),
                    AniListFollowAction.decline => body.tr(
                      '已拒绝关注申请',
                      'Follow request declined',
                    ),
                    AniListFollowAction.cancel => body.tr(
                      '已撤回关注申请',
                      'Follow request withdrawn',
                    ),
                    AniListFollowAction.remove => body.tr(
                      '已移除关注者',
                      'Follower removed',
                    ),
                    AniListFollowAction.unfollow => body.tr(
                      '已取消关注',
                      'Unfollowed',
                    ),
                  };
                  showSuccessToast(body, message);
                  Navigator.pop(body);
                }
              } catch (e) {
                if (!body.mounted || epoch != session.epoch) return;
                update(() {
                  error = aniListError(context, e);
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
                      decoration: InputDecoration(
                        labelText: context.tr('申请备注（选填）', 'Note (optional)'),
                      ),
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
                    label: busy
                        ? context.tr('正在提交…', 'Sending…')
                        : (context.isChinese
                              ? '确认${action.label(context)}'
                              : 'Confirm'),
                    onPressed: busy ? null : confirm,
                  ),
                  const SizedBox(height: 8),
                  NouveauVineButton(
                    label: context.tr('返回', 'Back'),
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
          if (!active()) {
            throw LocalizedStateError(
              '账号已变更，请重新打开',
              'Your account changed. Reopen this page.',
            );
          }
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
      emptyLabel: sent
          ? context.tr('暂无等待回复的申请', 'No outgoing requests')
          : context.tr('暂无待处理的关注申请', 'No pending follow requests'),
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
                      label: action.label(context),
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
