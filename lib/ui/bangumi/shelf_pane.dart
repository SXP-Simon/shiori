import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shiori/data/bangumi_airing.dart';
import 'package:shiori/data/bangumi_bridge.dart';
import 'package:shiori/data/bangumi_catalog.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/state/bangumi_session.dart';
import 'package:shiori/ui/bangumi/account.dart';
import 'package:shiori/ui/bangumi/common.dart';
import 'package:shiori/ui/bangumi/detail.dart';
import 'package:shiori/ui/bangumi/episodes.dart';
import 'package:shiori/ui/bangumi/navigation.dart';
import 'package:shiori/ui/bangumi/tracking.dart';
import 'package:shiori/ui/screens/theater_screen.dart';
import 'package:shiori/ui/widgets/ecosystem_icons.dart';
import 'package:shiori/ui/widgets/shiori_toast.dart';
import 'package:shiori_ui/shiori_ui.dart';

const _localTab = -1;

/// Toggles the local bookmark for [subject] and, when adding an anime not yet
/// in [AppController.bangumi], automatically adds it to Bangumi's "想看" (wish)
/// collection so quick-bookmarking stays unified with Bangumi tracking.
Future<void> toggleBangumiBookmark(
  AppController app,
  BangumiSubject subject, {
  BuildContext? context,
}) async {
  final adding = !app.isBookmarked(subject.slug);
  final epoch = app.bangumi.epoch;
  bool addedToList = false;
  try {
    await app.toggleBookmark(subject.toCard());
    if (app.isBookmarked(subject.slug) != adding) return;
    if (adding &&
        subject.type == 2 &&
        app.bangumi.epoch == epoch &&
        app.bangumi.entry(subject.id) == null) {
      await app.bangumi.save(
        BangumiEntry(
          subject: subject,
          status: BangumiStatus.wish,
          updatedAt: DateTime.now().millisecondsSinceEpoch ~/ 1000,
        ),
        verify: true,
      );
      addedToList =
          app.bangumi.epoch == epoch &&
          app.bangumi.entry(subject.id)?.status == BangumiStatus.wish;
    }
  } catch (_) {
    if (context == null) rethrow;
    if (!context.mounted) return;
    showErrorToast(
      context,
      adding && app.isBookmarked(subject.slug)
          ? context.tr(
              '书签已保存，未能加入想看',
              'Bookmarked. Could not add to your plan.',
            )
          : context.tr(
              '未能保存书签更改，请重试',
              'Could not update bookmarks. Try again.',
            ),
    );
    return;
  }
  if (context == null ||
      !context.mounted ||
      app.isBookmarked(subject.slug) != adding) {
    return;
  }
  final tracked = app.bangumi.entry(subject.id) != null;
  showSuccessToast(
    context,
    adding
        ? addedToList
              ? context.tr('已加入书签和想看', 'Bookmarked and added to your plan')
              : context.tr('已加入书签匣', 'Bookmark added')
        : tracked
        ? context.tr(
            '已移除书签，追番记录保留',
            'Bookmark removed. Your list is unchanged.',
          )
        : context.tr('已移除书签', 'Bookmark removed'),
    icon: adding ? Icons.bookmark_added_rounded : Icons.bookmark_remove_rounded,
  );
}

/// Animeko-style Bangumi tracking shelf for `书签匣 -> 我的追番`.
///
/// Directly backed by [BangumiSession] (both cloud-synced when signed in and
/// local on-device when signed out) with `想看 / 在看 / 搁置 / 看过 / 抛弃`
/// status tabs and actionable continue-watching cards.
class BangumiShelfPane extends StatefulWidget {
  const BangumiShelfPane({
    super.key,
    required this.controller,
    this.onGoDiscover,
    this.onOpenLegacyCard,
  });

  final AppController controller;
  final VoidCallback? onGoDiscover;
  final ValueChanged<AnimeCardItem>? onOpenLegacyCard;

  @override
  State<BangumiShelfPane> createState() => _BangumiShelfPaneState();
}

class _BangumiShelfPaneState extends State<BangumiShelfPane> {
  static const _statusOrder = <BangumiStatus>[
    BangumiStatus.wish,
    BangumiStatus.watching,
    BangumiStatus.onHold,
    BangumiStatus.completed,
    BangumiStatus.dropped,
  ];

  int _selectedTab = BangumiStatus.watching.code;
  bool _userPickedTab = false;

  AppController get app => widget.controller;
  BangumiSession get session => app.bangumi;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          session.authenticated &&
          !session.loadedFor(2) &&
          session.autoSync &&
          !session.syncing) {
        unawaited(_load());
      }
    });
  }

  Future<void> _load({bool next = false}) async {
    if (!session.authenticated || session.syncing) return;
    await bgmAction(
      context,
      () => next ? session.loadMore(type: 2) : session.loadCollection(2),
    );
  }

  List<AnimeCardItem> _legacyBookmarks(List<BangumiEntry> bgmEntries) {
    final trackedSlugs = {for (final e in bgmEntries) e.subject.slug};
    return [
      for (final item in app.bookmarks)
        if (!trackedSlugs.contains(item.slug)) item,
    ];
  }

  int _effectiveTab(
    Map<BangumiStatus, List<BangumiEntry>> grouped,
    List<AnimeCardItem> legacy,
  ) {
    if (_selectedTab == _localTab && legacy.isEmpty) {
      return BangumiStatus.watching.code;
    }
    if (_userPickedTab) return _selectedTab;
    // Prefer Watching by default (Animeko-style); if empty, fall back to the
    // first non-empty Bangumi status so signed-in users never land on an empty tab.
    for (final s in const [
      BangumiStatus.watching,
      BangumiStatus.wish,
      BangumiStatus.onHold,
      BangumiStatus.completed,
      BangumiStatus.dropped,
    ]) {
      if ((grouped[s] ?? const []).isNotEmpty) return s.code;
    }
    if (legacy.isNotEmpty) return _localTab;
    return BangumiStatus.watching.code;
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([app, session]),
      builder: (context, _) {
        final allEntries = session.entriesFor(2);
        final grouped = <BangumiStatus, List<BangumiEntry>>{
          for (final s in _statusOrder) s: <BangumiEntry>[],
        };
        for (final entry in allEntries) {
          grouped[entry.status]?.add(entry);
        }
        final legacy = _legacyBookmarks(allEntries);
        final activeTab = _effectiveTab(grouped, legacy);
        final x = bgmInset(context);
        final more = session.hasMoreFor(2);

        final tabOptions = <int, String>{
          for (final s in _statusOrder)
            s.code:
                '${bangumiStatusLabel(context, s, type: 2)} ${(grouped[s] ?? const []).length}',
          if (legacy.isNotEmpty)
            _localTab: '${context.tr('本机书签', 'Local')} ${legacy.length}',
        };

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            NouveauTabs<int>.underlined(
              key: const ValueKey('bgm-shelf-status-tabs'),
              padding: EdgeInsets.symmetric(horizontal: x > 10 ? x - 10 : 6),
              options: tabOptions,
              selected: activeTab,
              onSelect: (v) => setState(() {
                _selectedTab = v;
                _userPickedTab = true;
              }),
            ),
            if (session.syncing) const LinearProgressIndicator(minHeight: 2),
            Expanded(
              child: activeTab == _localTab
                  ? _buildLegacyGrid(context, legacy)
                  : _buildStatusList(
                      context,
                      status:
                          BangumiStatus.parse(activeTab) ??
                          BangumiStatus.watching,
                      entries:
                          grouped[BangumiStatus.parse(activeTab)] ?? const [],
                      inset: x,
                      hasMore: more,
                    ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildConnectBanner(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: NouveauNoticeBanner(
        compactMessage: context.tr('连接 Bangumi', 'Connect Bangumi'),
        actionLabel: context.tr('连接', 'Connect'),
        trailingIcon: Icons.chevron_right_rounded,
        actionTooltip: context.tr('跨设备同步追番', 'Sync your list across devices'),
        leading: const BangumiIcon(size: 22),
        message: context.tr(
          '连接 Bangumi 同步云端追番（未登录也可本机记录）',
          'Connect Bangumi to sync your list across devices.',
        ),
        onTap: () => showBangumiAccount(context, session),
      ),
    );
  }

  Widget _buildStatusList(
    BuildContext context, {
    required BangumiStatus status,
    required List<BangumiEntry> entries,
    required double inset,
    required bool hasMore,
  }) {
    final statusName = bangumiStatusLabel(context, status, type: 2);
    return RefreshIndicator(
      onRefresh: _load,
      child: LayoutBuilder(
        builder: (context, bounds) {
          final columns = bounds.maxWidth >= 720 ? 2 : 1;
          final rows = (entries.length + columns - 1) ~/ columns;
          final header = [
            if (session.viewer == null) _buildConnectBanner(context),
            if (session.lastError != null && !session.syncing)
              BgmMessage(
                bgmError(context, session.lastError),
                retry: () => showBangumiAccount(context, session),
                action: context.tr('查看', 'Review'),
              ),
            if (entries.isEmpty)
              NouveauCrestEmptyState(
                title: context.tr(
                  '「$statusName」暂无番剧',
                  'No anime in $statusName',
                ),
                subtitle: session.viewer == null
                    ? context.tr(
                        '在番剧页点「加入收藏」可按想看/在看/看过管理，连接 Bangumi 自动同步云端',
                        'Save shows from any anime page, or connect Bangumi to sync.',
                      )
                    : context.tr(
                        '在番剧页修改追番状态即可自动同步至 Bangumi',
                        'Update a show’s status on its page to sync with Bangumi.',
                      ),
                bottomPadding: 16,
                actionIcon: hasMore
                    ? Icons.cloud_download_outlined
                    : Icons.explore_rounded,
                actionLabel: hasMore
                    ? (session.loadedFor(2)
                          ? context.tr('载入更多云端收藏', 'Load more')
                          : context.tr('载入 Bangumi 收藏', 'Load from Bangumi'))
                    : (widget.onGoDiscover != null
                          ? context.tr('去探索', 'Explore')
                          : null),
                onAction: hasMore
                    ? () => _load(next: session.loadedFor(2))
                    : widget.onGoDiscover,
              ),
          ];

          Widget card(int index) =>
              _BangumiTrackingCard(app: app, entry: entries[index]);
          return ListView.builder(
            key: PageStorageKey('shelf.bgm.${status.code}'),
            physics: const AlwaysScrollableScrollPhysics(),
            padding: EdgeInsets.fromLTRB(inset, 12, inset, 112),
            itemCount: header.length + rows + (hasMore && rows > 0 ? 1 : 0),
            itemBuilder: (context, index) {
              if (index < header.length) return header[index];
              final row = index - header.length;
              if (row == rows) {
                return Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Center(
                    child: TextButton.icon(
                      icon: const Icon(Icons.cloud_download_outlined),
                      onPressed: session.syncing
                          ? null
                          : () => _load(next: session.loadedFor(2)),
                      label: Text(
                        session.loadedFor(2)
                            ? context.tr('加载更多', 'Load more')
                            : context.tr('载入云端收藏', 'Load from Bangumi'),
                      ),
                    ),
                  ),
                );
              }

              // Let long titles and large text determine the height of each
              // row. A single Wrap would lay out the entire desktop shelf.
              final first = row * columns;
              final spacing = columns == 2 ? 12.0 : 10.0;
              return Padding(
                padding: EdgeInsets.only(top: row == 0 ? 0 : spacing),
                child: columns == 1
                    ? card(first)
                    : Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(child: card(first)),
                          const SizedBox(width: 12),
                          if (first + 1 < entries.length)
                            Expanded(child: card(first + 1))
                          else
                            const Spacer(),
                        ],
                      ),
              );
            },
          );
        },
      ),
    );
  }

  Widget _buildLegacyGrid(BuildContext context, List<AnimeCardItem> items) {
    final lang = app.titleLanguage;
    return LayoutBuilder(
      builder: (context, constraints) {
        final layout = NouveauPosterLayout.of(context, constraints.maxWidth);
        return GridView.builder(
          key: const PageStorageKey('shelf.saved.legacy'),
          physics: const BouncingScrollPhysics(),
          padding: EdgeInsets.fromLTRB(layout.padding, 10, layout.padding, 112),
          itemCount: items.length,
          gridDelegate: layout.grid,
          itemBuilder: (context, index) {
            final item = items[index];
            return NouveauPosterCard(
              title: item.titleFor(lang),
              posterUrl: item.posterUrl,
              fallbackUrl: item.backdropUrl,
              subCount: item.subCount,
              dubCount: item.dubCount,
              badgeFallback: item.latestEp,
              onTap: () {
                final id = bangumiIdFromSlug(item.slug);
                if (id != null) {
                  pushBgm<void>(
                    context,
                    BangumiDetailScreen(
                      controller: app,
                      id: id,
                      initial: bangumiBookmark(id, item),
                    ),
                  );
                } else {
                  widget.onOpenLegacyCard?.call(item);
                }
              },
            );
          },
        );
      },
    );
  }
}

class _BangumiTrackingCard extends StatelessWidget {
  const _BangumiTrackingCard({required this.app, required this.entry});

  final AppController app;
  final BangumiEntry entry;

  String _formatEp(int ep) => ep < 10 ? '0$ep' : '$ep';

  // A collection count includes out-of-order watches and specials. Build the
  // button and its destination together so neither can guess a chapter.
  ({String label, VoidCallback play})? _playAction(
    BuildContext context,
    BangumiRecord? record,
  ) {
    final subject = entry.subject;
    if (entry.status == BangumiStatus.completed ||
        entry.status == BangumiStatus.dropped) {
      return null;
    }
    final saved = app.progressFor(subject.slug);
    if (saved != null) {
      final watch = bangumiWatch(saved.episodeWatchUrl);
      if (watch == null ||
          watch.subject != subject.id ||
          watch.number != saved.episodeNumber ||
          saved.positionSeconds <= 0) {
        return null;
      }
      if (watch.episode > 0) {
        if (app.bangumi.episodeState(watch.episode) ==
            BangumiEpisodeState.dropped) {
          return null;
        }
        if (record != null && record.episodes.isNotEmpty) {
          final episode = linkedEpisode(
            subject.id,
            record.episodes,
            watch.number,
            saved.episodeWatchUrl,
          );
          if (episode == null) return null;
        }
      }
      // Keep the exact local checkpoint usable without a catalog or network.
      if (saved.progressRatio < .95) {
        final ep = _formatEp(watch.number);
        return (
          label: context.tr('续看 $ep', 'Resume Ep $ep'),
          play: () => pushBgm<void>(
            context,
            TheaterScreen(
              controller: app,
              watchUrl: saved.episodeWatchUrl,
              infoUrl: subject.siteUrl,
              initialProgress: saved,
              initialAudio: saved.audio,
            ),
          ),
        );
      }
      if (watch.episode == 0) return null;
    }
    if (record == null || entry.status != BangumiStatus.watching) return null;
    final airing = BangumiAiring(
      entry: entry,
      episodes: record.episodes,
      today: bangumiDay(DateTime.now()).date,
      hasHistory:
          app.bangumi.hasEpisodeHistory(subject.id) &&
          !app.bangumi.conflicts.contains(subject.id),
      stateOf: app.bangumi.episodeState,
    );
    final number = airing.past.firstOrNull;
    if (number == null || saved != null && number != saved.episodeNumber + 1) {
      return null;
    }
    final ep = _formatEp(number);
    return (
      label: context.tr('播放 $ep', 'Watch Ep $ep'),
      play: () {
        final detail = record.subject.playback(
          record.episodes,
          extraAliases: app.catalog.index.aliasesFor(subject.id),
        );
        final item = detail.episodes.firstWhere((e) => e.number == number);
        playBgmEpisode(context, app, detail, item);
      },
    );
  }

  Widget _actions(BuildContext context) {
    final subject = entry.subject;
    final record = app.catalog.memory(subject.id);
    final action = _playAction(context, record);

    void chooseEpisode() {
      if (record == null || record.episodes.isEmpty) {
        openBgmSubject(context, app, subject);
      } else {
        pushBgm<void>(
          context,
          BgmEpisodeList(
            controller: app,
            subject: record.subject,
            episodes: record.episodes,
          ),
        );
      }
    }

    return Wrap(
      alignment: WrapAlignment.end,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 6,
      runSpacing: 6,
      children: [
        if (action != null)
          TextButton(
            style: TextButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            ),
            onPressed: chooseEpisode,
            child: Text(context.tr('选集', 'Episodes')),
          ),
        FilledButton.tonal(
          style: FilledButton.styleFrom(
            visualDensity: VisualDensity.compact,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          ),
          onPressed: action?.play ?? chooseEpisode,
          child: Text(action?.label ?? context.tr('选集', 'Episodes')),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = context.nouveau;
    final scheme = palette.scheme;
    final subject = entry.subject;
    final total = entry.status == BangumiStatus.completed && entry.progress == 0
        ? subject.eps
        : subject.episodeCount;
    final progress = entry.progress;
    final pending = app.bangumi.pending(subject.id);

    final subtitleParts = <String>[
      if (entry.status == BangumiStatus.completed)
        context.tr('已看完', 'Completed')
      else if (progress > 0)
        context.tr('已记录 $progress 话', '$progress marked')
      else
        bangumiStatusLabel(context, entry.status, type: subject.type),
      if (total > 0)
        context.tr('全 $total 话', total == 1 ? '1 ep' : '$total eps')
      else if (subject.date.isNotEmpty)
        subject.date,
      if (entry.rate > 0) '★ ${entry.rate}',
    ];

    return Material(
      color: scheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: palette.hairline, width: 0.8),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => openBgmSubject(context, app, subject),
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: BgmFace(
                  url: subject.coverUrl,
                  size: 76,
                  poster: true,
                  name: bgmTitle(app, subject),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 108),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                child: Text(
                                  bgmTitle(app, subject),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.titleSmall?.copyWith(
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              IconButton(
                                visualDensity: VisualDensity.compact,
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(
                                  minWidth: 30,
                                  minHeight: 30,
                                ),
                                tooltip: context.tr(
                                  '编辑追番状态',
                                  'Edit tracking status',
                                ),
                                onPressed: () => showBangumiTracking(
                                  context,
                                  app.bangumi,
                                  subject,
                                ),
                                icon: Icon(
                                  pending
                                      ? Icons.cloud_upload_outlined
                                      : Icons.more_vert_rounded,
                                  size: 19,
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 3),
                          Text(
                            subtitleParts.join(' · '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                          if (total > 0 &&
                              progress > 0 &&
                              entry.status != BangumiStatus.completed) ...[
                            const SizedBox(height: 6),
                            LinearProgressIndicator(
                              value: (progress / total).clamp(0.0, 1.0),
                              minHeight: 3,
                              borderRadius: BorderRadius.circular(999),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 8),
                      ListenableBuilder(
                        listenable: app.catalog.recordChanges,
                        builder: (context, _) => _actions(context),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
