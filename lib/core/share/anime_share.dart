import 'package:flutter/widgets.dart' show StringCharacters;
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html;
import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/data/bangumi/bangumi_models.dart';
import 'package:shiori/data/bangumi/bangumi_tags.dart';
import 'package:shiori/models/anime_models.dart';

/// A short introduction built only from a title's public metadata. Never
/// serialize a list entry, user rating, viewing log or playback address.
class AnimeShare {
  const AnimeShare._({
    required this.title,
    required this.alternative,
    required this.release,
    required this.rating,
    required this.credits,
    required this.summary,
    required this.cover,
  });

  final String title, alternative, release, rating, credits, summary, cover;

  String get facts => [
    if (release.isNotEmpty) release,
    if (rating.isNotEmpty) '★ $rating',
  ].join(' · ');

  /// Keep this in the same reading order as the preview. The one public
  /// link goes on its own line so chat apps can recognize the whole link.
  String text(String url) => [
    title,
    if (alternative.isNotEmpty) alternative,
    if (facts.isNotEmpty) facts,
    if (credits.isNotEmpty) credits,
    if (summary.isNotEmpty) '\n$summary',
    if (url.isNotEmpty) url,
  ].join('\n');

  factory AnimeShare({
    required String title,
    required bool chinese,
    BangumiSubject? bangumi,
    AniListMediaInfo? aniList,
    AnimeDetail? source,
    AnimeCardItem? card,
    String? episode,
  }) {
    String first(List<String?> values) {
      for (final value in values) {
        final label = _plain(value ?? '');
        if (label.isNotEmpty &&
            !const {
              'n/a',
              'unknown',
              '-',
              '?',
              'null',
            }.contains(label.toLowerCase())) {
          return label;
        }
      }
      return '';
    }

    final name = _clip(
      first([
        title,
        bangumi?.title,
        aniList?.bestTitle,
        source?.enTitle,
        card?.enTitle,
        'Shiori',
      ]),
      105,
    );
    final heading = chinese && !name.startsWith('《') ? '《$name》' : name;
    final episodeLabel = _clip(_plain(episode ?? ''), 40);
    final aliases = [
      bangumi?.name,
      aniList?.nativeTitle,
      source?.nativeTitle,
      bangumi?.nameCn,
      aniList?.englishTitle,
      source?.jpTitle,
      aniList?.romajiTitle,
      card?.jpTitle,
    ];
    final alternative = first([
      for (final alias in aliases)
        if (alias != null && alias.trim().toLowerCase() != name.toLowerCase())
          alias,
    ]);

    final start = aniList?.details.startDate;
    final aired = first([bangumi?.date, source?.aired]);
    final date = RegExp(r'^(\d{4})-(\d\d)(?:-|$)').firstMatch(aired);
    final season = first([aniList?.season, source?.season]);
    final year = first([
      if ((aniList?.seasonYear ?? 0) > 0) '${aniList!.seasonYear}',
      if ((start?.year ?? 0) > 0) '${start!.year}',
      date?[1],
      if ((bangumi?.year ?? 0) > 0) '${bangumi!.year}',
      source?.year,
    ]);
    final month = int.tryParse(date?[2] ?? '') ?? start?.month ?? 0;
    String premiere = year;
    if (season.isNotEmpty) {
      final label = aniListLabel(season, chinese: chinese);
      premiere = year.isEmpty || season.contains(year)
          ? label
          : chinese
          ? '$year 年$label'
          : '$label $year';
    } else if (month >= 1 && month <= 12 && int.tryParse(year) != null) {
      premiere = AniListDate(
        year: int.parse(year),
        month: month,
      ).format(chinese: chinese);
    }
    final format = first([bangumi?.platform, aniList?.format, source?.type]);
    final manga = aniList?.isManga ?? false;
    final volumes = manga ? aniList?.details.volumes : null;
    final count = (bangumi?.type ?? 2) != 2
        ? null
        : [
            bangumi?.episodeCount,
            aniList?.total,
            if (!manga) int.tryParse(source?.episodesCount ?? ''),
          ].whereType<int>().where((n) => n > 0).firstOrNull;
    final score = (bangumi?.score ?? 0) > 0 && bangumi!.score <= 10
        ? bangumi.score.toStringAsFixed(1)
        : (aniList?.averageScore ?? 0) > 0 && aniList!.averageScore! <= 100
        ? '${aniList.averageScore}%'
        : _sourceRating(source?.score);
    final facts = <String>[
      if (premiere.isNotEmpty) _clip(premiere, 28),
      if (format.isNotEmpty) _clip(aniListLabel(format, chinese: chinese), 20),
      if (count != null &&
          count > 0 &&
          !(count == 1 && format.toUpperCase() == 'MOVIE'))
        if (chinese)
          '$count ${manga ? "话" : "集"}'
        else
          '$count ${manga ? "chapter" : "episode"}${count == 1 ? "" : "s"}',
      if (volumes != null && volumes > 0)
        if (chinese)
          '$volumes 卷'
        else
          '$volumes volume${volumes == 1 ? "" : "s"}',
    ];

    final labels = <String>{};
    final isBgm = bangumi != null || (source?.slug.startsWith('bgm:') ?? false);
    for (final label in [
      ...?bangumi?.metaTags,
      ...?bangumi?.tags,
      ...?aniList?.genres,
      ...?source?.genres,
      ...?card?.genres,
    ]) {
      // Unrestricted community tags can contain spoilers, names or dates.
      if (isBgm && !_descriptiveTags.contains(label)) continue;
      final tag = _plain(aniListLabel(label, chinese: chinese));
      if (tag.isNotEmpty && tag.length <= 22 && tag != format && tag != name) {
        labels.add(tag);
      }
      if (labels.length >= 3) break;
    }
    final director = first([bangumi?.info['导演'], bangumi?.info['監督']]);
    final studio = first([
      bangumi?.info['动画制作'],
      aniList?.studios.firstOrNull,
      source?.studios.firstOrNull,
    ]);
    final credits = [
      if (labels.isNotEmpty) labels.join(' / '),
      if (director.isNotEmpty)
        '${chinese ? "导演" : "Dir."} ${_clip(director, 24)}'
      else if (studio.isNotEmpty)
        _clip(studio, 30),
    ];
    final description = [
      bangumi?.summary,
      aniList?.details.descriptionHtml,
      aniList?.description,
      source?.synopsis,
    ].whereType<String>().where((v) => v.trim().isNotEmpty).firstOrNull;

    return AnimeShare._(
      title: episodeLabel.isEmpty ? heading : '$heading · $episodeLabel',
      alternative: _clip(alternative, 64),
      release: facts.join(' · '),
      rating: score,
      credits: credits.join(' · '),
      summary: _summary(description ?? ''),
      cover:
          [
            bangumi?.coverUrl,
            aniList?.coverUrl,
            source?.posterUrl,
            card?.posterUrl,
          ].whereType<String>().where((url) => url.isNotEmpty).firstOrNull ??
          '',
    );
  }
}

final _descriptiveTags = {
  ...BgmTagKind.genre.tags,
  ...BgmTagKind.setting.tags,
  ...BgmTagKind.emotion.tags,
  ...BgmTagKind.source.tags,
};

String _sourceRating(String? value) {
  final match = RegExp(
    r'^(?:score\s*)?(\d{1,2}(?:\.\d+)?)(?:\s*(?:of|/)\s*10)?$',
    caseSensitive: false,
  ).firstMatch(value?.trim() ?? '');
  final score = double.tryParse(match?[1] ?? '');
  return score != null && score > 0 && score <= 10
      ? score.toStringAsFixed(1)
      : '';
}

String _plain(String value) => value
    .replaceAll(
      RegExp(
        r'(?:(?:https?|shiori)://|www\.|(?:m\.|next\.)?(?:bgm\.tv|bangumi\.tv|chii\.in|anilist\.co)/)[^\s<>，。！？「」《》（）]*',
        caseSensitive: false,
      ),
      '',
    )
    .replaceAll(RegExp(r'[\u0000-\u001f\u007f\u202a-\u202e\u2066-\u2069]'), ' ')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

String _clip(String text, int count) {
  final characters = text.characters;
  if (characters.length <= count) return text;
  return '${characters.take(count - 1).toString().trimRight()}…';
}

String _summary(String raw) {
  if (raw.trim().isEmpty) return '';
  var text = raw.length > 4096 ? raw.substring(0, 4096) : raw;
  if (text.contains('<') || text.contains('&')) {
    final fragment = html.parseFragment(text);
    for (final e in fragment.querySelectorAll(
      '.spoiler, [data-spoiler], script, style',
    )) {
      e.remove();
    }
    for (final e in fragment.querySelectorAll('br, p, div')) {
      e.append(dom.Text(' '));
    }
    text = fragment.text ?? '';
  }
  // Stop at the first spoiler or source credit, including an unclosed tag.
  text = _plain(
    text
        .split(
          RegExp(
            r'~!|>!|\[spoiler\b|\(\s*source\s*:|(?:^|\n)\s*(?:source|来源|简介来源)\s*[:：]',
            caseSensitive: false,
          ),
        )
        .first,
  );
  if (text.isEmpty || text.startsWith('{')) return '';
  final cjk = RegExp(
    r'[\u3040-\u30ff\u3400-\u9fff\uac00-\ud7af]',
  ).hasMatch(text);
  final limit = cjk ? 80 : 190;
  if (text.characters.length <= limit) return text;
  final prefix = text.characters.take(limit - 1).toString();
  final stop = RegExp(r'[。！？]|[.!?](?=\s)').allMatches(prefix).lastOrNull?.end;
  if (stop != null && stop > (cjk ? 18 : 52)) {
    return prefix.substring(0, stop);
  }
  final space = prefix.lastIndexOf(' ');
  final clipped = !cjk && space > 120 ? prefix.substring(0, space) : prefix;
  return '${clipped.trimRight()}…';
}
