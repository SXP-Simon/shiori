part of 'community.dart';

class BgmUserTimeline extends StatefulWidget {
  const BgmUserTimeline({
    super.key,
    required this.controller,
    required this.user,
    required this.before,
  });
  final AppController controller;
  final BangumiUser user;
  final List<Widget> before;
  @override
  State<BgmUserTimeline> createState() => _TimelineState();
}

class _TimelineState extends State<BgmUserTimeline> {
  int _category = 0;
  int? _until;
  int _request = 0;

  // BgmPaged tracks ascending page numbers. p1 instead wants the oldest
  // event ID of the preceding response, even when we hid that event.
  Future<BangumiPage<BangumiActivity>> _fetch(int page) async {
    final ticket = ++_request;
    final result = await widget.controller.bangumi.client.userTimeline(
      widget.user,
      category: _category == 0 ? null : _category,
      until: page == 0 ? null : _until,
    );
    if (mounted && ticket == _request) _until = result.until;
    return BangumiPage(
      items: result.items,
      offset: page,
      limit: 1,
      total: page + (result.until == null ? 1 : 2),
    );
  }

  @override
  Widget build(BuildContext context) {
    final url = '${widget.user.siteUrl}/timeline';
    return BgmPaged<BangumiActivity>(
      identity: (widget.user.id, _category),
      request: _fetch,
      before: [
        ...widget.before,
        NouveauTabs<int>.segmented(
          padding: bgmPadding(context, top: 2, bottom: 8),
          selected: _category,
          options: {
            0: context.tr('公开动态', 'Activity'),
            5: context.tr('吐槽', 'Posts'),
            3: context.tr('条目收藏', 'Titles'),
            4: context.tr('进度', 'Progress'),
          },
          onSelect: (v) => setState(() => _category = v),
        ),
        if (_category != 5)
          Padding(
            padding: bgmPadding(context, top: 0, bottom: 4),
            child: Text(
              context.tr(
                '仅显示可核实为公开的动态。收藏与进度仅核对最近的公开收藏。',
                'Only public activity is shown. Title and progress updates are checked against recent public collections.',
              ),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
      ],
      itemKey: (activity) => activity.post.id,
      loading: const BgmDiscussionSkeleton(),
      failure: (e, retry) => _webFallback(context, url, e, retry),
      empty: _webFallback(context, url, null),
      sliver: (items) => SliverPadding(
        padding: bgmPadding(context, top: 0, bottom: 0),
        sliver: SliverList.separated(
          itemCount: items.length,
          addAutomaticKeepAlives: false,
          addRepaintBoundaries: true,
          separatorBuilder: (_, _) => const NouveauDivider(),
          itemBuilder: (_, i) => _Event(
            key: ValueKey(items[i].post.id),
            controller: widget.controller,
            activity: items[i],
          ),
        ),
      ),
    );
  }
}

class _Event extends StatelessWidget {
  const _Event({super.key, required this.controller, required this.activity});
  final AppController controller;
  final BangumiActivity activity;

  String _label(BuildContext ctx) {
    final type = activity.type;
    if (activity.category == 3) {
      final status = switch (type) {
        <= 4 => BangumiStatus.wish,
        <= 8 => BangumiStatus.completed,
        <= 12 => BangumiStatus.watching,
        13 => BangumiStatus.onHold,
        _ => BangumiStatus.dropped,
      };
      return bangumiStatusLabel(
        ctx,
        status,
        type: activity.subjects.first.type,
      );
    }
    if (activity.category == 4) {
      final label = switch (type) {
        1 => ctx.tr('想看', 'Plan to watch'),
        2 => ctx.tr('看过', 'Watched'),
        3 => ctx.tr('抛弃', 'Dropped'),
        _ => ctx.tr('更新进度', 'Progress'),
      };
      final n = activity.progress;
      if (n == null || n <= 0) return label;
      final number = n.round() == n ? n.toInt().toString() : n.toString();
      if (type == 0 || activity.subjects.first.type == 1) {
        return '$label · $number';
      }
      return ctx.tr('$label · 第 $number 集', '$label · EP $number');
    }
    return switch (activity.category) {
      1 =>
        type == 3
            ? ctx.tr('加入小组', 'Joined a group')
            : ctx.tr('创建小组', 'Created a group'),
      2 => ctx.tr('新建条目', 'Added a title'),
      5 => ctx.tr('吐槽', 'Post'),
      6 => ctx.tr('日志', 'Blog'),
      7 => ctx.tr('目录', 'Index'),
      _ =>
        type == 1
            ? ctx.tr('人物与角色收藏', 'Favorites')
            : ctx.tr('新建人物或角色', 'Added a person or character'),
    };
  }

  @override
  Widget build(BuildContext context) {
    final post = activity.post;
    final label = _label(context);
    final text = Theme.of(context).textTheme;
    final links = _EventLinks(controller: controller, activity: activity);
    return Padding(
      padding: const EdgeInsets.only(top: 14, bottom: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 10,
            runSpacing: 2,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                label,
                style: text.titleSmall?.copyWith(
                  color: context.nouveau.accentInk,
                ),
              ),
              Text(bgmDate(post.createdAt), style: text.labelMedium),
              if (post.rate > 0 && post.rate <= 10)
                Text('★ ${post.rate}', style: text.labelMedium),
            ],
          ),
          const SizedBox(height: 6),
          links,
          if (post.content.isNotEmpty)
            BgmBody(post.content, controller: controller),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: NouveauButton(
              variant: NouveauButtonVariant.text,
              icon: const Icon(Icons.chat_bubble_outline_rounded, size: 16),
              label: Text(
                context.tr('讨论 · ${post.replies}', 'Replies · ${post.replies}'),
              ),
              onPressed: () => pushBgm<void>(
                context,
                _Discussion(
                  controller: controller,
                  url: post.siteUrl,
                  title: label,
                  related: links,
                  publicOnly: true,
                  load: () async => (
                    post: post,
                    replies: await controller.bangumi.client.timelineReplies(
                      activity,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _EventLinks extends StatelessWidget {
  const _EventLinks({required this.controller, required this.activity});
  final AppController controller;
  final BangumiActivity activity;
  @override
  Widget build(BuildContext context) {
    Widget link(String title, VoidCallback open, {Widget? leading}) =>
        NouveauListTile(
          contentPadding: EdgeInsets.zero,
          title: _protectedTitle(title)
              ? BgmBody(title, preview: true)
              : Text(title, maxLines: 3, overflow: TextOverflow.ellipsis),
          leading: leading,
          showChevron: true,
          onTap: open,
        );
    final links = [
      for (final v in activity.subjects)
        link(
          bgmTitle(controller, v),
          () => openBgmSubject(context, controller, v),
          leading: BgmFace(url: v.coverUrl, poster: true, size: 34),
        ),
      for (final v in activity.people)
        link(
          v.title,
          () => openBgmPerson(context, controller, v),
          leading: BgmFace(url: v.imageUrl, size: 36),
        ),
      for (final group in activity.groups) _GroupRow(controller, group),
      if (activity.index case final index?)
        link(
          index.title,
          () => pushBgm<void>(
            context,
            BgmIndexPage(controller: controller, id: index.id),
          ),
        ),
      if (activity.blog case final blog?)
        link(
          blog.title,
          () => pushBgm<void>(
            context,
            BgmPostPage(controller: controller, id: blog.id, isReview: true),
          ),
        ),
    ];
    if (links.length <= 3) return Column(children: links);
    return Column(
      children: [
        ...links.take(3),
        NouveauExpansionTile(
          tilePadding: EdgeInsets.zero,
          title: Text(
            context.tr(
              '其余 ${links.length - 3} 项',
              'Show ${links.length - 3} more',
            ),
          ),
          children: links.skip(3).toList(),
        ),
      ],
    );
  }
}
