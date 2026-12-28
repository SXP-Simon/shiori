import 'package:flutter/material.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/data/downloads/download_models.dart';
import 'package:shiori/data/downloads/hls_download_manager.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/reading/local_books.dart';
import 'package:shiori/ui/screens/theater_screen.dart';
import 'package:shiori/ui/widgets/download_actions.dart';

/// Always scope the route to this show, even if its last download disappears.
Future<void> showDownloadGroup(
  BuildContext context, {
  required AppController controller,
  required String slug,
  String? protectedTaskId,
}) => Navigator.of(context).push(
  MaterialPageRoute<void>(
    builder: (context) => Scaffold(
      appBar: AppBar(title: Text(context.tr('离线缓存', 'Offline downloads'))),
      body: SafeArea(
        top: false,
        child: DownloadLibrary(
          controller: controller,
          slug: slug,
          protectedTaskId: protectedTaskId,
        ),
      ),
    ),
  ),
);

class DownloadLibrary extends StatelessWidget {
  const DownloadLibrary({
    super.key,
    required this.controller,
    this.slug,
    this.protectedTaskId,
  }) : assert(protectedTaskId == null || slug != null);

  final AppController controller;
  final String? slug;
  final String? protectedTaskId;

  @override
  Widget build(BuildContext context) => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 860),
      child: ListenableBuilder(
        listenable: TickerMode.valuesOf(context).enabled
            ? controller.downloads.libraryChanges
            : const AlwaysStoppedAnimation(0),
        builder: (context, _) => _library(context),
      ),
    ),
  );

  Widget _library(BuildContext context) {
    final downloads = controller.downloads;
    final groups = <String, List<DownloadTaskRecord>>{};
    final live = <DownloadTaskRecord>[];
    var complete = 0;
    var staticBytes = 0;
    for (final task in downloads.allTasks) {
      if (slug == null || task.animeSlug == slug) {
        (groups[task.animeSlug] ??= []).add(task);
        if (task.isCompleted) complete++;
        if (task.status == DownloadStatus.downloading) {
          live.add(task);
        } else {
          staticBytes += task.bytesDownloaded;
        }
      }
    }
    if (groups.isEmpty) {
      return NouveauCrestEmptyState(
        title: context.tr('暂无离线缓存', 'No downloads yet'),
        subtitle: context.tr(
          '在详情页点「选集缓存」，或在播放器里点「缓存本集」。',
          'Download episodes from a show’s page or the player.',
        ),
        actionLabel: slug == null ? context.tr('本地阅读', 'Local books') : null,
        actionIcon: Icons.auto_stories_outlined,
        onAction: slug == null ? () => showLocalBooks(context) : null,
        bottomPadding: slug == null ? 112 : 24,
      );
    }

    // With just one show the shelf can display the episodes immediately.
    if (groups.length == 1) {
      return _Episodes(
        key: ValueKey(groups.keys.single),
        controller: controller,
        tasks: groups.values.single,
        inline: slug == null,
        protectedTaskId: protectedTaskId,
      );
    }

    final titles = groups.values.toList(growable: false);
    return CustomScrollView(
      key: const PageStorageKey('shelf.offline'),
      physics: const BouncingScrollPhysics(),
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(22, 6, 22, 10),
            child: _live(context, downloads, live.isNotEmpty, () {
              // Include partial downloads, matching each show's total.
              var bytes = staticBytes;
              for (final task in live) {
                bytes += _current(downloads, task).bytesDownloaded;
              }
              final size = formatDownloadBytes(bytes);
              return PrismSectionHeader(
                title: context.tr('离线缓存', 'Downloads'),
                icon: Icons.download_for_offline_rounded,
                trailing: _localBooks(context),
                badge: context.tr(
                  '${groups.length} 部 · 已缓存 $complete 份 · $size',
                  '${groups.length} shows · $complete downloaded · $size',
                ),
              );
            }),
          ),
        ),
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          sliver: SliverList.separated(
            itemCount: titles.length,
            separatorBuilder: (_, _) => const SizedBox(height: 10),
            itemBuilder: (context, index) {
              final tasks = titles[index];
              final slug = tasks.first.animeSlug;
              return _ShowCard(
                key: ValueKey(slug),
                controller: controller,
                tasks: tasks,
                onOpen: () => showDownloadGroup(
                  context,
                  controller: controller,
                  slug: slug,
                ),
              );
            },
          ),
        ),
        _clearAll(context, controller),
      ],
    );
  }
}

IconButton _localBooks(BuildContext context) => IconButton(
  tooltip: context.tr('本地阅读', 'Local books'),
  onPressed: () => showLocalBooks(context),
  icon: const Icon(Icons.auto_stories_outlined),
);

Widget _clearAll(BuildContext context, AppController controller) =>
    SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 112),
        child: Align(
          alignment: Alignment.centerRight,
          child: TextButton.icon(
            onPressed: () => confirmRemoveDownloads(context, controller),
            style: TextButton.styleFrom(
              foregroundColor: context.nouveau.scheme.error,
            ),
            icon: const Icon(Icons.delete_sweep_rounded, size: 18),
            label: Text(context.tr('清空全部离线缓存', 'Remove all downloads')),
          ),
        ),
      ),
    );

// Keep the player independent of a metadata request. The same number may have
// separate SUB and DUB tasks, and neighboring shows can share display titles.
void _play(
  BuildContext context,
  AppController controller,
  List<DownloadTaskRecord> tasks,
  DownloadTaskRecord task,
) {
  final available = [
    for (final item in tasks)
      if (item.animeSlug == task.animeSlug && item.isCompleted) item,
  ];
  final sub = {
    for (final item in available)
      if (item.audio == AudioTrack.sub) item.episodeNumber,
  };
  final dub = {
    for (final item in available)
      if (item.audio == AudioTrack.dub) item.episodeNumber,
  };
  final episodes = [
    for (final item in available)
      if (item.audio == task.audio)
        EpisodeItem(
          number: item.episodeNumber,
          watchUrl: item.watchUrl,
          title: item.episodeTitle,
          hasSub: sub.contains(item.episodeNumber),
          hasDub: dub.contains(item.episodeNumber),
        ),
  ]..sort((a, b) => a.number.compareTo(b.number));
  final detail = AnimeDetail(
    slug: task.animeSlug,
    infoUrl: task.infoUrl,
    enTitle: task.enTitle,
    jpTitle: task.jpTitle,
    posterUrl: task.posterUrl,
    backdropUrl: task.backdropUrl,
    subCount: sub.length,
    dubCount: dub.length,
    episodes: episodes,
  );
  Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => TheaterScreen(
        controller: controller,
        watchUrl: task.watchUrl,
        infoUrl: task.infoUrl,
        initialAudio: task.audio,
        animeDetail: detail,
      ),
    ),
  );
}

class _ShowCard extends StatelessWidget {
  const _ShowCard({
    super.key,
    required this.controller,
    required this.tasks,
    this.onOpen,
    this.showPlay = true,
  });

  final AppController controller;
  final List<DownloadTaskRecord> tasks;
  final VoidCallback? onOpen;
  final bool showPlay;

  DownloadTaskRecord? _playable() {
    final progress = controller.progressFor(tasks.first.animeSlug);
    DownloadTaskRecord? first;
    for (final item in tasks) {
      if (!item.isCompleted) continue;
      if (item.episodeNumber == progress?.episodeNumber &&
          item.audio == progress?.audio &&
          item.matchesWatchUrl(progress?.episodeWatchUrl)) {
        return item;
      }
      if (first == null ||
          item.episodeNumber < first.episodeNumber ||
          item.episodeNumber == first.episodeNumber &&
              item.audio == controller.preferredAudio) {
        first = item;
      }
    }
    return first;
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.nouveau;
    final style = Theme.of(context).textTheme;
    final first = tasks.first;
    final name = first.titleFor(controller.titleLanguage).trim();
    final title = name.isNotEmpty
        ? name
        : first.jpTitle.isNotEmpty
        ? first.jpTitle
        : context.tr('未命名番剧', 'Untitled show');
    final poster = tasks.where((item) => item.posterUrl.isNotEmpty).firstOrNull;
    final playable = showPlay ? _playable() : null;
    final count = tasks.map((task) => task.episodeNumber).toSet().length;
    final tracks = AudioTrack.values
        .where((audio) => tasks.any((task) => task.audio == audio))
        .map((audio) => audio.name.toUpperCase())
        .join(' / ');
    final play = context.tr('离线播放 · $title', 'Play offline · $title');
    void open() => _play(context, controller, tasks, playable!);
    final compact =
        MediaQuery.sizeOf(context).width <
        164 + MediaQuery.textScalerOf(context).scale(12) * 14;
    final meta = [
      Text(
        context.tr(
          '$count 集 · $tracks',
          '$count ${count == 1 ? 'episode' : 'episodes'} · $tracks',
        ),
        style: style.labelMedium?.copyWith(color: palette.accentInk),
      ),
      const SizedBox(height: 3),
      _summary(context),
    ];
    final about = Row(
      children: [
        SizedBox(
          width: 48,
          height: 72,
          child: NouveauNetworkImage(
            url: poster?.posterUrl ?? first.posterUrl,
            fallbackUrl: first.backdropUrl,
            decodeToDisplaySize: true,
            placeholder: const NouveauBotanicalPlaceholder(),
            borderRadius: BorderRadius.circular(10),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: style.titleSmall?.copyWith(fontWeight: FontWeight.w700),
              ),
              if (!compact) ...[const SizedBox(height: 3), ...meta],
            ],
          ),
        ),
        if (onOpen != null)
          Icon(
            Icons.chevron_right_rounded,
            size: 16,
            color: palette.scheme.onSurfaceVariant,
          ),
      ],
    );
    return PrismGroupedCard(
      children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: onOpen == null
                        ? about
                        : PrismPress(onTap: onOpen, child: about),
                  ),
                  if (playable != null)
                    Semantics(
                      label: play,
                      button: true,
                      onTap: open,
                      excludeSemantics: true,
                      child: IconButton.filledTonal(
                        tooltip: play,
                        onPressed: open,
                        icon: const Icon(Icons.play_arrow_rounded),
                      ),
                    ),
                ],
              ),
              if (compact) ...[const SizedBox(height: 8), ...meta],
            ],
          ),
        ),
      ],
    );
  }

  Widget _summary(BuildContext context) {
    var bytes = 0;
    var progress = 0.0;
    var completed = 0,
        queued = 0,
        active = 0,
        paused = 0,
        failed = 0,
        canceled = 0;
    final live = <DownloadTaskRecord>[];
    for (final task in tasks) {
      bytes += task.bytesDownloaded;
      progress += task.isCompleted ? 1 : downloadFraction(task);
      switch (task.status) {
        case DownloadStatus.completed:
          completed++;
        case DownloadStatus.queued:
          queued++;
        case DownloadStatus.resolving:
          active++;
        case DownloadStatus.downloading:
          active++;
          live.add(task);
        case DownloadStatus.paused:
          paused++;
        case DownloadStatus.failed:
          failed++;
        case DownloadStatus.canceled:
          canceled++;
      }
    }
    final status = [
      if (active > 0) context.tr('$active 下载中', '$active active'),
      if (queued > 0) context.tr('$queued 排队中', '$queued queued'),
      if (paused > 0) context.tr('$paused 已暂停', '$paused paused'),
      if (failed > 0) context.tr('$failed 失败', '$failed failed'),
      if (canceled > 0) context.tr('$canceled 已取消', '$canceled canceled'),
    ];
    final label = context.tr('已缓存 $completed 份', '$completed downloaded');
    final type = Theme.of(context).textTheme.labelMedium?.copyWith(
      color: context.nouveau.scheme.onSurfaceVariant,
    );

    // Only downloading tasks publish segment ticks. Keep the poster, episode
    // list and all other shows outside this high-frequency update.
    Widget summary() {
      var size = bytes;
      var units = progress;
      for (final task in live) {
        final latest = _current(controller.downloads, task);
        size += latest.bytesDownloaded - task.bytesDownloaded;
        units += downloadFraction(latest) - downloadFraction(task);
      }
      final total = formatDownloadBytes(size);
      if (status.isEmpty) return Text('$label · $total', style: type);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('$label · $total', style: type),
          Wrap(
            spacing: 10,
            children: [for (final item in status) Text(item, style: type)],
          ),
          const SizedBox(height: 6),
          _bar(units / tasks.length),
        ],
      );
    }

    return _live(context, controller.downloads, live.isNotEmpty, summary);
  }
}

Widget _bar(double value) => LinearProgressIndicator(
  value: value.clamp(0.0, 1.0),
  minHeight: 4,
  borderRadius: BorderRadius.circular(8),
);

DownloadTaskRecord _current(
  HlsDownloadManager downloads,
  DownloadTaskRecord task,
) {
  final latest = downloads.taskFor(
    task.animeSlug,
    task.episodeNumber,
    task.audio,
  );
  return latest?.id == task.id ? latest! : task;
}

Widget _live(
  BuildContext context,
  HlsDownloadManager downloads,
  bool updating,
  Widget Function() build,
) => updating && TickerMode.valuesOf(context).enabled
    ? ListenableBuilder(listenable: downloads, builder: (_, _) => build())
    : build();

class _Episodes extends StatefulWidget {
  const _Episodes({
    super.key,
    required this.controller,
    required this.tasks,
    required this.inline,
    this.protectedTaskId,
  });
  final AppController controller;
  final List<DownloadTaskRecord> tasks;
  final bool inline;
  final String? protectedTaskId;

  @override
  State<_Episodes> createState() => _EpisodesState();
}

class _EpisodesState extends State<_Episodes> {
  final _selected = <String>{};
  bool _selecting = false;
  bool _busy = false;
  bool _reverse = false;

  Iterable<DownloadTaskRecord> get _selectable =>
      widget.tasks.where((task) => task.id != widget.protectedTaskId);

  @override
  void didUpdateWidget(_Episodes oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_selected.isNotEmpty) {
      _selected.retainAll(_selectable.map((task) => task.id));
      if (_selected.isEmpty) _selecting = false;
    }
  }

  void _finish() => setState(() {
    _selecting = false;
    _selected.clear();
  });

  void _toggle(String id) {
    if (_busy || id == widget.protectedTaskId) return;
    setState(() {
      _selecting = true;
      if (!_selected.remove(id)) _selected.add(id);
    });
  }

  Future<void> _apply(
    DownloadAction action,
    List<DownloadTaskRecord> tasks,
  ) async {
    if (_busy ||
        tasks.isEmpty ||
        tasks.any((task) => task.id == widget.protectedTaskId)) {
      return;
    }
    setState(() => _busy = true);
    try {
      await applyDownloadAction(
        context,
        widget.controller,
        action,
        tasks,
        batch: _selecting,
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _button(
    BuildContext context,
    DownloadAction action,
    List<DownloadTaskRecord> tasks,
  ) {
    final color = switch (action) {
      DownloadAction.remove => context.nouveau.scheme.error,
      DownloadAction.cancel => context.nouveau.scheme.onSurfaceVariant,
      _ => context.nouveau.accentInk,
    };
    final label = action.label(context, _selecting);
    final onPressed = _busy ? null : () => _apply(action, tasks);
    if (_selecting &&
        MediaQuery.sizeOf(context).width >= 660 &&
        MediaQuery.textScalerOf(context).scale(14) <= 18) {
      return TextButton.icon(
        onPressed: onPressed,
        icon: Icon(action.icon, size: 20),
        label: Text(label),
        style: TextButton.styleFrom(foregroundColor: color),
      );
    }
    return IconButton(
      tooltip: label,
      onPressed: onPressed,
      icon: Icon(action.icon, size: 22),
      color: color,
    );
  }

  Widget _toolbar(BuildContext context) {
    final all = _selected.length == _selectable.length;
    final selected = _selectable.where((t) => _selected.contains(t.id));
    final label = all
        ? context.tr('取消全选', 'Deselect all')
        : context.tr('全选', 'Select all');
    void toggleAll() => setState(() {
      if (all) {
        _selected.clear();
      } else {
        _selected.addAll(_selectable.map((task) => task.id));
      }
    });
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              IconButton(
                onPressed: _finish,
                tooltip: context.tr('退出选择', 'Done'),
                icon: const Icon(Icons.close_rounded),
              ),
              Expanded(
                child: Text(
                  context.tr(
                    '已选 ${_selected.length} 项',
                    '${_selected.length} selected',
                  ),
                  style: Theme.of(context).textTheme.titleSmall,
                ),
              ),
              if (MediaQuery.sizeOf(context).width <
                  60 + MediaQuery.textScalerOf(context).scale(14) * 21)
                IconButton(
                  tooltip: label,
                  onPressed: _busy ? null : toggleAll,
                  icon: Icon(
                    all ? Icons.deselect_rounded : Icons.select_all_rounded,
                  ),
                )
              else
                TextButton(
                  onPressed: _busy ? null : toggleAll,
                  child: Text(label),
                ),
            ],
          ),
          if (_selected.isNotEmpty)
            Wrap(
              children: [
                for (final action in DownloadAction.values)
                  if (action != DownloadAction.cancel &&
                      selected.any(action.allows))
                    _button(
                      context,
                      action,
                      selected.where(action.allows).toList(),
                    ),
              ],
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tasks = widget.tasks.toList()
      ..sort((a, b) {
        final number = a.episodeNumber.compareTo(b.episodeNumber);
        if (number == 0) return a.audio.index.compareTo(b.audio.index);
        return _reverse ? -number : number;
      });
    final palette = context.nouveau;
    return PopScope(
      canPop: !_selecting || !TickerMode.valuesOf(context).enabled,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && _selecting && mounted) _finish();
      },
      child: Column(
        children: [
          if (_selecting) _toolbar(context),
          Expanded(
            child: CustomScrollView(
              key: PageStorageKey(
                widget.inline
                    ? 'shelf.offline'
                    : 'downloads.${tasks.first.animeSlug}',
              ),
              physics: const BouncingScrollPhysics(),
              slivers: [
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 6, 16, 4),
                    child: _ShowCard(
                      controller: widget.controller,
                      tasks: widget.tasks,
                      showPlay: !_selecting && widget.protectedTaskId == null,
                    ),
                  ),
                ),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    child: Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      children: [
                        TextButton.icon(
                          onPressed: () => setState(() => _reverse = !_reverse),
                          icon: Icon(
                            _reverse
                                ? Icons.arrow_downward_rounded
                                : Icons.arrow_upward_rounded,
                            size: 18,
                          ),
                          label: Text(
                            _reverse
                                ? context.tr('集数倒序', 'Descending')
                                : context.tr('集数正序', 'Ascending'),
                          ),
                        ),
                        if (widget.inline && !_selecting) _localBooks(context),
                        if (!_selecting && _selectable.isNotEmpty)
                          TextButton.icon(
                            onPressed: _busy
                                ? null
                                : () => setState(() => _selecting = true),
                            icon: const Icon(Icons.checklist_rounded, size: 18),
                            label: Text(context.tr('批量选择', 'Select')),
                          ),
                      ],
                    ),
                  ),
                ),
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(
                    16,
                    0,
                    16,
                    widget.inline ? 0 : 32,
                  ),
                  sliver: DecoratedSliver(
                    decoration: BoxDecoration(
                      color: palette.scheme.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: palette.hairline),
                    ),
                    sliver: SliverList.separated(
                      itemCount: tasks.length,
                      separatorBuilder: (_, _) => Divider(
                        height: 1,
                        indent: 16,
                        endIndent: 16,
                        color: palette.hairline,
                      ),
                      itemBuilder: (context, index) =>
                          _episode(context, tasks[index]),
                    ),
                  ),
                ),
                if (widget.inline && !_selecting)
                  _clearAll(context, widget.controller)
                else if (widget.inline)
                  const SliverToBoxAdapter(child: SizedBox(height: 112)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _episode(BuildContext context, DownloadTaskRecord task) {
    final controller = widget.controller;
    final palette = context.nouveau;
    final text = Theme.of(context).textTheme;
    final selected = _selected.contains(task.id);
    final protected = task.id == widget.protectedTaskId;
    final number = task.episodeNumber;
    final title = task.episodeTitle.trim();
    final label = context.tr('第 $number 集', 'Episode $number');
    void play() => _play(context, controller, widget.tasks, task);
    void select() => _toggle(task.id);
    final labels = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          children: [
            Text(label, style: text.titleSmall),
            if (protected)
              Text(
                context.tr('正在播放', 'Now playing'),
                style: text.labelMedium?.copyWith(color: palette.accentInk),
              ),
            Text(
              task.audio.name.toUpperCase(),
              style: text.labelMedium?.copyWith(color: palette.accentInk),
            ),
          ],
        ),
        if (title.isNotEmpty &&
            title != label &&
            title != 'Episode $number' &&
            title != 'EP $number')
          Text(
            title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: text.bodyMedium,
          ),
        const SizedBox(height: 3),
        _live(
          context,
          controller.downloads,
          task.status == DownloadStatus.downloading,
          () {
            final item = task.status == DownloadStatus.downloading
                ? _current(controller.downloads, task)
                : task;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  downloadStatusLine(context, item),
                  style: text.bodySmall?.copyWith(
                    color: item.status == DownloadStatus.failed
                        ? palette.scheme.error
                        : palette.scheme.onSurfaceVariant,
                  ),
                ),
                if (item.status == DownloadStatus.downloading ||
                    item.isPaused) ...[
                  const SizedBox(height: 6),
                  _bar(downloadFraction(item)),
                ],
              ],
            );
          },
        ),
      ],
    );
    if (protected) {
      return Padding(
        key: ValueKey(task.id),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: labels,
      );
    }
    final actions = Wrap(
      children: [
        if (task.isCompleted)
          IconButton(
            tooltip: context.tr('离线播放', 'Play offline'),
            onPressed: play,
            icon: const Icon(Icons.play_circle_filled_rounded),
            color: palette.accentInk,
          ),
        for (final action in DownloadAction.values)
          if (action.allows(task)) _button(context, action, [task]),
      ],
    );
    return PrismPress(
      key: ValueKey(task.id),
      selected: _selecting ? selected : null,
      onLongPress: select,
      onTap: _selecting
          ? select
          : task.isCompleted
          ? play
          : null,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: LayoutBuilder(
          builder: (context, bounds) {
            if (_selecting) {
              return Row(
                children: [
                  Checkbox(
                    value: selected,
                    onChanged: _busy ? null : (_) => select(),
                  ),
                  Expanded(child: labels),
                ],
              );
            }
            if (bounds.maxWidth <
                148 + MediaQuery.textScalerOf(context).scale(14) * 9) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  labels,
                  Align(alignment: Alignment.centerRight, child: actions),
                ],
              );
            }
            return Row(
              children: [
                Expanded(child: labels),
                actions,
              ],
            );
          },
        ),
      ),
    );
  }
}

/// Older builds persisted error text in Chinese. Translate it at display
/// time so changing the UI language also updates interrupted downloads.
