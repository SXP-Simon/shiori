import 'package:flutter/material.dart';
import 'package:shiori/core/share/shiori_share.dart';
import 'package:shiori/data/anilist/anilist_link.dart';
import 'package:shiori/data/bangumi/bangumi_tags.dart';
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
import 'package:shiori/ui/widgets/shiori_toast.dart';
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
  String sort = 'trend',
  bool focus = true,
  bool offline = false,
  int? year,
  int? season,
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
      season: season,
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
    this.sort = 'trend',
    this.focus = false,
    this.offline = false,
    this.year,
    this.season,
  });
  final AppController controller;
  final String tag, sort, initialQuery;
  final bool focus, offline;
  final int type;
  final int? year;
  final int? season;
  @override
  State<BgmBrowse> createState() => _BgmBrowseState();
}

typedef _Filter = ({
  int? year,
  int? season,
  int? month,
  String tag,
  int rating,
  int votes,
});
const _none = (
  year: null,
  season: null,
  month: null,
  tag: '',
  rating: 0,
  votes: 0,
);
const _character = 10, _staff = 11, _user = 12, _offline = 13;

String _seasonShortLabel(BuildContext context, int season) => switch (season) {
  1 => context.tr('冬', 'Winter'),
  2 => context.tr('春', 'Spring'),
  3 => context.tr('夏', 'Summer'),
  _ => context.tr('秋', 'Fall'),
};

String _seasonFullLabel(BuildContext context, int season) => switch (season) {
  1 => context.tr('1月冬 · Q1', 'Q1 Winter'),
  2 => context.tr('4月春 · Q2', 'Q2 Spring'),
  3 => context.tr('7月夏 · Q3', 'Q3 Summer'),
  _ => context.tr('10月秋 · Q4', 'Q4 Fall'),
};

String _periodBadgeLabel(BuildContext context, _Filter filter) {
  final y = filter.year;
  if (y == null) return context.tr('年代', 'Year');
  if (filter.season case final int s) {
    return '$y ${_seasonShortLabel(context, s)}';
  }
  if (filter.month case final int m) {
    return context.tr('$y.${m.toString().padLeft(2, '0')}', '$y/$m');
  }
  return '$y';
}

class _BgmBrowseState extends State<BgmBrowse> {
  static final List<String> _recentQueries = <String>[];

  AppController get app => widget.controller;
  final text = TextEditingController();
  final focus = FocusNode();
  late int type = widget.offline ? _offline : widget.type;
  late _Filter filter = (
    year: widget.year,
    season: widget.season,
    month: null,
    tag: widget.tag,
    rating: 0,
    votes: 0,
  );
  late String sort = widget.tag.isNotEmpty
      ? 'heat'
      : widget.sort == 'trend' && (type != 2 || filter != _none)
      ? 'rank'
      : widget.sort;
  String query = '';
  int revision = 0;
  bool get local => type == _offline;
  bool get subjects => type < 10;
  List<String> get _selectedTags => bgmParseTags(filter.tag);
  bool get needsSearch =>
      query.isNotEmpty ||
      filter.season != null ||
      filter.rating > 0 ||
      filter.votes > 0 ||
      filter.tag.isNotEmpty;
  bool get trending =>
      type == 2 && sort == 'trend' && filter == _none && query.isEmpty;
  int get criteria =>
      (filter.year != null ? 1 : 0) +
      _selectedTags.length +
      (filter.rating > 0 ? 1 : 0) +
      (filter.votes > 0 ? 1 : 0);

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
    showToast(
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

  void _applyFilter(_Filter next, {String? preferredSort}) {
    setState(() {
      filter = next;
      if (preferredSort != null) {
        sort = preferredSort;
      } else if (!sorts.containsKey(sort)) {
        sort = needsSearch ? 'heat' : 'rank';
      }
      revision++;
    });
  }

  void _toggleThisSeason() {
    focus.unfocus();
    final now = DateTime.now();
    final q = bgmQuarterForMonth(now.month);
    final active =
        filter.year == now.year && filter.season == q && filter.month == null;
    final next = (
      year: active ? null : now.year,
      season: active ? null : q,
      month: null,
      tag: filter.tag,
      rating: filter.rating,
      votes: filter.votes,
    );
    _applyFilter(next, preferredSort: !active && query.isEmpty ? 'heat' : null);
  }

  void _toggleTopRated() {
    focus.unfocus();
    // Keep votes=0 so BangumiClient can still fall back to next.bgm.tv and
    // use the local catalog cache in Mainland China; rank sort already
    // filters out under-voted titles.
    final active = filter.rating == 8 && filter.votes == 0;
    final next = (
      year: filter.year,
      season: filter.season,
      month: filter.month,
      tag: filter.tag,
      rating: active ? 0 : 8,
      votes: active ? filter.votes : 0,
    );
    _applyFilter(next, preferredSort: !active && query.isEmpty ? 'rank' : null);
  }

  void _removeTag(String tag) {
    final nextTags = _selectedTags.where((t) => t != tag).toList();
    _applyFilter((
      year: filter.year,
      season: filter.season,
      month: filter.month,
      tag: bgmFormatTags(nextTags),
      rating: filter.rating,
      votes: filter.votes,
    ));
  }

  Future<void> _openTagPicker(BgmTagKind initialKind) async {
    focus.unfocus();
    final draft = List<String>.of(_selectedTags);
    await showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      constraints: const BoxConstraints(maxWidth: 600),
      builder: (_) =>
          _TagPickerSheet(initialKind: initialKind, selected: draft),
    );
    if (!mounted) return;
    final formatted = bgmFormatTags(draft);
    if (formatted == filter.tag) return;
    final hadTags = _selectedTags.isNotEmpty;
    _applyFilter(
      (
        year: filter.year,
        season: filter.season,
        month: filter.month,
        tag: formatted,
        rating: filter.rating,
        votes: filter.votes,
      ),
      preferredSort: !hadTags && draft.isNotEmpty && query.isEmpty
          ? 'heat'
          : null,
    );
  }

  Future<void> _openYearSeasonPicker() async {
    focus.unfocus();
    final result =
        await showModalBottomSheet<({int? year, int? season, int? month})>(
          context: context,
          useSafeArea: true,
          isScrollControlled: true,
          showDragHandle: true,
          constraints: const BoxConstraints(maxWidth: 600),
          builder: (_) => _YearSeasonSheet(
            initialYear: filter.year,
            initialSeason: filter.season,
            initialMonth: filter.month,
          ),
        );
    if (result == null || !mounted) return;
    if (result.year == filter.year &&
        result.season == filter.season &&
        result.month == filter.month) {
      return;
    }
    _applyFilter((
      year: result.year,
      season: result.season,
      month: result.month,
      tag: filter.tag,
      rating: filter.rating,
      votes: filter.votes,
    ));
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
    _applyFilter(value);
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
        regional: true,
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
    return api.search(
      query,
      type: type,
      offset: offset,
      sort: sort,
      tags: _selectedTags,
      airDates: bgmBuildAirDates(
        year: filter.year,
        season: filter.season,
        month: filter.month,
      ),
      rating: [if (filter.rating > 0) '>=${filter.rating}'],
      ratingCount: [if (filter.votes > 0) '>=${filter.votes}'],
    );
  }

  List<Widget> _animeFacetWidgets(BuildContext context) {
    final now = DateTime.now();
    final curSeason = bgmQuarterForMonth(now.month);
    final seasonActive =
        filter.year == now.year &&
        filter.season == curSeason &&
        filter.month == null;
    final topActive = filter.rating == 8 && filter.votes == 0;
    final selectedTags = _selectedTags;

    return [
      NouveauSelectablePill(
        key: const ValueKey('bgm-preset-season'),
        icon: Icons.calendar_today_rounded,
        label: context.tr('本季', 'Season'),
        selected: seasonActive,
        onTap: _toggleThisSeason,
      ),
      NouveauSelectablePill(
        key: const ValueKey('bgm-preset-top'),
        icon: Icons.star_rounded,
        label: context.tr('≥8分', '8★+'),
        selected: topActive,
        onTap: _toggleTopRated,
      ),
      _FacetPill(
        key: const ValueKey('bgm-facet-year'),
        label: _periodBadgeLabel(context, filter),
        selected: filter.year != null,
        onTap: _openYearSeasonPicker,
      ),
      for (final kind in BgmTagKind.values)
        () {
          final active = bgmTagsForKind(selectedTags, kind);
          final label = switch (active.length) {
            0 => context.tr(kind.zh, kind.en),
            1 => active.first,
            2 => '${active[0]}, ${active[1]}',
            _ => '${active.first} +${active.length - 1}',
          };
          return _FacetPill(
            key: ValueKey('bgm-facet-${kind.name}'),
            label: label,
            selected: active.isNotEmpty,
            onTap: () => _openTagPicker(kind),
          );
        }(),
    ];
  }

  Widget _buildActiveFiltersStrip(BuildContext context, EdgeInsets gap) {
    final selectedTags = _selectedTags;
    return NouveauScrollStrip(
      key: const ValueKey('bgm-active-filters'),
      padding: gap,
      children: [
        if (filter.year != null)
          _ActiveFilterChip(
            label: _periodBadgeLabel(context, filter),
            onTap: _openYearSeasonPicker,
            onRemove: () => _applyFilter((
              year: null,
              season: null,
              month: null,
              tag: filter.tag,
              rating: filter.rating,
              votes: filter.votes,
            )),
          ),
        for (final tag in selectedTags)
          _ActiveFilterChip(
            label: tag,
            onTap: () =>
                _openTagPicker(BgmTagKind.matchOrNull(tag) ?? BgmTagKind.genre),
            onRemove: () => _removeTag(tag),
          ),
        if (filter.rating > 0)
          _ActiveFilterChip(
            label: '★ ≥ ${filter.rating}',
            onTap: _filters,
            onRemove: () => _applyFilter((
              year: filter.year,
              season: filter.season,
              month: filter.month,
              tag: filter.tag,
              rating: 0,
              votes: filter.votes,
            )),
          ),
        if (filter.votes > 0)
          _ActiveFilterChip(
            label: context.tr('≥ ${filter.votes} 人', '≥ ${filter.votes}'),
            onTap: _filters,
            onRemove: () => _applyFilter((
              year: filter.year,
              season: filter.season,
              month: filter.month,
              tag: filter.tag,
              rating: filter.rating,
              votes: 0,
            )),
          ),
        if (criteria >= 2)
          _ClearFiltersChip(
            label: context.tr('全部清除', 'Clear all'),
            onTap: () => _applyFilter(_none),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final x = bgmInset(context);
    final gap = EdgeInsets.symmetric(horizontal: x);
    final palette = context.nouveau;
    final typeOptions = <int, String>{
      2: bgmType(context, 2),
      _offline: context.tr('离线番库', 'Offline'),
      for (final v in [1, 3, 4, 6]) v: bgmType(context, v),
      _character: context.tr('角色', 'Characters'),
      _staff: context.tr('人物', 'People'),
      _user: context.tr('用户', 'Users'),
    };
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
    final sortOptions = sorts;
    final activeSort = sortOptions.containsKey(sort)
        ? sort
        : sortOptions.keys.first;
    final controls = <Widget>[
      Padding(
        padding: EdgeInsets.fromLTRB(x, 2, x, 6),
        child: Row(
          children: [
            Expanded(
              child: NouveauScrollStrip(
                key: const ValueKey('bgm-search-presets'),
                children: [
                  NouveauSelectPill<int>(
                    key: const ValueKey('bgm-type-picker'),
                    options: typeOptions,
                    selected: type,
                    highlighted: type != 2,
                    tooltip: context.tr('条目类型', 'Category'),
                    onSelect: _setType,
                  ),
                  if (subjects)
                    NouveauSelectPill<String>(
                      key: const ValueKey('bgm-sort-picker'),
                      options: sortOptions,
                      selected: activeSort,
                      tooltip: context.tr('排序', 'Sort'),
                      icon: Icons.swap_vert_rounded,
                      onSelect: (key) => setState(() => sort = key),
                    ),
                  if (type == 2) ...[
                    Container(width: 1, height: 16, color: palette.hairline),
                    ..._animeFacetWidgets(context),
                  ],
                  if (local)
                    _FacetPill(
                      key: const ValueKey('bgm-facet-year'),
                      label: _periodBadgeLabel(context, filter),
                      selected: filter.year != null,
                      onTap: _openYearSeasonPicker,
                    ),
                ],
              ),
            ),
            if (subjects || local) ...[
              const SizedBox(width: 6),
              IconButton.filledTonal(
                visualDensity: VisualDensity.compact,
                onPressed: _filters,
                tooltip: context.tr('筛选', 'Filters'),
                icon: Badge(
                  isLabelVisible: criteria > 0,
                  label: Text('$criteria'),
                  child: const Icon(Icons.tune_rounded, size: 19),
                ),
              ),
            ],
          ],
        ),
      ),
      if (query.isEmpty &&
          _recentQueries.isNotEmpty &&
          (subjects || local)) ...[
        NouveauScrollStrip(
          padding: gap,
          children: [
            for (final item in _recentQueries)
              InputChip(
                visualDensity: VisualDensity.compact,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                avatar: const Icon(Icons.history_rounded, size: 14),
                label: Text(item),
                onPressed: () {
                  text.text = item;
                  _submit(item);
                },
                onDeleted: () => setState(() => _recentQueries.remove(item)),
              ),
          ],
        ),
        const SizedBox(height: 6),
      ],
      if ((subjects || local) && criteria > 0) ...[
        _buildActiveFiltersStrip(context, gap),
        const SizedBox(height: 6),
      ],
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
        Padding(padding: EdgeInsets.fromLTRB(x, 6, x, 4), child: bar),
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
    final key = query.toLowerCase();
    final alt =
        variants.where((v) => v.toLowerCase().contains(key)).firstOrNull ??
        (title.toLowerCase().contains(key)
            ? null
            : TitleIndex.regionalAlias(query, variants)) ??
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

class _FacetPill extends StatelessWidget {
  const _FacetPill({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.nouveau;
    final scheme = palette.scheme;
    final disableMotion = MediaQuery.disableAnimationsOf(context);
    final fg = selected ? scheme.onPrimaryContainer : scheme.onSurfaceVariant;

    return PrismPress(
      onTap: onTap,
      selected: selected,
      scaleDown: 0.95,
      borderRadius: BorderRadius.circular(999),
      child: AnimatedContainer(
        duration: disableMotion
            ? Duration.zero
            : const Duration(milliseconds: 220),
        curve: NouveauMotion.curve,
        padding: const EdgeInsets.fromLTRB(11, 5, 7, 5),
        decoration: BoxDecoration(
          color: selected ? palette.accentFill : scheme.surfaceContainer,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: selected ? palette.accentStroke : palette.hairline,
            width: 0.9,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 140),
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  color: fg,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                ),
              ),
            ),
            const SizedBox(width: 2),
            Icon(Icons.arrow_drop_down_rounded, size: 17, color: fg),
          ],
        ),
      ),
    );
  }
}

class _ActiveFilterChip extends StatelessWidget {
  const _ActiveFilterChip({
    required this.label,
    required this.onTap,
    required this.onRemove,
  });

  final String label;
  final VoidCallback onTap;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final palette = context.nouveau;
    final scheme = palette.scheme;
    return Material(
      color: palette.accentFill,
      shape: StadiumBorder(
        side: BorderSide(color: palette.accentStroke, width: 0.8),
      ),
      clipBehavior: Clip.antiAlias,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(10, 4, 4, 4),
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: scheme.onPrimaryContainer,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
          InkWell(
            onTap: onRemove,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(2, 4, 7, 4),
              child: Icon(
                Icons.close_rounded,
                size: 14,
                color: scheme.onPrimaryContainer,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ClearFiltersChip extends StatelessWidget {
  const _ClearFiltersChip({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(999),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Text(
          label,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
            color: scheme.primary,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}

class _TagPickerSheet extends StatefulWidget {
  const _TagPickerSheet({required this.initialKind, required this.selected});

  final BgmTagKind initialKind;
  final List<String> selected;

  @override
  State<_TagPickerSheet> createState() => _TagPickerSheetState();
}

class _TagPickerSheetState extends State<_TagPickerSheet> {
  late BgmTagKind _activeKind = widget.initialKind;
  final _activeTabKey = GlobalKey();
  bool _limitHint = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _activeTabKey.currentContext;
      final render = ctx?.findRenderObject();
      if (!mounted || ctx == null || render == null || !render.attached) return;
      Scrollable.maybeOf(ctx, axis: Axis.horizontal)?.position.ensureVisible(
        render,
        alignment: 0.35,
        duration: Duration.zero,
      );
    });
  }

  void _toggle(String tag) {
    setState(() {
      if (widget.selected.contains(tag)) {
        widget.selected.remove(tag);
        _limitHint = false;
      } else if (widget.selected.length < bgmMaxSearchTags) {
        widget.selected.add(tag);
        _limitHint = false;
      } else {
        _limitHint = true;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final selectedSet = widget.selected.toSet();
    final maxSheetHeight = MediaQuery.sizeOf(context).height * 0.72;

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxSheetHeight),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 12, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 8,
                      runSpacing: 4,
                      children: [
                        Text(
                          context.tr('标签筛选', 'Tag filters'),
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: scheme.surfaceContainerHighest,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            '${widget.selected.length}/$bgmMaxSearchTags',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (widget.selected.isNotEmpty)
                    TextButton(
                      onPressed: () => setState(() {
                        widget.selected.clear();
                        _limitHint = false;
                      }),
                      child: Text(context.tr('清空', 'Clear')),
                    ),
                  FilledButton.tonal(
                    key: const ValueKey('bgm-tag-sheet-apply'),
                    onPressed: () => Navigator.pop(context),
                    child: Text(context.tr('完成', 'Done')),
                  ),
                ],
              ),
            ),
            if (_limitHint)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
                child: Text(
                  context.tr(
                    '最多同时组合 $bgmMaxSearchTags 个标签，点已选标签可取消。',
                    'Up to $bgmMaxSearchTags tags can be combined at once.',
                  ),
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: scheme.error,
                  ),
                ),
              ),
            if (widget.selected.isNotEmpty) ...[
              NouveauScrollStrip(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                children: [
                  for (final tag in widget.selected)
                    _ActiveFilterChip(
                      label: tag,
                      onTap: () {
                        final kind = BgmTagKind.matchOrNull(tag);
                        if (kind != null) setState(() => _activeKind = kind);
                      },
                      onRemove: () => _toggle(tag),
                    ),
                ],
              ),
              const SizedBox(height: 8),
            ],
            NouveauScrollStrip(
              key: const ValueKey('bgm-tag-sheet-tabs'),
              padding: const EdgeInsets.symmetric(horizontal: 16),
              children: [
                for (final kind in BgmTagKind.values)
                  () {
                    final count = bgmTagsForKind(widget.selected, kind).length;
                    final title = context.tr(kind.zh, kind.en);
                    return NouveauSelectablePill(
                      key: kind == _activeKind
                          ? _activeTabKey
                          : ValueKey('bgm-tag-tab-${kind.name}'),
                      label: count > 0 ? '$title · $count' : title,
                      selected: kind == _activeKind,
                      onTap: () => setState(() => _activeKind = kind),
                    );
                  }(),
              ],
            ),
            const SizedBox(height: 10),
            const Divider(height: 1),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final tag in _activeKind.tags)
                      NouveauSelectablePill(
                        label: tag,
                        selected: selectedSet.contains(tag),
                        onTap: () => _toggle(tag),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _YearSeasonSheet extends StatefulWidget {
  const _YearSeasonSheet({
    required this.initialYear,
    required this.initialSeason,
    required this.initialMonth,
  });

  final int? initialYear;
  final int? initialSeason;
  final int? initialMonth;

  @override
  State<_YearSeasonSheet> createState() => _YearSeasonSheetState();
}

class _YearSeasonSheetState extends State<_YearSeasonSheet> {
  late int year = widget.initialYear ?? 0;
  late int? season = widget.initialSeason;
  late int? month = widget.initialMonth;

  void _done() => Navigator.pop(context, (
    year: year == 0 ? null : year,
    season: year == 0 ? null : season,
    month: year == 0 || season != null ? null : month,
  ));

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final today = DateTime.now();
    final now = today.year;
    final curSeason = bgmQuarterForMonth(today.month);
    final all = context.tr('不限', 'Any');

    return SafeArea(
      child: ListView(
        shrinkWrap: true,
        padding: EdgeInsets.fromLTRB(
          16,
          0,
          16,
          MediaQuery.viewInsetsOf(context).bottom + 16,
        ),
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  context.tr('年代与季度', 'Year & season'),
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (year > 0)
                TextButton(
                  onPressed: () => Navigator.pop(context, (
                    year: null,
                    season: null,
                    month: null,
                  )),
                  child: Text(all),
                ),
              FilledButton.tonal(
                key: const ValueKey('bgm-year-sheet-apply'),
                onPressed: _done,
                child: Text(context.tr('完成', 'Done')),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              NouveauSelectablePill(
                icon: Icons.calendar_today_rounded,
                label: context.tr(
                  '本季 ($now ${_seasonShortLabel(context, curSeason)})',
                  'This season ($now ${_seasonShortLabel(context, curSeason)})',
                ),
                selected: year == now && season == curSeason,
                onTap: () => setState(() {
                  year = now;
                  season = curSeason;
                  month = null;
                }),
              ),
              for (int y = now; y >= now - 7; y--)
                NouveauSelectablePill(
                  label: '$y',
                  selected: year == y && season == null && month == null,
                  onTap: () => setState(() {
                    if (year == y && season == null && month == null) {
                      year = 0;
                    } else {
                      year = y;
                      season = null;
                      month = null;
                    }
                  }),
                ),
            ],
          ),
          BgmLabel(context.tr('季度', 'Season')),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              NouveauSelectablePill(
                label: all,
                selected: season == null && month == null,
                onTap: () => setState(() {
                  season = null;
                  month = null;
                }),
              ),
              for (int q = 1; q <= 4; q++)
                NouveauSelectablePill(
                  label: _seasonFullLabel(context, q),
                  selected: year > 0 && season == q,
                  onTap: () => setState(() {
                    if (year == 0) year = now;
                    season = season == q ? null : q;
                    month = null;
                  }),
                ),
            ],
          ),
          const SizedBox(height: 14),
          DropdownButtonFormField<int>(
            key: ValueKey(year),
            initialValue: year,
            decoration: InputDecoration(
              labelText: context.tr('更多年份', 'More years'),
            ),
            menuMaxHeight: 320,
            items: [
              DropdownMenuItem(value: 0, child: Text(all)),
              for (int y = now + 1; y >= 1900; y--)
                DropdownMenuItem(value: y, child: Text('$y')),
            ],
            onChanged: (v) => setState(() {
              year = v ?? 0;
              if (year == 0) {
                season = null;
                month = null;
              }
            }),
          ),
        ],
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
  late int? season = widget.initial.season;
  static const int _collapsedTagLimit = 8;

  late final tag = TextEditingController(text: widget.initial.tag);
  BgmTagKind _tagKind = BgmTagKind.genre;
  bool _tagsExpanded = false;

  @override
  void dispose() {
    tag.dispose();
    super.dispose();
  }

  void _toggleTag(String value) {
    final current = bgmParseTags(tag.text);
    if (current.contains(value)) {
      current.remove(value);
    } else if (current.length < bgmMaxSearchTags) {
      current.add(value);
    }
    setState(() {
      tag.text = current.join(', ');
    });
  }

  void _apply() {
    final t = tag.text.trim();
    if (BangumiLink.sensitive(t) || t.contains('://')) {
      tag.clear();
      return;
    }
    Navigator.pop(context, (
      year: year == 0 ? null : year,
      season: year == 0 ? null : season,
      month: year == 0 || month == 0 ? null : month,
      tag: bgmFormatTags(bgmParseTags(t)),
      rating: rating,
      votes: votes,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final today = DateTime.now();
    final now = today.year;
    final all = context.tr('不限', 'Any');
    final parsedTags = bgmParseTags(tag.text);
    final selectedTags = parsedTags.toSet();
    final curSeason = bgmQuarterForMonth(today.month);
    final kindTags = _tagKind.tags;
    final canCollapse = kindTags.length > _collapsedTagLimit;
    final visibleTags = !canCollapse || _tagsExpanded
        ? kindTags
        : [
            ...kindTags.take(_collapsedTagLimit),
            // Keep selected tags visible even when the category is collapsed.
            for (final value in kindTags.skip(_collapsedTagLimit))
              if (selectedTags.contains(value)) value,
          ];
    final hiddenCount = kindTags.length - visibleTags.length;
    final maxSheetHeight = MediaQuery.sizeOf(context).height * 0.85;
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;

    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(bottom: bottomInset),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxSheetHeight),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 12, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        context.tr('筛选', 'Filters'),
                        style: theme.textTheme.titleLarge,
                      ),
                    ),
                    TextButton(
                      onPressed: () => Navigator.pop(context, _none),
                      child: Text(context.tr('重置', 'Reset')),
                    ),
                  ],
                ),
              ),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
                  children: [
                    DropdownButtonFormField<int>(
                      key: ValueKey(year),
                      initialValue: year,
                      decoration: InputDecoration(
                        labelText: context.tr('年份', 'Year'),
                        isDense: true,
                      ),
                      menuMaxHeight: 340,
                      items: [
                        DropdownMenuItem(value: 0, child: Text(all)),
                        for (int y = now + 1; y >= 1900; y--)
                          DropdownMenuItem(value: y, child: Text('$y')),
                      ],
                      onChanged: (v) => setState(() {
                        year = v ?? 0;
                        if (year == 0) {
                          season = null;
                          month = 0;
                        }
                      }),
                    ),
                    if (!widget.local) ...[
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          NouveauSelectablePill(
                            label: context.tr('本季', 'Season'),
                            selected: year == now && season == curSeason,
                            onTap: () => setState(() {
                              year = now;
                              season = curSeason;
                              month = 0;
                            }),
                          ),
                          for (int q = 1; q <= 4; q++)
                            NouveauSelectablePill(
                              label: _seasonFullLabel(context, q),
                              selected: year > 0 && season == q,
                              onTap: () => setState(() {
                                if (year == 0) year = now;
                                season = season == q ? null : q;
                                month = 0;
                              }),
                            ),
                        ],
                      ),
                      if (year > 0) ...[
                        BgmLabel(context.tr('精确月份', 'Exact month')),
                        NouveauTabs<int>.segmented(
                          selected: month,
                          options: {
                            0: all,
                            for (int i = 1; i <= 12; i++) i: '$i',
                          },
                          onSelect: (n) => setState(() {
                            month = n;
                            if (n > 0) season = null;
                          }),
                        ),
                      ],
                      const SizedBox(height: 14),
                      TextField(
                        controller: tag,
                        maxLength: 96,
                        onChanged: (_) => setState(() {}),
                        decoration: InputDecoration(
                          isDense: true,
                          labelText: context.tr(
                            '标签，用逗号分隔 (${parsedTags.length}/$bgmMaxSearchTags)',
                            'Tags, comma-separated (${parsedTags.length}/$bgmMaxSearchTags)',
                          ),
                          counterText: '',
                          hintText: '原创, 科幻, 治愈',
                        ),
                      ),
                      const SizedBox(height: 10),
                      NouveauScrollStrip(
                        children: [
                          for (final kind in BgmTagKind.values)
                            () {
                              final count = bgmTagsForKind(
                                parsedTags,
                                kind,
                              ).length;
                              final title = context.tr(kind.zh, kind.en);
                              return NouveauSelectablePill(
                                label: count > 0 ? '$title · $count' : title,
                                selected: kind == _tagKind,
                                onTap: () => setState(() {
                                  _tagKind = kind;
                                  _tagsExpanded = false;
                                }),
                              );
                            }(),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final value in visibleTags)
                            NouveauSelectablePill(
                              label: value,
                              selected: selectedTags.contains(value),
                              onTap: () => _toggleTag(value),
                            ),
                          if (canCollapse)
                            ActionChip(
                              key: const ValueKey('bgm-filters-toggle-tags'),
                              visualDensity: VisualDensity.compact,
                              materialTapTargetSize:
                                  MaterialTapTargetSize.shrinkWrap,
                              avatar: Icon(
                                _tagsExpanded
                                    ? Icons.expand_less_rounded
                                    : Icons.expand_more_rounded,
                                size: 17,
                                color: scheme.primary,
                              ),
                              label: Text(
                                _tagsExpanded
                                    ? context.tr('收起', 'Show less')
                                    : context.tr(
                                        '展开全部 (+$hiddenCount)',
                                        'Show all (+$hiddenCount)',
                                      ),
                                style: theme.textTheme.labelMedium?.copyWith(
                                  color: scheme.primary,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              onPressed: () => setState(
                                () => _tagsExpanded = !_tagsExpanded,
                              ),
                            ),
                        ],
                      ),
                      BgmLabel(context.tr('最低评分', 'Minimum rating')),
                      NouveauTabs<int>.segmented(
                        options: {0: all, for (int n = 5; n <= 9; n++) n: '$n'},
                        selected: rating,
                        onSelect: (n) => setState(() => rating = n),
                      ),
                      BgmLabel(context.tr('最少评分人数', 'Minimum votes')),
                      NouveauTabs<int>.segmented(
                        options: {
                          0: all,
                          for (final n in [100, 500, 1000, 5000]) n: '$n',
                        },
                        selected: votes,
                        onSelect: (n) => setState(() => votes = n),
                      ),
                    ],
                  ],
                ),
              ),
              const Divider(height: 1),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 14),
                child: FilledButton(
                  key: const ValueKey('bgm-filters-apply'),
                  onPressed: _apply,
                  child: Text(context.tr('查看结果', 'Show results')),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
