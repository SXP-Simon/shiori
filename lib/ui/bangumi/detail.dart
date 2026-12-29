import 'dart:async';
import 'dart:math' as math;

import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter/material.dart';
import 'package:shiori/core/share/shiori_share.dart';
import 'package:shiori/data/bangumi_bridge.dart';
import 'package:shiori/data/reading/adaptation_cutoff.dart';
import 'package:shiori/data/reading/cross_tracker_links.dart';
import 'package:shiori/data/sources/source_library.dart';
import 'package:shiori/data/title_index.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/state/bangumi_session.dart';
import 'package:shiori/ui/anilist/navigation.dart';
import 'package:shiori/ui/bangumi/browse.dart';
import 'package:shiori/ui/bangumi/common.dart';
import 'package:shiori/ui/bangumi/community.dart';
import 'package:shiori/ui/bangumi/episodes.dart';
import 'package:shiori/ui/bangumi/hub.dart';
import 'package:shiori/ui/bangumi/navigation.dart';
import 'package:shiori/ui/bangumi/people.dart';
import 'package:shiori/ui/bangumi/shelf_pane.dart';
import 'package:shiori/ui/bangumi/revisions.dart';
import 'package:shiori/ui/bangumi/source_panel.dart';
import 'package:shiori/ui/bangumi/tracking.dart';
import 'package:shiori/ui/bangumi/watch_settings.dart';
import 'package:shiori/ui/reading/anime_source_handoff_card.dart';
import 'package:shiori/ui/sources/source_settings.dart';
import 'package:shiori/ui/widgets/cross_tracker_align_sheet.dart';
import 'package:shiori/ui/widgets/download_batch_sheet.dart';
import 'package:shiori_ui/shiori_ui.dart';

class BangumiDetailScreen extends StatefulWidget {
  const BangumiDetailScreen({
    super.key,
    required this.controller,
    required this.id,
    this.initial,
    this.cutoffClient,
    this.bookLinks,
  });
  final AppController controller;
  final int id;
  final BangumiSubject? initial;
  final AdaptationCutoffClient? cutoffClient;
  final CrossTrackerBookLinks? bookLinks;
  @override
  State<BangumiDetailScreen> createState() => _BangumiDetailScreenState();
}

class _BangumiDetailScreenState extends State<BangumiDetailScreen> {
  AppController get app => widget.controller;
  int get id => widget.id;
  String get slug => bangumiSlug(id);
  String get url => 'https://bgm.tv/subject/$id';
  BangumiSubject? subject;
  List<BangumiEpisode> episodes = const [];
  Set<int> numbers = {};
  TitleRow? row;
  bool loading = true,
      metadata = false,
      failed = false,
      scanning = false,
      scanned = false;
  CancelToken? _scanToken;
  int revision = 0;
  late int sourceRevision;
  @override
  void initState() {
    super.initState();
    sourceRevision = app.sources.revision;
    app.sources.addListener(_sourceChanged);
    subject = widget.initial ?? app.bangumi.entry(id)?.subject;
    final record = app.catalog.memory(id);
    if (record != null) {
      subject = record.subject;
      episodes = record.episodes;
      metadata = true;
    }
    if (subject == null) {
      final saved = app.bookmarks.where((v) => v.slug == slug).firstOrNull;
      final progress = app.progressFor(slug);
      subject = bangumiBookmark(id, saved);
      if (subject == null && progress != null) {
        subject = BangumiSubject(
          id: id,
          name: progress.jpTitle,
          nameCn: progress.enTitle,
          coverUrl: progress.posterUrl,
        );
      }
    }
    unawaited(_local());
    unawaited(_load());
  }

  void _sourceChanged() {
    if (!mounted || sourceRevision == app.sources.revision) return;
    _scanToken?.cancel();
    _scanToken = null;
    setState(() {
      sourceRevision = app.sources.revision;
      numbers = {};
      scanning = scanned = false;
    });
  }

  @override
  void dispose() {
    app.sources.removeListener(_sourceChanged);
    _scanToken?.cancel();
    super.dispose();
  }

  Future<void> _local() async {
    final crossRef = app.catalog.index.find(bangumi: id);
    if (!metadata) {
      final local = await app.catalog.cached(id);
      if (mounted && loading && !metadata && local != null) {
        setState(() {
          subject = local.subject;
          episodes = local.episodes;
          metadata = true;
        });
      }
    }
    final value = await crossRef;
    if (mounted && value != null) {
      setState(() {
        row = value;
        subject ??= value.subject;
      });
    }
  }

  Future<void> _load({bool force = false}) async {
    if (force) {
      if (loading) return;
      setState(() {
        failed = false;
        loading = true;
        revision++;
      });
    }
    final progress = app.bangumi.refreshSubject(id, manual: force);
    try {
      final data = await app.catalog.fetch(
        id,
        force: force,
        onSubject: (item) {
          if (mounted) {
            setState(() {
              subject = item;
              metadata = true;
            });
          }
        },
      );
      if (mounted) {
        setState(() {
          subject = data.subject;
          metadata = true;
          episodes = data.episodes;
          loading = false;
        });
      }
    } catch (_) {
      final record = await app.catalog.cached(id);
      if (mounted) {
        setState(() {
          if (record != null) {
            subject = record.subject;
            episodes = record.episodes;
          }
          loading = false;
          failed = true;
        });
      }
    } finally {
      // A pull-to-refresh should finish after both the catalogue and the
      // chapter marks. Initial rendering never waits for a signed-in account.
      if (force) await progress;
    }
  }

  Future<void> _scan(AnimeDetail detail) async {
    if (scanning) {
      _scanToken?.cancel();
      _scanToken = null;
      setState(() => scanning = false);
      return;
    }
    if (app.sources.enabledCount == 0) {
      await openSources(context, app);
      if (!mounted ||
          ModalRoute.of(context)?.isCurrent == false ||
          app.sources.enabledCount == 0) {
        return;
      }
    }
    final cancel = _scanToken = CancelToken();
    setState(() {
      scanning = true;
      scanned = false;
      numbers = {};
    });
    try {
      await for (final batch in app.sources.search(
        sourceTitles(detail),
        subjectKey: slug,
        cancelToken: cancel,
      )) {
        if (!mounted || cancel.isCancelled) return;
        if (batch.roads.isNotEmpty) {
          setState(() {
            for (final road in batch.roads) {
              numbers.addAll(road.episodes.keys);
            }
          });
        }
      }
    } catch (_) {
      // Keep useful partial results. Per-source diagnostics are in Match.
    } finally {
      if (mounted && _scanToken == cancel) {
        _scanToken = null;
        setState(() {
          scanning = false;
          scanned = !cancel.isCancelled;
        });
      }
    }
  }

  Future<void> _match(AnimeDetail detail) async {
    await pushBgm<void>(
      context,
      SourceMatchScreen(
        library: app.sources,
        titles: sourceTitles(detail),
        subjectKey: slug,
      ),
    );
    if (mounted &&
        ModalRoute.of(context)?.isCurrent != false &&
        !scanning &&
        app.sources.enabledCount > 0 &&
        detail.episodes.isEmpty) {
      await _scan(detail);
    }
  }

  void _openEpisodeList(BangumiSubject s) => pushBgm<void>(
    context,
    BgmEpisodeList(controller: app, subject: s, episodes: episodes),
  );
  void _openCommunity(BangumiSubject s) =>
      pushBgm<void>(context, BgmCommunity(controller: app, subject: s));

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      app,
      app.bangumi,
      app.downloads.libraryChanges,
    ]),
    builder: (context, _) {
      final s = subject;
      final isAnime = s?.type == 2;
      final schedule = isAnime ? row?.broadcastThisWeek(DateTime.now()) : null;
      final plannedDay = app.catalog.calendar.entries
          .where((v) => v.value.any((e) => e.id == id))
          .firstOrNull
          ?.key;
      final showSchedule =
          schedule != null &&
          (plannedDay == null ||
              schedule.add(const Duration(hours: 9)).weekday == plannedDay);
      final progress = app.progressFor(slug);
      final cached = app.downloads.cachedEpisodesFor(slug, AudioTrack.sub);
      final bookmark = bangumiBookmarkState(app, slug);
      if (cached.isNotEmpty) {
        final known = playbackEpisodes(id, episodes);
        cached.removeWhere(
          (n) =>
              known[n] != null &&
              app.downloads.taskFor(
                    slug,
                    n,
                    AudioTrack.sub,
                    watchUrl: bangumiWatchUrl(id, known[n]!.id, n),
                  ) ==
                  null,
        );
      }
      final localExtra = <int>{
        ...numbers,
        ...cached,
        if (progress != null) progress.episodeNumber,
      };
      final detail = isAnime
          ? s!.playback(
              episodes,
              sourceNumbers: localExtra,
              extraAliases: app.catalog.index.aliasesFor(id),
            )
          : null;
      final item = detail == null ? null : nextBgmEpisode(app, detail);
      final active = app.sources.enabledCount;
      final canPlay =
          item != null && (active > 0 || cached.contains(item.number));
      final noEpisode = detail == null || detail.episodes.isEmpty;
      final title = s == null ? '' : bgmTitle(app, s);
      final available = MediaQuery.sizeOf(context).width;
      final x = bgmInset(context);
      final expanded = metadata || !loading || episodes.isNotEmpty;
      final space = MediaQuery.paddingOf(context).bottom + 72;
      Widget block(Widget child, {double top = 0}) => SliverToBoxAdapter(
        child: Padding(
          padding: EdgeInsets.fromLTRB(x, top, x, 0),
          child: child,
        ),
      );
      final action = canPlay
          ? (progress != null &&
                    progress.episodeNumber == item.number &&
                    compatibleEpisodeUrls(
                      progress.episodeWatchUrl,
                      item.watchUrl,
                    )
                ? context.tr('续看 ${item.number}', 'Resume ${item.number}')
                : context.tr('播放 ${item.number}', 'Play ${item.number}'))
          : active == 0
          ? app.sources.entries.isEmpty
                ? context.tr('添加片源', 'Add sources')
                : context.tr('启用片源', 'Enable sources')
          : scanning
          ? context.tr('停止查找', 'Stop search')
          : context.tr('查找剧集', 'Find episodes');
      final dpr = MediaQuery.devicePixelRatioOf(context).clamp(1.0, 3.0);
      final heroBackdropUrl = s == null
          ? ''
          : bangumiCoverAt(s.coverUrl, math.min(available * dpr, 1200));
      final heroPosterUrl = s == null
          ? ''
          : bangumiCoverAt(
              s.coverUrl,
              (available < 540 ? 110 : 136) * dpr * 1.2,
            );
      return NouveauPage(
        body: NouveauRefreshIndicator(
          onRefresh: () => _load(force: true),
          child: CustomScrollView(
            cacheExtent: 600,
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              SliverToBoxAdapter(
                child: RepaintBoundary(
                  child: NouveauDetailHeroHeader(
                    key: ValueKey((bookmark.slug, bookmark.epoch)),
                    loading: loading && (!metadata || noEpisode && isAnime),
                    title: title.isEmpty && failed
                        ? context.tr('条目详情', 'Subject')
                        : title,
                    posterUrl: heroPosterUrl,
                    backdropUrl: heroBackdropUrl,
                    horizontalPadding: x,
                    backdropHeight: available < 620 ? 220 : 308,
                    // Bangumi supplies vertical cover art, including when the
                    // same picture is used across the wide header.
                    backdropAlignment: const Alignment(0, -.57),
                    posterPlaceholder: const Center(
                      child: ShioriCrest(size: 58),
                    ),
                    backdropPlaceholder: const Align(
                      alignment: AlignmentDirectional.bottomEnd,
                      child: NouveauSprig(),
                    ),
                    factChips: [
                      if (s != null) ...[
                        if (s.score > 0) '★ ${s.score.toStringAsFixed(1)}',
                        if (s.rank > 0) '#${s.rank}',
                        if (s.platform.isNotEmpty)
                          s.platform
                        else
                          bgmType(context, s.type),
                        if (s.year > 0) '${s.year}',
                        if (s.episodeCount > 0 && s.type == 2)
                          context.tr(
                            '${s.episodeCount} 集',
                            '${s.episodeCount} eps',
                          ),
                        if (s.type == 1 && s.volumes > 0)
                          context.tr(
                            '${s.volumes} 卷',
                            s.volumes == 1 ? '1 vol' : '${s.volumes} vols',
                          ),
                        if (s.type == 1 && s.episodeCount > 0)
                          context.tr(
                            '${s.episodeCount} 话',
                            s.episodeCount == 1
                                ? '1 ch'
                                : '${s.episodeCount} ch',
                          ),
                      ],
                    ],
                    primaryActionLabel: detail == null ? null : action,
                    primaryActionIcon: canPlay
                        ? Icons.play_arrow_rounded
                        : active == 0
                        ? Icons.playlist_add_rounded
                        : scanning
                        ? Icons.stop_rounded
                        : Icons.manage_search_rounded,
                    onPrimaryAction: detail == null
                        ? null
                        : canPlay
                        ? () => playBgmEpisode(context, app, detail, item)
                        : active == 0
                        ? () => openSources(context, app)
                        : () => _scan(detail),
                    actionTrailing: s == null
                        ? null
                        : BangumiTrackingButton(
                            session: app.bangumi,
                            subject: s,
                          ),
                    onBack: () => Navigator.maybePop(context),
                    isBookmarked: bookmark.marked,
                    onToggleBookmark: s == null
                        ? null
                        : () => toggleBangumiBookmark(
                            app,
                            s,
                            context: context,
                            expected: bookmark,
                          ),
                    bookmarkTooltip: context.tr(
                      '加入 Shiori 书签',
                      'Bookmark in Shiori',
                    ),
                    unbookmarkTooltip: context.tr(
                      '移除 Shiori 书签',
                      'Remove Shiori bookmark',
                    ),
                  ),
                ),
              ),
              if (failed && s != null)
                block(
                  BgmMessage(
                    context.tr(
                      '部分资料未能更新，已保留可用内容',
                      'Some data is unavailable. Showing what’s saved.',
                    ),
                    retry: () => _load(force: true),
                    icon: Icons.cloud_off_outlined,
                  ),
                ),
              if (s == null) ...[
                if (loading) block(const NouveauParagraphSkeleton(), top: 22),
                if (failed)
                  NouveauCrestEmptyState.sliver(
                    title: context.tr('条目加载失败', 'Could not load the title.'),
                    subtitle: bgmError(context, null),
                    actionLabel: context.tr('重试', 'Retry'),
                    actionIcon: Icons.refresh_rounded,
                    onAction: () => _load(force: true),
                    bottomPadding: NouveauAdaptiveShell.bottomInsetOf(context),
                    crestSize: 56,
                    footer: NouveauButton(
                      variant: NouveauButtonVariant.outlined,
                      onPressed: () =>
                          ShioriShare.openWithFeedback(context, url),
                      icon: const Icon(Icons.open_in_new_rounded),
                      label: Text(
                        context.tr('在 Bangumi 打开', 'Open on Bangumi'),
                      ),
                    ),
                  ),
              ] else ...[
                if (s.name.isNotEmpty &&
                    s.nameCn.isNotEmpty &&
                    s.name != s.nameCn)
                  block(
                    NouveauSelectableText(
                      title == s.name ? s.nameCn : s.name,
                      role: NouveauTextRole.title,
                    ),
                    top: 12,
                  ),
                block(
                  _Actions(
                    app: app,
                    subject: s,
                    detail: detail,
                    cached: cached.length,
                    bookLinks: widget.bookLinks,
                    community: () => _openCommunity(s),
                    episodes: episodes.isEmpty
                        ? null
                        : () => _openEpisodeList(s),
                  ),
                  top: 10,
                ),
                if (detail != null) ...[
                  if (active == 0 && canPlay)
                    block(
                      SourceSetupCard(
                        library: app.sources,
                        legacyRules: app.rules,
                      ),
                      top: 14,
                    )
                  else if (active > 0)
                    block(
                      _SourceControls(
                        app: app,
                        detail: detail,
                        scanned: scanned,
                        scanning: scanning,
                        numbers: numbers.length,
                        match: () => _match(detail),
                        scan: () => _scan(detail),
                      ),
                      top: 12,
                    ),
                ],
                if (showSchedule)
                  block(
                    BgmMessage(
                      [
                        context.tr('本周放送计划', 'Scheduled this week'),
                        bgmBroadcastTime(context, schedule),
                      ].join('\n'),
                      icon: Icons.schedule_rounded,
                    ),
                  ),
                if (s.summary.isNotEmpty)
                  block(
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        BgmLabel(
                          context.tr('简介', 'Synopsis'),
                          icon: Icons.auto_stories_rounded,
                        ),
                        NouveauExpandableText(
                          text: s.summary,
                          collapsedMaxLines: 4,
                        ),
                      ],
                    ),
                  )
                else if (loading && !metadata)
                  block(const NouveauParagraphSkeleton(), top: 24),
                if (detail != null) ...[
                  if (!noEpisode)
                    block(
                      RepaintBoundary(
                        child: _EpisodeGrid(
                          app: app,
                          subject: s,
                          episodes: episodes,
                          detail: detail,
                        ),
                      ),
                      top: 20,
                    )
                  else if (loading)
                    block(const NouveauEpisodeGridSkeleton(), top: 20)
                  else if (active == 0)
                    block(
                      BgmMessage(
                        context.tr(
                          '暂无可选正片。添加片源后可按来源查找剧集。',
                          'No numbered episodes yet. Add sources to look for episodes.',
                        ),
                      ),
                    ),
                  if (episodes.isNotEmpty)
                    block(
                      Align(
                        alignment: AlignmentDirectional.centerEnd,
                        child: NouveauButton(
                          variant: NouveauButtonVariant.text,
                          onPressed: () => _openEpisodeList(s),
                          icon: const Icon(Icons.format_list_bulleted_rounded),
                          label: Text(
                            context.tr(
                              '分集进度和讨论',
                              'Episode progress & discussion',
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
                if (expanded) ...[
                  block(
                    _Links(
                      app: app,
                      subject: s,
                      row: row,
                      bookLinks: widget.bookLinks,
                    ),
                    top: 12,
                  ),
                  if (s.tags.isNotEmpty || s.metaTags.isNotEmpty)
                    block(_Tags(app: app, subject: s)),
                  if (s.ratings.isNotEmpty ||
                      s.collection.isNotEmpty ||
                      s.votes > 0)
                    block(
                      RepaintBoundary(child: _Ratings(subject: s)),
                      top: 16,
                    ),
                  if (metadata && !s.nsfw && !s.locked)
                    block(
                      BgmInfo(
                        fields: s.info,
                        history: BgmRevisionsButton(
                          app: app,
                          kind: BangumiWiki.subject,
                          id: s.id,
                          title: title,
                        ),
                      ),
                      top: 12,
                    ),
                  block(_CommunityJump(open: () => _openCommunity(s)), top: 16),
                  if (!failed || metadata)
                    SliverPadding(
                      padding: EdgeInsets.symmetric(horizontal: x),
                      sliver: SliverList.list(
                        children: [
                          _Credits(
                            key: ValueKey(('cast', revision)),
                            app: app,
                            id: id,
                            characters: true,
                          ),
                          _Credits(
                            key: ValueKey(('staff', revision)),
                            app: app,
                            id: id,
                            characters: false,
                          ),
                          _Relations(
                            key: ValueKey(('relations', revision)),
                            app: app,
                            subject: s,
                            cutoffClient: widget.cutoffClient,
                          ),
                          BgmRecommendations(
                            key: ValueKey(('similar', revision)),
                            controller: app,
                            subject: s,
                          ),
                        ],
                      ),
                    ),
                ],
              ],
              if (!(s == null && failed))
                SliverToBoxAdapter(child: SizedBox(height: space)),
            ],
          ),
        ),
      );
    },
  );
}

class _Actions extends StatelessWidget {
  const _Actions({
    required this.app,
    required this.subject,
    required this.detail,
    required this.cached,
    required this.community,
    this.episodes,
    this.bookLinks,
  });
  final AppController app;
  final BangumiSubject subject;
  final AnimeDetail? detail;
  final int cached;
  final VoidCallback community;
  final VoidCallback? episodes;
  final CrossTrackerBookLinks? bookLinks;

  @override
  Widget build(BuildContext context) {
    final n = app.downloads.activeCountFor(subject.slug);
    Widget button(IconData icon, String text, VoidCallback open, {Key? key}) =>
        NouveauTheaterRoutePill(
          key: key,
          icon: icon,
          label: text,
          onTap: open,
          iconColor: Theme.of(context).colorScheme.primary,
        );
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        if (episodes != null)
          button(
            Icons.checklist_rounded,
            context.tr('分集', 'Episodes'),
            episodes!,
          ),
        if (detail?.episodes.isNotEmpty == true)
          button(
            n > 0
                ? Icons.downloading_rounded
                : Icons.download_for_offline_rounded,
            n > 0
                ? context.tr('缓存中 ($n)', 'Saving ($n)')
                : cached > 0
                ? context.tr('已缓存 ($cached)', 'Saved ($cached)')
                : context.tr('选集缓存', 'Download episodes'),
            () async {
              if (app.sources.enabledCount == 0 &&
                  !app.downloads.allTasks.any(
                    (t) => t.animeSlug == subject.slug,
                  )) {
                await openSources(context, app);
                if (!context.mounted || app.sources.enabledCount == 0) return;
              }
              if (context.mounted) {
                await showEpisodeDownloadSheet(
                  context,
                  controller: app,
                  detail: detail!,
                );
              }
            },
          ),
        if ((subject.type == 1 || subject.type == 2) && !subject.nsfw)
          button(
            Icons.sync_alt_rounded,
            context.tr('双站进度核对', 'Align trackers'),
            () => showCrossTrackerAlignSheet(
              context,
              app,
              bangumiSubject: subject,
              bookLinks: bookLinks,
            ),
            key: const ValueKey('bgm-align-trackers'),
          ),
        button(Icons.forum_outlined, context.tr('讨论', 'Discuss'), community),
        button(
          Icons.share_outlined,
          context.tr('分享', 'Share'),
          () => ShioriShare.showShareSheet(
            context,
            title: bgmTitle(app, subject),
            primaryUrl: subject.siteUrl,
            subject: subject.type == 2 ? null : context.tr('条目', 'title'),
            anime: AnimeShare(
              title: bgmTitle(app, subject),
              chinese: context.isChinese,
              bangumi: subject,
              source: detail,
            ),
          ),
        ),
      ],
    );
  }
}

class _SourceControls extends StatelessWidget {
  const _SourceControls({
    required this.app,
    required this.detail,
    required this.scanned,
    required this.scanning,
    required this.numbers,
    required this.match,
    required this.scan,
  });
  final AppController app;
  final AnimeDetail detail;
  final bool scanned, scanning;
  final int numbers;
  final VoidCallback match, scan;
  @override
  Widget build(BuildContext context) {
    final count = app.sources.enabledCount;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 6,
          children: [
            NouveauChip.action(
              avatar: const Icon(Icons.dynamic_feed_rounded, size: 16),
              label: Text(
                context.tr('$count 个源 · 自动选线', '$count sources · Auto'),
              ),
              onPressed: () => openSources(context, app),
            ),
            NouveauButton(
              variant: NouveauButtonVariant.text,
              onPressed: match,
              label: Text(context.tr('手动匹配', 'Match title')),
            ),
            NouveauButton(
              variant: NouveauButtonVariant.text,
              onPressed: scan,
              icon: scanning
                  ? NouveauCinemaSpinner(
                      size: 18,
                      icon: Icons.radar_rounded,
                      color: context.nouveau.accentInk,
                    )
                  : const Icon(Icons.radar_rounded, size: 18),
              label: IndexedStack(
                index: scanning ? 1 : 0,
                alignment: AlignmentDirectional.centerStart,
                children: [
                  Text(context.tr('片源分集', 'Check episodes')),
                  Text(context.tr('停止查找', 'Stop')),
                ],
              ),
            ),
          ],
        ),
        if (scanned)
          Text(
            numbers > 0
                ? context.tr(
                    '片源列出 $numbers 集。仅能与 Bangumi 正片对应的集数会自动同步。',
                    'Found $numbers episodes. Only episodes matched to Bangumi can sync.',
                  )
                : context.tr(
                    '没有找到匹配的剧集，试试手动匹配。',
                    'No matching episodes. Try matching the title manually.',
                  ),
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
      ],
    );
  }
}

class _EpisodeGrid extends StatelessWidget {
  const _EpisodeGrid({
    required this.app,
    required this.detail,
    required this.episodes,
    required this.subject,
  });
  final AppController app;
  final AnimeDetail detail;
  final BangumiSubject subject;
  final List<BangumiEpisode> episodes;
  @override
  Widget build(BuildContext context) {
    final progress = app.progressFor(subject.slug);
    final indexed = playbackEpisodes(subject.id, episodes);
    return NouveauEpisodePillGrid(
      episodes: [
        for (final e in detail.episodes)
          NouveauEpisodeItem(number: e.number, title: e.title, data: e),
      ],
      currentEpisodeNumber:
          progress != null &&
              detail.episodes.any(
                (item) =>
                    item.number == progress.episodeNumber &&
                    compatibleEpisodeUrls(
                      progress.episodeWatchUrl,
                      item.watchUrl,
                    ),
              )
          ? progress.episodeNumber
          : null,
      watchedEpisodes: {
        // Local history includes episodes merely opened. A source-only slot
        // can be resumed, but it is not a verified watched chapter.
        for (final v in indexed.entries)
          if (app.bangumi.episodeState(v.value.id) ==
              BangumiEpisodeState.watched)
            v.key,
      },
      onSelectEpisode: (e) =>
          playBgmEpisode(context, app, detail, e.data as EpisodeItem),
    );
  }
}

class _Links extends StatelessWidget {
  const _Links({
    required this.app,
    required this.subject,
    required this.row,
    this.bookLinks,
  });
  final AppController app;
  final BangumiSubject subject;
  final TitleRow? row;
  final CrossTrackerBookLinks? bookLinks;
  @override
  Widget build(BuildContext context) {
    final sites = row?.platforms ?? const <String, String>{};
    final links = bookLinks ?? CrossTrackerBookLinks.shared;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (sites.isNotEmpty) ...[
          BgmLabel(
            context.tr('正版平台', 'Official platforms'),
            icon: Icons.ondemand_video_outlined,
          ),
          Wrap(
            spacing: 8,
            children: [
              for (final e in sites.entries)
                NouveauChip.action(
                  avatar: const Icon(Icons.open_in_new_rounded, size: 16),
                  label: Text(e.key),
                  onPressed: () =>
                      ShioriShare.openWithFeedback(context, e.value),
                ),
            ],
          ),
          Text(
            context.tr(
              '来自 bangumi-data，片库和地区限制以平台为准',
              'From bangumi-data. Availability varies by region.',
            ),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          children: [
            NouveauChip.action(
              avatar: const Icon(Icons.open_in_new_rounded, size: 16),
              label: const Text('Bangumi'),
              onPressed: () =>
                  ShioriShare.openWithFeedback(context, subject.siteUrl),
            ),
            if (subject.type == 2 && row?.aniList != null)
              NouveauChip.action(
                avatar: const Icon(Icons.link_rounded, size: 17),
                label: const Text('AniList'),
                onPressed: () => openAniListUrl(
                  context,
                  app,
                  'https://anilist.co/anime/${row!.aniList}',
                ),
              ),
            if (subject.type == 1 && !subject.nsfw)
              ListenableBuilder(
                listenable: links,
                builder: (ctx, _) => FutureBuilder<CrossTrackerBookLink?>(
                  future: links.findByBangumi(subject.id),
                  builder: (ctx, snap) {
                    final paired = snap.data;
                    if (paired == null) return const SizedBox.shrink();
                    return NouveauChip.action(
                      key: const ValueKey('bgm-paired-anilist-chip'),
                      avatar: const Icon(Icons.link_rounded, size: 17),
                      label: const Text('AniList'),
                      onPressed: () => openAniListUrl(
                        ctx,
                        app,
                        'https://anilist.co/manga/${paired.aniListMangaId}',
                      ),
                    );
                  },
                ),
              ),
            if (subject.type == 2)
              NouveauChip.action(
                avatar: const Icon(Icons.travel_explore_rounded, size: 17),
                label: Text(context.tr('查找英文片源', 'Find English sources')),
                onPressed: () => pushBgm<void>(
                  context,
                  EnglishMatches(controller: app, subject: subject),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

class _Tags extends StatefulWidget {
  const _Tags({required this.app, required this.subject});
  final AppController app;
  final BangumiSubject subject;
  @override
  State<_Tags> createState() => _TagsState();
}

class _TagsState extends State<_Tags> {
  bool more = false;
  @override
  Widget build(BuildContext context) {
    final tags = {...widget.subject.metaTags, ...widget.subject.tags};
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        BgmLabel(context.tr('标签', 'Tags'), icon: Icons.local_offer_outlined),
        Wrap(
          spacing: 6,
          children: [
            for (final t in more ? tags : tags.take(10))
              NouveauChip.action(
                label: Text(t),
                onPressed: () => openBangumiSearch(
                  context,
                  widget.app,
                  type: widget.subject.type,
                  tag: t,
                  focus: false,
                ),
              ),
            if (tags.length > 10)
              NouveauButton(
                variant: NouveauButtonVariant.text,
                onPressed: () => setState(() => more = !more),
                label: Text(
                  more ? context.tr('收起', 'Less') : context.tr('更多', 'More'),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

class _Ratings extends StatelessWidget {
  const _Ratings({required this.subject});
  final BangumiSubject subject;
  @override
  Widget build(BuildContext context) {
    final c = subject.collection;
    return NouveauCard(
      child: NouveauExpansionTile(
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 18),
        leading: const Icon(Icons.bar_chart_rounded),
        title: Text(
          subject.score > 0
              ? context.tr(
                  '社区评分  ${subject.score.toStringAsFixed(1)}',
                  'Score  ${subject.score.toStringAsFixed(1)}',
                )
              : context.tr('社区统计', 'Community stats'),
        ),
        subtitle: Text(
          [
            if (subject.votes > 0)
              context.tr('${subject.votes} 人评分', '${subject.votes} votes'),
            if (subject.popularity > 0)
              context.tr(
                '${subject.popularity} 人收藏',
                '${subject.popularity} lists',
              ),
          ].join(' · '),
        ),
        children: [
          if (subject.ratings.isNotEmpty)
            BgmScoreBars(ratings: subject.ratings),
          if (c.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Wrap(
                spacing: 8,
                children: [
                  for (final (key, state) in [
                    ('wish', BangumiStatus.wish),
                    ('doing', BangumiStatus.watching),
                    ('collect', BangumiStatus.completed),
                    ('on_hold', BangumiStatus.onHold),
                    ('dropped', BangumiStatus.dropped),
                  ])
                    if (c[key] != null)
                      NouveauChip(
                        label: Text(
                          '${bangumiStatusLabel(context, state, type: subject.type)} ${c[key]}',
                        ),
                      ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _CommunityJump extends StatelessWidget {
  const _CommunityJump({required this.open});
  final VoidCallback open;
  @override
  Widget build(BuildContext context) => PrismListRow(
    leading: const PrismGlyphBadge(icon: Icons.forum_outlined),
    title: context.tr('社区讨论', 'Community'),
    subtitle: context.tr(
      '短评、话题、日志和收藏目录',
      'Comments, topics, reviews and collections',
    ),
    trailing: const Icon(Icons.chevron_right_rounded),
    onTap: open,
  );
}

class _Credits extends StatelessWidget {
  const _Credits({
    super.key,
    required this.app,
    required this.id,
    required this.characters,
  });
  final AppController app;
  final int id;
  final bool characters;
  @override
  Widget build(BuildContext context) {
    final label = bgmCreditsLabel(context, characters);
    return BgmRead<List<BangumiPerson>>(
      load: () => characters
          ? app.bangumi.client.characters(id)
          : app.bangumi.client.persons(id),
      placeholder: Padding(
        padding: const EdgeInsets.only(top: 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const NouveauSkeletonLine(fraction: .42, height: 15),
            const SizedBox(height: 12),
            NouveauScrollStrip(
              children: List.generate(
                7,
                (_) => const SizedBox(
                  width: 100,
                  child: Column(
                    children: [
                      NouveauStreamingShimmer(
                        width: 88,
                        height: 88,
                        radius: 44,
                      ),
                      SizedBox(height: 10),
                      NouveauSkeletonLine(fraction: .8),
                      SizedBox(height: 6),
                      NouveauSkeletonLine(fraction: .6),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
      onError: (_, retry) => BgmMessage(
        context.tr('$label 暂不可用', '$label unavailable.'),
        retry: retry,
      ),
      builder: (items) => items.isEmpty
          ? const SizedBox.shrink()
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                BgmLabel(
                  label,
                  count: items.length,
                  icon: characters
                      ? Icons.masks_outlined
                      : Icons.movie_creation_outlined,
                  trailing: NouveauIconButton(
                    tooltip: context.tr('查看全部', 'View all'),
                    icon: const Icon(Icons.chevron_right_rounded),
                    onPressed: () => pushBgm<void>(
                      context,
                      BgmCreditsPage(
                        controller: app,
                        subjectId: id,
                        characters: characters,
                        initial: items,
                      ),
                    ),
                  ),
                ),
                BgmPeopleRail(controller: app, items: items.take(20).toList()),
              ],
            ),
    );
  }
}

const _relationOrder = <String>['原作', '书籍', '动画', '前传', '续集', '番外', '不同演绎'];

String _bgmRelationLabel(BuildContext context, String raw) => switch (raw) {
  '原作' => context.tr('原作', 'Source'),
  '书籍' => context.tr('书籍', 'Books'),
  '动画' => context.tr('动画', 'Anime'),
  '前传' => context.tr('前传', 'Prequel'),
  '续集' => context.tr('续集', 'Sequel'),
  '番外' => context.tr('番外', 'Spin-off'),
  '不同演绎' => context.tr('不同演绎', 'Alternative'),
  _ => raw,
};

IconData _bgmRelationIcon(String raw, int fallbackType) => switch (raw) {
  '原作' || '书籍' => Icons.menu_book_rounded,
  '动画' => Icons.live_tv_rounded,
  '前传' => Icons.skip_previous_rounded,
  '续集' => Icons.skip_next_rounded,
  '番外' => Icons.auto_awesome_outlined,
  '不同演绎' => Icons.alt_route_rounded,
  _ =>
    fallbackType == 1
        ? Icons.menu_book_rounded
        : fallbackType == 2
        ? Icons.live_tv_rounded
        : Icons.hub_outlined,
};

Future<void> _openRelatedChoices(
  BuildContext context,
  AppController app, {
  required String title,
  required IconData icon,
  required List<BangumiSubject> candidates,
}) async {
  if (candidates.isEmpty) return;
  final choice = candidates.length == 1
      ? candidates.single
      : await showNouveauSelectOptionSheet<BangumiSubject?>(
          context: context,
          title: title,
          titleIcon: icon,
          selectedValue: null,
          options: [
            for (final item in candidates)
              NouveauSelectOption(
                value: item,
                label: bgmTitle(app, item),
                icon: item.type == 1
                    ? Icons.menu_book_rounded
                    : item.type == 2
                    ? Icons.live_tv_rounded
                    : icon,
                tag: [
                  if (item.platform.isNotEmpty)
                    item.platform
                  else
                    bgmType(context, item.type),
                  if (item.year > 0) '${item.year}',
                  '#${item.id}',
                ].join(' · '),
              ),
          ],
        );
  if (!context.mounted || choice == null) return;
  openBgmSubject(context, app, choice);
}

class _Relations extends StatelessWidget {
  const _Relations({
    super.key,
    required this.app,
    required this.subject,
    this.cutoffClient,
  });
  final AppController app;
  final BangumiSubject subject;
  final AdaptationCutoffClient? cutoffClient;
  @override
  Widget build(BuildContext context) {
    void open(BangumiSubject other) => openBgmSubject(context, app, other);
    return BgmRead<List<BangumiSubject>>(
      load: () => app.bangumi.client.relations(subject.id),
      placeholder: BgmShelf(
        controller: app,
        items: const [],
        loading: true,
        onOpen: open,
      ),
      onError: (_, retry) => BgmMessage(
        context.tr('关联作品暂不可用', 'Related titles unavailable.'),
        retry: retry,
      ),
      builder: (items) {
        final groups = <String, List<BangumiSubject>>{};
        final seen = {subject.id};
        final visible = <BangumiSubject>[];
        for (final other in items) {
          if (other.nsfw ||
              other.locked ||
              other.id <= 0 ||
              other.title.isEmpty ||
              !const {1, 2, 3, 4, 6}.contains(other.type)) {
            continue;
          }
          if (!seen.add(other.id)) continue;
          visible.add(other);
          final tag = other.relation.isEmpty
              ? switch (other.type) {
                  1 => '书籍',
                  2 => '动画',
                  _ => bgmType(context, other.type),
                }
              : other.relation;
          (groups[tag] ??= []).add(other);
        }
        if (groups.isEmpty) return const SizedBox.shrink();
        final ordered = <String, List<BangumiSubject>>{
          for (final key in _relationOrder)
            if (groups.containsKey(key)) key: groups[key]!,
          for (final entry in groups.entries)
            if (!_relationOrder.contains(entry.key)) entry.key: entry.value,
        };
        final sourceBooks = subject.type == 2
            ? (visible
                  .where(
                    (other) =>
                        other.type == 1 &&
                        (other.relation == '原作' ||
                            other.relation == '书籍' ||
                            other.relation.isEmpty),
                  )
                  .toList()
                ..sort((a, b) {
                  int rank(BangumiSubject s) => s.relation == '原作'
                      ? 0
                      : s.relation == '书籍'
                      ? 1
                      : 2;
                  final r = rank(a).compareTo(rank(b));
                  if (r != 0) return r;
                  return a.year.compareTo(b.year);
                }))
            : const <BangumiSubject>[];
        final shelf = _RelationShelf(
          app: app,
          groups: ordered,
          allItems: visible,
        );
        if (sourceBooks.isEmpty) return shelf;
        final sessionEpoch = app.bangumi.epoch;
        final handoffCard = AnimeSourceHandoffCard(
          key: ValueKey('bgm-handoff-${subject.id}'),
          cutoffClient: cutoffClient,
          isRelevant: () => app.bangumi.epoch == sessionEpoch,
          queryAliases: [
            if (subject.name.isNotEmpty) subject.name,
            if (subject.nameCn.isNotEmpty) subject.nameCn,
            ...app.catalog.index.aliasesFor(subject.id).take(2),
          ],
          candidates: [
            for (final book in sourceBooks)
              SourceWorkCandidate(
                key: 'bgm-${book.id}',
                title: bgmTitle(app, book),
                mediaBadge: book.platform.isNotEmpty
                    ? book.platform
                    : bgmType(context, book.type),
                subtitle: [
                  if (book.relation.isNotEmpty)
                    _bgmRelationLabel(context, book.relation),
                  if (book.year > 0) '${book.year}',
                  if (book.volumes > 0)
                    context.tr(
                      '${book.volumes} 卷',
                      book.volumes == 1 ? '1 vol' : '${book.volumes} vols',
                    ),
                  if (book.episodeCount > 0)
                    context.tr(
                      '${book.episodeCount} 话',
                      '${book.episodeCount} ch',
                    ),
                  '#${book.id}',
                ].join(' · '),
                isNovel:
                    book.platform.contains('小说') ||
                    book.platform.toLowerCase().contains('novel'),
                isManga:
                    book.platform.contains('漫') ||
                    book.platform.toLowerCase().contains('manga'),
                year: book.year > 0 ? book.year : null,
                volumes: book.volumes > 0 ? book.volumes : null,
                chapters: book.episodeCount > 0 ? book.episodeCount : null,
                queryAliases: [
                  if (book.name.isNotEmpty) book.name,
                  if (book.nameCn.isNotEmpty) book.nameCn,
                ],
                onOpen: () => openBgmSubject(context, app, book),
                onTrack: (cutoff) {
                  if (!context.mounted || app.bangumi.epoch != sessionEpoch) {
                    return;
                  }
                  showBangumiTracking(
                    context,
                    app.bangumi,
                    book,
                    initialStatus: BangumiStatus.watching,
                    initialChapters: cutoff?.endChapter,
                    initialVolumes: cutoff?.endVolume,
                  );
                },
              ),
          ],
        );
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 16, bottom: 12),
              child: handoffCard,
            ),
            shelf,
          ],
        );
      },
    );
  }
}

class _RelationShelf extends StatefulWidget {
  const _RelationShelf({
    required this.app,
    required this.groups,
    required this.allItems,
  });
  final AppController app;
  final Map<String, List<BangumiSubject>> groups;
  final List<BangumiSubject> allItems;
  @override
  State<_RelationShelf> createState() => _RelationShelfState();
}

class _RelationShelfState extends State<_RelationShelf> {
  String tag = '';

  void _openFromCard(BuildContext context, BangumiSubject selected) {
    final normalized = bgmTitle(widget.app, selected).trim().toLowerCase();
    final sameTitle = widget.allItems
        .where(
          (item) =>
              bgmTitle(widget.app, item).trim().toLowerCase() == normalized,
        )
        .toList(growable: false);
    if (sameTitle.length > 1) {
      _openRelatedChoices(
        context,
        widget.app,
        title: bgmTitle(widget.app, selected),
        icon: _bgmRelationIcon(selected.relation, selected.type),
        candidates: sameTitle,
      );
      return;
    }
    openBgmSubject(context, widget.app, selected);
  }

  String _badgeFor(BuildContext context, BangumiSubject other) {
    final media = bgmType(context, other.type);
    if (other.relation.isEmpty) return media;
    final relation = _bgmRelationLabel(context, other.relation);
    return relation == media ? media : '$relation · $media';
  }

  @override
  Widget build(BuildContext context) {
    final groups = widget.groups;
    final items = groups[tag] ?? widget.allItems;
    final quickKeys = [
      for (final key in _relationOrder)
        if (groups.containsKey(key)) key,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        BgmLabel(
          context.tr('关联作品', 'Related titles'),
          icon: Icons.hub_outlined,
          count: items.length,
        ),
        if (quickKeys.isNotEmpty) ...[
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final key in quickKeys)
                Builder(
                  builder: (context) {
                    final list = groups[key]!;
                    final single = list.length == 1 ? list.single : null;
                    final label = _bgmRelationLabel(context, key);
                    final icon = _bgmRelationIcon(key, list.first.type);
                    final format = single == null
                        ? ''
                        : (single.platform.isNotEmpty
                              ? single.platform
                              : bgmType(context, single.type));
                    return NouveauTheaterRoutePill(
                      key: ValueKey('bgm-relation-pill-$key'),
                      icon: icon,
                      iconColor: context.nouveau.scheme.primary,
                      label: single == null
                          ? '$label · ${list.length}'
                          : '$label · $format · ${bgmTitle(widget.app, single)}',
                      onTap: () => _openRelatedChoices(
                        context,
                        widget.app,
                        title: label,
                        icon: icon,
                        candidates: list,
                      ),
                    );
                  },
                ),
            ],
          ),
          const SizedBox(height: 12),
        ],
        NouveauTabs<String>.segmented(
          options: {
            '': context.tr('全部', 'All'),
            for (final key in groups.keys) key: _bgmRelationLabel(context, key),
          },
          selected: tag,
          onSelect: (v) => setState(() => tag = v),
        ),
        const SizedBox(height: 14),
        BgmShelf(
          key: ValueKey(tag),
          controller: widget.app,
          items: items,
          badgeFor: (s) => _badgeFor(context, s),
          onOpen: (s) => _openFromCard(context, s),
        ),
      ],
    );
  }
}
