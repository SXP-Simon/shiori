import 'package:flutter/material.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/data/bangumi_bridge.dart'
    show bangumiIdFromSlug, compatibleEpisodeUrls;
import 'package:shiori/data/downloads/download_models.dart';
import 'package:shiori/data/sources/source_models.dart' show sourceTitles;
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/bangumi/common.dart' show BgmTabs;
import 'package:shiori/ui/widgets/download_actions.dart';
import 'package:shiori/ui/widgets/download_library.dart';

/// Details open an empty selection. The player preselects the episode and
/// audio currently on screen without changing the global audio preference.
Future<void> showEpisodeDownloadSheet(
  BuildContext context, {
  required AppController controller,
  required AnimeDetail detail,
  EpisodeItem? currentEpisode,
  AudioTrack? currentAudio,
  Future<void> Function()? beforeManage,
  ValueGetter<String?>? playingTaskId,
}) async {
  final manage = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    constraints: const BoxConstraints(maxWidth: 640),
    backgroundColor: Colors.transparent,
    builder: (_) => _EpisodeDownloadSheet(
      controller: controller,
      detail: detail,
      current: currentEpisode,
      audio: currentAudio,
      playingTaskId: playingTaskId,
    ),
  );
  if (!context.mounted || manage != true) return;
  await beforeManage?.call();
  if (!context.mounted) return;
  await showDownloadGroup(
    context,
    controller: controller,
    slug: detail.slug,
    protectedTaskId: playingTaskId?.call(),
  );
}

class _EpisodeDownloadSheet extends StatefulWidget {
  const _EpisodeDownloadSheet({
    required this.controller,
    required this.detail,
    this.current,
    this.audio,
    this.playingTaskId,
  });

  final AppController controller;
  final AnimeDetail detail;
  final EpisodeItem? current;
  final AudioTrack? audio;
  final ValueGetter<String?>? playingTaskId;

  @override
  State<_EpisodeDownloadSheet> createState() => _EpisodeDownloadSheetState();
}

class _EpisodeDownloadSheetState extends State<_EpisodeDownloadSheet> {
  static const _pageSize = 24;
  late final List<EpisodeItem> _episodes;
  late final int? _anchor;
  late final Map<int, String> _ranges;
  late AudioTrack _audio;
  int _page = 0;
  int? _focus;
  bool _busy = false;
  final _taskPanelKey = GlobalKey();
  final _selected = <int>{};
  final _tasks = <int, DownloadTaskRecord>{};
  final _available = <int>{};

  String get _slug => widget.detail.slug;
  bool get _mainland => bangumiIdFromSlug(_slug) != null;

  // If the provider omitted both badges the resolver can still check.
  bool _supports(EpisodeItem episode) =>
      (!episode.hasSub && !episode.hasDub) ||
      (_audio == AudioTrack.sub ? episode.hasSub : episode.hasDub);

  @override
  void initState() {
    super.initState();
    final current = widget.current;
    final items = <int, EpisodeItem>{
      for (final ep in widget.detail.episodes)
        if (ep.number > 0 && ep.watchUrl.isNotEmpty) ep.number: ep,
    };
    if (current != null) items[current.number] = current;
    _episodes = items.values.toList()
      ..sort((a, b) => a.number.compareTo(b.number));
    _audio = _mainland
        ? AudioTrack.sub
        : widget.audio ?? widget.controller.preferredAudio;
    if (!_mainland && !_episodes.any(_supports)) {
      _audio = _audio == AudioTrack.sub ? AudioTrack.dub : AudioTrack.sub;
    }
    final history = widget.controller.progressFor(_slug);
    final previous = items[history?.episodeNumber];
    _anchor =
        current?.number ??
        (previous != null &&
                compatibleEpisodeUrls(
                  previous.watchUrl,
                  history?.episodeWatchUrl,
                )
            ? previous.number
            : null);
    _ranges = {};
    for (var i = 0; i < _episodes.length; i += _pageSize) {
      final first = _episodes[i].number;
      final last =
          _episodes[(i + _pageSize - 1).clamp(0, _episodes.length - 1)].number;
      _ranges[i] = first == last ? '$first' : '$first–$last';
      if (_anchor != null && _anchor >= first && _anchor <= last) _page = i;
    }
    _focus = current?.number;
    _refresh();
    if (current != null && _available.contains(current.number)) {
      _selected.add(current.number);
    }
    widget.controller.downloads.libraryChanges.addListener(_onLibraryChange);
  }

  @override
  void dispose() {
    widget.controller.downloads.libraryChanges.removeListener(_onLibraryChange);
    super.dispose();
  }

  void _onLibraryChange() => setState(_refresh);

  // Do not rescan the whole library for each arriving HLS segment or tap.
  // Per-file progress is observed just by the visible download controls.
  void _refresh() {
    _available.clear();
    final downloads = widget.controller.downloads;
    for (final ep in _episodes) {
      final task = downloads.taskFor(
        _slug,
        ep.number,
        _audio,
        watchUrl: ep.watchUrl,
      );
      if (task != null &&
          (!task.isCompleted ||
              identical(_tasks[ep.number], task) ||
              downloads.isEpisodeCached(
                _slug,
                ep.number,
                _audio,
                watchUrl: ep.watchUrl,
              ))) {
        _tasks[ep.number] = task;
        if (task.isActive || task.isPaused || task.isCompleted) continue;
      } else {
        _tasks.remove(ep.number);
      }
      if (_supports(ep)) _available.add(ep.number);
    }
    _selected.retainAll(_available);
  }

  void _setAudio(AudioTrack audio) {
    if (_busy || audio == _audio) return;
    setState(() {
      _audio = audio;
      _selected.clear();
      _refresh();
      final current = widget.current;
      if (current != null && _available.contains(current.number)) {
        _selected.add(current.number);
      }
      _focus = current?.number;
    });
  }

  Future<void> _startSelected() async {
    if (_busy || _selected.isEmpty) return;
    setState(() => _busy = true);
    final detail = widget.detail;
    try {
      final queued = await widget.controller.downloads.enqueueEpisodes(
        animeSlug: _slug,
        sourceAliases: sourceTitles(detail),
        infoUrl: detail.infoUrl,
        enTitle: detail.enTitle,
        jpTitle: detail.jpTitle,
        posterUrl: detail.posterUrl,
        backdropUrl: detail.backdropUrl,
        episodes: _episodes
            .where((ep) => _selected.contains(ep.number))
            .toList(),
        audio: _audio,
      );
      if (!mounted) return;
      final message = queued > 0
          ? context.tr(
              '已加入离线缓存队列（$queued 集）',
              'Queued $queued ${queued == 1 ? 'episode' : 'episodes'}.',
            )
          : context.tr('所选剧集已在缓存列表中', 'Already in downloads.');
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
      );
      Navigator.of(context).pop();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _refresh();
      });
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(
            context.tr(
              '加入缓存失败，请检查存储空间后重试',
              'Could not queue downloads. Check the available storage and try again.',
            ),
          ),
        ),
      );
    }
  }

  Future<void> _act(DownloadAction action, DownloadTaskRecord task) async {
    if (_busy || task.id == widget.playingTaskId?.call()) return;
    setState(() => _busy = true);
    try {
      await applyDownloadAction(context, widget.controller, action, [task]);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _select(Iterable<int> numbers) {
    _selected
      ..clear()
      ..addAll(numbers);
  }

  void _toggle(int number) {
    setState(() {
      _focus = number;
      if (_available.contains(number) && !_selected.add(number)) {
        _selected.remove(number);
      }
    });
    if (!_tasks.containsKey(number)) return;
    // A long list can place the selected episode's actions above the viewport.
    // Only reveal them on an explicit tap, never on background progress.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _focus != number) return;
      final panel = _taskPanelKey.currentContext;
      if (panel != null) {
        Scrollable.ensureVisible(
          panel,
          alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart,
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : NouveauMotion.quick,
        );
      }
    });
  }

  void _manage() => Navigator.of(context).pop(true);

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final type = Theme.of(context).textTheme;
    final palette = context.nouveau;
    final focus = _tasks[_focus];
    final count = _selected.length;
    final anchor = _anchor;
    final ready = _tasks.values.where((task) => task.isCompleted).length;
    final hasGroup = controller.downloads.allTasks.any(
      (t) => t.animeSlug == _slug,
    );
    final allSelected = count > 0 && count == _available.length;
    final quickStart =
        anchor != null &&
        _available.length > 1 &&
        _available.any((number) => number >= anchor);
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final page = _episodes.skip(_page).take(_pageSize).toList();
    final manageOnly =
        count == 0 &&
        hasGroup &&
        (_available.isEmpty || focus != null && widget.current != null);
    final title = widget.detail.titleFor(controller.titleLanguage);
    final summary = context.tr(
      '共 ${_episodes.length} 集${ready > 0 ? ' · 已缓存 $ready 集' : ''}',
      '${_episodes.length} ${_episodes.length == 1 ? 'episode' : 'episodes'}${ready > 0 ? ' · $ready saved' : ''}',
    );
    Widget choice(String label, IconData icon, VoidCallback action) =>
        NouveauTheaterRoutePill(
          icon: icon,
          iconColor: palette.accentInk,
          label: label,
          onTap: _busy ? null : () => setState(action),
        );

    return NouveauGlassBottomSheet(
      footer: NouveauVineButton(
        onPressed: _busy
            ? null
            : manageOnly
            ? _manage
            : count == 0
            ? null
            : _startSelected,
        icon: manageOnly
            ? Icons.folder_open_rounded
            : Icons.download_for_offline_rounded,
        label: _busy
            ? context.tr('处理中…', 'Working…')
            : manageOnly
            ? context.tr('管理缓存', 'Manage downloads')
            : count == 0
            ? context.tr('请选择集数', 'Select episodes')
            : context.tr(
                '开始缓存（$count 集）',
                'Download $count ${count == 1 ? 'episode' : 'episodes'}',
              ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: PrismSectionHeader(
                  title: context.tr('离线缓存选集', 'Download episodes'),
                  icon: Icons.download_rounded,
                ),
              ),
              if (hasGroup && !manageOnly)
                IconButton(
                  tooltip: context.tr('管理缓存', 'Manage downloads'),
                  onPressed: _busy ? null : _manage,
                  icon: const Icon(Icons.folder_open_rounded),
                ),
            ],
          ),
          if (title.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: type.titleSmall,
              ),
            ),
          const SizedBox(height: 8),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 10,
            runSpacing: 6,
            children: [
              if (!_mainland)
                BgmTabs<AudioTrack>(
                  options: const {AudioTrack.sub: 'SUB', AudioTrack.dub: 'DUB'},
                  selected: _audio,
                  onSelect: _setAudio,
                ),
              Text(
                summary,
                style: type.bodySmall?.copyWith(
                  color: palette.scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
          if (focus != null) ...[
            const SizedBox(height: 12),
            _taskPanel(focus),
          ] else if (widget.current != null && anchor != null) ...[
            const SizedBox(height: 10),
            Text(
              context.tr('正在播放 · 第 $anchor 集', 'Now playing · Episode $anchor'),
              style: type.labelMedium?.copyWith(color: palette.accentInk),
            ),
          ],
          if (!_episodes.any(_supports) && _tasks.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                context.tr(
                  '该音轨暂无可缓存的剧集',
                  'No episodes available for this audio track.',
                ),
              ),
            )
          else ...[
            if (_available.isNotEmpty) ...[
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (quickStart) ...[
                    if (_available.contains(anchor))
                      choice(
                        context.tr('仅第 $anchor 集', 'Only ep. $anchor'),
                        Icons.filter_center_focus_rounded,
                        () => _select([anchor]),
                      ),
                    if (_available.any((n) => n < anchor) &&
                        _available.any((n) => n > anchor))
                      choice(
                        context.tr('从第 $anchor 集起', 'From ep. $anchor'),
                        Icons.playlist_add_rounded,
                        () => _select(_available.where((n) => n >= anchor)),
                      ),
                  ],
                  choice(
                    allSelected
                        ? context.tr('取消全选', 'Deselect all')
                        : context.tr('全选未缓存', 'Select all available'),
                    allSelected
                        ? Icons.deselect_rounded
                        : Icons.done_all_rounded,
                    () => _select(allSelected ? const [] : _available),
                  ),
                ],
              ),
            ],
            if (_ranges.length > 1) ...[
              const SizedBox(height: 12),
              BgmTabs<int>(
                options: _ranges,
                selected: _page,
                onSelect: (value) => setState(() => _page = value),
              ),
            ],
            const SizedBox(height: 12),
            GridView.builder(
              primary: false,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: page.length,
              gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 99 * scale.clamp(1.0, 2.0),
                mainAxisExtent: 34 + 16 * scale,
                mainAxisSpacing: 8,
                crossAxisSpacing: 8,
              ),
              itemBuilder: (context, index) => _episodeTile(page[index]),
            ),
          ],
        ],
      ),
    );
  }

  Widget _taskPanel(DownloadTaskRecord task) {
    final palette = context.nouveau;
    final scheme = palette.scheme;
    final type = Theme.of(context).textTheme;
    final n = task.episodeNumber;
    final protected = task.id == widget.playingTaskId?.call();
    final accent = task.status == DownloadStatus.failed
        ? scheme.error
        : palette.accentInk;
    final audio = _mainland ? '' : ' · ${task.audio.name.toUpperCase()}';
    final heading = context.tr('第 $n 集$audio', 'Episode $n$audio');
    final actions = [
      for (final action in DownloadAction.values)
        if (action.allows(task) &&
            (action != DownloadAction.remove ||
                !task.isActive && !task.isPaused))
          action,
    ];
    return DecoratedBox(
      key: _taskPanelKey,
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: palette.accentStroke),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Icon(_downloadIcon(task), size: 20, color: accent),
                const SizedBox(width: 8),
                Expanded(child: Text(heading, style: type.titleSmall)),
              ],
            ),
            const SizedBox(height: 6),
            _live(task, (item) {
              final size = !item.isCompleted && item.bytesDownloaded > 0
                  ? ' · ${item.formattedSize}'
                  : '';
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '${downloadStatusLine(context, item)}$size',
                    style: type.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  if (item.isActive || item.isPaused) ...[
                    const SizedBox(height: 10),
                    LinearProgressIndicator(
                      value:
                          item.status == DownloadStatus.resolving &&
                              !MediaQuery.disableAnimationsOf(context)
                          ? null
                          : downloadFraction(item),
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ],
                ],
              );
            }),
            const SizedBox(height: 8),
            if (protected)
              Text(
                context.tr('正在离线播放本集', 'Playing this episode offline'),
                style: type.labelMedium?.copyWith(color: accent),
              )
            else
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final action in actions)
                    NouveauTheaterRoutePill(
                      icon: action.icon,
                      iconColor: action == DownloadAction.remove
                          ? scheme.error
                          : palette.accentInk,
                      label: action.label(context, false),
                      onTap: _busy ? null : () => _act(action, task),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget _live(
    DownloadTaskRecord task,
    Widget Function(DownloadTaskRecord) build,
  ) {
    if (task.status != DownloadStatus.downloading) return build(task);
    final downloads = widget.controller.downloads;
    return ListenableBuilder(
      listenable: downloads,
      builder: (_, _) => build(
        downloads.taskFor(
              _slug,
              task.episodeNumber,
              task.audio,
              watchUrl: task.watchUrl,
            ) ??
            task,
      ),
    );
  }

  Widget _episodeTile(EpisodeItem episode) {
    final number = episode.number;
    final palette = context.nouveau;
    final scheme = palette.scheme;
    final record = _tasks[number];
    final selectable = _available.contains(number);
    final selected = _selected.contains(number);
    final enabled = selectable || record != null;
    final anchor = _anchor == number;

    Widget tile(DownloadTaskRecord? task) {
      final color = selected
          ? scheme.onPrimary
          : task?.status == DownloadStatus.failed
          ? scheme.error
          : task != null || anchor
          ? palette.accentInk
          : enabled
          ? scheme.onSurface
          : scheme.onSurfaceVariant;
      final background = selected
          ? scheme.primary
          : task != null
          ? palette.accentFill
          : scheme.surfaceContainerLow;
      final border = selected
          ? scheme.primary
          : _focus == number || anchor
          ? palette.accentStroke
          : palette.hairline;
      final icon = selected
          ? Icons.check_rounded
          : task != null
          ? _downloadIcon(task)
          : !enabled
          ? Icons.remove_rounded
          : anchor
          ? Icons.play_arrow_rounded
          : null;
      final state = selected
          ? context.tr('已选', 'Selected')
          : task != null
          ? downloadStatusLine(context, task)
          : selectable
          ? context.tr('未选', 'Not selected')
          : context.tr('无此音轨', 'Audio track unavailable');
      return PrismPress(
        key: ValueKey('download-episode-$number'),
        selected: selected,
        borderRadius: BorderRadius.circular(14),
        onTap: _busy || !enabled ? null : () => _toggle(number),
        child: Semantics(
          label: context.tr('第 $number 集，$state', 'Episode $number, $state'),
          excludeSemantics: true,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: background,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: border),
            ),
            child: Stack(
              alignment: Alignment.center,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (icon != null) ...[
                          Icon(icon, size: 15, color: color),
                          const SizedBox(width: 4),
                        ],
                        Text(
                          '$number',
                          style: Theme.of(context).textTheme.labelLarge
                              ?.copyWith(
                                color: color,
                                fontWeight: FontWeight.w600,
                              ),
                        ),
                      ],
                    ),
                  ),
                ),
                if (task != null &&
                    (task.status == DownloadStatus.downloading ||
                        task.isPaused))
                  Positioned(
                    left: 12,
                    right: 12,
                    bottom: 6,
                    child: LinearProgressIndicator(
                      value: downloadFraction(task),
                      minHeight: 3,
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
    }

    return record == null ? tile(null) : _live(record, tile);
  }
}

IconData _downloadIcon(DownloadTaskRecord task) => switch (task.status) {
  DownloadStatus.completed => Icons.offline_pin_rounded,
  DownloadStatus.downloading => Icons.downloading_rounded,
  DownloadStatus.resolving => Icons.travel_explore_rounded,
  DownloadStatus.queued => Icons.schedule_rounded,
  DownloadStatus.paused => Icons.pause_circle_outline_rounded,
  DownloadStatus.failed => Icons.error_outline_rounded,
  DownloadStatus.canceled => Icons.refresh_rounded,
};
