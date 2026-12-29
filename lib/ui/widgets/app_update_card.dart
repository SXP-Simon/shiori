import 'package:flutter/material.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/core/share/shiori_share.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/services/updates/update_controller.dart';
import 'package:shiori/services/updates/update_model.dart';
import 'package:shiori/services/updates/update_notes.dart';
import 'package:shiori/ui/widgets/shiori_toast.dart';

/// Shiori-styled update status, changelog, and download widget for Settings
/// (inspired by Panache's `AppUpdateCard`).
class AppUpdateCard extends StatefulWidget {
  const AppUpdateCard({super.key, required this.controller});

  final UpdateController controller;

  @override
  State<AppUpdateCard> createState() => _AppUpdateCardState();
}

class _AppUpdateCardState extends State<AppUpdateCard> {
  bool _showFullNotes = false;

  Future<void> _check() async {
    final updates = widget.controller;
    await updates.check(automatic: false);
    if (!mounted || ModalRoute.of(context)?.isCurrent == false) return;
    // Available releases open their own sheet. Background checks stay quiet.
    if (updates.phase == UpdatePhase.current) {
      showSuccessToast(context, context.tr('当前已是最新版本', 'Shiori is up to date'));
    } else if (updates.phase == UpdatePhase.failed) {
      showErrorToast(
        context,
        context.tr(
          '检查更新失败，请稍后重试',
          'Could not check for updates. Try again later.',
        ),
      );
    }
  }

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
        final problemText = updateProblemLabel(
          context,
          c.problem,
          platform: c.installed?.target.os,
        );

        return PrismGroupedCard(
          header: PrismSectionHeader(
            title: context.tr('版本与更新', 'App updates'),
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
                      formatDownloadProgress(context, c.received, c.total),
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
                                context.tr(
                                  '更新日志 · ${release!.tagName}',
                                  'Release notes · ${release.tagName}',
                                ),
                                style: textTheme.labelMedium?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              if (fullNotes.isNotEmpty && highlights.isNotEmpty)
                                TextButton(
                                  style: TextButton.styleFrom(
                                    foregroundColor: palette.accentInk,
                                    backgroundColor: palette.accentFill,
                                    side: BorderSide(
                                      color: palette.accentStroke,
                                    ),
                                  ),
                                  onPressed: () => setState(
                                    () => _showFullNotes = !_showFullNotes,
                                  ),
                                  child: Text(
                                    _showFullNotes
                                        ? context.tr('收起详情', 'Show less')
                                        : context.tr('完整日志', 'Full notes'),
                                    textAlign: TextAlign.center,
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          if (_showFullNotes || highlights.isEmpty)
                            Text(
                              fullNotes.isNotEmpty
                                  ? fullNotes
                                  : context.tr(
                                      '暂无详细更新说明。',
                                      'No release notes available.',
                                    ),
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
                  if (c.phase == UpdatePhase.ready)
                    UpdatePackageLocation(controller: c),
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
                            ? context.tr('检查中…', 'Checking…')
                            : context.tr('检查更新', 'Check for updates'),
                        onTap: (c.busy || c.opening) ? null : _check,
                      ),
                      if (c.phase == UpdatePhase.downloading)
                        NouveauTheaterRoutePill(
                          icon: Icons.close_rounded,
                          iconColor: scheme.error,
                          label: context.tr('取消下载', 'Cancel download'),
                          onTap: c.cancel,
                        )
                      else if (c.phase == UpdatePhase.ready)
                        NouveauTheaterRoutePill(
                          key: const ValueKey('install-update-button'),
                          icon: Icons.system_update_rounded,
                          highlighted: true,
                          label: c.opening
                              ? context.tr('打开中…', 'Opening…')
                              : c.installed?.target.os == 'ios'
                              ? context.tr('导出 IPA', 'Export IPA')
                              : c.installed?.target.os == 'android'
                              ? context.tr('安装更新', 'Install update')
                              : context.tr('打开安装包', 'Open package'),
                          onTap: c.opening ? null : c.open,
                        )
                      else if (c.hasAvailableUpdate && c.canDownload)
                        NouveauTheaterRoutePill(
                          key: const ValueKey('download-update-button'),
                          icon: Icons.download_rounded,
                          highlighted: true,
                          label: c.installed?.target.os == 'ios'
                              ? context.tr('下载未签名 IPA', 'Download unsigned IPA')
                              : c.installed?.target.os == 'android'
                              ? context.tr('下载并安装', 'Download and install')
                              : context.tr('下载安装包', 'Download package'),
                          onTap: () => c.downloadAndOpen(),
                        ),
                      NouveauTheaterRoutePill(
                        icon: Icons.open_in_new_rounded,
                        iconColor: scheme.onSurfaceVariant,
                        label: context.tr('GitHub 发布页', 'GitHub releases'),
                        onTap: () => ShioriShare.openWithFeedback(
                          context,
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
              title: context.tr('启动时自动检查更新', 'Check for updates on launch'),
              subtitle: context.tr(
                '仅在首页空闲时轻提醒，不打断看番播放',
                'Update prompts appear on Home and never interrupt playback.',
              ),
              trailing: Switch.adaptive(
                value: c.autoCheck,
                onChanged: c.setAutoCheck,
              ),
            ),
            PrismListRow(
              leading: const PrismGlyphBadge(icon: Icons.science_outlined),
              title: context.tr('接收预发布版本 (Pre-release)', 'Include prereleases'),
              subtitle: context.tr(
                '提前体验新界面与实验特性',
                'Try new designs and experimental features early.',
              ),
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
      UpdatePhase.idle =>
        c.installed != null && c.installed!.version.isNotEmpty
            ? 'v${c.installed!.version}'
            : context.tr('未检查', 'Not checked'),
      UpdatePhase.checking => context.tr('检查中', 'Checking'),
      UpdatePhase.current => context.tr('已是最新', 'Up to date'),
      UpdatePhase.available =>
        c.release != null
            ? context.tr(
                '新版本 ${c.release!.tagName}',
                'New ${c.release!.tagName}',
              )
            : context.tr('有新版本', 'Update available'),
      UpdatePhase.downloading =>
        c.downloadProgress != null
            ? '${(c.downloadProgress! * 100).round()}%'
            : context.tr('下载中', 'Downloading'),
      UpdatePhase.ready => context.tr('待安装', 'Ready'),
      UpdatePhase.failed => context.tr('检查失败', 'Failed'),
    };
  }

  String _headline(UpdateController c) {
    final currentVer = c.installed?.version ?? '';
    return switch (c.phase) {
      UpdatePhase.idle =>
        currentVer.isNotEmpty
            ? context.tr('当前版本 v$currentVer', 'Installed version v$currentVer')
            : context.tr('应用更新', 'App updates'),
      UpdatePhase.checking => context.tr(
        '正在检查 GitHub Releases…',
        'Checking GitHub releases…',
      ),
      UpdatePhase.current =>
        currentVer.isNotEmpty
            ? context.tr(
                '已是最新版本 (v$currentVer)',
                'Shiori is up to date (v$currentVer)',
              )
            : context.tr('已是最新版本', 'Shiori is up to date'),
      UpdatePhase.available => context.tr(
        '发现新版本 ${c.release?.tagName ?? ''}',
        '${c.release?.tagName ?? ''} is available',
      ),
      UpdatePhase.downloading => context.tr(
        '正在下载 ${c.release?.tagName ?? ''}…',
        'Downloading ${c.release?.tagName ?? ''}…',
      ),
      UpdatePhase.ready => context.tr(
        '${c.release?.tagName ?? ''} 已通过 SHA-256 校验',
        'SHA-256 verified for ${c.release?.tagName ?? ''}',
      ),
      UpdatePhase.failed => context.tr(
        '更新检查或下载未完成',
        'Update check or download incomplete',
      ),
    };
  }

  String _subtitle(UpdateController c) {
    if (c.hasAvailableUpdate && c.release != null) {
      final date = formatReleaseDate(context, c.release!.publishedAt);
      final bytes = c.transferSize;
      final parts = <String>[
        if (c.installed != null && c.installed!.version.isNotEmpty)
          context.tr(
            '当前 v${c.installed!.version}',
            'Installed v${c.installed!.version}',
          ),
        if (date.isNotEmpty) date,
        if (bytes > 0) '${(bytes / 1000000).toStringAsFixed(1)} MB',
      ];
      return parts.join(' · ');
    }
    if (c.installed?.target.os == 'android') {
      return context.tr(
        '下载安装包后自动校验 SHA-256 并拉起系统安装器',
        'Shiori verifies the SHA-256 checksum before opening the installer.',
      );
    }
    if (c.installed?.target.os == 'ios') {
      return context.tr(
        '导出到“文件”后，需用自己的 Apple 账户签名并侧载。',
        'Save the IPA to Files, then sign and sideload with your Apple Account.',
      );
    }
    if (c.installed?.target.os == 'macos') {
      return context.tr(
        '按 Mac 处理器选择压缩包并校验，解压后替换应用。',
        'Shiori verifies the archive for your Mac. Unzip it to replace the app.',
      );
    }
    if (c.installed?.target.os == 'linux' &&
        c.installed?.target.arch == 'x64') {
      return context.tr(
        '下载并校验 x64 DEB 包，再用系统软件安装器打开。',
        'Shiori verifies the x64 DEB and opens it with your package installer.',
      );
    }
    if (c.installed?.target.os == 'windows') {
      return context.tr(
        '下载 Windows 压缩包并校验 SHA-256 后可直接解压替换',
        'After Shiori verifies the SHA-256 checksum, extract the Windows archive to replace your installation.',
      );
    }
    return context.tr(
      '可前往 GitHub 发布页查看可用下载',
      'Check GitHub releases for available downloads.',
    );
  }
}

/// Some Linux desktops have no handler for DEBs. Keep the verified
/// package accessible even if the system reports a successful hand-off.
class UpdatePackageLocation extends StatelessWidget {
  const UpdatePackageLocation({super.key, required this.controller});

  final UpdateController controller;

  @override
  Widget build(BuildContext context) {
    final path = controller.downloadedPath;
    final platform = controller.installed?.target.os;
    if (path == null ||
        path.isEmpty ||
        !const {'linux', 'macos', 'windows'}.contains(platform)) {
      return const SizedBox.shrink();
    }
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: SelectableText(
        path,
        textDirection: TextDirection.ltr,
        style: theme.textTheme.bodySmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

String? updateProblemLabel(
  BuildContext context,
  UpdateProblem? problem, {
  String? platform,
}) => switch (problem) {
  null => null,
  UpdateProblem.network => context.tr(
    '网络连接失败，请稍后重试',
    'Check your network connection and try again.',
  ),
  UpdateProblem.rateLimited => context.tr(
    'GitHub API 请求频率受限，请稍后再试',
    'GitHub rate limit reached. Try again later.',
  ),
  UpdateProblem.invalidResponse => context.tr(
    '发布信息格式异常，请前往 GitHub 发布页查看',
    'Could not read release details. Check the GitHub release page.',
  ),
  UpdateProblem.unknownVersion => context.tr(
    '未能读取当前应用版本号',
    'Could not read the installed version.',
  ),
  UpdateProblem.unsupportedPlatform => context.tr(
    '当前平台暂不支持应用内自动下载',
    'In-app downloads are unavailable on this platform.',
  ),
  UpdateProblem.missingAsset => context.tr(
    '该版本暂未包含适用于本机的安装包',
    'This release has no package for your device.',
  ),
  UpdateProblem.verification => context.tr(
    '安装包 SHA-256 校验未通过，已中止安装',
    'The SHA-256 checksum did not match. Installation stopped.',
  ),
  UpdateProblem.cancelled => context.tr('已取消下载', 'Download canceled.'),
  UpdateProblem.storage => context.tr(
    '本地存储写入失败，请检查可用空间',
    'Could not save the update. Check the available storage.',
  ),
  UpdateProblem.openFailed => switch (platform) {
    'android' => context.tr(
      '无法打开安装程序，请检查是否允许 Shiori 安装未知应用',
      'Could not open the installer. Check whether Shiori can install apps.',
    ),
    'ios' => context.tr(
      '无法导出 IPA，请重试并选择「文件」中的可写目录',
      'Could not export the IPA. Try saving it to another folder in Files.',
    ),
    'linux' => context.tr(
      '无法打开软件包安装器。请在终端输入 sudo apt install，添一个空格后粘贴下方的 DEB 完整路径。',
      'Could not open the installer. Run sudo apt install with the full DEB path below.',
    ),
    _ => context.tr(
      '无法自动打开压缩包，请手动解压下方文件',
      'Could not open the archive. Extract the file below manually.',
    ),
  },
};

String formatDownloadProgress(BuildContext context, int received, int total) {
  final gotMb = (received / 1000000).toStringAsFixed(1);
  if (total <= 0) {
    return context.tr('已下载 $gotMb MB', '$gotMb MB downloaded');
  }
  final totalMb = (total / 1000000).toStringAsFixed(1);
  final pct = ((received / total) * 100).clamp(0, 100).round();
  return '$gotMb / $totalMb MB ($pct%)';
}

String formatReleaseDate(BuildContext context, DateTime? dt) => dt == null
    ? ''
    : MaterialLocalizations.of(context).formatShortDate(dt.toLocal());
