import 'package:flutter/material.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/widgets/anilist_sheets.dart';

import 'cast.dart';
import 'common.dart';
import 'detail_widgets.dart';
import 'discover.dart';
import 'favourite_order.dart';
import 'navigation.dart';
import 'package:shiori/ui/widgets/shiori_toast.dart';
import 'tracking_score.dart';

class AniListFavourites extends StatefulWidget {
  const AniListFavourites({
    super.key,
    required this.controller,
    required this.userId,
    this.bottom = 32,
    this.refresh = 0,
  });
  final AppController controller;
  final int userId;
  final double bottom;
  final int refresh;
  @override
  State<AniListFavourites> createState() => _AniListFavouritesState();
}

class _AniListFavouritesState extends State<AniListFavourites> {
  AniListKind _kind = AniListKind.anime;
  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final session = controller.aniListSession;
    return ListenableBuilder(
      listenable: session,
      builder: (context, _) => LayoutBuilder(
        builder: (context, box) {
          final mine =
              widget.userId == controller.anilistUser?.id &&
              controller.isAniListAuthenticated;
          final inset = NouveauPosterLayout.inset(box.maxWidth);
          return AniListPagedView<AniListRef>(
            requestKey: (
              controller,
              widget.userId,
              session.epoch,
              _kind,
              widget.refresh,
              mine ? session.favouritesRevision : 0,
            ),
            header: Padding(
              padding: EdgeInsets.fromLTRB(inset, 4, inset, 14),
              child: Row(
                children: [
                  Expanded(
                    child: AniListTabs<AniListKind>(
                      values: {...aniListCategories(context)}
                        ..remove(AniListKind.user),
                      value: _kind,
                      onChanged: (v) => setState(() => _kind = v),
                    ),
                  ),
                  if (mine)
                    IconButton.filledTonal(
                      tooltip: context.tr('调整喜欢顺序', 'Reorder favorites'),
                      visualDensity: VisualDensity.compact,
                      icon: const Icon(Icons.swap_vert_rounded),
                      onPressed: () => openAniListFavouriteOrder(
                        context,
                        controller,
                        userId: widget.userId,
                        kind: _kind,
                      ),
                    ),
                ],
              ),
            ),
            posters: _kind.isMedia,
            columns: !_kind.isMedia,
            bottom: widget.bottom,
            emptyLabel: (context.isChinese
                ? '还没有喜欢的${_kind.label}'
                : 'No favorite ${_kind.nameFor(chinese: false).toLowerCase()} yet'),
            load: (page) => controller.anilist.fetchFavourites(
              userId: widget.userId,
              kind: _kind,
              page: page,
              token: controller.anilistToken,
            ),
            itemBuilder: (context, ref) => _kind.isMedia
                ? NouveauPosterCard(
                    title: ref.name,
                    posterUrl: ref.imageUrl,
                    badgeFallback: aniListLabel(
                      ref.subtitle,
                      chinese: context.isChinese,
                    ),
                    onTap: () => openAniListRef(context, controller, ref),
                  )
                : AniListCreditCard(
                    controller: controller,
                    primary: ref,
                    caption: ref.favourites == null
                        ? ''
                        : (context.isChinese
                              ? '${aniListCount(context, ref.favourites!)} 人喜欢'
                              : '${aniListCount(context, ref.favourites!)} favorites'),
                  ),
          );
        },
      ),
    );
  }
}

class AniListLibrary extends StatefulWidget {
  const AniListLibrary({
    super.key,
    required this.controller,
    required this.userId,
    this.initialManga = false,
    this.initialStatus,
    this.onKindChanged,
    this.onStatusChanged,
    this.bottom = 32,
    this.refresh = 0,
  });
  final AppController controller;
  final int userId;
  final double bottom;
  final bool initialManga;
  final AniListMediaStatus? initialStatus;
  final ValueChanged<AniListKind>? onKindChanged;
  final ValueChanged<AniListMediaStatus?>? onStatusChanged;
  final int refresh;

  @override
  State<AniListLibrary> createState() => _AniListLibraryState();
}

class _AniListLibraryState extends State<AniListLibrary> {
  AniListKind get _initialKind =>
      widget.initialManga ? AniListKind.manga : AniListKind.anime;
  late AniListKind _kind = _initialKind;
  final _search = TextEditingController();
  String _sort = 'updated';
  late AniListMediaStatus? _filter = widget.initialStatus;
  (int, String)? _selection;
  (AppController, int, int)? _opening;
  String get _group =>
      _selection?.$1 == controller.aniListSession.epoch ? _selection!.$2 : '';
  final _writing = <(AppController, int, int)>{};
  bool _sortByVolumes = false;
  bool get _bookList => _kind == AniListKind.manga;
  String get _selectedSort => _bookList && _sortByVolumes ? 'volumes' : _sort;
  AppController get controller => widget.controller;
  bool get _mine =>
      controller.isAniListAuthenticated &&
      widget.userId == controller.anilistUser?.id;

  @override
  void didUpdateWidget(covariant AniListLibrary oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != controller ||
        oldWidget.userId != widget.userId ||
        (oldWidget.initialManga != widget.initialManga &&
            _kind != _initialKind)) {
      _kind = _initialKind;
      _filter = widget.initialStatus;
      _selection = null;
      _opening = null;
      _search.clear();
    } else if (oldWidget.initialStatus != widget.initialStatus &&
        _filter != widget.initialStatus) {
      _filter = widget.initialStatus;
      _selection = null;
      _search.clear();
    }
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _edit(AniListListItem item) async {
    final key = (controller, controller.aniListSession.epoch, item.mediaId);
    if (!_mine || _opening == key || _writing.contains(key)) return;
    bool current() =>
        mounted &&
        _opening == key &&
        _mine &&
        item.kind == _kind &&
        key.$1 == controller &&
        key.$2 == controller.aniListSession.epoch &&
        TickerMode.of(context) &&
        ModalRoute.isCurrentOf(context) == true;
    setState(() => _opening = key);
    try {
      final media = await controller.aniListSession.fetchEntryForEdit(
        token: controller.anilistToken,
        item: item,
        isCurrent: current,
      );
      if (media == null || !mounted || !current()) return;
      if (controller.aniListSession.entry(media)?.id != item.entryId) {
        showErrorToast(
          context,
          context.tr('记录已变更，请刷新列表', 'This entry changed. Refresh the list.'),
        );
        return;
      }
      setState(() => _opening = null);
      await showAniListEntrySheet(context, controller, media);
    } catch (e) {
      if (mounted && current()) {
        showErrorToast(context, aniListError(context, e));
      }
    } finally {
      if (mounted && _opening == key) setState(() => _opening = null);
    }
  }

  Future<AniListProgressUnit?> _chooseUnit(AniListListItem item) {
    String change(int value, int? total) =>
        '$value → ${value + 1}${total == null ? '' : ' / $total'}';
    return showNouveauSelectOptionSheet<AniListProgressUnit?>(
      context: context,
      title: context.tr('更新阅读进度', 'Reading progress'),
      titleIcon: Icons.auto_stories_outlined,
      badgeText: context.tr('选择后同步', 'Sync on tap'),
      selectedValue: null,
      options: [
        if (AniListProgressUnit.chapter.canIncrement(item))
          NouveauSelectOption(
            value: AniListProgressUnit.chapter,
            label: context.tr('增加 1 话', 'Add 1 chapter'),
            icon: Icons.article_outlined,
            tag: change(item.progress, item.totalEpisodes),
          ),
        if (AniListProgressUnit.volume.canIncrement(item))
          NouveauSelectOption(
            value: AniListProgressUnit.volume,
            label: context.tr('增加 1 卷', 'Add 1 volume'),
            icon: Icons.menu_book_outlined,
            tag: change(item.progressVolumes, item.totalVolumes),
          ),
      ],
    );
  }

  Future<void> _increment(AniListListItem item) async {
    final session = controller.aniListSession;
    final epoch = session.epoch;
    final key = (controller, epoch, item.mediaId);
    if (!_mine || !_writing.add(key)) return;
    bool current() =>
        session == controller.aniListSession &&
        epoch == session.epoch &&
        _mine &&
        item.kind == _kind;
    setState(() {});
    try {
      final unit = item.kind == AniListKind.manga
          ? await _chooseUnit(item)
          : AniListProgressUnit.episode;
      if (unit == null || !mounted || !current()) return;
      if (!TickerMode.of(context) ||
          ModalRoute.of(context)?.isCurrent != true) {
        return;
      }
      final saved = await controller.incrementAniListProgress(item, unit);
      if (mounted && current() && saved != null) {
        final count = switch (unit) {
          AniListProgressUnit.episode => '${saved.progress}',
          AniListProgressUnit.chapter =>
            '${saved.progress} ${context.tr('话', 'ch')}',
          AniListProgressUnit.volume =>
            '${saved.progressVolumes} ${context.tr('卷', 'vol')}',
        };
        showSuccessToast(
          context,
          '${item.title} · ${saved.status.labelFor(item.kind, chinese: context.isChinese)} $count',
        );
      }
    } catch (e) {
      if (mounted && current()) {
        showErrorToast(context, aniListError(context, e));
      }
    } finally {
      if (mounted) setState(() => _writing.remove(key));
    }
  }

  int _compare(AniListListItem a, AniListListItem b) {
    final primary = switch (_selectedSort) {
      'name' => a.title.compareTo(b.title),
      'score' => b.score.compareTo(a.score),
      'priority' => b.priority.compareTo(a.priority),
      'progress' => b.progress.compareTo(a.progress),
      'volumes' => b.progressVolumes.compareTo(a.progressVolumes),
      _ => 0,
    };
    if (primary != 0) return primary;
    final updated = b.updatedAt.compareTo(a.updatedAt);
    return updated == 0 ? a.mediaId.compareTo(b.mediaId) : updated;
  }

  @override
  Widget build(BuildContext context) {
    final session = controller.aniListSession;
    return ListenableBuilder(
      listenable: session,
      builder: (context, _) => LayoutBuilder(
        builder: (context, box) {
          final inset = aniListInset(box.maxWidth);
          final compact = box.maxHeight < 250;
          final controls = Padding(
            padding: EdgeInsets.fromLTRB(inset, 4, inset, 10),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              runSpacing: 8,
              spacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                AniListTabs<AniListKind>(
                  values: {
                    AniListKind.anime: context.tr('动画', 'Anime'),
                    AniListKind.manga: context.tr('漫画', 'Manga'),
                  },
                  value: _kind,
                  segmented: true,
                  onChanged: (v) {
                    setState(() {
                      _kind = v;
                      _filter = null;
                      _selection = null;
                      _opening = null;
                      _search.clear();
                    });
                    widget.onKindChanged?.call(v);
                    widget.onStatusChanged?.call(null);
                  },
                ),
                AniListPicker(
                  key: ValueKey(_kind),
                  title: context.tr('列表排序', 'Sort list'),
                  values: {
                    'updated': context.tr('最近更新', 'Recently updated'),
                    'name': context.tr(_bookList ? '按书名' : '按片名', 'Title'),
                    'score': context.tr('按评分', 'Score'),
                    'progress': _bookList
                        ? context.tr('按已读话数', 'Chapters read')
                        : context.tr('按进度', 'Progress'),
                    if (_bookList)
                      'volumes': context.tr('按已读卷数', 'Volumes read'),
                    'priority': context.tr('按优先级', 'Priority'),
                  },
                  selected: _selectedSort,
                  onChanged: (v) => setState(() {
                    // Only books support volumes. Keep the previous shared
                    // sort for anime and restore volumes on return.
                    if (_bookList) _sortByVolumes = v == 'volumes';
                    if (v != 'volumes') _sort = v;
                  }),
                ),
              ],
            ),
          );
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!compact) controls,
              if (box.maxHeight > 100)
                Padding(
                  padding: EdgeInsets.fromLTRB(inset, 0, inset, 6),
                  child: NouveauSearchBar(
                    controller: _search,
                    hintText: context.tr('在列表中搜索', 'Search list'),
                    onClear: () => setState(() {}),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
              Expanded(
                child: AniListResource<List<AniListListItem>>(
                  key: ValueKey((controller, widget.userId, _kind)),
                  revision: widget.refresh + (_mine ? session.listRevision : 0),
                  controller: controller,
                  loading: AniListSkeletonList(
                    header: compact ? controls : null,
                    inset: inset,
                    item: const AniListSkeleton.library(),
                  ),
                  errorBuilder: (context, error, retry) => ListView(
                    children: [
                      if (compact) controls,
                      AniListFailure(error, retry: retry),
                    ],
                  ),
                  load: () => controller.anilist.fetchUserAnimeList(
                    userId: widget.userId,
                    kind: _kind,
                    token: controller.anilistToken,
                  ),
                  builder: (context, items, reload) {
                    final query = _search.text.trim().toLowerCase();
                    final mine = _mine;
                    final counts = <AniListMediaStatus?, int>{};
                    final results = <AniListListItem>[];
                    final groups = <String>{};
                    final group = _group;
                    var changed = false;
                    for (final original in items) {
                      final item = mine ? session.listItem(original) : original;
                      if (item == null) continue;
                      groups.addAll(item.customLists);
                      if ((group.isNotEmpty &&
                              !item.customLists.contains(group)) ||
                          (query.isNotEmpty &&
                              !item.title.toLowerCase().contains(query))) {
                        continue;
                      }
                      counts[null] = (counts[null] ?? 0) + 1;
                      // "All" keeps even a hidden entry reachable. Custom
                      // groups can be narrowed by status independently.
                      final visible =
                          !item.hiddenFromStatusLists || group.isNotEmpty;
                      if (visible) {
                        counts[item.status] = (counts[item.status] ?? 0) + 1;
                      }
                      if (_filter != null &&
                          (!visible || item.status != _filter)) {
                        continue;
                      }
                      if (item.updatedAt != original.updatedAt) changed = true;
                      results.add(item);
                    }
                    if (_selectedSort != 'updated' || changed) {
                      results.sort(_compare);
                    }
                    return RefreshIndicator(
                      onRefresh: reload,
                      child: ListView.separated(
                        key: ValueKey((_selectedSort, query)),
                        padding: EdgeInsets.only(bottom: widget.bottom),
                        physics: const AlwaysScrollableScrollPhysics(),
                        keyboardDismissBehavior:
                            ScrollViewKeyboardDismissBehavior.onDrag,
                        itemCount: results.length + 1,
                        separatorBuilder: (_, _) => const SizedBox(height: 10),
                        itemBuilder: (context, i) {
                          if (i == 0) {
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                if (compact) controls,
                                if (groups.isNotEmpty || group.isNotEmpty)
                                  AniListTabs<String>(
                                    padding: EdgeInsets.symmetric(
                                      horizontal: inset,
                                      vertical: 4,
                                    ),
                                    values: {
                                      '': context.tr('全部分组', 'All groups'),
                                      for (final name in groups) name: name,
                                      if (group.isNotEmpty) group: group,
                                    },
                                    value: group,
                                    onChanged: (v) => setState(() {
                                      _selection = (session.epoch, v);
                                      _opening = null;
                                    }),
                                  ),
                                AniListTabs<AniListMediaStatus?>(
                                  padding: EdgeInsets.symmetric(
                                    horizontal: inset,
                                    vertical: 4,
                                  ),
                                  values: {
                                    null: (context.isChinese
                                        ? '全部 · ${counts[null] ?? 0}'
                                        : 'All · ${counts[null] ?? 0}'),
                                    for (final st in AniListMediaStatus.values)
                                      st: '${st.labelFor(_kind, chinese: context.isChinese)} · ${counts[st] ?? 0}',
                                  },
                                  value: _filter,
                                  onChanged: (v) {
                                    setState(() {
                                      _filter = v;
                                      _opening = null;
                                    });
                                    widget.onStatusChanged?.call(v);
                                  },
                                ),
                                if (results.isEmpty)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 28),
                                    child: NouveauCrestEmptyState(
                                      title: query.isEmpty
                                          ? context.tr(
                                              '该分类下暂无作品',
                                              'No titles in this list',
                                            )
                                          : context.tr(
                                              '没有匹配的作品',
                                              'No matching titles',
                                            ),
                                      crestSize: 60,
                                      bottomPadding: 0,
                                    ),
                                  ),
                              ],
                            );
                          }
                          final item = results[i - 1];
                          return Padding(
                            padding: EdgeInsets.symmetric(horizontal: inset),
                            child: _row(context, item),
                          );
                        },
                      ),
                    );
                  },
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _row(BuildContext context, AniListListItem item) {
    final ref = AniListRef(
      kind: item.kind,
      id: item.mediaId,
      name: item.title,
      imageUrl: item.coverUrl,
    );
    final unit = item.kind == AniListKind.manga
        ? context.tr('话', 'ch')
        : context.tr('集', 'ep');
    final total = item.totalEpisodes;
    final progress =
        '${item.progress}${total != null ? ' / $total' : ''} $unit';
    final volumes = item.totalVolumes;
    final volumeOnly =
        item.kind == AniListKind.manga &&
        item.progress == 0 &&
        item.progressVolumes > 0;
    final barTotal = volumeOnly ? volumes : total;
    final barValue = volumeOnly ? item.progressVolumes : item.progress;
    final scale = AniListScoreScale.resolve(
      _mine && item.viewerScore != null
          ? controller.anilistUser?.scoreFormat
          : null,
    );
    final score = scale == AniListScoreScale.normalized
        ? item.score
        : item.viewerScore!;
    final style = Theme.of(context).textTheme;
    final scheme = context.nouveau.scheme;
    final key = (controller, controller.aniListSession.epoch, item.mediaId);
    final opening = _opening == key;
    final busy = opening || _writing.contains(key);
    return AniListPanel(
      // A second tap on the disabled +1 would otherwise open the detail page.
      onTap: busy ? null : () => openAniListRef(context, controller, ref),
      child: Row(
        children: [
          AniListPortrait(ref, width: 50, height: 70),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: style.titleSmall,
                ),
                const SizedBox(height: 5),
                Text(
                  [
                    item.status.labelFor(item.kind, chinese: context.isChinese),
                    if (!volumeOnly) progress,
                    if (item.kind == AniListKind.manga &&
                        (item.progressVolumes > 0 || volumes != null))
                      '${item.progressVolumes}${volumes != null ? ' / $volumes' : ''} ${context.tr('卷', 'vol')}',
                    if (score > 0) '★ ${scale.label(context, score)}',
                    if (item.priority > 0 &&
                        (_selectedSort == 'priority' ||
                            item.status == AniListMediaStatus.planning))
                      '${context.tr('优先级', 'Priority')} ${item.priority}',
                    if (item.hiddenFromStatusLists)
                      context.tr('已从常规列表隐藏', 'Hidden from status lists'),
                    if (item.isPrivate) context.tr('私密', 'Private'),
                  ].join(' · '),
                  style: style.labelSmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                if (barTotal != null && barTotal > 0) ...[
                  const SizedBox(height: 8),
                  LinearProgressIndicator(
                    value: (barValue / barTotal).clamp(0, 1),
                    minHeight: 4,
                    borderRadius: BorderRadius.circular(8),
                  ),
                ],
              ],
            ),
          ),
          if (_mine) ...[
            const SizedBox(width: 6),
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: context.tr('编辑记录', 'Edit entry'),
                  visualDensity: VisualDensity.compact,
                  onPressed: busy ? null : () => _edit(item),
                  icon: opening
                      ? const SizedBox.square(
                          dimension: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.edit_note_rounded, size: 21),
                ),
                if (AniListProgressUnit.values.any(
                  (unit) => unit.canIncrement(item),
                ))
                  IconButton.filledTonal(
                    tooltip: context.tr('进度 +1', 'Progress +1'),
                    visualDensity: VisualDensity.compact,
                    onPressed: busy ? null : () => _increment(item),
                    icon: const Icon(Icons.add_rounded, size: 19),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
