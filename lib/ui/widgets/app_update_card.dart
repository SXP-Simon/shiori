import 'package:flutter/material.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/core/share/shiori_share.dart';
import 'package:shiori/services/updates/update_controller.dart';
import 'package:shiori/services/updates/update_model.dart';
import 'package:shiori/services/updates/update_notes.dart';

/// Shiori-styled update status, changelog, and download widget for Settings
/// (inspired by Panache's `AppUpdateCard`).
class AppUpdateCard extends StatefulWidget {
  const AppUpdateCard({
    super.key,
    required this.controller,
  });

  final UpdateController controller;

  @override
  State<AppUpdateCard> createState() => _AppUpdateCardState();
}

class _AppUpdateCardState extends State<AppUpdateCard> {
  bool _showFullNotes = false;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final c = widget.controller;
        final palette = context.nouveau;
        final scheme = palette.scheme;
        final textTheme = Theme.of(context).textTheme;
        final release = c.release;
        final highlights = release != null
            ? summarizeReleaseNotes(release.notes)
            : const <String>[];
        final fullNotes = release != null
            ? formatFullReleaseNotes(release.notes)
            : '';
        final problemText = updateProblemLabel(c.problem);

        return PrismGroupedCard(
          header: PrismSectionHeader(
            title: '版本与更新',
            icon: Icons.system_update_rounded,
            iconColor: scheme.primary,
            badge: _statusBadge(c),
          ),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _headline(c),
                              style: textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              _subtitle(c),
                              style: textTheme.bodySmall?.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (c.phase == UpdatePhase.checking)
                        const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                    ],
                  ),
                  if (c.phase == UpdatePhase.downloading) ...[
                    const SizedBox(height: 12),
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
                  if (c.hasAvailableUpdate &&
                      (highlights.isNotEmpty || fullNotes.isNotEmpty)) ...[
                    const SizedBox(height: 12),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: scheme.surfaceContainer,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: palette.goldStroke,
                          width: 0.8,
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Wrap(
                            alignment: WrapAlignment.spaceBetween,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            spacing: 8,
                            runSpacing: 6,
                            children: [
                              Text(
                                '更新日志 · ${release!.tagName}',
                                style: textTheme.labelMedium?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              if (fullNotes.isNotEmpty && highlights.isNotEmpty)
                                NouveauSectionLinkPill(
                                  label: _showFullNotes ? '收起详情' : '完整日志',
                                  onTap: () => setState(
                                    () => _showFullNotes = !_showFullNotes,
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          if (_showFullNotes || highlights.isEmpty)
                            Text(
                              fullNotes.isNotEmpty ? fullNotes : '暂无详细更新说明。',
                              style: textTheme.bodySmall?.copyWith(
                                color: scheme.onSurface,
                                height: 1.48,
                              ),
                            )
                          else
                            for (final item in highlights)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 5),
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
                                          height: 1.42,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                        ],
                      ),
                    ),
                  ],
                  if (problemText != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      problemText,
                      style: textTheme.labelSmall?.copyWith(
                        color: scheme.error,
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      NouveauTheaterRoutePill(
                        key: const ValueKey('check-updates-button'),
                        icon: Icons.refresh_rounded,
                        iconColor: scheme.primary,
                        label: c.phase == UpdatePhase.checking
                            ? '检查中…'
                            : '检查更新',
                        onTap: (c.busy || c.opening)
                            ? null
                            : () => c.check(automatic: false),
                      ),
                      if (c.phase == UpdatePhase.downloading)
                        NouveauTheaterRoutePill(
                          icon: Icons.close_rounded,
                          iconColor: scheme.error,
                          label: '取消下载',
                          onTap: c.cancel,
                        )
                      else if (c.phase == UpdatePhase.ready)
                        NouveauTheaterRoutePill(
                          key: const ValueKey('install-update-button'),
                          icon: Icons.system_update_rounded,
                          highlighted: true,
                          label: c.opening ? '打开中…' : c.installed?.target.os == 'android'
                              ? '安装更新'
                              : '打开安装包',
                          onTap: c.opening ? null : c.open,
                        )
                      else if (c.hasAvailableUpdate && c.canDownload)
                        NouveauTheaterRoutePill(
                          key: const ValueKey('download-update-button'),
                          icon: Icons.download_rounded,
                          highlighted: true,
                          label: c.installed?.target.os == 'android'
                              ? '下载并安装'
                              : '下载安装包',
                          onTap: () => c.downloadAndOpen(),
                        ),
                      NouveauTheaterRoutePill(
                        icon: Icons.open_in_new_rounded,
                        iconColor: scheme.onSurfaceVariant,
                        label: 'GitHub 发布页',
                        onTap: () => ShioriShare.openExternalUrl(
                          (c.release?.page ?? shioriReleasesPage).toString(),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            PrismListRow(
              leading: const PrismGlyphBadge(icon: Icons.schedule_send_rounded),
              title: '启动时自动检查更新',
              subtitle: '仅在首页空闲时轻提醒，不打断看番播放',
              trailing: Switch.adaptive(
                value: c.autoCheck,
                onChanged: c.setAutoCheck,
              ),
            ),
            PrismListRow(
              leading: const PrismGlyphBadge(icon: Icons.science_outlined),
              title: '接收预发布版本 (Pre-release)',
              subtitle: '提前体验新界面与实验特性',
              trailing: Switch.adaptive(
                value: c.includePrerelease,
                onChanged: (v) async {
                  await c.setIncludePrerelease(v);
                },
              ),
            ),
          ],
        );
      },
    );
  }

  String _statusBadge(UpdateController c) {
    return switch (c.phase) {
      UpdatePhase.idle => c.installed != null && c.installed!.version.isNotEmpty
          ? 'v${c.installed!.version}'
          : '未检查',
      UpdatePhase.checking => '检查中',
      UpdatePhase.current => '已是最新',
      UpdatePhase.available =>
        c.release != null ? '新版本 ${c.release!.tagName}' : '有新版本',
      UpdatePhase.downloading => c.downloadProgress != null
          ? '${(c.downloadProgress! * 100).round()}%'
          : '下载中',
      UpdatePhase.ready => '待安装',
      UpdatePhase.failed => '检查失败',
    };
  }

  String _headline(UpdateController c) {
    final currentVer = c.installed?.version ?? '';
    return switch (c.phase) {
      UpdatePhase.idle =>
        currentVer.isNotEmpty ? '当前版本 v$currentVer' : '应用更新',
      UpdatePhase.checking => '正在检查 GitHub Releases…',
      UpdatePhase.current =>
        currentVer.isNotEmpty ? '已是最新版本 (v$currentVer)' : '已是最新版本',
      UpdatePhase.available =>
        '发现新版本 ${c.release?.tagName ?? ''}',
      UpdatePhase.downloading =>
        '正在下载 ${c.release?.tagName ?? ''}…',
      UpdatePhase.ready =>
        '${c.release?.tagName ?? ''} 已通过 SHA-256 校验',
      UpdatePhase.failed => '更新检查或下载未完成',
    };
  }

  String _subtitle(UpdateController c) {
    if (c.hasAvailableUpdate && c.release != null) {
      final date = formatReleaseDate(c.release!.publishedAt);
      final target = c.installed?.target;
      final pkg = target != null ? c.release!.packageFor(target) : null;
      final parts = <String>[
        if (c.installed != null && c.installed!.version.isNotEmpty)
          '当前 v${c.installed!.version}',
        if (date.isNotEmpty) date,
        if (pkg != null && pkg.size > 0)
          '${(pkg.size / (1024 * 1024)).toStringAsFixed(1)} MB',
      ];
      return parts.join(' · ');
    }
    if (c.installed?.target.os == 'android') {
      return '下载安装包后自动校验 SHA-256 并拉起系统安装器';
    }
    return '下载 Windows 压缩包并校验 SHA-256 后可直接解压替换';
  }
}

String? updateProblemLabel(UpdateProblem? problem) => switch (problem) {
      null => null,
      UpdateProblem.network => '网络连接失败，请稍后重试',
      UpdateProblem.rateLimited => 'GitHub API 请求频率受限，请稍后再试',
      UpdateProblem.invalidResponse => '发布信息格式异常，请前往 GitHub 发布页查看',
      UpdateProblem.unknownVersion => '未能读取当前应用版本号',
      UpdateProblem.unsupportedPlatform => '当前平台暂不支持应用内自动下载',
      UpdateProblem.missingAsset => '该版本暂未包含适用于本机的安装包',
      UpdateProblem.verification => '安装包 SHA-256 校验未通过，已中止安装',
      UpdateProblem.cancelled => '已取消下载',
      UpdateProblem.storage => '本地存储写入失败，请检查可用空间',
      UpdateProblem.openFailed => '无法拉起安装程序，请确认安装未知应用权限',
    };

String formatDownloadProgress(int received, int total) {
  final gotMb = (received / (1024 * 1024)).toStringAsFixed(1);
  if (total <= 0) return '已下载 $gotMb MB';
  final totalMb = (total / (1024 * 1024)).toStringAsFixed(1);
  final pct = ((received / total) * 100).clamp(0, 100).round();
  return '$gotMb / $totalMb MB ($pct%)';
}

String formatReleaseDate(DateTime? dt) {
  if (dt == null) return '';
  final local = dt.toLocal();
  final m = local.month.toString().padLeft(2, '0');
  final d = local.day.toString().padLeft(2, '0');
  return '${local.year}-$m-$d';
}
