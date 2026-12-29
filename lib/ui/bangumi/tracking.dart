import 'package:flutter/material.dart';
import 'package:shiori/core/share/shiori_share.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/l10n/localized_error.dart';
import 'package:shiori/state/bangumi_session.dart';
import 'package:shiori/ui/widgets/entry_number_input.dart';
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

/// Formats book chapter and volume progress cleanly:
/// - Both tracked: `X 话 · Y 卷`
/// - Volumes only: `X / Y 卷` when total volumes known, else `已读 X 卷`
/// - Chapters only: `X / Y 话` when total chapters known, else `已读 X 话`
/// - Neither tracked: `null`
String? bgmBookProgressLabel(BuildContext context, BangumiEntry entry) {
  final ch = entry.progress;
  final vol = entry.volStatus;
  final totalCh = entry.subject.episodeCount;
  final totalVol = entry.subject.volumes;
  if (ch > 0 && vol > 0) {
    return context.tr('$ch 话 · $vol 卷', '$ch ch · $vol vol');
  }
  if (vol > 0) {
    return totalVol > 0
        ? context.tr('$vol / $totalVol 卷', '$vol / $totalVol vol')
        : context.tr('已读 $vol 卷', '$vol vol');
  }
  if (ch > 0) {
    return totalCh > 0
        ? context.tr('$ch / $totalCh 话', '$ch / $totalCh ch')
        : context.tr('已读 $ch 话', '$ch ch');
  }
  return null;
}

/// Returns a 0..1 progress bar ratio only when granular counts and a positive
/// total are both known. Completed entries without granular counts return null
/// so the UI never displays a misleading 0% progress bar.
double? bgmEntryProgressRatio(BangumiEntry entry) {
  final subject = entry.subject;
  final hasGranular =
      entry.progress > 0 || (subject.type == 1 && entry.volStatus > 0);
  if (entry.status == BangumiStatus.completed && !hasGranular) return null;
  if (subject.type == 1) {
    if (entry.progress > 0 && subject.episodeCount > 0) {
      return (entry.progress / subject.episodeCount).clamp(0.0, 1.0);
    }
    if (entry.volStatus > 0 && subject.volumes > 0) {
      return (entry.volStatus / subject.volumes).clamp(0.0, 1.0);
    }
    return null;
  }
  final total = subject.episodeCount;
  return total > 0 && entry.progress > 0
      ? (entry.progress / total).clamp(0.0, 1.0)
      : null;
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
  BangumiSubject subject, {
  BangumiStatus? initialStatus,
  int? initialChapters,
  int? initialVolumes,
}) async {
  final epoch = session.epoch;
  final saved = await showNouveauModalSheet<bool>(
    context: context,
    enableDrag: false,
    builder: (_) => ListenableBuilder(
      listenable: session,
      child: _TrackingSheet(
        session,
        subject,
        initialStatus: initialStatus,
        initialChapters: initialChapters,
        initialVolumes: initialVolumes,
      ),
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
  const _TrackingSheet(
    this.session,
    this.subject, {
    this.initialStatus,
    this.initialChapters,
    this.initialVolumes,
  });
  final BangumiSession session;
  final BangumiSubject subject;
  final BangumiStatus? initialStatus;
  final int? initialChapters;
  final int? initialVolumes;
  @override
  State<_TrackingSheet> createState() => _TrackingState();
}

class _TrackingState extends State<_TrackingSheet> {
  BangumiSession get session => widget.session;
  BangumiSubject get subject => widget.subject;
  bool get _isBook => subject.type == 1;
  late final int _epoch;
  late final BangumiEntry? _entry = session.entry(subject.id);
  late BangumiStatus _status =
      _entry?.status ?? widget.initialStatus ?? BangumiStatus.watching;
  late int _rate = _entry?.rate ?? 0;
  late bool _private = _entry?.isPrivate ?? true;
  late final _chapters = TextEditingController(
    text:
        '${_entry?.progress ?? (_isBook ? (widget.initialChapters ?? 0).clamp(0, 999999) : 0)}',
  );
  late final _volumes = TextEditingController(
    text:
        '${_entry?.volStatus ?? (_isBook ? (widget.initialVolumes ?? 0).clamp(0, 999999) : 0)}',
  );
  late final _tags = TextEditingController(text: _entry?.tags.join(' '));
  late final _comment = TextEditingController(text: _entry?.comment);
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
    _chapters.dispose();
    _volumes.dispose();
    _tags.dispose();
    _comment.dispose();
    super.dispose();
  }

  bool _invalidNumber(TextEditingController controller) =>
      controller.text.trim().isNotEmpty && controller.wholeNumber == null;

  Future<void> _save({bool remove = false}) async {
    if (_busy || session.epoch != _epoch) return;
    final route = ModalRoute.of(context);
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
        int? chapters;
        int? volumes;
        if (_isBook) {
          chapters = _chapters.wholeNumber;
          volumes = _volumes.wholeNumber;
          if (chapters == null || volumes == null) {
            setState(() {
              _error = LocalizedArgumentError(
                '请用非负整数填写话数和卷数，填 0 可重置。',
                'Enter whole numbers for chapters and volumes. Use 0 to reset.',
              );
            });
            return;
          }
        }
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
          progress: _isBook ? chapters! : (_entry?.progress ?? 0),
          volStatus: _isBook ? volumes! : (_entry?.volStatus ?? 0),
          comment: _comment.text.trim(),
          tags: tags,
        );
        await session.save(entry, expected: _entry, verify: true);
      }
      if (mounted && route?.isCurrent == true && session.epoch == _epoch) {
        Navigator.pop(context, !remove);
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _bookCounter({
    required Key fieldKey,
    required Key decreaseKey,
    required Key increaseKey,
    required String label,
    required String decreaseTooltip,
    required String increaseTooltip,
    required TextEditingController controller,
    required int total,
    required String unit,
  }) {
    final text = Theme.of(context).textTheme;
    final value = controller.counterValue;
    final invalid = _invalidNumber(controller);
    const max = 999999;
    void setValue(int next) {
      controller.text = '$next';
      setState(() => _error = null);
    }

    return ExcludeFocus(
      excluding: _busy,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            children: [
              Text(label, style: text.labelLarge),
              Text(
                total > 0
                    ? context.tr('共 $total $unit', '$total $unit total')
                    : unit,
                style: text.labelMedium?.copyWith(
                  color: context.nouveau.scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              NouveauIconButton(
                key: decreaseKey,
                tooltip: decreaseTooltip,
                onPressed: !_busy && value != null && value > 0
                    ? () => setValue(value - 1)
                    : null,
                icon: const Icon(Icons.remove_circle_outline_rounded),
              ),
              Expanded(
                child: NouveauPillFieldSurface(
                  height:
                      (MediaQuery.textScalerOf(context).scale(16) * 1.6 + 16)
                          .clamp(44.0, 130.0),
                  padding: const EdgeInsets.symmetric(horizontal: 5),
                  child: Center(
                    child: Semantics(
                      label: label,
                      child: NouveauTextField(
                        fieldKey: fieldKey,
                        controller: controller,
                        enabled: !_busy,
                        keyboardType: TextInputType.number,
                        // Multi-line prevents Flutter from flattening pasted
                        // line breaks (e.g. "1\n2" -> "12").
                        minLines: 1,
                        maxLines: 2,
                        textAlign: TextAlign.center,
                        textAlignVertical: TextAlignVertical.center,
                        textInputAction: TextInputAction.next,
                        variant: NouveauFieldStyle.embedded,
                        size: NouveauControlSize.compact,
                        onChanged: (_) => setState(() => _error = null),
                      ),
                    ),
                  ),
                ),
              ),
              NouveauIconButton(
                key: increaseKey,
                tooltip: increaseTooltip,
                onPressed: !_busy && value != null && value < max
                    ? () => setValue(value + 1)
                    : null,
                icon: const Icon(Icons.add_circle_outline_rounded),
              ),
            ],
          ),
          if (invalid) ...[
            const SizedBox(height: 4),
            NouveauFormMessage.error(
              context.tr(
                '请输入非负整数（不支持小数或换行）',
                'Enter a non-negative whole number (no decimals or line breaks).',
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _field(
    TextEditingController controller,
    String label,
    String hint, {
    Key? fieldKey,
    int lines = 1,
  }) {
    return NouveauEditorSurface(
      height: null,
      child: NouveauTextField(
        fieldKey: fieldKey,
        controller: controller,
        enabled: !_busy,
        minLines: lines == 1 ? 1 : 3,
        maxLines: lines,
        textInputAction: lines == 1
            ? TextInputAction.next
            : TextInputAction.newline,
        maxLength: lines == 1 ? null : 380,
        style: Theme.of(context).textTheme.bodyMedium,
        variant: NouveauFieldStyle.embedded,
        label: label,
        hint: hint,
        floatLabel: true,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final account = session.viewer;
    final entry = _entry;
    return NouveauGlassBottomSheet(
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
                  enabled: !_busy,
                  label: bangumiStatusLabel(context, state, type: subject.type),
                  selected: state == _status,
                  onTap: () {
                    if (!_busy) setState(() => _status = state);
                  },
                ),
            ],
          ),
          if (_isBook) ...[
            const SizedBox(height: 16),
            _bookCounter(
              fieldKey: const ValueKey('bangumi-book-chapters'),
              decreaseKey: const ValueKey('bangumi-book-chapters-dec'),
              increaseKey: const ValueKey('bangumi-book-chapters-inc'),
              label: context.tr('已读话数', 'Chapters read'),
              decreaseTooltip: context.tr('减少话数', 'Decrease chapters'),
              increaseTooltip: context.tr('增加话数', 'Increase chapters'),
              controller: _chapters,
              total: subject.episodeCount,
              unit: context.tr('话', 'ch'),
            ),
            const SizedBox(height: 10),
            _bookCounter(
              fieldKey: const ValueKey('bangumi-book-volumes'),
              decreaseKey: const ValueKey('bangumi-book-volumes-dec'),
              increaseKey: const ValueKey('bangumi-book-volumes-inc'),
              label: context.tr('已读卷数', 'Volumes read'),
              decreaseTooltip: context.tr('减少卷数', 'Decrease volumes'),
              increaseTooltip: context.tr('增加卷数', 'Increase volumes'),
              controller: _volumes,
              total: subject.volumes,
              unit: context.tr('卷', 'vol'),
            ),
          ],
          const SizedBox(height: 16),
          if (_status != BangumiStatus.wish) ...[
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(context.tr('我的评分', 'My rating'), style: text.titleSmall),
                NouveauButton(
                  variant: NouveauButtonVariant.text,
                  onPressed: _busy || _rate == 0
                      ? null
                      : () => setState(() => _rate = 0),
                  label: Text(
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
                    enabled: !_busy,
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
            fieldKey: const ValueKey('bangumi-tags'),
          ),
          const SizedBox(height: 12),
          _field(
            _comment,
            context.tr('短评', 'Comment'),
            context.tr('记下你的想法', 'Your thoughts'),
            fieldKey: const ValueKey('bangumi-comment'),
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
                NouveauSwitch(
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
            NouveauFormMessage.error(
              localizedErrorMessage(e, chinese: context.isChinese) ??
                  context.tr('无法保存，请重试', 'Could not save. Try again.'),
            ),
          ],
          const SizedBox(height: 16),
          Wrap(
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
          ),
          if (_isBook)
            Align(
              alignment: Alignment.centerLeft,
              child: NouveauButton(
                variant: NouveauButtonVariant.text,
                icon: const Icon(Icons.menu_book_outlined, size: 18),
                label: Text(
                  context.tr(
                    '在 Bangumi 管理阅读进度',
                    'Update reading progress on Bangumi',
                  ),
                ),
                onPressed: _busy
                    ? null
                    : () => ShioriShare.openWithFeedback(
                        context,
                        subject.siteUrl,
                      ),
              ),
            ),
          if (entry != null)
            Align(
              alignment: Alignment.centerLeft,
              child: NouveauButton(
                variant: NouveauButtonVariant.text,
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
