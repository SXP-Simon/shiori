import 'package:flutter/material.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/l10n/app_language.dart';

/// Use the server's native score instead of trying to infer smileys or
/// stars from its lossy decimal conversion.
enum AniListScoreScale {
  points('POINT_100', 100),
  integer('POINT_10', 10),
  decimal('POINT_10_DECIMAL', 10),
  stars('POINT_5', 5),
  faces('POINT_3', 3),
  normalized(null, 10);

  const AniListScoreScale(this.format, this.max);
  final String? format;
  final double max;

  static AniListScoreScale resolve(String? format) => values.firstWhere(
    (scale) => scale.format == format,
    orElse: () => normalized,
  );

  bool get fractional => this == decimal || this == normalized;
  bool get supportsBreakdown => this == points || this == decimal;

  double snap(double value) {
    final bounded = value.clamp(0, max);
    return fractional ? (bounded * 10).round() / 10 : bounded.roundToDouble();
  }

  String label(BuildContext context, double score) {
    if (score <= 0) return context.tr('未评分', 'Unrated');
    if (this == faces) {
      return switch (score.round()) {
        1 => context.tr('不喜欢', 'Disliked'),
        2 => context.tr('一般', 'Neutral'),
        _ => context.tr('喜欢', 'Liked'),
      };
    }
    return '${score.toStringAsFixed(fractional ? 1 : 0)} / ${max.toInt()}';
  }
}

class AniListTrackingScore extends StatelessWidget {
  const AniListTrackingScore({
    super.key,
    required this.scale,
    required this.title,
    required this.value,
    required this.onChanged,
  });

  final AniListScoreScale scale;
  final String title;
  final double value;
  final ValueChanged<double>? onChanged;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = context.nouveau.scheme;
    final rating = scale.snap(value);
    final stars = scale == AniListScoreScale.stars;
    final faces = scale == AniListScoreScale.faces;
    const moods = [
      Icons.sentiment_dissatisfied_rounded,
      Icons.sentiment_neutral_rounded,
      Icons.sentiment_satisfied_alt_rounded,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 8,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(title, style: text.labelLarge),
            Text(
              scale.label(context, rating),
              style: text.labelMedium?.copyWith(color: scheme.primary),
            ),
          ],
        ),
        if (stars || faces)
          Wrap(
            alignment: WrapAlignment.center,
            children: [
              for (var i = 1; i <= scale.max.toInt(); i++)
                NouveauIconButton(
                  tooltip: stars
                      ? (context.isChinese
                            ? '$i 星'
                            : '$i ${i == 1 ? "star" : "stars"}')
                      : scale.label(context, i.toDouble()),
                  selected: rating == i,
                  size: NouveauControlSize.compact,
                  color: (stars ? rating >= i : rating == i)
                      ? scheme.primary
                      : scheme.outline,
                  icon: Icon(
                    faces
                        ? moods[i - 1]
                        : rating >= i
                        ? Icons.star_rounded
                        : Icons.star_border_rounded,
                  ),
                  onPressed: onChanged == null
                      ? null
                      : () => onChanged!(i.toDouble()),
                ),
              NouveauIconButton(
                tooltip: context.tr('清除评分', 'Clear score'),
                size: NouveauControlSize.compact,
                icon: const Icon(Icons.close_rounded, size: 17),
                onPressed: onChanged != null && rating > 0
                    ? () => onChanged!(0)
                    : null,
              ),
            ],
          )
        else
          Semantics(
            label: title,
            child: NouveauSlider(
              value: rating,
              max: scale.max,
              divisions: scale.fractional ? 100 : scale.max.toInt(),
              semanticFormatterCallback: (value) =>
                  scale.label(context, scale.snap(value)),
              onChanged: onChanged == null
                  ? null
                  : (value) => onChanged!(scale.snap(value)),
            ),
          ),
      ],
    );
  }
}
