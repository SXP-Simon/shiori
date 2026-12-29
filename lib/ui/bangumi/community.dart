import 'package:flutter/material.dart';
import 'package:shiori/core/share/shiori_share.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/state/bangumi_session.dart';
import 'package:shiori/ui/bangumi/common.dart';
import 'package:shiori/ui/bangumi/navigation.dart';
import 'package:shiori/ui/bangumi/profile.dart';
import 'package:shiori/ui/bangumi/rich_text.dart';
import 'package:shiori/ui/bangumi/tracking.dart';
import 'package:shiori_ui/shiori_ui.dart';

export 'package:shiori/ui/bangumi/rich_text.dart' show BgmBody, BgmInlineImage;

part 'group.dart';
part 'timeline.dart';

final _protectedTags = RegExp(
  r'\[(?:mask|spoiler|img|photo)\b',
  caseSensitive: false,
);
bool _protectedTitle(String title) => _protectedTags.hasMatch(title);

String bgmRelativeTime(BuildContext context, int seconds) {
  if (seconds <= 0) return '';
  final time = DateTime.fromMillisecondsSinceEpoch(seconds * 1000);
  final delta = DateTime.now().difference(time);
  if (!delta.isNegative) {
    if (delta.inMinutes < 1) return context.tr('刚刚', 'Just now');
    if (delta.inHours < 1) {
      return context.isChinese
          ? '${delta.inMinutes} 分钟前'
          : '${delta.inMinutes}m ago';
    }
    if (delta.inDays < 1) {
      return context.isChinese
          ? '${delta.inHours} 小时前'
          : '${delta.inHours}h ago';
    }
    if (delta.inDays < 7) {
      return context.isChinese ? '${delta.inDays} 天前' : '${delta.inDays}d ago';
    }
  }
  return bgmDate(seconds);
}

class BgmWebAction extends StatelessWidget {
  const BgmWebAction(this.url, {super.key, this.label});
  final String url;
  final String? label;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: label ?? context.tr('在 Bangumi 打开', 'Open on Bangumi'),
    onPressed: () => ShioriShare.openWithFeedback(context, url),
    icon: const Icon(Icons.open_in_new_rounded),
  );
}

enum _Section { comments, board, reviews, indexes }

class BgmCommunity extends StatefulWidget {
  const BgmCommunity({
    super.key,
    required this.controller,
    required this.subject,
  });
  final AppController controller;
  final BangumiSubject subject;
  @override
  State<BgmCommunity> createState() => _CommunityState();
}

class _CommunityState extends State<BgmCommunity> {
  _Section _section = _Section.comments;
  int _revision = 0;

  @override
  Widget build(BuildContext context) {
    final app = widget.controller;
    final subject = widget.subject;
    final service = app.bangumi.client;
    final id = subject.id;
    final section = _section;
    return BgmScaffold(
      title: bgmTitle(app, subject),
      actions: [
        if (section == _Section.comments)
          IconButton(
            tooltip: context.tr('写短评', 'Write a comment'),
            icon: const Icon(Icons.edit_note_rounded),
            onPressed: () => showBangumiTracking(context, app.bangumi, subject),
          ),
        if (section == _Section.indexes)
          IconButton(
            tooltip: context.tr('添加到我的目录', 'Add to my index'),
            icon: const Icon(Icons.playlist_add_rounded),
            onPressed: () async {
              final changed = await addBgmToIndex(context, app, subject);
              if (changed && mounted) setState(() => _revision++);
            },
          ),
        BgmWebAction(
          '${subject.siteUrl}/${section == _Section.indexes ? 'index' : section.name}',
        ),
      ],
      child: Column(
        children: [
          NouveauTabs.segmented(
            padding: bgmPadding(context, top: 8, bottom: 10),
            options: {
              _Section.comments: context.tr('短评', 'Comments'),
              _Section.board: context.tr('话题', 'Topics'),
              _Section.reviews: context.tr('日志', 'Reviews'),
              _Section.indexes: context.tr('目录', 'Indexes'),
            },
            selected: section,
            onSelect: (v) => setState(() => _section = v),
          ),
          Expanded(
            child: section == _Section.indexes
                ? BgmIndexList(
                    controller: app,
                    identity: (id, _revision),
                    onChanged: () {
                      if (mounted) setState(() => _revision++);
                    },
                    request: (offset) =>
                        service.subjectIndexes(id, offset: offset),
                  )
                : BgmPaged<BangumiPost>(
                    identity: (id, section),
                    request: (offset) => switch (section) {
                      _Section.board => service.topics(id, offset: offset),
                      _Section.reviews => service.reviews(id, offset: offset),
                      _ => service.comments(id, offset: offset),
                    },
                    itemKey: (p) => p.id,
                    loading: const BgmDiscussionSkeleton(),
                    sliver: (items) => BgmPostList(
                      controller: app,
                      items: items,
                      isReview: section == _Section.comments
                          ? null
                          : section == _Section.reviews,
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

class BgmPostPage extends StatelessWidget {
  const BgmPostPage({
    super.key,
    required this.controller,
    required this.id,
    required this.isReview,
    this.highlightPostId,
  });
  final AppController controller;
  final int id;
  final bool isReview;
  final int? highlightPostId;

  @override
  Widget build(BuildContext context) {
    final service = controller.bangumi.client;
    final url = 'https://bgm.tv/${isReview ? 'blog' : 'subject/topic'}/$id';
    return _Discussion(
      key: ValueKey((isReview, id)),
      controller: controller,
      title: isReview ? context.tr('日志', 'Review') : context.tr('话题', 'Topic'),
      url: url,
      highlightPostId: highlightPostId,
      load: () async {
        final post = await (isReview ? service.review(id) : service.topic(id));
        return (post: post, replies: post.children);
      },
    );
  }
}

class BgmComments extends StatelessWidget {
  const BgmComments({
    super.key,
    required this.controller,
    this.episode,
    this.person,
    this.highlightPostId,
  }) : assert((episode == null) != (person == null));
  final AppController controller;
  final BangumiEpisode? episode;
  final BangumiPerson? person;
  final int? highlightPostId;

  @override
  Widget build(BuildContext context) {
    final service = controller.bangumi.client;
    final ep = episode;
    final name = ep?.title ?? person!.title;
    final url = ep?.siteUrl ?? person!.siteUrl;
    return _Discussion(
      key: ValueKey(url),
      controller: controller,
      url: url,
      title: name.isEmpty ? context.tr('讨论', 'Discussion') : name,
      highlightPostId: highlightPostId,
      load: () async {
        final replies = ep != null
            ? await service.episodeComments(ep.id)
            : await service.personComments(
                person!.id,
                isCharacter: person!.isCharacter,
              );
        return (post: null, replies: replies);
      },
    );
  }
}

typedef _Thread = ({BangumiPost? post, List<BangumiPost> replies});
typedef BgmIndexedPost = ({BangumiPost post, int floor});

/// Builds a stable, cached floor-indexed list (preserving original chronological
/// `#1..#N` floor numbers even when sorted newest-first).
List<BgmIndexedPost> indexBgmPosts(
  List<BangumiPost> posts, {
  required bool newestFirst,
}) {
  final indexed = [
    for (var i = 0; i < posts.length; i++) (post: posts[i], floor: i + 1),
  ];
  if (newestFirst) {
    indexed.sort((a, b) => b.post.createdAt.compareTo(a.post.createdAt));
  }
  return indexed;
}

class _Discussion extends StatefulWidget {
  const _Discussion({
    super.key,
    required this.controller,
    required this.url,
    required this.title,
    required this.load,
    this.related,
    this.publicOnly = false,
    this.highlightPostId,
  });
  final Widget? related;
  final bool publicOnly;
  final AppController controller;
  final String url, title;
  final Future<_Thread> Function() load;
  final int? highlightPostId;
  @override
  State<_Discussion> createState() => _DiscussionState();
}

class _DiscussionState extends State<_Discussion> {
  _Thread? _data;
  List<BgmIndexedPost> _indexedRows = const [];
  Object? _error;
  bool _busy = false, _latest = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _rebuildOrder() {
    final comments = _data?.replies ?? const <BangumiPost>[];
    _indexedRows = indexBgmPosts(comments, newestFirst: _latest);
  }

  Future<void> _load() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final data = await widget.load();
      if (mounted) {
        _data = data;
        _rebuildOrder();
      }
    } catch (e) {
      if (mounted) {
        if (widget.publicOnly) {
          _data = null;
          _indexedRows = const [];
        }
        _error = e;
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _toggleSort() {
    setState(() {
      _latest = !_latest;
      _rebuildOrder();
    });
  }

  @override
  Widget build(BuildContext context) {
    final data = _data;
    final post = data?.post;
    final comments = data?.replies ?? const <BangumiPost>[];
    final rows = _indexedRows;
    final app = widget.controller;
    final url = widget.url;
    final title = post?.title ?? '';
    final count = post?.replies ?? comments.length;
    final opUserId = post != null && post.user.id > 0 ? post.user.id : null;

    return BgmScaffold(
      title: title.isEmpty || _protectedTitle(title) ? widget.title : title,
      url: url,
      actions: [
        BgmWebAction(
          url,
          label: context.tr('在 Bangumi 回复', 'Reply on Bangumi'),
        ),
      ],
      child: RefreshIndicator(
        onRefresh: _load,
        child: CustomScrollView(
          cacheExtent: 600,
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            if (_error != null)
              SliverToBoxAdapter(
                child: widget.publicOnly
                    ? _webFallback(context, url, _error!, _load)
                    : Padding(
                        padding: bgmPadding(context, bottom: 0),
                        child: BgmMessage(
                          bgmError(context, _error),
                          retry: _load,
                        ),
                      ),
              ),
            if (data == null && _busy)
              const SliverToBoxAdapter(child: BgmDiscussionSkeleton())
            else if (data != null) ...[
              SliverToBoxAdapter(
                child: Padding(
                  padding: bgmPadding(context, top: 0, bottom: 0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (post != null) ...[
                        const SizedBox(height: 14),
                        if (post.group case final parent?)
                          _GroupRow(app, parent),
                        if (_protectedTitle(title))
                          BgmBody(
                            title,
                            controller: app,
                            full: true,
                            selectable: true,
                          )
                        else if (title.isNotEmpty)
                          Text(
                            title,
                            style: Theme.of(context).textTheme.headlineSmall,
                          ),
                        const SizedBox(height: 12),
                        _Author(controller: app, post: post, isOp: true),
                        if (post.content.isNotEmpty) ...[
                          const SizedBox(height: 16),
                          BgmBody(
                            post.content,
                            controller: app,
                            full: true,
                            selectable: true,
                          ),
                        ],
                        if (widget.related case final related?)
                          related
                        else if (post.hasRelated)
                          BgmRead<List<BangumiSubject>>(
                            identity: post.id,
                            load: () =>
                                app.bangumi.client.blogSubjects(post.id),
                            builder: (items) => _subjects(items),
                            onError: (_, _) => const SizedBox.shrink(),
                            placeholder: const NouveauParagraphSkeleton(
                              lines: 1,
                            ),
                          )
                        else if (post.subject case final subject?)
                          _subjects([subject]),
                      ],
                      BgmLabel(
                        context.tr('讨论', 'Discussion'),
                        count: count,
                        trailing: comments.length < 2
                            ? null
                            : TextButton.icon(
                                onPressed: _toggleSort,
                                icon: const Icon(Icons.sort_rounded, size: 18),
                                label: Text(
                                  _latest
                                      ? context.tr('最新优先', 'Newest')
                                      : context.tr('默认顺序', 'Default'),
                                ),
                              ),
                      ),
                    ],
                  ),
                ),
              ),
              if (widget.highlightPostId != null && rows.isNotEmpty)
                ..._linkedReplySlivers(
                  context,
                  rows: rows,
                  targetId: widget.highlightPostId!,
                  opUserId: opUserId,
                ),
              if (rows.isNotEmpty)
                BgmPostList(
                  controller: app,
                  items: [for (final r in rows) r.post],
                  floors: [for (final r in rows) r.floor],
                  opUserId: opUserId,
                  highlightPostId: widget.highlightPostId,
                )
              else
                SliverToBoxAdapter(
                  child: Padding(
                    padding: bgmPadding(context, top: 4, bottom: 0),
                    child: BgmMessage(
                      count > 0
                          ? context.tr(
                              '请前往 Bangumi 查看回复',
                              'See replies on Bangumi',
                            )
                          : context.tr('还没有回复', 'No replies yet'),
                      icon: Icons.forum_outlined,
                    ),
                  ),
                ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: bgmPadding(context, bottom: 48),
                  child: Center(
                    child: TextButton.icon(
                      onPressed: () =>
                          ShioriShare.openWithFeedback(context, url),
                      icon: const Icon(Icons.open_in_new_rounded, size: 18),
                      label: Text(
                        context.tr('在 Bangumi 参与讨论', 'Join on Bangumi'),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  List<Widget> _linkedReplySlivers(
    BuildContext context, {
    required List<BgmIndexedPost> rows,
    required int targetId,
    required int? opUserId,
  }) {
    final index = rows.indexWhere(
      (r) =>
          r.post.id == targetId || r.post.children.any((c) => c.id == targetId),
    );
    if (index <= 2) return const [];
    final match = rows[index];
    final scheme = Theme.of(context).colorScheme;
    return [
      SliverToBoxAdapter(
        child: Padding(
          padding: bgmPadding(context, top: 0, bottom: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.push_pin_rounded, size: 14, color: scheme.primary),
                  const SizedBox(width: 5),
                  Flexible(
                    child: Text(
                      context.tr(
                        '链接指向回复 · #${match.floor}',
                        'Linked reply · #${match.floor}',
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        color: scheme.primary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              _PostRow(
                key: ValueKey(('linked', match.post.siteUrl, match.post.id)),
                controller: widget.controller,
                post: match.post,
                isReview: null,
                floor: match.floor,
                opUserId: opUserId,
                highlightPostId: targetId,
              ),
            ],
          ),
        ),
      ),
    ];
  }

  Widget _subjects(List<BangumiSubject> items) => Column(
    children: [
      for (final subject in items)
        if (!subject.nsfw && !subject.locked && subject.id > 0)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: BgmFace(url: subject.coverUrl, poster: true, size: 34),
            title: Text(
              bgmTitle(widget.controller, subject),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => openBgmSubject(context, widget.controller, subject),
          ),
    ],
  );
}

class BgmDiscussionSkeleton extends StatelessWidget {
  const BgmDiscussionSkeleton({super.key, this.compact = false});
  final bool compact;
  @override
  Widget build(BuildContext context) => Padding(
    padding: bgmPadding(context, top: 8, bottom: 8),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < (compact ? 6 : 4); i++)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Column(
              children: [
                const Row(
                  children: [
                    NouveauStreamingShimmer(width: 36, height: 36, radius: 18),
                    SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        children: [
                          NouveauSkeletonLine(
                            fraction: .54,
                            height: 13,
                            lineHeight: 23,
                            emphasized: true,
                          ),
                          NouveauSkeletonLine(
                            fraction: .31,
                            height: 10,
                            lineHeight: 18,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                if (!compact) ...[
                  const SizedBox(height: 10),
                  NouveauParagraphSkeleton(lines: i.isEven ? 3 : 2),
                ],
              ],
            ),
          ),
      ],
    ),
  );
}

class BgmPostList extends StatelessWidget {
  const BgmPostList({
    super.key,
    required this.controller,
    required this.items,
    this.isReview,
    this.floors,
    this.opUserId,
    this.highlightPostId,
    this.padding,
  });
  final AppController controller;
  final List<BangumiPost> items;
  // Null means a short comment or a reply, both displayed in place.
  final bool? isReview;
  final List<int>? floors;
  final int? opUserId;
  final int? highlightPostId;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) => SliverPadding(
    padding: padding ?? bgmPadding(context, top: 0, bottom: 0),
    sliver: SliverList.separated(
      itemCount: items.length,
      addAutomaticKeepAlives: false,
      addRepaintBoundaries: true,
      separatorBuilder: (_, _) => const SizedBox(height: 10),
      itemBuilder: (_, i) {
        final post = items[i];
        final floor = floors != null && i < floors!.length ? floors![i] : null;
        return _PostRow(
          key: ValueKey((post.siteUrl, post.id)),
          controller: controller,
          post: post,
          isReview: isReview,
          floor: floor,
          opUserId: opUserId,
          highlightPostId: highlightPostId,
        );
      },
    ),
  );
}

/// Non-sliver counterpart of [BgmPostList] for embedding comments inline
/// inside non-sliver containers. Caps initial layout to avoid stalling on
/// episodes with hundreds of comments; prefer [BgmPostList] inside a
/// [CustomScrollView] whenever possible.
class BgmPostColumn extends StatefulWidget {
  const BgmPostColumn({
    super.key,
    required this.controller,
    required this.items,
    this.isReview,
    this.floors,
    this.opUserId,
    this.pageSize = 30,
  });
  final AppController controller;
  final List<BangumiPost> items;
  final bool? isReview;
  final List<int>? floors;
  final int? opUserId;
  final int pageSize;

  @override
  State<BgmPostColumn> createState() => _BgmPostColumnState();
}

class _BgmPostColumnState extends State<BgmPostColumn> {
  late int _limit = widget.pageSize;

  @override
  void didUpdateWidget(covariant BgmPostColumn oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.items != widget.items) {
      _limit = widget.pageSize;
    }
  }

  @override
  Widget build(BuildContext context) {
    final total = widget.items.length;
    final visible = total > _limit ? _limit : total;
    final remaining = total - visible;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < visible; i++) ...[
          if (i > 0) const SizedBox(height: 10),
          RepaintBoundary(
            child: _PostRow(
              key: ValueKey((widget.items[i].siteUrl, widget.items[i].id)),
              controller: widget.controller,
              post: widget.items[i],
              isReview: widget.isReview,
              floor: widget.floors != null && i < widget.floors!.length
                  ? widget.floors![i]
                  : null,
              opUserId: widget.opUserId,
            ),
          ),
        ],
        if (remaining > 0)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Center(
              child: OutlinedButton.icon(
                onPressed: () => setState(() => _limit += widget.pageSize),
                icon: const Icon(Icons.expand_more_rounded, size: 18),
                label: Text(
                  context.tr(
                    '加载更多评论（剩余 $remaining 条）',
                    'Show more ($remaining remaining)',
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _Author extends StatelessWidget {
  const _Author({
    required this.controller,
    required this.post,
    this.floor,
    this.subFloor,
    this.isOp = false,
    this.compact = false,
  });
  final AppController controller;
  final BangumiPost post;
  final int? floor;
  final String? subFloor;
  final bool isOp;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final user = post.user;
    final theme = Theme.of(context);
    final palette = context.nouveau;
    final scheme = palette.scheme;
    final at = bgmRelativeTime(context, post.createdAt);
    final exactDate = bgmDate(post.createdAt);
    final avatarSize = compact ? 26.0 : 36.0;
    final floorTag = subFloor ?? (floor != null ? '#$floor' : null);

    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: InkWell(
            borderRadius: BorderRadius.circular(18),
            onTap: user.username.isEmpty
                ? null
                : () => openBgmUser(context, controller, user.username),
            child: Row(
              children: [
                BgmFace(
                  url: user.avatarUrl,
                  size: avatarSize,
                  name: user.displayName,
                ),
                SizedBox(width: compact ? 8 : 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              user.displayName.isEmpty
                                  ? context.tr('匿名用户', 'Anonymous')
                                  : user.displayName,
                              style:
                                  (compact
                                          ? theme.textTheme.labelLarge
                                          : theme.textTheme.titleSmall)
                                      ?.copyWith(fontWeight: FontWeight.w700),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (isOp) ...[
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 5,
                                vertical: 1,
                              ),
                              decoration: BoxDecoration(
                                color: palette.accentFill,
                                borderRadius: BorderRadius.circular(6),
                                border: Border.all(
                                  color: palette.accentStroke,
                                  width: 0.7,
                                ),
                              ),
                              child: Text(
                                context.tr('楼主', 'OP'),
                                style: theme.textTheme.labelSmall?.copyWith(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w700,
                                  color: palette.accentInk,
                                  height: 1.2,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      if (at.isNotEmpty)
                        Tooltip(
                          message: exactDate,
                          child: Text(
                            at,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        if (post.rate > 0 && post.rate <= 10) ...[
          const SizedBox(width: 6),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
            decoration: BoxDecoration(
              color: palette.accentFill,
              borderRadius: BorderRadius.circular(999),
            ),
            child: Text(
              '★ ${post.rate}',
              style: theme.textTheme.labelSmall?.copyWith(
                color: palette.accentInk,
                fontWeight: FontWeight.w700,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
        if (floorTag != null) ...[
          const SizedBox(width: 6),
          Text(
            floorTag,
            style: theme.textTheme.labelSmall?.copyWith(
              color: scheme.onSurfaceVariant.withValues(alpha: 0.8),
              fontWeight: FontWeight.w600,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ],
    );
  }
}

class _PostRow extends StatefulWidget {
  const _PostRow({
    super.key,
    required this.controller,
    required this.post,
    required this.isReview,
    this.floor,
    this.opUserId,
    this.highlightPostId,
  });
  final AppController controller;
  final BangumiPost post;
  final bool? isReview;
  final int? floor;
  final int? opUserId;
  final int? highlightPostId;

  @override
  State<_PostRow> createState() => _PostRowState();
}

class _PostRowState extends State<_PostRow> {
  static const _initialInlineReplies = 2;
  late int _inlineLimit = _computeInitialLimit();

  int _computeInitialLimit() {
    final target = widget.highlightPostId;
    if (target != null && widget.post.children.any((c) => c.id == target)) {
      return widget.post.children.length;
    }
    return _initialInlineReplies;
  }

  @override
  void didUpdateWidget(covariant _PostRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.post.id != widget.post.id ||
        oldWidget.highlightPostId != widget.highlightPostId ||
        (oldWidget.post.children.length != widget.post.children.length &&
            widget.highlightPostId != null)) {
      _inlineLimit = _computeInitialLimit();
    }
  }

  @override
  Widget build(BuildContext context) {
    final post = widget.post;
    final controller = widget.controller;
    final kind = widget.isReview;
    final theme = Theme.of(context);
    final palette = context.nouveau;
    final scheme = palette.scheme;
    final children = post.children;
    final isHighlighted =
        widget.highlightPostId != null && post.id == widget.highlightPostId;
    final isOp =
        widget.opUserId != null &&
        widget.opUserId! > 0 &&
        post.user.id == widget.opUserId;
    final open = kind == null
        ? null
        : () => pushBgm<void>(
            context,
            post.group == null
                ? BgmPostPage(
                    controller: controller,
                    id: post.id,
                    isReview: kind,
                  )
                : BgmGroupTopicPage(controller: controller, id: post.id),
          );

    void openThread() => pushBgm<void>(
      context,
      _Discussion(
        controller: controller,
        title: context.tr('回复', 'Replies'),
        url: post.siteUrl,
        highlightPostId: widget.highlightPostId,
        load: () async => (post: post, replies: children),
      ),
    );

    final shownChildren = children.length > _inlineLimit
        ? _inlineLimit
        : children.length;
    final hiddenChildren = children.length - shownChildren;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: isHighlighted
            ? palette.accentFill.withValues(alpha: 0.34)
            : scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: isHighlighted ? scheme.primary : palette.hairline,
          width: isHighlighted ? 1.3 : 0.9,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Author(
            controller: controller,
            post: post,
            floor: widget.floor,
            isOp: isOp,
          ),
          const SizedBox(height: 10),
          if (open != null)
            InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: open,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_protectedTitle(post.title))
                    BgmBody(post.title, controller: controller, preview: true)
                  else
                    Text(
                      post.title,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  if (post.content.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    BgmBody(
                      post.content,
                      controller: controller,
                      preview: true,
                    ),
                  ],
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Icon(
                        Icons.chat_bubble_outline_rounded,
                        size: 15,
                        color: palette.accentInk,
                      ),
                      const SizedBox(width: 5),
                      Text(
                        '${post.replies}',
                        style: theme.textTheme.labelMedium?.copyWith(
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      const Spacer(),
                      Flexible(
                        child: Text(
                          kind == true
                              ? context.tr('阅读全文', 'Read more')
                              : context.tr('查看话题', 'Open topic'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: palette.accentInk,
                          ),
                        ),
                      ),
                      Icon(
                        Icons.chevron_right_rounded,
                        size: 18,
                        color: palette.accentInk,
                      ),
                    ],
                  ),
                ],
              ),
            )
          else if (post.content.isNotEmpty)
            BgmBody(post.content, controller: controller),
          if (children.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Container(
                padding: const EdgeInsets.fromLTRB(10, 8, 10, 6),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainer.withValues(alpha: 0.62),
                  borderRadius: BorderRadius.circular(12),
                  border: Border(
                    left: BorderSide(
                      color: scheme.primary.withValues(alpha: 0.34),
                      width: 2.5,
                    ),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var i = 0; i < shownChildren; i++) ...[
                      if (i > 0)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 7),
                          child: Divider(height: 1, color: palette.hairline),
                        ),
                      _SubReplyRow(
                        controller: controller,
                        reply: children[i],
                        subFloor: widget.floor != null
                            ? '#${widget.floor}-${i + 1}'
                            : '#${i + 1}',
                        isOp:
                            widget.opUserId != null &&
                            widget.opUserId! > 0 &&
                            children[i].user.id == widget.opUserId,
                        highlighted:
                            widget.highlightPostId != null &&
                            children[i].id == widget.highlightPostId,
                      ),
                    ],
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 8,
                      runSpacing: 2,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (hiddenChildren > 0)
                          TextButton.icon(
                            style: TextButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              minimumSize: const Size(0, 30),
                            ),
                            onPressed: () => setState(() => _inlineLimit += 10),
                            icon: const Icon(
                              Icons.expand_more_rounded,
                              size: 16,
                            ),
                            label: Text(
                              context.tr(
                                '展开其余 $hiddenChildren 条回复',
                                'Show $hiddenChildren more',
                              ),
                            ),
                          ),
                        TextButton(
                          style: TextButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            minimumSize: const Size(0, 30),
                          ),
                          onPressed: openThread,
                          child: Text(
                            context.tr(
                              '查看 ${children.length} 条回复',
                              'View replies (${children.length})',
                            ),
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: palette.accentInk,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _SubReplyRow extends StatelessWidget {
  const _SubReplyRow({
    required this.controller,
    required this.reply,
    required this.subFloor,
    required this.isOp,
    this.highlighted = false,
  });

  final AppController controller;
  final BangumiPost reply;
  final String subFloor;
  final bool isOp;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    final palette = context.nouveau;
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Author(
          controller: controller,
          post: reply,
          subFloor: subFloor,
          isOp: isOp,
          compact: true,
        ),
        if (reply.content.isNotEmpty) ...[
          const SizedBox(height: 5),
          BgmBody(reply.content, controller: controller),
        ],
      ],
    );
    if (!highlighted) return content;
    return Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: palette.accentFill.withValues(alpha: 0.34),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: palette.scheme.primary, width: 1.1),
      ),
      child: content,
    );
  }
}
