part of 'community.dart';

enum _ContentAction { edit, delete }

class _OwnContentButton extends StatefulWidget {
  const _OwnContentButton({
    required super.key,
    required this.controller,
    required this.post,
    required this.root,
    required this.onChanged,
  });

  final AppController controller;
  final AniListActivityItem post;
  final AniListActivityItem? root;
  final ValueChanged<String?>? onChanged;

  @override
  State<_OwnContentButton> createState() => _OwnContentButtonState();
}

class _OwnContentButtonState extends State<_OwnContentButton> {
  bool _busy = false;
  bool _loading = false;

  String get _label => switch (widget.post.kind) {
    'comment' => context.tr('论坛评论', 'forum comment'),
    'message' =>
      widget.post.isPrivate
          ? context.tr('私密留言', 'private message')
          : context.tr('公开留言', 'public message'),
    'reply' =>
      widget.root?.isPrivate == true
          ? context.tr('私密回复', 'private reply')
          : context.tr('动态回复', 'reply'),
    _ => context.tr('文字动态', 'post'),
  };

  Future<_ContentAction?> _choose(int epoch, {bool confirm = false}) {
    final session = widget.controller.aniListSession;
    final label = _label;
    bool closed = false;
    return showNouveauGlassBottomSheet<_ContentAction>(
      context: context,
      title: confirm
          ? (context.isChinese ? '删除$label？' : 'Delete $label?')
          : (context.isChinese ? '管理$label' : 'Manage $label'),
      titleIcon: confirm
          ? Icons.delete_outline_rounded
          : Icons.more_horiz_rounded,
      titleIconColor: confirm ? context.nouveau.scheme.error : null,
      child: ListenableBuilder(
        listenable: session,
        builder: (sheet, _) {
          void close([_ContentAction? action]) {
            if (!closed && ModalRoute.of(sheet)?.isCurrent == true) {
              closed = true;
              Navigator.of(sheet).pop(action);
            }
          }

          final current = session.epoch == epoch;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!current)
                Text(
                  context.tr(
                    '账号已变更，请重新打开',
                    'Your account changed. Reopen this page.',
                  ),
                )
              else if (confirm) ...[
                Text(
                  (context.isChinese
                      ? '这条$label将从 AniList 删除。删除后无法恢复。'
                      : 'This will permanently delete your $label from AniList.'),
                ),
                const SizedBox(height: 16),
                NouveauVineButton(
                  label: context.tr('确认删除', 'Delete'),
                  icon: Icons.delete_outline_rounded,
                  onPressed: () => close(_ContentAction.delete),
                ),
              ] else ...[
                NouveauVineButton(
                  label: (context.isChinese ? '编辑$label' : 'Edit $label'),
                  icon: Icons.edit_outlined,
                  onPressed: () => close(_ContentAction.edit),
                ),
                const SizedBox(height: 10),
                NouveauVineButton(
                  label: (context.isChinese ? '删除$label' : 'Delete $label'),
                  secondary: true,
                  icon: Icons.delete_outline_rounded,
                  onPressed: () => close(_ContentAction.delete),
                ),
              ],
              const SizedBox(height: 6),
              TextButton(
                onPressed: close,
                child: Text(
                  current
                      ? context.tr('取消', 'Cancel')
                      : context.tr('关闭', 'Close'),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _manage() async {
    if (_busy) return;
    final controller = widget.controller;
    final session = controller.aniListSession;
    final epoch = session.epoch;
    final user = controller.anilistUser?.id;
    final token = controller.anilistToken;
    final post = widget.post;
    final root = widget.root;
    final onChanged = widget.onChanged;
    final label = _label;
    if (user == null || token.isEmpty) return;
    bool current() =>
        epoch == session.epoch &&
        controller.anilistUser?.id == user &&
        controller.anilistToken == token;
    bool active() =>
        mounted && current() && ModalRoute.of(context)?.isCurrent == true;
    Future<String> source() => controller.anilist.fetchOwnContent(
      token: token,
      userId: user,
      post: post,
      root: root,
    );

    setState(() => _busy = true);
    try {
      final action = await _choose(epoch);
      if (!active() || action == null) return;
      final delete = action == _ContentAction.delete;
      if (delete) {
        final decision = await _choose(epoch, confirm: true);
        if (!active() || decision != _ContentAction.delete) return;
      }
      setState(() => _loading = true);
      final markdown = await source();
      if (!active()) return;
      String? rendered;
      if (delete) {
        await controller.anilist.deleteOwnContent(
          token: token,
          userId: user,
          post: post,
          root: root,
        );
      } else {
        setState(() => _loading = false);
        if (!mounted) return;
        final saved = await showAniListPostActivitySheet(
          context,
          controller,
          defaultText: markdown,
          editTitle: (context.isChinese ? '编辑$label' : 'Edit $label'),
          privateMessage: post.isPrivate || root?.isPrivate == true,
          send: (text) async {
            if (!mounted || !current()) {
              throw LocalizedStateError(
                '账号已变更，请重新打开',
                'Your account changed. Reopen this page.',
              );
            }
            // The parent could have changed visibility or been locked while
            // the editor was open. Do not overwrite a newer edit either.
            final latest = await source();
            if (!mounted || !current()) {
              throw LocalizedStateError(
                '账号已变更，请重新打开',
                'Your account changed. Reopen this page.',
              );
            }
            if (latest != markdown) {
              throw LocalizedStateError(
                '原文已更改，请重新打开编辑器',
                'The original has changed. Reopen the editor.',
              );
            }
            rendered = await controller.anilist.editOwnContent(
              token: token,
              userId: user,
              post: post,
              root: root,
              text: text,
            );
          },
        );
        if (saved != true || rendered == null) return;
      }
      if (!current()) return;
      if (root == null) {
        session.activitiesChanged(epoch);
      } else if (delete) {
        session.recordReply(root, epoch, delta: -1);
      }
      if (mounted && ModalRoute.of(context)?.isCurrent == true) {
        aniListToast(
          context,
          delete
              ? (context.isChinese ? '已删除$label' : 'Deleted $label')
              : context.tr('已保存修改', 'Changes saved'),
        );
      }
      onChanged?.call(rendered);
    } catch (e) {
      if (mounted && current()) aniListToast(context, aniListError(context, e));
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _loading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: (context.isChinese ? '管理$_label' : 'Manage $_label'),
    onPressed: _busy ? null : _manage,
    icon: _loading
        ? const SizedBox.square(
            dimension: 18,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        : const Icon(Icons.more_horiz_rounded, size: 20),
  );
}

class _PinActivityButton extends StatefulWidget {
  const _PinActivityButton({
    required super.key,
    required this.controller,
    required this.post,
  });

  final AppController controller;
  final AniListActivityItem post;
  @override
  State<_PinActivityButton> createState() => _PinActivityButtonState();
}

class _PinActivityButtonState extends State<_PinActivityButton> {
  bool _busy = false;
  bool _loading = false;
  bool? _confirmed;
  bool get pinned => _confirmed ?? widget.post.isPinned;

  @override
  void didUpdateWidget(covariant _PinActivityButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.post != widget.post) _confirmed = null;
  }

  Future<void> _change() async {
    final controller = widget.controller;
    final post = widget.post;
    final viewer = controller.anilistUser?.id;
    if (_busy || viewer == null || !post.canPin(viewer)) return;
    final epoch = controller.aniListSession.epoch;
    final desired = !pinned;
    bool current() =>
        mounted &&
        controller == widget.controller &&
        controller.aniListSession.epoch == epoch &&
        post.id == widget.post.id &&
        controller.anilistUser?.id == viewer &&
        ModalRoute.of(context)?.isCurrent == true;
    setState(() => _busy = true);
    try {
      final confirmed = await _confirmActivityChange(
        context: context,
        controller: controller,
        epoch: epoch,
        title: desired
            ? context.tr('置顶动态？', 'Pin this post?')
            : context.tr('取消置顶？', 'Unpin this post?'),
        prompt: desired
            ? context.tr(
                '这条动态会出现在你的主页动态顶部，并替换之前的置顶。',
                'This will replace the pinned post at the top of your profile activity.',
              )
            : context.tr(
                '这条动态会按原来的发布时间排列。',
                'This post will return to its original position by date.',
              ),
        action: desired
            ? context.tr('确认置顶', 'Pin')
            : context.tr('取消置顶', 'Unpin'),
        icon: Icons.push_pin_outlined,
      );
      if (!confirmed || !current()) return;
      setState(() => _loading = true);
      await controller.anilist.setActivityPinned(
        token: controller.anilistToken,
        viewerId: viewer,
        post: post,
        pinned: desired,
        isCurrent: current,
      );
      if (current()) setState(() => _confirmed = desired);
      controller.aniListSession.activitiesChanged(epoch);
    } catch (e) {
      if (current() && mounted) aniListToast(context, aniListError(context, e));
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _loading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: pinned
        ? context.tr('取消置顶', 'Unpin')
        : context.tr('置顶动态', 'Pin post'),
    onPressed: _busy ? null : _change,
    icon: _loading
        ? const SizedBox.square(
            dimension: 16,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        : Icon(
            pinned ? Icons.push_pin_rounded : Icons.push_pin_outlined,
            size: 18,
          ),
  );
}
