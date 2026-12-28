part of 'community.dart';

/// Matches an AniList discussion thread title against a specific episode number
/// (e.g. "Episode 5 Discussion", "Ep. 05", "EP5", "#5", "第 5 话", "第5集"),
/// avoiding false positives such as "Episode 15" or "Season 5".
bool aniListThreadMatchesEpisode(String title, int episode) {
  if (episode <= 0 || title.trim().isEmpty) return false;
  final pattern = RegExp(
    '(?:\\b(?:episode|ep\\.?|e)\\s*0*$episode\\b|'
    '(?:^|[\\s(\\[\\-–—·•])#0*$episode\\b|'
    '第\\s*0*$episode\\s*[话話集回])',
    caseSensitive: false,
  );
  return pattern.hasMatch(title);
}

/// Kazumi-style inline episode comments panel backed by AniList Release
/// Discussions (category 5) and general media discussion threads.
class AniListInlineEpisodeComments extends StatefulWidget {
  const AniListInlineEpisodeComments({
    super.key,
    required this.controller,
    required this.media,
    required this.currentEpisode,
    this.resolving = false,
    this.onRetry,
    this.beforeOpen,
    this.header,
    this.padding,
    this.scrollable = false,
  });

  final AppController controller;
  final AniListMediaInfo? media;
  final int currentEpisode;
  final bool resolving;
  final VoidCallback? onRetry;
  final Future<void> Function()? beforeOpen;
  final Widget? header;
  final EdgeInsets? padding;
  final bool scrollable;

  @override
  State<AniListInlineEpisodeComments> createState() =>
      _AniListInlineEpisodeCommentsState();
}

typedef _AniListEpisodeBundle = ({
  List<AniListActivityItem> threads,
  AniListActivityItem? matchedThread,
  List<AniListActivityItem> comments,
  bool hasMoreComments,
});

typedef _AniListCachedBundle = ({
  _AniListEpisodeBundle bundle,
  DateTime fetchedAt,
});

final _aniListCommentCaches = Expando<Map<Object, _AniListCachedBundle>>();

class _AniListInlineEpisodeCommentsState
    extends State<AniListInlineEpisodeComments> {
  static const _maxCacheEntries = 16;
  static const _cacheTtl = Duration(minutes: 5);

  _AniListEpisodeBundle? _bundle;
  Object? _error;
  bool _loading = false;
  bool _newest = false;
  int _generation = 0;
  Object? _lastKey;
  final _posted = <AniListActivityItem>[];
  final _postedIds = <int>{};
  final _changes = <AniListLikeKey, String?>{};

  AppController get controller => widget.controller;

  Map<Object, _AniListCachedBundle> get _cache =>
      _aniListCommentCaches[controller] ??= <Object, _AniListCachedBundle>{};

  _AniListEpisodeBundle? _readCache(Object key) {
    final map = _cache;
    final hit = map.remove(key);
    if (hit == null) return null;
    if (DateTime.now().difference(hit.fetchedAt) > _cacheTtl) return null;
    map[key] = hit;
    return hit.bundle;
  }

  void _writeCache(Object key, _AniListEpisodeBundle bundle) {
    final map = _cache;
    map.remove(key);
    map[key] = (bundle: bundle, fetchedAt: DateTime.now());
    while (map.length > _maxCacheEntries) {
      map.remove(map.keys.first);
    }
  }

  Object _requestKey() => (
    controller.aniListSession.epoch,
    controller.aniListSession.threadRevision,
    widget.media?.id,
    widget.currentEpisode,
    _newest,
  );

  @override
  void initState() {
    super.initState();
    controller.aniListSession.addListener(_onSessionChanged);
    _scheduleLoadIfNeeded();
  }

  @override
  void didUpdateWidget(AniListInlineEpisodeComments oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.aniListSession.removeListener(_onSessionChanged);
      widget.controller.aniListSession.addListener(_onSessionChanged);
    }
    _scheduleLoadIfNeeded();
  }

  @override
  void dispose() {
    controller.aniListSession.removeListener(_onSessionChanged);
    super.dispose();
  }

  void _onSessionChanged() {
    if (!mounted) return;
    _scheduleLoadIfNeeded();
  }

  void _scheduleLoadIfNeeded() {
    final next = _requestKey();
    if (next == _lastKey) return;
    _lastKey = next;
    _posted.clear();
    _postedIds.clear();
    _changes.clear();
    if (widget.media == null) {
      _generation++;
      setState(() {
        _bundle = null;
        _error = null;
        _loading = false;
      });
      return;
    }
    final cached = _readCache(next);
    if (cached != null) {
      _generation++;
      setState(() {
        _bundle = cached;
        _error = null;
        _loading = false;
      });
      return;
    }
    unawaited(_load());
  }

  Future<void> _load({bool force = false}) async {
    final media = widget.media;
    if (media == null) return;
    final key = _requestKey();
    if (!force) {
      final cached = _readCache(key);
      if (cached != null) {
        if (mounted) {
          setState(() {
            _bundle = cached;
            _error = null;
            _loading = false;
          });
        }
        return;
      }
    }
    final gen = ++_generation;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final token = controller.anilistToken;
      // Category 5 is AniList's "Release Discussion" (per-episode threads).
      var page = await controller.aniListSession.refreshFrom(
        controller.anilist.fetchThreads(
          mediaId: media.id,
          categoryId: 5,
          sort: 'ID_DESC',
          token: token,
        ),
      );
      var threads = page.items;
      if (threads.isEmpty) {
        page = await controller.aniListSession.refreshFrom(
          controller.anilist.fetchThreads(
            mediaId: media.id,
            sort: 'REPLIED_AT_DESC',
            token: token,
          ),
        );
        threads = page.items;
      }

      AniListActivityItem? matched;
      if (widget.currentEpisode > 0) {
        final candidates = threads
            .where(
              (t) =>
                  aniListThreadMatchesEpisode(t.subject, widget.currentEpisode),
            )
            .toList();
        if (candidates.isNotEmpty) {
          candidates.sort((a, b) => b.replyCount.compareTo(a.replyCount));
          matched = candidates.first;
        }
      }

      var comments = const <AniListActivityItem>[];
      var hasMore = false;
      if (matched != null) {
        final replyPage = await controller.aniListSession.refreshFrom(
          controller.anilist.fetchReplies(
            matched.id,
            thread: true,
            newest: _newest,
            page: 1,
            token: token,
          ),
        );
        comments = replyPage.items;
        hasMore = replyPage.hasNext;
      }

      if (!mounted || gen != _generation) return;
      final bundle = (
        threads: threads,
        matchedThread: matched,
        comments: comments,
        hasMoreComments: hasMore,
      );
      _writeCache(key, bundle);
      setState(() {
        _bundle = bundle;
        _loading = false;
      });
    } catch (e) {
      if (!mounted || gen != _generation) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  Future<void> _openThread(int threadId) async {
    await widget.beforeOpen?.call();
    if (!mounted || ModalRoute.of(context)?.isCurrent == false) return;
    await pushAniListPage(
      context,
      AniListDiscussionScreen(
        controller: controller,
        id: threadId,
        thread: true,
      ),
    );
  }

  Future<void> _openAllThreads(AniListMediaInfo media) async {
    await widget.beforeOpen?.call();
    if (!mounted || ModalRoute.of(context)?.isCurrent == false) return;
    await pushAniListPage(
      context,
      AniListPageScaffold(
        title: context.tr('番剧讨论', 'Discussions'),
        child: AniListThreads(
          controller: controller,
          mediaId: media.id,
          initialCategory: '5',
        ),
      ),
    );
  }

  Future<void> _newThread(AniListMediaInfo media) async {
    final epoch = controller.aniListSession.epoch;
    if (!await requireAniListAccount(context, controller) ||
        !mounted ||
        epoch != controller.aniListSession.epoch ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    await widget.beforeOpen?.call();
    if (!mounted || epoch != controller.aniListSession.epoch) return;
    final id = await Navigator.of(context).push<int>(
      MaterialPageRoute(
        builder: (_) => _CommunityEditor(
          controller: controller,
          epoch: epoch,
          category: '5',
          threadMediaId: media.id,
        ),
      ),
    );
    if (id != null && mounted && epoch == controller.aniListSession.epoch) {
      await pushAniListPage(
        context,
        AniListDiscussionScreen(controller: controller, id: id, thread: true),
      );
    }
  }

  Future<void> _replyToThread(
    AniListActivityItem thread, {
    AniListActivityItem? parent,
  }) async {
    final epoch = controller.aniListSession.epoch;
    if (!await requireAniListAccount(context, controller) ||
        !mounted ||
        epoch != controller.aniListSession.epoch ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    final viewer = controller.anilistUser?.id;
    if (viewer == null) return;
    final token = controller.anilistToken;
    AniListActivityItem? saved;
    final sent = await showAniListPostActivitySheet(
      context,
      controller,
      defaultText: '',
      replyTo: parent?.author?.name ?? '',
      send: (message) async {
        if (!mounted ||
            epoch != controller.aniListSession.epoch ||
            token != controller.anilistToken) {
          throw LocalizedStateError(
            '账号已变更，请重新打开',
            'Your account changed. Reopen this page.',
          );
        }
        saved = await controller.anilist.postReply(
          token: token,
          viewerId: viewer,
          isPrivate: false,
          id: thread.id,
          text: message,
          thread: true,
          parentId: parent?.id,
        );
      },
    );
    final reply = saved;
    if (!mounted ||
        sent != true ||
        reply == null ||
        epoch != controller.aniListSession.epoch) {
      return;
    }
    controller.aniListSession.recordReply(thread, epoch);
    if (!mounted) return;
    setState(() {
      if (_postedIds.add(reply.id)) {
        _posted.insert(0, reply);
      }
    });
  }

  Widget _buildCommentTree(
    AniListActivityItem root,
    AniListActivityItem comment, {
    int depth = 0,
    AniListRef? parent,
  }) {
    final key = (comment.likeType, comment.id);
    final edited = _changes[key];
    final deleted = edited == null && _changes.containsKey(key);
    final palette = context.nouveau;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (deleted)
          AniListPanel(child: Text(context.tr('这条评论已删除', 'Comment deleted')))
        else
          _PostCard(
            controller: controller,
            post: comment,
            discussion: root,
            editedBody: edited,
            onContentChanged: (body) {
              if (mounted) setState(() => _changes[key] = body);
            },
            expanded: true,
            parent: parent,
            reply: root.isLocked || comment.isLocked
                ? null
                : () => _replyToThread(root, parent: comment),
          ),
        if (comment.children.isNotEmpty)
          Container(
            margin: EdgeInsets.only(left: depth < 2 ? 8 : 0, top: 6),
            padding: EdgeInsets.only(left: depth < 2 ? 10 : 0),
            decoration: depth >= 2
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
                for (final child in comment.children.take(4))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: _buildCommentTree(
                      root,
                      child,
                      depth: depth + 1,
                      parent: comment.author,
                    ),
                  ),
                if (comment.children.length > 4)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton(
                      onPressed: () => _openThread(root.id),
                      child: Text(
                        context.tr(
                          '在完整讨论串查看其余 ${comment.children.length - 4} 条回复',
                          'View ${comment.children.length - 4} more replies in thread',
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _wrapScrollable(BuildContext context, List<Widget> slivers) {
    final pad = widget.padding ?? EdgeInsets.zero;
    return CustomScrollView(
      cacheExtent: 560,
      physics: const BouncingScrollPhysics(
        parent: AlwaysScrollableScrollPhysics(),
      ),
      slivers: [
        if (pad.top > 0) SliverToBoxAdapter(child: SizedBox(height: pad.top)),
        if (widget.header != null)
          SliverPadding(
            padding: EdgeInsets.only(left: pad.left, right: pad.right),
            sliver: SliverToBoxAdapter(child: widget.header),
          ),
        ...slivers,
        if (pad.bottom > 0)
          SliverToBoxAdapter(child: SizedBox(height: pad.bottom)),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final media = widget.media;
    final ep = widget.currentEpisode;
    final theme = Theme.of(context);
    final scheme = context.nouveau.scheme;
    final pad = widget.padding ?? EdgeInsets.zero;
    final hPad = EdgeInsets.only(left: pad.left, right: pad.right);

    if (media == null) {
      final unlinked = widget.resolving
          ? const Padding(
              padding: EdgeInsets.only(top: 12),
              child: AniListSkeleton.post(),
            )
          : Padding(
              padding: const EdgeInsets.only(top: 12),
              child: AniListPanel(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      context.tr(
                        '暂未匹配到 AniList 条目',
                        'No matching AniList entry yet',
                      ),
                      style: theme.textTheme.titleSmall,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      context.tr(
                        '匹配到对应作品后，这里会自动加载 AniList 本集讨论串与回复。',
                        'Once matched to AniList, episode discussion threads and replies will appear here.',
                      ),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    if (widget.onRetry != null) ...[
                      const SizedBox(height: 10),
                      OutlinedButton.icon(
                        onPressed: widget.onRetry,
                        icon: const Icon(Icons.refresh_rounded, size: 17),
                        label: Text(context.tr('重新匹配', 'Retry match')),
                      ),
                    ],
                  ],
                ),
              ),
            );
      if (!widget.scrollable) return unlinked;
      return _wrapScrollable(context, [
        SliverPadding(
          padding: hPad,
          sliver: SliverToBoxAdapter(child: unlinked),
        ),
      ]);
    }

    final bundle = _bundle;
    final matched = bundle?.matchedThread;
    final allComments = [
      ..._posted,
      if (bundle != null)
        ...bundle.comments.where((c) => !_postedIds.contains(c.id)),
    ];
    final otherThreads = bundle == null
        ? const <AniListActivityItem>[]
        : bundle.threads.where((t) => t.id != matched?.id).take(6).toList();

    final topControls = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                ep > 0
                    ? context.tr(
                        'AniList · 第 $ep 集讨论',
                        'AniList · Episode $ep discussion',
                      )
                    : context.tr('AniList 讨论', 'AniList discussions'),
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            if (matched != null)
              TextButton.icon(
                onPressed: () {
                  setState(() => _newest = !_newest);
                  _scheduleLoadIfNeeded();
                },
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                ),
                icon: const Icon(Icons.sort_rounded, size: 17),
                label: Text(
                  _newest
                      ? context.tr('最新优先', 'Newest')
                      : context.tr('最早优先', 'Oldest'),
                ),
              ),
            IconButton(
              tooltip: context.tr('刷新评论', 'Refresh comments'),
              visualDensity: VisualDensity.compact,
              onPressed: _loading ? null : () => _load(force: true),
              icon: const Icon(Icons.refresh_rounded, size: 19),
            ),
          ],
        ),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            if (matched != null && !matched.isLocked)
              NouveauTheaterRoutePill(
                icon: Icons.reply_rounded,
                highlighted: true,
                label: context.tr('回复本集', 'Reply'),
                onTap: () => _replyToThread(matched),
              ),
            if (matched != null)
              NouveauTheaterRoutePill(
                icon: Icons.open_in_full_rounded,
                label: context.tr('完整讨论串', 'Full thread'),
                onTap: () => _openThread(matched.id),
              ),
            NouveauTheaterRoutePill(
              icon: Icons.forum_outlined,
              label: context.tr('全部讨论', 'All threads'),
              onTap: () => _openAllThreads(media),
            ),
            NouveauTheaterRoutePill(
              icon: Icons.add_comment_outlined,
              label: context.tr('发起讨论', 'New thread'),
              onTap: () => _newThread(media),
            ),
          ],
        ),
        const SizedBox(height: 12),
      ],
    );

    if (widget.scrollable) {
      final slivers = <Widget>[
        SliverPadding(
          padding: hPad,
          sliver: SliverToBoxAdapter(child: topControls),
        ),
      ];
      if (_error != null) {
        slivers.add(
          SliverPadding(
            padding: hPad,
            sliver: SliverToBoxAdapter(
              child: AniListPanel(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(aniListError(context, _error!)),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      onPressed: _load,
                      icon: const Icon(Icons.refresh_rounded, size: 17),
                      label: Text(context.tr('重试', 'Retry')),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      } else if (_loading && bundle == null) {
        slivers.add(
          SliverPadding(
            padding: hPad,
            sliver: const SliverToBoxAdapter(child: AniListSkeleton.post()),
          ),
        );
      } else if (matched != null) {
        slivers.add(
          SliverPadding(
            padding: hPad,
            sliver: SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: AniListPanel(
                  highlighted: true,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(14),
                    onTap: () => _openThread(matched.id),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          matched.subject,
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          context.tr(
                            '${matched.replyCount} 条回复 · ${matched.viewCount} 次浏览 · 点击进入完整讨论串',
                            '${matched.replyCount} replies · ${matched.viewCount} views · Tap for full thread',
                          ),
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        if (allComments.isEmpty) {
          slivers.add(
            SliverPadding(
              padding: hPad,
              sliver: SliverToBoxAdapter(
                child: AniListPanel(
                  child: Text(
                    context.tr(
                      '本集讨论串还没有回复，来做第一个发言的人吧。',
                      'No replies on this episode thread yet.',
                    ),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
            ),
          );
        } else {
          slivers.add(
            SliverPadding(
              padding: hPad,
              sliver: SliverList.separated(
                itemCount: allComments.length,
                addAutomaticKeepAlives: false,
                addRepaintBoundaries: true,
                separatorBuilder: (_, _) => const SizedBox(height: 10),
                itemBuilder: (_, i) => _buildCommentTree(
                  matched,
                  allComments[i],
                ),
              ),
            ),
          );
          if (bundle!.hasMoreComments) {
            slivers.add(
              SliverPadding(
                padding: hPad.add(const EdgeInsets.only(top: 10)),
                sliver: SliverToBoxAdapter(
                  child: Center(
                    child: OutlinedButton.icon(
                      onPressed: () => _openThread(matched.id),
                      icon: const Icon(Icons.forum_outlined, size: 17),
                      label: Text(
                        context.tr(
                          '查看全部 ${matched.replyCount} 条回复',
                          'View all ${matched.replyCount} replies',
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
          }
        }
        if (otherThreads.isNotEmpty) {
          slivers.add(
            SliverPadding(
              padding: hPad.add(const EdgeInsets.only(top: 14, bottom: 8)),
              sliver: SliverToBoxAdapter(
                child: Text(
                  context.tr('其他分集与相关讨论', 'Other episode & anime threads'),
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
            ),
          );
          slivers.add(
            SliverPadding(
              padding: hPad,
              sliver: SliverList.separated(
                itemCount: otherThreads.length,
                addAutomaticKeepAlives: false,
                addRepaintBoundaries: true,
                separatorBuilder: (_, _) => const SizedBox(height: 10),
                itemBuilder: (_, i) => _PostCard(
                  controller: controller,
                  post: otherThreads[i],
                ),
              ),
            ),
          );
        }
      } else {
        slivers.add(
          SliverPadding(
            padding: hPad,
            sliver: SliverToBoxAdapter(
              child: AniListPanel(
                child: Text(
                  ep > 0
                      ? (otherThreads.isEmpty
                            ? context.tr(
                                'AniList 上还没有这部作品的讨论串，可以点击上方“发起讨论”。',
                                'No AniList discussion threads for this title yet. Tap New thread above to start one.',
                              )
                            : context.tr(
                                '未匹配到第 $ep 集专属讨论串，为你展示这部作品的 AniList 讨论：',
                                'No dedicated Episode $ep thread was found. Showing AniList discussions for this title:',
                              ))
                      : context.tr(
                          '正在展示这部作品的 AniList 讨论：',
                          'Showing AniList discussions for this title:',
                        ),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
            ),
          ),
        );
        if (otherThreads.isNotEmpty) {
          slivers.add(
            SliverPadding(
              padding: hPad.add(const EdgeInsets.only(top: 10)),
              sliver: SliverList.separated(
                itemCount: otherThreads.length,
                addAutomaticKeepAlives: false,
                addRepaintBoundaries: true,
                separatorBuilder: (_, _) => const SizedBox(height: 10),
                itemBuilder: (_, i) => _PostCard(
                  controller: controller,
                  post: otherThreads[i],
                ),
              ),
            ),
          );
        }
      }
      return _wrapScrollable(context, slivers);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        topControls,
        if (_error != null)
          AniListPanel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(aniListError(context, _error!)),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: _load,
                  icon: const Icon(Icons.refresh_rounded, size: 17),
                  label: Text(context.tr('重试', 'Retry')),
                ),
              ],
            ),
          )
        else if (_loading && bundle == null)
          const AniListSkeleton.post()
        else if (matched != null) ...[
          AniListPanel(
            highlighted: true,
            child: InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: () => _openThread(matched.id),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    matched.subject,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    context.tr(
                      '${matched.replyCount} 条回复 · ${matched.viewCount} 次浏览 · 点击进入完整讨论串',
                      '${matched.replyCount} replies · ${matched.viewCount} views · Tap for full thread',
                    ),
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),
          if (allComments.isEmpty)
            AniListPanel(
              child: Text(
                context.tr(
                  '本集讨论串还没有回复，来做第一个发言的人吧。',
                  'No replies on this episode thread yet.',
                ),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            )
          else ...[
            for (final comment in allComments)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: _buildCommentTree(matched, comment),
              ),
            if (bundle!.hasMoreComments)
              Align(
                alignment: Alignment.center,
                child: OutlinedButton.icon(
                  onPressed: () => _openThread(matched.id),
                  icon: const Icon(Icons.forum_outlined, size: 17),
                  label: Text(
                    context.tr(
                      '查看全部 ${matched.replyCount} 条回复',
                      'View all ${matched.replyCount} replies',
                    ),
                  ),
                ),
              ),
          ],
          if (otherThreads.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(
              context.tr('其他分集与相关讨论', 'Other episode & anime threads'),
              style: theme.textTheme.labelLarge?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 8),
            for (final thread in otherThreads)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: _PostCard(controller: controller, post: thread),
              ),
          ],
        ] else ...[
          AniListPanel(
            child: Text(
              ep > 0
                  ? (otherThreads.isEmpty
                        ? context.tr(
                            'AniList 上还没有这部作品的讨论串，可以点击上方“发起讨论”。',
                            'No AniList discussion threads for this title yet. Tap New thread above to start one.',
                          )
                        : context.tr(
                            '未匹配到第 $ep 集专属讨论串，为你展示这部作品的 AniList 讨论：',
                            'No dedicated Episode $ep thread was found. Showing AniList discussions for this title:',
                          ))
                  : context.tr(
                      '正在展示这部作品的 AniList 讨论：',
                      'Showing AniList discussions for this title:',
                    ),
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
          if (otherThreads.isNotEmpty) ...[
            const SizedBox(height: 10),
            for (final thread in otherThreads)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: _PostCard(controller: controller, post: thread),
              ),
          ],
        ],
      ],
    );
  }
}
