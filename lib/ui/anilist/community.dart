import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/data/anilist/anilist_markup.dart';
import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/widgets/anilist_sheets.dart';

import 'cast.dart';
import 'catalog.dart';
import 'common.dart';
import 'detail_widgets.dart';
import 'editor_tools.dart';
import 'navigation.dart';
import 'rich_text.dart';

part 'compose.dart';
part 'discussion.dart';
part 'own_content.dart';
part 'reviews.dart';
part 'threads.dart';

class AniListFeed extends StatefulWidget {
  const AniListFeed({
    super.key,
    required this.controller,
    this.mediaId,
    this.userId,
    this.bottom = 32,
    this.refresh = 0,
  });
  final AppController controller;
  final int? mediaId;
  final int? userId;
  final double bottom;
  final int refresh;
  @override
  State<AniListFeed> createState() => _AniListFeedState();
}

class _AniListFeedState extends State<AniListFeed> {
  AppController get controller => widget.controller;
  late String _filter = widget.userId != null
      ? 'user'
      : widget.mediaId == null && controller.anilistUser != null
      ? 'personal'
      : 'global';

  Future<void> _compose() async {
    if (!await requireAniListAccount(context, controller) || !mounted) return;
    final posted = await showAniListPostActivitySheet(
      context,
      controller,
      defaultText: '',
    );
    if (posted == true && mounted) {
      setState(() => _filter = 'personal');
      aniListToast(context, '已发布到 AniList 公开动态');
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = controller.aniListSession;
    return ListenableBuilder(
      listenable: session,
      builder: (context, _) => LayoutBuilder(
        builder: (context, box) {
          final inset = aniListInset(box.maxWidth);
          final individual = widget.userId != null;
          final media = widget.mediaId != null;
          final options = <String, String>{
            if (individual) ...{
              'user': '全部动态',
              'text': '文字动态',
            } else if (media) ...{
              'global': '作品动态',
              'threads': '讨论串',
            } else ...{
              if (controller.anilistUser != null) 'personal': '个人动态',
              if (controller.isAniListAuthenticated) 'following': '关注',
              'global': '全站广场',
              'text': '文字动态',
              'threads': '讨论串',
              'reviews': '长评',
              'recommendations': '推荐',
            },
          };
          final filter = options.containsKey(_filter) ? _filter : 'global';
          final userId = individual
              ? widget.userId
              : filter == 'personal'
              ? controller.anilistUser?.id
              : null;
          final token = controller.anilistToken;
          final controls = Padding(
            padding: EdgeInsets.fromLTRB(inset, 0, inset, 8),
            child: Row(
              children: [
                Expanded(
                  child: AniListTabs<String>(
                    values: options,
                    value: filter,
                    onChanged: (v) => setState(() => _filter = v),
                  ),
                ),
                if (!individual &&
                    !media &&
                    filter != 'reviews' &&
                    filter != 'recommendations' &&
                    filter != 'threads')
                  IconButton(
                    tooltip: '发布公开动态',
                    icon: const Icon(Icons.edit_note_rounded),
                    onPressed: _compose,
                  ),
              ],
            ),
          );
          return Column(
            children: [
              controls,
              Expanded(
                child: filter == 'threads'
                    ? AniListThreads(
                        controller: controller,
                        mediaId: widget.mediaId,
                        bottom: widget.bottom,
                        refresh: widget.refresh,
                      )
                    : filter == 'recommendations'
                    ? AniListRecommendations(
                        controller: controller,
                        bottom: widget.bottom,
                        refresh: widget.refresh,
                      )
                    : filter == 'reviews'
                    ? AniListReviews(
                        controller: controller,
                        bottom: widget.bottom,
                        refresh: widget.refresh,
                      )
                    : AniListPagedView<AniListActivityItem>(
                        requestKey: (
                          session.epoch,
                          userId,
                          widget.mediaId,
                          filter,
                          session.feedRevision,
                          widget.refresh,
                        ),
                        bottom: widget.bottom,
                        emptyLabel: '暂无公开动态',
                        load: (page) => controller.aniListSession.refreshFrom(
                          controller.anilist.fetchActivities(
                            mediaId: widget.mediaId,
                            userId: userId,
                            textOnly: filter == 'text',
                            following: filter == 'following',
                            page: page,
                            token: token,
                          ),
                        ),
                        itemBuilder: (context, post) =>
                            _PostCard(controller: controller, post: post),
                      ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _Author extends StatelessWidget {
  const _Author({
    required this.controller,
    required this.author,
    required this.createdAt,
    this.trailing,
  });
  final AppController controller;
  final AniListRef? author;
  final int createdAt;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final user = author;
    final text = Theme.of(context).textTheme;
    return Row(
      children: [
        Expanded(
          child: PrismPress(
            onTap: user == null
                ? null
                : () => openAniListRef(context, controller, user),
            child: Row(
              children: [
                if (user != null) ...[
                  AniListPortrait(user, width: 34, height: 34, radius: 12),
                  const SizedBox(width: 9),
                ],
                Flexible(
                  child: Text(
                    user?.name ?? '匿名用户',
                    style: text.labelLarge?.copyWith(
                      color: context.nouveau.scheme.primary,
                      fontWeight: FontWeight.w700,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(width: 6),
        Flexible(
          child: Align(
            alignment: Alignment.centerRight,
            child: Tooltip(
              message: aniListTime(createdAt, dateOnly: true),
              child: Text(
                aniListTime(createdAt),
                style: text.labelSmall?.copyWith(
                  color: context.nouveau.scheme.onSurfaceVariant,
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
        ),
        ?trailing,
      ],
    );
  }
}

class _MediaLink extends StatelessWidget {
  const _MediaLink({
    required this.controller,
    required this.media,
    this.caption = '',
  });
  final AppController controller;
  final AniListRef media;
  final String caption;
  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme;
    return PrismPress(
      onTap: () => openAniListRef(context, controller, media),
      child: Row(
        children: [
          AniListPortrait(media, width: 46, height: 62, radius: 9),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (caption.isNotEmpty) ...[
                  Text(
                    caption,
                    style: style.labelMedium?.copyWith(
                      color: context.nouveau.scheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 4),
                ],
                Text(
                  media.name,
                  style: style.titleSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          const Icon(Icons.chevron_right_rounded, size: 18),
        ],
      ),
    );
  }
}

class _PostCard extends StatelessWidget {
  const _PostCard({
    required this.controller,
    required this.post,
    this.expanded = false,
    this.reply,
    this.quote,
    this.parent,
    this.highlighted = false,
    this.subscription,
    this.discussion,
    this.editedBody,
    this.onContentChanged,
  });
  final AppController controller;
  final AniListActivityItem post;
  final bool expanded;
  final VoidCallback? reply;
  final VoidCallback? quote;
  final AniListRef? parent;
  final bool highlighted;
  final Widget? subscription;
  final AniListActivityItem? discussion;
  final String? editedBody;
  final ValueChanged<String?>? onContentChanged;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = context.nouveau.scheme;
    final root = post.kind != 'reply' && post.kind != 'comment';
    final body = editedBody ?? post.summary;
    final canManage =
        controller.isAniListAuthenticated &&
        controller.anilist.canManageOwnContent(
          userId: controller.anilistUser?.id,
          post: post,
          root: discussion,
        );
    final replyCount = controller.aniListSession.replyCount(post);
    void open() => pushAniListPage(
      context,
      AniListDiscussionScreen(
        controller: controller,
        id: post.id,
        thread: post.isThread,
      ),
    );
    final media = post.media;
    return AniListPanel(
      onTap: expanded ? null : open,
      highlighted: highlighted,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _Author(
            controller: controller,
            author: post.author,
            createdAt: post.createdAt,
            trailing: canManage
                ? _OwnContentButton(
                    key: ValueKey((
                      controller.aniListSession.epoch,
                      post.kind,
                      post.id,
                    )),
                    controller: controller,
                    post: post,
                    root: discussion,
                    onChanged: onContentChanged,
                  )
                : null,
          ),
          if (parent case final author?) ...[
            const SizedBox(height: 6),
            PrismPress(
              onTap: () => openAniListRef(context, controller, author),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.subdirectory_arrow_right_rounded,
                    size: 15,
                    color: scheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text(
                      '回复 @${author.name}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.labelSmall?.copyWith(color: scheme.primary),
                    ),
                  ),
                ],
              ),
            ),
          ],
          if (post.subject.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(
              post.subject,
              style: text.titleMedium?.copyWith(fontWeight: FontWeight.bold),
              maxLines: expanded ? null : 3,
              overflow: expanded ? null : TextOverflow.ellipsis,
            ),
          ],
          if (post.isThread &&
              (post.categories.isNotEmpty || post.viewCount > 0)) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                for (final entry in post.categories.entries)
                  NouveauTheaterRoutePill(
                    label:
                        _forumCategories[entry.key.toString()] ?? entry.value,
                    onTap: () => openAniListUrl(
                      context,
                      controller,
                      '/forum/recent?category=${entry.key}',
                    ),
                  ),
                if (post.viewCount > 0)
                  Text(
                    '${aniListCount(post.viewCount)} 次浏览',
                    style: text.labelSmall,
                  ),
              ],
            ),
          ],
          if (expanded)
            for (final related in post.mediaCategories)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: _MediaLink(controller: controller, media: related),
              ),
          if (media != null) ...[
            const SizedBox(height: 12),
            _MediaLink(
              controller: controller,
              media: media,
              caption: post.summary,
            ),
          ] else if (body.isNotEmpty) ...[
            const SizedBox(height: 10),
            AniListRichText(
              controller: controller,
              source: body,
              preview: !expanded,
            ),
          ],
          const SizedBox(height: 4),
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 4,
            runSpacing: 4,
            children: [
              _Reaction(controller: controller, post: post),
              if (!expanded || reply != null)
                TextButton.icon(
                  onPressed: expanded ? reply : open,
                  icon: Icon(
                    Icons.chat_bubble_outline_rounded,
                    size: 17,
                    color: scheme.primary,
                  ),
                  label: Text(
                    expanded
                        ? '回复'
                        : replyCount > 0
                        ? '$replyCount 条回复'
                        : '查看讨论',
                  ),
                ),
              if (quote != null && body.trim().isNotEmpty)
                IconButton(
                  tooltip: '引用回复',
                  onPressed: quote,
                  icon: const Icon(Icons.format_quote_rounded, size: 19),
                ),
              if (post.kind == 'comment' &&
                  post.siteUrl.contains('/forum/thread/'))
                IconButton(
                  tooltip: '分享此楼层',
                  icon: const Icon(Icons.link_rounded, size: 18),
                  onPressed: () => shareAniList(
                    context,
                    controller,
                    title: '${post.author?.name ?? "AniList"} 的评论',
                    subject: '评论',
                    url: post.siteUrl,
                  ),
                ),
              if (post.isLocked) const NouveauFactPill(label: '已锁定'),
              ?subscription,
              if (post.isPrivate) const NouveauFactPill(label: '私密留言'),
              if (root && !post.isPrivate)
                IconButton(
                  tooltip: '分享',
                  icon: const Icon(Icons.share_outlined, size: 18),
                  onPressed: () => shareAniList(
                    context,
                    controller,
                    title: post.subject.isNotEmpty
                        ? post.subject
                        : '${post.author?.name ?? 'AniList'} 的动态',
                    url: post.siteUrl,
                    subject: post.isThread ? '讨论' : '动态',
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Reaction extends StatelessWidget {
  const _Reaction({required this.controller, required this.post});
  final AppController controller;
  final AniListActivityItem post;

  Future<void> _toggle(BuildContext context) async {
    if (!await requireAniListAccount(context, controller) || !context.mounted) {
      return;
    }
    try {
      await controller.aniListSession.toggleLike(controller.anilistToken, post);
    } catch (e) {
      if (context.mounted) aniListToast(context, aniListError(e));
    }
  }

  void _likes(BuildContext context) => pushAniListPage(
    context,
    AniListPageScaffold(
      title: '点赞用户',
      child: AniListPagedView<AniListRef>(
        requestKey: (post.likeType, post.id),
        columns: true,
        emptyLabel: '暂时没有点赞',
        load: (page) => controller.anilist.fetchLikes(
          id: post.id,
          type: post.likeType,
          page: page,
          token: controller.anilistToken,
        ),
        itemBuilder: (context, user) =>
            AniListCreditCard(controller: controller, primary: user),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final session = controller.aniListSession;
    return ListenableBuilder(
      listenable: session,
      builder: (context, _) {
        final reaction = session.reaction(post);
        final busy = session.isBusy((post.likeType, post.id));
        final scheme = context.nouveau.scheme;
        final selected = reaction.isLiked && controller.isAniListAuthenticated;
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              tooltip: selected ? '取消点赞' : '点赞',
              onPressed: busy ? null : () => _toggle(context),
              icon: busy
                  ? const SizedBox.square(
                      dimension: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Icon(
                      selected
                          ? Icons.favorite_rounded
                          : Icons.favorite_border_rounded,
                      size: 19,
                      color: selected ? scheme.error : scheme.primary,
                    ),
            ),
            if (reaction.likeCount > 0)
              Tooltip(
                message: '查看点赞用户',
                child: PrismPress(
                  onTap: () => _likes(context),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(2, 10, 10, 10),
                    child: Text(
                      aniListCount(reaction.likeCount),
                      style: Theme.of(
                        context,
                      ).textTheme.labelMedium?.copyWith(color: scheme.primary),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}
