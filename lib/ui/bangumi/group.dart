part of 'community.dart';

Widget _webFallback(
  BuildContext context,
  String url,
  Object? error, [
  VoidCallback? retry,
]) => Padding(
  padding: bgmPadding(context, top: 8, bottom: 0),
  child: Column(
    children: [
      BgmMessage(
        error == null
            ? context.tr('暂时没有可显示的公开内容', 'No public activity to show.')
            : bgmError(context, error),
        retry: retry,
      ),
      NouveauButton(
        variant: NouveauButtonVariant.text,
        icon: const Icon(Icons.open_in_new_rounded, size: 18),
        label: Text(context.tr('前往 Bangumi 查看', 'View on Bangumi')),
        onPressed: () => ShioriShare.openWithFeedback(context, url),
      ),
    ],
  ),
);

const _allGroups = 'https://bgm.tv/group/all';

class BgmGroupsPage extends StatefulWidget {
  const BgmGroupsPage({super.key, required this.controller});
  final AppController controller;
  @override
  State<BgmGroupsPage> createState() => _GroupsPageState();
}

class _GroupsPageState extends State<BgmGroupsPage> {
  String _sort = 'updated';
  @override
  Widget build(BuildContext context) => BgmScaffold(
    title: context.tr('公开小组', 'Public groups'),
    actions: const [BgmWebAction(_allGroups)],
    child: BgmGroupList(
      controller: widget.controller,
      sort: _sort,
      before: [
        NouveauTabs<String>.segmented(
          padding: bgmPadding(context, top: 8, bottom: 8),
          options: {
            'updated': context.tr('最近活跃', 'Active'),
            'members': context.tr('成员最多', 'Most members'),
            'topics': context.tr('话题最多', 'Most topics'),
            'created': context.tr('新建小组', 'Newest'),
          },
          selected: _sort,
          onSelect: (v) => setState(() => _sort = v),
        ),
      ],
    ),
  );
}

class BgmGroupList extends StatelessWidget {
  const BgmGroupList({
    super.key,
    required this.controller,
    required this.before,
    this.user,
    this.sort = 'updated',
  });
  final AppController controller;
  final BangumiUser? user;
  final String sort;
  final List<Widget> before;

  @override
  Widget build(BuildContext context) {
    final url = user == null ? _allGroups : '${user!.siteUrl}/groups';
    return BgmPaged<BangumiGroup>(
      identity: (user?.id, sort),
      request: (offset) => controller.bangumi.client.groups(
        user: user,
        sort: sort,
        offset: offset,
      ),
      before: [
        ...before,
        if (user != null)
          Padding(
            padding: bgmPadding(context, top: 0, bottom: 4),
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: NouveauButton(
                variant: NouveauButtonVariant.text,
                icon: const Icon(Icons.explore_outlined, size: 18),
                label: Text(context.tr('浏览公开小组', 'Explore public groups')),
                onPressed: () => pushBgm<void>(
                  context,
                  BgmGroupsPage(controller: controller),
                ),
              ),
            ),
          ),
      ],
      loading: const BgmDiscussionSkeleton(compact: true),
      empty: _webFallback(context, url, null),
      failure: (error, retry) => _webFallback(context, url, error, retry),
      itemKey: (group) => group.id,
      sliver: (groups) => SliverPadding(
        padding: bgmPadding(context, top: 0, bottom: 0),
        sliver: SliverList.separated(
          itemCount: groups.length,
          separatorBuilder: (_, _) => const NouveauDivider(),
          itemBuilder: (_, i) => _GroupRow(controller, groups[i]),
        ),
      ),
    );
  }
}

class _GroupRow extends StatelessWidget {
  const _GroupRow(this.controller, this.group, {this.header = false});
  final AppController controller;
  final BangumiGroup group;
  final bool header;
  @override
  Widget build(BuildContext context) => NouveauListTile(
    contentPadding: EdgeInsets.zero,
    leading: BgmFace(url: group.iconUrl),
    title: _protectedTitle(group.title)
        ? BgmBody(group.title, preview: true)
        : Text(
            group.title,
            maxLines: header ? null : 2,
            overflow: header ? null : TextOverflow.ellipsis,
          ),
    subtitle: Text(
      [
        context.tr('${group.members} 名成员', '${group.members} members'),
        if (header) context.tr('${group.topics} 个话题', '${group.topics} topics'),
      ].join(' · '),
    ),
    trailing: header ? null : const Icon(Icons.chevron_right_rounded),
    onTap: header
        ? null
        : () => pushBgm<void>(
            context,
            BgmGroupPage(controller: controller, name: group.name),
          ),
  );
}

class BgmGroupPage extends StatefulWidget {
  const BgmGroupPage({super.key, required this.controller, required this.name});
  final AppController controller;
  final String name;
  @override
  State<BgmGroupPage> createState() => _GroupPageState();
}

class _GroupPageState extends State<BgmGroupPage> {
  BangumiGroup? _group;
  int? _parentId;
  int _request = 0;

  // List responses have no content rating. Check the parent before asking
  // for titles, even on pull-to-refresh or pagination.
  Future<BangumiPage<BangumiPost>> _load(int offset) async {
    final n = ++_request;
    final service = widget.controller.bangumi.client;
    try {
      final group = await service.group(widget.name);
      if (!mounted || n != _request) return const BangumiPage();
      if (offset != 0 && _parentId != group.id) {
        throw BangumiError(
          '小组已变更，请刷新',
          'The group changed. Refresh to continue.',
        );
      }
      setState(() {
        _group = group;
        _parentId = group.id;
      });
      return await service.groupTopics(group, offset: offset);
    } catch (_) {
      if (mounted && n == _request) setState(() => _group = null);
      rethrow;
    }
  }

  @override
  Widget build(BuildContext context) {
    final group = _group?.name == widget.name ? _group : null;
    final url = BangumiGroup.validName(widget.name)
        ? 'https://bgm.tv/group/${widget.name}'
        : _allGroups;
    return BgmScaffold(
      title: group == null || _protectedTitle(group.title)
          ? context.tr('小组', 'Group')
          : group.title,
      url: url,
      actions: [BgmWebAction(url)],
      child: BgmPaged<BangumiPost>(
        identity: widget.name,
        request: _load,
        itemKey: (item) => item.id,
        loading: const BgmDiscussionSkeleton(compact: true),
        failure: (error, retry) => _webFallback(context, url, error, retry),
        empty: _webFallback(context, url, null),
        before: [
          if (group != null)
            Padding(
              padding: bgmPadding(context, top: 8, bottom: 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _GroupRow(widget.controller, group, header: true),
                  if (group.description.isNotEmpty)
                    BgmBody(group.description, controller: widget.controller),
                  BgmLabel(context.tr('小组话题', 'Group topics')),
                ],
              ),
            ),
        ],
        sliver: (items) => group == null
            ? const SliverToBoxAdapter()
            : BgmPostList(
                controller: widget.controller,
                items: items,
                isReview: false,
              ),
      ),
    );
  }
}

class BgmGroupTopicPage extends StatelessWidget {
  const BgmGroupTopicPage({
    super.key,
    required this.controller,
    required this.id,
    this.highlightPostId,
  });
  final AppController controller;
  final int id;
  final int? highlightPostId;
  @override
  Widget build(BuildContext context) => _Discussion(
    key: ValueKey(id),
    controller: controller,
    url: 'https://bgm.tv/group/topic/$id',
    title: context.tr('小组话题', 'Group topic'),
    publicOnly: true,
    highlightPostId: highlightPostId,
    load: () async {
      final post = await controller.bangumi.client.groupTopic(id);
      return (post: post, replies: post.children);
    },
  );
}
