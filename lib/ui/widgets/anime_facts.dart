import 'package:flutter/material.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/models/anime_models.dart';

/// Only localise known source formats. Keep titles, URLs and source values
/// unchanged for searching, matching seasons and sharing links.
extension SourceFactLabels on AnimeDetail {
  String get seasonLabel {
    final match = RegExp(
      r'^(winter|spring|summer|fall|autumn)\s+(\d{4})$',
      caseSensitive: false,
    ).firstMatch(season.trim());
    if (match == null) return season.trim();
    final quarter = match[1]!.toUpperCase();
    return '${match[2]} ${aniListLabel(quarter == 'AUTUMN' ? 'FALL' : quarter)}';
  }

  String get statusLabel => switch (status.trim().toLowerCase()) {
    'airing' || 'ongoing' => '更新中',
    'complete' || 'completed' || 'finished' => '已完结',
    'upcoming' => '未开播',
    _ => status.trim(),
  };

  String get typeLabel => switch (type.trim().toUpperCase()) {
    'SERIES' => '系列动画',
    'TV' ||
    'MOVIE' ||
    'SPECIAL' ||
    'MUSIC' ||
    'OVA' ||
    'ONA' => aniListLabel(type.trim().toUpperCase()),
    _ => type.trim(),
  };

  String get airedLabel {
    const months = [
      'jan',
      'feb',
      'mar',
      'apr',
      'may',
      'jun',
      'jul',
      'aug',
      'sep',
      'oct',
      'nov',
      'dec',
    ];
    final date = RegExp(
      r'^(\d{1,2})\s+([a-z]{3})\s+(\d{4})(?:,\s*still airing)?$',
      caseSensitive: false,
    ).firstMatch(aired.trim());
    if (date == null) return aired.trim();
    final month = months.indexOf(date[2]!.toLowerCase()) + 1;
    if (month == 0) return aired.trim();
    return '${date[3]} 年 $month 月 ${int.parse(date[1]!)} 日';
  }

  String durationLabel(AniListMediaInfo? media) {
    final value = duration.trim();
    if (value.isEmpty) {
      return media?.duration == null ? '' : '${media!.duration} 分钟';
    }
    final minutes = RegExp(
      r'^(\d+)\s*min(?:utes?)?\.?(?:\s+(?:each|per ep\.?))?$',
      caseSensitive: false,
    ).firstMatch(value);
    return minutes == null ? value : '${minutes[1]} 分钟';
  }

  String episodesLabel(AniListMediaInfo? media) {
    final count = episodesCount.trim();
    final partial = RegExp(
      r'^(\d+)\s+so far$',
      caseSensitive: false,
    ).firstMatch(count);
    if (partial != null) return '更新至 ${partial[1]} 集';
    if (count.isNotEmpty) {
      return RegExp(r'^\d+$').hasMatch(count) ? '$count 集' : count;
    }
    if (episodes.isNotEmpty) return '${episodes.length} 集';
    return media?.episodes == null ? '' : '${media!.episodes} 集';
  }
}

class AnimeFactHighlights extends StatelessWidget {
  const AnimeFactHighlights(this.facts, {super.key});

  final List<({String label, String value})> facts;

  @override
  Widget build(BuildContext context) {
    if (facts.isEmpty) return const SizedBox.shrink();
    final palette = context.nouveau;
    final scheme = palette.scheme;
    final type = Theme.of(context).textTheme;
    final minWidth = MediaQuery.textScalerOf(context).scale(15) * 5.8 + 20;
    return LayoutBuilder(
      builder: (context, box) {
        const gap = 10.0;
        final columns = ((box.maxWidth + gap) / (minWidth + gap)).floor().clamp(
          1,
          facts.length,
        );
        final width = (box.maxWidth - gap * (columns - 1)) / columns;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (var i = 0; i < facts.length; i++)
              Container(
                width: i == facts.length - 1 && i % columns == 0
                    ? box.maxWidth
                    : width,
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 12,
                ),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainer,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: palette.accentStroke, width: .7),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      facts[i].label,
                      style: type.labelSmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      facts[i].value,
                      style: type.titleSmall?.copyWith(
                        color: scheme.onSurface,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }
}
