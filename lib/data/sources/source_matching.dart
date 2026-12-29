import '../title_folding.dart';
import 'source_models.dart';

const _digits = '零一二三四五六七八九';
const _numbers = '0-9〇零一二三四五六七八九十百千';

int? _number(String value) {
  if (value.length > 9) return null;
  final parsed = int.tryParse(value);
  if (parsed != null) return parsed;
  if (value.isEmpty || value.contains(RegExp('[0-9]'))) return null;
  final text = value.replaceAll('〇', '零');
  if (!text.contains(RegExp('[十百千]'))) {
    final digits = text.split('').map(_digits.indexOf);
    return digits.contains(-1) ? null : int.tryParse(digits.join());
  }
  int total = 0, previousUnit = 10000;
  int? digit;
  for (final char in text.split('')) {
    final unit = const {'十': 10, '百': 100, '千': 1000}[char];
    if (unit == null) {
      if (digit != null && digit != 0 || !_digits.contains(char)) return null;
      digit = _digits.indexOf(char);
    } else {
      if (unit >= previousUnit ||
          digit == 0 ||
          digit == null && (unit != 10 || total != 0)) {
        return null;
      }
      total += (digit ?? 1) * unit;
      digit = null;
      previousUnit = unit;
    }
  }
  return total + (digit ?? 0);
}

final _episode = RegExp(
  '^(?:第|episode|ep\\.?|#)?\\s*([$_numbers]+)(?:\\.0+)?\\s*(?:集|话|話|回)?'
  r'(?:\s*[\[【(]?(?:1080p|720p|4k|fhd|hd|bd|高清|超清|蓝光|藍光|完结|完結|end|中字|简中|繁中|简日|繁日|双语|雙語|国语|國語|粤语|粵語|日语|日語|无修|無修|未删减|未刪減|简|繁)[\]】)]?)*$',
  caseSensitive: false,
);

final _titledEpisode = RegExp(
  '^第\\s*([$_numbers]+)(?:\\.0+)?\\s*(?:集|话|話|回)\\s+(.+)\$',
);

final _excludedEpisodeNote = RegExp(
  r'(?:预告|預告|先行|pv|cm|sp|ova|oad|总集|總集|番外|特典|剧场|劇場|op|ed|ncop|nced|[0-9]+\s*[-~～]\s*[0-9]+)',
  caseSensitive: false,
);

/// Never rely on playlist position. Skip recaps, specials, decimal episodes,
/// season/episode pairs, ranges, and ambiguously labelled links.
int? sourceEpisodeNumber(String label) {
  if (label.length > 80) return null;
  final value = foldTitleText(label).trim();
  final match = _episode.firstMatch(value);
  if (match != null) {
    final number = _number(match.group(1)!);
    return number != null && number > 0 && number < 100000 ? number : null;
  }
  final titled = _titledEpisode.firstMatch(value);
  if (titled == null) return null;
  final suffix = titled.group(2)!.trim();
  if (suffix.isEmpty ||
      suffix.length > 32 ||
      _excludedEpisodeNote.hasMatch(suffix)) {
    return null;
  }
  final number = _number(titled.group(1)!);
  return number != null && number > 0 && number < 100000 ? number : null;
}

final _season = RegExp(
  '第\\s*([$_numbers]+)\\s*[季期]|'
  r'\bseason\s*([0-9]+)\b|\b([0-9]+)(?:st|nd|rd|th)\s*season\b|\bs([0-9]+)\b',
  caseSensitive: false,
);

String _title(String input) {
  final title = foldTitleText(input, foldHan: true).toLowerCase().trim();
  return title
      // Multi-mark suffixes can distinguish sequels (e.g. "K-ON!!").
      .replaceAllMapped(RegExp(r'[!?]+'), (m) => m[0]!.length == 1 ? '' : m[0]!)
      .replaceAllMapped(_season, (match) {
        final digits =
            match.group(1) ??
            match.group(2) ??
            match.group(3) ??
            match.group(4)!;
        return 's${_number(digits) ?? digits}';
      })
      .replaceAll(RegExp(r'''[\s·・：:，,、。."'“”‘’/「」『』【】\[\]()~\-—‐_]+'''), '');
}

int? _seasonOf(String title) {
  final m = _season.firstMatch(foldTitleText(title));
  return m == null
      ? null
      : _number(m.group(1) ?? m.group(2) ?? m.group(3) ?? m.group(4)!);
}

Iterable<String> _seasonAliases(List<String> titles) {
  if (titles.isEmpty) return const [];
  final seasons = titles.map(_seasonOf).whereType<int>().toSet();
  final primary = _seasonOf(titles.first);
  if (seasons.length > 1 && primary == null) return const [];
  final season = primary ?? seasons.firstOrNull;
  return titles.where((title) => season == null || _seasonOf(title) == season);
}

/// Exact normalized aliases only. In particular, a first-season title from
/// the alias list cannot silently select season one of a multi-season show.
List<SourceHit> matchSourceTitle(List<String> titles, List<SourceHit> hits) {
  final aliases = _seasonAliases(
    titles,
  ).map(_title).where((value) => value.isNotEmpty).toSet();
  final unique = <String, SourceHit>{};
  for (final hit in hits) {
    if (aliases.contains(_title(hit.title))) unique[hit.reference] = hit;
  }
  return unique.values.toList(growable: false);
}

final _decorative = RegExp(r'''[~～:：!！?？·・—‐\-/「」『』【】\[\]()]+''');
final _hasCjk = RegExp(r'[\u3400-\u9fff]');

/// Builds up to 3 bounded search keywords: exact aliases first, then a
/// punctuation-stripped variant (e.g. `CLANNAD AFTER STORY`) and, for long
/// multi-word titles, the leading keyword so strict site search boxes still
/// return candidates for [matchSourceTitle].
List<String> buildSourceQueries(
  List<String> titles, {
  bool removeSpecial = false,
  bool firstWordOnly = false,
}) {
  const limit = 3;
  final queries = <String>[];
  void add(String raw, {bool exact = false}) {
    final cleaned = raw.replaceAll(RegExp(r'\s+'), ' ').trim();
    // Single-character titles are valid. Only suppress one-letter guesses.
    if (cleaned.length < (exact ? 1 : 2) || queries.length >= limit) return;
    if (!queries.any((q) => q.toLowerCase() == cleaned.toLowerCase())) {
      queries.add(cleaned);
    }
  }

  for (final title in titles.take(2)) {
    final stripped = title.replaceAll(_decorative, ' ');
    if (removeSpecial || firstWordOnly) {
      final candidate = firstWordOnly
          ? stripped.trim().split(RegExp(r'\s+')).first
          : stripped;
      add(candidate);
    }
    add(title, exact: true);
  }
  for (final title in titles.take(2)) {
    final stripped = title
        .replaceAll(_decorative, ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (stripped != title.trim()) add(stripped);
    final parts = stripped.split(RegExp(r'\s+'));
    if (parts.length >= 2 && stripped.length > 4) {
      final head = parts.first;
      if (head.length >= 2) add(head);
    }
  }
  // Keep existing fallback keywords ahead of extra exact titles. When more than
  // three titles exist, prefer CJK aliases so Mainland sites receive usable
  // names in any spare request slot.
  if (titles.length > 2 && queries.length < limit) {
    final allowed = _seasonAliases(titles).toSet();
    final extras = titles.skip(2).toList();
    final candidates = extras.length > 1
        ? [
            ...extras.where(_hasCjk.hasMatch),
            ...extras.where((t) => !_hasCjk.hasMatch(t)),
          ]
        : extras;
    for (final candidate in candidates) {
      if (queries.length >= limit) break;
      if (allowed.contains(candidate) && _title(candidate).isNotEmpty) {
        add(candidate, exact: true);
      }
    }
  }
  return queries;
}
