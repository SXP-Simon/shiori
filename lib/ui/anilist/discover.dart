import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/data/anilist/anilist_link.dart';
import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/state/app_controller.dart';

import 'cast.dart';
import 'common.dart';
import 'navigation.dart';

const aniListCategories = {
  AniListKind.anime: '动画',
  AniListKind.manga: '漫画',
  AniListKind.character: '角色',
  AniListKind.staff: '声优与制作',
  AniListKind.studio: '公司',
  AniListKind.user: '用户',
};

class AniListSearchNotice extends StatelessWidget {
  const AniListSearchNotice({
    super.key,
    required this.issue,
    required this.onReset,
  });

  final AniListSearchIssue issue;
  final VoidCallback onReset;

  @override
  Widget build(BuildContext context) {
    final (title, subtitle) = switch (issue) {
      AniListSearchIssue.authorization => (
        '已移除授权信息',
        '请在「连接 AniList」中完成授权。请勿分享含令牌的链接。',
      ),
      AniListSearchIssue.unsupported => (
        '暂不支持此 AniList 链接',
        '请检查链接是否完整，或输入关键词搜索。',
      ),
      AniListSearchIssue.external => (
        '无法打开这个链接',
        '请粘贴来自 anilist.co 的链接，或输入关键词搜索。',
      ),
      AniListSearchIssue.multiple => ('检测到多个链接', '请单独粘贴要打开的链接。'),
      AniListSearchIssue.mediaOnly => ('请选择动画或漫画', '请粘贴作品链接，或输入作品名搜索。'),
    };
    return NouveauCrestEmptyState(
      title: title,
      subtitle: subtitle,
      bottomPadding: 24,
      crestSize: 56,
      actionLabel: issue == AniListSearchIssue.authorization ? '返回搜索' : '清除链接',
      actionIcon: Icons.search_rounded,
      onAction: onReset,
    );
  }
}

class AniListDiscover extends StatefulWidget {
  const AniListDiscover({
    super.key,
    required this.controller,
    this.initialKind = AniListKind.anime,
    this.initialSection = '',
    this.initialQuery = const {},
    this.bottom = 32,
    this.refresh = 0,
    this.onSelectMedia,
    this.previewAnimeOnly = false,
  });
  final AppController controller;
  final AniListKind initialKind;
  final String initialSection;
  final Map<String, String> initialQuery;
  final double bottom;
  final int refresh;

  /// When supplied, reuse discovery as a media picker for recommendations.
  final ValueChanged<AniListMediaInfo>? onSelectMedia;
  final bool previewAnimeOnly;

  @override
  State<AniListDiscover> createState() => _AniListDiscoverState();
}

class _AniListDiscoverState extends State<AniListDiscover> {
  static const _seasons = ['WINTER', 'SPRING', 'SUMMER', 'FALL'];
  final _search = TextEditingController();
  Timer? _debounce;
  late AniListKind _kind;
  String _mode = 'trending';
  late AniListSearchInput _input;
  String get _query => _input.keyword ?? '';
  int _request = 0;
  bool _selecting = false;
  bool _birthdays = false;
  Map<String, String> _filters = {};
  AppController get controller => widget.controller;
  Map<String, String> get _modes => {
    'trending': '正在热播',
    if (_kind == AniListKind.anime) ...{
      'this-season': '本季人气',
      'next-season': '下季新番',
    },
    'popular': '历年人气',
    'top-100': '评分前百',
    if (_kind == AniListKind.manga) 'top-manhwa': '韩漫排行',
    if (_kind == AniListKind.anime) 'top-movies': '剧场版',
    'favorites': '最多喜欢',
  };

  @override
  void initState() {
    super.initState();
    _kind = widget.initialKind;
    final initial = widget.initialQuery['search']?.trim() ?? '';
    _input = _parse(initial);
    if (!_input.sensitive) _search.text = initial;
    if (_modes.containsKey(widget.initialSection)) {
      _mode = widget.initialSection;
    }
    for (final entry in widget.initialQuery.entries) {
      final key = switch (entry.key) {
        'genres' => 'genre',
        'tags' => 'tag',
        'seasonYear' => 'year',
        'countryOfOrigin' => 'country',
        _ => entry.key,
      };
      final value = entry.value.trim();
      if (value.isEmpty) continue;
      if (key == 'genre' || key == 'tag') _filters[key] = value;
      if (key == 'year' && RegExp(r'^\d{4}$').hasMatch(value)) {
        _filters[key] = value;
      }
      if (_options(key).containsKey(value.toUpperCase())) {
        _filters[key] = value.toUpperCase();
      }
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  Map<String, String> _options(String key) {
    final anime = _kind == AniListKind.anime;
    final now = DateTime.now();
    return switch (key) {
      'format' => {
        for (final f
            in anime
                ? ['TV', 'TV_SHORT', 'MOVIE', 'OVA', 'ONA', 'SPECIAL', 'MUSIC']
                : ['MANGA', 'NOVEL', 'ONE_SHOT'])
          f: aniListLabel(f),
      },
      'status' => {
        for (final s in [
          'RELEASING',
          'FINISHED',
          'NOT_YET_RELEASED',
          'HIATUS',
          'CANCELLED',
        ])
          s: aniListLabel(s),
      },
      'year' => {
        for (int year = now.year + 1; year >= 1940; year--) '$year': '$year',
      },
      'season' => {
        if (anime)
          for (final s in _seasons) s: aniListLabel(s),
      },
      'country' => const {'JP': '日本', 'KR': '韩国', 'CN': '中国', 'TW': '中国台湾'},
      'genre' => aniListGenres,
      _ => const <String, String>{},
    };
  }

  Future<void> _showFilters() async {
    FocusScope.of(context).unfocus();
    final changes = {..._filters};
    final groups = {
      'genre': '题材',
      'year': '年份',
      if (_kind == AniListKind.anime) 'season': '季度',
      'format': '类型',
      'status': '状态',
      'country': '地区',
    };
    final updated = await showNouveauGlassBottomSheet<Map<String, String>>(
      context: context,
      title: '作品筛选',
      titleIcon: Icons.tune_rounded,
      child: StatefulBuilder(
        builder: (sheet, update) {
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              NouveauFilterPanel(
                isOpen: true,
                horizontalPadding: 0,
                groups: [
                  for (final group in groups.entries)
                    NouveauFilterGroupData(
                      label: group.value,
                      options: [
                        const NouveauFilterOption(value: '', label: '全部'),
                        for (final entry in _options(group.key).entries)
                          NouveauFilterOption(
                            value: entry.key,
                            label: entry.value,
                          ),
                      ],
                      selectedValues: {changes[group.key] ?? ''},
                      onToggle: (v) => update(() {
                        if (v.isEmpty || changes[group.key] == v) {
                          changes.remove(group.key);
                        } else {
                          changes[group.key] = v;
                        }
                      }),
                    ),
                ],
                onReset: () => update(changes.clear),
              ),
              if (changes.containsKey('tag'))
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: NouveauSectionLinkPill(
                    label: '移除标签 · ${changes['tag']}',
                    onTap: () => update(() {
                      changes.remove('tag');
                    }),
                  ),
                ),
              NouveauVineButton(
                label: '应用筛选',
                icon: Icons.check_rounded,
                onPressed: () => Navigator.pop(sheet, changes),
              ),
            ],
          );
        },
      ),
    );
    if (updated != null && mounted) {
      setState(() {
        _filters = updated;
        if (_mode == 'this-season' ||
            _mode == 'next-season' ||
            _mode == 'top-movies' ||
            _mode == 'top-manhwa') {
          _mode = 'popular';
        }
      });
    }
  }

  AniListSearchInput _parse(String value) =>
      AniListSearchInput.parse(value, mediaOnly: widget.onSelectMedia != null);

  void _commit(AniListSearchInput next) {
    _debounce?.cancel();
    if (next.sensitive) _search.clear();
    setState(() {
      _input = next;
      _selecting = false;
    });
  }

  void _onChanged(String value) {
    _debounce?.cancel();
    _request++;
    if (_selecting) setState(() => _selecting = false);
    final next = _parse(value);
    if (next.keyword == null) {
      _commit(next);
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 420), () => _commit(next));
  }

  void _clear() {
    _request++;
    _search.clear();
    _commit(_parse(''));
  }

  Future<void> _submit(String value) async {
    if (_selecting || (_input.sensitive && value.isEmpty)) return;
    _commit(_parse(value));
    final link = _input.link;
    if (link == null) return;
    FocusScope.of(context).unfocus();
    final select = widget.onSelectMedia;
    if (select == null) {
      await pushAniListPage(context, aniListLinkPage(controller, link));
      return;
    }
    final request = ++_request;
    final epoch = controller.aniListSession.epoch;
    setState(() => _selecting = true);
    try {
      final media = await controller.anilist.fetchMedia(
        id: link.id,
        token: controller.anilistToken,
      );
      if (!mounted ||
          request != _request ||
          epoch != controller.aniListSession.epoch) {
        return;
      }
      if (media == null ||
          media.id != link.id ||
          media.kind.name != link.page ||
          media.isAdult) {
        aniListToast(context, '未找到对应作品，请检查链接');
        return;
      }
      if (widget.previewAnimeOnly && media.isManga) {
        aniListToast(context, '请选择动画作品');
        return;
      }
      if (!widget.previewAnimeOnly && media.details.recommendationBlocked) {
        aniListToast(context, '这部作品暂不接受推荐');
        return;
      }
      select(media);
    } catch (e) {
      if (mounted &&
          request == _request &&
          epoch == controller.aniListSession.epoch) {
        aniListToast(context, aniListError(e));
      }
    } finally {
      if (mounted && request == _request) setState(() => _selecting = false);
    }
  }

  Future<AniListPage<AniListMediaInfo>> _media(int page) async {
    final now = DateTime.now();
    final quarter = (now.month - 1) ~/ 3 + (_mode == 'next-season' ? 1 : 0);
    final seasonal =
        (_mode == 'this-season' || _mode == 'next-season') && _query.isEmpty;
    final sort = switch (_mode) {
      'trending' => 'TRENDING_DESC',
      'top-100' || 'top-movies' || 'top-manhwa' => 'SCORE_DESC',
      'favorites' => 'FAVOURITES_DESC',
      _ => 'POPULARITY_DESC',
    };
    final season = seasonal ? _seasons[quarter % 4] : _filters['season'];
    final year = seasonal
        ? now.year + quarter ~/ 4
        : int.tryParse(_filters['year'] ?? '');
    final format = _mode == 'top-movies' && _query.isEmpty
        ? 'MOVIE'
        : _filters['format'];
    final token = controller.anilistToken;
    final top100 = _mode == 'top-100' && _query.isEmpty;
    final pageData = await controller.anilist.browseMedia(
      kind: _kind,
      perPage: top100 ? 25 : 24,
      country: _mode == 'top-manhwa' && _query.isEmpty
          ? 'KR'
          : _filters['country'],
      sort: sort,
      search: _query,
      season: season,
      seasonYear: year,
      page: page,
      token: token,
      format: format,
      status: _filters['status'],
      tag: _filters['tag'],
      genre: _filters['genre'],
    );
    return top100 && page >= 4 ? AniListPage(pageData.items) : pageData;
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final inset = NouveauPosterLayout.inset(box.maxWidth);
      final compact =
          box.maxHeight < 240 || MediaQuery.viewInsetsOf(context).bottom > 0;
      final key = (
        _kind,
        _mode,
        _query,
        _filters,
        _birthdays,
        widget.refresh,
        controller.aniListSession.epoch,
      );
      final header = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!widget.previewAnimeOnly)
            AniListTabs<AniListKind>(
              values: widget.onSelectMedia == null
                  ? aniListCategories
                  : const {AniListKind.anime: '动画', AniListKind.manga: '漫画'},
              value: _kind,
              padding: EdgeInsets.fromLTRB(inset, 4, inset, 10),
              onChanged: (kind) => setState(() {
                _kind = kind;
                _filters = {};
                _birthdays = false;
                _mode = 'trending';
                _debounce?.cancel();
                _input = _parse(_search.text);
              }),
            ),
          if (_kind.isMedia && _filters.isNotEmpty)
            Padding(
              padding: EdgeInsets.fromLTRB(inset, 0, inset, 12),
              child: Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  for (final entry in _filters.entries)
                    NouveauTheaterRoutePill(
                      label: _options(entry.key)[entry.value] ?? entry.value,
                      highlighted: true,
                      icon: Icons.close_rounded,
                      onTap: () => setState(
                        () => _filters = {..._filters}..remove(entry.key),
                      ),
                    ),
                ],
              ),
            ),
          if (_kind.isMedia && _query.isEmpty && !compact)
            AniListTabs<String>(
              values: _modes,
              value: _mode,
              padding: EdgeInsets.fromLTRB(inset, 0, inset, 10),
              onChanged: (value) => setState(() {
                _mode = value;
                _filters = {..._filters};
                if (value == 'this-season' || value == 'next-season') {
                  _filters.removeWhere((k, _) => k == 'year' || k == 'season');
                }
                if (value == 'top-movies') _filters.remove('format');
                if (value == 'top-manhwa') _filters.remove('country');
              }),
            )
          else if (_kind.isPerson && _query.isEmpty && !compact)
            AniListTabs<bool>(
              values: const {false: '人气排行', true: '今日生日'},
              value: _birthdays,
              padding: EdgeInsets.fromLTRB(inset, 0, inset, 10),
              onChanged: (v) => setState(() => _birthdays = v),
            ),
        ],
      );
      final issue = _input.issue;
      final link = _input.link;
      final results = _kind.isMedia
          ? AniListPagedView<AniListMediaInfo>(
              requestKey: key,
              load: _media,
              posters: true,
              bottom: widget.bottom,
              header: header,
              emptyLabel: '没有匹配作品，试试罗马音或调整筛选',
              itemBuilder: (context, media) => NouveauPosterCard(
                title:
                    controller.titleLanguage == TitleLanguage.jp &&
                        media.romajiTitle.isNotEmpty
                    ? media.romajiTitle
                    : media.bestTitle,
                posterUrl: media.coverUrl,
                fallbackUrl: media.bannerUrl,
                badgeFallback: media.averageScore != null
                    ? '★ ${media.averageScore}%'
                    : aniListLabel(media.format),
                onTap: widget.onSelectMedia != null
                    ? () => widget.onSelectMedia!(media)
                    : () => openAniListRef(context, controller, media.ref),
              ),
            )
          : AniListPagedView<AniListRef>(
              requestKey: key,
              header: header,
              columns: true,
              bottom: widget.bottom,
              emptyLabel: _kind == AniListKind.user && _query.isEmpty
                  ? '输入 AniList 用户名或粘贴主页链接'
                  : '没有匹配的${_kind.label}',
              load: (page) => controller.anilist.browsePeople(
                kind: _kind,
                search: _query,
                birthdays: _birthdays && _query.isEmpty,
                page: page,
                token: controller.anilistToken,
              ),
              itemBuilder: (context, ref) => AniListCreditCard(
                controller: controller,
                primary: ref,
                caption: [
                  if (ref.subtitle.isNotEmpty) aniListLabel(ref.subtitle),
                  if (ref.favourites != null)
                    '${aniListCount(ref.favourites!)} 人喜欢',
                ].join(' · '),
              ),
            );
      return Column(
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(inset, 0, inset, 8),
            child: NouveauSearchBar(
              controller: _search,
              showFilterButton: _kind.isMedia,
              activeFilterCount: _filters.length,
              filtersHighlighted: _filters.isNotEmpty,
              onToggleFilters: _showFilters,
              hintText: widget.previewAnimeOnly
                  ? '搜索动画或粘贴 AniList 作品链接'
                  : widget.onSelectMedia != null
                  ? '搜索想推荐的${aniListCategories[_kind]}'
                  : '搜索${aniListCategories[_kind]}或粘贴 AniList 链接',
              onChanged: _onChanged,
              onClear: _clear,
              onSubmitted: _submit,
            ),
          ),
          Expanded(
            child: issue != null
                ? AniListSearchNotice(issue: issue, onReset: _clear)
                : link == null
                ? results
                : ListView(
                    padding: EdgeInsets.symmetric(horizontal: inset),
                    children: [
                      PrismGroupedCard(
                        children: [
                          PrismListRow(
                            title: widget.onSelectMedia == null
                                ? '在 Shiori 打开'
                                : '选择此作品',
                            subtitle: '已识别 AniList 链接',
                            leading: const PrismGlyphBadge(
                              icon: Icons.link_rounded,
                            ),
                            trailing: _selecting
                                ? const SizedBox.square(
                                    dimension: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(Icons.chevron_right_rounded),
                            onTap: () => _submit(_search.text),
                          ),
                        ],
                      ),
                    ],
                  ),
          ),
        ],
      );
    },
  );
}
