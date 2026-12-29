part of 'community.dart';

class AniListDiscussionScreen extends StatefulWidget {
  const AniListDiscussionScreen({
    super.key,
    required this.controller,
    required this.id,
    this.thread = false,
    this.commentId,
  });
  final AppController controller;
  final int id;
  final bool thread;
  final int? commentId;
  @override
  State<AniListDiscussionScreen> createState() =>
      _AniListDiscussionScreenState();
}

class _AniListDiscussionScreenState extends State<AniListDiscussionScreen> {
  bool _subscribing = false;
  bool? _subscribed;
  bool _newest = false;
  late int? _target = widget.commentId;
  final _focus = GlobalKey();
  final _collapsed = <int>{};
  final _limits = <int, int>{};
  final _posted = <int?, List<AniListActivityItem>>{};
  final _postedIds = <int>{};
  // A null body marks a confirmed deletion. Keep the tree and pagination
  // intact until the reader explicitly reloads the discussion.
  final _changes = <AniListLikeKey, String?>{};
  int _revision = 0;
  int? _refreshRepliesAt;
  (int?, int?, bool)? _messageAudience;
  late int _epoch = controller.aniListSession.epoch;
  AppController get controller => widget.controller;

  String? _edited(AniListActivityItem item) =>
      _changes[(item.likeType, item.id)];

  bool _deleted(AniListActivityItem item) =>
      _edited(item) == null && _changes.containsKey((item.likeType, item.id));

  void _changed(AniListActivityItem item, String? body) {
    if (!mounted || controller.aniListSession.epoch != _epoch) return;
    setState(() {
      _revision++;
      _changes[(item.likeType, item.id)] = body;
    });
    if ((item.kind == 'text' || item.kind == 'message') &&
        body == null &&
        ModalRoute.of(context)?.isCurrent == true &&
        Navigator.canPop(context)) {
      Navigator.pop(context);
    }
  }

  Iterable<AniListActivityItem> _children(AniListActivityItem item) sync* {
    yield* _posted[item.id] ?? const [];
    yield* item.children.where((child) => !_postedIds.contains(child.id));
  }

  bool _visible(AniListActivityItem item) =>
      !_deleted(item) || _target == item.id || _children(item).any(_visible);

  Future<void> _subscribe(bool current) async {
    final epoch = controller.aniListSession.epoch;
    if (_subscribing ||
        !await requireAniListAccount(context, controller) ||
        !mounted ||
        epoch != controller.aniListSession.epoch ||
        epoch != _epoch) {
      return;
    }
    setState(() => _subscribing = true);
    try {
      final result = await controller.anilist.subscribe(
        token: controller.anilistToken,
        id: widget.id,
        thread: widget.thread,
        subscribe: !current,
      );
      if (mounted && epoch == controller.aniListSession.epoch) {
        setState(() => _subscribed = result);
        if (widget.thread) controller.aniListSession.threadsChanged(epoch);
      }
    } catch (e) {
      if (mounted &&
          epoch == controller.aniListSession.epoch &&
          ModalRoute.of(context)?.isCurrent == true) {
        showErrorToast(context, aniListError(context, e));
      }
    } finally {
      if (mounted) setState(() => _subscribing = false);
    }
  }

  Future<void> _reply(
    AniListActivityItem post, {
    AniListActivityItem? parent,
    bool quote = false,
  }) async {
    final epoch = controller.aniListSession.epoch;
    if (!await requireAniListAccount(context, controller) ||
        !mounted ||
        epoch != controller.aniListSession.epoch ||
        epoch != _epoch ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    final viewer = controller.anilistUser?.id;
    if (viewer == null) return;
    final token = controller.anilistToken;
    final id = widget.id;
    final source = parent ?? post;
    final name = parent?.author?.name ?? '';
    final author = source.author?.name ?? '';
    final excerpt = quote
        ? aniListQuoteExcerpt(
            _edited(source) ?? source.summaryFor(chinese: context.isChinese),
          )
        : '';
    final mention = !widget.thread && name.isNotEmpty ? '@$name ' : '';
    final text = excerpt.isEmpty
        ? mention
        : '> ${author.isEmpty ? '' : '@$author · '}$excerpt\n\n';
    AniListActivityItem? saved;
    final sent = await showAniListPostActivitySheet(
      context,
      controller,
      defaultText: text,
      replyTo: name,
      privateMessage: post.isPrivate,
      send: (message) async {
        if (!mounted ||
            epoch != controller.aniListSession.epoch ||
            widget.id != id) {
          throw LocalizedStateError(
            '账号已变更，请重新打开',
            'Your account changed. Reopen this page.',
          );
        }
        if (post.kind == 'message') {
          // A message may have become public while the user was typing.
          // Never quote a private conversation into a changed audience.
          final latest = await controller.anilist.fetchActivity(
            id,
            token: token,
            fresh: true,
          );
          if (latest.kind != 'message' ||
              latest.isLocked ||
              latest.isPrivate != post.isPrivate ||
              latest.author?.id != post.author?.id ||
              latest.recipient?.id != post.recipient?.id) {
            throw LocalizedStateError(
              '留言或可见范围已变更，请重新打开',
              'The message or its visibility changed. Reopen it before replying.',
            );
          }
        }
        if (!mounted ||
            epoch != controller.aniListSession.epoch ||
            widget.id != id ||
            token != controller.anilistToken) {
          throw LocalizedStateError(
            '账号已变更，请重新打开',
            'Your account changed. Reopen this page.',
          );
        }
        saved = await controller.anilist.postReply(
          token: token,
          viewerId: viewer,
          isPrivate: post.isPrivate,
          id: id,
          text: message,
          thread: widget.thread,
          parentId: widget.thread ? parent?.id : null,
        );
      },
    );
    if (!mounted) return;
    final reply = saved;
    if (sent != true ||
        reply == null ||
        epoch != controller.aniListSession.epoch) {
      return;
    }
    controller.aniListSession.recordReply(post, epoch);
    if (!mounted) return;
    // Keep the reader's pages and scroll position. Show the server-rendered
    // reply immediately, even when its normal place is on a much later page.
    setState(() {
      _revision++;
      final parentId = parent?.id;
      _postedIds.add(reply.id);
      (_posted[parentId] ??= []).insert(0, reply);
      if (parentId != null) _collapsed.remove(parentId);
    });
    if (ModalRoute.of(context)?.isCurrent == true) {
      showSuccessToast(context, context.tr('已发送回复', 'Reply sent'));
    }
  }

  void _clearPosted() {
    _posted.clear();
    _postedIds.clear();
    _changes.clear();
  }

  Future<AniListActivityItem> _loadPost() async {
    final epoch = controller.aniListSession.epoch;
    final viewer = controller.isAniListAuthenticated
        ? controller.anilistUser?.id
        : null;
    final revision = _revision;
    if (epoch != _epoch) {
      _epoch = epoch;
      _clearPosted();
      _messageAudience = null;
      _refreshRepliesAt = null;
      _limits.clear();
      _collapsed.clear();
      _subscribed = null;
    }
    final post = await controller.anilist.fetchActivity(
      widget.id,
      thread: widget.thread,
      token: controller.anilistToken,
    );
    if (post.isPrivate &&
        (viewer == null ||
            post.author == null ||
            post.recipient == null ||
            (viewer != post.author?.id && viewer != post.recipient!.id))) {
      throw LocalizedStateError(
        '这条留言仅收发双方可见',
        'This message is only available to the sender and recipient.',
      );
    }
    if (mounted && epoch == controller.aniListSession.epoch) {
      // Never place locally saved private replies under a newly public
      // message, even if reloading the replies fails.
      final audience = post.kind == 'message'
          ? (post.author?.id, post.recipient?.id, post.isPrivate)
          : null;
      if (_messageAudience != audience) {
        _messageAudience = audience;
        _clearPosted();
      }
      _subscribed = null;
      if (revision == _revision) {
        _changes.remove((post.likeType, post.id));
        _refreshRepliesAt = revision;
      }
    }
    return post;
  }

  Future<AniListPage<AniListActivityItem>> _loadComments(int page) async {
    final target = _target;
    final epoch = controller.aniListSession.epoch;
    final refresh = _refreshRepliesAt;
    _refreshRepliesAt = null;
    final result = await controller.aniListSession.refreshFrom(
      controller.anilist.fetchReplies(
        widget.id,
        thread: widget.thread,
        commentId: target,
        newest: _newest,
        page: page,
        token: controller.anilistToken,
      ),
    );
    // Retain confirmed changes on a failed refresh or if the read started
    // before a more recent write. Sorting alone keeps locally posted replies.
    if (mounted &&
        epoch == _epoch &&
        page == 1 &&
        refresh == _revision &&
        (_changes.isNotEmpty || _postedIds.isNotEmpty)) {
      setState(_clearPosted);
    }
    if (target != null &&
        result.items.isNotEmpty &&
        mounted &&
        epoch == _epoch &&
        target == _target) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _target != target || _epoch != epoch) return;
        final anchor = _focus.currentContext;
        if (anchor != null) {
          Scrollable.ensureVisible(anchor, alignment: .14);
        }
      });
    }
    return result;
  }

  Widget _comment(
    AniListActivityItem root,
    AniListActivityItem item, {
    int depth = 0,
    AniListRef? parent,
    bool parentLocked = false,
  }) {
    final highlighted = _target == item.id;
    final canReply = !parentLocked && !root.isLocked && !item.isLocked;
    final deleted = _deleted(item);
    final nested = _children(item).where(_visible).toList();
    final collapsed = _collapsed.contains(item.id);
    // Limit initial layout cost on long chains. A permalink always expands its
    // branch so the highlighted reply is reachable on the first frame.
    final limit = _target == null
        ? (_limits[item.id] ?? (depth < 2 ? 4 : 2))
        : nested.length;
    final remaining = nested.length - limit;
    final palette = context.nouveau;
    return Column(
      key: highlighted ? _focus : ValueKey(item.id),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (deleted)
          AniListPanel(
            highlighted: highlighted,
            child: Text(
              widget.thread
                  ? context.tr('这条评论已删除', 'Comment deleted')
                  : context.tr('这条回复已删除', 'Reply deleted'),
            ),
          )
        else
          _PostCard(
            controller: controller,
            post: item,
            discussion: root,
            editedBody: _edited(item),
            onContentChanged: (body) => _changed(item, body),
            expanded: true,
            highlighted: highlighted,
            parent: parent,
            reply: canReply ? () => _reply(root, parent: item) : null,
            quote: canReply
                ? () => _reply(root, parent: item, quote: true)
                : null,
          ),
        if (nested.isNotEmpty)
          Container(
            margin: EdgeInsets.only(left: depth < 3 ? 7 : 0, top: 4),
            padding: EdgeInsets.only(left: depth < 3 ? 9 : 0),
            decoration: depth >= 3
                ? null
                : BoxDecoration(
                    border: Border(
                      left: BorderSide(
                        color: palette.scheme.primary.withValues(alpha: .22),
                        width: 1.5,
                      ),
                    ),
                  ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: () => setState(() {
                      if (collapsed) {
                        _collapsed.remove(item.id);
                      } else {
                        _collapsed.add(item.id);
                      }
                    }),
                    icon: Icon(
                      collapsed
                          ? Icons.expand_more_rounded
                          : Icons.expand_less_rounded,
                      size: 18,
                    ),
                    label: Text(
                      (context.isChinese
                          ? '${collapsed ? '展开' : '收起'} ${nested.length} 条回复'
                          : '${collapsed ? 'Show' : 'Hide'} ${nested.length} ${nested.length == 1 ? 'reply' : 'replies'}'),
                    ),
                  ),
                ),
                if (!collapsed) ...[
                  for (final child in nested.take(limit))
                    Padding(
                      key: ValueKey(child.id),
                      padding: const EdgeInsets.only(bottom: 8),
                      child: _comment(
                        root,
                        child,
                        depth: depth + 1,
                        parent: deleted ? null : item.author,
                        parentLocked: !canReply,
                      ),
                    ),
                  if (remaining > 0)
                    TextButton(
                      onPressed: () =>
                          setState(() => _limits[item.id] = limit + 10),
                      child: Text(
                        (context.isChinese
                            ? '还有 $remaining 条回复'
                            : '$remaining more ${remaining == 1 ? 'reply' : 'replies'}'),
                      ),
                    ),
                ],
              ],
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => AniListPageScaffold(
    title: widget.thread
        ? context.tr('讨论串', 'Thread')
        : context.tr('动态详情', 'Activity'),
    child: AniListResource<AniListActivityItem>(
      controller: controller,
      load: _loadPost,
      builder: (context, post, refresh) => LayoutBuilder(
        builder: (context, box) {
          if (_deleted(post)) {
            return NouveauCrestEmptyState(
              title: context.tr('这条动态已删除', 'Activity deleted'),
            );
          }
          final inset = aniListInset(box.maxWidth);
          final subscribed = _subscribed ?? post.isSubscribed;
          return AniListPagedView<AniListActivityItem>(
            skeleton: const AniListSkeleton.post(),
            requestKey: (
              widget.id,
              _target,
              _newest,
              controller.aniListSession.epoch,
              _messageAudience,
            ),
            onRefresh: refresh,
            keepHeaderPosition: true,
            emptyLabel: _posted[null]?.any(_visible) == true
                ? ''
                : _target == null
                ? context.tr('暂无回复', 'No replies yet')
                : context.tr(
                    '未找到这条评论，可能已被删除',
                    'Comment not found. It may have been deleted.',
                  ),
            header: Padding(
              padding: EdgeInsets.fromLTRB(inset, 6, inset, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _PostCard(
                    controller: controller,
                    post: post,
                    editedBody: _edited(post),
                    onContentChanged: (body) => _changed(post, body),
                    expanded: true,
                    reply: post.isLocked ? null : () => _reply(post),
                    quote: post.isLocked
                        ? null
                        : () => _reply(post, quote: true),
                    subscription: NouveauTheaterRoutePill(
                      icon: subscribed
                          ? Icons.notifications_active_outlined
                          : Icons.notifications_none_rounded,
                      label: subscribed
                          ? context.tr('已订阅', 'Subscribed')
                          : context.tr('订阅', 'Subscribe'),
                      highlighted: subscribed,
                      onTap: _subscribing ? null : () => _subscribe(subscribed),
                    ),
                  ),
                  const SizedBox(height: 22),
                  PrismSectionHeader(
                    title: _target == null
                        ? context.tr('回复', 'Replies')
                        : context.tr('所在楼层', 'In this thread'),
                    badge: _target == null
                        ? '${controller.aniListSession.replyCount(post)}'
                        : null,
                    icon: Icons.chat_bubble_outline_rounded,
                    trailing: _target != null
                        ? NouveauSectionLinkPill(
                            label: context.tr('查看全部回复', 'View all replies'),
                            onTap: () => setState(() => _target = null),
                          )
                        : widget.thread
                        ? NouveauTheaterRoutePill(
                            icon: _newest
                                ? Icons.arrow_downward_rounded
                                : Icons.arrow_upward_rounded,
                            label: _newest
                                ? context.tr('最新在前', 'Newest first')
                                : context.tr('最早在前', 'Oldest first'),
                            onTap: () => setState(() => _newest = !_newest),
                          )
                        : null,
                  ),
                  for (final saved
                      in _posted[null] ?? const <AniListActivityItem>[])
                    if (_visible(saved))
                      Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: _comment(post, saved),
                      ),
                ],
              ),
            ),
            load: _loadComments,
            itemBuilder: (context, reply) =>
                _postedIds.contains(reply.id) || !_visible(reply)
                ? const SizedBox.shrink()
                : _comment(post, reply),
          );
        },
      ),
    ),
  );
}
