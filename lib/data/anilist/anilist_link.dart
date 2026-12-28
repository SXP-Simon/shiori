import 'package:shiori/data/anilist/anilist_models.dart';

final _bareHost = RegExp(
  r'^(?:www\.)?anilist\.co(?:[/?#]|$)',
  caseSensitive: false,
);
final _credentials = RegExp(
  r'(?:access_token|refresh_token|id_token|token_type|oauth_token|client_secret)\s*=|(?:^|[\s?#&])(?:token|code|auth_token|secret)\s*=|(?:^|\s)bearer\s+',
  caseSensitive: false,
);
final _authPath = RegExp(
  r'^/(?:api/v2/)?(?:oauth2?|auth|authorize|login|signup|register|callback|redirect|password)(?:/|$)',
  caseSensitive: false,
);
final _asciiEscape = RegExp(r'%(?:25)?([0-7][0-9a-fA-F])');

bool _hasCredentials(String text) {
  if (_credentials.hasMatch(text)) return true;
  if (!text.contains('%')) return false;
  // Shared text can contain unescaped Unicode or a literal '%' in its title.
  final decoded = text.replaceAllMapped(
    _asciiEscape,
    (m) => String.fromCharCode(int.parse(m[1]!, radix: 16)),
  );
  return _credentials.hasMatch(decoded);
}

/// Checks the incoming authority before the platform reduces a URL to its path.
bool isAniListOrigin(Uri uri) =>
    uri.userInfo.isEmpty &&
    !uri.hasPort &&
    (((uri.isScheme('https') || uri.isScheme('http')) &&
            (uri.host == 'anilist.co' || uri.host == 'www.anilist.co')) ||
        (uri.isScheme('shiori') && uri.host == 'anilist'));

enum AniListSearchIssue {
  authorization,
  unsupported,
  external,
  multiple,
  mediaOnly,
}

/// Only [keyword] may be passed to a remote search. A URL is handled locally
/// even when it does not resolve to an allowed content route.
class AniListSearchInput {
  const AniListSearchInput._({this.keyword, this.link, this.issue});
  final String? keyword;
  final AniListLink? link;
  final AniListSearchIssue? issue;
  bool get sensitive => issue == AniListSearchIssue.authorization;

  // Single-line text fields may remove the newline before a shared URL.
  // Match the entire URL (including its authority) before checking its host.
  static final _urls = RegExp(
    r'''(?:(?:https?|shiori):[/\\]{1,2}|(?<![\w./@:-])(?://)?(?:www\.)?anilist\.co(?=[/?#:\s]|$))[^\s<>"'“”‘’《》【】（）「」『』〔〕，。、：；！？]*''',
    caseSensitive: false,
  );
  static final _ambiguousHost = RegExp(
    r'(?:anilist\.co|bgm\.tv|bangumi\.tv|chii\.in)(?:[/?#]|(?:\.[\w-]+)+/)',
    caseSensitive: false,
  );
  static final _trailing = RegExp(r'[\])},.;；!?！？、：]+$');

  factory AniListSearchInput.parse(String raw, {bool mediaOnly = false}) {
    final text = raw.trim();
    const auth = AniListSearchInput._(issue: AniListSearchIssue.authorization);
    if (_hasCredentials(text)) return auth;
    final matches = _urls.allMatches(text).iterator;
    if (!matches.moveNext()) {
      // Without a boundary an apparent bare domain may be part of a
      // different host, or pasted directly after the title. Never guess.
      if (_ambiguousHost.hasMatch(text)) {
        return const AniListSearchInput._(issue: AniListSearchIssue.external);
      }
      return AniListSearchInput._(keyword: text);
    }
    var url = matches.current[0]!;
    if (url.length > 2048) {
      return const AniListSearchInput._(issue: AniListSearchIssue.unsupported);
    }
    url = url.replaceFirst(_trailing, '');
    if (_bareHost.hasMatch(url)) url = 'https://$url';
    if (url.startsWith('//')) url = 'https:$url';
    final uri = Uri.tryParse(url);
    if (uri == null || !isAniListOrigin(uri) || url.contains(r'\')) {
      return const AniListSearchInput._(issue: AniListSearchIssue.external);
    }
    if (_authPath.hasMatch(uri.path)) return auth;
    if (matches.moveNext() || url.indexOf('://') != url.lastIndexOf('://')) {
      return const AniListSearchInput._(issue: AniListSearchIssue.multiple);
    }
    final route = AniListLink.parse(url);
    if (route == null) {
      return const AniListSearchInput._(issue: AniListSearchIssue.unsupported);
    }
    if (mediaOnly && route.page != 'anime' && route.page != 'manga') {
      return const AniListSearchInput._(issue: AniListSearchIssue.mediaOnly);
    }
    return AniListSearchInput._(link: route);
  }
}

/// A small, explicit allowlist for incoming links, search and formatted text.
/// Unknown AniList URLs are left to the browser. Login redirects and intent
/// schemes never become native content routes.
class AniListLink {
  const AniListLink(
    this.page, {
    this.id,
    this.commentId,
    this.name = '',
    this.section = '',
    this.stats,
    this.query = const {},
  });
  final String page;
  final int? id;
  final int? commentId;
  final String name;
  final String section;
  final AniListStatsSelection? stats;
  final Map<String, String> query;

  static AniListStatsSelection? _stats(List<String> parts) {
    if (parts.length < 4) return null;
    final kind = switch (parts[3].toLowerCase()) {
      'anime' => AniListKind.anime,
      'manga' => AniListKind.manga,
      _ => null,
    };
    if (kind == null) return null;
    final tab = parts.length > 4 ? parts[4].toLowerCase() : '';
    final group = AniListStatGroup.values
        .where(
          (g) =>
              g.hasSiteTab &&
              (!g.animeOnly || kind == AniListKind.anime) &&
              g.name.toLowerCase() == tab,
        )
        .firstOrNull;
    return (kind: kind, group: group);
  }

  static final _commentFragment = RegExp(
    r'^comment[_-]?([1-9]\d{0,9})$',
    caseSensitive: false,
  );

  /// Extracts a single safe [AniListLink] from shared text or a raw URL.
  static AniListLink? fromText(String raw) =>
      AniListSearchInput.parse(raw).link;

  static AniListLink? parse(String raw, {bool relative = false}) {
    var text = raw.trim();
    if (text.isEmpty ||
        text.length > 2048 ||
        text.contains(r'\') ||
        _hasCredentials(text)) {
      return null;
    }
    if (_bareHost.hasMatch(text)) {
      text = 'https://$text';
    }
    final uri = Uri.tryParse(text);
    if (uri == null) return null;
    final local =
        relative && !uri.hasScheme && !uri.hasAuthority && text.startsWith('/');
    if (!isAniListOrigin(uri) && !local) return null;
    try {
      final parts = uri.pathSegments.where((s) => s.isNotEmpty).toList();
      if (parts.isEmpty ||
          parts.any((p) => p.contains('/') || p.contains(r'\'))) {
        return null;
      }
      final page = parts.first.toLowerCase();
      final argument = parts.length > 1 ? parts[1] : '';
      final argLower = argument.toLowerCase();
      final section = parts.length > 2 ? parts.last.toLowerCase() : '';
      int? positive(String s) {
        if (!RegExp(r'^[0-9]{1,10}$').hasMatch(s)) return null;
        final id = int.tryParse(s);
        return id != null && id > 0 && id <= 0x7fffffff ? id : null;
      }

      if (page == 'user') {
        if (!RegExp(r'^[\w-]{1,64}$').hasMatch(argument)) return null;
        final tab = parts.length > 2 ? parts[2].toLowerCase() : '';
        return AniListLink(
          page,
          name: argument,
          section: tab,
          stats: tab == 'stats' ? _stats(parts) : null,
        );
      }
      if (page == 'forum' && argLower == 'thread' && parts.length >= 3) {
        final id = positive(parts[2]);
        if (id == null) return null;
        final commentIdx = parts.lastIndexWhere(
          (p) => p.toLowerCase() == 'comment',
        );
        if (commentIdx >= 3) {
          final target = commentIdx + 1 < parts.length
              ? positive(parts[commentIdx + 1])
              : null;
          if (target == null) return null;
          return AniListLink('thread', id: id, commentId: target);
        }
        int? fragmentComment;
        if (uri.hasFragment) {
          final m = _commentFragment.firstMatch(uri.fragment);
          if (m != null) fragmentComment = positive(m[1]!);
        }
        return AniListLink('thread', id: id, commentId: fragmentComment);
      }
      if (page == 'forum' &&
          const [
            '',
            'overview',
            'recent',
            'new',
            'search',
          ].contains(argLower)) {
        return AniListLink(
          'forum',
          section: argLower,
          query: uri.queryParameters,
        );
      }
      if (const [
        'reviews',
        'social',
        'recommendations',
        'home',
        'notifications',
      ].contains(page)) {
        return AniListLink(page);
      }
      if (page == 'search') {
        final category = argLower;
        final kind = AniListKind.values
            .where((k) => k.collection == category || k.name == category)
            .firstOrNull;
        if (kind == null) return null;
        return AniListLink(
          page,
          name: kind.name,
          section: section,
          query: uri.queryParameters,
        );
      }
      if (!const [
        'anime',
        'manga',
        'character',
        'staff',
        'studio',
        'activity',
        'review',
      ].contains(page)) {
        return null;
      }
      final id = positive(argument);
      if (id == null) return null;
      return AniListLink(page, id: id, section: section);
    } on FormatException {
      return null;
    }
  }
}
