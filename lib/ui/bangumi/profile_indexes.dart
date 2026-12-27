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

class _IndexActions extends StatelessWidget {
  const _IndexActions({
    required this.app,
    required this.index,
    required this.savedBy,
    required this.onAdded,
  });
  final AppController app;
  final BangumiIndex index;
  final int? savedBy;
  final VoidCallback onAdded;

  @override
  Widget build(BuildContext context) {
    final session = app.bangumi;
    return ListenableBuilder(
      listenable: session,
      builder: (ctx, _) {
        if (!session.authenticated) {
          return Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              icon: const Icon(Icons.account_circle_outlined),
              label: Text(ctx.tr('连接 Bangumi', 'Connect Bangumi')),
              onPressed: () => showBangumiAccount(ctx, session),
            ),
          );
        }
        final owner = session.viewer!;
        // v0 has no "is collected" route for indexes. Only show Remove
        // after an explicit save or when opened from this user's saved list.
        final saved = session.indexSaved(index.id) ?? (owner.id == savedBy);
        final mine = index.creator.username == owner.username;
        return Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (mine)
                NouveauVineButton(
                  label: ctx.tr('添加条目', 'Add a title'),
                  icon: Icons.add_rounded,
                  onPressed: () async {
                    final epoch = session.epoch;
                    final result = await _editIndex(
                      ctx,
                      app,
                      BangumiIndexAction.add,
                      index: index,
                    );
                    if (!ctx.mounted ||
                        result == null ||
                        epoch != session.epoch) {
                      return;
                    }
                    onAdded();
                  },
                ),
              if (!mine || saved)
                NouveauVineButton(
                  label: saved
                      ? ctx.tr('取消收藏目录', 'Unsave index')
                      : ctx.tr('收藏目录', 'Save index'),
                  icon: saved
                      ? Icons.bookmark_remove_outlined
                      : Icons.bookmark_add_outlined,
                  secondary: saved,
                  onPressed: () => _editIndex(
                    ctx,
                    app,
                    saved ? BangumiIndexAction.remove : BangumiIndexAction.save,
                    index: index,
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

Future<BangumiIndex?> _editIndex(
  BuildContext context,
  AppController app,
  BangumiIndexAction action, {
  BangumiIndex? index,
  BangumiSubject? subject,
}) {
  final epoch = app.bangumi.epoch;
  return showModalBottomSheet<BangumiIndex>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    enableDrag: false,
    builder: (_) => _IndexEditor(
      app: app,
      epoch: epoch,
      action: action,
      index: index,
      subject: subject,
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
  });
  final AppController app;
  final int epoch;
  final BangumiIndexAction action;
  final BangumiIndex? index;
  final BangumiSubject? subject;
  @override
  State<_IndexEditor> createState() => _IndexEditorState();
}

class _IndexEditorState extends State<_IndexEditor> {
  final _title = TextEditingController();
  final _description = TextEditingController();
  final _order = TextEditingController();
  late BangumiSubject? _subject = widget.subject;
  BangumiIndexEdit? _uncertain;
  bool _busy = false, _reviewed = false;
  Object? _error;
  BangumiSession get _session => widget.app.bangumi;
  bool get _current => widget.epoch == _session.epoch && _session.authenticated;
  bool get _create => widget.action == BangumiIndexAction.create;
  bool get _add => widget.action == BangumiIndexAction.add;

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
        final id = link?.page == 'subject'
            ? link!.id
            : RegExp(r'^[1-9]\d{0,8}$').hasMatch(raw)
            ? int.parse(raw)
            : 0;
        if (id <= 0) {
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
      final edit = switch (widget.action) {
        BangumiIndexAction.create => BangumiIndexEdit.create(
          _title.text,
          _description.text,
        ),
        BangumiIndexAction.add => BangumiIndexEdit.add(
          widget.index!,
          _subject!,
          comment: _description.text,
          sort: order.isEmpty ? 0 : int.tryParse(order, radix: 10) ?? -1,
        ),
        BangumiIndexAction.save ||
        BangumiIndexAction.remove => BangumiIndexEdit.collect(
          widget.index!,
          save: widget.action == BangumiIndexAction.save,
        ),
      };
      try {
        final result = await _session.writeIndex(
          edit,
          expectedEpoch: widget.epoch,
          active: active,
        );
        if (mounted && active()) Navigator.pop(context, result);
      } on BangumiIndexUnconfirmed {
        _uncertain = edit;
        rethrow;
      }
    } catch (e) {
      if (active()) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _field(
    TextEditingController controller,
    String label, {
    int lines = 1,
    bool numeric = false,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: NouveauEditorSurface(
      height: null,
      child: TextField(
        controller: controller,
        enabled: !_busy,
        keyboardType: numeric
            ? TextInputType.number
            : lines > 1
            ? TextInputType.multiline
            : TextInputType.text,
        minLines: lines == 1 ? 1 : 2,
        maxLines: lines,
        decoration: InputDecoration(
          labelText: label,
          filled: false,
          isDense: true,
          contentPadding: EdgeInsets.zero,
          border: InputBorder.none,
          enabledBorder: InputBorder.none,
          focusedBorder: InputBorder.none,
        ),
      ),
    ),
  );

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
      final title = switch (widget.action) {
        BangumiIndexAction.create => ctx.tr('新建公开目录', 'New public index'),
        BangumiIndexAction.add => ctx.tr('添加条目', 'Add a title'),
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
          : widget.action == BangumiIndexAction.save
          ? ctx.tr('确认收藏', 'Confirm save')
          : ctx.tr('确认取消收藏', 'Confirm removal');
      return PopScope(
        canPop: !_busy,
        child: NouveauGlassBottomSheet(
          title: title,
          titleIcon: Icons.collections_bookmark_outlined,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (index != null) Text(index.title, style: text.titleMedium),
              Text(
                '@${user.username}',
                style: text.labelMedium?.copyWith(color: ctx.nouveau.accentInk),
              ),
              const SizedBox(height: 12),
              if (!checking) ...[
                if (_create || picking)
                  _field(
                    _title,
                    _create
                        ? ctx.tr('目录名称', 'Index title')
                        : ctx.tr('条目 ID 或链接', 'Subject ID or URL'),
                  ),
                if (_add && subject != null) ...[
                  Row(
                    children: [
                      BgmFace(url: subject.coverUrl, poster: true, size: 42),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          bgmTitle(widget.app, subject),
                          style: text.titleSmall,
                        ),
                      ),
                      if (widget.subject == null)
                        IconButton(
                          tooltip: ctx.tr('更换条目', 'Change title'),
                          onPressed: _busy
                              ? null
                              : () => setState(() => _subject = null),
                          icon: const Icon(Icons.edit_outlined),
                        ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  _field(
                    _order,
                    ctx.tr('排序（较小的值靠前）', 'Order (lower first)'),
                    numeric: true,
                  ),
                ],
                if (_create || _add && !picking)
                  _field(
                    _description,
                    _create
                        ? ctx.tr('简介（选填）', 'Description (optional)')
                        : ctx.tr('评语（选填）', 'Note (optional)'),
                    lines: 5,
                  ),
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
              if (_error case final error?)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      bgmError(ctx, error),
                      style: text.bodyMedium?.copyWith(
                        color: ctx.nouveau.scheme.error,
                      ),
                    ),
                  ),
                ),
              if (checking) ...[
                TextButton.icon(
                  onPressed: () => ShioriShare.openWithFeedback(
                    ctx,
                    index?.siteUrl ?? user.siteUrl,
                  ),
                  icon: const Icon(Icons.open_in_new_rounded),
                  label: Text(ctx.tr('在 Bangumi 核对', 'Check on Bangumi')),
                ),
                Material(
                  type: MaterialType.transparency,
                  child: CheckboxListTile(
                    value: _reviewed,
                    onChanged: _busy
                        ? null
                        : (v) => setState(() => _reviewed = v == true),
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    title: Text(
                      ctx.tr(
                        '我已核对。仅解除防重保护，不重新提交。',
                        'I checked. Clear the safeguard without resubmitting.',
                      ),
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 14),
              if (_busy) const LinearProgressIndicator(),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  NouveauVineButton(
                    key: const ValueKey('bangumi-index-submit'),
                    label: submit,
                    onPressed: _busy || checking && !_reviewed ? null : _submit,
                  ),
                  NouveauVineButton(
                    label: ctx.tr('取消', 'Cancel'),
                    secondary: true,
                    onPressed: _busy ? null : () => Navigator.pop(ctx),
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
