import 'package:flutter/material.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/l10n/app_language.dart';

/// The library opens in the background. A failed restore can be retried here.
class StartupScreen extends StatelessWidget {
  const StartupScreen({super.key, this.onRetry});

  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) => ShioriLaunchScreen(
    semanticLabel: context.tr('正在打开 Shiori', 'Opening Shiori'),
    failure: onRetry == null
        ? null
        : NouveauCrestEmptyState(
            bottomPadding: 0,
            title: context.tr('暂时无法读取本地数据', 'Could not open your library'),
            subtitle: context.tr(
              '请解锁设备后重试。',
              'Unlock your device and try again.',
            ),
            mascotMood: NouveauMascotMood.oops,
            actionIcon: Icons.refresh_rounded,
            actionLabel: context.tr('重试', 'Retry'),
            onAction: onRetry,
          ),
  );
}
