import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'package:shiori/data/anilist/anilist_link.dart';
import 'package:shiori/data/bangumi_bridge.dart';
import 'package:shiori/data/hikarinagi/hikarinagi_models.dart';
import 'package:shiori/data/title_index.dart';
import 'package:shiori/l10n/app_language.dart';

/// A single validated Bangumi, AniList, or Hikarinagi link extracted from clipboard text.
@immutable
class ResolvedClipboardLink {
  const ResolvedClipboardLink.bangumi(this.bangumi)
    : anilist = null,
      hikarinagi = null,
      rawUrl = '';

  const ResolvedClipboardLink.anilist(this.anilist, {required this.rawUrl})
    : bangumi = null,
      hikarinagi = null;

  const ResolvedClipboardLink.hikarinagi(this.hikarinagi)
    : bangumi = null,
      anilist = null,
      rawUrl = '';

  final BangumiLink? bangumi;
  final AniListLink? anilist;
  final HikarinagiLink? hikarinagi;
  final String rawUrl;

  bool get isBangumi => bangumi != null;
  bool get isAniList => anilist != null;
  bool get isHikarinagi => hikarinagi != null;

  /// Canonical deduplication & route key so identical targets aren't pushed
  /// twice even when copied from different domains (e.g. bgm.tv vs chii.in).
  String get canonicalRoute {
    final bgm = bangumi;
    if (bgm != null) return bgm.siteUrl;
    final hn = hikarinagi;
    if (hn != null) return hn.siteUrl;
    final al = anilist!;
    return _canonicalAniListUrl(al);
  }

  /// Short human-friendly path shown as secondary subtitle in pickers/toasts.
  String get displayPath {
    final bgm = bangumi;
    if (bgm != null) {
      final anchor = bgm.postId != null ? '#post_${bgm.postId}' : '';
      return 'bgm.tv${bgm.path}$anchor';
    }
    final hn = hikarinagi;
    if (hn != null) {
      return 'hikarinagi.org${hn.path}';
    }
    return _canonicalAniListUrl(anilist!).replaceFirst('https://', '');
  }

  /// Localized category label describing the target route level.
  String kindLabel(BuildContext context) {
    final bgm = bangumi;
    if (bgm != null) {
      return switch (bgm.page) {
        'subject' => switch (bgm.section) {
          'characters' => context.tr('Bangumi 角色列表', 'Bangumi Characters'),
          'persons' => context.tr('Bangumi 制作人员', 'Bangumi Staff'),
          'comments' => context.tr('Bangumi 短评', 'Bangumi Comments'),
          'reviews' => context.tr('Bangumi 评论', 'Bangumi Reviews'),
          'board' => context.tr('Bangumi 讨论版', 'Bangumi Discussions'),
          'ep' => context.tr('Bangumi 章节', 'Bangumi Episodes'),
          _ => context.tr('Bangumi 条目', 'Bangumi Entry'),
        },
        'ep' =>
          bgm.postId != null
              ? context.tr('Bangumi 单集回复', 'Bangumi Episode Reply')
              : context.tr('Bangumi 单集', 'Bangumi Episode'),
        'topic' =>
          bgm.postId != null
              ? context.tr('Bangumi 话题回复', 'Bangumi Topic Reply')
              : context.tr('Bangumi 条目话题', 'Bangumi Topic'),
        'groupTopic' =>
          bgm.postId != null
              ? context.tr('Bangumi 小组回复', 'Bangumi Group Reply')
              : context.tr('Bangumi 小组话题', 'Bangumi Group Topic'),
        'group' =>
          const {'all', 'discover', ''}.contains(bgm.key)
              ? context.tr('Bangumi 小组广场', 'Bangumi Groups')
              : context.tr('Bangumi 小组', 'Bangumi Group'),
        'blog' =>
          bgm.postId != null
              ? context.tr('Bangumi 日志回复', 'Bangumi Blog Reply')
              : context.tr('Bangumi 日志', 'Bangumi Blog'),
        'character' => context.tr('Bangumi 角色', 'Bangumi Character'),
        'person' => context.tr('Bangumi 人物', 'Bangumi Person'),
        'user' => switch (bgm.section) {
          'timeline' => context.tr('Bangumi 时间胶囊', 'Bangumi Timeline'),
          'groups' => context.tr('Bangumi 用户小组', 'Bangumi User Groups'),
          'friends' => context.tr('Bangumi 用户好友', 'Bangumi Friends'),
          'blog' => context.tr('Bangumi 用户日志', 'Bangumi User Blogs'),
          'index' => context.tr('Bangumi 用户目录', 'Bangumi User Indexes'),
          'mono' => context.tr('Bangumi 收藏人物', 'Bangumi Favorites'),
          _ => context.tr('Bangumi 用户', 'Bangumi User'),
        },
        'index' => context.tr('Bangumi 目录', 'Bangumi Index'),
        'calendar' => context.tr('Bangumi 每日放送', 'Bangumi Schedule'),
        'search' => context.tr('Bangumi 搜索', 'Bangumi Search'),
        _ => 'Bangumi',
      };
    }

    final hn = hikarinagi;
    if (hn != null) {
      return switch (hn.entryType) {
        HikarinagiEntryType.lightNovel => context.tr('轻小说', 'Light Novel'),
        HikarinagiEntryType.lightNovelVolume => context.tr(
          '轻小说单行本',
          'LN Volume',
        ),
        HikarinagiEntryType.manga => context.tr('漫画', 'Manga'),
        HikarinagiEntryType.mangaVolume => context.tr('漫画单行本', 'Manga Volume'),
        HikarinagiEntryType.galgame => 'Galgame',
        _ => 'Hikarinagi',
      };
    }

    final al = anilist!;
    return switch (al.page) {
      'anime' => context.tr('AniList 动画', 'AniList Anime'),
      'manga' => context.tr('AniList 漫画', 'AniList Manga'),
      'character' => context.tr('AniList 角色', 'AniList Character'),
      'staff' => context.tr('AniList 制作人员', 'AniList Staff'),
      'studio' => context.tr('AniList 制作公司', 'AniList Studio'),
      'user' => context.tr('AniList 用户', 'AniList User'),
      'thread' =>
        al.commentId != null
            ? context.tr('AniList 讨论评论', 'AniList Comment')
            : context.tr('AniList 讨论串', 'AniList Thread'),
      'forum' => context.tr('AniList 论坛', 'AniList Forum'),
      'activity' => context.tr('AniList 动态', 'AniList Activity'),
      'review' => context.tr('AniList 长评', 'AniList Review'),
      'reviews' => context.tr('AniList 长评列表', 'AniList Reviews'),
      'recommendations' => context.tr('AniList 推荐', 'AniList Picks'),
      'social' || 'home' => context.tr('AniList 社区', 'AniList Social'),
      'notifications' => context.tr('AniList 通知', 'AniList Notifications'),
      'search' => context.tr('AniList 发现', 'AniList Discover'),
      _ => 'AniList',
    };
  }

  /// Concise target identifier when offline title metadata is unavailable.
  /// Returns an empty string for singleton routes (e.g. calendar, forum root)
  /// so callers don't repeat the kind label or leak raw route identifiers.
  String fallbackTargetLabel(BuildContext context) {
    final bgm = bangumi;
    if (bgm != null) {
      return switch (bgm.page) {
        'user' => '@${bgm.key}',
        'group' =>
          const {'all', 'discover', ''}.contains(bgm.key) ? '' : bgm.key,
        'calendar' => '',
        'search' => bgm.key,
        _ => bgm.id > 0 ? '#${bgm.id}' : bgm.key,
      };
    }
    final hn = hikarinagi;
    if (hn != null) {
      return '#${hn.id}';
    }
    final al = anilist!;
    if (al.name.isNotEmpty) {
      return al.page == 'user' ? '@${al.name}' : al.name;
    }
    if (al.id != null) {
      return '#${al.id}';
    }
    if (const {
      'reviews',
      'recommendations',
      'social',
      'home',
      'notifications',
    }.contains(al.page)) {
      return '';
    }
    return al.section;
  }

  /// Synchronous zero-I/O lookup against an already-loaded [TitleIndex].
  /// Returns null immediately if the index has not been unpacked yet so
  /// bottom sheets and banners never block on asset gzip decompression.
  String? peekOfflineTitle(TitleIndex? index, {required bool preferChinese}) {
    if (index == null) return null;
    TitleRow? row;
    final bgm = bangumi;
    if (bgm != null && bgm.page == 'subject' && bgm.id > 0) {
      row = index.peek(bangumi: bgm.id);
    } else {
      final al = anilist;
      if (al != null && al.page == 'anime' && (al.id ?? 0) > 0) {
        row = index.peek(aniList: al.id);
      }
    }
    return _pickTitle(row, preferChinese: preferChinese);
  }

  /// Zero-network lookup against the bundled offline [TitleIndex] for anime
  /// entries so banners/sheets can show real titles immediately.
  Future<String?> resolveOfflineTitle(
    TitleIndex? index, {
    required bool preferChinese,
  }) async {
    if (index == null) return null;
    TitleRow? row;
    final bgm = bangumi;
    if (bgm != null && bgm.page == 'subject' && bgm.id > 0) {
      row = await index.find(bangumi: bgm.id);
    } else {
      final al = anilist;
      if (al != null && al.page == 'anime' && (al.id ?? 0) > 0) {
        row = await index.find(aniList: al.id);
      }
    }
    return _pickTitle(row, preferChinese: preferChinese);
  }

  static String? _pickTitle(TitleRow? row, {required bool preferChinese}) {
    if (row == null) return null;
    if (preferChinese) {
      if (row.nameCn.isNotEmpty) return row.nameCn;
      if (row.nameNative.isNotEmpty) return row.nameNative;
      if (row.nameEnglish.isNotEmpty) return row.nameEnglish;
    } else {
      if (row.bestEnglishTitle.isNotEmpty) return row.bestEnglishTitle;
      if (row.nameNative.isNotEmpty) return row.nameNative;
      if (row.nameCn.isNotEmpty) return row.nameCn;
    }
    return null;
  }

  /// Canonicalizes a single Bangumi, AniList, or Hikarinagi URL (including
  /// `shiori://` and relative deep-link routes) into the same route key used
  /// by clipboard jumps.
  static String? canonicalizeUrl(String raw) {
    final bgm = BangumiLink.parse(raw, relative: true);
    if (bgm != null) return ResolvedClipboardLink.bangumi(bgm).canonicalRoute;
    final hn = HikarinagiLink.parse(raw, relative: true);
    if (hn != null) return ResolvedClipboardLink.hikarinagi(hn).canonicalRoute;
    final al = AniListLink.parse(raw, relative: true);
    if (al != null) {
      return ResolvedClipboardLink.anilist(al, rawUrl: raw).canonicalRoute;
    }
    return null;
  }

  static const _aniListMediaTabs = {
    'characters',
    'staff',
    'reviews',
    'stats',
    'social',
    'recommendations',
  };

  static const _allowedQueryKeys = {
    'search',
    'category',
    'sort',
    'year',
    'season',
    'format',
    'status',
    'genres',
    'tags',
    'country',
    'source',
    'isAdult',
    'page',
  };

  static String _canonicalAniListUrl(AniListLink link) {
    final isMediaTab =
        (link.page == 'anime' || link.page == 'manga') &&
        _aniListMediaTabs.contains(link.section);
    final stats = link.page == 'user' && link.section == 'stats'
        ? link.stats
        : null;
    final statsKind = stats?.kind;
    final statsGroup = stats?.group;
    final statsSuffix = statsKind != null
        ? '/${statsKind.name}'
              '${statsGroup != null ? '/${statsGroup.name.toLowerCase()}' : ''}'
        : '';
    final base = switch (link.page) {
      'thread' =>
        link.commentId != null
            ? '/forum/thread/${link.id}/comment/${link.commentId}'
            : '/forum/thread/${link.id}',
      'forum' => link.section.isEmpty ? '/forum' : '/forum/${link.section}',
      'user' =>
        link.section.isEmpty
            ? '/user/${Uri.encodeComponent(link.name)}'
            : '/user/${Uri.encodeComponent(link.name)}/${link.section}$statsSuffix',
      'search' =>
        '/search/${link.name}'
            '${link.section.isEmpty ? '' : '/${link.section}'}',
      'reviews' ||
      'social' ||
      'recommendations' ||
      'home' ||
      'notifications' => '/${link.page}',
      'anime' || 'manga' =>
        '/${link.page}/${link.id}${isMediaTab ? '/${link.section}' : ''}',
      _ => '/${link.page}/${link.id}',
    };
    if (link.query.isEmpty) return 'https://anilist.co$base';
    final filteredKeys =
        link.query.keys.where(_allowedQueryKeys.contains).toList()..sort();
    if (filteredKeys.isEmpty) return 'https://anilist.co$base';
    return Uri(
      scheme: 'https',
      host: 'anilist.co',
      path: base,
      queryParameters: {for (final k in filteredKeys) k: link.query[k]!},
    ).toString();
  }
}

/// Snapshot returned by [ClipboardLinkDetector.inspectClipboard] so callers
/// can verify navigation readiness before committing the clip as consumed.
typedef ClipboardDetection = ({
  String raw,
  String digest,
  String? token,
  List<ResolvedClipboardLink> links,
});

/// Lightweight, event-driven clipboard scanner for Bangumi & AniList links.
///
/// Designed for minimal overhead and OS privacy hygiene:
/// - Never polls or runs background timers.
/// - On Android & iOS, probes native clipboard metadata first (window focus /
///   timestamp / `EXTRA_IS_SENSITIVE` / `changeCount` / `detectPatterns`)
///   so unchanged or non-URL clips never trigger system paste prompts/toasts.
/// - Persists only a SHA-256 digest + opaque OS clip token so the same link
///   triggers auto-jump at most once even across app restarts.
/// - Applies O(1) length caps and lowercase host pre-filters before regex.
class ClipboardLinkDetector {
  ClipboardLinkDetector({
    Future<String?> Function(String? lastToken)? probeClip,
    Future<bool> Function()? hasStrings,
    Future<String?> Function()? readText,
    String? Function()? loadPersistedDigest,
    String? Function()? loadPersistedToken,
    void Function(String? digest, String? token)? savePersistedFingerprint,
    DateTime Function()? now,
    this.cooldown = const Duration(milliseconds: 800),
  }) : _probeClip =
           probeClip ??
           (hasStrings != null
               ? (_) async => (await hasStrings()) ? '' : null
               : _defaultProbeClip),
       _readText = readText ?? _defaultReadText,
       _loadPersistedDigest = loadPersistedDigest,
       _loadPersistedToken = loadPersistedToken,
       _savePersistedFingerprint = savePersistedFingerprint,
       _now = now ?? DateTime.now;

  static const int maxClipboardLength = 4096;
  static const int maxExtractedLinks = 8;
  static const _probeChannel = MethodChannel(
    'io.shiori.nouveau.shiori/clipboard',
  );
  static const _unknownToken = 'a:unknown';
  static const pendingFocusToken = 'pending_focus';

  static VoidCallback? _windowFocusListener;
  static void Function(String digest)? _selfCopyDigestHook;

  /// Registers a callback invoked when Android's `Activity.onWindowFocusChanged(true)`
  /// fires (e.g. after Recents zoom-in, gesture bar, or floating window return).
  static void setWindowFocusListener(VoidCallback? onFocused) {
    _windowFocusListener = onFocused;
    if (onFocused == null) {
      _probeChannel.setMethodCallHandler(null);
      return;
    }
    _probeChannel.setMethodCallHandler((call) async {
      if (call.method == 'windowFocused') {
        _windowFocusListener?.call();
      }
    });
  }

  /// Registers an optional persistence hook invoked whenever Shiori itself
  /// copies text via [ignoreText], preventing self-bounce even after restart.
  static void setSelfCopyDigestHook(void Function(String digest)? hook) {
    _selfCopyDigestHook = hook;
  }

  // Bounded ring of self-copied strings (e.g. from ShioriShare) so copying a
  // link inside Shiori never prompts the user to jump back to it on resume.
  static final List<String> _ignoredSelfCopies = <String>[];
  static const int _maxIgnoredCopies = 8;

  static String _normalizeRaw(String raw) =>
      raw.replaceAll('\r\n', '\n').replaceAll('\r', '\n').trim();

  /// Returns a privacy-safe SHA-256 hex digest of normalized clipboard text.
  static String fingerprint(String raw) =>
      sha256.convert(utf8.encode(_normalizeRaw(raw))).toString();

  static void ignoreText(String text) {
    final normalized = _normalizeRaw(text);
    if (normalized.isEmpty) return;
    _ignoredSelfCopies.remove(normalized);
    _ignoredSelfCopies.add(normalized);
    if (_ignoredSelfCopies.length > _maxIgnoredCopies) {
      _ignoredSelfCopies.removeAt(0);
    }
    _selfCopyDigestHook?.call(fingerprint(normalized));
  }

  @visibleForTesting
  static void clearIgnoredCopies() => _ignoredSelfCopies.clear();

  static final _candidateUrl = RegExp(
    r'''(?:(?:https?|shiori)://|(?<![\w./@:-])(?:(?:www|m|next)\.)?(?:bgm\.tv|bangumi\.tv|chii\.in|anilist\.co|hikarinagi\.org)/)[^\s<>"'“”‘’《》【】（）「」『』〔〕，。、：；！？]+''',
    caseSensitive: false,
  );
  static final _trailingPunct = RegExp(r'[\])},.;；!?！？、：]+$');
  static final _nonAscii = RegExp(r'[^\x21-\x7E]');

  static bool _mightContainSupportedHost(String raw) {
    final lower = raw.toLowerCase();
    return lower.contains('bgm.tv') ||
        lower.contains('bangumi.tv') ||
        lower.contains('chii.in') ||
        lower.contains('anilist.co') ||
        lower.contains('hikarinagi.org') ||
        lower.contains('shiori://');
  }

  static ResolvedClipboardLink? _tryResolveCandidate(String candidate) {
    if (candidate.isEmpty) return null;
    if (candidate.indexOf('://') != candidate.lastIndexOf('://')) return null;
    final bgm = BangumiLink.parse(candidate);
    if (bgm != null) return ResolvedClipboardLink.bangumi(bgm);
    final hn = HikarinagiLink.parse(candidate);
    if (hn != null) return ResolvedClipboardLink.hikarinagi(hn);
    final al = AniListLink.parse(candidate);
    if (al != null) return ResolvedClipboardLink.anilist(al, rawUrl: candidate);
    return null;
  }

  /// Extracts up to [maxLinks] distinct, validated Bangumi/AniList links from
  /// either a raw URL or mixed chat/share text.
  ///
  /// Rejects any text containing OAuth credentials/tokens or oversized blobs.
  static List<ResolvedClipboardLink> extractLinks(
    String raw, {
    int maxLinks = maxExtractedLinks,
  }) {
    final trimmed = _normalizeRaw(raw);
    if (trimmed.isEmpty || trimmed.length > maxClipboardLength) {
      return const [];
    }
    if (!_mightContainSupportedHost(trimmed)) return const [];
    if (BangumiLink.sensitive(trimmed)) return const [];

    final seen = <String>{};
    final out = <ResolvedClipboardLink>[];
    for (final match in _candidateUrl.allMatches(trimmed)) {
      final candidate = match[0]!.replaceFirst(_trailingPunct, '');
      var resolved = _tryResolveCandidate(candidate);
      // Handle CJK text glued directly after a URL without a space or
      // punctuation (e.g. "https://bgm.tv/subject/458742这部番超好看").
      if (resolved == null && _nonAscii.hasMatch(candidate)) {
        final asciiPrefix = candidate
            .split(_nonAscii)
            .first
            .replaceFirst(_trailingPunct, '');
        resolved = _tryResolveCandidate(asciiPrefix);
      }
      if (resolved != null && seen.add(resolved.canonicalRoute)) {
        out.add(resolved);
        if (out.length >= maxLinks) break;
      }
    }
    return out;
  }

  final Future<String?> Function(String? lastToken) _probeClip;
  final Future<String?> Function() _readText;
  final String? Function()? _loadPersistedDigest;
  final String? Function()? _loadPersistedToken;
  final void Function(String? digest, String? token)? _savePersistedFingerprint;
  final DateTime Function() _now;
  final Duration cooldown;

  bool _checking = false;
  bool _hydratedPersisted = false;
  DateTime? _lastCheckedAt;
  String? _lastProbeToken;
  String? _lastProcessedDigest;
  String? _lastHandledCanonical;

  static Future<String?> _defaultProbeClip(String? lastToken) async {
    try {
      return await _probeChannel.invokeMethod<String>('probeText', {
        'lastToken': lastToken,
      });
    } on MissingPluginException {
      return (await _defaultHasStrings()) ? '' : null;
    } on PlatformException {
      return (await _defaultHasStrings()) ? '' : null;
    }
  }

  static Future<bool> _defaultHasStrings() async {
    try {
      return await Clipboard.hasStrings();
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  static Future<String?> _defaultReadText() async {
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      return data?.text;
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  String? _cacheableToken(String? token) {
    if (token == null ||
        token.isEmpty ||
        token == _unknownToken ||
        token == pendingFocusToken) {
      return null;
    }
    return token;
  }

  void _recordToken(String? token) {
    final valid = _cacheableToken(token);
    if (valid != null) _lastProbeToken = valid;
  }

  void _persist({String? digest, String? token}) {
    final validToken = _cacheableToken(token);
    if ((digest == null || digest.isEmpty) && validToken == null) return;
    _savePersistedFingerprint?.call(digest, validToken);
  }

  /// Hydrates the last consumed clipboard digest & native token from storage
  /// once the app store finishes initializing.
  void restorePersistedFingerprint() {
    final persistedDigest = _loadPersistedDigest?.call();
    final persistedToken = _loadPersistedToken?.call();
    if (_lastProcessedDigest == null &&
        persistedDigest != null &&
        persistedDigest.isNotEmpty) {
      _lastProcessedDigest = persistedDigest;
      _hydratedPersisted = true;
    }
    if (_lastProbeToken == null &&
        persistedToken != null &&
        persistedToken.isNotEmpty) {
      _lastProbeToken = persistedToken;
      _hydratedPersisted = true;
    }
  }

  /// Probes clipboard metadata and reads text only when the clip changed and
  /// may contain a link. Does NOT mark non-empty detections as consumed until
  /// the caller invokes [commitDetection], preventing lost links when a modal
  /// or player route opens concurrently.
  Future<ClipboardDetection?> inspectClipboard({bool force = false}) async {
    if (_checking) return null;
    if (!_hydratedPersisted) restorePersistedFingerprint();
    final now = _now();
    if (!force &&
        _lastCheckedAt != null &&
        now.difference(_lastCheckedAt!) < cooldown) {
      return null;
    }
    _checking = true;
    _lastCheckedAt = now;
    try {
      final token = await _probeClip(_lastProbeToken);
      if (token == null) return null;
      if (token == pendingFocusToken) {
        // Window focus hasn't settled yet (e.g. Android Recents animation).
        // Do not burn cooldown so the subsequent windowFocused callback runs immediately.
        _lastCheckedAt = null;
        return null;
      }
      final cacheableToken = _cacheableToken(token);
      if (cacheableToken != null && cacheableToken == _lastProbeToken) {
        return null;
      }
      final text = await _readText();
      if (text == null) return null;
      final normalized = _normalizeRaw(text);
      if (normalized.isEmpty) {
        _recordToken(token);
        _persist(token: token);
        return null;
      }
      final digest = fingerprint(normalized);
      if (digest == _lastProcessedDigest) {
        _recordToken(token);
        _persist(token: token);
        return null;
      }
      if (_ignoredSelfCopies.contains(normalized)) {
        _lastProcessedDigest = digest;
        _recordToken(token);
        _persist(digest: digest, token: token);
        return null;
      }
      final links = extractLinks(normalized);
      if (links.isEmpty) {
        _lastProcessedDigest = digest;
        _lastHandledCanonical = null;
        _recordToken(token);
        _persist(digest: digest, token: token);
        return null;
      }
      if (links.length == 1 &&
          _lastHandledCanonical != null &&
          links.first.canonicalRoute == _lastHandledCanonical) {
        _lastProcessedDigest = digest;
        _recordToken(token);
        _persist(digest: digest, token: token);
        return null;
      }
      return (raw: normalized, digest: digest, token: token, links: links);
    } finally {
      _checking = false;
    }
  }

  /// Marks a [ClipboardDetection] returned by [inspectClipboard] as consumed
  /// and persists its SHA-256 fingerprint so it triggers at most once.
  void commitDetection(ClipboardDetection detection) {
    _lastProcessedDigest = detection.digest;
    _recordToken(detection.token);
    _persist(digest: detection.digest, token: detection.token);
    if (detection.links.length == 1) {
      _lastHandledCanonical = detection.links.first.canonicalRoute;
    } else {
      _lastHandledCanonical = null;
    }
  }

  /// Convenience helper that inspects and immediately commits any found links.
  Future<List<ResolvedClipboardLink>> checkClipboard({
    bool force = false,
  }) async {
    final detection = await inspectClipboard(force: force);
    if (detection == null) return const [];
    commitDetection(detection);
    return detection.links;
  }

  void markHandled(String raw, {String? token}) {
    final normalized = _normalizeRaw(raw);
    String? digest;
    if (normalized.isNotEmpty) {
      digest = fingerprint(normalized);
      _lastProcessedDigest = digest;
      final canonical = ResolvedClipboardLink.canonicalizeUrl(normalized);
      if (canonical != null) _lastHandledCanonical = canonical;
    }
    _recordToken(token);
    _persist(digest: digest, token: token);
  }

  /// Clears the burst cooldown when leaving the foreground so a fast
  /// switch-out -> copy -> switch-back always runs a fresh check on resume.
  void onBackgrounded() {
    _lastCheckedAt = null;
  }
}
