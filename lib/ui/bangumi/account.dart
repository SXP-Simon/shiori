import 'package:flutter/material.dart';
import 'package:shiori/core/share/shiori_share.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/l10n/localized_error.dart';
import 'package:shiori/state/bangumi_session.dart';
import 'package:shiori/ui/bangumi/tracking.dart';
import 'package:shiori/ui/widgets/ecosystem_icons.dart';
import 'package:shiori/ui/widgets/shiori_toast.dart';
import 'package:shiori_ui/shiori_ui.dart';

part 'account_sync.dart';

String _failure(BuildContext context, Object e) =>
    localizedErrorMessage(e, chinese: context.isChinese) ??
    context.tr('操作未完成，请稍后重试', 'Could not complete this action. Try again.');

String _status(BuildContext context, BangumiSession session) {
  if (session.storageUnavailable) {
    return context.tr(
      '无法读取已存令牌，请解锁设备后重新连接',
      'Unlock your device and reconnect to restore access.',
    );
  }
  if (session.authorizationExpired) {
    return context.tr(
      '授权已过期，重新连接后继续同步',
      'Token expired. Reconnect to resume syncing.',
    );
  }
  if (session.viewer == null) {
    return context.tr(
      '收藏和观看进度保存在本机',
      'Your collection and progress stay on this device.',
    );
  }
  if (session.syncing) {
    return context.tr('正在同步收藏与进度…', 'Syncing collection and progress…');
  }
  if (session.conflicts.isNotEmpty) {
    return context.tr(
      '有 ${session.conflicts.length} 项与云端不同',
      'Review ${session.conflicts.length} conflicting edits',
    );
  }
  if (session.pendingCount > 0) {
    return context.tr(
      '${session.pendingCount} 项已保存，等待同步',
      '${session.pendingCount} saved locally, awaiting sync',
    );
  }
  if (session.lastError case final Object e) return _failure(context, e);
  if (!session.autoSync) return context.tr('自动同步已暂停', 'Auto-sync paused');
  final time = session.lastSyncedAt?.toLocal();
  if (time == null) return context.tr('已连接', 'Connected');
  final stamp =
      '${time.month}/${time.day} · ${TimeOfDay.fromDateTime(time).format(context)}';
  return context.tr('最近同步 $stamp', 'Last synced $stamp');
}

class BangumiAccountCard extends StatelessWidget {
  const BangumiAccountCard({super.key, required this.session, this.onProfile});
  final BangumiSession session;
  final VoidCallback? onProfile;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: session,
    builder: (context, _) {
      final user = session.viewer;
      final text = Theme.of(context).textTheme;
      Future<void> open() => showBangumiAccount(context, session);
      return NouveauVineCard(
        showVine: false,
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                SizedBox.square(
                  dimension: 48,
                  child: NouveauNetworkImage(
                    url: user?.avatarUrl ?? '',
                    borderRadius: BorderRadius.circular(24),
                    decodeToDisplaySize: true,
                    placeholder: DecoratedBox(
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: context.nouveau.accentFill,
                      ),
                      child: const Center(child: BangumiIcon(size: 26)),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        user?.displayName ??
                            context.tr('本机追番', 'Local collection'),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: text.titleMedium,
                      ),
                      if (user != null)
                        Text(
                          '@${user.username}',
                          style: text.labelSmall,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                    ],
                  ),
                ),
                if (user != null && onProfile != null)
                  IconButton(
                    tooltip: context.tr('个人主页', 'Profile'),
                    onPressed: onProfile,
                    icon: const Icon(Icons.person_outline_rounded),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              _status(context, session),
              style: text.bodySmall?.copyWith(
                color: context.nouveau.scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              children: [
                NouveauVineButton(
                  label: user == null
                      ? context.tr('连接 Bangumi', 'Connect Bangumi')
                      : session.authorizationExpired
                      ? context.tr('重新连接', 'Reconnect')
                      : context.tr('管理账号', 'Manage account'),
                  icon: Icons.manage_accounts_outlined,
                  onPressed: open,
                ),
                if (session.authenticated)
                  NouveauVineButton(
                    label: context.tr('同步', 'Sync'),
                    secondary: true,
                    icon: Icons.sync_rounded,
                    onPressed: session.syncing ? null : session.refresh,
                  ),
              ],
            ),
          ],
        ),
      );
    },
  );
}

Future<void> showBangumiAccount(BuildContext context, BangumiSession session) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _AccountSheet(session),
    );

class _AccountSheet extends StatefulWidget {
  const _AccountSheet(this.session);
  final BangumiSession session;
  @override
  State<_AccountSheet> createState() => _AccountState();
}

class _AccountState extends State<_AccountSheet> {
  BangumiSession get session => widget.session;
  final _token = TextEditingController();
  late final int _epoch = session.epoch;
  late bool _enterToken = !session.authenticated;
  bool _busy = false;
  Object? _error;

  @override
  void dispose() {
    _token.dispose();
    super.dispose();
  }

  Future<void> _do(
    Future<void> Function() action, {
    bool close = false,
    String? success,
  }) async {
    if (_busy) return;
    final route = ModalRoute.of(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
      if (!mounted || route?.isCurrent != true) return;
      if (success != null) showSuccessToast(context, success);
      if (close) Navigator.pop(context);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _connect() {
    final route = ModalRoute.of(context);
    _do(
      () => session.login(
        _token.text,
        isActive: () =>
            mounted && route?.isCurrent == true && session.epoch == _epoch,
      ),
      close: true,
      success: context.tr('已连接 Bangumi', 'Connected to Bangumi'),
    );
  }

  Widget _credentials(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          context.tr(
            '在 Bangumi 生成个人令牌，粘贴到下方。同步需要收藏读写权限。',
            'Create a personal token on Bangumi and paste it below. Sync needs collection read and write access.',
          ),
          style: text.bodyMedium,
        ),
        const SizedBox(height: 6),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: _busy
                ? null
                : () => ShioriShare.openWithFeedback(
                    context,
                    'https://next.bgm.tv/demo/access-token',
                  ),
            icon: const Icon(Icons.open_in_new_rounded, size: 17),
            label: Text(context.tr('获取个人令牌', 'Get a token')),
          ),
        ),
        const SizedBox(height: 6),
        NouveauEditorSurface(
          height: null,
          hasError: _error != null,
          child: TextField(
            key: const ValueKey('bangumi-token'),
            controller: _token,
            enabled: !_busy,
            autocorrect: false,
            autofillHints: null,
            keyboardType: TextInputType.text,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _connect(),
            onChanged: (_) => setState(() => _error = null),
            decoration: InputDecoration(
              labelText: context.tr('个人令牌', 'Personal token'),
              isDense: true,
              filled: false,
              contentPadding: EdgeInsets.zero,
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
            ),
          ),
        ),
        const SizedBox(height: 10),
        Text(
          session.client.apiHost == 'api.bgm.tv'
              ? context.tr(
                  '令牌由系统保护，只发往 api.bgm.tv。不同账号的收藏相互独立，本机记录需手动导入。',
                  'Your device protects the token. It only goes to api.bgm.tv. Accounts stay separate. Import local titles manually.',
                )
              : context.tr(
                  '令牌由系统保护，当前将发往自定义 API 端点 ${session.client.apiHost}，请确认其可信。',
                  'Your device protects the token. It is sent to your custom API endpoint ${session.client.apiHost}—make sure you trust it.',
                ),
          style: text.bodySmall?.copyWith(
            color: context.nouveau.scheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 14),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            NouveauVineButton(
              label: _busy
                  ? context.tr('连接中…', 'Connecting…')
                  : context.tr('连接', 'Connect'),
              icon: Icons.link_rounded,
              onPressed: _busy || _token.text.trim().isEmpty ? null : _connect,
            ),
            if (session.authenticated)
              NouveauVineButton(
                label: context.tr('返回', 'Back'),
                secondary: true,
                onPressed: _busy
                    ? null
                    : () => setState(() {
                        _token.clear();
                        _error = null;
                        _enterToken = false;
                      }),
              ),
          ],
        ),
      ],
    );
  }

  Future<void> _disconnect() async {
    bool forget = false;
    final result = await showNouveauGlassBottomSheet<bool>(
      context: context,
      title: context.tr('断开 Bangumi', 'Disconnect Bangumi'),
      titleIcon: Icons.logout_rounded,
      child: StatefulBuilder(
        builder: (ctx, update) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              ctx.tr(
                '断开后恢复本机追番。下次连接同一账号可继续同步。',
                'This restores your local collection. Reconnect with the same account to resume sync.',
              ),
            ),
            const SizedBox(height: 10),
            Material(
              type: MaterialType.transparency,
              child: CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: forget,
                onChanged: (v) => update(() => forget = v == true),
                title: Text(
                  ctx.tr('同时清除该账号的本机缓存', 'Also clear this account’s cache'),
                ),
                subtitle: Text(
                  ctx.tr(
                    '会丢弃此账号尚未同步的修改，云端收藏不变。',
                    'This discards unsynced edits. Your Bangumi collection stays intact.',
                  ),
                ),
              ),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                NouveauVineButton(
                  label: ctx.tr('取消', 'Cancel'),
                  secondary: true,
                  onPressed: () => Navigator.pop(ctx),
                ),
                NouveauVineButton(
                  label: ctx.tr('断开', 'Disconnect'),
                  onPressed: () => Navigator.pop(ctx, forget),
                ),
              ],
            ),
          ],
        ),
      ),
    );
    if (result != null && mounted && _epoch == session.epoch) {
      await _do(
        () => session.logout(forget: result),
        close: true,
        success: context.tr('已断开 Bangumi 连接', 'Disconnected from Bangumi'),
      );
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: session,
    builder: (context, _) {
      final user = session.viewer;
      final text = Theme.of(context).textTheme;
      if (session.epoch != _epoch) {
        return NouveauGlassBottomSheet(
          title: context.tr('账号已变更', 'Account changed'),
          child: NouveauVineButton(
            onPressed: () => Navigator.pop(context),
            label: context.tr('关闭', 'Close'),
          ),
        );
      }
      return NouveauGlassBottomSheet(
        title: user == null
            ? context.tr('连接 Bangumi', 'Connect Bangumi')
            : context.tr('Bangumi 账号', 'Bangumi account'),
        titleIcon: Icons.manage_accounts_outlined,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (user != null) ...[
              Text(user.displayName, style: text.titleMedium),
              Text('@${user.username}', style: text.labelMedium),
              const SizedBox(height: 8),
              Text(_status(context, session), style: text.bodySmall),
              const SizedBox(height: 12),
            ],
            if (_enterToken || !session.authenticated)
              _credentials(context)
            else ...[
              Row(
                children: [
                  Expanded(
                    child: Text(
                      context.tr('自动同步', 'Auto-sync'),
                      style: text.titleSmall,
                    ),
                  ),
                  Switch.adaptive(
                    value: session.autoSync,
                    onChanged: _busy
                        ? null
                        : (v) => _do(
                            () => session.setAutoSync(v),
                            success: v
                                ? context.tr(
                                    '已开启 Bangumi 自动同步',
                                    'Bangumi auto-sync enabled',
                                  )
                                : context.tr(
                                    '已暂停自动同步，修改将保存在本机',
                                    'Sync paused. Changes will stay on this device.',
                                  ),
                          ),
                  ),
                ],
              ),
              Text(
                context.tr(
                  '已收藏的番剧在确认播放且进度达到 80% 后，自动将匹配的正片标为看过。暂停同步时，修改保存在本机，点「立即同步」再上传。',
                  'After playback is confirmed, matched episodes of titles in your collection are marked watched at 80%. Pause sync to keep edits here until you choose Sync now.',
                ),
                style: text.bodySmall?.copyWith(
                  color: context.nouveau.scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 16),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  NouveauVineButton(
                    label: context.tr('立即同步', 'Sync now'),
                    icon: Icons.sync_rounded,
                    onPressed: _busy || session.syncing
                        ? null
                        : () => _do(() async {
                            await session.refresh();
                            if (!mounted ||
                                session.epoch != _epoch ||
                                !context.mounted) {
                              return;
                            }
                            if (session.lastError != null) {
                              showErrorToast(
                                context,
                                context.tr(
                                  '同步未完成，请检查账号和连接',
                                  'Sync incomplete. Check your account and connection.',
                                ),
                              );
                            } else if (session.pendingCount > 0) {
                              final count = session.pendingCount;
                              showToast(
                                context,
                                context.tr(
                                  '还有 $count 项等待同步',
                                  'Pending changes · $count',
                                ),
                                tone: ToastTone.warning,
                              );
                            } else {
                              showSuccessToast(
                                context,
                                context.tr(
                                  'Bangumi 同步完成',
                                  'Bangumi sync complete',
                                ),
                              );
                            }
                          }),
                  ),
                  NouveauVineButton(
                    label: context.tr('导入本机收藏', 'Import local titles'),
                    icon: Icons.playlist_add_rounded,
                    secondary: true,
                    onPressed: _busy || session.syncing
                        ? null
                        : () => _do(_import),
                  ),
                ],
              ),
              if (session.lastError case final Object e)
                if (session.pendingCount > 0) ...[
                  const SizedBox(height: 10),
                  Text(_failure(context, e), style: text.bodySmall),
                ],
              if (session.pendingCount > 0) ...[
                const SizedBox(height: 18),
                Text(
                  context.tr('待同步', 'Pending changes'),
                  style: text.titleSmall,
                ),
                Builder(
                  builder: (ctx) {
                    final conflicts = session.conflicts;
                    final pending = session.entries
                        .where((v) => session.pending(v.subjectId))
                        .toList();
                    return ConstrainedBox(
                      constraints: BoxConstraints(
                        maxHeight: MediaQuery.sizeOf(ctx).height * .4,
                      ),
                      child: ListView.builder(
                        primary: false,
                        shrinkWrap: true,
                        itemCount: pending.length,
                        itemBuilder: (ctx, index) {
                          final e = pending[index];
                          return Material(
                            type: MaterialType.transparency,
                            child: ListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              title: Text(
                                e.subject.title,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                              subtitle: Text(
                                conflicts.contains(e.subjectId)
                                    ? context.tr(
                                        '云端有修改，请选择保留哪一份',
                                        'Review conflicting edits',
                                      )
                                    : context.tr('查看修改', 'Review changes'),
                              ),
                              trailing: const Icon(Icons.chevron_right_rounded),
                              onTap: session.syncing || _busy
                                  ? null
                                  : () => _do(() => _resolve(e)),
                            ),
                          );
                        },
                      ),
                    );
                  },
                ),
              ],
              const SizedBox(height: 18),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: _busy
                      ? null
                      : () => setState(() => _enterToken = true),
                  icon: const Icon(Icons.switch_account_outlined),
                  label: Text(
                    context.tr('切换账号或更新令牌', 'Switch accounts or replace token'),
                  ),
                ),
              ),
            ],
            if (_error case final Object e) ...[
              const SizedBox(height: 10),
              Semantics(
                liveRegion: true,
                child: Text(
                  _failure(context, e),
                  style: text.bodySmall?.copyWith(
                    color: context.nouveau.scheme.error,
                  ),
                ),
              ),
            ],
            if (user != null)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: _busy ? null : _disconnect,
                  icon: const Icon(Icons.logout_rounded),
                  label: Text(context.tr('断开连接', 'Disconnect')),
                ),
              ),
          ],
        ),
      );
    },
  );
}
