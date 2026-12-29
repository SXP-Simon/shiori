import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/state/bangumi_session.dart' show BangumiStatus;
import 'package:shiori/state/hikarinagi_session.dart';
import 'package:shiori/ui/widgets/entry_number_input.dart';
import 'package:shiori/ui/widgets/shiori_toast.dart';
import 'package:shiori_ui/shiori_ui.dart';

/// Optional draft copied from the user's local Bangumi entry.
/// Only applied when the user taps the explicit prefill button — never auto-submitted.
@immutable
class HikarinagiBangumiDraft {
  const HikarinagiBangumiDraft({
    required this.status,
    required this.score,
    required this.comment,
    required this.isPrivate,
  });

  final HikarinagiRecordStatus status;
  final int score;
  final String comment;
  final bool isPrivate;

  static HikarinagiRecordStatus mapBangumiStatus(BangumiStatus status) =>
      switch (status) {
        BangumiStatus.wish => HikarinagiRecordStatus.plan,
        BangumiStatus.watching => HikarinagiRecordStatus.going,
        BangumiStatus.completed => HikarinagiRecordStatus.completed,
        BangumiStatus.onHold => HikarinagiRecordStatus.onHold,
        BangumiStatus.dropped => HikarinagiRecordStatus.dropped,
      };
}

String hikarinagiStatusLabel(
  BuildContext context,
  HikarinagiRecordStatus status,
) => switch (status) {
  HikarinagiRecordStatus.plan => context.tr('想读/想玩', 'Planned'),
  HikarinagiRecordStatus.going => context.tr('进行中', 'In progress'),
  HikarinagiRecordStatus.completed => context.tr('已完成', 'Completed'),
  HikarinagiRecordStatus.onHold => context.tr('搁置', 'On hold'),
  HikarinagiRecordStatus.dropped => context.tr('抛弃', 'Dropped'),
};

/// Result returned when the record editor closes after a write/delete.
typedef HikarinagiRecordResult = ({bool deleted, CatalogWorkRecordDto? record});

/// Opens the record & collection membership editor sheet for a Hikarinagi work.
Future<HikarinagiRecordResult?> showHikarinagiRecordSheet(
  BuildContext context, {
  required HikarinagiSession session,
  required HikarinagiEntryType workType,
  required int workId,
  required String title,
  CatalogWorkRecordDto? initialRecord,
  HikarinagiBangumiDraft? bangumiDraft,
}) async {
  final epoch = session.epoch;
  final result = await showNouveauModalSheet<HikarinagiRecordResult>(
    context: context,
    enableDrag: false,
    builder: (_) => ListenableBuilder(
      listenable: session,
      child: _HikarinagiRecordSheet(
        session: session,
        workType: workType,
        workId: workId,
        title: title,
        initialRecord: initialRecord,
        bangumiDraft: bangumiDraft,
        epoch: epoch,
      ),
      builder: (ctx, child) => session.epoch == epoch
          ? child!
          : NouveauGlassBottomSheet(
              title: ctx.tr('账号已变更，请重新打开', 'Account changed. Reopen editor.'),
              child: NouveauVineButton(
                label: ctx.tr('关闭', 'Close'),
                onPressed: () => Navigator.pop(ctx),
              ),
            ),
    ),
  );
  if (result == null || !context.mounted || session.epoch != epoch) {
    return null;
  }
  showSuccessToast(
    context,
    result.deleted
        ? context.tr('已删除 Hikarinagi 记录', 'Removed Hikarinagi record')
        : context.tr('已保存至 Hikarinagi', 'Saved to Hikarinagi'),
  );
  return result;
}

class _HikarinagiRecordSheet extends StatefulWidget {
  const _HikarinagiRecordSheet({
    required this.session,
    required this.workType,
    required this.workId,
    required this.title,
    required this.initialRecord,
    required this.bangumiDraft,
    required this.epoch,
  });

  final HikarinagiSession session;
  final HikarinagiEntryType workType;
  final int workId;
  final String title;
  final CatalogWorkRecordDto? initialRecord;
  final HikarinagiBangumiDraft? bangumiDraft;
  final int epoch;

  @override
  State<_HikarinagiRecordSheet> createState() => _HikarinagiRecordSheetState();
}

class _HikarinagiRecordSheetState extends State<_HikarinagiRecordSheet> {
  HikarinagiSession get session => widget.session;

  late HikarinagiRecordStatus _status =
      widget.initialRecord?.status ?? HikarinagiRecordStatus.going;
  late bool _private = widget.initialRecord?.statusPrivate ?? false;
  late bool _spoiler = widget.initialRecord?.review?.spoiler ?? false;
  late final _scoreController = TextEditingController(
    text: widget.initialRecord?.score?.toString() ?? '',
  );
  late final _reviewController = TextEditingController(
    text: widget.initialRecord?.review?.text ?? '',
  );

  bool _saving = false;
  bool _loadingCollections = true;
  bool _prefilled = false;
  Object? _error;
  Object? _collectionsError;
  List<CatalogCollectionDto> _collections = const [];
  Set<int> _memberCollectionIds = {};
  final Set<int> _busyCollections = {};

  @override
  void initState() {
    super.initState();
    unawaited(_loadCollections());
  }

  @override
  void dispose() {
    _scoreController.dispose();
    _reviewController.dispose();
    super.dispose();
  }

  bool _stillValid() => mounted && session.epoch == widget.epoch;

  Future<void> _loadCollections() async {
    try {
      final list = await session.client.listCollections();
      if (!_stillValid()) return;
      final members = <int>{};
      for (final col in list) {
        final ids = await session.client.listCollectionWorkIds(
          col.id,
          type: widget.workType,
        );
        if (!_stillValid()) return;
        if (ids.contains(widget.workId)) members.add(col.id);
      }
      setState(() {
        _collections = list;
        _memberCollectionIds = members;
        _loadingCollections = false;
        _collectionsError = null;
      });
    } catch (e) {
      if (!_stillValid()) return;
      setState(() {
        _loadingCollections = false;
        _collectionsError = e;
      });
    }
  }

  void _applyBangumiDraft() {
    final draft = widget.bangumiDraft;
    if (draft == null || _saving) return;
    setState(() {
      _status = draft.status;
      _private = draft.isPrivate;
      _scoreController.text =
          (draft.status != HikarinagiRecordStatus.plan &&
              draft.score >= 1 &&
              draft.score <= 10)
          ? '${draft.score}'
          : '';
      if (draft.comment.trim().isNotEmpty) {
        _reviewController.text = draft.comment.trim();
      }
      _prefilled = true;
      _error = null;
    });
  }

  Future<void> _saveRecord() async {
    if (_saving || !_stillValid()) return;

    int? parsedScore;
    final rawScore = _scoreController.text.trim();
    if (_status != HikarinagiRecordStatus.plan && rawScore.isNotEmpty) {
      final whole = _scoreController.wholeNumber;
      if (whole == null || whole < 1 || whole > 10) {
        setState(() => _error = 'SCORE_INVALID');
        return;
      }
      parsedScore = whole;
    }

    final route = ModalRoute.of(context);
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final clearScore =
          _status == HikarinagiRecordStatus.plan ||
          (rawScore.isEmpty && widget.initialRecord?.score != null);
      final reviewText = _reviewController.text.trim();
      final saved = await session.client.saveRecord(
        widget.workType,
        widget.workId,
        status: _status,
        statusPrivate: _private,
        score: parsedScore,
        clearScore: clearScore && parsedScore == null,
        reviewText: reviewText,
        reviewSpoiler: reviewText.isEmpty ? null : _spoiler,
        clearReview: reviewText.isEmpty && widget.initialRecord?.review != null,
      );
      if (!mounted || !_stillValid() || route?.isCurrent == false) return;
      Navigator.pop<HikarinagiRecordResult>(context, (
        deleted: false,
        record: saved,
      ));
    } catch (e) {
      if (!_stillValid()) return;
      setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _deleteRecord() async {
    if (_saving || !_stillValid()) return;
    final confirmed = await showNouveauGlassBottomSheet<bool>(
      context: context,
      title: context.tr('删除 Hikarinagi 记录？', 'Delete record?'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            context.tr(
              '将从 Hikarinagi 移除该作品的状态、评分与短评。',
              'Removes status, score, and short review from Hikarinagi.',
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              NouveauButton(
                variant: NouveauButtonVariant.outlined,
                onPressed: () => Navigator.pop(context, false),
                label: Text(context.tr('取消', 'Cancel')),
              ),
              NouveauVineButton(
                label: context.tr('删除', 'Delete'),
                onPressed: () => Navigator.pop(context, true),
              ),
            ],
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted || !_stillValid()) return;

    final route = ModalRoute.of(context);
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await session.client.deleteRecord(widget.workType, widget.workId);
      if (!mounted || !_stillValid() || route?.isCurrent == false) return;
      Navigator.pop<HikarinagiRecordResult>(context, (
        deleted: true,
        record: null,
      ));
    } catch (e) {
      if (!_stillValid()) return;
      setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _toggleCollection(CatalogCollectionDto col) async {
    if (_saving || _busyCollections.contains(col.id) || !_stillValid()) return;
    final inCollection = _memberCollectionIds.contains(col.id);
    setState(() {
      _busyCollections.add(col.id);
      _collectionsError = null;
    });
    try {
      if (inCollection) {
        await session.client.removeCollectionItem(
          col.id,
          widget.workType,
          widget.workId,
        );
      } else {
        await session.client.addCollectionItem(
          col.id,
          widget.workType,
          widget.workId,
        );
      }
      if (!_stillValid()) return;
      setState(() {
        if (inCollection) {
          _memberCollectionIds.remove(col.id);
        } else {
          _memberCollectionIds.add(col.id);
        }
      });
    } catch (e) {
      if (!_stillValid()) return;
      setState(() => _collectionsError = e);
    } finally {
      if (mounted) setState(() => _busyCollections.remove(col.id));
    }
  }

  String _formatError(BuildContext context, Object error) {
    if (error == 'SCORE_INVALID') {
      return context.tr(
        '评分须为 1–10 的整数，已保留原输入内容。',
        'Score must be an integer from 1 to 10.',
      );
    }
    if (error is HikarinagiApiError) {
      if (error.isForbidden) {
        return context.tr(
          '缺少所需权限（403 AUTH_FORBIDDEN），请重新授权并勾选 status:read/write 与 collection:read/write。',
          'Missing required scope (403 AUTH_FORBIDDEN). Reconnect with status/collection scopes.',
        );
      }
      if (error.isRateLimited) {
        final secs = error.retryAfter?.inSeconds;
        return secs != null
            ? context.tr(
                '请求过快（429），请在 $secs 秒后重试。',
                'Rate limited (429). Retry in ${secs}s.',
              )
            : context.tr(
                '请求过快（429），请稍后重试。',
                'Rate limited (429). Retry shortly.',
              );
      }
      if (error.isTokenInvalid) {
        return context.tr(
          '授权令牌无效或已撤销（401），请重新连接 Hikarinagi。',
          'Token invalid or revoked (401). Please reconnect.',
        );
      }
      return context.tr(
        '操作失败（${error.code}）',
        'Request failed (${error.code})',
      );
    }
    return context.tr('操作失败，请检查网络后重试。', 'Action failed. Check network.');
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = context.nouveau.scheme;
    final isPlan = _status == HikarinagiRecordStatus.plan;

    return NouveauGlassBottomSheet(
      title: context.tr('Hikarinagi 记录与收藏', 'Hikarinagi record'),
      titleIcon: Icons.bookmark_added_outlined,
      child: ExcludeFocus(
        excluding: _saving,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(widget.title, style: text.titleMedium),
            if (widget.bangumiDraft != null) ...[
              const SizedBox(height: 10),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: NouveauButton(
                  key: const ValueKey('hikarinagi-prefill-bangumi'),
                  variant: NouveauButtonVariant.outlined,
                  icon: const Icon(Icons.auto_fix_high_rounded, size: 17),
                  onPressed: _saving ? null : _applyBangumiDraft,
                  label: Text(
                    context.tr('填入当前 Bangumi 状态与评分', 'Prefill from Bangumi'),
                  ),
                ),
              ),
              if (_prefilled) ...[
                const SizedBox(height: 6),
                Text(
                  context.tr(
                    '已填入草稿，确认无误后点击「保存记录」才会提交。',
                    'Draft prefilled. Tap Save to submit.',
                  ),
                  style: text.bodySmall?.copyWith(color: scheme.primary),
                ),
              ],
            ],
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final st in HikarinagiRecordStatus.values)
                  NouveauSelectablePill(
                    key: ValueKey('hikarinagi-status-${st.apiValue}'),
                    label: hikarinagiStatusLabel(context, st),
                    selected: _status == st,
                    enabled: !_saving,
                    onTap: () {
                      if (_saving) return;
                      setState(() {
                        _status = st;
                        _error = null;
                      });
                    },
                  ),
              ],
            ),
            const SizedBox(height: 10),
            NouveauSwitchTile(
              title: Text(context.tr('仅自己可见（私密状态）', 'Private status')),
              value: _private,
              onChanged: _saving ? null : (v) => setState(() => _private = v),
            ),
            const SizedBox(height: 8),
            NouveauEditorSurface(
              height: null,
              hasError: _error == 'SCORE_INVALID',
              child: NouveauTextField(
                fieldKey: const ValueKey('hikarinagi-score'),
                controller: _scoreController,
                enabled: !_saving && !isPlan,
                keyboardType: TextInputType.number,
                textInputAction: TextInputAction.next,
                variant: NouveauFieldStyle.embedded,
                label: isPlan
                    ? context.tr(
                        '评分（想读/想玩状态下不可评分）',
                        'Score (disabled for PLAN)',
                      )
                    : context.tr('评分（1–10 整数，可留空）', 'Score (1–10 integer)'),
              ),
            ),
            const SizedBox(height: 8),
            NouveauEditorSurface(
              height: null,
              child: NouveauTextField(
                fieldKey: const ValueKey('hikarinagi-review'),
                controller: _reviewController,
                enabled: !_saving,
                minLines: 2,
                maxLines: 4,
                maxLength: 5000,
                textInputAction: TextInputAction.newline,
                variant: NouveauFieldStyle.embedded,
                label: context.tr('短评（可选）', 'Short review (optional)'),
              ),
            ),
            NouveauSwitchTile(
              title: Text(context.tr('短评含剧透', 'Contains spoilers')),
              value: _spoiler,
              onChanged: _saving ? null : (v) => setState(() => _spoiler = v),
            ),
            if (_error != null) ...[
              const SizedBox(height: 8),
              NouveauNoticeBanner(
                icon: Icons.error_outline_rounded,
                iconColor: scheme.error,
                message: _formatError(context, _error!),
              ),
            ],
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                NouveauVineButton(
                  label: _saving
                      ? context.tr('保存中…', 'Saving…')
                      : context.tr('保存记录', 'Save record'),
                  icon: Icons.check_rounded,
                  onPressed: _saving ? null : _saveRecord,
                ),
                if (widget.initialRecord != null)
                  NouveauButton(
                    variant: NouveauButtonVariant.outlined,
                    icon: const Icon(Icons.delete_outline_rounded, size: 17),
                    onPressed: _saving ? null : _deleteRecord,
                    label: Text(context.tr('删除记录', 'Delete')),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            const NouveauDivider(),
            const SizedBox(height: 12),
            Text(context.tr('收藏夹归属', 'Collections'), style: text.titleSmall),
            const SizedBox(height: 8),
            if (_loadingCollections)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: Center(child: NouveauSpinner()),
              )
            else if (_collectionsError != null)
              NouveauNoticeBanner(
                icon: Icons.lock_outline_rounded,
                iconColor: scheme.error,
                message: _formatError(context, _collectionsError!),
              )
            else if (_collections.isEmpty)
              Text(
                context.tr('暂无收藏夹', 'No collections yet.'),
                style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
              )
            else
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final col in _collections)
                    NouveauSelectablePill(
                      key: ValueKey('hikarinagi-col-${col.id}'),
                      label: col.name,
                      icon: _memberCollectionIds.contains(col.id)
                          ? Icons.bookmark_added_rounded
                          : Icons.bookmark_add_outlined,
                      selected: _memberCollectionIds.contains(col.id),
                      enabled: !_saving && !_busyCollections.contains(col.id),
                      onTap: () => _toggleCollection(col),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}
