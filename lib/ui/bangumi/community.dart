import 'package:flutter/material.dart';
import 'package:shiori/core/share/shiori_share.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/state/bangumi_session.dart';
import 'package:shiori/ui/bangumi/common.dart';
import 'package:shiori/ui/bangumi/navigation.dart';
import 'package:shiori/ui/bangumi/profile.dart';
import 'package:shiori/ui/bangumi/tracking.dart';
import 'package:shiori_ui/shiori_ui.dart';

part 'group.dart';
part 'timeline.dart';

final _protectedTags = RegExp(
  r'\[(?:mask|spoiler|img|photo)\b',
  caseSensitive: false,
);
bool _protectedTitle(String title) => _protectedTags.hasMatch(title);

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
          BgmTabs(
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
  });
  final AppController controller;
  final int id;
  final bool isReview;

  @override
  Widget build(BuildContext context) {
    final service = controller.bangumi.client;
    final url = 'https://bgm.tv/${isReview ? 'blog' : 'subject/topic'}/$id';
    return _Discussion(
      key: ValueKey((isReview, id)),
      controller: controller,
      title: isReview ? context.tr('日志', 'Review') : context.tr('话题', 'Topic'),
      url: url,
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
  }) : assert((episode == null) != (person == null));
  final AppController controller;
  final BangumiEpisode? episode;
  final BangumiPerson? person;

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

class _Discussion extends StatefulWidget {
  const _Discussion({
    super.key,
    required this.controller,
    required this.url,
    required this.title,
    required this.load,
    this.related,
    this.publicOnly = false,
  });
  final Widget? related;
  final bool publicOnly;
  final AppController controller;
  final String url, title;
  final Future<_Thread> Function() load;
  @override
  State<_Discussion> createState() => _DiscussionState();
}

class _DiscussionState extends State<_Discussion> {
  _Thread? _data;
  Object? _error;
  bool _busy = false, _latest = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final data = await widget.load();
      if (mounted) _data = data;
    } catch (e) {
      if (mounted) {
        if (widget.publicOnly) _data = null;
        _error = e;
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final data = _data;
    final post = data?.post;
    final comments = data?.replies ?? const <BangumiPost>[];
    final app = widget.controller;
    final url = widget.url;
    final title = post?.title ?? '';
    final rows = _latest
        ? (comments.toList()
            ..sort((a, b) => b.createdAt.compareTo(a.createdAt)))
        : comments;
    final count = post?.replies ?? comments.length;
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
                          BgmBody(title, full: true)
                        else if (title.isNotEmpty)
                          Text(
                            title,
                            style: Theme.of(context).textTheme.headlineSmall,
                          ),
                        const SizedBox(height: 12),
                        _Author(controller: app, post: post),
                        if (post.content.isNotEmpty) ...[
                          const SizedBox(height: 16),
                          BgmBody(post.content, full: true),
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
                                onPressed: () =>
                                    setState(() => _latest = !_latest),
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
              if (rows.isNotEmpty)
                BgmPostList(controller: app, items: rows)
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
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Column(
              children: [
                const Row(
                  children: [
                    NouveauStreamingShimmer(width: 38, height: 38, radius: 19),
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
  });
  final AppController controller;
  final List<BangumiPost> items;
  // Null means a short comment or a reply, both displayed in place.
  final bool? isReview;
  @override
  Widget build(BuildContext context) => SliverPadding(
    padding: bgmPadding(context, top: 0, bottom: 0),
    sliver: SliverList.separated(
      itemCount: items.length,
      separatorBuilder: (_, _) => const Divider(height: 1),
      itemBuilder: (_, i) {
        final post = items[i];
        return _PostRow(
          key: ValueKey((post.siteUrl, post.id)),
          controller: controller,
          post: post,
          isReview: isReview,
        );
      },
    ),
  );
}

/// Non-sliver counterpart of [BgmPostList] for embedding comments inline
/// inside scrollable panels such as the player's below-stage discussion tab.
class BgmPostColumn extends StatelessWidget {
  const BgmPostColumn({
    super.key,
    required this.controller,
    required this.items,
    this.isReview,
  });
  final AppController controller;
  final List<BangumiPost> items;
  final bool? isReview;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (var i = 0; i < items.length; i++) ...[
        if (i > 0) const Divider(height: 1),
        _PostRow(
          key: ValueKey((items[i].siteUrl, items[i].id)),
          controller: controller,
          post: items[i],
          isReview: isReview,
        ),
      ],
    ],
  );
}

class _Author extends StatelessWidget {
  const _Author({required this.controller, required this.post});
  final AppController controller;
  final BangumiPost post;

  @override
  Widget build(BuildContext context) {
    final user = post.user;
    final theme = Theme.of(context);
    final at = bgmDate(post.createdAt);
    return Row(
      children: [
        Expanded(
          child: InkWell(
            borderRadius: BorderRadius.circular(18),
            onTap: user.username.isEmpty
                ? null
                : () => openBgmUser(context, controller, user.username),
            child: Row(
              children: [
                BgmFace(url: user.avatarUrl, size: 38),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        user.displayName.isEmpty
                            ? context.tr('匿名用户', 'Anonymous')
                            : user.displayName,
                        style: theme.textTheme.titleSmall,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (at.isNotEmpty)
                        Text(
                          at,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        if (post.rate > 0 && post.rate <= 10)
          Text(
            '★ ${post.rate}',
            style: theme.textTheme.labelLarge?.copyWith(
              color: context.nouveau.accentInk,
            ),
          ),
      ],
    );
  }
}

class _PostRow extends StatelessWidget {
  const _PostRow({
    super.key,
    required this.controller,
    required this.post,
    required this.isReview,
  });
  final AppController controller;
  final BangumiPost post;
  final bool? isReview;
  @override
  Widget build(BuildContext context) {
    final kind = isReview;
    final theme = Theme.of(context);
    final children = post.children;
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
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Author(controller: controller, post: post),
          const SizedBox(height: 10),
          if (open != null)
            InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: open,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_protectedTitle(post.title))
                    BgmBody(post.title, preview: true)
                  else
                    Text(post.title, style: theme.textTheme.titleMedium),
                  if (post.content.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    BgmBody(post.content, preview: true),
                  ],
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Icon(
                        Icons.chat_bubble_outline_rounded,
                        size: 16,
                        color: context.nouveau.accentInk,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        '${post.replies}',
                        style: theme.textTheme.labelMedium,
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
                            color: context.nouveau.accentInk,
                          ),
                        ),
                      ),
                      const Icon(Icons.chevron_right_rounded, size: 18),
                    ],
                  ),
                ],
              ),
            )
          else if (post.content.isNotEmpty)
            BgmBody(post.content),
          if (children.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Material(
                color: theme.colorScheme.surfaceContainerLow,
                borderRadius: BorderRadius.circular(16),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () => pushBgm<void>(
                    context,
                    _Discussion(
                      controller: controller,
                      title: context.tr('回复', 'Replies'),
                      url: post.siteUrl,
                      load: () async => (post: post, replies: children),
                    ),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      vertical: 10,
                      horizontal: 14,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          children.first.user.displayName,
                          style: theme.textTheme.labelLarge,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        BgmBody(children.first.content, preview: true),
                        const SizedBox(height: 5),
                        Text(
                          context.tr(
                            '查看 ${children.length} 条回复',
                            'View replies (${children.length})',
                          ),
                          style: theme.textTheme.labelLarge?.copyWith(
                            color: context.nouveau.accentInk,
                          ),
                        ),
                      ],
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

/// Render a small, inert subset of the site's BBCode. A post must never
/// initiate requests to user-supplied URLs. Spoilers are left out of the
/// text and accessibility tree until the reader explicitly reveals them.
class BgmBody extends StatefulWidget {
  const BgmBody(
    this.value, {
    super.key,
    this.full = false,
    this.preview = false,
  });
  final String value;
  final bool full, preview;
  @override
  State<BgmBody> createState() => _BodyState();
}

class _BodyState extends State<BgmBody> {
  static final _tag = RegExp(
    r'\[(/?)(mask|spoiler|quote|b|s|u|i|size|color|align|font|url|photo|img|code)(?:=[^\]\r\n]{0,2048})?\]',
    caseSensitive: false,
  );
  bool _show = false, _expanded = false;

  @override
  void didUpdateWidget(BgmBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.value != widget.value) {
      _show = false;
      _expanded = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final text = widget.value;
    final spans = <InlineSpan>[];
    final active = <String, int>{};
    bool spoiler = false;
    bool has(String tag) => (active[tag] ?? 0) > 0;
    bool masked() => (has('mask') || has('spoiler')) && !_show;
    bool image() => has('photo') || has('img');
    void add(String value) {
      if (value.isEmpty || masked() || image()) return;
      final underline = has('u');
      final strike = has('s');
      spans.add(
        TextSpan(
          text: value,
          style: TextStyle(
            fontWeight: has('b') ? FontWeight.w700 : null,
            fontStyle: has('i') ? FontStyle.italic : null,
            color: has('quote') ? theme.colorScheme.onSurfaceVariant : null,
            decoration: underline || strike
                ? TextDecoration.combine([
                    if (underline) TextDecoration.underline,
                    if (strike) TextDecoration.lineThrough,
                  ])
                : null,
          ),
        ),
      );
    }

    int cursor = 0;
    for (final match in _tag.allMatches(text)) {
      add(text.substring(cursor, match.start));
      cursor = match.end;
      final tag = match.group(2)!.toLowerCase();
      final ending = match.group(1) == '/';
      if (tag == 'mask' || tag == 'spoiler') {
        spoiler = true;
        if (!ending && !_show && !masked()) add('  •••  ');
      }
      if (!ending && (tag == 'img' || tag == 'photo') && !image()) {
        add(context.tr('〔图片见原文〕', '[Image in original]'));
      }
      if (tag == 'quote') add(ending ? '”\n' : '“');
      active[tag] = ending
          ? (has(tag) ? active[tag]! - 1 : 0)
          : (active[tag] ?? 0) + 1;
    }
    add(text.substring(cursor));
    final long =
        !widget.full &&
        !widget.preview &&
        (text.length > 190 || '\n'.allMatches(text).length > 5);
    final lines = widget.preview
        ? 3
        : long && !_expanded
        ? 6
        : null;
    final content = Text.rich(
      TextSpan(children: spans),
      maxLines: lines,
      overflow: lines == null ? TextOverflow.visible : TextOverflow.ellipsis,
      style: theme.textTheme.bodyMedium?.copyWith(height: 1.55),
    );
    if (widget.preview) return content;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SelectionArea(child: content),
        if (spoiler || long)
          Wrap(
            spacing: 6,
            children: [
              if (spoiler)
                TextButton.icon(
                  onPressed: () => setState(() => _show = !_show),
                  icon: Icon(
                    _show
                        ? Icons.visibility_off_outlined
                        : Icons.visibility_outlined,
                    size: 16,
                  ),
                  label: Text(
                    _show
                        ? context.tr('隐藏剧透', 'Hide spoilers')
                        : context.tr('显示剧透', 'Show spoilers'),
                  ),
                ),
              if (long)
                TextButton(
                  onPressed: () => setState(() => _expanded = !_expanded),
                  child: Text(
                    _expanded
                        ? context.tr('收起', 'Collapse')
                        : context.tr('展开全文', 'Read more'),
                  ),
                ),
            ],
          ),
      ],
    );
  }
}
