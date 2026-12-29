import 'package:flutter/material.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/data/anilist/anilist_client.dart';
import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/state/app_controller.dart';

import 'cast.dart';
import 'common.dart';
import 'package:shiori/ui/widgets/shiori_toast.dart';
import 'private_content.dart';

Future<void> openAniListFavouriteOrder(
  BuildContext context,
  AppController controller, {
  required int userId,
  required AniListKind kind,
}) async {
  if (!controller.isAniListAuthenticated ||
      controller.anilistUser?.id != userId ||
      kind == AniListKind.user) {
    return;
  }
  final session = controller.aniListSession;
  final epoch = session.epoch;
  final saved = await Navigator.of(context).push<bool>(
    MaterialPageRoute(
      builder: (_) => _OrderPage(
        controller: controller,
        viewerId: userId,
        epoch: epoch,
        kind: kind,
      ),
    ),
  );
  if (saved != true || session.epoch != epoch) return;
  session.favouritesReordered(epoch);
  if (context.mounted && ModalRoute.isCurrentOf(context) == true) {
    showSuccessToast(context, context.tr('已保存喜欢顺序', 'Favorites reordered'));
  }
}

class _OrderPage extends StatefulWidget {
  const _OrderPage({
    required this.controller,
    required this.viewerId,
    required this.epoch,
    required this.kind,
  });
  final AppController controller;
  final int viewerId;
  final int epoch;
  final AniListKind kind;

  @override
  State<_OrderPage> createState() => _OrderPageState();
}

class _OrderPageState extends State<_OrderPage> {
  final _scroll = ScrollController();
  final _undo = <(int, int)>[];
  final _items = <AniListRef>[];
  AniListFavouriteOrder? _original;
  Object? _error;
  bool _loading = false;
  bool _saving = false;
  bool _submitted = false;
  bool _confirming = false;

  AppController get controller => widget.controller;
  bool get _active =>
      mounted &&
      controller.aniListSession.epoch == widget.epoch &&
      controller.isAniListAuthenticated &&
      controller.anilistUser?.id == widget.viewerId;
  bool get _dirty => _undo.isNotEmpty;
  bool get _conflict =>
      _error is AniListFavouriteOrderConflict ||
      _error is AniListFavouriteOrderUnavailable;
  bool get _editable =>
      _original != null && !_saving && !_submitted && !_conflict;
  List<int> get _ids => [for (final item in _items) item.id];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (!_active || _loading || _saving) return;
    setState(() {
      _loading = true;
      _original = null;
      _items.clear();
      _undo.clear();
      _error = null;
      _submitted = false;
    });
    try {
      final result = await controller.anilist.fetchFavouriteOrder(
        token: controller.anilistToken,
        viewerId: widget.viewerId,
        kind: widget.kind,
        isActive: () => _active,
      );
      if (!_active) return;
      setState(() {
        _original = result;
        _items.addAll(result.edges.map((edge) => edge.item));
      });
    } catch (e) {
      if (_active) setState(() => _error = e);
    } finally {
      _loading = false;
    }
  }

  void _undoLastMove() {
    if (_undo.isEmpty) return;
    final (from, to) = _undo.last;
    _move(from, to, undo: true);
  }

  void _move(int from, int to, {bool undo = false}) {
    if (!_active || !_editable || from == to) return;
    setState(() {
      _error = null;
      if (undo) {
        _undo.removeLast();
      } else {
        _undo.add((to, from));
      }
      _items.insert(to, _items.removeAt(from));
      if (_original!.matches(_ids)) _undo.clear();
    });
  }

  Future<void> _discard({bool reload = false}) async {
    if (_saving || _confirming || !_active) return;
    _confirming = true;
    final session = controller.aniListSession;
    final discard = await showNouveauGlassBottomSheet<bool>(
      context: context,
      title: _submitted
          ? context.tr('保存结果尚未确认', 'Save not confirmed')
          : context.tr('放弃未保存的排序？', 'Discard this order?'),
      titleIcon: Icons.reorder_rounded,
      child: aniListPrivateOverlay(
        session,
        widget.epoch,
        Builder(
          builder: (sheet) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              NouveauVineButton(
                label: _submitted || _conflict
                    ? context.tr('留在此页', 'Stay')
                    : context.tr('继续调整', 'Keep editing'),
                onPressed: () => Navigator.pop(sheet, false),
              ),
              const SizedBox(height: 8),
              NouveauVineButton(
                label: reload
                    ? context.tr('放弃并重新载入', 'Discard and reload')
                    : _submitted
                    ? context.tr('离开', 'Leave')
                    : context.tr('放弃修改', 'Discard'),
                secondary: true,
                onPressed: () => Navigator.pop(sheet, true),
              ),
            ],
          ),
        ),
      ),
    );
    _confirming = false;
    if (!mounted || discard != true || !_active) return;
    // A request with a lost response could have changed the remote order.
    if (_submitted || _error is AniListFavouriteOrderConflict) {
      session.favouritesReordered(widget.epoch);
    }
    if (reload) {
      await _load();
    } else {
      finishAniListRoute<bool>(context);
    }
  }

  Future<void> _save() async {
    if (_saving || !_dirty || !_active) return;
    if (_conflict) return _discard(reload: true);
    final checkOnly = _submitted;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final saved = await controller.anilist.updateFavouriteOrder(
        token: controller.anilistToken,
        original: _original!,
        ids: _ids,
        isActive: () => _active,
        onSubmit: () => _submitted = true,
        checkOnly: checkOnly,
      );
      if (!mounted || !_active) return;
      if (saved) {
        finishAniListRoute(context, true);
        return;
      }
      if (checkOnly) _submitted = false;
      if (ModalRoute.isCurrentOf(context) != true) return;
      showErrorToast(
        context,
        _submitted
            ? context.tr('顺序还未更新，请再次核对', 'Order not updated yet. Check again.')
            : context.tr('顺序未更新，可重新保存', 'Order unchanged. You can save again.'),
      );
    } catch (e) {
      if (!_active) return;
      _error = e;
      if (_scroll.hasClients) _scroll.jumpTo(0);
    } finally {
      if (_active) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller.aniListSession,
    builder: (context, _) {
      final title = context.tr('喜欢排序', 'Reorder');
      if (!_active) {
        return AniListPageScaffold(
          title: title,
          child: NouveauCrestEmptyState(
            title: context.tr(
              '账号已变更，请重新打开',
              'Account changed. Reopen this page.',
            ),
            actionLabel: context.tr('返回', 'Back'),
            onAction: () => Navigator.maybePop(context),
          ),
        );
      }
      return PopScope<bool>(
        canPop: !_saving && !_dirty,
        onPopInvokedWithResult: (popped, _) {
          if (!popped) _discard();
        },
        child: AniListPageScaffold(
          title: title,
          actions: [
            if (_dirty && _editable)
              IconButton(
                tooltip: context.tr('撤销上次移动', 'Undo last move'),
                icon: const Icon(Icons.undo_rounded),
                onPressed: _undoLastMove,
              ),
            if (_items.length > 1) _saveAction(context),
          ],
          child: _body(context),
        ),
      );
    },
  );

  Widget _saveAction(BuildContext context) {
    if (_saving) {
      return const Padding(
        padding: EdgeInsets.symmetric(horizontal: 16),
        child: SizedBox.square(
          dimension: 18,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      );
    }
    final label = _conflict
        ? context.tr('重新载入', 'Reload')
        : _submitted
        ? context.tr('核对顺序', 'Check order')
        : context.tr('保存', 'Save');
    final action = _dirty ? _save : null;
    if (MediaQuery.sizeOf(context).width < 340 ||
        MediaQuery.textScalerOf(context).scale(14) > 19) {
      return IconButton(
        tooltip: label,
        onPressed: action,
        icon: Icon(
          _conflict || _submitted ? Icons.refresh_rounded : Icons.check_rounded,
        ),
      );
    }
    return TextButton(onPressed: action, child: Text(label));
  }

  Widget _body(BuildContext context) {
    final kind = widget.kind.nameFor(chinese: context.isChinese);
    final inset = ((MediaQuery.sizeOf(context).width - 720) / 2).clamp(
      16.0,
      double.infinity,
    );
    if (_original == null) {
      if (_error is AniListFavouriteOrderUnavailable) {
        return NouveauCrestEmptyState(
          title: kind,
          subtitle: aniListError(context, _error!),
        );
      }
      if (_error != null) return AniListFailure(_error!, retry: _load);
      return AniListSkeletonList(
        inset: inset,
        header: Padding(
          padding: EdgeInsets.fromLTRB(inset, 10, inset, 16),
          child: const Column(
            children: [
              NouveauSkeletonLine(fraction: .32, height: 17),
              SizedBox(height: 10),
              NouveauSkeletonLine(fraction: .78),
            ],
          ),
        ),
        item: const AniListSkeleton.credit(),
      );
    }
    if (_items.length < 2) {
      return NouveauCrestEmptyState(
        title: kind,
        subtitle: context.tr(
          '至少喜欢两项后即可排序',
          'Add at least two favorites to reorder them.',
        ),
      );
    }
    final theme = Theme.of(context).textTheme;
    return ReorderableListView.builder(
      scrollController: _scroll,
      padding: EdgeInsets.fromLTRB(inset, 8, inset, 32),
      header: Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('$kind · ${_items.length}', style: theme.titleMedium),
            const SizedBox(height: 4),
            Text(
              _submitted && !_saving && !_conflict
                  ? context.tr(
                      '请核对服务器上的顺序。核对时只会读取，不会重复提交。',
                      'Check the order on AniList. This only reads your favorites and won’t submit them again.',
                    )
                  : context.tr(
                      '拖动右侧手柄或点箭头调整，保存后同步到 AniList。',
                      'Drag the handles or use the arrows. Save to sync with AniList.',
                    ),
              style: theme.bodySmall?.copyWith(
                color: context.nouveau.scheme.onSurfaceVariant,
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 10),
              Text(
                aniListError(context, _error!),
                style: theme.bodySmall?.copyWith(
                  color: context.nouveau.scheme.error,
                ),
              ),
            ],
          ],
        ),
      ),
      buildDefaultDragHandles: false,
      onReorderItem: _move,
      itemCount: _items.length,
      itemBuilder: (context, i) => _OrderRow(
        key: ValueKey(_items[i].id),
        item: _items[i],
        index: i,
        count: _items.length,
        changed: _items[i].id != _original!.edges[i].item.id,
        onMove: _editable ? _move : null,
      ),
    );
  }
}

class _OrderRow extends StatelessWidget {
  const _OrderRow({
    super.key,
    required this.item,
    required this.index,
    required this.count,
    required this.changed,
    required this.onMove,
  });

  final AniListRef item;
  final int index;
  final int count;
  final bool changed;
  final ReorderCallback? onMove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).textTheme;
    final scheme = context.nouveau.scheme;
    final enabled = onMove != null;
    const buttonStyle = ButtonStyle(
      minimumSize: WidgetStatePropertyAll(
        Size.square(kMinInteractiveDimension),
      ),
    );
    final arrows = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          tooltip: context.isChinese
              ? '上移 ${item.name}'
              : 'Move ${item.name} up',
          style: buttonStyle,
          icon: const Icon(Icons.keyboard_arrow_up_rounded),
          onPressed: enabled && index > 0
              ? () => onMove!(index, index - 1)
              : null,
        ),
        IconButton(
          tooltip: context.isChinese
              ? '下移 ${item.name}'
              : 'Move ${item.name} down',
          style: buttonStyle,
          icon: const Icon(Icons.keyboard_arrow_down_rounded),
          onPressed: enabled && index + 1 < count
              ? () => onMove!(index, index + 1)
              : null,
        ),
      ],
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: AniListPanel(
        padding: const EdgeInsets.fromLTRB(12, 10, 6, 10),
        highlighted: changed,
        child: LayoutBuilder(
          builder: (context, box) {
            final compact =
                box.maxWidth < 305 ||
                MediaQuery.textScalerOf(context).scale(14) > 20;
            return Row(
              children: [
                AniListPortrait(
                  item,
                  width: 42,
                  height: item.kind.isMedia ? 58 : 46,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '#${index + 1}${item.subtitle.isEmpty ? '' : ' · ${item.subtitle}'}',
                        style: theme.labelSmall?.copyWith(
                          color: scheme.primary,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        item.name,
                        style: theme.titleSmall,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (compact) arrows,
                    ],
                  ),
                ),
                if (!compact) arrows,
                ReorderableDragStartListener(
                  index: index,
                  enabled: enabled,
                  child: MouseRegion(
                    cursor: enabled
                        ? SystemMouseCursors.grab
                        : SystemMouseCursors.basic,
                    child: Tooltip(
                      message: context.tr('拖动排序', 'Drag to reorder'),
                      child: SizedBox(
                        width: kMinInteractiveDimension,
                        height: 56,
                        child: Icon(
                          Icons.drag_indicator_rounded,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
