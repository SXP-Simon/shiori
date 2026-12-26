part of 'community.dart';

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
    setState(() => _editing = true);
    final id = await _editReview(
      context,
      widget.controller,
      widget.writableMedia!,
    );
    if (!mounted) return;
    setState(() => _editing = false);
    if (id != null) {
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
                    child: AniListTabs<bool>(
                      values: {
                        false: context.tr('最受好评', 'Most helpful'),
                        true: context.tr('最新发布', 'Newest'),
                      },
                      value: _newest,
                      onChanged: (v) => setState(() => _newest = v),
                    ),
                  ),
                  if (widget.writableMedia != null)
                    IconButton(
                      tooltip: context.tr('写长评', 'Write a review'),
                      icon: const Icon(Icons.edit_note_rounded),
                      onPressed: _editing ? null : _write,
                    ),
                ],
              ),
            ),
            load: (page) => controller.anilist.fetchReviews(
              mediaId: widget.mediaId,
              userId: widget.userId,
              newest: _newest,
              page: page,
              token: controller.anilistToken,
            ),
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
  AniListReview? _voted;
  bool _busy = false;
  AppController get controller => widget.controller;
  Future<void> _edit(
    AniListReview review,
    Future<void> Function() refresh,
  ) async {
    if (_busy || review.media == null) return;
    setState(() => _busy = true);
    final id = await _editReview(
      context,
      controller,
      review.media!,
      reviewId: review.id,
    );
    if (!mounted) return;
    if (id != null) {
      setState(() => _voted = controller.aniListSession.review(review));
      await refresh();
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _vote(AniListReview review, String vote) async {
    if (_busy ||
        !await requireAniListAccount(context, controller) ||
        !mounted) {
      return;
    }
    final epoch = controller.aniListSession.epoch;
    setState(() => _busy = true);
    try {
      final updated = await controller.anilist.rateReview(
        token: controller.anilistToken,
        id: widget.id,
        rating: review.userRating == vote ? 'NO_VOTE' : vote,
      );
      controller.aniListSession.recordReview(updated, epoch);
      if (mounted && controller.aniListSession.epoch == epoch) {
        setState(() => _voted = updated);
      }
    } catch (e) {
      if (mounted) aniListToast(context, aniListError(context, e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => AniListPageScaffold(
    title: context.tr('长评', 'Reviews'),
    child: AniListResource<AniListReview>(
      loading: const AniListSkeletonList(
        item: AniListSkeleton.review(),
        count: 1,
      ),
      controller: controller,
      load: () async {
        final result = await controller.anilist.fetchReview(
          widget.id,
          token: controller.anilistToken,
        );
        _voted = null;
        return result;
      },
      builder: (context, initial, refresh) => LayoutBuilder(
        builder: (context, box) {
          final review = _voted ?? initial;
          final inset = aniListInset(
            box.maxWidth,
          ).clamp((box.maxWidth - 760) / 2, double.infinity);
          final self =
              controller.isAniListAuthenticated &&
              review.author != null &&
              controller.anilistUser?.id == review.author?.id;
          Widget vote(String value, String label, IconData icon) =>
              NouveauTheaterRoutePill(
                highlighted: review.userRating == value,
                label: review.userRating == value
                    ? (context.isChinese
                          ? '取消$label'
                          : 'Undo ${label.toLowerCase()}')
                    : label,
                icon: icon,
                onTap: _busy ? null : () => _vote(review, value),
              );
          return RefreshIndicator(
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
                AniListRichText(controller: controller, source: review.body),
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
                          if (self &&
                              !review.reviewBlocked &&
                              review.media != null)
                            NouveauTheaterRoutePill(
                              label: context.tr('编辑长评', 'Edit review'),
                              icon: Icons.edit_outlined,
                              onTap: _busy
                                  ? null
                                  : () => _edit(review, refresh),
                            ),
                          if (!self && !review.isPrivate) ...[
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
                          if (!review.isPrivate)
                            NouveauTheaterRoutePill(
                              label: context.tr('分享', 'Share'),
                              icon: Icons.share_outlined,
                              onTap: () => shareAniList(
                                context,
                                controller,
                                title: review.summary,
                                url: 'https://anilist.co/review/${review.id}',
                                subject: context.tr('长评', 'Reviews'),
                              ),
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
    ),
  );
}
