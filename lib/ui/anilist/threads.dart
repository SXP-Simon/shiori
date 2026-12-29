part of 'community.dart';

Map<String, String> _forumCategories(BuildContext context) => {
  '': context.tr('全部分类', 'All categories'),
  '7': context.tr('综合', 'General'),
  '1': context.tr('动画', 'Anime'),
  '2': context.tr('漫画', 'Manga'),
  '5': context.tr('新作讨论', 'New releases'),
  '13': context.tr('站务公告', 'Announcements'),
  '19': context.tr('活动', 'Events'),
  '8': context.tr('新闻', 'News'),
  '9': context.tr('音乐', 'Music'),
  '10': context.tr('游戏', 'Gaming'),
  '4': context.tr('视觉小说', 'Visual novels'),
  '3': context.tr('轻小说', 'Light novels'),
  '16': context.tr('论坛游戏', 'Forum games'),
  '15': context.tr('推荐', 'Recommendations'),
  '11': context.tr('意见反馈', 'Feedback'),
  '12': context.tr('问题报告', 'Bug reports'),
  '18': context.tr('AniList 应用', 'AniList apps'),
};

class AniListThreads extends StatefulWidget {
  const AniListThreads({
    super.key,
    required this.controller,
    this.mediaId,
    this.bottom = 32,
    this.refresh = 0,
    this.initialCategory = '',
    this.initialSearch = '',
    this.newest = false,
  });
  final AppController controller;
  final int? mediaId;
  final int refresh;
  final double bottom;
  final String initialCategory;
  final String initialSearch;
  final bool newest;
  @override
  State<AniListThreads> createState() => _AniListThreadsState();
}

class _AniListThreadsState extends State<AniListThreads> {
  late String _category =
      _forumCategories(context).containsKey(widget.initialCategory)
      ? widget.initialCategory
      : '';
  late String _sort = widget.newest ? 'ID_DESC' : 'REPLIED_AT_DESC';
  late String _search = widget.initialSearch;
  late final _input = TextEditingController(text: _search);
  Timer? _debounce;
  @override
  void dispose() {
    _debounce?.cancel();
    _input.dispose();
    super.dispose();
  }

  Future<void> _compose() async {
    final controller = widget.controller;
    final epoch = controller.aniListSession.epoch;
    bool active() =>
        mounted &&
        controller.aniListSession.epoch == epoch &&
        ModalRoute.of(context)?.isCurrent == true;
    if (!await requireAniListAccount(context, controller) ||
        !mounted ||
        !active()) {
      return;
    }
    final mediaId = widget.mediaId;
    final category = _category;
    final id = await Navigator.of(context).push<int>(
      MaterialPageRoute(
        builder: (_) => _CommunityEditor(
          controller: controller,
          epoch: epoch,
          category: category,
          threadMediaId: mediaId,
        ),
      ),
    );
    if (id != null && mounted && active()) {
      await pushAniListPage(
        context,
        AniListDiscussionScreen(controller: controller, id: id, thread: true),
      );
    }
  }

  void _commit(String value) {
    _debounce?.cancel();
    if (value.trim() != _search) setState(() => _search = value.trim());
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    return ListenableBuilder(
      listenable: controller.aniListSession,
      builder: (context, _) => LayoutBuilder(
        builder: (context, box) {
          final inset = aniListInset(box.maxWidth);
          final subscribed =
              _sort == 'subscribed' && controller.isAniListAuthenticated;
          final sort = _sort == 'subscribed' ? 'REPLIED_AT_DESC' : _sort;
          return Column(
            children: [
              if (box.maxHeight > 88)
                Padding(
                  padding: EdgeInsets.fromLTRB(inset, 0, inset, 8),
                  child: NouveauSearchBar(
                    controller: _input,
                    hintText: context.tr('搜索讨论串', 'Search threads'),
                    onChanged: (value) {
                      _debounce?.cancel();
                      _debounce = Timer(
                        const Duration(milliseconds: 420),
                        () => _commit(value),
                      );
                    },
                    onClear: () => _commit(''),
                    onSubmitted: _commit,
                  ),
                ),
              Expanded(
                child: AniListPagedView<AniListActivityItem>(
                  skeleton: const AniListSkeleton.post(),
                  requestKey: (
                    controller.aniListSession.epoch,
                    controller.aniListSession.threadRevision,
                    widget.mediaId,
                    widget.refresh,
                    _category,
                    sort,
                    subscribed,
                    _search,
                  ),
                  bottom: widget.bottom,
                  emptyLabel: context.tr('没有匹配的讨论串', 'No matching threads'),
                  header: Padding(
                    padding: EdgeInsets.fromLTRB(inset, 0, inset, 10),
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        NouveauOptionPicker<String>(
                          title: context.tr('主题排序', 'Sort threads'),
                          icon: Icons.sort_rounded,
                          options: {
                            'REPLIED_AT_DESC': context.tr(
                              '最近活跃',
                              'Last active',
                            ),
                            'ID_DESC': context.tr('最新主题', 'Newest threads'),
                            'REPLY_COUNT_DESC': context.tr(
                              '回复最多',
                              'Most replies',
                            ),
                            'VIEW_COUNT_DESC': context.tr('浏览最多', 'Most views'),
                            if (controller.isAniListAuthenticated)
                              'subscribed': context.tr('已订阅', 'Subscribed'),
                          },
                          selected: subscribed ? _sort : sort,
                          onSelect: (v) => setState(() => _sort = v),
                        ),
                        NouveauOptionPicker<String>(
                          title: context.tr('讨论分类', 'Category'),
                          icon: Icons.category_outlined,
                          options: _forumCategories(context),
                          selected: _category,
                          onSelect: (v) => setState(() => _category = v),
                        ),
                        NouveauTheaterRoutePill(
                          label: context.tr('发起讨论', 'New thread'),
                          icon: Icons.add_comment_outlined,
                          onTap: _compose,
                        ),
                      ],
                    ),
                  ),
                  load: (page) => controller.aniListSession.refreshFrom(
                    controller.anilist.fetchThreads(
                      page: page,
                      mediaId: widget.mediaId,
                      token: controller.anilistToken,
                      categoryId: int.tryParse(_category),
                      search: _search,
                      sort: sort,
                      subscribed: subscribed,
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
