import 'package:flutter/material.dart';
import 'package:shiori/core/share/shiori_share.dart';
import 'package:shiori/data/bangumi_bridge.dart' show BangumiLink;
import 'package:shiori/l10n/localized_error.dart';
import 'package:shiori/ui/bangumi/account.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/state/bangumi_session.dart';
import 'package:shiori/ui/bangumi/common.dart';
import 'package:shiori/ui/bangumi/community.dart';
import 'package:shiori/ui/bangumi/navigation.dart';
import 'package:shiori/ui/bangumi/people.dart';
import 'package:shiori/ui/bangumi/tracking.dart';
import 'package:shiori/ui/widgets/shiori_toast.dart';
import 'package:shiori_ui/shiori_ui.dart';

part 'profile_indexes.dart';

String _count(String label, int? value) =>
    value == null ? label : '$label $value';
const _types = [2, 1, 3, 4, 6];

enum _Page { collection, timeline, favorites, indexes, blogs, friends, groups }

class BgmUserPage extends StatefulWidget {
  const BgmUserPage({
    super.key,
    required this.controller,
    required this.username,
    this.initialSection = '',
  });
  final AppController controller;
  final String username;
  final String initialSection;
  @override
  State<BgmUserPage> createState() => _UserPageState();
}

class _UserPageState extends State<BgmUserPage> {
  AppController get app => widget.controller;
  _Page _page = _Page.collection;
  int _type = 2, _indexVersion = 0;
  BangumiStatus? _status;
  bool _characters = true, _saved = false, _followers = false;

  @override
  void initState() {
    super.initState();
    switch (widget.initialSection.toLowerCase()) {
      case 'timeline':
        _page = _Page.timeline;
      case 'mono':
        _page = _Page.favorites;
      case 'index':
        _page = _Page.indexes;
      case 'blog':
        _page = _Page.blogs;
      case 'friends':
        _page = _Page.friends;
      case 'groups':
        _page = _Page.groups;
      case 'book':
        _page = _Page.collection;
        _type = 1;
      case 'anime':
        _page = _Page.collection;
        _type = 2;
      case 'music':
        _page = _Page.collection;
        _type = 3;
      case 'game':
        _page = _Page.collection;
        _type = 4;
      case 'real':
        _page = _Page.collection;
        _type = 6;
    }
  }

  @override
  Widget build(BuildContext context) {
    final username = widget.username;
    final profile = 'https://bgm.tv/user/${Uri.encodeComponent(username)}';
    final url = switch (_page) {
      _Page.timeline => '$profile/timeline',
      _Page.groups => '$profile/groups',
      _ => profile,
    };
    return BgmScaffold(
      title: '@$username',
      url: url,
      actions: [BgmWebAction(url)],
      child: BgmRead<BangumiProfile>(
        identity: (username, _indexVersion),
        load: () => app.bangumi.client.profile(username),
        placeholder: const _ProfileLoading(),
        onError: (e, retry) => SingleChildScrollView(
          padding: bgmPadding(context),
          child: BgmMessage(bgmError(context, e), retry: retry),
        ),
        builder: _content,
      ),
    );
  }

  Widget _content(BangumiProfile profile) {
    final user = profile.user;
    final api = app.bangumi.client;
    final tabsPadding = bgmPadding(context, top: 6, bottom: 6);
    final statuses = profile.counts[_type];
    final header = <Widget>[
      _Header(profile: profile),
      BgmUnderlineTabs<_Page>(
        padding: EdgeInsets.symmetric(
          horizontal: bgmInset(context) > 10 ? bgmInset(context) - 10 : 6,
        ),
        selected: _page,
        options: {
          _Page.collection: context.tr('收藏', 'Collection'),
          _Page.timeline: context.tr('时间胶囊', 'Timeline'),
          _Page.favorites: context.tr('人物与角色', 'Favorites'),
          _Page.indexes: context.tr('目录', 'Indexes'),
          _Page.blogs: _count(context.tr('日志', 'Blog'), profile.blogCount),
          _Page.friends: context.tr('好友', 'Friends'),
          _Page.groups: context.tr('小组', 'Groups'),
        },
        onSelect: (v) => setState(() => _page = v),
      ),
      switch (_page) {
        _Page.collection => BgmStrip(
          padding: tabsPadding,
          children: [
            BgmSelectPill<int>(
              options: {
                for (final type in _types)
                  type: _count(bgmType(context, type), profile.total(type)),
              },
              selected: _type,
              highlighted: _type != 2,
              onSelect: (v) => setState(() {
                _type = v;
                _status = null;
              }),
            ),
            Container(width: 1, height: 16, color: context.nouveau.hairline),
            NouveauSelectablePill(
              label: context.tr('全部', 'All'),
              selected: (_status?.code ?? 0) == 0,
              onTap: () => setState(() => _status = null),
            ),
            for (final state in BangumiStatus.values)
              NouveauSelectablePill(
                label: _count(
                  bangumiStatusLabel(context, state, type: _type),
                  statuses?[state],
                ),
                selected: _status == state,
                onTap: () => setState(() => _status = state),
              ),
          ],
        ),
        _Page.favorites => BgmTabs<bool>(
          padding: tabsPadding,
          selected: _characters,
          options: {
            true: _count(
              context.tr('角色', 'Characters'),
              profile.characterCount,
            ),
            false: _count(context.tr('人物', 'People'), profile.personCount),
          },
          onSelect: (v) => setState(() => _characters = v),
        ),
        _Page.indexes => BgmTabs<bool>(
          padding: tabsPadding,
          selected: _saved,
          options: {
            false: _count(context.tr('创建的目录', 'Created'), profile.indexCount),
            true: _count(context.tr('收藏的目录', 'Saved'), profile.savedCount),
          },
          onSelect: (v) => setState(() => _saved = v),
        ),
        _Page.friends => BgmTabs<bool>(
          padding: tabsPadding,
          selected: _followers,
          options: {
            false: _count(context.tr('好友', 'Friends'), profile.friendCount),
            true: context.tr('关注者', 'Followers'),
          },
          onSelect: (v) => setState(() => _followers = v),
        ),
        _Page.blogs ||
        _Page.groups ||
        _Page.timeline => const SizedBox(height: 4),
      },
      if (_page == _Page.indexes && !_saved)
        _CreateIndex(
          app: app,
          user: user,
          onCreated: (index) {
            if (!mounted) return;
            setState(() => _indexVersion++);
            pushBgm<void>(context, BgmIndexPage(controller: app, id: index.id));
          },
        ),
    ];
    return switch (_page) {
      _Page.timeline => BgmUserTimeline(
        key: ValueKey(user.id),
        controller: app,
        user: user,
        before: header,
      ),
      _Page.groups => BgmGroupList(controller: app, user: user, before: header),
      _Page.collection => BgmPaged<BangumiEntry>(
        before: header,
        identity: (user.id, _type, _status),
        request: (offset) => api.publicCollections(
          user.username,
          type: _type,
          status: _status,
          offset: offset,
        ),
        itemKey: (e) => e.subjectId,
        loading: const _SubjectLoading(),
        sliver: (items) => _rows(
          context,
          items,
          (e) => _SubjectCard(
            controller: app,
            subject: e.subject,
            comment: e.comment,
            entry: e,
          ),
        ),
      ),
      _Page.favorites => BgmPaged<BangumiPerson>(
        before: header,
        identity: (user.id, _characters),
        request: (offset) => api.favorites(
          user.username,
          isCharacter: _characters,
          offset: offset,
        ),
        loading: const BgmDiscussionSkeleton(compact: true),
        itemKey: (p) => p.id,
        sliver: (items) => BgmPeopleList(controller: app, items: items),
      ),
      _Page.blogs => BgmPaged<BangumiPost>(
        before: header,
        identity: user.id,
        request: (offset) => api.blogs(user, offset: offset),
        itemKey: (post) => post.id,
        loading: const BgmDiscussionSkeleton(),
        sliver: (items) =>
            BgmPostList(controller: app, items: items, isReview: true),
      ),
      _Page.indexes => BgmIndexList(
        controller: app,
        before: header,
        identity: (user.id, _saved, _indexVersion),
        savedBy: _saved ? user.id : null,
        onChanged: () {
          if (mounted) setState(() => _indexVersion++);
        },
        request: (offset) => api.indexes(user, saved: _saved, offset: offset),
      ),
      _Page.friends => BgmPaged<BangumiUser>(
        before: header,
        identity: (user.id, _followers),
        request: (offset) =>
            api.friends(user.username, followers: _followers, offset: offset),
        itemKey: (u) => u.id,
        loading: const BgmDiscussionSkeleton(compact: true),
        sliver: (items) => _rows(
          context,
          items,
          (person) => ListTile(
            leading: BgmFace(url: person.avatarUrl),
            contentPadding: EdgeInsets.zero,
            title: Text(
              person.displayName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Text(
              '@${person.username}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => openBgmUser(context, app, person.username),
          ),
        ),
      ),
    };
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.profile});
  final BangumiProfile profile;
  @override
  Widget build(BuildContext context) {
    final user = profile.user;
    final text = Theme.of(context).textTheme;
    final joined = bgmDate(profile.joinedAt);
    final details = [
      if (profile.location.isNotEmpty) profile.location,
      if (joined.isNotEmpty) context.tr('$joined 加入', 'Joined $joined'),
    ];
    return Padding(
      padding: bgmPadding(context, top: 10, bottom: 12),
      child: NouveauVineCard(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                BgmFace(url: user.avatarUrl, size: 64),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        user.displayName,
                        style: text.titleLarge,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        '@${user.username}',
                        style: text.labelLarge?.copyWith(
                          color: context.nouveau.accentInk,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (user.sign.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(
                user.sign,
                style: text.bodyMedium,
                maxLines: 4,
                overflow: TextOverflow.ellipsis,
              ),
            ],
            if (details.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text(
                details.join(' · '),
                style: text.labelMedium?.copyWith(
                  color: context.nouveau.scheme.onSurfaceVariant,
                ),
              ),
            ],
            if (profile.bio.isNotEmpty && profile.bio != user.sign)
              Material(
                type: MaterialType.transparency,
                child: ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  childrenPadding: EdgeInsets.zero,
                  shape: const Border(),
                  collapsedShape: const Border(),
                  title: Text(
                    context.tr('个人介绍', 'About'),
                    style: text.titleSmall,
                  ),
                  expandedAlignment: Alignment.centerLeft,
                  children: [
                    BgmBody(profile.bio, full: true, selectable: true),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _ProfileLoading extends StatelessWidget {
  const _ProfileLoading();
  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    child: Column(
      children: [
        Padding(
          padding: bgmPadding(context, top: 10, bottom: 14),
          child: const NouveauVineCard(
            padding: EdgeInsets.all(18),
            child: Column(
              children: [
                Row(
                  children: [
                    NouveauStreamingShimmer(width: 64, height: 64, radius: 32),
                    SizedBox(width: 14),
                    Expanded(child: NouveauParagraphSkeleton(lines: 2)),
                  ],
                ),
                SizedBox(height: 12),
                NouveauParagraphSkeleton(lines: 2),
              ],
            ),
          ),
        ),
        for (var i = 0; i < 3; i++)
          BgmStrip(
            padding: bgmPadding(context, top: 6, bottom: 6),
            children: List.generate(
              6,
              (j) => NouveauStreamingShimmer(
                width: (i + j).isEven ? 84 : 66,
                height: 32,
                radius: 16,
              ),
            ),
          ),
        const _SubjectLoading(),
      ],
    ),
  );
}

class _SubjectLoading extends StatelessWidget {
  const _SubjectLoading();
  @override
  Widget build(BuildContext context) => Padding(
    padding: bgmPadding(context, top: 8, bottom: 8),
    child: Column(
      children: [
        for (var i = 0; i < 5; i++)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: Row(
              children: [
                NouveauStreamingShimmer(width: 70, height: 100, radius: 11),
                SizedBox(width: 14),
                Expanded(child: NouveauParagraphSkeleton()),
              ],
            ),
          ),
      ],
    ),
  );
}

Widget _rows<T>(
  BuildContext context,
  List<T> items,
  Widget Function(T) build,
) => SliverPadding(
  padding: bgmPadding(context, top: 8, bottom: 0),
  sliver: SliverList.separated(
    itemCount: items.length,
    separatorBuilder: (_, _) => const Divider(height: 1),
    itemBuilder: (_, i) => build(items[i]),
  ),
);

class _SubjectCard extends StatelessWidget {
  const _SubjectCard({
    required this.controller,
    required this.subject,
    required this.comment,
    this.entry,
    this.trailing,
  });
  final AppController controller;
  final BangumiSubject subject;
  final String comment;
  final BangumiEntry? entry;
  final Widget? trailing;
  @override
  Widget build(BuildContext context) {
    final item = entry;
    final text = Theme.of(context).textTheme;
    final description = [
      if (item == null)
        bgmType(context, subject.type)
      else
        bangumiStatusLabel(context, item.status, type: subject.type),
      if (item != null && subject.type == 1)
        bangumiBookProgress(context, item),
      if (item != null && subject.type == 2 && item.progress > 0)
        context.tr(
          '标记进度 ${item.progress} 集',
          'Episode progress · ${item.progress}',
        ),
      if (item != null && item.rate > 0) '★ ${item.rate}',
    ];
    final details = [
      if (item != null && item.updatedAt > 0)
        bgmDate(item.updatedAt)
      else if (subject.year > 0)
        '${subject.year}',
      if (item != null) ...item.tags,
    ];
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => openBgmSubject(context, controller, subject),
            child: Row(
              children: [
                BgmFace(url: subject.coverUrl, poster: true, size: 70),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        bgmTitle(controller, subject),
                        style: text.titleMedium,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 6),
                      Text(
                        description.join(' · '),
                        style: text.labelLarge?.copyWith(
                          color: context.nouveau.accentInk,
                        ),
                      ),
                      if (details.isNotEmpty)
                        Text(
                          details.join(' · '),
                          style: text.bodySmall,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                    ],
                  ),
                ),
                trailing ?? const Icon(Icons.chevron_right_rounded, size: 18),
              ],
            ),
          ),
          if (comment.isNotEmpty) ...[
            const SizedBox(height: 10),
            BgmBody(comment),
          ],
        ],
      ),
    );
  }
}

class BgmIndexList extends StatelessWidget {
  const BgmIndexList({
    super.key,
    required this.controller,
    required this.identity,
    required this.request,
    this.before = const [],
    this.onSelect,
    this.onChanged,
    this.savedBy,
  });
  final ValueChanged<BangumiIndex>? onSelect;
  final VoidCallback? onChanged;
  final int? savedBy;
  final AppController controller;
  final Object identity;
  final Future<BangumiPage<BangumiIndex>> Function(int offset) request;
  final List<Widget> before;

  @override
  Widget build(BuildContext context) => BgmPaged<BangumiIndex>(
    before: before,
    identity: identity,
    request: request,
    itemKey: (item) => item.id,
    loading: const BgmDiscussionSkeleton(compact: true),
    sliver: (items) => _rows(
      context,
      items,
      (item) => ListTile(
        contentPadding: EdgeInsets.zero,
        leading: item.creator.avatarUrl.isEmpty
            ? const Icon(Icons.collections_bookmark_outlined)
            : BgmFace(url: item.creator.avatarUrl, size: 40),
        title: Text(item.title, maxLines: 3, overflow: TextOverflow.ellipsis),
        subtitle: Text(
          [
            if (item.creator.displayName.isNotEmpty) item.creator.displayName,
            context.tr('${item.total} 项', '${item.total} items'),
            if (item.updatedAt > 0) bgmDate(item.updatedAt),
          ].join(' · '),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: onSelect == null
            ? () async {
                final version = controller.bangumi.indexVersion;
                await pushBgm<void>(
                  context,
                  BgmIndexPage(
                    controller: controller,
                    id: item.id,
                    savedBy: savedBy,
                  ),
                );
                if (context.mounted &&
                    controller.bangumi.indexVersion != version) {
                  onChanged?.call();
                }
              }
            : () => onSelect!(item),
      ),
    ),
  );
}

class BgmIndexPage extends StatefulWidget {
  const BgmIndexPage({
    super.key,
    required this.controller,
    required this.id,
    this.savedBy,
  });
  final int? savedBy;
  final AppController controller;
  final int id;
  @override
  State<BgmIndexPage> createState() => _IndexState();
}

class _IndexState extends State<BgmIndexPage> {
  int? _type;
  int _revision = 0;
  BangumiIndex? _verified;

  Future<void> _change(
    BangumiIndex index,
    BangumiIndexAction action, [
    BangumiIndexItem? item,
  ]) async {
    final session = widget.controller.bangumi;
    final epoch = session.epoch;
    final version = session.indexVersion;
    if (!session.authenticated || !index.ownedBy(session.viewer)) return;
    final result = await _editIndex(
      context,
      widget.controller,
      action,
      index: index,
      item: item,
    );
    if (!mounted ||
        epoch != session.epoch ||
        result == null && version == session.indexVersion) {
      return;
    }
    setState(() {
      _verified = action == BangumiIndexAction.add ? null : result;
      _revision++;
    });
  }

  @override
  Widget build(BuildContext context) {
    final id = widget.id;
    final url = 'https://bgm.tv/index/$id';
    final app = widget.controller;
    final client = app.bangumi.client;
    final text = Theme.of(context).textTheme;
    return BgmScaffold(
      title: context.tr('目录', 'Index'),
      url: url,
      actions: [
        IconButton(
          tooltip: context.tr('刷新目录', 'Refresh index'),
          onPressed: () => setState(() {
            _verified = null;
            _revision++;
          }),
          icon: const Icon(Icons.refresh_rounded),
        ),
        BgmWebAction(url),
      ],
      child: BgmRead<BangumiIndex>(
        identity: (id, _revision),
        load: () =>
            _verified?.id == id ? Future.value(_verified!) : client.index(id),
        placeholder: const _ProfileLoading(),
        onError: (e, retry) => SingleChildScrollView(
          padding: bgmPadding(context),
          child: BgmMessage(bgmError(context, e), retry: retry),
        ),
        builder: (index) => BgmPaged<BangumiIndexItem>(
          identity: (id, _type, _revision),
          before: [
            Padding(
              padding: bgmPadding(context, top: 10, bottom: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(index.title, style: text.headlineSmall),
                  if (index.creator.username.isNotEmpty)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        icon: const Icon(Icons.person_outline_rounded),
                        onPressed: () =>
                            openBgmUser(context, app, index.creator.username),
                        label: Text(
                          index.creator.displayName,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  Text(
                    [
                      context.tr('${index.total} 项', '${index.total} items'),
                      context.tr(
                        '${index.collects} 人收藏',
                        '${index.collects} saves',
                      ),
                      if (index.updatedAt > 0) bgmDate(index.updatedAt),
                    ].join(' · '),
                    style: text.labelMedium,
                  ),
                  _IndexActions(
                    app: app,
                    index: index,
                    savedBy: widget.savedBy,
                    onEdit: (action) => _change(index, action),
                  ),
                  if (index.description.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    BgmBody(index.description),
                  ],
                ],
              ),
            ),
            BgmTabs<int>(
              padding: bgmPadding(context, top: 8, bottom: 6),
              selected: _type ?? 0,
              options: {
                0: context.tr('全部条目', 'All titles'),
                for (final type in _types) type: bgmType(context, type),
              },
              onSelect: (v) => setState(() => _type = v == 0 ? null : v),
            ),
          ],
          request: (offset) =>
              client.indexSubjects(id, type: _type, offset: offset),
          itemKey: (v) => v.subject.id,
          loading: const _SubjectLoading(),
          empty: Padding(
            padding: bgmPadding(context, bottom: 0),
            child: BgmMessage(
              context.tr(
                '没有匹配的条目，话题等其他内容可在 Bangumi 查看。',
                'No matching titles. Visit Bangumi for topics and other items.',
              ),
            ),
          ),
          sliver: (items) => _rows(
            context,
            items,
            (item) => _SubjectCard(
              controller: app,
              subject: item.subject,
              comment: item.comment,
              trailing: _IndexItemMenu(
                session: app.bangumi,
                index: index,
                onEdit: (action) => _change(index, action, item),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
