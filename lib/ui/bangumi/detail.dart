import 'dart:async';
import 'dart:math' as math;

import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter/material.dart';
import 'package:shiori/core/share/shiori_share.dart';
import 'package:shiori/data/bangumi_bridge.dart';
import 'package:shiori/data/reading/reading_title.dart';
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
import 'package:shiori/ui/reading/book_finder.dart';
import 'package:shiori/ui/sources/source_settings.dart';
import 'package:shiori/ui/widgets/download_batch_sheet.dart';
import 'package:shiori_ui/shiori_ui.dart';

class BangumiDetailScreen extends StatefulWidget {
  const BangumiDetailScreen({
    super.key,
    required this.controller,
    required this.id,
    this.initial,
  });
  final AppController controller;
  final int id;
  final BangumiSubject? initial;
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
  final _related = _RelatedTitles();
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

  Widget _relatedButton(BuildContext context, BangumiSubject subject) {
    final books = subject.type == 2;
    final label = books
        ? context.tr('关联书籍', 'Related books')
        : context.tr('关联动画', 'Related anime');
    void open() => pushBgm<void>(
      context,
      BgmScaffold(
        title: label,
        child: _Relations(
          app: app,
          subject: subject,
          source: _related,
          crossMedia: true,
        ),
      ),
    );
    final icon = books ? Icons.menu_book_rounded : Icons.live_tv_rounded;
    final media = MediaQuery.of(context);
    final room = media.size.width - media.padding.horizontal - 128;
    const key = ValueKey('bangumi-related-media');
    if (room < 48 + media.textScaler.scale(12) * (context.isChinese ? 4 : 9)) {
      return IconButton.filledTonal(
        key: key,
        tooltip: label,
        onPressed: open,
        icon: Icon(icon),
      );
    }
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: room),
      child: NouveauTheaterRoutePill(
        key: key,
        label: label,
        icon: icon,
        onTap: open,
      ),
    );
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
    _related.dispose();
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
      _related.refresh();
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
            metadata = true;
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
      return Scaffold(
        body: RefreshIndicator(
          onRefresh: () => _load(force: true),
          child: CustomScrollView(
            cacheExtent: 600,
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              SliverToBoxAdapter(
                child: RepaintBoundary(
                  child: NouveauDetailHeroHeader(
                    loading: loading && (!metadata || noEpisode && isAnime),
                    title: title,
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
                      ],
                    ],
                    topCenterWidget:
                        metadata &&
                            s != null &&
                            !s.nsfw &&
                            !s.locked &&
                            (s.type == 1 || s.type == 2)
                        ? _relatedButton(context, s)
                        : null,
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
                    isBookmarked: app.isBookmarked(slug),
                    onToggleBookmark: s == null
                        ? null
                        : () => toggleBangumiBookmark(app, s),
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
              if (failed)
                block(
                  BgmMessage(
                    s == null
                        ? context.tr('条目加载失败', 'Could not load the title.')
                        : context.tr(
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
                  block(
                    OutlinedButton.icon(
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
                    SelectableText(
                      title == s.name ? s.nameCn : s.name,
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                    top: 12,
                  ),
                block(
                  _Actions(
                    app: app,
                    subject: s,
                    detail: detail,
                    // Slim bookmarks lack restriction flags and precise formats.
                    book: metadata ? ReadingTitle.fromBangumi(s, title) : null,
                    cached: cached.length,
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
                        child: TextButton.icon(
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
                  block(_Links(app: app, subject: s, row: row), top: 12),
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
                            source: _related,
                            app: app,
                            subject: s,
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
    required this.book,
    required this.community,
    this.episodes,
  });
  final AppController app;
  final BangumiSubject subject;
  final AnimeDetail? detail;
  final int cached;
  final ReadingTitle? book;
  final VoidCallback community;
  final VoidCallback? episodes;

  @override
  Widget build(BuildContext context) {
    final n = app.downloads.activeCountFor(subject.slug);
    Widget button(IconData icon, String text, VoidCallback open) =>
        NouveauTheaterRoutePill(
          icon: icon,
          label: text,
          onTap: open,
          iconColor: Theme.of(context).colorScheme.primary,
        );
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        if (book case final title?)
          BookFinderButton(controller: app, title: title),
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
        button(Icons.forum_outlined, context.tr('讨论', 'Discuss'), community),
        button(
          Icons.share_outlined,
          context.tr('分享', 'Share'),
          () => ShioriShare.showShareSheet(
            context,
            title: bgmTitle(app, subject),
            primaryUrl: subject.siteUrl,
            subject: 'Bangumi',
            score: subject.score > 0 ? '${subject.score}' : null,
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
            ActionChip(
              avatar: const Icon(Icons.dynamic_feed_rounded, size: 16),
              label: Text(
                context.tr('$count 个源 · 自动选线', '$count sources · Auto'),
              ),
              onPressed: () => openSources(context, app),
            ),
            TextButton(
              onPressed: match,
              child: Text(context.tr('手动匹配', 'Match title')),
            ),
            TextButton.icon(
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
  const _Links({required this.app, required this.subject, required this.row});
  final AppController app;
  final BangumiSubject subject;
  final TitleRow? row;
  @override
  Widget build(BuildContext context) {
    final sites = row?.platforms ?? const <String, String>{};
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
                ActionChip(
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
            ActionChip(
              avatar: const Icon(Icons.open_in_new_rounded, size: 16),
              label: const Text('Bangumi'),
              onPressed: () =>
                  ShioriShare.openWithFeedback(context, subject.siteUrl),
            ),
            if (row?.aniList case final int id)
              ActionChip(
                avatar: const Icon(Icons.link_rounded, size: 17),
                label: const Text('AniList'),
                onPressed: () => openAniListUrl(
                  context,
                  app,
                  'https://anilist.co/anime/$id',
                ),
              ),
            if (subject.type == 2)
              ActionChip(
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
              ActionChip(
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
              TextButton(
                onPressed: () => setState(() => more = !more),
                child: Text(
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
    return Card(
      margin: EdgeInsets.zero,
      child: ExpansionTile(
        shape: const Border(),
        collapsedShape: const Border(),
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
                      Chip(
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
    final label = characters
        ? context.tr('角色与配音', 'Characters & voices')
        : context.tr('制作人员', 'Staff');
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
            BgmStrip(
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
                  trailing: IconButton(
                    tooltip: context.tr('查看全部', 'View all'),
                    icon: const Icon(Icons.chevron_right_rounded),
                    onPressed: () => pushBgm<void>(
                      context,
                      BgmScaffold(
                        title: label,
                        child: CustomScrollView(
                          slivers: [
                            BgmPeopleList(controller: app, items: items),
                            const SliverToBoxAdapter(
                              child: SizedBox(height: 48),
                            ),
                          ],
                        ),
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

/// The shortcut and the full shelf belong to one detail page. Fetch only
/// when either is built, and let a retry replace the data on both surfaces.
class _RelatedTitles extends ChangeNotifier {
  Future<List<BangumiSubject>>? _request;

  Future<List<BangumiSubject>> read(BangumiClient api, int id) =>
      _request ??= Future.sync(() => api.relations(id));

  void refresh() {
    _request = null;
    notifyListeners();
  }
}

class _Relations extends StatelessWidget {
  const _Relations({
    super.key,
    required this.app,
    required this.subject,
    required this.source,
    this.crossMedia = false,
  });
  final AppController app;
  final BangumiSubject subject;
  final _RelatedTitles source;
  final bool crossMedia;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: source,
    builder: (context, _) {
      final request = source.read(app.bangumi.client, subject.id);
      Widget message(String text, {VoidCallback? retry}) {
        final banner = BgmMessage(text, retry: retry);
        if (!crossMedia) return banner;
        return ListView(padding: bgmPadding(context), children: [banner]);
      }

      return BgmRead<List<BangumiSubject>>(
        identity: request,
        load: () => request,
        placeholder: crossMedia
            ? const Center(child: CircularProgressIndicator())
            : BgmShelf(
                controller: app,
                items: const [],
                loading: true,
                onOpen: (other) => openBgmSubject(context, app, other),
              ),
        onError: (_, _) => message(
          context.tr('关联作品暂不可用', 'Related titles unavailable.'),
          retry: source.refresh,
        ),
        builder: (items) {
          final seen = {subject.id};
          final visible = items.where(
            (other) =>
                other.id > 0 &&
                !other.nsfw &&
                !other.locked &&
                other.title.isNotEmpty &&
                seen.add(other.id),
          );
          if (crossMedia) {
            final books = subject.type == 2;
            final rows = _crossMedia(visible, books ? 1 : 2);
            if (rows.isEmpty) {
              return message(
                books
                    ? context.tr(
                        'Bangumi 暂未列出关联书籍',
                        'No related books listed on Bangumi.',
                      )
                    : context.tr(
                        'Bangumi 暂未列出关联动画',
                        'No related anime listed on Bangumi.',
                      ),
              );
            }
            return ListView.separated(
              padding: bgmPadding(context, top: 4),
              itemCount: rows.length,
              separatorBuilder: (_, _) => const Divider(height: 1),
              itemBuilder: (context, i) => _row(context, rows[i]),
            );
          }
          final groups = <String, List<BangumiSubject>>{};
          for (final other in visible) {
            final tag = other.relation.isEmpty
                ? bgmType(context, other.type)
                : other.relation;
            (groups[tag] ??= []).add(other);
          }
          if (groups.isEmpty) return const SizedBox.shrink();
          return _RelationShelf(app: app, groups: groups);
        },
      );
    },
  );

  // Relation labels describe what ties the two works together. They are
  // not media types. A title match can help ordering, never prove a source.
  List<BangumiSubject> _crossMedia(Iterable<BangumiSubject> items, int type) {
    final names = {subject.name.trim(), subject.nameCn.trim()}..remove('');
    final matches = <BangumiSubject>[], rest = <BangumiSubject>[];
    for (final row in items) {
      if (row.type != type) continue;
      final same =
          names.contains(row.name.trim()) || names.contains(row.nameCn.trim());
      (same ? matches : rest).add(row);
    }
    return [...matches, ...rest];
  }

  Widget _row(BuildContext context, BangumiSubject row) {
    final title = bgmTitle(app, row);
    final info = {row.relation, row.platform, if (row.year > 0) '${row.year}'}
      ..remove('');
    final other = {row.name, row.nameCn}..removeAll(['', title]);
    final detail = [if (info.isNotEmpty) info.join(' · '), ...other].join('\n');
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(vertical: 6),
      leading: BgmFace(url: row.coverUrl, name: title, size: 38, poster: true),
      title: Text(title),
      subtitle: detail.isEmpty ? null : Text(detail),
      trailing: const Icon(Icons.chevron_right_rounded),
      onTap: () => openBgmSubject(context, app, row),
    );
  }
}

class _RelationShelf extends StatefulWidget {
  const _RelationShelf({required this.app, required this.groups});
  final AppController app;
  final Map<String, List<BangumiSubject>> groups;
  @override
  State<_RelationShelf> createState() => _RelationShelfState();
}

class _RelationShelfState extends State<_RelationShelf> {
  String tag = '';
  @override
  Widget build(BuildContext context) {
    final groups = widget.groups;
    final items = groups[tag] ?? groups.values.expand((v) => v).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        BgmLabel(
          context.tr('关联作品', 'Related titles'),
          icon: Icons.hub_outlined,
          count: items.length,
        ),
        BgmTabs<String>(
          options: {
            '': context.tr('全部', 'All'),
            for (final key in groups.keys) key: key,
          },
          selected: tag,
          onSelect: (v) => setState(() => tag = v),
        ),
        const SizedBox(height: 14),
        BgmShelf(
          key: ValueKey(tag),
          controller: widget.app,
          items: items,
          onOpen: (s) => openBgmSubject(context, widget.app, s),
        ),
      ],
    );
  }
}
