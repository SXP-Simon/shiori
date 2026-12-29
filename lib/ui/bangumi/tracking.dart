import 'package:flutter/material.dart';
import 'package:shiori/core/share/shiori_share.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/l10n/localized_error.dart';
import 'package:shiori/state/bangumi_session.dart';
import 'package:shiori/ui/widgets/shiori_toast.dart';
import 'package:shiori_ui/shiori_ui.dart';

String bangumiStatusLabel(
  BuildContext context,
  BangumiStatus state, {
  int type = 2,
}) => switch (state) {
  BangumiStatus.wish => switch (type) {
    1 => context.tr('想读', 'Plan to read'),
    3 => context.tr('想听', 'Plan to listen'),
    4 => context.tr('想玩', 'Plan to play'),
    _ => context.tr('想看', 'Plan to watch'),
  },
  BangumiStatus.watching => switch (type) {
    1 => context.tr('在读', 'Reading'),
    3 => context.tr('在听', 'Listening'),
    4 => context.tr('在玩', 'Playing'),
    _ => context.tr('在看', 'Watching'),
  },
  BangumiStatus.completed => switch (type) {
    1 => context.tr('读过', 'Finished'),
    3 => context.tr('听过', 'Listened'),
    4 => context.tr('玩过', 'Played'),
    _ => context.tr('看过', 'Completed'),
  },
  BangumiStatus.onHold => context.tr('搁置', 'On hold'),
  BangumiStatus.dropped => context.tr('抛弃', 'Dropped'),
};

/// Book counts are independent. In particular total_episodes is never a
/// substitute for a missing chapter or volume total.
String bangumiBookProgress(BuildContext context, BangumiEntry entry) {
  final subject = entry.subject;
  if (subject.type != 1) return '';
  String count(int current, int total) =>
      total > 0 ? '$current / $total' : '$current';
  final chapters = count(entry.progress, subject.eps);
  final volumes = entry.volumeProgress;
  return [
    context.tr('$chapters 话', 'Ch. $chapters'),
    if (volumes != null)
      context.tr(
        '${count(volumes, subject.volumes)} 卷',
        'Vol. ${count(volumes, subject.volumes)}',
      ),
  ].join(' · ');
}

class BangumiTrackingButton extends StatelessWidget {
  const BangumiTrackingButton({
    super.key,
    required this.session,
    required this.subject,
    this.beforeOpen,
  });
  final Future<void> Function()? beforeOpen;
  final BangumiSession session;
  final BangumiSubject subject;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: session,
    builder: (ctx, _) {
      final item = session.entry(subject.id);
      return NouveauVineButton(
        label: item == null
            ? ctx.tr('加入收藏', 'Add to collection')
            : bangumiStatusLabel(ctx, item.status, type: subject.type),
        icon: session.pending(subject.id)
            ? Icons.cloud_upload_outlined
            : item == null
            ? Icons.bookmark_add_outlined
            : Icons.bookmark_added_rounded,
        onPressed: () async {
          if (beforeOpen != null) await beforeOpen!();
          if (ctx.mounted) await showBangumiTracking(ctx, session, subject);
        },
      );
    },
  );
}

Future<void> showBangumiTracking(
  BuildContext context,
  BangumiSession session,
  BangumiSubject subject,
) async {
  final epoch = session.epoch;
  final saved = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    enableDrag: false,
    builder: (_) => ListenableBuilder(
      listenable: session,
      child: _TrackingSheet(session, subject),
      builder: (ctx, child) => session.epoch == epoch
          ? child!
          : NouveauGlassBottomSheet(
              title: ctx.tr(
                '账号已变更，请重新打开',
                'Account changed. Reopen the editor.',
              ),
              child: NouveauVineButton(
                label: ctx.tr('关闭', 'Close'),
                onPressed: () => Navigator.pop(ctx),
              ),
            ),
    ),
  );
  if (saved == null || !context.mounted || epoch != session.epoch) return;
  showSuccessToast(
    context,
    !saved
        ? context.tr('已移除本机收藏', 'Removed from this device')
        : session.viewer == null
        ? context.tr('已保存到本机收藏', 'Saved on this device')
        : session.pending(subject.id)
        ? context.tr('已保存到本机，等待同步', 'Saved on this device. Sync pending.')
        : context.tr('已保存到 Bangumi', 'Saved to Bangumi'),
  );
}

class _TrackingSheet extends StatefulWidget {
  const _TrackingSheet(this.session, this.subject);
  final BangumiSession session;
  final BangumiSubject subject;
  @override
  State<_TrackingSheet> createState() => _TrackingState();
}

class _TrackingState extends State<_TrackingSheet> {
  BangumiSession get session => widget.session;
  BangumiSubject get subject => widget.subject;
  late final int _epoch;
  late final BangumiEntry? _entry = session.entry(subject.id);
  late BangumiStatus _status = _entry?.status ?? BangumiStatus.watching;
  late int _rate = _entry?.rate ?? 0;
  late bool _private = _entry?.isPrivate ?? true;
  late final _tags = TextEditingController(text: _entry?.tags.join(' '));
  late final _comment = TextEditingController(text: _entry?.comment);
  TextEditingController? _chapters, _volumes;
  final _feedback = GlobalKey();
  bool _busy = false;
  Object? _error;

  @override
  void initState() {
    super.initState();
    // Bind the draft to this account before the first editable frame.
    _epoch = session.epoch;
  }

  @override
  void dispose() {
    _chapters?.dispose();
    _volumes?.dispose();
    _tags.dispose();
    _comment.dispose();
    super.dispose();
  }

  void _editReading() {
    if (_chapters != null) return;
    setState(() {
      _chapters = TextEditingController(text: '${_entry?.progress ?? 0}');
      _volumes = TextEditingController(
        text: _entry?.volumeProgress?.toString(),
      );
    });
  }

  int? _change(TextEditingController? input, int? before) {
    if (input == null) return null;
    final raw = input.text.trim();
    if (raw.isEmpty && before == null) return null;
    final count = _parseCount(raw);
    if (count == null) {
      throw LocalizedArgumentError(
        '请用非负整数填写已读进度，填 0 可重置。',
        'Enter whole numbers for reading progress. Use 0 to reset.',
      );
    }
    return count == before ? null : count;
  }

  Widget _readingProgress(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final entry = _entry;
    final chapters = _chapters, volumes = _volumes;
    if (chapters == null || volumes == null) {
      return Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (entry != null)
            Text(bangumiBookProgress(context, entry), style: text.labelMedium),
          TextButton.icon(
            key: const ValueKey('bangumi-edit-reading'),
            onPressed: _busy ? null : _editReading,
            icon: const Icon(Icons.menu_book_outlined, size: 18),
            label: Text(context.tr('记录阅读进度', 'Edit reading progress')),
          ),
        ],
      );
    }
    final total = subject.eps > 0 ? subject.eps : entry?.subject.eps ?? 0;
    final count = subject.volumes > 0
        ? subject.volumes
        : entry?.subject.volumes ?? 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _BookCounter(
          field: 'chapters',
          label: context.tr('已读话数', 'Chapters read'),
          total: total,
          input: chapters,
          enabled: !_busy,
        ),
        const SizedBox(height: 8),
        _BookCounter(
          field: 'volumes',
          label: context.tr('已读卷数', 'Volumes read'),
          total: count,
          input: volumes,
          enabled: !_busy,
        ),
        const SizedBox(height: 8),
        Text(
          context.tr(
            '话数与卷数分别记录。填 0 可重置，保存后生效。',
            'Chapters and volumes are independent. Set either to 0 to reset it, then save.',
          ),
          style: text.bodySmall?.copyWith(
            color: context.nouveau.scheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }

  Future<void> _save({bool remove = false}) async {
    if (_busy || session.epoch != _epoch) return;
    final route = ModalRoute.of(context);
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (remove) {
        final confirmed = await showNouveauGlassBottomSheet<bool>(
          context: context,
          title: context.tr('移除本机收藏？', 'Remove this local entry?'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                context.tr(
                  '会清除本机收藏中的评分、短评和章节标记。播放历史和下载保留。',
                  'The rating, comment and episode marks will be removed. Your playback history and downloads will stay.',
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  NouveauVineButton(
                    label: context.tr('取消', 'Cancel'),
                    secondary: true,
                    onPressed: () => Navigator.pop(context, false),
                  ),
                  NouveauVineButton(
                    label: context.tr('移除', 'Remove'),
                    onPressed: () => Navigator.pop(context, true),
                  ),
                ],
              ),
            ],
          ),
        );
        if (!mounted || confirmed != true || _epoch != session.epoch) return;
        await session.removeLocal(subject.id);
      } else {
        final tags = _tags.text.trim() == (_entry?.tags.join(' ') ?? '')
            ? _entry?.tags ?? const <String>[]
            : _tags.text
                  .split(RegExp(r'[\s,，、]+'))
                  .where((v) => v.isNotEmpty)
                  .toSet()
                  .toList();
        final entry = BangumiEntry(
          subject: subject,
          status: _status,
          isPrivate: _private,
          rate: _status == BangumiStatus.wish ? 0 : _rate,
          comment: _comment.text.trim(),
          tags: tags,
        );
        await session.save(
          entry,
          expected: _entry,
          verify: true,
          chaptersRead: _change(_chapters, _entry?.progress ?? 0),
          volumesRead: _change(_volumes, _entry?.volumeProgress),
        );
      }
      if (mounted && route?.isCurrent == true && session.epoch == _epoch) {
        Navigator.pop(context, !remove);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final target = _feedback.currentContext;
        if (target != null) Scrollable.ensureVisible(target, alignment: .8);
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _field(
    TextEditingController controller,
    String label,
    String hint, {
    int lines = 1,
  }) {
    return NouveauEditorSurface(
      height: null,
      child: TextField(
        controller: controller,
        enabled: !_busy,
        minLines: lines == 1 ? 1 : 3,
        maxLines: lines,
        textInputAction: lines == 1
            ? TextInputAction.next
            : TextInputAction.newline,
        maxLength: lines == 1 ? null : 380,
        style: Theme.of(context).textTheme.bodyMedium,
        decoration: InputDecoration(
          labelText: label,
          hintText: hint,
          floatingLabelBehavior: FloatingLabelBehavior.always,
          isDense: true,
          filled: false,
          contentPadding: EdgeInsets.zero,
          border: InputBorder.none,
          enabledBorder: InputBorder.none,
          focusedBorder: InputBorder.none,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final account = session.viewer;
    final entry = _entry;
    final pinActions = _chapters != null;
    final actions = Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        NouveauVineButton(
          key: const ValueKey('bangumi-save'),
          label: context.tr('保存', 'Save'),
          icon: Icons.check_rounded,
          onPressed: _busy ? null : _save,
        ),
        NouveauVineButton(
          label: context.tr('取消', 'Cancel'),
          secondary: true,
          onPressed: _busy ? null : () => Navigator.pop(context),
        ),
      ],
    );
    return NouveauGlassBottomSheet(
      footer: pinActions ? actions : null,
      title: account == null
          ? context.tr('本机收藏', 'Local collection')
          : context.tr('Bangumi 收藏', 'Bangumi collection'),
      titleIcon: Icons.bookmark_outline_rounded,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(subject.title, style: text.titleMedium),
          if (account != null)
            Text('@${account.username}', style: text.labelMedium),
          if (subject.type == 2 && entry != null && entry.progress > 0)
            Text(
              context.tr(
                '标记进度 ${entry.progress} 集',
                'Episode progress: ${entry.progress}',
              ),
              style: text.labelMedium,
            ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final state in const [
                BangumiStatus.wish,
                BangumiStatus.watching,
                BangumiStatus.completed,
                BangumiStatus.onHold,
                BangumiStatus.dropped,
              ])
                NouveauSelectablePill(
                  key: ValueKey('bangumi-status-${state.name}'),
                  label: bangumiStatusLabel(context, state, type: subject.type),
                  selected: state == _status,
                  onTap: () {
                    if (!_busy) setState(() => _status = state);
                  },
                ),
            ],
          ),
          const SizedBox(height: 16),
          if (subject.type == 1) ...[
            _readingProgress(context),
            const SizedBox(height: 10),
          ],
          if (_status != BangumiStatus.wish) ...[
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(context.tr('我的评分', 'My rating'), style: text.titleSmall),
                TextButton(
                  onPressed: _busy || _rate == 0
                      ? null
                      : () => setState(() => _rate = 0),
                  child: Text(
                    _rate == 0
                        ? context.tr('未评分', 'Unrated')
                        : context.tr('清除评分', 'Clear rating'),
                  ),
                ),
              ],
            ),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (int i = 1; i <= 10; i++)
                  NouveauSelectablePill(
                    key: ValueKey('bangumi-rate-$i'),
                    label: '$i',
                    selected: i == _rate,
                    onTap: () {
                      if (!_busy) setState(() => _rate = i);
                    },
                  ),
              ],
            ),
          ] else
            Text(
              context.tr('切换到此状态会清除评分。', 'This status clears the rating.'),
              style: text.bodySmall,
            ),
          const SizedBox(height: 16),
          _field(
            _tags,
            context.tr('标签', 'Tags'),
            context.tr('空格分隔，最多 10 个', 'Up to 10, separated by spaces'),
          ),
          const SizedBox(height: 12),
          _field(
            _comment,
            context.tr('短评', 'Comment'),
            context.tr('记下你的想法', 'Your thoughts'),
            lines: 7,
          ),
          const SizedBox(height: 12),
          if (account != null)
            Row(
              children: [
                Expanded(
                  child: Text(
                    context.tr('仅自己可见', 'Private collection'),
                    style: text.titleSmall,
                  ),
                ),
                Switch.adaptive(
                  value: _private,
                  onChanged: _busy ? null : (v) => setState(() => _private = v),
                ),
              ],
            ),
          Text(
            account == null
                ? context.tr(
                    '仅保存在本机，连接账号后可自行导入。',
                    'Saved on this device. You can import it after connecting an account.',
                  )
                : !session.authenticated || !session.autoSync
                ? context.tr(
                    '修改会先保存在本机，重新连接或恢复同步后上传。',
                    'Changes stay here until you reconnect or resume sync.',
                  )
                : _private
                ? context.tr('同步为私密收藏。', 'Sync privately to Bangumi.')
                : context.tr(
                    '同步后，其他人可在 Bangumi 看到此收藏和短评。',
                    'This entry and its comment will be visible to others on Bangumi.',
                  ),
            style: text.bodySmall?.copyWith(
              color: context.nouveau.scheme.onSurfaceVariant,
            ),
          ),
          if (_error case final Object e) ...[
            const SizedBox(height: 10),
            Semantics(
              key: _feedback,
              liveRegion: true,
              child: Text(
                localizedErrorMessage(e, chinese: context.isChinese) ??
                    context.tr('无法保存，请重试', 'Could not save. Try again.'),
                style: text.bodySmall?.copyWith(
                  color: context.nouveau.scheme.error,
                ),
              ),
            ),
          ],
          if (!pinActions) ...[const SizedBox(height: 16), actions],
          if (subject.type == 1)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                icon: const Icon(Icons.open_in_new_rounded, size: 18),
                label: Text(
                  context.tr(
                    '在 Bangumi 管理阅读进度',
                    'Update reading progress on Bangumi',
                  ),
                ),
                onPressed: () =>
                    ShioriShare.openWithFeedback(context, subject.siteUrl),
              ),
            ),
          if (entry != null)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                icon: Icon(
                  account == null
                      ? Icons.delete_outline_rounded
                      : Icons.open_in_new_rounded,
                  size: 18,
                ),
                label: Text(
                  account == null
                      ? context.tr('移除本机收藏', 'Remove local entry')
                      : context.tr('前往 Bangumi 移除收藏', 'Remove on Bangumi'),
                ),
                onPressed: _busy
                    ? null
                    : account == null
                    ? () => _save(remove: true)
                    : () => ShioriShare.openWithFeedback(
                        context,
                        subject.siteUrl,
                      ),
              ),
            ),
        ],
      ),
    );
  }
}

// Reject pasted negative and fractional values instead of dropping punctuation.
int? _parseCount(String text) {
  if (!RegExp(r'^[0-9]+$').hasMatch(text)) return null;
  final n = int.tryParse(text);
  return n != null && n <= 0x7fffffff ? n : null;
}

class _BookCounter extends StatelessWidget {
  const _BookCounter({
    required this.field,
    required this.label,
    required this.total,
    required this.input,
    required this.enabled,
  });

  final String field;
  final String label;
  final int total;
  final TextEditingController input;
  final bool enabled;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: input,
    builder: (context, value, _) {
      final raw = value.text.trim();
      final n = raw.isEmpty ? 0 : _parseCount(raw);
      Widget step(int by, String hint) => IconButton(
        key: ValueKey('bangumi-$field-${by > 0 ? 'plus' : 'minus'}'),
        tooltip: '$label · $hint',
        icon: Icon(by > 0 ? Icons.add_rounded : Icons.remove_rounded),
        onPressed: enabled && n != null && n + by >= 0 && n + by <= 0x7fffffff
            ? () => input.text = '${n + by}'
            : null,
      );
      return Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 6,
        runSpacing: 4,
        children: [
          Text(
            total > 0 ? '$label / $total' : label,
            style: Theme.of(context).textTheme.titleSmall,
          ),
          SizedBox(
            width: 176,
            child: Row(
              children: [
                step(-1, context.tr('减少', 'Decrease')),
                Expanded(
                  child: Semantics(
                    label: label,
                    child: TextField(
                      key: ValueKey('bangumi-$field'),
                      controller: input,
                      enabled: enabled,
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.titleMedium,
                      keyboardType: TextInputType.number,
                      textInputAction: TextInputAction.done,
                      decoration: const InputDecoration(
                        isDense: true,
                        contentPadding: EdgeInsets.symmetric(vertical: 10),
                        hintText: '—',
                      ),
                    ),
                  ),
                ),
                step(1, context.tr('增加', 'Increase')),
              ],
            ),
          ),
        ],
      );
    },
  );
}
