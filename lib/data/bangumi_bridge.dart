import 'package:shiori/data/bangumi/bangumi_models.dart';
import 'package:shiori/models/anime_models.dart';

/// Catalogue and tracker are independent choices. A switch to the mainland
/// catalogue never destroys the user's English catalogue setting.
enum ViewingMode { english, mainland }

enum TrackingService { aniList, bangumi }

String bangumiSlug(int id) => 'bgm:$id';

/// Old cards have no reliable content type. Let the library, the index or a
/// confirmed playback record supply it rather than offering video on a book.
BangumiSubject? bangumiBookmark(int id, AnimeCardItem? card) {
  if (card == null || card.slug != bangumiSlug(id)) return null;
  final type = card.bangumiType;
  if (type == null || !const {1, 2, 3, 4, 6}.contains(type)) return null;
  return BangumiSubject(
    id: id,
    type: type,
    name: card.jpTitle,
    nameCn: card.enTitle,
    coverUrl: card.posterUrl,
  );
}

int? _positive(String value) =>
    RegExp(r'^[1-9]\d{0,8}$').hasMatch(value) ? int.tryParse(value) : null;

int? bangumiIdFromSlug(String slug) =>
    slug.startsWith('bgm:') ? _positive(slug.substring(4)) : null;

bool isBangumiOrigin(Uri uri) =>
    uri.userInfo.isEmpty &&
    !uri.hasPort &&
    ((uri.isScheme('shiori') && uri.host == 'bangumi') ||
        ((uri.isScheme('https') || uri.isScheme('http')) &&
            const {'bgm.tv', 'bangumi.tv', 'chii.in'}.contains(uri.host)));

/// Accept only content routes. Shared text, token fragments and the internal
/// watch URLs must never become search terms or external playback requests.
class BangumiLink {
  const BangumiLink(this.page, this.key);
  final String page;
  final String key;
  int get id => int.tryParse(key) ?? 0;
  String get path => switch (page) {
    'topic' => '/subject/topic/$key',
    'groupTopic' => '/group/topic/$key',
    _ => '/$page/$key',
  };
  String get siteUrl => 'https://bgm.tv$path';

  static final _bare = RegExp(
    r'^(?:bgm\.tv|bangumi\.tv|chii\.in)/',
    caseSensitive: false,
  );
  static final _urls = RegExp(
    r'''(?:(?:https?|shiori)://|(?<![\w./@:-])(?:bgm\.tv|bangumi\.tv|chii\.in)/)[^\s<>"'“”‘’《》【】（）「」，。]+''',
    caseSensitive: false,
  );
  static final _identifier = RegExp(r'^[A-Za-z0-9_]{1,64}$');
  static final _group = RegExp(r'^[A-Za-z0-9_][A-Za-z0-9_-]{0,63}$');
  static final _sensitive = RegExp(
    r'(?:^|[?&#:\s])(?:access_token|refresh_token|id_token|code|auth_token|token|token_type|secret|client_secret|oauth_token)\s*=|(?:^|\s)bearer\s+',
    caseSensitive: false,
  );

  static bool sensitive(String raw) {
    if (raw.length > 8192) return true;
    final normalized = raw.replaceAllMapped(
      RegExp(r'%(?:25)?([0-7][\da-fA-F])'),
      (m) => String.fromCharCode(int.parse(m[1]!, radix: 16)),
    );
    return _sensitive.hasMatch(normalized);
  }

  static BangumiLink? fromText(String input) {
    if (sensitive(input)) return null;
    final matches = _urls.allMatches(input).iterator;
    if (!matches.moveNext()) return null;
    final found = matches.current[0]!.replaceFirst(RegExp(r'[\])},.;；]+$'), '');
    if (matches.moveNext() ||
        found.indexOf('://') != found.lastIndexOf('://')) {
      return null;
    }
    return parse(found);
  }

  static BangumiLink? parse(String input, {bool relative = false}) {
    if (input.length > 2048 ||
        input.contains(r'\') ||
        sensitive(input) ||
        RegExp(
          r'(?:^|/)(\.|%2e){1,2}(?:/|$)',
          caseSensitive: false,
        ).hasMatch(input)) {
      return null;
    }
    final uri = Uri.tryParse(_bare.hasMatch(input) ? 'https://$input' : input);
    if (uri == null || uri.hasFragment || uri.hasQuery) return null;
    final parts = uri.pathSegments.toList();
    if (parts.isNotEmpty && parts.last.isEmpty) parts.removeLast();
    if (parts.isEmpty) return null;
    if (!isBangumiOrigin(uri)) {
      if (!relative ||
          uri.hasScheme ||
          uri.hasAuthority ||
          !uri.path.startsWith('/bangumi/')) {
        return null;
      }
      parts.removeAt(0);
    } else if (uri.isScheme('shiori') && parts.first == 'bangumi') {
      parts.removeAt(0);
    }
    if (parts.length == 3 &&
        parts[1] == 'topic' &&
        _positive(parts[2]) != null) {
      return switch (parts[0]) {
        'subject' => BangumiLink('topic', parts[2]),
        'group' => BangumiLink('groupTopic', parts[2]),
        _ => null,
      };
    }
    if (parts.length != 2) return null;
    final page = parts[0], key = parts[1];
    if (page == 'group' && key != 'topic' && _group.hasMatch(key)) {
      return BangumiLink(page, key);
    }
    if (page == 'user' && _identifier.hasMatch(key)) {
      return BangumiLink(page, key);
    }
    if (!const {
          'subject',
          'person',
          'character',
          'ep',
          'blog',
          'index',
        }.contains(page) ||
        _positive(key) == null) {
      return null;
    }
    return BangumiLink(page, key);
  }
}

String bangumiWatchUrl(int id, int episodeId, int number) =>
    'shiori://bangumi/subject/$id/episode/$episodeId?number=$number';

({int subject, int episode, int number})? bangumiWatch(String url) {
  final match = RegExp(
    r'^shiori://bangumi/subject/([1-9]\d{0,8})/episode/(0|[1-9]\d{0,8})\?number=([1-9]\d{0,5})$',
  ).firstMatch(url);
  if (match == null) return null;
  return (
    subject: int.parse(match[1]!),
    episode: int.parse(match[2]!),
    number: int.parse(match[3]!),
  );
}

/// A local source-only slot (episode ID zero) can later acquire metadata.
/// Two different known chapter IDs at the same position are not the same file.
bool compatibleEpisodeUrls(String? savedUrl, String? currentUrl) {
  if (savedUrl == null ||
      currentUrl == null ||
      currentUrl.isEmpty ||
      savedUrl == currentUrl) {
    return true;
  }
  final saved = bangumiWatch(savedUrl);
  final current = bangumiWatch(currentUrl);
  if (saved == null || current == null) return saved == null && current == null;
  return saved.subject == current.subject &&
      saved.number == current.number &&
      (saved.episode == 0 ||
          current.episode == 0 ||
          saved.episode == current.episode);
}

int? bangumiIdFromUrl(String url) {
  final watch = bangumiWatch(url);
  if (watch != null) return watch.subject;
  final link = BangumiLink.parse(url);
  return link?.page == 'subject' ? link!.id : null;
}

/// An integer slot is playable only when the metadata is unambiguous. SPs,
/// recaps and unnumbered episodes remain visible for manual collection edits.
Map<int, BangumiEpisode> playbackEpisodes(
  int subjectId,
  Iterable<BangumiEpisode> episodes,
) {
  final indexed = <int, BangumiEpisode>{}, duplicates = <int>{};
  final numbersByChapter = <int, int>{};
  for (final e in episodes) {
    if (!e.isMain ||
        e.id < 1 ||
        (e.subjectId != 0 && e.subjectId != subjectId) ||
        !e.number.isFinite ||
        e.number < 1 ||
        e.number > 999999 ||
        e.number != e.number.truncateToDouble()) {
      continue;
    }
    final n = e.number.toInt();
    final previous = numbersByChapter.putIfAbsent(e.id, () => n);
    if (previous != n) {
      duplicates
        ..add(previous)
        ..add(n);
    }
    if (indexed[n] != null && indexed[n]!.id != e.id) duplicates.add(n);
    indexed[n] = e;
  }
  for (final n in duplicates) {
    indexed.remove(n);
  }
  return indexed;
}

/// Only trusted, numbered episodes can have a discussion or a playback
/// checkpoint. Revalidate internal IDs in case the provider renumbered a
/// season or the user resumed a source-only slot.
BangumiEpisode? linkedEpisode(
  int subjectId,
  Iterable<BangumiEpisode> episodes,
  int number,
  String watchUrl,
) {
  if (number < 1) return null;
  final parsed = bangumiWatch(watchUrl);
  if (parsed == null && Uri.tryParse(watchUrl)?.isScheme('shiori') == true) {
    return null;
  }
  if (parsed != null &&
      (parsed.subject != subjectId ||
          parsed.number != number ||
          parsed.episode <= 0)) {
    return null;
  }
  final episode = playbackEpisodes(subjectId, episodes)[number];
  return parsed != null && episode?.id != parsed.episode ? null : episode;
}

extension BangumiShow on BangumiSubject {
  String get slug => bangumiSlug(id);

  AnimeDetail playback(
    List<BangumiEpisode> episodes, {
    Iterable<int> sourceNumbers = const [],
    Iterable<String> extraAliases = const [],
  }) {
    final indexed = playbackEpisodes(id, episodes);
    // ID zero means the user explicitly opened a source-only slot. This
    // preserves resume without fabricating a remote Bangumi episode ID.
    final numbers = <int>{
      ...indexed.keys,
      ...sourceNumbers,
    }.where((n) => n > 0 && n <= 999999).toList()..sort();
    final cjk = RegExp(r'[\u3400-\u9fff]');
    final merged = <String>{
      for (final raw in [...aliases, ...extraAliases])
        if (raw.trim().isNotEmpty && raw.trim() != title && raw.trim() != name)
          raw.trim(),
    };
    final orderedAliases = <String>[
      ...merged.where(cjk.hasMatch),
      ...merged.where((a) => !cjk.hasMatch(a)),
    ];
    return AnimeDetail(
      slug: slug,
      infoUrl: siteUrl,
      enTitle: title,
      jpTitle: name,
      nativeTitle: name,
      posterUrl: coverUrl,
      synopsis: summary,
      type: platform,
      year: year > 0 ? '$year' : '',
      altTitle: orderedAliases.firstOrNull ?? '',
      aliases: orderedAliases,
      episodesCount: episodeCount == 0 ? '' : '$episodeCount',
      aired: date,
      score: score > 0 ? score.toStringAsFixed(1) : '',
      genres: tags,
      subCount: numbers.length,
      episodes: [
        for (final n in numbers)
          EpisodeItem(
            number: n,
            title: indexed[n]?.title ?? '',
            watchUrl: bangumiWatchUrl(id, indexed[n]?.id ?? 0, n),
          ),
      ],
    );
  }

  AnimeCardItem toCard() => AnimeCardItem(
    slug: slug,
    bangumiType: type,
    infoUrl: siteUrl,
    enTitle: title,
    jpTitle: name,
    posterUrl: coverUrl,
    meta: [
      if (platform.isNotEmpty) platform,
      if (year > 0) '$year',
    ].join(' · '),
  );
}
