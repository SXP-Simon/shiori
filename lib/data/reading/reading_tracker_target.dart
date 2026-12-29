import 'package:shiori/data/reading/reading_title.dart';

/// Inferred volume and/or chapter number parsed conservatively from metadata
/// or archive labels. Ambiguous bare numbers in prose titles are ignored.
class InferredReadingUnit {
  const InferredReadingUnit({this.volume, this.chapter});

  final int? volume;
  final int? chapter;

  bool get isEmpty => volume == null && chapter == null;
}

/// Conservatively infers reading volume/chapter numbers from structured
/// metadata (`seriesIndex`, `numberLabel`) and unambiguous filename/title markers.
InferredReadingUnit inferReadingUnit({
  String? title,
  String? filename,
  String? numberLabel,
  double? seriesIndex,
}) {
  int? volume;
  int? chapter;

  if (seriesIndex != null &&
      seriesIndex.isFinite &&
      seriesIndex >= 1 &&
      seriesIndex == seriesIndex.roundToDouble()) {
    final v = seriesIndex.toInt();
    if (v <= 0x7fffffff) volume = v;
  }

  if (volume == null && numberLabel != null) {
    final cleaned = numberLabel.trim();
    if (RegExp(r'^\d{1,6}$').hasMatch(cleaned)) {
      final parsed = int.tryParse(cleaned);
      if (parsed != null && parsed >= 1) volume = parsed;
    }
  }

  final sources = [
    if (title != null && title.trim().isNotEmpty) title.trim(),
    if (filename != null && filename.trim().isNotEmpty) filename.trim(),
  ];

  final volPatterns = [
    RegExp(r'第\s*0*(\d{1,5})\s*[卷册]'),
    RegExp(
      r'(?:^|[^A-Za-z0-9])(?:vol(?:ume)?\.?\s*|v)0*(\d{1,5})(?=$|[^A-Za-z0-9])',
      caseSensitive: false,
    ),
  ];
  final chPatterns = [
    RegExp(r'第\s*0*(\d{1,5})\s*[话章回]'),
    RegExp(
      r'(?:^|[^A-Za-z0-9])(?:ch(?:apter)?\.?\s*|c)0*(\d{1,5})(?=$|[^A-Za-z0-9])',
      caseSensitive: false,
    ),
  ];

  for (final text in sources) {
    if (volume == null) {
      for (final pattern in volPatterns) {
        final match = pattern.firstMatch(text);
        if (match != null) {
          final parsed = int.tryParse(match.group(1)!);
          if (parsed != null && parsed >= 1) {
            volume = parsed;
            break;
          }
        }
      }
    }
    if (chapter == null) {
      for (final pattern in chPatterns) {
        final match = pattern.firstMatch(text);
        if (match != null) {
          final parsed = int.tryParse(match.group(1)!);
          if (parsed != null && parsed >= 1) {
            chapter = parsed;
            break;
          }
        }
      }
    }
  }

  return InferredReadingUnit(volume: volume, chapter: chapter);
}

/// Immutable target linking an in-app reading session back to Bangumi and/or
/// AniList so the user can explicitly confirm progress write-back.
class ReadingTrackerTarget {
  const ReadingTrackerTarget({
    required this.title,
    this.suggestedVolume,
    this.suggestedChapter,
    this.sourceLabel = '',
  });

  final ReadingTitle title;
  final int? suggestedVolume;
  final int? suggestedChapter;
  final String sourceLabel;

  bool get hasTrackableId =>
      (title.bangumiId ?? 0) > 0 || (title.aniListId ?? 0) > 0;

  bool get hasBangumi => (title.bangumiId ?? 0) > 0;
  bool get hasAniList => (title.aniListId ?? 0) > 0;

  /// Returns a refined target preserving catalog IDs and filling inferred units.
  ReadingTrackerTarget refine({
    int? volume,
    int? chapter,
    String? sourceLabel,
  }) => ReadingTrackerTarget(
    title: title,
    suggestedVolume: volume ?? suggestedVolume,
    suggestedChapter: chapter ?? suggestedChapter,
    sourceLabel: sourceLabel != null && sourceLabel.trim().isNotEmpty
        ? sourceLabel.trim()
        : this.sourceLabel,
  );

  /// Refines using title/filename/metadata inference only where missing.
  ReadingTrackerTarget inferFrom({
    String? titleText,
    String? filename,
    String? numberLabel,
    double? seriesIndex,
    String? sourceLabel,
  }) {
    final unit = inferReadingUnit(
      title: titleText,
      filename: filename,
      numberLabel: numberLabel,
      seriesIndex: seriesIndex,
    );
    return refine(
      volume: suggestedVolume ?? unit.volume,
      chapter: suggestedChapter ?? unit.chapter,
      sourceLabel: sourceLabel,
    );
  }
}
