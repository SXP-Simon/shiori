part of 'community.dart';

bool _canReadReview(AppController controller, AniListReview review) =>
    !review.isPrivate ||
    (controller.isAniListAuthenticated &&
        controller.anilistUser != null &&
        controller.anilistUser?.id == review.author?.id);

class AniListReviews extends StatefulWidget {
  const AniListReviews({
    super.key,
    required this.controller,
    this.mediaId,
    this.writableMedia,
    this.userId,
    this.bottom = 32,
    this.refresh = 0,
  });
  final AppController controller;
  final int? mediaId;
  final AniListRef? writableMedia;
  final int? userId;
  final double bottom;
  final int refresh;

  @override
  State<AniListReviews> createState() => _AniListReviewsState();
}

class _AniListReviewsState extends State<AniListReviews> {
  bool _newest = false;
  bool _editing = false;
  Future<void> _write() async {
    if (_editing) return;
    final epoch = widget.controller.aniListSession.epoch;
    setState(() => _editing = true);
    final id = await _editReview(
      context,
      widget.controller,
      widget.writableMedia!,
    );
    if (!mounted) return;
    setState(() => _editing = false);
    if (id != null &&
        epoch == widget.controller.aniListSession.epoch &&
        ModalRoute.of(context)?.isCurrent == true) {
      await pushAniListPage(
        context,
        AniListReviewScreen(controller: widget.controller, id: id),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final style = Theme.of(context).textTheme;
    return ListenableBuilder(
      listenable: controller.aniListSession,
      builder: (context, _) => LayoutBuilder(
        builder: (context, box) {
          final inset = aniListInset(box.maxWidth);
          return AniListPagedView<AniListReview>(
            skeleton: const AniListSkeleton.review(),
            requestKey: (
              controller.aniListSession.epoch,
              controller.aniListSession.reviewRevision,
              _newest,
              widget.refresh,
              widget.userId,
              widget.mediaId,
            ),
            columns: true,
            emptyLabel: context.tr('暂无长评', 'No reviews yet'),
            bottom: widget.bottom,
            header: Padding(
              padding: EdgeInsets.fromLTRB(inset, 4, inset, 10),
              child: Row(
                children: [
                  Expanded(
                    child: NouveauTabs<bool>(
                      options: {
                        false: context.tr('最受好评', 'Most helpful'),
                        true: context.tr('最新发布', 'Newest'),
                      },
                      selected: _newest,
                      onSelect: (v) => setState(() => _newest = v),
                    ),
                  ),
                  if (widget.writableMedia != null)
                    NouveauIconButton(
                      tooltip: context.tr('写长评', 'Write a review'),
                      icon: const Icon(Icons.edit_note_rounded),
                      onPressed: _editing ? null : _write,
                    ),
                ],
              ),
            ),
            load: (page) async {
              final response = await controller.anilist.fetchReviews(
                mediaId: widget.mediaId,
                userId: widget.userId,
                newest: _newest,
                page: page,
                token: controller.anilistToken,
              );
              return AniListPage([
                for (final review in response.items)
                  if (!controller.aniListSession.isReviewDeleted(review.id) &&
                      _canReadReview(controller, review))
                    review,
              ], hasNext: response.hasNext);
            },
            itemBuilder: (context, review) => AniListPanel(
              onTap: () => pushAniListPage(
                context,
                AniListReviewScreen(controller: controller, id: review.id),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _Author(
                    controller: controller,
                    author: review.author,
                    createdAt: review.createdAt,
                  ),
                  if (widget.mediaId == null && review.media != null) ...[
                    const SizedBox(height: 12),
                    _MediaLink(controller: controller, media: review.media!),
                  ],
                  const SizedBox(height: 12),
                  Text(
                    review.summary,
                    style: style.titleSmall,
                    maxLines: 4,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 12,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      NouveauFactPill(label: '${review.score} / 100'),
                      if (review.isPrivate)
                        NouveauFactPill(
                          label: context.tr('私密长评', 'Private review'),
                        ),
                      ListenableBuilder(
                        listenable: controller.aniListSession,
                        builder: (context, _) => Text(
                          (context.isChinese
                              ? '${controller.aniListSession.review(review).rating} 人觉得有用'
                              : '${controller.aniListSession.review(review).rating} found this helpful'),
                          style: style.labelSmall?.copyWith(
                            color: context.nouveau.scheme.primary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class AniListReviewScreen extends StatefulWidget {
  const AniListReviewScreen({
    super.key,
    required this.controller,
    required this.id,
  });
  final AppController controller;
  final int id;
  @override
  State<AniListReviewScreen> createState() => _AniListReviewScreenState();
}

class _AniListReviewScreenState extends State<AniListReviewScreen> {
  AniListReview? _updated;
  bool _busy = false;
  AppController get controller => widget.controller;
  Future<void> _edit(AniListReview review) async {
    if (_busy || !review.visibilityKnown || review.media == null) return;
    final epoch = controller.aniListSession.epoch;
    setState(() => _busy = true);
    final id = await _editReview(
      context,
      controller,
      review.media!,
      reviewId: review.id,
    );
    if (!mounted) return;
    setState(() {
      // SaveReview already returned the rendered body and its visibility.
      // An immediate replica read could restore a stale public copy.
      if (id == widget.id && epoch == controller.aniListSession.epoch) {
        _updated = controller.aniListSession.review(review);
      }
      _busy = false;
    });
  }

  Future<void> _vote(
    AniListReview review,
    String vote, {
    required int epoch,
    required int? viewerId,
    required bool selected,
  }) async {
    final session = controller.aniListSession;
    // A prior vote or an account change can land before the next frame.
    bool current() {
      final latest = session.review(review);
      return mounted &&
          !_busy &&
          review.isPublic &&
          epoch == session.epoch &&
          controller.anilistUser?.id == viewerId &&
          widget.id == review.id &&
          latest.id == review.id &&
          (latest.userRating == vote) == selected;
    }

    if (!current() ||
        !await requireAniListAccount(context, controller) ||
        !mounted ||
        !current() ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    setState(() => _busy = true);
    try {
      final updated = await controller.anilist.rateReview(
        token: controller.anilistToken,
        id: widget.id,
        rating: selected ? 'NO_VOTE' : vote,
      );
      if (updated.author?.id != review.author?.id ||
          updated.media?.id != review.media?.id) {
        throw LocalizedStateError(
          '长评已变更，请刷新',
          'Review changed. Refresh to check.',
        );
      }
      session.recordReview(updated, epoch);
      if (mounted && session.epoch == epoch && widget.id == updated.id) {
        setState(() => _updated = updated);
      }
    } catch (e) {
      if (mounted &&
          session.epoch == epoch &&
          ModalRoute.of(context)?.isCurrent == true) {
        showErrorToast(context, aniListError(context, e));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _share(AniListReview review) async {
    if (_busy || !review.isPublic) return;
    final app = controller;
    final session = app.aniListSession;
    final epoch = session.epoch;
    bool active() =>
        mounted &&
        widget.id == review.id &&
        session.epoch == epoch &&
        !session.isReviewDeleted(review.id) &&
        !session.isDeletingReview(review.id) &&
        ModalRoute.of(context)?.isCurrent == true;
    setState(() => _busy = true);
    try {
      // Never hand a stale title to a system share sheet if the author has
      // since made the review private or changed the text.
      final latest = await app.anilist.fetchReview(
        review.id,
        token: app.anilistToken,
        fresh: true,
      );
      if (!mounted || !active()) return;
      if (!latest.isPublic ||
          latest.author?.id != review.author?.id ||
          latest.media?.id != review.media?.id ||
          latest.summary != review.summary ||
          latest.updatedAt != review.updatedAt) {
        if (_canReadReview(app, latest)) setState(() => _updated = latest);
        throw LocalizedStateError(
          '长评或可见范围已变更，请重新确认',
          'The review or its visibility changed. Check it before sharing.',
        );
      }
      await shareAniList(
        context,
        app,
        title: latest.summary,
        url: 'https://anilist.co/review/${latest.id}',
        subject: context.tr('长评', 'Reviews'),
      );
    } catch (e) {
      if (mounted && active()) {
        showErrorToast(context, aniListError(context, e));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delete(AniListReview review) async {
    final app = controller;
    final session = app.aniListSession;
    final epoch = session.epoch;
    final token = app.anilistToken;
    final viewer = app.anilistUser?.id;
    if (_busy ||
        viewer == null ||
        !app.isAniListAuthenticated ||
        !review.canDelete(viewer) ||
        session.isDeletingReview(review.id) ||
        session.isReviewDeleted(review.id)) {
      return;
    }
    bool current() =>
        mounted &&
        widget.id == review.id &&
        controller == app &&
        session.epoch == epoch &&
        app.anilistUser?.id == viewer &&
        app.anilistToken == token &&
        ModalRoute.of(context)?.isCurrent == true;
    final title = review.media!.name;
    final name = review.author!.name;
    setState(() => _busy = true);
    try {
      final confirmed = await _confirmActivityChange(
        context: context,
        controller: app,
        epoch: epoch,
        title: review.isPrivate
            ? context.tr('删除私密长评？', 'Delete private review?')
            : context.tr('删除公开长评？', 'Delete public review?'),
        prompt: context.isChinese
            ? '即将从 AniList 永久删除 @$name 为《$title》写的长评。删除后无法恢复。'
            : 'Permanently delete @$name’s review of “$title” from AniList? This cannot be undone.',
        action: context.tr('确认删除', 'Delete permanently'),
        icon: Icons.delete_outline_rounded,
        destructive: true,
      );
      if (!confirmed || !current()) return;
      await session.deleteReview(
        token: token,
        viewerId: viewer,
        review: review,
        isCurrent: current,
      );
      if (!mounted || !current() || !session.isReviewDeleted(review.id)) return;
      showSuccessToast(context, context.tr('已删除长评', 'Review deleted'));
      if (Navigator.canPop(context)) Navigator.pop(context);
    } catch (e) {
      if (mounted && current()) {
        showErrorToast(context, aniListError(context, e));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => AniListPageScaffold(
    title: context.tr('长评', 'Reviews'),
    child: ListenableBuilder(
      listenable: controller.aniListSession,
      child: _content(),
      builder: (context, content) =>
          controller.aniListSession.isReviewDeleted(widget.id)
          ? NouveauCrestEmptyState(
              title: context.tr('这篇长评已删除', 'Review deleted'),
            )
          : content!,
    ),
  );

  Widget _content() => AniListResource<AniListReview>(
    key: ValueKey((controller, widget.id)),
    loading: const AniListSkeletonList(
      item: AniListSkeleton.review(),
      count: 1,
    ),
    controller: controller,
    load: () async {
      final epoch = controller.aniListSession.epoch;
      final result = await controller.anilist.fetchReview(
        widget.id,
        token: controller.anilistToken,
      );
      if (!mounted ||
          epoch != controller.aniListSession.epoch ||
          !_canReadReview(controller, result)) {
        throw LocalizedStateError('无法查看这篇长评', 'Review unavailable.');
      }
      controller.aniListSession.recordReview(result, epoch);
      _updated = null;
      return result;
    },
    builder: (context, initial, refresh) => LayoutBuilder(
      builder: (context, box) {
        final session = controller.aniListSession;
        final epoch = session.epoch;
        final viewerId = controller.anilistUser?.id;
        final review = _updated ?? initial;
        final inset = aniListInset(
          box.maxWidth,
        ).clamp((box.maxWidth - 760) / 2, double.infinity);
        final self =
            controller.isAniListAuthenticated &&
            review.author != null &&
            viewerId == review.author?.id;
        Widget vote(String value, String label, IconData icon) {
          final selected = review.userRating == value;
          return NouveauTheaterRoutePill(
            highlighted: selected,
            label: selected
                ? (context.isChinese
                      ? '取消$label'
                      : 'Undo ${label.toLowerCase()}')
                : label,
            icon: icon,
            onTap: _busy
                ? null
                : () => _vote(
                    review,
                    value,
                    epoch: epoch,
                    viewerId: viewerId,
                    selected: selected,
                  ),
          );
        }

        return NouveauRefreshIndicator(
          onRefresh: refresh,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: EdgeInsets.fromLTRB(inset, 8, inset, 32),
            children: [
              if (review.media != null)
                _MediaLink(controller: controller, media: review.media!),
              const SizedBox(height: 18),
              Text(
                review.summary,
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const SizedBox(height: 16),
              _Author(
                controller: controller,
                author: review.author,
                createdAt: review.createdAt,
              ),
              const SizedBox(height: 12),
              const NouveauWaveDivider(blossom: true),
              const SizedBox(height: 16),
              AniListRichText(
                controller: controller,
                source: review.body,
                privateMessage: !review.isPublic,
              ),
              const SizedBox(height: 22),
              AniListPanel(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    PrismSectionHeader(
                      title: '${review.score} / 100',
                      icon: Icons.star_rounded,
                      badge: (context.isChinese
                          ? '${review.rating} / ${review.ratingAmount} 人觉得有用'
                          : '${review.rating} of ${review.ratingAmount} found this helpful'),
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        if (review.isPrivate)
                          NouveauFactPill(
                            label: context.tr('私密长评', 'Private review'),
                          ),
                        if (!review.visibilityKnown)
                          NouveauFactPill(
                            label: context.tr(
                              '可见范围未确认',
                              'Visibility unconfirmed',
                            ),
                          ),
                        if (self &&
                            review.visibilityKnown &&
                            !review.reviewBlocked &&
                            review.media != null)
                          NouveauTheaterRoutePill(
                            label: context.tr('编辑长评', 'Edit review'),
                            icon: Icons.edit_outlined,
                            onTap: _busy ? null : () => _edit(review),
                          ),
                        if (self &&
                            review.canDelete(controller.anilistUser?.id))
                          ListenableBuilder(
                            listenable: controller.aniListSession,
                            builder: (context, _) {
                              final deleting = controller.aniListSession
                                  .isDeletingReview(review.id);
                              return NouveauTheaterRoutePill(
                                label: deleting
                                    ? context.tr('删除中…', 'Deleting…')
                                    : context.tr('删除长评', 'Delete review'),
                                icon: Icons.delete_outline_rounded,
                                onTap: _busy || deleting
                                    ? null
                                    : () => _delete(review),
                              );
                            },
                          ),
                        if (!self && review.isPublic) ...[
                          vote(
                            'UP_VOTE',
                            context.tr('有用', 'Helpful'),
                            Icons.thumb_up_outlined,
                          ),
                          vote(
                            'DOWN_VOTE',
                            context.tr('无用', 'Unhelpful'),
                            Icons.thumb_down_outlined,
                          ),
                        ],
                        if (review.isPublic)
                          NouveauTheaterRoutePill(
                            label: context.tr('分享', 'Share'),
                            icon: Icons.share_outlined,
                            onTap: _busy ? null : () => _share(review),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    ),
  );
}
