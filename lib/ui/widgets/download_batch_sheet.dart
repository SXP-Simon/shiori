import 'package:flutter/material.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/data/bangumi_bridge.dart' show bangumiIdFromSlug;
import 'package:shiori/data/downloads/download_models.dart';
import 'package:shiori/data/sources/source_models.dart' show sourceTitles;
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/state/app_controller.dart';

/// Both settings and the offline shelf make the same destructive operation
/// explicit. The shelf may also remove an individual episode.
Future<void> confirmRemoveDownloads(
  BuildContext context,
  AppController controller, {
  DownloadTaskRecord? task,
}) async {
  final downloads = controller.downloads;
  final tasks = task == null ? downloads.allTasks : [task];
  if (tasks.isEmpty) return;
  final active = tasks.where((item) => item.isActive).length;
  final single = task != null;
  final confirmed = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (sheet) => NouveauGlassBottomSheet(
      title: single
          ? sheet.tr('删除本集缓存？', 'Remove download?')
          : sheet.tr('清空全部离线缓存？', 'Remove all downloads?'),
      titleIcon: Icons.delete_outline_rounded,
      titleIconColor: sheet.nouveau.scheme.error,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            [
              if (task != null)
                sheet.tr(
                  '将移除《${task.titleFor(controller.titleLanguage)}》第 ${task.episodeNumber} 集（${task.audio.name.toUpperCase()}）的缓存和任务记录。',
                  'This removes episode ${task.episodeNumber} of ${task.titleFor(controller.titleLanguage)} (${task.audio.name.toUpperCase()}) and its download record.',
                )
              else
                sheet.tr(
                  '将移除 ${tasks.length} 条任务记录和全部离线文件（${downloads.formattedTotalSize}）。',
                  'This removes all offline files (${downloads.formattedTotalSize}) and ${tasks.length} download ${tasks.length == 1 ? 'record' : 'records'}.',
                ),
              if (active > 0)
                sheet.tr(
                  '其中 $active 个进行中的任务会被取消。',
                  '$active active ${active == 1 ? 'download' : 'downloads'} will be canceled.',
                ),
              sheet.tr(
                '追番、观看历史和 AniList 记录会保留。',
                'Your bookmarks, watch history and AniList entries will be kept.',
              ),
            ].join(sheet.isChinese ? '' : ' '),
          ),
          const SizedBox(height: 16),
          NouveauVineButton(
            onPressed: () => Navigator.pop(sheet, false),
            label: sheet.tr('保留缓存', 'Keep downloads'),
          ),
          const SizedBox(height: 6),
          TextButton(
            style: TextButton.styleFrom(
              foregroundColor: sheet.nouveau.scheme.error,
            ),
            onPressed: () => Navigator.pop(sheet, true),
            child: Text(
              single
                  ? sheet.tr('确认删除', 'Remove')
                  : sheet.tr('确认清空', 'Remove all'),
            ),
          ),
        ],
      ),
    ),
  );
  if (confirmed != true || !context.mounted) return;
  var failed = false;
  try {
    if (task == null) {
      await downloads.clearAllDownloads();
    } else {
      await downloads.deleteTask(task.id);
    }
  } catch (_) {
    failed = true;
  }
  if (context.mounted) {
    final result = failed
        ? context.tr(
            '部分文件无法移除，请关闭播放后重试',
            'Some files could not be removed. Stop playback and try again.',
          )
        : single
        ? context.tr('已移除本集缓存', 'Download removed')
        : context.tr('已清空离线缓存', 'All downloads removed');
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(result), behavior: SnackBarBehavior.floating),
    );
  }
}

Future<void> showEpisodeDownloadSheet(
  BuildContext context, {
  required AppController controller,
  required AnimeDetail detail,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (_) =>
        _EpisodeDownloadSheet(controller: controller, detail: detail),
  );
}

class _EpisodeDownloadSheet extends StatefulWidget {
  const _EpisodeDownloadSheet({required this.controller, required this.detail});

  final AppController controller;
  final AnimeDetail detail;

  @override
  State<_EpisodeDownloadSheet> createState() => _EpisodeDownloadSheetState();
}

class _EpisodeDownloadSheetState extends State<_EpisodeDownloadSheet> {
  late AudioTrack _audio;
  bool _busy = false;
  final _selected = <int>{};

  // Some sources omit both badges. In that case allow the resolver to check.
  bool _supports(EpisodeItem episode) =>
      (!episode.hasSub && !episode.hasDub) ||
      (_audio == AudioTrack.sub ? episode.hasSub : episode.hasDub);

  @override
  void initState() {
    super.initState();
    _audio = widget.controller.preferredAudio;
    if (!widget.detail.episodes.any(_supports)) {
      _audio = _audio == AudioTrack.sub ? AudioTrack.dub : AudioTrack.sub;
    }
  }

  void _message(String text) {
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(text), behavior: SnackBarBehavior.floating),
    );
  }

  Future<void> _startSelected(Set<int> selected) async {
    if (_busy || selected.isEmpty) return;
    setState(() => _busy = true);
    final downloads = widget.controller.downloads;
    final audio = _audio;
    final detail = widget.detail;
    final episodes = {
      for (final ep in detail.episodes)
        if (selected.contains(ep.number) && _supports(ep)) ep.number: ep,
    };
    final numbers = episodes.keys.toList()..sort();
    var queued = 0;
    try {
      for (final number in numbers) {
        // A different screen may have started a task since the selection.
        final watchUrl = episodes[number]!.watchUrl;
        final task = downloads.taskFor(
          detail.slug,
          number,
          audio,
          watchUrl: watchUrl,
        );
        if (task?.isActive == true ||
            downloads.isEpisodeCached(
              detail.slug,
              number,
              audio,
              watchUrl: watchUrl,
            )) {
          _selected.remove(number);
          continue;
        }
        await downloads.enqueueEpisode(
          animeSlug: detail.slug,
          sourceAliases: sourceTitles(detail),
          infoUrl: detail.infoUrl,
          enTitle: detail.enTitle,
          jpTitle: detail.jpTitle,
          posterUrl: detail.posterUrl,
          backdropUrl: detail.backdropUrl,
          episode: episodes[number]!,
          audio: audio,
        );
        queued++;
        _selected.remove(number);
      }
      if (!mounted) return;
      _message(
        context.tr(
          '已加入离线缓存队列（$queued 集）',
          'Queued $queued ${queued == 1 ? 'episode' : 'episodes'}.',
        ),
      );
      Navigator.of(context).pop();
    } catch (_) {
      if (mounted) {
        setState(() => _busy = false);
        _message(
          context.tr(
            '已加入 $queued 集，其余集数加入失败，请检查存储空间后重试',
            'Queued $queued ${queued == 1 ? 'episode' : 'episodes'}. Check the available storage and try the rest again.',
          ),
        );
      }
    }
  }

  Future<void> _cancel(List<String> ids) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await Future.wait(ids.map(widget.controller.downloads.cancelTask));
      if (mounted) {
        _message(
          context.tr(
            '已取消 ${ids.length} 集缓存任务',
            'Canceled ${ids.length} ${ids.length == 1 ? 'download' : 'downloads'}.',
          ),
        );
      }
    } catch (_) {
      if (mounted) {
        _message(context.tr('取消缓存任务失败，请重试', 'Could not cancel. Try again.'));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.nouveau.scheme;
    final textTheme = Theme.of(context).textTheme;
    final downloads = widget.controller.downloads;
    final episodes = widget.detail.episodes;
    final slug = widget.detail.slug;
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    return ListenableBuilder(
      listenable: downloads,
      builder: (context, _) {
        final cached = downloads.cachedEpisodesFor(slug, _audio);
        final active = <int, DownloadTaskRecord>{};
        for (final ep in episodes) {
          final task = downloads.taskFor(
            slug,
            ep.number,
            _audio,
            watchUrl: ep.watchUrl,
          );
          if (task == null) cached.remove(ep.number);
          if (task != null && task.isActive) active[ep.number] = task;
        }
        final available = {
          for (final ep in episodes)
            if (_supports(ep) &&
                !cached.contains(ep.number) &&
                !active.containsKey(ep.number))
              ep.number,
        };
        final selection = _selected.intersection(available);
        final allSelected =
            available.isNotEmpty && selection.length == available.length;
        return NouveauGlassBottomSheet(
          title: context.tr('离线缓存选集', 'Download episodes'),
          titleIcon: Icons.download_rounded,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 6,
                children: [
                  if (bangumiIdFromSlug(slug) == null)
                    NouveauDragScroll(
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: PrismSegmentedPill<AudioTrack>(
                          compact: true,
                          selected: _audio,
                          onChanged: (a) {
                            if (_busy || a == _audio) return;
                            setState(() {
                              _audio = a;
                              _selected.clear();
                            });
                          },
                          options: const [
                            PillOption(value: AudioTrack.sub, label: 'SUB'),
                            PillOption(value: AudioTrack.dub, label: 'DUB'),
                          ],
                        ),
                      ),
                    ),
                  if (active.isNotEmpty)
                    TextButton(
                      onPressed: _busy
                          ? null
                          : () => _cancel(
                              active.values.map((t) => t.id).toList(),
                            ),
                      child: Text(
                        context.tr(
                          '取消进行中 (${active.length})',
                          'Cancel active (${active.length})',
                        ),
                        style: TextStyle(color: scheme.error),
                      ),
                    ),
                  if (available.isNotEmpty)
                    TextButton(
                      onPressed: _busy
                          ? null
                          : () {
                              setState(() {
                                _selected.clear();
                                if (!allSelected) _selected.addAll(available);
                              });
                            },
                      child: Text(
                        allSelected
                            ? context.tr('取消全选', 'Deselect all')
                            : context.tr('全选未缓存', 'Select all available'),
                      ),
                    ),
                ],
              ),
              if (!episodes.any(_supports))
                Text(
                  context.tr(
                    '该音轨暂无可缓存的剧集',
                    'No episodes available for this audio track.',
                  ),
                  style: textTheme.bodySmall,
                )
              else if (active.isNotEmpty)
                Text(
                  context.tr(
                    '点击正在缓存的剧集可立即取消',
                    'Tap an episode to cancel its download.',
                  ),
                  style: textTheme.labelSmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              const SizedBox(height: 10),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 280),
                child: GridView.builder(
                  primary: false,
                  shrinkWrap: true,
                  physics: const BouncingScrollPhysics(),
                  itemCount: episodes.length,
                  gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 105 * scale.clamp(1, 2),
                    mainAxisExtent: 32 + 14 * scale,
                    mainAxisSpacing: 8,
                    crossAxisSpacing: 8,
                  ),
                  itemBuilder: (context, index) {
                    final ep = episodes[index];
                    final number = ep.number;
                    final task = active[number];
                    final isDone = cached.contains(number);
                    final canSelect = available.contains(number);
                    final selected = selection.contains(number);
                    final (
                      background,
                      foreground,
                      border,
                      label,
                      state,
                    ) = switch ((isDone, task, canSelect, selected)) {
                      (true, _, _, _) => (
                        scheme.secondaryContainer,
                        scheme.onSecondaryContainer,
                        scheme.secondary.withValues(alpha: .45),
                        '$number ✓',
                        context.tr('已缓存', 'Downloaded'),
                      ),
                      (_, final t?, _, _) => (
                        scheme.primaryContainer,
                        scheme.onPrimaryContainer,
                        scheme.primary.withValues(alpha: .55),
                        '$number · ${(t.progress * 100).round()}% ✕',
                        context.tr('正在缓存，点击取消', 'Downloading, tap to cancel'),
                      ),
                      (_, _, false, _) => (
                        scheme.surfaceContainerLow,
                        scheme.onSurfaceVariant.withValues(alpha: .55),
                        context.nouveau.hairline,
                        '$number —',
                        context.tr('无此音轨', 'Audio track unavailable'),
                      ),
                      (_, _, _, true) => (
                        context.nouveau.accentHighlight,
                        context.nouveau.accentInk,
                        context.nouveau.accentStroke,
                        '$number',
                        context.tr('已选', 'Selected'),
                      ),
                      _ => (
                        scheme.surfaceContainer,
                        scheme.onSurface,
                        context.nouveau.hairline,
                        '$number',
                        context.tr('未选', 'Not selected'),
                      ),
                    };
                    return PrismPress(
                      onTap: _busy || isDone
                          ? null
                          : task != null
                          ? () => _cancel([task.id])
                          : !canSelect
                          ? null
                          : () => setState(() {
                              if (!_selected.add(number)) {
                                _selected.remove(number);
                              }
                            }),
                      selected: selected,
                      borderRadius: BorderRadius.circular(14),
                      child: Container(
                        alignment: Alignment.center,
                        padding: const EdgeInsets.symmetric(horizontal: 5),
                        decoration: BoxDecoration(
                          color: background,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: border, width: 0.9),
                        ),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            label,
                            semanticsLabel: context.tr(
                              '第 $number 集，$state',
                              'Episode $number, $state',
                            ),
                            style: textTheme.labelMedium?.copyWith(
                              color: foreground,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(height: 14),
              SizedBox(
                width: double.infinity,
                child: NouveauVineButton(
                  onPressed: _busy || selection.isEmpty
                      ? null
                      : () => _startSelected(selection),
                  icon: Icons.download_for_offline_rounded,
                  label: _busy
                      ? context.tr('处理中…', 'Working…')
                      : selection.isEmpty
                      ? context.tr('请选择集数', 'Select episodes')
                      : context.tr(
                          '开始缓存（${selection.length} 集）',
                          'Download ${selection.length} ${selection.length == 1 ? 'episode' : 'episodes'}',
                        ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
