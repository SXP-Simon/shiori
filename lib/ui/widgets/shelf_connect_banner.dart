import 'package:flutter/material.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/l10n/app_language.dart';

/// The signed-out shelf should leave room for the user's local entries.
class ShelfConnectBanner extends StatelessWidget {
  const ShelfConnectBanner({
    super.key,
    required this.service,
    required this.leading,
    required this.message,
    required this.onTap,
    this.title,
  });

  final String service;
  final Widget leading;
  final String? title;
  final String message;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) {
      // The logo, long copy and separate action need about 18 em in a row.
      final size = Theme.of(context).textTheme.bodyMedium?.fontSize ?? 14;
      final compact =
          bounds.maxWidth < MediaQuery.textScalerOf(context).scale(size) * 18;
      final action = context.tr('连接', 'Connect');
      return Semantics(
        button: true,
        child: NouveauNoticeBanner(
          leading: leading,
          title: compact ? null : title,
          message: compact ? '$action $service' : message,
          actionLabel: compact ? null : action,
          trailingIcon: Icons.chevron_right_rounded,
          actionTooltip: compact
              ? context.tr('跨设备同步追番', 'Sync your list across devices')
              : null,
          onTap: onTap,
        ),
      );
    },
  );
}
