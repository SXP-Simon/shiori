import 'package:flutter/material.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/models/anime_models.dart';
import 'package:shiori/state/app_controller.dart';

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
    builder: (_) => _EpisodeDownloadSheet(
      controller: controller,
      detail: detail,
    ),
  );
}

class _EpisodeDownloadSheet extends StatefulWidget {
  const _EpisodeDownloadSheet({
    required this.controller,
    required this.detail,
  });

  final AppController controller;
  final AnimeDetail detail;

  @override
  State<_EpisodeDownloadSheet> createState() => _EpisodeDownloadSheetState();
}

class _EpisodeDownloadSheetState extends State<_EpisodeDownloadSheet> {
  late AudioTrack _audio;
  final Set<int> _selectedNumbers = <int>{};

  @override
  void initState() {
    super.initState();
    _audio = widget.controller.preferredAudio;
  }

  Future<void> _startSelected() async {
    final byNum = <int, EpisodeItem>{
      for (final ep in widget.detail.episodes) ep.number: ep,
    };
    final ordered = _selectedNumbers.toList()..sort();
    for (final num in ordered) {
      final ep = byNum[num];
      if (ep == null) continue;
      await widget.controller.downloads.enqueueEpisode(
        animeSlug: widget.detail.slug,
        infoUrl: widget.detail.infoUrl,
        enTitle: widget.detail.enTitle,
        jpTitle: widget.detail.jpTitle,
        posterUrl: widget.detail.posterUrl,
        backdropUrl: widget.detail.backdropUrl,
        episode: ep,
        audio: _audio,
      );
    }
    if (!mounted) return;
    Navigator.of(context).pop();
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: Text('已加入离线缓存队列（${ordered.length} 集）'),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _cancelAllActiveForShow() async {
    final active = widget.controller.downloads.activeTasks
        .where((t) => t.animeSlug == widget.detail.slug && t.audio == _audio)
        .toList();
    for (final t in active) {
      await widget.controller.downloads.cancelTask(t.id);
    }
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: Text('已取消 ${active.length} 集缓存任务'),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.nouveau;
    final scheme = palette.scheme;
    final textTheme = Theme.of(context).textTheme;

    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final episodes = widget.detail.episodes;
        final cached = widget.controller.downloads
            .cachedEpisodesFor(widget.detail.slug, _audio);
        final activeTasksForShow = widget.controller.downloads.activeTasks
            .where((t) => t.animeSlug == widget.detail.slug && t.audio == _audio)
            .toList();

        return NouveauGlassBottomSheet(
          title: '离线缓存选集',
          titleIcon: Icons.download_rounded,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  PrismSegmentedPill<AudioTrack>(
                    compact: true,
                    selected: _audio,
                    onChanged: (a) => setState(() {
                      _audio = a;
                      _selectedNumbers.clear();
                    }),
                    options: const [
                      PillOption(value: AudioTrack.sub, label: 'SUB'),
                      PillOption(value: AudioTrack.dub, label: 'DUB'),
                    ],
                  ),
                  const Spacer(),
                  if (activeTasksForShow.isNotEmpty)
                    TextButton(
                      onPressed: _cancelAllActiveForShow,
                      child: Text(
                        '取消进行中 (${activeTasksForShow.length})',
                        style: TextStyle(color: scheme.error),
                      ),
                    )
                  else
                    TextButton(
                      onPressed: () {
                        setState(() {
                          final available = episodes
                              .map((e) => e.number)
                              .where((n) => !cached.contains(n))
                              .toSet();
                          if (_selectedNumbers.length == available.length) {
                            _selectedNumbers.clear();
                          } else {
                            _selectedNumbers
                              ..clear()
                              ..addAll(available);
                          }
                        });
                      },
                      child: const Text('全选未缓存'),
                    ),
                ],
              ),
              if (activeTasksForShow.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  '点击正在缓存的剧集可立即取消',
                  style: textTheme.labelSmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
              const SizedBox(height: 10),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 280),
                child: GridView.builder(
                  shrinkWrap: true,
                  physics: const BouncingScrollPhysics(),
                  itemCount: episodes.length,
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 4,
                    mainAxisSpacing: 8,
                    crossAxisSpacing: 8,
                    childAspectRatio: 2.05,
                  ),
                  itemBuilder: (context, index) {
                    final ep = episodes[index];
                    final task = widget.controller.downloads.taskFor(
                      widget.detail.slug,
                      ep.number,
                      _audio,
                    );
                    final isDone = cached.contains(ep.number);
                    final isActive = task != null && task.isActive;
                    final selected = _selectedNumbers.contains(ep.number);

                    Color bg;
                    Color fg;
                    Color border;
                    if (isDone) {
                      bg = scheme.secondaryContainer.withValues(alpha: 0.72);
                      fg = scheme.onSecondaryContainer;
                      border = scheme.secondary.withValues(alpha: 0.45);
                    } else if (isActive) {
                      bg = scheme.primaryContainer;
                      fg = scheme.onPrimaryContainer;
                      border = scheme.primary.withValues(alpha: 0.55);
                    } else if (selected) {
                      bg = scheme.primary;
                      fg = scheme.onPrimary;
                      border = scheme.primary;
                    } else {
                      bg = scheme.surfaceContainer;
                      fg = scheme.onSurface;
                      border = palette.goldStroke;
                    }

                    final label = isDone
                        ? '${ep.number} ✓'
                        : isActive
                            ? '${(task.progress * 100).round()}% ✕'
                            : '${ep.number}';

                    return PrismPress(
                      onTap: isDone
                          ? null
                          : isActive
                              ? () async {
                                  await widget.controller.downloads
                                      .cancelTask(task.id);
                                  if (!context.mounted) return;
                                  ScaffoldMessenger.maybeOf(context)
                                      ?.showSnackBar(
                                    SnackBar(
                                      content: Text('已取消 EP ${ep.number} 缓存'),
                                      behavior: SnackBarBehavior.floating,
                                      duration: const Duration(seconds: 2),
                                    ),
                                  );
                                }
                              : () => setState(() {
                                    if (selected) {
                                      _selectedNumbers.remove(ep.number);
                                    } else {
                                      _selectedNumbers.add(ep.number);
                                    }
                                  }),
                      borderRadius: BorderRadius.circular(14),
                      child: Container(
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: bg,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: border, width: 0.9),
                        ),
                        child: Text(
                          label,
                          style: textTheme.labelMedium?.copyWith(
                            color: fg,
                            fontWeight: FontWeight.w600,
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
                  onPressed: _selectedNumbers.isEmpty ? null : _startSelected,
                  icon: Icons.download_for_offline_rounded,
                  label: _selectedNumbers.isEmpty
                      ? '请选择要缓存的集数'
                      : '开始缓存（${_selectedNumbers.length} 集）',
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
