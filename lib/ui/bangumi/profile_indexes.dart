part of 'profile.dart';

Future<bool> addBgmToIndex(
  BuildContext context,
  AppController app,
  BangumiSubject subject,
) async {
  final session = app.bangumi;
  if (!session.authenticated) {
    await showBangumiAccount(context, session);
    return false;
  }
  final user = session.viewer!;
  final epoch = session.epoch;
  final target = await pushBgm<BangumiIndex>(
    context,
    ListenableBuilder(
      listenable: session,
      builder: (ctx, _) => BgmScaffold(
        title: ctx.tr('选择我的目录', 'Choose your index'),
        child: epoch != session.epoch || !session.authenticated
            ? BgmMessage(
                ctx.tr('账号已变更，请返回', 'Account changed. Go back to continue.'),
              )
            : BgmIndexList(
                controller: app,
                identity: epoch,
                before: [
                  _CreateIndex(
                    app: app,
                    user: user,
                    onCreated: (v) => Navigator.pop(ctx, v),
                  ),
                ],
                request: (offset) =>
                    session.client.indexes(user, offset: offset),
                onSelect: (index) => Navigator.pop(ctx, index),
              ),
      ),
    ),
  );
  if (target == null ||
      !context.mounted ||
      epoch != session.epoch ||
      !session.authenticated) {
    return false;
  }
  return await _editIndex(
        context,
        app,
        BangumiIndexAction.add,
        index: target,
        subject: subject,
      ) !=
      null;
}

class _CreateIndex extends StatelessWidget {
  const _CreateIndex({
    required this.app,
    required this.user,
    required this.onCreated,
  });
  final AppController app;
  final BangumiUser user;
  final ValueChanged<BangumiIndex> onCreated;

  @override
  Widget build(BuildContext context) {
    final session = app.bangumi;
    return ListenableBuilder(
      listenable: session,
      builder: (ctx, _) {
        if (!session.authenticated || session.viewer?.id != user.id) {
          return const SizedBox.shrink();
        }
        return Padding(
          padding: bgmPadding(context, top: 8, bottom: 8),
          child: Align(
            alignment: Alignment.centerLeft,
            child: NouveauVineButton(
              icon: Icons.playlist_add_rounded,
              label: ctx.tr('新建目录', 'New index'),
              onPressed: () async {
                final epoch = session.epoch;
                final result = await _editIndex(
                  ctx,
                  app,
                  BangumiIndexAction.create,
                );
                if (!ctx.mounted || result == null || epoch != session.epoch) {
                  return;
                }
                onCreated(result);
              },
            ),
          ),
        );
      },
    );
  }
}

class _IndexActions extends StatefulWidget {
  const _IndexActions({
    required this.app,
    required this.index,
    required this.savedBy,
    required this.onEdit,
  });
  final AppController app;
  final BangumiIndex index;
  final int? savedBy;
  final Future<void> Function(BangumiIndexAction) onEdit;

  @override
  State<_IndexActions> createState() => _IndexActionsState();
}

class _IndexActionsState extends State<_IndexActions> {
  bool _opening = false;

  Future<void> _run(
    BuildContext ctx,
    BangumiSession session,
    Future<void> Function(int epoch) action,
  ) async {
    if (_opening) return;
    final epoch = session.epoch;
    setState(() => _opening = true);
    try {
      if (!ctx.mounted || epoch != session.epoch) return;
      await action(epoch);
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.app.bangumi;
    return ListenableBuilder(
      listenable: session,
      builder: (ctx, _) {
        if (!session.authenticated) {
          return Align(
            alignment: Alignment.centerLeft,
            child: NouveauButton(
              variant: NouveauButtonVariant.text,
              icon: const Icon(Icons.account_circle_outlined),
              label: Text(ctx.tr('连接 Bangumi', 'Connect Bangumi')),
              onPressed: _opening
                  ? null
                  : () => _run(
                      ctx,
                      session,
                      (_) => showBangumiAccount(ctx, session),
                    ),
            ),
          );
        }
        final owner = session.viewer!;
        // v0 has no "is collected" route for indexes. Only show Remove
        // after an explicit save or when opened from this user's saved list.
        final saved =
            session.indexSaved(widget.index.id) ?? (owner.id == widget.savedBy);
        final mine = widget.index.ownedBy(owner);
        final saveAction = saved
            ? BangumiIndexAction.remove
            : BangumiIndexAction.save;
        return Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (mine) ...[
                NouveauVineButton(
                  label: ctx.tr('添加条目', 'Add a title'),
                  icon: Icons.add_rounded,
                  onPressed: _opening
                      ? null
                      : () => _run(ctx, session, (epoch) async {
                          if (!ctx.mounted ||
                              epoch != session.epoch ||
                              !session.authenticated ||
                              !widget.index.ownedBy(session.viewer)) {
                            return;
                          }
                          await widget.onEdit(BangumiIndexAction.add);
                        }),
                ),
                NouveauVineButton(
                  label: ctx.tr('编辑目录', 'Edit index'),
                  icon: Icons.edit_outlined,
                  secondary: true,
                  onPressed: _opening
                      ? null
                      : () => _run(ctx, session, (epoch) async {
                          if (!ctx.mounted ||
                              epoch != session.epoch ||
                              !session.authenticated ||
                              !widget.index.ownedBy(session.viewer)) {
                            return;
                          }
                          await widget.onEdit(BangumiIndexAction.update);
                        }),
                ),
              ],
              if (!mine || saved)
                NouveauVineButton(
                  label: saved
                      ? ctx.tr('取消收藏目录', 'Unsave index')
                      : ctx.tr('收藏目录', 'Save index'),
                  icon: saved
                      ? Icons.bookmark_remove_outlined
                      : Icons.bookmark_add_outlined,
                  secondary: saved,
                  onPressed: _opening
                      ? null
                      : () => _run(ctx, session, (epoch) async {
                          if (!ctx.mounted ||
                              epoch != session.epoch ||
                              !session.authenticated) {
                            return;
                          }
                          await _editIndex(
                            ctx,
                            widget.app,
                            saveAction,
                            index: widget.index,
                          );
                        }),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _IndexItemMenu extends StatelessWidget {
  const _IndexItemMenu({
    required this.session,
    required this.index,
    required this.onEdit,
  });
  final BangumiSession session;
  final BangumiIndex index;
  final ValueChanged<BangumiIndexAction> onEdit;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: session,
    builder: (ctx, _) {
      if (!session.authenticated || !index.ownedBy(session.viewer)) {
        return const Icon(Icons.chevron_right_rounded, size: 18);
      }
      final epoch = session.epoch;
      return NouveauMenu<BangumiIndexAction>(
        tooltip: ctx.tr('管理目录条目', 'Manage index title'),
        onSelect: (action) {
          if (ctx.mounted && epoch == session.epoch) onEdit(action);
        },
        items: [
          NouveauMenuItem(
            value: BangumiIndexAction.editItem,
            label: ctx.tr('编辑评语与排序', 'Edit note and order'),
          ),
          NouveauMenuItem(
            value: BangumiIndexAction.removeItem,
            label: ctx.tr('从目录移除', 'Remove from index'),
            destructive: true,
          ),
        ],
      );
    },
  );
}

Future<BangumiIndex?> _editIndex(
  BuildContext context,
  AppController app,
  BangumiIndexAction action, {
  BangumiIndex? index,
  BangumiSubject? subject,
  BangumiIndexItem? item,
}) {
  final epoch = app.bangumi.epoch;
  Widget editor(BangumiIndexRow? row) => _IndexEditor(
    app: app,
    epoch: epoch,
    action: action,
    index: index,
    subject: subject ?? item?.subject,
    row: row,
  );
  return showNouveauModalSheet<BangumiIndex>(
    context: context,
    enableDrag: false,
    builder: (ctx) => item == null
        ? editor(null)
        : BgmRead<BangumiIndexRow>(
            load: () => app.bangumi.client.previewIndexItem(
              index!,
              item,
              active: () {
                if (!ctx.mounted ||
                    app.bangumi.epoch != epoch ||
                    !app.bangumi.authenticated ||
                    !index.ownedBy(app.bangumi.viewer)) {
                  throw LocalizedStateError(
                    '账号已变更，请返回',
                    'Account changed. Go back to continue.',
                  );
                }
              },
            ),
            placeholder: NouveauGlassBottomSheet(
              title: ctx.tr('正在核对条目', 'Checking title'),
              child: Column(
                children: [
                  const NouveauProgressBar(),
                  NouveauButton(
                    variant: NouveauButtonVariant.text,
                    onPressed: () => Navigator.pop(ctx),
                    label: Text(ctx.tr('取消', 'Cancel')),
                  ),
                ],
              ),
            ),
            onError: (error, retry) => NouveauGlassBottomSheet(
              title: ctx.tr('暂时无法核对', 'Unable to verify'),
              child: Column(
                children: [
                  BgmMessage(bgmError(ctx, error), retry: retry),
                  NouveauButton(
                    variant: NouveauButtonVariant.text,
                    onPressed: () =>
                        ShioriShare.openWithFeedback(ctx, index!.siteUrl),
                    icon: const Icon(Icons.open_in_new_rounded),
                    label: Text(ctx.tr('在 Bangumi 核对', 'Check on Bangumi')),
                  ),
                  NouveauButton(
                    variant: NouveauButtonVariant.text,
                    onPressed: () => Navigator.pop(ctx),
                    label: Text(ctx.tr('取消', 'Cancel')),
                  ),
                ],
              ),
            ),
            builder: editor,
          ),
  );
}

class _IndexEditor extends StatefulWidget {
  const _IndexEditor({
    required this.app,
    required this.epoch,
    required this.action,
    required this.index,
    required this.subject,
    required this.row,
  });
  final AppController app;
  final int epoch;
  final BangumiIndexAction action;
  final BangumiIndex? index;
  final BangumiSubject? subject;
  final BangumiIndexRow? row;
  @override
  State<_IndexEditor> createState() => _IndexEditorState();
}

class _IndexEditorState extends State<_IndexEditor> {
  late final _title = TextEditingController(
    text: _update ? widget.index!.title : null,
  );
  late final _description = TextEditingController(
    text: _update ? widget.index!.description : widget.row?.item.comment,
  );
  late final _order = TextEditingController(text: widget.row?.sort.toString());
  late BangumiSubject? _subject = widget.subject;
  BangumiIndexEdit? _uncertain;
  BangumiIndexEdit? _preview;
  bool _busy = false, _sending = false, _reviewed = false;
  Object? _error;
  BangumiSession get _session => widget.app.bangumi;
  bool get _current => widget.epoch == _session.epoch && _session.authenticated;
  bool get _create => widget.action == BangumiIndexAction.create;
  bool get _add => widget.action == BangumiIndexAction.add;
  bool get _update => widget.action == BangumiIndexAction.update;
  bool get _editItem => widget.action == BangumiIndexAction.editItem;
  bool get _removeItem => widget.action == BangumiIndexAction.removeItem;

  @override
  void dispose() {
    _title.dispose();
    _description.dispose();
    _order.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy || !_current) return;
    final route = ModalRoute.of(context);
    bool active() => mounted && _current && route?.isCurrent == true;
    setState(() {
      _busy = true;
      _sending = _uncertain != null;
      _error = null;
    });
    FocusScope.of(context).unfocus();
    try {
      if (_uncertain case final previous?) {
        if (!_reviewed) return;
        await _session.confirmIndexChecked(
          previous,
          expectedEpoch: widget.epoch,
        );
        if (mounted && active()) Navigator.pop(context);
        return;
      }
      if (_add && _subject == null) {
        final raw = _title.text.trim();
        final link = BangumiLink.parse(raw);
        final id = link?.page == 'subject' ? link!.id : _title.wholeNumber ?? 0;
        if (id <= 0 || id > 999999999) {
          throw LocalizedArgumentError(
            '请输入 Bangumi 条目 ID 或链接',
            'Enter a Bangumi subject ID or URL.',
          );
        }
        final subject = await _session.client.subject(id);
        if (active()) setState(() => _subject = subject);
        return;
      }
      final order = _order.text.trim();
      final int sort;
      if (_preview != null) {
        sort = 0;
      } else if (_add) {
        sort = order.isEmpty ? 0 : (_order.wholeNumber ?? -1);
      } else if (_editItem) {
        sort = _order.wholeNumber ?? -1;
      } else {
        sort = 0;
      }
      if (_preview == null &&
          (_add || _editItem) &&
          (sort < 0 || sort > 0xffffff)) {
        throw LocalizedArgumentError(
          '请检查条目，排序值应在 0 至 16777215 之间',
          'Check the title and enter an order from 0 to 16777215.',
        );
      }
      final edit =
          _preview ??
          switch (widget.action) {
            BangumiIndexAction.create => BangumiIndexEdit.create(
              _title.text,
              _description.text,
            ),
            BangumiIndexAction.add => BangumiIndexEdit.add(
              widget.index!,
              _subject!,
              comment: _description.text,
              sort: sort,
            ),
            BangumiIndexAction.update => BangumiIndexEdit.update(
              widget.index!,
              _title.text,
              _description.text,
            ),
            BangumiIndexAction.editItem => BangumiIndexEdit.editItem(
              widget.index!,
              widget.row!,
              sort: sort,
              comment: _description.text,
            ),
            BangumiIndexAction.removeItem => BangumiIndexEdit.removeItem(
              widget.index!,
              widget.row!,
            ),
            BangumiIndexAction.save ||
            BangumiIndexAction.remove => BangumiIndexEdit.collect(
              widget.index!,
              save: widget.action == BangumiIndexAction.save,
            ),
          };
      if ((_update || _editItem) && _preview == null) {
        _session.client.validateIndexEdit(edit);
        setState(() => _preview = edit);
        return;
      }
      try {
        final result = await _session.writeIndex(
          edit,
          expectedEpoch: widget.epoch,
          active: active,
          onSending: () {
            if (mounted) setState(() => _sending = true);
          },
        );
        if (mounted && active()) {
          final status = switch (widget.action) {
            BangumiIndexAction.create => context.tr(
              '已创建公开目录',
              'Public index created',
            ),
            BangumiIndexAction.add => context.tr('已添加到目录', 'Added to index'),
            BangumiIndexAction.removeItem => context.tr(
              '已从目录移除',
              'Removed from index',
            ),
            BangumiIndexAction.update || BangumiIndexAction.editItem =>
              context.tr('已保存目录修改', 'Index changes saved'),
            BangumiIndexAction.save => context.tr('已收藏目录', 'Index saved'),
            BangumiIndexAction.remove => context.tr(
              '已取消收藏目录',
              'Index removed from favorites',
            ),
          };
          showSuccessToast(context, status);
          Navigator.pop(context, result);
        }
      } on BangumiIndexUnconfirmed {
        _uncertain = edit;
        rethrow;
      }
    } catch (e) {
      if (active()) setState(() => _error = e);
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _sending = false;
        });
      }
    }
  }

  Widget _field(
    TextEditingController controller,
    String label, {
    int lines = 1,
    bool numeric = false,
    bool preserveLines = false,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: NouveauEditorSurface(
      height: null,
      child: NouveauTextField(
        controller: controller,
        enabled: !_busy,
        keyboardType: numeric
            ? TextInputType.number
            : lines > 1
            ? TextInputType.multiline
            : TextInputType.text,
        // Flutter's single-line formatter joins digits on pasted lines.
        minLines: lines == 1 ? 1 : 2,
        maxLines: numeric || preserveLines ? 2 : lines,
        textInputAction: numeric || preserveLines ? TextInputAction.done : null,
        variant: NouveauFieldStyle.embedded,
        label: label,
      ),
    ),
  );

  Widget _value(
    BuildContext ctx,
    String label,
    String value, {
    bool proposed = false,
  }) {
    final text = Theme.of(ctx).textTheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: text.labelMedium?.copyWith(
              color: proposed
                  ? ctx.nouveau.accentInk
                  : ctx.nouveau.scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            value.isEmpty ? ctx.tr('（空）', '(empty)') : value,
            style: proposed ? text.titleSmall : text.bodyMedium,
          ),
        ],
      ),
    );
  }

  List<Widget> _changes(BuildContext ctx, BangumiIndexEdit edit) {
    final old = edit.row;
    final before = old?.item.comment ?? edit.index!.description;
    return [
      if (old == null && edit.title != edit.index!.title)
        _value(
          ctx,
          ctx.tr('新名称', 'New index title'),
          edit.title,
          proposed: true,
        ),
      if (old != null && edit.sort != old.sort) ...[
        _value(ctx, ctx.tr('原排序', 'Previous order'), old.sort.toString()),
        _value(
          ctx,
          ctx.tr('新排序', 'New order'),
          edit.sort.toString(),
          proposed: true,
        ),
      ],
      if (edit.description != before) ...[
        _value(
          ctx,
          old == null
              ? ctx.tr('原简介', 'Previous description')
              : ctx.tr('原评语', 'Previous note'),
          before,
        ),
        _value(
          ctx,
          old == null
              ? ctx.tr('新简介', 'New description')
              : ctx.tr('新评语', 'New note'),
          edit.description,
          proposed: true,
        ),
      ],
    ];
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _session,
    builder: (ctx, _) {
      if (!_current) {
        return NouveauGlassBottomSheet(
          title: ctx.tr('账号已变更，请重新打开', 'Account changed. Reopen this sheet.'),
          child: NouveauVineButton(
            label: ctx.tr('关闭', 'Close'),
            onPressed: () => Navigator.pop(ctx),
          ),
        );
      }
      final index = widget.index;
      final subject = _subject;
      final user = _session.viewer!;
      final text = Theme.of(ctx).textTheme;
      final checking = _uncertain != null;
      final picking = _add && subject == null;
      final reviewing = _preview != null || _removeItem;
      final title = switch (widget.action) {
        BangumiIndexAction.create => ctx.tr('新建公开目录', 'New public index'),
        BangumiIndexAction.add => ctx.tr('添加条目', 'Add a title'),
        BangumiIndexAction.update => ctx.tr('编辑公开目录', 'Edit public index'),
        BangumiIndexAction.editItem => ctx.tr('编辑评语与排序', 'Edit note and order'),
        BangumiIndexAction.removeItem => ctx.tr('从目录移除', 'Remove from index'),
        BangumiIndexAction.save => ctx.tr('收藏目录', 'Save index'),
        BangumiIndexAction.remove => ctx.tr('取消收藏目录', 'Unsave index'),
      };
      final submit = checking
          ? ctx.tr('结束核对', 'Finish review')
          : picking
          ? ctx.tr('查看条目', 'Preview title')
          : _create
          ? ctx.tr('公开创建', 'Create publicly')
          : _add
          ? ctx.tr('确认添加', 'Confirm addition')
          : _update || _editItem
          ? _preview == null
                ? ctx.tr('预览修改', 'Preview changes')
                : ctx.tr('确认修改', 'Confirm changes')
          : _removeItem
          ? ctx.tr('确认移除条目', 'Remove title')
          : widget.action == BangumiIndexAction.save
          ? ctx.tr('确认收藏', 'Confirm save')
          : ctx.tr('确认取消收藏', 'Confirm removal');
      return PopScope(
        canPop: !_sending,
        child: NouveauGlassBottomSheet(
          title: title,
          titleIcon: Icons.collections_bookmark_outlined,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (index != null) Text(index.title, style: text.titleMedium),
              Text(
                index == null
                    ? '@${user.username}'
                    : '@${user.username} · #${index.id}',
                style: text.labelMedium?.copyWith(color: ctx.nouveau.accentInk),
              ),
              const SizedBox(height: 12),
              if (checking && subject != null)
                Text(
                  '${bgmTitle(widget.app, subject)} · #${subject.id}',
                  style: text.titleSmall,
                ),
              if (!checking)
                ExcludeFocus(
                  excluding: _busy,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (_create || picking || _update && !reviewing)
                        _field(
                          _title,
                          _create || _update
                              ? ctx.tr('目录名称', 'Index title')
                              : ctx.tr('条目 ID 或链接', 'Subject ID or URL'),
                          preserveLines: picking,
                        ),
                      if (subject != null) ...[
                        Row(
                          children: [
                            BgmFace(
                              url: subject.coverUrl,
                              poster: true,
                              size: 42,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                _add
                                    ? bgmTitle(widget.app, subject)
                                    : '${bgmTitle(widget.app, subject)} · #${subject.id}',
                                style: text.titleSmall,
                              ),
                            ),
                            if (_add && widget.subject == null)
                              NouveauIconButton(
                                tooltip: ctx.tr('更换条目', 'Change title'),
                                onPressed: _busy
                                    ? null
                                    : () => setState(() => _subject = null),
                                icon: const Icon(Icons.edit_outlined),
                              ),
                          ],
                        ),
                        const SizedBox(height: 14),
                        if (!reviewing)
                          _field(
                            _order,
                            ctx.tr('排序（较小的值靠前）', 'Order (lower first)'),
                            numeric: true,
                          ),
                      ],
                      if (!reviewing &&
                          (_create || _add && !picking || _update || _editItem))
                        _field(
                          _description,
                          _create || _update
                              ? ctx.tr('简介（选填）', 'Description (optional)')
                              : ctx.tr('评语（选填）', 'Note (optional)'),
                          lines: 5,
                        ),
                      if (_preview case final preview?)
                        ..._changes(ctx, preview),
                      if (_removeItem) ...[
                        _value(
                          ctx,
                          ctx.tr('当前排序', 'Current order'),
                          widget.row!.sort.toString(),
                        ),
                        _value(
                          ctx,
                          ctx.tr('当前评语', 'Current note'),
                          widget.row!.item.comment,
                        ),
                        if (widget.row!.award.isNotEmpty)
                          _value(
                            ctx,
                            ctx.tr('当前奖项', 'Current award'),
                            widget.row!.award,
                          ),
                      ],
                      if (!picking)
                        Text(switch (widget.action) {
                          BangumiIndexAction.create => ctx.tr(
                            '名称和简介将在 Bangumi 公开，需要 write:indices 权限。',
                            'The name and description will be public on Bangumi. Requires write:indices.',
                          ),
                          BangumiIndexAction.add => ctx.tr(
                            '条目和评语将在 Bangumi 公开。提交时请勿在其他设备同时修改此目录。需要 write:indices 权限。',
                            'The title and note will be public. Avoid editing this index elsewhere at the same time. Requires write:indices.',
                          ),
                          BangumiIndexAction.update ||
                          BangumiIndexAction.editItem => ctx.tr(
                            '修改将公开显示。请勿同时在其他设备编辑此目录。需要 write:indices 权限。',
                            'Changes will be public. Avoid editing this index elsewhere at the same time. Requires write:indices.',
                          ),
                          BangumiIndexAction.removeItem => ctx.tr(
                            '仅从此公开目录移除该条目及其评语，无法撤销。目录、个人收藏与观看记录都会保留。请勿同时在其他设备编辑。需要 write:indices 权限。',
                            'This permanently removes this title and its note from this public index. Your index, collection and watch history stay intact. Avoid simultaneous edits. Requires write:indices.',
                          ),
                          BangumiIndexAction.save => ctx.tr(
                            '将保存到你的 Bangumi 目录收藏，需要 write:collection 权限。',
                            'Save to your Bangumi indexes. Requires write:collection.',
                          ),
                          BangumiIndexAction.remove => ctx.tr(
                            '仅从你的目录收藏移除，原目录和条目不变。需要 write:collection 权限。',
                            'Remove from your saved indexes. The original index and titles stay intact. Requires write:collection.',
                          ),
                        }, style: text.bodySmall),
                    ],
                  ),
                ),
              if (_error case final error?)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: NouveauFormMessage.error(bgmError(ctx, error)),
                ),
              if (checking || _error != null && index != null && !picking)
                ExcludeFocus(
                  excluding: _busy,
                  child: NouveauButton(
                    variant: NouveauButtonVariant.text,
                    onPressed: _busy
                        ? null
                        : () => ShioriShare.openWithFeedback(
                            ctx,
                            index?.siteUrl ?? user.siteUrl,
                          ),
                    icon: const Icon(Icons.open_in_new_rounded),
                    label: Text(ctx.tr('在 Bangumi 核对', 'Check on Bangumi')),
                  ),
                ),
              if (checking)
                ExcludeFocus(
                  excluding: _busy,
                  child: NouveauCheckboxTile(
                    value: _reviewed,
                    onChanged: _busy
                        ? null
                        : (v) => setState(() => _reviewed = v == true),
                    contentPadding: EdgeInsets.zero,
                    leading: true,
                    title: Text(
                      ctx.tr(
                        '我已核对。仅解除防重保护，不重新提交。',
                        'I checked. Clear the safeguard without resubmitting.',
                      ),
                    ),
                  ),
                ),
              const SizedBox(height: 14),
              if (_busy) const NouveauProgressBar(),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  ExcludeFocus(
                    excluding: _busy,
                    child: NouveauVineButton(
                      key: const ValueKey('bangumi-index-submit'),
                      label: submit,
                      onPressed: _busy || checking && !_reviewed
                          ? null
                          : _submit,
                    ),
                  ),
                  if (_preview != null && !checking)
                    ExcludeFocus(
                      excluding: _busy,
                      child: NouveauVineButton(
                        label: ctx.tr('返回编辑', 'Back to edit'),
                        secondary: true,
                        onPressed: _busy
                            ? null
                            : () => setState(() {
                                _preview = null;
                                _error = null;
                              }),
                      ),
                    ),
                  ExcludeFocus(
                    excluding: _sending,
                    child: NouveauVineButton(
                      label: ctx.tr('取消', 'Cancel'),
                      secondary: true,
                      onPressed: _sending ? null : () => Navigator.pop(ctx),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    },
  );
}
