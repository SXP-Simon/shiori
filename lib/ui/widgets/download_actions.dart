import 'package:flutter/material.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/data/downloads/download_models.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/state/app_controller.dart';

String formatDownloadBytes(int bytes) => bytes >= 1 << 30
    ? '${(bytes / (1 << 30)).toStringAsFixed(2)} GB'
    : '${(bytes / (1 << 20)).toStringAsFixed(1)} MB';

double downloadFraction(DownloadTaskRecord task) =>
    task.progress.isFinite ? task.progress.clamp(0.0, 1.0) : 0;

/// Confirm the *snapshot* shown to the user. A new download queued while this
/// sheet is open (including a replacement of the same episode) must survive.
Future<void> confirmRemoveDownloads(
  BuildContext context,
  AppController controller, {
  DownloadTaskRecord? task,
  List<DownloadTaskRecord>? tasks,
}) async {
  assert(task == null || tasks == null);
  final downloads = controller.downloads;
  final targets = List.of(task == null ? tasks ?? downloads.allTasks : [task]);
  if (targets.isEmpty) return;
  final active = targets.where((item) => item.isActive).length;
  final single = task != null;
  final subset = tasks != null;
  final bytes = targets.fold<int>(0, (n, t) => n + t.bytesDownloaded);
  final size = formatDownloadBytes(bytes);
  final confirmed = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (sheet) => NouveauGlassBottomSheet(
      title: single
          ? sheet.tr('删除本集缓存？', 'Remove download?')
          : subset
          ? sheet.tr('删除选中缓存？', 'Remove selected downloads?')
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
              else if (subset)
                sheet.tr(
                  '将移除选中的 ${targets.length} 条任务及对应的离线文件（$size）。',
                  'Only the ${targets.length} selected ${targets.length == 1 ? 'download' : 'downloads'} and associated files ($size) will be removed.',
                )
              else
                sheet.tr(
                  '将移除 ${targets.length} 条任务记录和全部离线文件（$size）。',
                  'This removes all offline files ($size) and ${targets.length} download ${targets.length == 1 ? 'record' : 'records'}.',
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
              single || subset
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
    final current = {
      for (final t in downloads.allTasks) t.id: (t.createdAtMs, t.watchUrl),
    };
    await Future.wait([
      for (final target in targets)
        if (current[target.id] == (target.createdAtMs, target.watchUrl))
          downloads.deleteTask(target.id),
    ]);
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
        : subset
        ? context.tr('已移除选中缓存', 'Selected downloads removed')
        : context.tr('已清空离线缓存', 'All downloads removed');
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(result), behavior: SnackBarBehavior.floating),
    );
  }
}

enum DownloadAction {
  pause,
  resume,
  retry,
  cancel,
  remove;

  bool allows(DownloadTaskRecord task) => switch (this) {
    pause => task.isActive,
    resume => task.isPaused,
    cancel => task.isActive || task.isPaused,
    retry =>
      task.status == DownloadStatus.failed ||
          task.status == DownloadStatus.canceled,
    remove => true,
  };

  IconData get icon => switch (this) {
    pause => Icons.pause_rounded,
    resume => Icons.play_arrow_rounded,
    retry => Icons.refresh_rounded,
    cancel => Icons.stop_circle_outlined,
    remove => Icons.delete_outline_rounded,
  };

  String label(BuildContext context, bool batch) => switch (this) {
    pause =>
      batch
          ? context.tr('暂停所选', 'Pause selected')
          : context.tr('暂停下载', 'Pause download'),
    resume =>
      batch
          ? context.tr('继续所选', 'Resume selected')
          : context.tr('继续下载', 'Resume download'),
    retry =>
      batch
          ? context.tr('重试所选', 'Retry selected')
          : context.tr('重试下载', 'Retry download'),
    cancel => context.tr('取消下载', 'Cancel download'),
    remove =>
      batch
          ? context.tr('删除所选', 'Remove selected')
          : context.tr('删除缓存', 'Remove download'),
  };
}

Future<bool?> _confirmCancellation(
  BuildContext context,
  AppController controller,
  List<DownloadTaskRecord> tasks,
) {
  final task = tasks.first;
  final title = task.titleFor(controller.titleLanguage);
  final episode = task.episodeNumber;
  final audio = task.audio.name.toUpperCase();
  final single = tasks.length == 1;
  final subject = single
      ? context.tr(
          '《$title》第 $episode 集（$audio）',
          '$title · Episode $episode · $audio',
        )
      : context.tr('${tasks.length} 个任务', '${tasks.length} downloads');
  return showNouveauGlassBottomSheet<bool>(
    context: context,
    title: context.tr(
      '取消下载？',
      single ? 'Cancel download?' : 'Cancel downloads?',
    ),
    titleIcon: Icons.stop_circle_outlined,
    titleIconColor: context.nouveau.scheme.error,
    child: Builder(
      builder: (sheet) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(subject, style: Theme.of(sheet).textTheme.titleSmall),
          const SizedBox(height: 8),
          Text(
            sheet.tr(
              '取消后可能需要从头下载。想保留进度，请使用暂停。',
              'If you cancel, you may need to start over. Pause to keep your progress.',
            ),
          ),
          const SizedBox(height: 16),
          NouveauVineButton(
            label: sheet.tr('保留任务', single ? 'Keep task' : 'Keep tasks'),
            onPressed: () => Navigator.pop(sheet, false),
          ),
          TextButton(
            style: TextButton.styleFrom(
              foregroundColor: sheet.nouveau.scheme.error,
            ),
            onPressed: () => Navigator.pop(sheet, true),
            child: Text(
              sheet.tr('确认取消', single ? 'Cancel download' : 'Cancel downloads'),
            ),
          ),
        ],
      ),
    ),
  );
}

/// The caller owns selection, re-entry and protecting the currently playing
/// download. Removal and cancellation ask about this specific snapshot.
Future<void> applyDownloadAction(
  BuildContext context,
  AppController controller,
  DownloadAction action,
  List<DownloadTaskRecord> tasks, {
  bool batch = false,
}) async {
  if (tasks.isEmpty) return;
  if (action == DownloadAction.remove) {
    if (batch || tasks.length > 1) {
      await confirmRemoveDownloads(context, controller, tasks: tasks);
    } else {
      await confirmRemoveDownloads(context, controller, task: tasks.single);
    }
    return;
  }
  final snapshot = List.of(tasks, growable: false);
  if (action == DownloadAction.cancel) {
    final confirmed = await _confirmCancellation(context, controller, snapshot);
    if (confirmed != true || !context.mounted) return;
  }
  final downloads = controller.downloads;
  final run = switch (action) {
    DownloadAction.pause => downloads.pauseTask,
    DownloadAction.resume => downloads.resumeTask,
    DownloadAction.retry => downloads.retryTask,
    DownloadAction.cancel => downloads.cancelTask,
    DownloadAction.remove => throw StateError('Removal requires confirmation'),
  };
  // Serialize queue mutations. A different task may have finished or been
  // replaced while waiting for a previous write, so recheck its identity.
  var failed = false;
  for (final task in snapshot) {
    final item = downloads.taskFor(
      task.animeSlug,
      task.episodeNumber,
      task.audio,
    );
    if (item == null ||
        item.id != task.id ||
        item.createdAtMs != task.createdAtMs ||
        item.watchUrl != task.watchUrl ||
        !action.allows(item)) {
      continue;
    }
    try {
      await run(item.id);
    } catch (_) {
      failed = true;
    }
  }
  if (failed && context.mounted) {
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: Text(
          context.tr(
            '部分任务操作失败，请重试',
            'Could not update every download. Try again.',
          ),
        ),
      ),
    );
  }
}

String _failureReason(BuildContext context, DownloadTaskRecord task) {
  final message = task.errorMessage.trim();
  // Exceptions can contain a signed media URL or a local path. Only show
  // known user-facing reasons, including records saved by older versions.
  return switch (message) {
    '' => '',
    '应用退出导致中断，可点击重试' => context.tr(
      message,
      'Interrupted when Shiori closed. Retry to resume.',
    ),
    '本地播放列表已丢失，可点击重试' => context.tr(
      message,
      'Playlist missing. Retry to restore it.',
    ),
    '该集暂无可缓存的原生 HLS 直连流' || 'No source available' => context.tr(
      '该集暂无可缓存的原生 HLS 直连流',
      'No downloadable stream for this episode.',
    ),
    '无法拉取该集的 HLS 播放列表' => context.tr(message, 'Could not load the playlist.'),
    'HLS 列表未包含视频分片' => context.tr(
      message,
      'The playlist contains no video segments.',
    ),
    'Invalid HLS playlist' => context.tr('HLS 播放列表无效', 'Invalid HLS playlist.'),
    _
        when message.contains('离线缓存根目录不能是链接') ||
            message.contains('离线缓存路径不是普通目录') =>
      context.tr('离线缓存目录不可用', 'Download folder unavailable.'),
    _
        when message.startsWith('FileSystemException') ||
            message.startsWith('PathAccessException') =>
      context.tr('请检查存储空间和访问权限', 'Check storage space and permissions.'),
    _
        when message.startsWith('DioException') ||
            message.startsWith('SocketException') ||
            message.startsWith('Download failed:') =>
      context.tr(
        '无法从播放源下载，请稍后重试',
        'Could not download from this source. Try again later.',
      ),
    _ => context.tr('请稍后重试', 'Try again later.'),
  };
}

String downloadStatusLine(BuildContext context, DownloadTaskRecord task) {
  switch (task.status) {
    case DownloadStatus.queued:
      return context.tr('排队中', 'Queued');
    case DownloadStatus.resolving:
      return context.tr('解析播放源…', 'Finding stream…');
    case DownloadStatus.downloading:
    case DownloadStatus.paused:
      final label = task.isPaused
          ? context.tr('已暂停', 'Paused')
          : context.tr('下载中', 'Downloading');
      final pct = (downloadFraction(task) * 100).round();
      final segments = task.totalSegments > 0
          ? ' (${task.downloadedSegments}/${task.totalSegments})'
          : '';
      return '$label · $pct%$segments';
    case DownloadStatus.completed:
      return '${context.tr('已缓存', 'Downloaded')} · ${task.formattedSize}';
    case DownloadStatus.failed:
      final reason = _failureReason(context, task);
      final failed = context.tr('下载失败', 'Download failed');
      return '$failed${reason.isEmpty ? '' : ' · $reason'}';
    case DownloadStatus.canceled:
      return context.tr('已取消', 'Canceled');
  }
}
