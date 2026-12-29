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
                    child: NouveauTabs<AniListKind>(
                      options: {...aniListCategories(context)}
                        ..remove(AniListKind.user),
                      selected: _kind,
                      onSelect: (v) => setState(() => _kind = v),
                    ),
                  ),
                  if (mine)
                    NouveauIconButton(
                      tonal: true,
                      tooltip: context.tr('调整喜欢顺序', 'Reorder favorites'),
                      size: NouveauControlSize.compact,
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
  static final _han = RegExp(r'[\u3400-\u9fff]');
  bool _requestedIndex = false;
  String _sort = 'updated';
  late AniListMediaStatus? _filter = widget.initialStatus;
  (int, String)? _selection;
  (AppController, int, int)? _opening;
  String get _group =>
      _selection?.$1 == controller.aniListSession.epoch ? _selection!.$2 : '';
  final _writing = <(AppController, int, int)>{};
  AppController get controller => widget.controller;
  bool get _mine =>
      controller.isAniListAuthenticated &&
      widget.userId == controller.anilistUser?.id;

  @override
  void didUpdateWidget(covariant AniListLibrary oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != controller) _requestedIndex = false;
    if (oldWidget.controller != controller ||
        oldWidget.userId != widget.userId ||
        (oldWidget.initialManga != widget.initialManga &&
            _kind != _initialKind)) {
      _kind = _initialKind;
      if (_kind != AniListKind.manga && _sort == 'volumes') _sort = 'updated';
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

  bool get _useLocalTitles =>
      _kind == AniListKind.anime && _han.hasMatch(_search.text);

  Future<void> _searchChanged(String _) async {
    setState(() {});
    if (!_useLocalTitles || _requestedIndex) return;
    _requestedIndex = true;
    final index = controller.catalog.index;
    await index.prepare();
    // Never apply an earlier query. Rebuild using the current field and
    // profile, leaving AniList's own names searchable during decompression.
    if (mounted && index == controller.catalog.index && _useLocalTitles) {
      setState(() {});
    }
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

  Future<void> _increment(
    AniListListItem item, {
    AniListIncrementMode? mode,
  }) async {
    final session = controller.aniListSession;
    final snapshot = (
      controller,
      session.epoch,
      item.mediaId,
      item.progress,
      item.progressVolumes,
    );
    final key = (snapshot.$1, snapshot.$2, snapshot.$3);
    if (!_mine || _writing.contains(key)) return;
    bool sameView() =>
        session == controller.aniListSession &&
        snapshot.$1 == controller &&
        snapshot.$2 == session.epoch &&
        _mine &&
        item.kind == _kind;
    bool matchesSnapshot() {
      if (!sameView()) return false;
      final latest = session.listItem(item);
      return latest != null &&
          latest.mediaId == snapshot.$3 &&
          latest.progress == snapshot.$4 &&
          latest.progressVolumes == snapshot.$5;
    }

    final resolvedMode =
        mode ??
        aniListIncrementMode(
          kind: item.kind,
          status: item.status,
          progress: item.progress,
          progressVolumes: item.progressVolumes,
          totalChapters: item.totalEpisodes,
          totalVolumes: item.totalVolumes,
          format: item.format,
        );
    if (resolvedMode == AniListIncrementMode.none) return;
    bool incrementVolume;
    if (resolvedMode == AniListIncrementMode.choose) {
      final chapters = aniListPositiveTotal(item.totalEpisodes);
      final volumes = aniListPositiveTotal(item.totalVolumes);
      final chapterOption = NouveauSelectOption<bool?>(
        value: false,
        label: context.tr('+1 话', '+1 ch'),
        icon: Icons.menu_book_rounded,
        tag:
            '${item.progress} → ${item.progress + 1}${chapters != null ? ' / $chapters' : ''} ${context.tr('话', 'ch')}',
      );
      final volumeOption = NouveauSelectOption<bool?>(
        value: true,
        label: context.tr('+1 卷', '+1 vol'),
        icon: Icons.auto_stories_rounded,
        tag:
            '${item.progressVolumes} → ${item.progressVolumes + 1}${volumes != null ? ' / $volumes' : ''} ${context.tr('卷', 'vol')}',
      );
      final choice = await showNouveauSelectOptionSheet<bool?>(
        context: context,
        title: context.tr('增加阅读进度', 'Add reading progress'),
        titleIcon: Icons.add_circle_outline_rounded,
        badgeText: item.title,
        selectedValue: null,
        options: item.format == 'NOVEL'
            ? [volumeOption, chapterOption]
            : [chapterOption, volumeOption],
      );
      if (choice == null || !mounted || !matchesSnapshot()) return;
      incrementVolume = choice;
    } else {
      incrementVolume = resolvedMode == AniListIncrementMode.volume;
    }
    if (!matchesSnapshot() || !_writing.add(key)) return;
    setState(() {});
    try {
      final chapters = aniListPositiveTotal(item.totalEpisodes);
      final volumes = aniListPositiveTotal(item.totalVolumes);
      final nextChapter = incrementVolume ? item.progress : item.progress + 1;
      final nextVolume = incrementVolume ? item.progressVolumes + 1 : null;
      final keepRepeating =
          item.status == AniListMediaStatus.repeating &&
          (incrementVolume
              ? (volumes == null || nextVolume! < volumes)
              : (chapters == null || nextChapter < chapters));
      final saved = await controller.syncAniListProgress(
        mediaId: item.mediaId,
        incrementFrom: item,
        episodeNumber: nextChapter,
        volumeNumber: nextVolume,
        totalEpisodes: chapters,
        isPrivate: item.isPrivate || !controller.anilistPublicUpdates,
        status: keepRepeating ? AniListMediaStatus.repeating : null,
      );
      if (mounted && sameView() && saved != null) {
        final statusLabel = saved.status.labelFor(
          item.kind,
          chinese: context.isChinese,
        );
        final progressLabel = item.kind == AniListKind.manga
            ? (incrementVolume
                  ? '${saved.progressVolumes} ${context.tr('卷', 'vol')}'
                  : '${saved.progress} ${context.tr('话', 'ch')}')
            : '${saved.progress}';
        showSuccessToast(
          context,
          '${item.title} · $statusLabel $progressLabel',
        );
      }
    } catch (e) {
      if (mounted && sameView()) {
        showErrorToast(context, aniListError(context, e));
      }
    } finally {
      if (mounted) setState(() => _writing.remove(key));
    }
  }

  int _compare(AniListListItem a, AniListListItem b) {
    final primary = switch (_sort) {
      'name' => a.title.compareTo(b.title),
      'score' => b.score.compareTo(a.score),
      'priority' => b.priority.compareTo(a.priority),
      'progress' => b.progress.compareTo(a.progress),
      'volumes' => b.progressVolumes.compareTo(a.progressVolumes),
      _ => 0,
    };
    if (primary != 0) return primary;
    if (_kind == AniListKind.manga) {
      if (_sort == 'volumes') {
        final chapters = b.progress.compareTo(a.progress);
        if (chapters != 0) return chapters;
      } else if (_sort == 'progress') {
        final volumes = b.progressVolumes.compareTo(a.progressVolumes);
        if (volumes != 0) return volumes;
      }
    }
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
          final epoch = session.epoch;
          final controls = Padding(
            padding: EdgeInsets.fromLTRB(inset, 4, inset, 10),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              runSpacing: 8,
              spacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                NouveauTabs<AniListKind>.segmented(
                  options: {
                    AniListKind.anime: context.tr('动画', 'Anime'),
                    AniListKind.manga: context.tr('漫画', 'Manga'),
                  },
                  selected: _kind,

                  onSelect: (v) {
                    setState(() {
                      _kind = v;
                      if (_kind != AniListKind.manga && _sort == 'volumes') {
                        _sort = 'updated';
                      }
                      _filter = null;
                      _selection = null;
                      _opening = null;
                      _search.clear();
                    });
                    widget.onKindChanged?.call(v);
                    widget.onStatusChanged?.call(null);
                  },
                ),
                NouveauOptionPicker<String>(
                  title: context.tr('列表排序', 'Sort list'),
                  options: {
                    'updated': context.tr('最近更新', 'Recently updated'),
                    'name': context.tr('按片名', 'Title'),
                    'score': context.tr('按评分', 'Score'),
                    'progress': _kind == AniListKind.manga
                        ? context.tr('按已读话数', 'Chapters read')
                        : context.tr('按进度', 'Progress'),
                    if (_kind == AniListKind.manga)
                      'volumes': context.tr('按已读卷数', 'Volumes read'),
                    'priority': context.tr('按优先级', 'Priority'),
                  },
                  selected: _sort,
                  onSelect: (v) => setState(() => _sort = v),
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
                    onChanged: _searchChanged,
                  ),
                ),
              Expanded(
                child: AniListResource<List<AniListListItem>>(
                  key: ValueKey((controller, widget.userId, _kind, epoch)),
                  revision: widget.refresh + (_mine ? session.listRevision : 0),
                  controller: controller,
                  loading: AniListSkeletonList(
                    header: compact ? controls : null,
                    inset: inset,
                    item: const AniListSkeleton.library(),
                  ),
                  errorBuilder: (context, error, retry) => CustomScrollView(
                    slivers: [
                      if (compact) SliverToBoxAdapter(child: controls),
                      AniListFailure.sliver(error, retry: retry),
                    ],
                  ),
                  load: () {
                    // Reset notifies the old resource before its parent can
                    // replace it. Only the new viewer may start another read.
                    if (epoch != session.epoch) {
                      return Future.value(const <AniListListItem>[]);
                    }
                    return controller.anilist.fetchUserAnimeList(
                      userId: widget.userId,
                      kind: _kind,
                      token: controller.anilistToken,
                    );
                  },
                  builder: (context, items, reload) {
                    final query = _search.text.trim().toLowerCase();
                    final useLocalTitles = _useLocalTitles;
                    final localMatch = useLocalTitles
                        ? controller.catalog.index.aniListTitleMatcher(query)
                        : null;
                    final loadingTitles = useLocalTitles && localMatch == null;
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
                              !item.matchesTitle(query) &&
                              localMatch?.call(item.mediaId) != true)) {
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
                    if (_sort != 'updated' || changed) results.sort(_compare);
                    return NouveauRefreshIndicator(
                      onRefresh: reload,
                      child: CustomScrollView(
                        key: ValueKey((_sort, query)),
                        physics: const AlwaysScrollableScrollPhysics(),
                        keyboardDismissBehavior:
                            ScrollViewKeyboardDismissBehavior.onDrag,
                        slivers: [
                          SliverToBoxAdapter(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                if (compact) controls,
                                if (groups.isNotEmpty || group.isNotEmpty)
                                  NouveauTabs<String>(
                                    padding: EdgeInsets.symmetric(
                                      horizontal: inset,
                                      vertical: 4,
                                    ),
                                    options: {
                                      '': context.tr('全部分组', 'All groups'),
                                      for (final name in groups) name: name,
                                      if (group.isNotEmpty) group: group,
                                    },
                                    selected: group,
                                    onSelect: (v) => setState(() {
                                      _selection = (session.epoch, v);
                                      _opening = null;
                                    }),
                                  ),
                                NouveauTabs<AniListMediaStatus?>(
                                  padding: EdgeInsets.symmetric(
                                    horizontal: inset,
                                    vertical: 4,
                                  ),
                                  options: {
                                    null: (context.isChinese
                                        ? '全部 · ${counts[null] ?? 0}'
                                        : 'All · ${counts[null] ?? 0}'),
                                    for (final st in AniListMediaStatus.values)
                                      st: '${st.labelFor(_kind, chinese: context.isChinese)} · ${counts[st] ?? 0}',
                                  },
                                  selected: _filter,
                                  onSelect: (v) {
                                    setState(() {
                                      _filter = v;
                                      _opening = null;
                                    });
                                    widget.onStatusChanged?.call(v);
                                  },
                                ),
                              ],
                            ),
                          ),
                          if (results.isEmpty)
                            NouveauCrestEmptyState.sliver(
                              title: switch (query) {
                                '' => context.tr(
                                  '该分类下暂无作品',
                                  'No titles in this list',
                                ),
                                _ when loadingTitles => context.tr(
                                  '正在搜索本地译名…',
                                  'Searching local titles…',
                                ),
                                _ => context.tr(
                                  '没有匹配的作品',
                                  'No matching titles',
                                ),
                              },
                              crestSize: 60,
                              bottomPadding: NouveauAdaptiveShell.bottomInsetOf(
                                context,
                              ),
                            )
                          else
                            SliverPadding(
                              padding: EdgeInsets.fromLTRB(
                                inset,
                                10,
                                inset,
                                widget.bottom,
                              ),
                              sliver: SliverList.separated(
                                itemCount: results.length,
                                separatorBuilder: (_, _) =>
                                    const SizedBox(height: 10),
                                itemBuilder: (context, i) =>
                                    _row(context, results[i]),
                              ),
                            ),
                        ],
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
    final total = aniListPositiveTotal(item.totalEpisodes);
    final reading = item.kind == AniListKind.manga
        ? aniListReadingProgress(
            progress: item.progress,
            progressVolumes: item.progressVolumes,
            totalChapters: total,
            totalVolumes: item.totalVolumes,
            isNovel: item.format == 'NOVEL',
            chinese: context.isChinese,
          )
        : null;
    final progressText =
        reading?.text ??
        '${item.progress}${total != null ? ' / $total' : ''} ${context.tr('集', 'ep')}';
    final progressRatio =
        reading?.ratio ??
        (total != null ? (item.progress / total).clamp(0.0, 1.0) : null);
    final incrementMode = aniListIncrementMode(
      kind: item.kind,
      status: item.status,
      progress: item.progress,
      progressVolumes: item.progressVolumes,
      totalChapters: total,
      totalVolumes: item.totalVolumes,
      format: item.format,
    );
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
                    progressText,
                    if (score > 0) '★ ${scale.label(context, score)}',
                    if (item.priority > 0 &&
                        (_sort == 'priority' ||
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
                if (progressRatio != null) ...[
                  const SizedBox(height: 8),
                  NouveauProgressBar(value: progressRatio, height: 4),
                ],
              ],
            ),
          ),
          if (_mine) ...[
            const SizedBox(width: 6),
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                NouveauIconButton(
                  tooltip: context.tr('编辑记录', 'Edit entry'),
                  size: NouveauControlSize.compact,
                  onPressed: busy ? null : () => _edit(item),
                  loading: opening,
                  icon: const Icon(Icons.edit_note_rounded, size: 21),
                ),
                if (incrementMode != AniListIncrementMode.none)
                  NouveauIconButton(
                    tonal: true,
                    tooltip: incrementMode == AniListIncrementMode.volume
                        ? context.tr('卷数 +1', 'Volume +1')
                        : context.tr('进度 +1', 'Progress +1'),
                    size: NouveauControlSize.compact,
                    onPressed: busy
                        ? null
                        : () => _increment(item, mode: incrementMode),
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
