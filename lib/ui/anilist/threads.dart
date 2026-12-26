part of 'community.dart';

const _forumCategories = {
  '': '全部分类',
  '7': '综合',
  '1': '动画',
  '2': '漫画',
  '5': '新作讨论',
  '13': '站务公告',
  '19': '活动',
  '8': '新闻',
  '9': '音乐',
  '10': '游戏',
  '4': '视觉小说',
  '3': '轻小说',
  '16': '论坛游戏',
  '15': '推荐',
  '11': '意见反馈',
  '12': '问题报告',
  '18': 'AniList 应用',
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
  late String _category = _forumCategories.containsKey(widget.initialCategory)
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
    if (!await requireAniListAccount(context, controller) || !mounted) return;
    final id = await Navigator.of(context).push<int>(
      MaterialPageRoute(
        builder: (_) => _CommunityEditor(
          controller: controller,
          category: _category,
          threadMediaId: widget.mediaId,
        ),
      ),
    );
    if (id != null && mounted) {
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
                    hintText: '搜索讨论串',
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
                  emptyLabel: '没有匹配的讨论串',
                  header: Padding(
                    padding: EdgeInsets.fromLTRB(inset, 0, inset, 10),
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        AniListPicker(
                          title: '主题排序',
                          icon: Icons.sort_rounded,
                          values: {
                            'REPLIED_AT_DESC': '最近活跃',
                            'ID_DESC': '最新主题',
                            'REPLY_COUNT_DESC': '回复最多',
                            'VIEW_COUNT_DESC': '浏览最多',
                            if (controller.isAniListAuthenticated)
                              'subscribed': '已订阅',
                          },
                          selected: subscribed ? _sort : sort,
                          onChanged: (v) => setState(() => _sort = v),
                        ),
                        AniListPicker(
                          title: '讨论分类',
                          icon: Icons.category_outlined,
                          values: _forumCategories,
                          selected: _category,
                          onChanged: (v) => setState(() => _category = v),
                        ),
                        NouveauTheaterRoutePill(
                          label: '发起讨论',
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
