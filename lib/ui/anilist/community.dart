import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/data/anilist/anilist_client.dart'
    show AniListMessageDeliveryUnconfirmed;
import 'package:shiori/data/anilist/anilist_markup.dart';
import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/l10n/localized_error.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/widgets/anilist_sheets.dart';

import 'cast.dart';
import 'catalog.dart';
import 'common.dart';
import 'detail_widgets.dart';
import 'editor_tools.dart';
import 'navigation.dart';
import 'package:shiori/ui/widgets/shiori_toast.dart';
import 'rich_text.dart';

part 'compose.dart';
part 'discussion.dart';
part 'episode_comments.dart';
part 'messages.dart';
part 'own_content.dart';
part 'reviews.dart';
part 'threads.dart';

class AniListFeed extends StatefulWidget {
  const AniListFeed({
    super.key,
    required this.controller,
    this.mediaId,
    this.userId,
    this.day,
    this.bottom = 32,
    this.refresh = 0,
  });
  final AppController controller;
  final int? mediaId;
  final int? userId;

  /// UTC day selected in a user's activity calendar.
  final DateTime? day;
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
  Object? _mailbox;

  Future<void> _compose() async {
    final epoch = controller.aniListSession.epoch;
    if (!await requireAniListAccount(context, controller) ||
        !mounted ||
        epoch != controller.aniListSession.epoch ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    final posted = await showAniListPostActivitySheet(
      context,
      controller,
      defaultText: '',
    );
    if (posted == true && mounted && epoch == controller.aniListSession.epoch) {
      setState(() => _filter = 'personal');
      if (ModalRoute.of(context)?.isCurrent != true) return;
      showSuccessToast(
        context,
        context.tr('已发布到 AniList 公开动态', 'Posted publicly on AniList'),
      );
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
          final signedIn = controller.isAniListAuthenticated;
          final viewer = signedIn ? controller.anilistUser?.id : null;
          final own =
              viewer != null && (!individual || widget.userId == viewer);
          final mailbox = (controller, session.epoch, widget.userId);
          final mailTabs = {
            if (widget.day == null && (individual || own)) ...{
              'messages': own
                  ? context.tr('收到的留言', 'Inbox')
                  : context.tr('公开留言', 'Public messages'),
              if (own) 'sent': context.tr('已发送', 'Sent'),
            },
          };
          final options = <String, String>{
            if (individual) ...{
              'user': context.tr('全部动态', 'All activity'),
              'text': context.tr('文字动态', 'Text posts'),
              ...mailTabs,
              'anime': context.tr('动画动态', 'Anime updates'),
              'manga': context.tr('漫画动态', 'Manga updates'),
            } else if (media) ...{
              'global': context.tr('作品动态', 'List updates'),
              'threads': context.tr('讨论串', 'Threads'),
            } else ...{
              if (controller.anilistUser != null)
                'personal': context.tr('个人动态', 'Activity'),
              if (controller.isAniListAuthenticated)
                'following': context.tr('关注', 'Following'),
              ...mailTabs,
              'global': context.tr('全站广场', 'Global'),
              'text': context.tr('文字动态', 'Text posts'),
              'threads': context.tr('讨论串', 'Threads'),
              'reviews': context.tr('长评', 'Reviews'),
              'recommendations': context.tr('推荐', 'Recommendations'),
            },
          };
          final mail = _filter == 'messages' || _filter == 'sent';
          final filter =
              options.containsKey(_filter) && (!mail || mailbox == _mailbox)
              ? _filter
              : options.keys.first;
          final messages = filter == 'messages' || filter == 'sent';
          final userId = individual
              ? widget.userId
              : filter == 'personal' || messages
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
                    onChanged: (v) => setState(() {
                      _filter = v;
                      _mailbox = mailbox;
                    }),
                  ),
                ),
                if (!individual &&
                    !media &&
                    !messages &&
                    filter != 'reviews' &&
                    filter != 'recommendations' &&
                    filter != 'threads')
                  IconButton(
                    tooltip: context.tr('发布公开动态', 'New public post'),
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
                        skeleton: const AniListSkeleton.post(),
                        requestKey: (
                          controller,
                          session.epoch,
                          userId,
                          widget.mediaId,
                          widget.day,
                          filter,
                          session.feedRevision,
                          widget.refresh,
                        ),
                        bottom: widget.bottom,
                        emptyLabel: messages
                            ? context.tr('暂无留言', 'No messages yet')
                            : context.tr('暂无公开动态', 'No public activity yet'),
                        load: (page) => controller.aniListSession.refreshFrom(
                          messages
                              ? controller.anilist.fetchMessages(
                                  userId: userId!,
                                  viewerId: viewer,
                                  sent: filter == 'sent',
                                  page: page,
                                  token: token,
                                )
                              : controller.anilist.fetchActivities(
                                  mediaId: widget.mediaId,
                                  userId: userId,
                                  textOnly: filter == 'text',
                                  listKind: switch (filter) {
                                    'anime' => AniListKind.anime,
                                    'manga' => AniListKind.manga,
                                    _ => null,
                                  },
                                  day: widget.day,
                                  following: filter == 'following',
                                  page: page,
                                  token: token,
                                ),
                        ),
                        itemBuilder: (context, post) => _PostCard(
                          controller: controller,
                          post: post,
                          showPin: widget.day == null,
                        ),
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
                    user?.name ?? context.tr('匿名用户', 'Anonymous'),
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
              message: aniListTime(context, createdAt, dateOnly: true),
              child: Text(
                aniListTime(context, createdAt),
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
    this.showPin = true,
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
  final bool showPin;
  final VoidCallback? reply;
  final VoidCallback? quote;
  final AniListRef? parent;
  final bool highlighted;
  final Widget? subscription;
  final AniListActivityItem? discussion;
  final String? editedBody;
  final ValueChanged<String?>? onContentChanged;

  Future<void> _share(BuildContext context) async {
    if (post.isPrivate) return;
    if (post.kind == 'message') {
      // A cached public message may have been made private or removed.
      final epoch = controller.aniListSession.epoch;
      try {
        final latest = await controller.anilist.fetchActivity(
          post.id,
          token: controller.anilistToken,
          fresh: true,
        );
        if (!context.mounted ||
            epoch != controller.aniListSession.epoch ||
            ModalRoute.of(context)?.isCurrent != true) {
          return;
        }
        if (latest.kind != 'message' ||
            latest.isPrivate ||
            latest.author?.id != post.author?.id ||
            latest.recipient?.id != post.recipient?.id) {
          showErrorToast(
            context,
            context.tr(
              '这条留言已变更，无法分享',
              'This message changed and cannot be shared.',
            ),
          );
          return;
        }
      } catch (e) {
        if (context.mounted &&
            epoch == controller.aniListSession.epoch &&
            ModalRoute.of(context)?.isCurrent == true) {
          showErrorToast(context, aniListError(context, e));
        }
        return;
      }
    }
    await shareAniList(
      context,
      controller,
      title: post.subject.isNotEmpty
          ? post.subject
          : (context.isChinese
                ? '${post.author?.name ?? 'AniList'} 的动态'
                : 'Post by ${post.author?.name ?? 'AniList'}'),
      url: post.kind == 'message'
          ? 'https://anilist.co/activity/${post.id}'
          : post.siteUrl,
      subject: post.isThread
          ? context.tr('讨论', 'Discussion')
          : context.tr('动态', 'Activity'),
    );
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = context.nouveau.scheme;
    final root = post.kind != 'reply' && post.kind != 'comment';
    final body = editedBody ?? post.summaryFor(chinese: context.isChinese);
    final canManage =
        (root || reply != null) &&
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
          if (post.kind == 'message') ...[
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                NouveauFactPill(
                  label: post.isPrivate
                      ? context.tr('私密留言', 'Private message')
                      : context.tr('公开留言', 'Public message'),
                ),
                if (post.recipient case final recipient?)
                  PrismPress(
                    onTap: () => openAniListRef(context, controller, recipient),
                    child: Text(
                      context.isChinese
                          ? '给 @${recipient.name}'
                          : 'To @${recipient.name}',
                      style: text.labelMedium?.copyWith(color: scheme.primary),
                    ),
                  ),
              ],
            ),
          ],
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
                      (context.isChinese
                          ? '回复 @${author.name}'
                          : 'Reply to @${author.name}'),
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
                        _forumCategories(context)[entry.key.toString()] ??
                        entry.value,
                    onTap: () => openAniListUrl(
                      context,
                      controller,
                      '/forum/recent?category=${entry.key}',
                    ),
                  ),
                if (post.viewCount > 0)
                  Text(
                    (context.isChinese
                        ? '${aniListCount(context, post.viewCount)} 次浏览'
                        : '${aniListCount(context, post.viewCount)} views'),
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
              caption: post.summaryFor(chinese: context.isChinese),
            ),
          ] else if (body.isNotEmpty) ...[
            const SizedBox(height: 10),
            AniListRichText(
              controller: controller,
              source: body,
              preview: !expanded,
              privateMessage: post.isPrivate || discussion?.isPrivate == true,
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
                        ? context.tr('回复', 'Reply')
                        : replyCount > 0
                        ? (context.isChinese
                              ? '$replyCount 条回复'
                              : '$replyCount ${replyCount == 1 ? "reply" : "replies"}')
                        : context.tr('查看讨论', 'View thread'),
                  ),
                ),
              if (quote != null && body.trim().isNotEmpty)
                IconButton(
                  tooltip: context.tr('引用回复', 'Quote'),
                  onPressed: quote,
                  icon: const Icon(Icons.format_quote_rounded, size: 19),
                ),
              if (post.kind == 'comment' &&
                  post.siteUrl.contains('/forum/thread/'))
                IconButton(
                  tooltip: context.tr('分享此楼层', 'Share comment'),
                  icon: const Icon(Icons.link_rounded, size: 18),
                  onPressed: () => shareAniList(
                    context,
                    controller,
                    title: (context.isChinese
                        ? '${post.author?.name ?? "AniList"} 的评论'
                        : 'Comment by ${post.author?.name ?? "AniList"}'),
                    subject: context.tr('评论', 'Comment'),
                    url: post.siteUrl,
                  ),
                ),
              if (post.isLocked)
                NouveauFactPill(label: context.tr('已锁定', 'Locked')),
              ?subscription,
              if (showPin &&
                  post.canPin(controller.anilistUser?.id) &&
                  controller.isAniListAuthenticated)
                _PinActivityButton(
                  key: ValueKey((controller.aniListSession.epoch, post.id)),
                  controller: controller,
                  post: post,
                )
              else if (showPin && post.isPinned)
                NouveauFactPill(label: context.tr('已置顶', 'Pinned')),
              if (root && !post.isPrivate)
                IconButton(
                  tooltip: context.tr('分享', 'Share'),
                  icon: const Icon(Icons.share_outlined, size: 18),
                  onPressed: () => _share(context),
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

  Future<void> _toggle(BuildContext context, int epoch, bool selected) async {
    final session = controller.aniListSession;
    // A second tap may still target the previous viewer or heart before repaint.
    if (!await requireAniListAccount(context, controller) ||
        !context.mounted ||
        epoch != session.epoch ||
        session.isBusy((post.likeType, post.id)) ||
        session.reaction(post).isLiked != selected) {
      return;
    }
    try {
      await session.toggleLike(controller.anilistToken, post);
      if (context.mounted &&
          epoch == session.epoch &&
          ModalRoute.of(context)?.isCurrent == true) {
        final liked = session.reaction(post).isLiked;
        showSuccessToast(
          context,
          liked
              ? context.tr('已点赞', 'Liked')
              : context.tr('已取消点赞', 'Like removed'),
          icon: liked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
        );
      }
    } catch (e) {
      if (context.mounted && epoch == session.epoch) {
        showErrorToast(context, aniListError(context, e));
      }
    }
  }

  void _likes(BuildContext context) {
    final session = controller.aniListSession;
    final epoch = session.epoch;
    final token = controller.anilistToken;
    pushAniListPage(
      context,
      AniListPageScaffold(
        title: context.tr('点赞用户', 'Likes'),
        child: ListenableBuilder(
          listenable: session,
          builder: (context, list) => epoch == session.epoch
              ? list!
              : NouveauCrestEmptyState(
                  title: context.tr(
                    '账号已变更，请重新打开',
                    'Your account changed. Reopen this page.',
                  ),
                ),
          child: AniListPagedView<AniListRef>(
            requestKey: (post.likeType, post.id),
            columns: true,
            emptyLabel: context.tr('暂时没有点赞', 'No likes yet'),
            load: (page) => controller.anilist.fetchLikes(
              id: post.id,
              type: post.likeType,
              page: page,
              token: token,
            ),
            itemBuilder: (context, user) =>
                AniListCreditCard(controller: controller, primary: user),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final session = controller.aniListSession;
    return ListenableBuilder(
      listenable: session,
      builder: (context, _) {
        final epoch = session.epoch;
        final reaction = session.reaction(post);
        final busy = session.isBusy((post.likeType, post.id));
        final scheme = context.nouveau.scheme;
        final selected = reaction.isLiked && controller.isAniListAuthenticated;
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              tooltip: selected
                  ? context.tr('取消点赞', 'Unlike')
                  : context.tr('点赞', 'Like'),
              onPressed: busy ? null : () => _toggle(context, epoch, selected),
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
                message: context.tr('查看点赞用户', 'View likes'),
                child: PrismPress(
                  onTap: () => _likes(context),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(2, 10, 10, 10),
                    child: Text(
                      aniListCount(context, reaction.likeCount),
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
