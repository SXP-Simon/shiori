import 'package:flutter/material.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori_ui/shiori_ui.dart';

/// Shared vertical relation graph screen displaying multi-season entries with
/// the current entry highlighted along a connected timeline spine.
class RelationTimelineScreen extends StatelessWidget {
  const RelationTimelineScreen({
    super.key,
    required this.seriesTitle,
    required this.nodes,
    this.subtitle,
  });

  final String seriesTitle;
  final List<NouveauRelationTimelineNode> nodes;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final hPad = width > 900 ? (width - 760) / 2 : 16.0;
    final textTheme = Theme.of(context).textTheme;
    final scheme = context.nouveau.scheme;
    final resolvedSubtitle =
        subtitle ??
        context.tr('主线 ${nodes.length} 部', '${nodes.length} entries');

    return NouveauPage(
      appBar: NouveauAppBar(
        title: Text(context.tr('系列关系图', 'Series timeline')),
      ),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: EdgeInsets.fromLTRB(
            hPad,
            12,
            hPad,
            MediaQuery.paddingOf(context).bottom + 32,
          ),
          children: [
            Text(seriesTitle, style: textTheme.headlineSmall),
            const SizedBox(height: 4),
            Text(
              resolvedSubtitle,
              style: textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 20),
            NouveauRelationTimeline(nodes: nodes),
          ],
        ),
      ),
    );
  }
}

/// Formats a compact count in Chinese (`2.8万`, `2千`) or English (`28k`).
String formatCompactStat(BuildContext context, int value) {
  if (value <= 0) return '0';
  if (context.isChinese) {
    if (value >= 10000) {
      final w = value / 10000;
      return w >= 10 ? '${w.round()} 万' : '${w.toStringAsFixed(1)} 万';
    }
    if (value >= 1000) {
      return '${(value / 1000).round()} 千';
    }
    return '$value';
  }
  if (value >= 1000000) {
    return '${(value / 1000000).toStringAsFixed(1)}m';
  }
  if (value >= 1000) {
    final k = value / 1000;
    return k >= 10 ? '${k.round()}k' : '${k.toStringAsFixed(1)}k';
  }
  return '$value';
}

/// Formats a `YYYY-MM-DD` or `YYYY-MM` date into `2023 年 4 月` / `Apr 2023`.
String formatAirDateLabel(BuildContext context, String raw) {
  final s = raw.trim();
  if (s.isEmpty) return '';
  final m = RegExp(r'(\d{4})(?:[-/.]|年)\s*(\d{1,2})').firstMatch(s);
  if (m != null) {
    final y = m.group(1)!;
    final mo = int.tryParse(m.group(2)!) ?? 0;
    if (mo >= 1 && mo <= 12) {
      if (context.isChinese) return '$y 年 $mo 月';
      const months = [
        'Jan',
        'Feb',
        'Mar',
        'Apr',
        'May',
        'Jun',
        'Jul',
        'Aug',
        'Sep',
        'Oct',
        'Nov',
        'Dec',
      ];
      return '${months[mo - 1]} $y';
    }
  }
  return s.length >= 4 ? s.substring(0, 4) : s;
}
