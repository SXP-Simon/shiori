import 'package:flutter/material.dart';
import 'package:shiori/core/share/shiori_share.dart';
import 'package:shiori/data/anilist/anilist_link.dart';
import 'package:shiori/data/bangumi_bridge.dart';
import 'package:shiori/data/title_index.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/state/bangumi_session.dart';
import 'package:shiori/ui/anilist/navigation.dart';
import 'package:shiori/ui/bangumi/common.dart';
import 'package:shiori/ui/bangumi/community.dart';
import 'package:shiori/ui/bangumi/navigation.dart';
import 'package:shiori/ui/bangumi/people.dart';
import 'package:shiori/ui/bangumi/routes.dart';
import 'package:shiori/ui/screens/scene_search_screen.dart';
import 'package:shiori_ui/shiori_ui.dart';

class BgmGroupsTile extends StatelessWidget {
  const BgmGroupsTile({super.key, required this.controller});
  final AppController controller;

  @override
  Widget build(BuildContext context) => ListTile(
    leading: const Icon(Icons.groups_outlined),
    title: Text(context.tr('公开小组', 'Public groups')),
    trailing: const Icon(Icons.chevron_right_rounded),
    onTap: () => pushBgm<void>(context, BgmGroupsPage(controller: controller)),
  );
}

Future<void> openBangumiSearch(
  BuildContext context,
  AppController app, {
  int type = 2,
  String tag = '',
  String initialQuery = '',
  String sort = 'rank',
  bool focus = true,
  bool offline = false,
  int? year,
}) => pushBgm<void>(
  context,
  BgmScaffold(
    title: context.tr('探索 Bangumi', 'Explore Bangumi'),
    child: BgmBrowse(
      controller: app,
      initialQuery: initialQuery,
      type: type,
      tag: tag,
      sort: sort,
      focus: focus,
      offline: offline,
      year: year,
    ),
  ),
);

class BgmBrowse extends StatefulWidget {
  const BgmBrowse({
    super.key,
    required this.controller,
    this.type = 2,
    this.initialQuery = '',
    this.tag = '',
    this.sort = 'rank',
    this.focus = false,
    this.offline = false,
    this.year,
  });
  final AppController controller;
  final String tag, sort, initialQuery;
  final bool focus, offline;
  final int type;
  final int? year;
  @override
  State<BgmBrowse> createState() => _BgmBrowseState();
}

typedef _Filter = ({int? year, int? month, String tag, int rating, int votes});
const _none = (year: null, month: null, tag: '', rating: 0, votes: 0);
const _character = 10, _staff = 11, _user = 12, _offline = 13;

typedef _SearchPreset = ({
  String id,
  String zh,
  String en,
  IconData icon,
  _Filter filter,
  String sort,
});

const _quickTags = <(String zh, String en)>[
  ('TV', 'TV'),
  ('剧场版', 'Movie'),
  ('OVA', 'OVA'),
  ('原创', 'Original'),
  ('漫改', 'Manga'),
  ('轻改', 'Light novel'),
  ('日常', 'Slice of life'),
  ('治愈', 'Healing'),
  ('恋爱', 'Romance'),
  ('校园', 'School'),
  ('奇幻', 'Fantasy'),
  ('科幻', 'Sci-fi'),
  ('悬疑', 'Mystery'),
  ('战斗', 'Action'),
  ('喜剧', 'Comedy'),
  ('运动', 'Sports'),
  ('音乐', 'Music'),
  ('百合', 'Yuri'),
];

class _BgmBrowseState extends State<BgmBrowse> {
  static final List<String> _recentQueries = <String>[];

  AppController get app => widget.controller;
  final text = TextEditingController();
  final focus = FocusNode();
  late int type = widget.offline ? _offline : widget.type;
  late _Filter filter = (
    year: widget.year,
    month: null,
    tag: widget.tag,
    rating: 0,
    votes: 0,
  );
  late String sort = widget.tag.isEmpty ? widget.sort : 'heat';
  String query = '';
  int revision = 0;
  bool get local => type == _offline;
  bool get subjects => type < 10;
  bool get needsSearch =>
      query.isNotEmpty ||
      filter.rating > 0 ||
      filter.votes > 0 ||
      filter.tag.isNotEmpty;
  bool get trending =>
      type == 2 && sort == 'trend' && filter == _none && query.isEmpty;
  int get criteria => [
    filter.year != null,
    filter.month != null,
    filter.tag.isNotEmpty,
    filter.rating > 0,
    filter.votes > 0,
  ].where((a) => a).length;

  @override
  void initState() {
    super.initState();
    final input = AniListSearchInput.parse(widget.initialQuery);
    if (input.keyword != null &&
        widget.initialQuery.trim().isNotEmpty &&
        !BangumiLink.sensitive(widget.initialQuery)) {
      query = text.text = widget.initialQuery.trim();
      sort = 'match';
    }
    if (widget.focus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) focus.requestFocus();
      });
    }
  }

  @override
  void dispose() {
    text.dispose();
    focus.dispose();
    super.dispose();
  }

  // A link opens a separate route. Keep the visible input tied to the
  // results still on this page, including on a failed or sensitive paste.
  void _restoreQuery() {
    text.value = TextEditingValue(
      text: query,
      selection: TextSelection.collapsed(offset: query.length),
    );
  }

  void _invalid() {
    _restoreQuery();
    bgmNotice(
      context,
      context.tr('请粘贴公开条目链接，或输入名称', 'Paste a public link or enter a name.'),
    );
  }

  void _submit(String input) {
    final raw = input.trim();
    focus.unfocus();
    if (BangumiLink.sensitive(raw)) return _invalid();
    if (BangumiLink.fromText(raw) case final BangumiLink bgm) {
      _restoreQuery();
      pushBgm<void>(context, bangumiPage(app, bgm));
      return;
    }
    final search = AniListSearchInput.parse(raw);
    if (search.link case final AniListLink al) {
      _restoreQuery();
      pushAniListPage(context, aniListLinkPage(app, al));
      return;
    }
    if (search.issue != null ||
        raw.length > 160 ||
        RegExp(
          r'(?:bgm\.tv|bangumi\.tv|chii\.in)/',
          caseSensitive: false,
        ).hasMatch(raw)) {
      return _invalid();
    }
    if (RegExp(r'^#[1-9]\d{0,8}$').hasMatch(raw)) {
      _restoreQuery();
      pushBgm<void>(
        context,
        bangumiPage(app, BangumiLink('subject', raw.substring(1))),
      );
      return;
    }
    if ((raw.startsWith('@') || type == _user) && raw.isNotEmpty) {
      final user = raw.replaceFirst(RegExp(r'^@'), '');
      if (!RegExp(r'^[a-zA-Z0-9_]{1,64}$').hasMatch(user)) return _invalid();
      _restoreQuery();
      openBgmUser(context, app, user);
      return;
    }
    if (raw.isNotEmpty) {
      _recentQueries.remove(raw);
      _recentQueries.insert(0, raw);
      if (_recentQueries.length > 8) _recentQueries.removeLast();
    }
    setState(() {
      query = raw;
      revision++;
      if (query.isNotEmpty && subjects) sort = 'match';
      if (query.isEmpty && sort == 'match') sort = 'rank';
    });
  }

  List<_SearchPreset> _buildPresets() {
    final now = DateTime.now();
    final seasonMonth = now.month <= 3
        ? 1
        : now.month <= 6
        ? 4
        : now.month <= 9
        ? 7
        : 10;
    return [
      (
        id: 'season',
        zh: '本季新番',
        en: 'This season',
        icon: Icons.calendar_today_rounded,
        filter: (
          year: now.year,
          month: seasonMonth,
          tag: '',
          rating: 0,
          votes: 0,
        ),
        sort: 'heat',
      ),
      (
        id: 'top',
        zh: '高分神作 ≥8★',
        en: 'Top 8★+',
        icon: Icons.star_rounded,
        // Keep votes=0 so BangumiClient can still fall back to next.bgm.tv and
        // use the local catalog cache in Mainland China; rank sort already
        // filters out under-voted titles.
        filter: (year: null, month: null, tag: '', rating: 8, votes: 0),
        sort: 'rank',
      ),
      (
        id: 'this_year',
        zh: '${now.year} 新作',
        en: '${now.year} new',
        icon: Icons.bolt_rounded,
        filter: (year: now.year, month: null, tag: '', rating: 0, votes: 0),
        sort: 'heat',
      ),
      (
        id: 'movie',
        zh: '剧场版',
        en: 'Movies',
        icon: Icons.movie_outlined,
        filter: (year: null, month: null, tag: '剧场版', rating: 0, votes: 0),
        sort: 'rank',
      ),
      (
        id: 'original',
        zh: '原创动画',
        en: 'Original',
        icon: Icons.auto_awesome_outlined,
        filter: (year: null, month: null, tag: '原创', rating: 0, votes: 0),
        sort: 'rank',
      ),
      (
        id: 'healing',
        zh: '日常治愈',
        en: 'Slice of life',
        icon: Icons.local_florist_outlined,
        filter: (year: null, month: null, tag: '日常', rating: 0, votes: 0),
        sort: 'heat',
      ),
      (
        id: 'romance',
        zh: '恋爱校园',
        en: 'Romance',
        icon: Icons.favorite_outline_rounded,
        filter: (year: null, month: null, tag: '恋爱', rating: 0, votes: 0),
        sort: 'heat',
      ),
      (
        id: 'fantasy',
        zh: '奇幻异世界',
        en: 'Fantasy',
        icon: Icons.explore_outlined,
        filter: (year: null, month: null, tag: '奇幻', rating: 0, votes: 0),
        sort: 'heat',
      ),
      (
        id: 'scifi',
        zh: '科幻悬疑',
        en: 'Sci-fi',
        icon: Icons.science_outlined,
        filter: (year: null, month: null, tag: '科幻', rating: 0, votes: 0),
        sort: 'heat',
      ),
      (
        id: 'action',
        zh: '热血战斗',
        en: 'Action',
        icon: Icons.local_fire_department_outlined,
        filter: (year: null, month: null, tag: '战斗', rating: 0, votes: 0),
        sort: 'heat',
      ),
    ];
  }

  void _togglePreset(_SearchPreset preset) {
    focus.unfocus();
    final active = filter == preset.filter && sort == preset.sort;
    setState(() {
      if (active) {
        filter = _none;
        sort = query.isEmpty ? 'rank' : 'match';
      } else {
        filter = preset.filter;
        sort = preset.sort;
      }
      revision++;
    });
  }

  void _setType(int value) {
    if (value == type) return;
    setState(() {
      type = value;
      filter = _none;
      sort = query.isEmpty ? 'rank' : 'match';
    });
    if (type == _user) focus.requestFocus();
  }

  Future<void> _filters() async {
    focus.unfocus();
    final value = await showModalBottomSheet<_Filter>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      constraints: const BoxConstraints(maxWidth: 600),
      builder: (_) => _Filters(initial: filter, local: local),
    );
    if (value == null || !mounted) return;
    setState(() {
      filter = value;
      if (!sorts.containsKey(sort)) sort = needsSearch ? 'heat' : 'rank';
    });
  }

  Map<String, String> get sorts => {
    if (query.isNotEmpty) 'match': context.tr('相关度', 'Best match'),
    if (type == 2 && query.isEmpty && filter == _none)
      'trend': context.tr('热门', 'Trending'),
    'rank': context.tr('排名', 'Rank'),
    'heat': context.tr('收藏数', 'Popularity'),
    'score': context.tr('评分', 'Rating'),
    if (!needsSearch) 'date': context.tr('日期', 'Date'),
  };

  Future<BangumiPage<BangumiSubject>> _request(int offset) async {
    if (local) {
      final list = await app.catalog.index.search(
        query,
        year: filter.year,
        limit: 200,
      );
      return BangumiPage(items: list, total: list.length, limit: list.length);
    }
    final api = app.bangumi.client;
    if (trending) return api.trending(offset: offset);
    if (!needsSearch && (sort == 'date' || sort == 'rank')) {
      return api.browse(
        sort: sort,
        type: type,
        year: filter.year,
        month: filter.month,
        offset: offset,
      );
    }
    final dates = <String>[];
    if (filter.year case final int year) {
      String date(int month) =>
          DateTime.utc(year, month).toIso8601String().substring(0, 10);
      dates.addAll([
        '>=${date(filter.month ?? 1)}',
        '<${date(filter.month == null ? 13 : filter.month! + 1)}',
      ]);
    }
    return api.search(
      query,
      type: type,
      offset: offset,
      sort: sort,
      tags: filter.tag
          .split(RegExp(r'[,，]'))
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .take(6)
          .toList(),
      airDates: dates,
      rating: [if (filter.rating > 0) '>=${filter.rating}'],
      ratingCount: [if (filter.votes > 0) '>=${filter.votes}'],
    );
  }

  @override
  Widget build(BuildContext context) {
    final x = bgmInset(context);
    final gap = EdgeInsets.symmetric(horizontal: x);
    final presets = type == 2 ? _buildPresets() : const <_SearchPreset>[];
    final selector = BgmTabs<int>(
      padding: gap,
      selected: type,
      onSelect: _setType,
      options: {
        2: bgmType(context, 2),
        _offline: context.tr('离线番库', 'Offline'),
        for (final v in [1, 3, 4, 6]) v: bgmType(context, v),
        _character: context.tr('角色', 'Characters'),
        _staff: context.tr('人物', 'People'),
        _user: context.tr('用户', 'Users'),
      },
    );
    final bar = NouveauSearchBar(
      controller: text,
      leadingAction: type == 2
          ? SceneSearchButton(controller: widget.controller, bangumi: true)
          : null,
      focusNode: focus,
      onSubmitted: _submit,
      onClear: () => _submit(''),
      hintText: switch (type) {
        _offline => context.tr('查找本地动画名称', 'Local anime titles'),
        _user => context.tr('用户名或 ID', 'Username or ID'),
        _staff || _character => context.tr('名字或链接', 'Name or link'),
        _ => context.tr('名称、#编号、@用户或链接', 'Title, #ID, @user or URL'),
      },
      trailingAction: IconButton(
        tooltip: context.tr('搜索', 'Search'),
        icon: const Icon(Icons.arrow_forward_rounded),
        onPressed: () => _submit(text.text),
      ),
    );
    final controls = <Widget>[
      const SizedBox(height: 4),
      selector,
      if (presets.isNotEmpty) ...[
        const SizedBox(height: 8),
        BgmStrip(
          key: const ValueKey('bgm-search-presets'),
          padding: gap,
          children: [
            for (final preset in presets)
              NouveauSelectablePill(
                icon: preset.icon,
                label: context.tr(preset.zh, preset.en),
                selected: filter == preset.filter && sort == preset.sort,
                onTap: () => _togglePreset(preset),
              ),
          ],
        ),
      ],
      if (query.isEmpty &&
          _recentQueries.isNotEmpty &&
          (subjects || local)) ...[
        const SizedBox(height: 6),
        BgmStrip(
          padding: gap,
          children: [
            for (final item in _recentQueries)
              InputChip(
                avatar: const Icon(Icons.history_rounded, size: 15),
                label: Text(item),
                onPressed: () {
                  text.text = item;
                  _submit(item);
                },
                onDeleted: () => setState(() => _recentQueries.remove(item)),
              ),
          ],
        ),
      ],
      if (subjects || local) ...[
        Padding(
          padding: EdgeInsets.fromLTRB(x, 10, x, 4),
          child: Row(
            children: [
              Expanded(
                child: local
                    ? Text(
                        filter.year == null && query.isEmpty
                            ? context.tr('最近收录', 'Recent additions')
                            : context.tr('本地搜索', 'On this device'),
                        maxLines: 2,
                      )
                    : BgmTabs<String>(
                        selected: sort,
                        options: sorts,
                        onSelect: (key) => setState(() => sort = key),
                      ),
              ),
              const SizedBox(width: 6),
              IconButton.filledTonal(
                onPressed: _filters,
                tooltip: context.tr('筛选', 'Filters'),
                icon: Badge(
                  isLabelVisible: criteria > 0,
                  label: Text('$criteria'),
                  child: const Icon(Icons.tune_rounded),
                ),
              ),
            ],
          ),
        ),
        if (criteria > 0)
          BgmStrip(
            padding: gap,
            children: [
              InputChip(
                label: Text(
                  [
                    if (filter.year != null) '${filter.year}',
                    if (filter.month != null)
                      '${filter.month}${context.tr('月', ' / 12')}',
                    if (filter.tag.isNotEmpty) filter.tag,
                    if (filter.rating > 0) '★ ≥ ${filter.rating}',
                    if (filter.votes > 0)
                      context.tr(
                        '≥ ${filter.votes} 人评分',
                        '≥ ${filter.votes} votes',
                      ),
                  ].join(' · '),
                ),
                onPressed: _filters,
                onDeleted: () => setState(() => filter = _none),
              ),
            ],
          ),
        if (local)
          Padding(
            padding: gap,
            child: BgmMessage(
              context.tr(
                '动画名称与播出信息来自 bangumi-data ${TitleIndex.version}。最多显示 200 项，详情优先读取缓存。',
                'Up to 200 title matches from bangumi-data ${TitleIndex.version}. Cached details appear first.',
              ),
              retry: () =>
                  ShioriShare.openWithFeedback(context, TitleIndex.source),
              action: 'CC BY 4.0',
            ),
          ),
      ],
    ];
    final identity = (type, query, sort, filter, revision);
    final body = subjects || local
        ? BgmPaged<BangumiSubject>(
            identity: identity,
            before: controls,
            request: _request,
            itemKey: (item) => item.id,
            loading: local
                ? Padding(padding: gap, child: const NouveauParagraphSkeleton())
                : null,
            sliver: (items) => local
                ? SliverPadding(
                    padding: EdgeInsets.symmetric(horizontal: x),
                    sliver: SliverList.separated(
                      itemCount: items.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 8),
                      itemBuilder: (_, i) => _LocalTitle(
                        app: app,
                        subject: items[i],
                        query: query,
                      ),
                    ),
                  )
                : BgmPosterGrid(
                    controller: app,
                    items: items,
                    onOpen: (s) => openBgmSubject(context, app, s),
                  ),
            failure: (e, retry) => Padding(
              padding: gap,
              child: Column(
                children: [
                  BgmMessage(bgmError(context, e), retry: retry),
                  if (type == 2)
                    OutlinedButton.icon(
                      onPressed: () => _setType(_offline),
                      icon: const Icon(Icons.offline_bolt_outlined),
                      label: Text(context.tr('改用离线番库', 'Search offline')),
                    ),
                ],
              ),
            ),
          )
        : query.isEmpty || type == _user
        ? ListView(
            children: [
              ...controls,
              if (type == _user)
                Padding(
                  padding: gap,
                  child: BgmGroupsTile(controller: app),
                ),
              Padding(
                padding: bgmPadding(context),
                child: BgmMessage(
                  type == _user
                      ? context.tr(
                          '输入用户名打开主页。对方未设置用户名时，可输入数字 ID。',
                          'Enter a username. A numeric ID works for profiles without a username.',
                        )
                      : context.tr('输入名字开始搜索', 'Enter a name to search.'),
                  icon: Icons.person_search_rounded,
                ),
              ),
            ],
          )
        : BgmPaged<BangumiPerson>(
            identity: identity,
            before: controls,
            request: (offset) => app.bangumi.client.searchPeople(
              query,
              isCharacter: type == _character,
              offset: offset,
            ),
            itemKey: (item) => item.id,
            sliver: (items) => BgmPeopleList(controller: app, items: items),
            loading: Padding(
              padding: bgmPadding(context),
              child: const NouveauParagraphSkeleton(),
            ),
          );
    return Column(
      children: [
        Padding(padding: EdgeInsets.fromLTRB(x, 6, x, 8), child: bar),
        Expanded(child: body),
      ],
    );
  }
}

/// The offline index deliberately contains no artwork. Show useful title
/// variants instead of a grid of missing or endlessly loading posters.
class _LocalTitle extends StatelessWidget {
  const _LocalTitle({
    required this.app,
    required this.subject,
    required this.query,
  });
  final AppController app;
  final BangumiSubject subject;
  final String query;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final title = bgmTitle(app, subject);
    final variants = <String>{subject.nameCn, subject.name, ...subject.aliases}
      ..removeAll(['', title]);
    final alt =
        variants
            .where((v) => v.toLowerCase().contains(query.toLowerCase()))
            .firstOrNull ??
        variants.firstOrNull;
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => openBgmSubject(context, app, subject),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              Container(
                width: 60,
                padding: const EdgeInsets.symmetric(
                  vertical: 12,
                  horizontal: 5,
                ),
                decoration: BoxDecoration(
                  color: scheme.primaryContainer.withValues(alpha: .62),
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(32),
                    bottom: Radius.circular(11),
                  ),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.local_florist_outlined,
                      size: 17,
                      color: scheme.primary,
                    ),
                    const SizedBox(height: 5),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        subject.year > 0 ? '${subject.year}' : '—',
                        style: theme.textTheme.titleMedium?.copyWith(
                          color: scheme.onPrimaryContainer,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: theme.textTheme.titleMedium,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (alt != null)
                      Text(
                        alt,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    const SizedBox(height: 4),
                    Text(
                      [
                        if (subject.platform.isNotEmpty) subject.platform,
                        if (subject.date.isNotEmpty) subject.date,
                        '#${subject.id}',
                      ].join(' · '),
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: scheme.primary,
                      ),
                    ),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right_rounded, size: 19),
            ],
          ),
        ),
      ),
    );
  }
}

class _Filters extends StatefulWidget {
  const _Filters({required this.initial, required this.local});
  final _Filter initial;
  final bool local;
  @override
  State<_Filters> createState() => _FiltersState();
}

class _FiltersState extends State<_Filters> {
  late int year = widget.initial.year ?? 0,
      month = widget.initial.month ?? 0,
      rating = widget.initial.rating,
      votes = widget.initial.votes;
  late final tag = TextEditingController(text: widget.initial.tag);

  @override
  void dispose() {
    tag.dispose();
    super.dispose();
  }

  List<String> _parsedTags() => tag.text
      .split(RegExp(r'[,，]'))
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty)
      .toList();

  void _toggleTag(String value) {
    final current = _parsedTags();
    if (current.contains(value)) {
      current.remove(value);
    } else if (current.length < 6) {
      current.add(value);
    }
    setState(() {
      tag.text = current.join(', ');
    });
  }

  @override
  Widget build(BuildContext context) {
    final today = DateTime.now();
    final now = today.year;
    final all = context.tr('不限', 'Any');
    final selectedTags = _parsedTags().toSet();
    final curSeasonMonth = today.month <= 3
        ? 1
        : today.month <= 6
        ? 4
        : today.month <= 9
        ? 7
        : 10;
    return SafeArea(
      child: ListView(
        shrinkWrap: true,
        padding: EdgeInsets.fromLTRB(
          20,
          0,
          20,
          MediaQuery.viewInsetsOf(context).bottom + 18,
        ),
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  context.tr('筛选', 'Filters'),
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              TextButton(
                onPressed: () => Navigator.pop(context, _none),
                child: Text(context.tr('重置', 'Reset')),
              ),
            ],
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<int>(
            initialValue: year,
            decoration: InputDecoration(labelText: context.tr('年份', 'Year')),
            menuMaxHeight: 340,
            items: [
              DropdownMenuItem(value: 0, child: Text(all)),
              for (int y = now + 1; y >= 1900; y--)
                DropdownMenuItem(value: y, child: Text('$y')),
            ],
            onChanged: (v) => setState(() {
              year = v ?? 0;
              if (year == 0) month = 0;
            }),
          ),
          if (!widget.local) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                NouveauSelectablePill(
                  label: context.tr('本季新番', 'This season'),
                  selected: year == now && month == curSeasonMonth,
                  onTap: () => setState(() {
                    year = now;
                    month = curSeasonMonth;
                  }),
                ),
                for (final (m, zh, en) in [
                  (1, '1月冬', 'Winter'),
                  (4, '4月春', 'Spring'),
                  (7, '7月夏', 'Summer'),
                  (10, '10月秋', 'Fall'),
                ])
                  NouveauSelectablePill(
                    label: context.tr(zh, en),
                    selected: year > 0 && month == m,
                    onTap: () => setState(() {
                      if (year == 0) year = now;
                      month = month == m ? 0 : m;
                    }),
                  ),
              ],
            ),
            if (year > 0) ...[
              BgmLabel(context.tr('月份', 'Month')),
              BgmTabs<int>(
                selected: month,
                options: {0: all, for (int i = 1; i <= 12; i++) i: '$i'},
                onSelect: (n) => setState(() => month = n),
              ),
            ],
            const SizedBox(height: 16),
            TextField(
              controller: tag,
              maxLength: 96,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: context.tr('标签，用逗号分隔', 'Tags, separated by commas'),
                counterText: '',
                hintText: '日常, 治愈',
              ),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final (zh, en) in _quickTags)
                  NouveauSelectablePill(
                    label: context.tr(zh, en),
                    selected: selectedTags.contains(zh),
                    onTap: () => _toggleTag(zh),
                  ),
              ],
            ),
            BgmLabel(context.tr('最低评分', 'Minimum rating')),
            BgmTabs<int>(
              options: {0: all, for (int n = 5; n <= 9; n++) n: '$n'},
              selected: rating,
              onSelect: (n) => setState(() => rating = n),
            ),
            BgmLabel(context.tr('最少评分人数', 'Minimum votes')),
            BgmTabs<int>(
              options: {
                0: all,
                for (final n in [100, 500, 1000, 5000]) n: '$n',
              },
              selected: votes,
              onSelect: (n) => setState(() => votes = n),
            ),
          ],
          const SizedBox(height: 24),
          FilledButton(
            onPressed: () {
              final t = tag.text.trim();
              if (BangumiLink.sensitive(t) || t.contains('://')) {
                tag.clear();
                return;
              }
              Navigator.pop(context, (
                year: year == 0 ? null : year,
                month: month == 0 ? null : month,
                tag: t,
                rating: rating,
                votes: votes,
              ));
            },
            child: Text(context.tr('查看结果', 'Show results')),
          ),
        ],
      ),
    );
  }
}
