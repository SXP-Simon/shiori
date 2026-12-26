import 'package:flutter/material.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/state/app_controller.dart';

import 'cast.dart';
import 'common.dart';
import 'detail_widgets.dart';
import 'discover.dart';
import 'navigation.dart';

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
            header: AniListTabs<AniListKind>(
              padding: EdgeInsets.fromLTRB(inset, 4, inset, 14),
              values: {...aniListCategories(context)}..remove(AniListKind.user),
              value: _kind,
              onChanged: (v) => setState(() => _kind = v),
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
    this.onKindChanged,
    this.bottom = 32,
    this.refresh = 0,
  });
  final AppController controller;
  final int userId;
  final double bottom;
  final bool initialManga;
  final ValueChanged<AniListKind>? onKindChanged;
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
  AniListMediaStatus? _filter;
  final _writing = <(AppController, int, int)>{};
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
      _filter = null;
      _search.clear();
    }
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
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
      final next = item.progress + 1;
      final saved = await controller.syncAniListProgress(
        mediaId: item.mediaId,
        episodeNumber: next,
        totalEpisodes: item.totalEpisodes,
        isPrivate: item.isPrivate || !controller.anilistPublicUpdates,
        status:
            item.status == AniListMediaStatus.repeating &&
                (item.totalEpisodes == null || next < item.totalEpisodes!)
            ? AniListMediaStatus.repeating
            : null,
      );
      if (mounted && current() && saved != null) {
        aniListToast(
          context,
          '${item.title} · ${saved.status.labelFor(item.kind, chinese: context.isChinese)} ${saved.progress}',
        );
      }
    } catch (e) {
      if (mounted && current()) aniListToast(context, aniListError(context, e));
    } finally {
      if (mounted) setState(() => _writing.remove(key));
    }
  }

  int _compare(AniListListItem a, AniListListItem b) {
    final primary = switch (_sort) {
      'name' => a.title.compareTo(b.title),
      'score' => b.score.compareTo(a.score),
      'progress' => b.progress.compareTo(a.progress),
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
                      _search.clear();
                    });
                    widget.onKindChanged?.call(v);
                  },
                ),
                AniListPicker(
                  title: context.tr('列表排序', 'Sort list'),
                  values: {
                    'updated': context.tr('最近更新', 'Recently updated'),
                    'name': context.tr('按片名', 'Title'),
                    'score': context.tr('按评分', 'Score'),
                    'progress': context.tr('按进度', 'Progress'),
                  },
                  selected: _sort,
                  onChanged: (v) => setState(() => _sort = v),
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
                  loading: compact
                      ? ListView(
                          children: [
                            controls,
                            const NouveauTimelineSkeleton(
                              itemCount: 3,
                              shrinkWrap: true,
                            ),
                          ],
                        )
                      : const NouveauTimelineSkeleton(itemCount: 4),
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
                    var changed = false;
                    for (final original in items) {
                      final item = mine ? session.listItem(original) : original;
                      if (item == null ||
                          (query.isNotEmpty &&
                              !item.title.toLowerCase().contains(query))) {
                        continue;
                      }
                      counts[null] = (counts[null] ?? 0) + 1;
                      counts[item.status] = (counts[item.status] ?? 0) + 1;
                      if (_filter != null && item.status != _filter) continue;
                      if (item.updatedAt != original.updatedAt) changed = true;
                      results.add(item);
                    }
                    if (_sort != 'updated' || changed) results.sort(_compare);
                    return RefreshIndicator(
                      onRefresh: reload,
                      child: ListView.separated(
                        key: ValueKey((_sort, query)),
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
                                  onChanged: (v) => setState(() => _filter = v),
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
    final style = Theme.of(context).textTheme;
    final scheme = context.nouveau.scheme;
    final busy = _writing.contains((
      controller,
      controller.aniListSession.epoch,
      item.mediaId,
    ));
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
                    progress,
                    if (item.score > 0) '★ ${item.score.toStringAsFixed(1)}',
                    if (item.isPrivate) context.tr('私密', 'Private'),
                  ].join(' · '),
                  style: style.labelSmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                if (total != null && total > 0) ...[
                  const SizedBox(height: 8),
                  LinearProgressIndicator(
                    value: (item.progress / total).clamp(0, 1),
                    minHeight: 4,
                    borderRadius: BorderRadius.circular(8),
                  ),
                ],
              ],
            ),
          ),
          if (_mine &&
              item.status != AniListMediaStatus.completed &&
              (total == null || item.progress < total)) ...[
            const SizedBox(width: 6),
            IconButton.filledTonal(
              tooltip: context.tr('进度 +1', 'Progress +1'),
              onPressed: busy ? null : () => _increment(item),
              icon: const Icon(Icons.add_rounded, size: 19),
            ),
          ],
        ],
      ),
    );
  }
}
