import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shiori/data/bangumi_bridge.dart';
import 'package:shiori/data/bangumi_catalog.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/state/bangumi_session.dart';
import 'package:shiori/ui/anilist/source_recommendations.dart';
import 'package:shiori/ui/bangumi/browse.dart';
import 'package:shiori/ui/bangumi/common.dart';
import 'package:shiori/ui/bangumi/community.dart';
import 'package:shiori/ui/bangumi/episodes.dart';
import 'package:shiori/ui/bangumi/tracking.dart';
import 'package:shiori/ui/screens/anime_detail_screen.dart';
import 'package:shiori/ui/widgets/relation_timeline_screen.dart';
import 'package:shiori/ui/widgets/shiori_toast.dart';
import 'package:shiori_ui/shiori_ui.dart';

Future<void> openBangumiMatch(
  BuildContext context,
  AppController app,
  AnimeDetail detail,
) async {
  final id = app.bangumiSubjectFor(detail.slug);
  await pushBgm<void>(
    context,
    id == null
        ? _FindMatch(app, detail)
        : AnimeDetailScreen(
            controller: app,
            infoUrl: 'https://bgm.tv/subject/$id',
          ),
  );
}

/// The player and English catalogue share exactly the same linking flow.
/// Even a verified cross-reference is a suggestion until the viewer confirms.
class BangumiSourcePanel extends StatelessWidget {
  const BangumiSourcePanel({
    super.key,
    required this.controller,
    required this.detail,
    required this.slug,
    this.beforeOpen,
    this.currentEpisode = 0,
    this.watchUrl = '',
  });
  final AppController controller;
  final AnimeDetail? detail;
  final String slug;
  final int currentEpisode;
  final String watchUrl;
  final Future<void> Function()? beforeOpen;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final id = controller.bangumiSubjectFor(slug);
      final original = bangumiIdFromSlug(slug) != null;
      if (slug.isEmpty || (id == null && detail == null)) {
        return const SizedBox.shrink();
      }
      Future<void> match() async {
        await beforeOpen?.call();
        if (context.mounted &&
            ModalRoute.of(context)?.isCurrent != false &&
            detail != null) {
          await pushBgm<void>(context, _FindMatch(controller, detail!));
        }
      }

      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          BgmLabel(
            'Bangumi',
            icon: Icons.auto_stories_rounded,
            trailing: original || detail == null || id == null
                ? null
                : NouveauIconButton(
                    tooltip: context.tr('更改关联', 'Change match'),
                    onPressed: match,
                    icon: const Icon(Icons.edit_outlined),
                  ),
          ),
          if (id == null)
            NouveauCard(
              child: NouveauListTile(
                leading: const Icon(Icons.link_rounded),
                title: Text(context.tr('关联 Bangumi 条目', 'Link to Bangumi')),
                subtitle: Text(
                  context.tr(
                    '确认季度与集数后，即可记录观看进度并查看推荐',
                    'Check the season and episode order to start tracking and see recommendations.',
                  ),
                ),
                onTap: match,
              ),
            )
          else
            BgmRead<BangumiRecord>(
              identity: (id, currentEpisode, watchUrl),
              load: () async {
                unawaited(controller.bangumi.refreshSubject(id));
                final value = await controller.catalog.playbackInfo(
                  id,
                  number: bangumiWatch(watchUrl)?.episode == 0
                      ? 0
                      : currentEpisode,
                );
                final subject =
                    value?.subject ??
                    controller.bangumi.entry(id)?.subject ??
                    (await controller.catalog.index.find(bangumi: id))?.subject;
                if (subject == null) throw StateError('Missing subject');
                return (
                  subject: subject,
                  episodes: value?.episodes ?? const <BangumiEpisode>[],
                );
              },
              builder: (record) {
                final subject = record.subject;
                final episode = linkedEpisode(
                  id,
                  record.episodes,
                  currentEpisode,
                  watchUrl,
                );
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    NouveauListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: BgmFace(
                        url: subject.coverUrl,
                        poster: true,
                        size: 38,
                      ),
                      title: Text(
                        bgmTitle(controller, subject),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        [
                          if (subject.score > 0) '★ ${subject.score}',
                          if (subject.date.isNotEmpty) subject.date,
                          '#$id',
                        ].join(' · '),
                      ),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () =>
                          _open(context, controller, subject, beforeOpen),
                    ),
                    Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 10,
                      runSpacing: 8,
                      children: [
                        BangumiTrackingButton(
                          session: controller.bangumi,
                          subject: subject,
                          beforeOpen: beforeOpen,
                        ),
                        if (episode != null)
                          // The player can advance while the pause is pending.
                          Builder(
                            key: ValueKey((
                              id,
                              episode.id,
                              currentEpisode,
                              watchUrl,
                            )),
                            builder: (context) => NouveauButton(
                              variant: NouveauButtonVariant.outlined,
                              icon: const Icon(Icons.forum_outlined, size: 17),
                              label: Text(
                                context.tr(
                                  '第 $currentEpisode 话讨论',
                                  'EP $currentEpisode discussion',
                                ),
                              ),
                              onPressed: () async {
                                await beforeOpen?.call();
                                if (context.mounted &&
                                    ModalRoute.isCurrentOf(context) != false) {
                                  await pushBgm<void>(
                                    context,
                                    BgmEpisodeDiscussion(
                                      controller: controller,
                                      episode: episode,
                                      record: record,
                                      fromPlayer: true,
                                    ),
                                  );
                                }
                              },
                            ),
                          ),
                      ],
                    ),
                    BgmRecommendations(
                      controller: controller,
                      subject: subject,
                      beforeOpen: beforeOpen,
                    ),
                  ],
                );
              },
            ),
          // Keep the original English source recommendations. With no
          // media or preview title the shelf only renders local cards.
          if (!original && detail != null && detail!.similar.isNotEmpty)
            AniListSourceRecommendations(
              controller: controller,
              media: null,
              fallback: detail!.similar,
              compact: currentEpisode > 0,
              onOpenSource: (item) async {
                await beforeOpen?.call();
                if (context.mounted) {
                  await pushBgm<void>(
                    context,
                    AnimeDetailScreen(
                      controller: controller,
                      infoUrl: item.infoUrl,
                      initialItem: item,
                    ),
                  );
                }
              },
            ),
        ],
      );
    },
  );
}

/// Kazumi-style inline per-episode Bangumi comments panel rendered directly
/// below the video player without pausing playback or leaving the theater.
class BgmInlineEpisodeComments extends StatefulWidget {
  const BgmInlineEpisodeComments({
    super.key,
    required this.controller,
    required this.detail,
    required this.slug,
    required this.currentEpisode,
    required this.watchUrl,
    this.beforeOpen,
    this.header,
    this.padding,
    this.scrollable = false,
  });

  final AppController controller;
  final AnimeDetail? detail;
  final String slug;
  final int currentEpisode;
  final String watchUrl;
  final Future<void> Function()? beforeOpen;
  final Widget? header;
  final EdgeInsets? padding;
  final bool scrollable;

  @override
  State<BgmInlineEpisodeComments> createState() =>
      _BgmInlineEpisodeCommentsState();
}

typedef _BgmEpisodeCommentsBundle = ({
  BangumiRecord record,
  BangumiEpisode? episode,
  List<BangumiPost> comments,
});

typedef _BgmCachedComments = ({
  _BgmEpisodeCommentsBundle bundle,
  DateTime fetchedAt,
});

final _bgmCommentCaches = Expando<Map<Object, _BgmCachedComments>>();

class _BgmInlineEpisodeCommentsState extends State<BgmInlineEpisodeComments> {
  static const _maxCacheEntries = 16;
  static const _cacheTtl = Duration(minutes: 5);

  _BgmEpisodeCommentsBundle? _data;
  List<BgmIndexedPost> _indexedRows = const [];
  Object? _error;
  bool _loading = false;
  bool _latest = false;
  int _generation = 0;
  Object? _lastKey;

  void _rebuildOrder() {
    final comments = _data?.comments ?? const <BangumiPost>[];
    _indexedRows = indexBgmPosts(comments, newestFirst: _latest);
  }

  Map<Object, _BgmCachedComments> get _cache =>
      _bgmCommentCaches[widget.controller] ??= <Object, _BgmCachedComments>{};

  _BgmEpisodeCommentsBundle? _readCache(Object key) {
    final map = _cache;
    final hit = map.remove(key);
    if (hit == null) return null;
    if (DateTime.now().difference(hit.fetchedAt) > _cacheTtl) return null;
    map[key] = hit; // Refresh LRU recency.
    return hit.bundle;
  }

  void _writeCache(Object key, _BgmEpisodeCommentsBundle bundle) {
    final map = _cache;
    map.remove(key);
    map[key] = (bundle: bundle, fetchedAt: DateTime.now());
    while (map.length > _maxCacheEntries) {
      map.remove(map.keys.first);
    }
  }

  int? get _subjectId => widget.controller.bangumiSubjectFor(widget.slug);

  Object _requestKey() => (_subjectId, widget.currentEpisode, widget.watchUrl);

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onControllerChanged);
    _scheduleLoadIfNeeded();
  }

  @override
  void didUpdateWidget(BgmInlineEpisodeComments oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onControllerChanged);
      widget.controller.addListener(_onControllerChanged);
    }
    _scheduleLoadIfNeeded();
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    super.dispose();
  }

  void _onControllerChanged() {
    if (!mounted) return;
    _scheduleLoadIfNeeded();
  }

  void _scheduleLoadIfNeeded() {
    final next = _requestKey();
    if (next == _lastKey) return;
    _lastKey = next;
    if (_subjectId == null) {
      _generation++;
      setState(() {
        _data = null;
        _indexedRows = const [];
        _error = null;
        _loading = false;
      });
      return;
    }
    final cached = _readCache(next);
    if (cached != null) {
      _generation++;
      setState(() {
        _data = cached;
        _rebuildOrder();
        _error = null;
        _loading = false;
      });
      return;
    }
    unawaited(_load());
  }

  Future<void> _load({bool force = false}) async {
    final id = _subjectId;
    if (id == null) return;
    final key = _requestKey();
    if (!force) {
      final cached = _readCache(key);
      if (cached != null) {
        if (mounted) {
          setState(() {
            _data = cached;
            _rebuildOrder();
            _error = null;
            _loading = false;
          });
        }
        return;
      }
    }
    final gen = ++_generation;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final controller = widget.controller;
      final value = await controller.catalog.playbackInfo(
        id,
        number: bangumiWatch(widget.watchUrl)?.episode == 0
            ? 0
            : widget.currentEpisode,
      );
      final subject =
          value?.subject ??
          controller.bangumi.entry(id)?.subject ??
          (await controller.catalog.index.find(bangumi: id))?.subject;
      if (subject == null) {
        throw StateError('Missing subject');
      }
      final record = (
        subject: subject,
        episodes: value?.episodes ?? const <BangumiEpisode>[],
      );
      final episode = linkedEpisode(
        id,
        record.episodes,
        widget.currentEpisode,
        widget.watchUrl,
      );
      final comments = episode == null
          ? const <BangumiPost>[]
          : await controller.bangumi.client.episodeComments(episode.id);
      if (!mounted || gen != _generation) return;
      final bundle = (record: record, episode: episode, comments: comments);
      _writeCache(key, bundle);
      setState(() {
        _data = bundle;
        _rebuildOrder();
        _loading = false;
      });
    } catch (e) {
      if (!mounted || gen != _generation) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  void _toggleSort() {
    setState(() {
      _latest = !_latest;
      _rebuildOrder();
    });
  }

  Future<void> _linkBangumi() async {
    final detail = widget.detail;
    if (detail == null) return;
    await widget.beforeOpen?.call();
    if (mounted && ModalRoute.of(context)?.isCurrent != false) {
      await pushBgm<void>(context, _FindMatch(widget.controller, detail));
    }
  }

  Future<void> _openFullDiscussion(
    BangumiRecord record,
    BangumiEpisode episode,
  ) async {
    await widget.beforeOpen?.call();
    if (!mounted || ModalRoute.of(context)?.isCurrent == false) return;
    await pushBgm<void>(
      context,
      BgmEpisodeDiscussion(
        controller: widget.controller,
        episode: episode,
        record: record,
        fromPlayer: true,
      ),
    );
  }

  Widget _wrapScrollable(BuildContext context, List<Widget> slivers) {
    final pad = widget.padding ?? EdgeInsets.zero;
    return CustomScrollView(
      cacheExtent: 560,
      physics: const BouncingScrollPhysics(
        parent: AlwaysScrollableScrollPhysics(),
      ),
      slivers: [
        if (pad.top > 0) SliverToBoxAdapter(child: SizedBox(height: pad.top)),
        if (widget.header != null)
          SliverPadding(
            padding: EdgeInsets.only(left: pad.left, right: pad.right),
            sliver: SliverToBoxAdapter(child: widget.header),
          ),
        ...slivers,
        if (pad.bottom > 0)
          SliverToBoxAdapter(child: SizedBox(height: pad.bottom)),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final id = _subjectId;
    final theme = Theme.of(context);
    final scheme = context.nouveau.scheme;
    final pad = widget.padding ?? EdgeInsets.zero;
    final hPad = EdgeInsets.only(left: pad.left, right: pad.right);

    if (id == null) {
      final unlinked = widget.detail == null
          ? Padding(
              padding: const EdgeInsets.only(top: 12),
              child: BgmMessage(
                context.tr(
                  '尚未关联 Bangumi 条目，无法加载本集评论。',
                  'Link a Bangumi entry to view episode comments.',
                ),
                icon: Icons.forum_outlined,
              ),
            )
          : Padding(
              padding: const EdgeInsets.only(top: 8),
              child: NouveauNoticeBanner(
                icon: Icons.link_rounded,
                title: context.tr(
                  '关联 Bangumi 查看本集评论',
                  'Link Bangumi for comments',
                ),
                message: context.tr(
                  '确认对应的 Bangumi 条目后，即可在这里边看边刷每集吐槽。',
                  'Match this show on Bangumi to browse per-episode comments right here.',
                ),
                actionLabel: context.tr('关联', 'Link'),
                onTap: _linkBangumi,
              ),
            );
      if (!widget.scrollable) return unlinked;
      return _wrapScrollable(context, [
        SliverPadding(
          padding: hPad,
          sliver: SliverToBoxAdapter(child: unlinked),
        ),
      ]);
    }

    final data = _data;
    final episode = data?.episode;
    final comments = data?.comments ?? const <BangumiPost>[];
    final rows = _indexedRows;
    final epNum = widget.currentEpisode;
    final epTitle = episode == null
        ? ''
        : (episode.nameCn.isNotEmpty ? episode.nameCn : episode.name);
    final heading = epNum > 0
        ? (epTitle.isNotEmpty
              ? context.tr('第 $epNum 话 · $epTitle', 'EP $epNum · $epTitle')
              : context.tr('第 $epNum 话讨论', 'EP $epNum discussion'))
        : context.tr('本集评论', 'Episode comments');

    final controls = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                comments.isNotEmpty ? '$heading (${comments.length})' : heading,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.groupHeading,
              ),
            ),
            if (comments.length >= 2)
              NouveauButton(
                variant: NouveauButtonVariant.text,
                onPressed: _toggleSort,
                size: NouveauControlSize.compact,
                icon: const Icon(Icons.sort_rounded, size: 17),
                label: Text(
                  _latest
                      ? context.tr('最新优先', 'Newest')
                      : context.tr('默认顺序', 'Default'),
                ),
              ),
            NouveauIconButton(
              tooltip: context.tr('刷新评论', 'Refresh comments'),
              size: NouveauControlSize.compact,
              onPressed: _loading ? null : () => _load(force: true),
              icon: const Icon(Icons.refresh_rounded, size: 19),
            ),
          ],
        ),
        if (episode != null && data != null) ...[
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              NouveauTheaterRoutePill(
                icon: Icons.open_in_full_rounded,
                label: context.tr('全屏讨论', 'Full discussion'),
                onTap: () => _openFullDiscussion(data.record, episode),
              ),
              BgmWebAction(
                episode.siteUrl,
                label: context.tr('在 Bangumi 回复', 'Reply on Bangumi'),
              ),
            ],
          ),
          const SizedBox(height: 10),
        ],
        if (_loading && data != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: NouveauProgressBar(height: 2, color: scheme.primary),
          ),
      ],
    );

    Widget? statusWidget;
    if (_error != null) {
      statusWidget = BgmMessage(
        bgmError(context, _error),
        retry: () => _load(force: true),
      );
    } else if (_loading && data == null) {
      statusWidget = const BgmDiscussionSkeleton();
    } else if (episode == null && data != null) {
      statusWidget = BgmMessage(
        context.tr(
          '未在 Bangumi 剧集列表中找到当前分集，可切换集数或前往条目页查看。',
          'Could not match this episode in the Bangumi episode list.',
        ),
        icon: Icons.forum_outlined,
      );
    } else if (rows.isEmpty) {
      statusWidget = Padding(
        padding: const EdgeInsets.only(top: 8),
        child: BgmMessage(
          episode != null && episode.comments > 0
              ? context.tr('暂无可展示的评论，请前往 Bangumi 查看', 'See replies on Bangumi')
              : context.tr(
                  '本集还没有吐槽，来看看下一集吧',
                  'No comments on this episode yet',
                ),
          icon: Icons.forum_outlined,
        ),
      );
    }

    if (widget.scrollable) {
      return _wrapScrollable(context, [
        SliverPadding(
          padding: hPad,
          sliver: SliverToBoxAdapter(child: controls),
        ),
        if (statusWidget != null)
          SliverPadding(
            padding: hPad,
            sliver: SliverToBoxAdapter(child: statusWidget),
          )
        else
          BgmPostList(
            controller: widget.controller,
            items: [for (final r in rows) r.post],
            floors: [for (final r in rows) r.floor],
            padding: hPad,
          ),
      ]);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        controls,
        if (statusWidget != null)
          statusWidget
        else
          BgmPostColumn(
            controller: widget.controller,
            items: [for (final r in rows) r.post],
            floors: [for (final r in rows) r.floor],
          ),
      ],
    );
  }
}

Future<void> _open(
  BuildContext context,
  AppController app,
  BangumiSubject show,
  Future<void> Function()? before,
) async {
  await before?.call();
  if (context.mounted) {
    await pushBgm<void>(
      context,
      AnimeDetailScreen(
        controller: app,
        infoUrl: show.siteUrl,
        initialItem: show.toCard(),
      ),
    );
  }
}

class BgmRecommendations extends StatelessWidget {
  const BgmRecommendations({
    super.key,
    required this.controller,
    required this.subject,
    this.beforeOpen,
  });
  final AppController controller;
  final BangumiSubject subject;
  final Future<void> Function()? beforeOpen;
  @override
  Widget build(BuildContext context) {
    Widget shelf(
      List<BangumiSubject> items, {
      List<String> tags = const [],
      bool loading = false,
    }) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        BgmLabel(
          tags.isEmpty
              ? context.tr('大家也喜欢', 'Fans also liked')
              : context.tr(
                  '同类作品 · ${tags.join(' · ')}',
                  'Also tagged ${tags.join(' · ')}',
                ),
          icon: tags.isEmpty
              ? Icons.auto_awesome_rounded
              : Icons.local_offer_outlined,
          trailing: tags.isEmpty
              ? null
              : NouveauIconButton(
                  icon: const Icon(Icons.chevron_right_rounded),
                  tooltip: context.tr('浏览同类作品', 'Browse related titles'),
                  onPressed: () async {
                    await beforeOpen?.call();
                    if (!context.mounted ||
                        ModalRoute.isCurrentOf(context) == false) {
                      return;
                    }
                    await openBangumiSearch(
                      context,
                      controller,
                      type: subject.type,
                      tag: tags.join(', '),
                      focus: false,
                    );
                  },
                ),
        ),
        if (loading)
          for (var i = 0; i < 4; i++)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 6),
              child: Row(
                children: [
                  NouveauStreamingShimmer(width: 124, height: 70, radius: 12),
                  SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        NouveauSkeletonLine(fraction: 0.85, height: 14),
                        SizedBox(height: 8),
                        NouveauSkeletonLine(fraction: 0.45, height: 11),
                        SizedBox(height: 6),
                        NouveauSkeletonLine(fraction: 0.55, height: 11),
                      ],
                    ),
                  ),
                ],
              ),
            )
        else
          for (final other in items.take(12))
            NouveauRecommendationRow(
              title: bgmTitle(controller, other),
              imageUrl: bangumiCoverAt(other.coverUrl, 360),
              dateLabel: [
                formatAirDateLabel(context, other.date),
                if (other.platform.isNotEmpty) other.platform,
              ].where((s) => s.isNotEmpty).join(' · '),
              statsLabel: [
                if (other.score > 0)
                  context.tr(
                    '${other.score.toStringAsFixed(1)} 分',
                    other.score.toStringAsFixed(1),
                  ),
                if (other.popularity > 0)
                  context.tr(
                    '${formatCompactStat(context, other.popularity)} 收藏',
                    '${formatCompactStat(context, other.popularity)} saved',
                  )
                else if (other.votes > 0)
                  context.tr(
                    '${formatCompactStat(context, other.votes)} 人评',
                    '${formatCompactStat(context, other.votes)} votes',
                  ),
                if (other.rank > 0) '#${other.rank}',
              ].join(' · '),
              onTap: () => _open(context, controller, other, beforeOpen),
            ),
      ],
    );
    return BgmRead<SuggestedShows>(
      identity: (subject.id, subject.tags.join('/')),
      load: () => controller.catalog.similar(subject),
      placeholder: shelf([], loading: true),
      builder: (data) => data.items.isEmpty
          ? const SizedBox.shrink()
          : shelf(data.items, tags: data.tags),
      onError: (_, retry) => BgmMessage(
        context.tr('暂时无法加载推荐', 'Recommendations are unavailable.'),
        retry: retry,
      ),
    );
  }
}

Future<bool> _confirm(
  BuildContext context,
  AppController app,
  AnimeDetail detail,
  BangumiSubject show,
) async {
  final current = app.bangumiSubjectFor(detail.slug);
  final agree = await showNouveauConfirmation(
    context: context,
    title: context.tr('确认同一季', 'Check the season'),
    content: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(detail.enTitle, style: Theme.of(context).textTheme.titleMedium),
        Text(
          [
            detail.year,
            if (detail.episodes.isNotEmpty)
              '${detail.episodes.length} ${context.tr('集', 'eps')}',
          ].where((s) => s.isNotEmpty).join(' · '),
        ),
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 12),
          child: Icon(Icons.link_rounded),
        ),
        Text(show.title, style: Theme.of(context).textTheme.titleMedium),
        Text(
          [
            '#${show.id}',
            if (show.date.isNotEmpty) show.date,
            if (show.episodeCount > 0)
              '${show.episodeCount} ${context.tr('集', 'eps')}',
          ].join(' · '),
        ),
        const SizedBox(height: 16),
        if (current != null && current != show.id)
          Text(
            context.tr(
              '会替换此来源原有的关联 #$current。',
              'Replaces the previous link to #$current.',
            ),
          ),
        Text(
          context.tr(
            '请核对季度和编号。仅编号一致的正片会记录进度，已登录时还需先加入 Bangumi 收藏。',
            'Make sure the season and numbering match. Only numbered main episodes are tracked. When signed in, add the show to your collection first.',
          ),
        ),
      ],
    ),
    confirmLabel: context.tr('确认关联', 'Link season'),
  );
  if (!agree ||
      !context.mounted ||
      ModalRoute.of(context)?.isCurrent == false) {
    return false;
  }
  await app.linkBangumi(detail.slug, show.id);
  if (context.mounted) {
    showSuccessToast(
      context,
      context.tr('已关联 Bangumi 条目', 'Linked to Bangumi'),
      icon: Icons.link_rounded,
    );
  }
  return true;
}

class _FindMatch extends StatefulWidget {
  const _FindMatch(this.app, this.detail);
  final AppController app;
  final AnimeDetail detail;
  @override
  State<_FindMatch> createState() => _FindMatchState();
}

class _FindMatchState extends State<_FindMatch> {
  AppController get app => widget.app;
  AnimeDetail get detail => widget.detail;
  late final titles = {
    detail.nativeTitle,
    detail.jpTitle,
    detail.enTitle,
    detail.romajiTitle,
  }.where((v) => v.trim().isNotEmpty).toList();
  late final text = TextEditingController(text: titles.firstOrNull);
  String query = '';
  bool busy = false;
  @override
  void dispose() {
    text.dispose();
    super.dispose();
  }

  Future<List<BangumiSubject>> _read() async {
    if (query.isEmpty) {
      final result = await app.catalog.index.find(
        aniList: detail.anilistId,
        mal: detail.malId,
      );
      if (result != null) return [result.subject];
      if (text.text.trim().isEmpty) return [];
      return app.catalog.index.search(
        text.text,
        year: int.tryParse(detail.year),
      );
    }
    final link = BangumiLink.fromText(query);
    final id = link?.page == 'subject' ? link!.id : int.tryParse(query);
    if (id != null && id > 0 && id < 1000000000) {
      final item = await app.bangumi.client.subject(id);
      return item.type == 2 ? [item] : [];
    }
    if (BangumiLink.sensitive(query) || query.contains('://') || link != null) {
      return [];
    }
    final found = await app.bangumi.client.search(query);
    return found.items;
  }

  void _select(BangumiSubject show) async {
    setState(() => busy = true);
    await bgmAction(context, () async {
      final agreed = await _confirm(context, app, detail, show);
      if (agreed && mounted && ModalRoute.of(context)?.isCurrent != false) {
        Navigator.pop(context);
      }
    });
    if (mounted) setState(() => busy = false);
  }

  @override
  Widget build(BuildContext context) {
    void search(String title) {
      text.text = title;
      setState(() => query = title.trim());
    }

    return BgmScaffold(
      title: context.tr('关联 Bangumi', 'Link to Bangumi'),
      child: ListView(
        padding: bgmPadding(context),
        children: [
          Text(detail.enTitle, style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 16),
          NouveauTextField(
            controller: text,
            maxLength: 180,
            textInputAction: TextInputAction.search,
            onSubmitted: search,
            label: context.tr('标题、条目 ID 或链接', 'Title, subject ID or link'),
            showCounter: false,
            suffixIcon: ValueListenableBuilder<TextEditingValue>(
              valueListenable: text,
              builder: (context, value, _) => Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (value.text.isNotEmpty)
                    NouveauIconButton(
                      tooltip: context.tr('清空', 'Clear'),
                      onPressed: () {
                        text.clear();
                        setState(() => query = '');
                      },
                      icon: const Icon(Icons.close_rounded),
                    ),
                  NouveauIconButton(
                    tooltip: context.tr('搜索', 'Search'),
                    onPressed: () => search(text.text),
                    icon: const Icon(Icons.search_rounded),
                  ),
                ],
              ),
            ),
          ),
          if (titles.length > 1)
            NouveauScrollStrip(
              children: [
                for (final title in titles)
                  NouveauChip.action(
                    label: Text(title),
                    onPressed: () => search(title),
                  ),
              ],
            ),
          if (app.bangumiSubjectFor(detail.slug) != null)
            NouveauButton(
              variant: NouveauButtonVariant.text,
              onPressed: busy
                  ? null
                  : () => bgmAction(context, () async {
                      await app.linkBangumi(detail.slug, null);
                      if (mounted &&
                          ModalRoute.of(this.context)?.isCurrent != false) {
                        showSuccessToast(
                          this.context,
                          this.context.tr(
                            '已解除关联，进度保留',
                            'Unlinked. Progress kept.',
                          ),
                        );
                        Navigator.pop(this.context);
                      }
                    }),
              icon: const Icon(Icons.link_off_rounded),
              label: Text(
                context.tr('解除关联，保留已记进度', 'Unlink and keep progress'),
              ),
            ),
          BgmLabel(
            query.isEmpty
                ? context.tr('本地匹配建议', 'Local suggestions')
                : context.tr('搜索结果', 'Results'),
          ),
          BgmRead<List<BangumiSubject>>(
            identity: query,
            load: _read,
            builder: (items) => items.isEmpty
                ? BgmMessage(
                    context.tr(
                      '未找到匹配项，试试其他名称或条目 ID',
                      'No match. Try another title or the Bangumi ID.',
                    ),
                  )
                : Column(
                    children: [
                      for (final item in items)
                        NouveauListTile(
                          leading: BgmFace(
                            url: item.coverUrl,
                            size: 40,
                            poster: true,
                          ),
                          title: Text(item.title),
                          subtitle: Text(
                            [
                              item.name,
                              item.date,
                              '#${item.id}',
                            ].where((v) => v.isNotEmpty).join(' · '),
                          ),
                          onTap: busy ? null : () => _select(item),
                          trailing: const Icon(Icons.add_link_rounded),
                        ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}

/// English sources are opt-in from a Bangumi detail page. Opening a mainland
/// detail page by itself never contacts the English catalogue.
class EnglishMatches extends StatefulWidget {
  const EnglishMatches({
    super.key,
    required this.controller,
    required this.subject,
  });
  final AppController controller;
  final BangumiSubject subject;
  @override
  State<EnglishMatches> createState() => _EnglishMatchesState();
}

class _EnglishMatchesState extends State<EnglishMatches> {
  AppController get app => widget.controller;
  BangumiSubject get show => widget.subject;
  late final names =
      {
            if (app.catalog.index.englishTitle(show.id)
                case final String english)
              english,
            ...show.aliases.where((v) => RegExp(r'^[A-Za-z]').hasMatch(v)),
            show.name,
            show.nameCn,
            ...show.aliases,
          }
          .where(
            (v) =>
                v.trim().isNotEmpty &&
                v.length <= 160 &&
                !BangumiLink.sensitive(v) &&
                !v.contains('://'),
          )
          .take(12)
          .toList();
  late final text = TextEditingController(text: names.firstOrNull);
  late String query = app.linkedEnglishShows(show.id).isEmpty ? text.text : '';
  // A linked title and several search results can all share the same URL.
  ({String url, int? index})? pending;
  int generation = 0;
  @override
  void dispose() {
    text.dispose();
    super.dispose();
  }

  Future<void> _openMatch(String url, {int? index}) async {
    if (pending != null) return;
    final ticket = generation;
    final route = ModalRoute.of(context);
    bool current() => ticket == generation && route?.isCurrent != false;
    setState(() => pending = (url: url, index: index));
    try {
      final detail = await app.client.fetchDetail(url);
      if (!mounted || !current()) return;
      if (app.useBangumi &&
          app.bangumiSubjectFor(detail.slug) != show.id &&
          !await _confirm(context, app, detail, show)) {
        return;
      }
      if (mounted && current()) {
        await Navigator.of(context).pushReplacement<void, void>(
          MaterialPageRoute(
            builder: (_) => AnimeDetailScreen(
              controller: app,
              infoUrl: detail.infoUrl,
              initialDetail: detail,
            ),
          ),
        );
      }
    } catch (error) {
      if (mounted && current()) {
        showErrorToast(context, bgmError(context, error));
      }
    } finally {
      if (mounted && ticket == generation) setState(() => pending = null);
    }
  }

  void _search(String name) {
    if (BangumiLink.sensitive(name) ||
        name.contains('://') ||
        name.trim().isEmpty) {
      return;
    }
    _replaceQuery(name);
  }

  void _replaceQuery(String value) {
    text.text = value;
    setState(() {
      pending = null;
      query = value.trim();
      generation++;
    });
  }

  @override
  Widget build(BuildContext context) {
    final links = app.linkedEnglishShows(show.id);
    Widget spinner(IconData icon) => NouveauCinemaSpinner(
      size: 24,
      icon: icon,
      color: context.nouveau.accentInk,
    );
    return BgmScaffold(
      title: context.tr('查找英文片源', 'Find English sources'),
      child: ListView(
        padding: bgmPadding(context),
        children: [
          Text(
            bgmTitle(app, show),
            style: Theme.of(context).textTheme.titleLarge,
          ),
          if (links.isNotEmpty) ...[
            BgmLabel(context.tr('已关联', 'Linked')),
            for (final url in links)
              NouveauListTile(
                title: Text(Uri.parse(url).pathSegments.last),
                leading: const Icon(Icons.link_rounded),
                trailing: pending == (url: url, index: null)
                    ? spinner(Icons.link_rounded)
                    : const Icon(Icons.play_arrow_rounded, size: 24),
                onTap: pending == null ? () => _openMatch(url) : null,
              ),
          ],
          const SizedBox(height: 16),
          NouveauTextField(
            controller: text,
            textInputAction: TextInputAction.search,
            maxLength: 160,
            onSubmitted: _search,
            label: context.tr('英文或日文名称', 'English or Japanese title'),
            showCounter: false,
            suffixIcon: ValueListenableBuilder<TextEditingValue>(
              valueListenable: text,
              builder: (context, value, _) => Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (value.text.isNotEmpty)
                    NouveauIconButton(
                      tooltip: context.tr('清空', 'Clear'),
                      onPressed: () => _replaceQuery(''),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  NouveauIconButton(
                    onPressed: () => _search(text.text),
                    tooltip: context.tr('搜索', 'Search'),
                    icon: const Icon(Icons.search_rounded),
                  ),
                ],
              ),
            ),
          ),
          NouveauScrollStrip(
            children: [
              for (final name in names)
                NouveauChip.action(
                  label: Text(name),
                  onPressed: () => _search(name),
                ),
            ],
          ),
          if (query.isNotEmpty) ...[
            const BgmLabel('9anime.ms'),
            BgmRead<List<AnimeCardItem>>(
              identity: generation,
              load: () => app.client.search(query),
              placeholder: NouveauListTile(
                contentPadding: EdgeInsets.zero,
                leading: const NouveauStreamingShimmer(
                  width: 38,
                  height: 54,
                  radius: 11,
                ),
                title: const NouveauSkeletonLine(fraction: .75, lineHeight: 24),
                subtitle: const NouveauSkeletonLine(
                  fraction: .48,
                  height: 10,
                  lineHeight: 20,
                ),
                trailing: pending == null
                    ? spinner(Icons.radar_rounded)
                    : const SizedBox.square(dimension: 24),
              ),
              builder: (items) => items.isEmpty
                  ? BgmMessage(
                      context.tr('没有结果，试试别名', 'Try a different title.'),
                    )
                  : Column(
                      children: [
                        for (final (index, item) in items.indexed)
                          NouveauListTile(
                            contentPadding: EdgeInsets.zero,
                            leading: BgmFace(
                              url: item.posterUrl,
                              size: 38,
                              poster: true,
                            ),
                            title: Text(item.enTitle),
                            subtitle: Text(
                              [
                                item.meta,
                                if (item.dubCount > 0) 'DUB ${item.dubCount}',
                                if (item.subCount > 0) 'SUB ${item.subCount}',
                              ].where((v) => v.isNotEmpty).join(' · '),
                            ),
                            trailing: pending?.index == index
                                ? spinner(Icons.link_rounded)
                                : const Icon(
                                    Icons.chevron_right_rounded,
                                    size: 24,
                                  ),
                            onTap: pending == null
                                ? () => _openMatch(item.infoUrl, index: index)
                                : null,
                          ),
                      ],
                    ),
            ),
          ],
        ],
      ),
    );
  }
}
