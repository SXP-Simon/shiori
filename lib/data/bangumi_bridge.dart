import 'package:shiori/data/bangumi/bangumi_models.dart';
import 'package:shiori/models/anime_models.dart';

export 'package:shiori/models/anime_models.dart' show ViewingMode;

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

const _bangumiHosts = {
  'bgm.tv',
  'www.bgm.tv',
  'm.bgm.tv',
  'next.bgm.tv',
  'bangumi.tv',
  'www.bangumi.tv',
  'm.bangumi.tv',
  'next.bangumi.tv',
  'chii.in',
  'www.chii.in',
  'm.chii.in',
  'next.chii.in',
};

bool isBangumiOrigin(Uri uri) =>
    uri.userInfo.isEmpty &&
    !uri.hasPort &&
    ((uri.isScheme('shiori') && uri.host.toLowerCase() == 'bangumi') ||
        ((uri.isScheme('https') || uri.isScheme('http')) &&
            _bangumiHosts.contains(uri.host.toLowerCase())));

/// Accept only content routes. Shared text, token fragments and the internal
/// watch URLs must never become search terms or external playback requests.
class BangumiLink {
  const BangumiLink(this.page, this.key, {this.section = '', this.postId});
  final String page;
  final String key;
  final String section;
  final int? postId;
  int get id => int.tryParse(key) ?? 0;
  String get path => switch (page) {
    'topic' => '/subject/topic/$key',
    'groupTopic' => '/group/topic/$key',
    'calendar' => '/calendar',
    'search' => '/subject_search/${Uri.encodeComponent(key)}',
    'group' when key.isEmpty => '/group/all',
    _ =>
      section.isNotEmpty && (page == 'user' || page == 'subject')
          ? '/$page/$key/$section'
          : '/$page/$key',
  };
  String get siteUrl {
    final base = 'https://bgm.tv$path';
    if (postId != null &&
        const {
          'topic',
          'groupTopic',
          'ep',
          'blog',
          'character',
          'person',
        }.contains(page)) {
      return '$base#post_$postId';
    }
    return base;
  }

  static final _bare = RegExp(
    r'^(?:(?:www|m|next)\.)?(?:bgm\.tv|bangumi\.tv|chii\.in)/',
    caseSensitive: false,
  );
  static final _urls = RegExp(
    r'''(?:(?:https?|shiori)://|(?<![\w./@:-])(?:(?:www|m|next)\.)?(?:bgm\.tv|bangumi\.tv|chii\.in)/)[^\s<>"'“”‘’《》【】（）「」『』〔〕，。、：；！？]+''',
    caseSensitive: false,
  );
  static final _trailingPunct = RegExp(r'[\])},.;；!?！？、：]+$');
  static final _identifier = RegExp(r'^[A-Za-z0-9_]{1,64}$');
  static final _group = RegExp(r'^[A-Za-z0-9_][A-Za-z0-9_-]{0,63}$');
  static final _postFragment = RegExp(
    r'^post_([1-9]\d{0,9})$',
    caseSensitive: false,
  );
  static final _asciiEscape = RegExp(r'%([0-7][\da-fA-F])');
  static final _dotTraversal = RegExp(
    r'(?:^|/)(\.|%2e){1,2}(?:/|$)',
    caseSensitive: false,
  );
  static final _sensitive = RegExp(
    r'''(?:access_token|refresh_token|id_token|oauth_token|client_secret|auth_token)["']?\s*[:=]|(?:^|[?&#:;\s"'{\[,])(?:code|token|token_type|secret)["']?\s*[:=]|(?:^|\s)bearer\s+|https?://[^/\s]+/(?:api/v2/)?(?:oauth2?|auth|authorize|login|signup|register|callback|redirect|password)(?:[/?#]|$)''',
    caseSensitive: false,
  );

  static const _subjectSections = {
    'characters',
    'persons',
    'comments',
    'reviews',
    'board',
    'ep',
    'collections',
    'index',
  };
  static const _userSections = {
    'timeline',
    'mono',
    'index',
    'blog',
    'friends',
    'groups',
    'collections',
    'anime',
    'book',
    'music',
    'game',
    'real',
  };
  static const _collectionKinds = {'anime', 'book', 'music', 'game', 'real'};

  static bool sensitive(String raw) {
    if (raw.length > 8192) return true;
    var normalized = raw;
    for (var pass = 0; pass < 2 && normalized.contains('%'); pass++) {
      normalized = normalized.replaceAllMapped(
        _asciiEscape,
        (m) => String.fromCharCode(int.parse(m[1]!, radix: 16)),
      );
    }
    return _sensitive.hasMatch(normalized);
  }

  static BangumiLink? fromText(String input) {
    if (sensitive(input)) return null;
    final matches = _urls.allMatches(input).iterator;
    if (!matches.moveNext()) return null;
    final found = matches.current[0]!.replaceFirst(_trailingPunct, '');
    if (matches.moveNext() ||
        found.indexOf('://') != found.lastIndexOf('://')) {
      return null;
    }
    return parse(found);
  }

  static int? _parsePostAnchor(Uri uri) {
    if (!uri.hasFragment) return null;
    final m = _postFragment.firstMatch(uri.fragment);
    return m == null ? null : int.tryParse(m[1]!);
  }

  static BangumiLink? parse(String input, {bool relative = false}) {
    final trimmed = input.trim();
    if (trimmed.isEmpty ||
        trimmed.length > 2048 ||
        trimmed.contains(r'\') ||
        sensitive(trimmed) ||
        _dotTraversal.hasMatch(trimmed)) {
      return null;
    }
    final uri = Uri.tryParse(
      _bare.hasMatch(trimmed) ? 'https://$trimmed' : trimmed,
    );
    if (uri == null) return null;
    // Never confuse internal watch URLs (shiori://bangumi/subject/.../episode/...)
    // with public content routes.
    if (bangumiWatch(trimmed) != null) return null;
    final parts = uri.pathSegments.where((s) => s.isNotEmpty).toList();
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
    if (parts.isEmpty) return null;
    final postId = _parsePostAnchor(uri);
    final head = parts.first.toLowerCase();

    // /calendar
    if (head == 'calendar' && parts.length == 1) {
      return const BangumiLink('calendar', '');
    }

    // /group (root group index)
    if (head == 'group' && parts.length == 1) {
      return const BangumiLink('group', 'all');
    }

    // /subject_search/:keyword
    if (head == 'subject_search' && parts.length == 2) {
      final keyword = parts[1].replaceAll('+', ' ').trim();
      if (keyword.isEmpty || keyword.length > 120) return null;
      return BangumiLink('search', keyword);
    }

    // /rakuen/topic/(group|subject|ep|crt|prsn)/:id
    if (head == 'rakuen' &&
        parts.length == 4 &&
        parts[1].toLowerCase() == 'topic' &&
        _positive(parts[3]) != null) {
      return switch (parts[2].toLowerCase()) {
        'group' => BangumiLink('groupTopic', parts[3], postId: postId),
        'subject' => BangumiLink('topic', parts[3], postId: postId),
        'ep' => BangumiLink('ep', parts[3], postId: postId),
        'crt' => BangumiLink('character', parts[3], postId: postId),
        'prsn' => BangumiLink('person', parts[3], postId: postId),
        _ => null,
      };
    }

    // /subject/topic/:id & /group/topic/:id
    if (parts.length == 3 &&
        parts[1].toLowerCase() == 'topic' &&
        _positive(parts[2]) != null) {
      return switch (head) {
        'subject' => BangumiLink('topic', parts[2], postId: postId),
        'group' => BangumiLink('groupTopic', parts[2], postId: postId),
        _ => null,
      };
    }

    // /user/:username[/section[/sub]]
    if (head == 'user' && parts.length >= 2 && parts.length <= 4) {
      final username = parts[1];
      if (!_identifier.hasMatch(username)) return null;
      if (parts.length == 2) return BangumiLink('user', username);
      final sec = parts[2].toLowerCase();
      if (!_userSections.contains(sec)) return null;
      if (sec == 'collections' && parts.length >= 4) {
        final kind = parts[3].toLowerCase();
        return BangumiLink(
          'user',
          username,
          section: _collectionKinds.contains(kind) ? kind : 'collections',
        );
      }
      if (parts.length == 3 ||
          (parts.length == 4 &&
              (_collectionKinds.contains(sec) ||
                  (sec == 'mono' &&
                      const {
                        'character',
                        'person',
                      }.contains(parts[3].toLowerCase())) ||
                  (sec == 'index' &&
                      const {
                        'collect',
                        'create',
                      }.contains(parts[3].toLowerCase()))))) {
        return BangumiLink('user', username, section: sec);
      }
      return null;
    }

    // /group/:name[/forum|/members]
    if (head == 'group' && (parts.length == 2 || parts.length == 3)) {
      final rawName = parts[1];
      final lowerName = rawName.toLowerCase();
      if (lowerName == 'topic' || !_group.hasMatch(rawName)) return null;
      final name = const {'all', 'discover'}.contains(lowerName)
          ? lowerName
          : rawName;
      if (parts.length == 2) return BangumiLink('group', name);
      final sec = parts[2].toLowerCase();
      if (const {'forum', 'members', 'topics'}.contains(sec)) {
        return BangumiLink('group', name, section: sec);
      }
      return null;
    }

    // /subject/:id[/section]
    if (head == 'subject' && (parts.length == 2 || parts.length == 3)) {
      final key = parts[1];
      if (_positive(key) == null) return null;
      if (parts.length == 2) return BangumiLink('subject', key);
      final sec = parts[2].toLowerCase();
      if (_subjectSections.contains(sec)) {
        return BangumiLink('subject', key, section: sec);
      }
      return null;
    }

    // /character/:id[/collections|/works] and /person/:id[/collections|/works]
    if ((head == 'character' || head == 'person') &&
        (parts.length == 2 || parts.length == 3)) {
      final key = parts[1];
      if (_positive(key) == null) return null;
      if (parts.length == 2) return BangumiLink(head, key, postId: postId);
      final sec = parts[2].toLowerCase();
      if (const {'collections', 'works', 'voices'}.contains(sec)) {
        return BangumiLink(head, key, section: sec, postId: postId);
      }
      return null;
    }

    // /index/:id[/comments]
    if (head == 'index' && (parts.length == 2 || parts.length == 3)) {
      final key = parts[1];
      if (_positive(key) == null) return null;
      if (parts.length == 2) return BangumiLink('index', key);
      if (parts[2].toLowerCase() == 'comments') {
        return BangumiLink('index', key, section: 'comments');
      }
      return null;
    }

    // /ep/:id & /blog/:id
    if ((head == 'ep' || head == 'blog') && parts.length == 2) {
      final key = parts[1];
      if (_positive(key) == null) return null;
      return BangumiLink(head, key, postId: postId);
    }

    return null;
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
      genres: {...metaTags, ...tags}.toList(),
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
    genres: {...metaTags, ...tags}.take(16).toList(),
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
