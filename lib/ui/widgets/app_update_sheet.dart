import 'package:flutter/material.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/core/share/shiori_share.dart';
import 'package:shiori/services/updates/update_controller.dart';
import 'package:shiori/services/updates/update_notes.dart';
import 'package:shiori/ui/widgets/app_update_card.dart';

/// Shows Shiori's botanical glass update bottom sheet with summarized & full
/// changelog, inline verified download progress, and ignore/later controls.
Future<void> showAppUpdateSheet(
  BuildContext context,
  UpdateController controller,
) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _AppUpdateSheet(controller: controller),
  );
}

class _AppUpdateSheet extends StatefulWidget {
  const _AppUpdateSheet({required this.controller});

  final UpdateController controller;

  @override
  State<_AppUpdateSheet> createState() => _AppUpdateSheetState();
}

class _AppUpdateSheetState extends State<_AppUpdateSheet> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final c = widget.controller;
        final release = c.release;
        final palette = context.nouveau;
        final scheme = palette.scheme;
        final textTheme = Theme.of(context).textTheme;

        if (release == null) {
          return const SizedBox.shrink();
        }

        final currentVer = c.installed?.version ?? '';
        final highlights = summarizeReleaseNotes(release.notes);
        final fullNotes = formatFullReleaseNotes(release.notes);
        final dateStr = formatReleaseDate(release.publishedAt);
        final problemText = updateProblemLabel(c.problem);
        final pkg = c.installed != null
            ? release.packageFor(c.installed!.target)
            : null;

        return NouveauGlassBottomSheet(
          key: const ValueKey('shiori-update-sheet'),
          title: release.isPrerelease ? '发现预发布新版本' : '发现新版本',
          titleIcon: Icons.system_update_rounded,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  NouveauFactPill(
                    label: currentVer.isNotEmpty
                        ? 'v$currentVer → ${release.tagName}'
                        : release.tagName,
                  ),
                  if (dateStr.isNotEmpty) NouveauFactPill(label: dateStr),
                  if (pkg != null && pkg.size > 0)
                    NouveauFactPill(
                      label: '${(pkg.size / (1024 * 1024)).toStringAsFixed(1)} MB',
                    ),
                ],
              ),
              const SizedBox(height: 14),
              Container(
                width: double.infinity,
                constraints: const BoxConstraints(maxHeight: 240),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainer,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: palette.goldStroke, width: 0.8),
                ),
                child: SingleChildScrollView(
                  physics: const BouncingScrollPhysics(),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (_expanded || highlights.isEmpty)
                        Text(
                          fullNotes.isNotEmpty ? fullNotes : '暂无详细更新日志。',
                          style: textTheme.bodySmall?.copyWith(
                            color: scheme.onSurface,
                            height: 1.5,
                          ),
                        )
                      else
                        for (final item in highlights)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 7),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '•  ',
                                  style: textTheme.bodySmall?.copyWith(
                                    color: scheme.primary,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                Expanded(
                                  child: Text(
                                    item,
                                    style: textTheme.bodySmall?.copyWith(
                                      color: scheme.onSurface,
                                      height: 1.44,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                children: [
                  if (fullNotes.isNotEmpty && highlights.isNotEmpty)
                    TextButton(
                      onPressed: () => setState(() => _expanded = !_expanded),
                      child: Text(_expanded ? '查看精简亮点' : '查看完整更新日志'),
                    ),
                  TextButton.icon(
                    onPressed: () =>
                        ShioriShare.openExternalUrl(release.page.toString()),
                    icon: const Icon(Icons.open_in_new_rounded, size: 16),
                    label: const Text('发布页'),
                  ),
                ],
              ),
              if (c.phase == UpdatePhase.downloading) ...[
                const SizedBox(height: 6),
                ClipRRect(
                  borderRadius: BorderRadius.circular(999),
                  child: LinearProgressIndicator(
                    value: c.downloadProgress,
                    minHeight: 5,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  formatDownloadProgress(c.received, c.total),
                  style: textTheme.labelSmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
              if (problemText != null) ...[
                const SizedBox(height: 6),
                Text(
                  problemText,
                  style: textTheme.labelSmall?.copyWith(color: scheme.error),
                ),
              ],
              const SizedBox(height: 12),
              if (c.phase == UpdatePhase.downloading)
                SizedBox(
                  width: double.infinity,
                  child: NouveauVineButton(
                    secondary: true,
                    icon: Icons.close_rounded,
                    label: '取消下载',
                    onPressed: c.cancel,
                  ),
                )
              else
                Wrap(
                  alignment: WrapAlignment.end,
                  runSpacing: 6,
                  spacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    TextButton(
                      key: const ValueKey('update-sheet-ignore'),
                      onPressed: () async {
                        await c.ignoreCurrentRelease();
                        if (context.mounted) Navigator.of(context).pop();
                      },
                      child: Text(
                        '忽略此版',
                        style: TextStyle(color: scheme.onSurfaceVariant),
                      ),
                    ),
                    TextButton(
                      key: const ValueKey('update-sheet-later'),
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text('稍后'),
                    ),
                    if (c.phase == UpdatePhase.ready)
                      NouveauVineButton(
                        key: const ValueKey('update-sheet-install'),
                        icon: Icons.install_mobile_rounded,
                        label: c.opening ? '打开中…' : c.installed?.target.os == 'android'
                            ? '立即安装'
                            : '打开安装包',
                        onPressed: c.opening ? null : c.open,
                      )
                    else if (c.canDownload)
                      NouveauVineButton(
                        key: const ValueKey('update-sheet-now'),
                        icon: Icons.download_rounded,
                        label: '立即更新',
                        onPressed: () => c.downloadAndOpen(),
                      )
                    else
                      NouveauVineButton(
                        icon: Icons.open_in_new_rounded,
                        label: '前往下载',
                        onPressed: () => ShioriShare.openExternalUrl(
                          release.page.toString(),
                        ),
                      ),
                  ],
                ),
            ],
          ),
        );
      },
    );
  }
}
