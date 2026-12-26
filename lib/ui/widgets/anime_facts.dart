import 'package:flutter/material.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/models/anime_models.dart';

/// Only localise known source formats. Keep titles, URLs and source values
/// unchanged for searching, matching seasons and sharing links.
extension SourceFactLabels on AnimeDetail {
  String seasonLabel(AppLanguage language) {
    final match = RegExp(
      r'^(winter|spring|summer|fall|autumn)\s+(\d{4})$',
      caseSensitive: false,
    ).firstMatch(season.trim());
    if (match == null) return season.trim();
    final quarter = match[1]!.toUpperCase();
    final seasonal = aniListLabel(
      quarter == 'AUTUMN' ? 'FALL' : quarter,
      chinese: language.isChinese,
    );
    return language.isChinese
        ? '${match[2]} $seasonal'
        : '$seasonal ${match[2]}';
  }

  String statusLabel(AppLanguage language) => switch (status
      .trim()
      .toLowerCase()) {
    'airing' || 'ongoing' => language.tr('更新中', 'Airing'),
    'complete' || 'completed' || 'finished' => language.tr('已完结', 'Finished'),
    'upcoming' => language.tr('未开播', 'Not yet aired'),
    _ => status.trim(),
  };

  String typeLabel(AppLanguage language) => switch (type.trim().toUpperCase()) {
    'SERIES' => language.tr('系列动画', 'TV series'),
    'TV' || 'MOVIE' || 'SPECIAL' || 'MUSIC' || 'OVA' || 'ONA' => aniListLabel(
      type.trim().toUpperCase(),
      chinese: language.isChinese,
    ),
    _ => type.trim(),
  };

  String airedLabel(AppLanguage language) {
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
    return (language.isChinese
        ? '${date[3]} 年 $month 月 ${int.parse(date[1]!)} 日'
        : '${date[2]} ${int.parse(date[1]!)}, ${date[3]}');
  }

  String durationLabel(AniListMediaInfo? media, AppLanguage language) {
    final value = duration.trim();
    if (value.isEmpty) {
      return media?.duration == null
          ? ''
          : (language.isChinese
                ? '${media!.duration} 分钟'
                : '${media!.duration} min');
    }
    final minutes = RegExp(
      r'^(\d+)\s*min(?:utes?)?\.?(?:\s+(?:each|per ep\.?))?$',
      caseSensitive: false,
    ).firstMatch(value);
    return minutes == null
        ? value
        : (language.isChinese ? '${minutes[1]} 分钟' : '${minutes[1]} min');
  }

  String episodesLabel(AniListMediaInfo? media, AppLanguage language) {
    final count = episodesCount.trim();
    final partial = RegExp(
      r'^(\d+)\s+so far$',
      caseSensitive: false,
    ).firstMatch(count);
    if (partial != null) {
      return (language.isChinese
          ? '更新至 ${partial[1]} 集'
          : 'Through episode ${partial[1]}');
    }
    if (count.isNotEmpty) {
      return RegExp(r'^\d+$').hasMatch(count)
          ? (language.isChinese
                ? '$count 集'
                : '$count ${count == '1' ? 'episode' : 'episodes'}')
          : count;
    }
    if (episodes.isNotEmpty) {
      return (language.isChinese
          ? '${episodes.length} 集'
          : '${episodes.length} ${episodes.length == 1 ? 'episode' : 'episodes'}');
    }
    return media?.episodes == null
        ? ''
        : (language.isChinese
              ? '${media!.episodes} 集'
              : '${media!.episodes} ${media.episodes == 1 ? 'episode' : 'episodes'}');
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
