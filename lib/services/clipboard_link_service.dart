import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'package:shiori/data/anilist/anilist_link.dart';
import 'package:shiori/data/bangumi_bridge.dart';
import 'package:shiori/data/title_index.dart';
import 'package:shiori/l10n/app_language.dart';

/// A single validated Bangumi or AniList link extracted from clipboard text.
@immutable
class ResolvedClipboardLink {
  const ResolvedClipboardLink.bangumi(this.bangumi)
    : anilist = null,
      rawUrl = '';

  const ResolvedClipboardLink.anilist(this.anilist, {required this.rawUrl})
    : bangumi = null;

  final BangumiLink? bangumi;
  final AniListLink? anilist;
  final String rawUrl;

  bool get isBangumi => bangumi != null;
  bool get isAniList => anilist != null;

  /// Canonical deduplication & route key so identical targets aren't pushed
  /// twice even when copied from different domains (e.g. bgm.tv vs chii.in).
  String get canonicalRoute {
    final bgm = bangumi;
    if (bgm != null) return bgm.siteUrl;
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
  String fallbackTargetLabel(BuildContext context) {
    final bgm = bangumi;
    if (bgm != null) {
      return switch (bgm.page) {
        'user' => '@${bgm.key}',
        'group' =>
          const {'all', 'discover', ''}.contains(bgm.key)
              ? context.tr('全部小组', 'All groups')
              : bgm.key,
        'calendar' => context.tr('每日放送表', 'Broadcast calendar'),
        'search' => bgm.key,
        _ => bgm.id > 0 ? '#${bgm.id}' : bgm.key,
      };
    }
    final al = anilist!;
    if (al.name.isNotEmpty) {
      return al.page == 'user' ? '@${al.name}' : al.name;
    }
    if (al.id != null) {
      return '#${al.id}';
    }
    return al.section.isNotEmpty ? al.section : al.page;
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

  static const _aniListMediaTabs = {
    'characters',
    'staff',
    'reviews',
    'stats',
    'social',
    'recommendations',
  };

  static String _canonicalAniListUrl(AniListLink link) {
    final isMediaTab =
        (link.page == 'anime' || link.page == 'manga') &&
        _aniListMediaTabs.contains(link.section);
    final base = switch (link.page) {
      'thread' =>
        link.commentId != null
            ? '/forum/thread/${link.id}/comment/${link.commentId}'
            : '/forum/thread/${link.id}',
      'forum' => link.section.isEmpty ? '/forum' : '/forum/${link.section}',
      'user' =>
        link.section.isEmpty
            ? '/user/${Uri.encodeComponent(link.name)}'
            : '/user/${Uri.encodeComponent(link.name)}/${link.section}',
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
    return Uri(
      scheme: 'https',
      host: 'anilist.co',
      path: base,
      queryParameters: link.query,
    ).toString();
  }
}

/// Lightweight, event-driven clipboard scanner for Bangumi & AniList links.
///
/// Designed for minimal overhead:
/// - Never polls or runs background timers.
/// - Checks [Clipboard.hasStrings] before reading text.
/// - Applies O(1) length caps and lowercase host pre-filters before regex.
/// - Deduplicates repeated clipboard reads and suppresses self-copied links.
class ClipboardLinkDetector {
  ClipboardLinkDetector({
    Future<bool> Function()? hasStrings,
    Future<String?> Function()? readText,
    DateTime Function()? now,
    this.cooldown = const Duration(milliseconds: 800),
  }) : _hasStrings = hasStrings ?? _defaultHasStrings,
       _readText = readText ?? _defaultReadText,
       _now = now ?? DateTime.now;

  static const int maxClipboardLength = 4096;
  static const int maxExtractedLinks = 8;

  // Bounded ring of self-copied strings (e.g. from ShioriShare) so copying a
  // link inside Shiori never prompts the user to jump back to it on resume.
  static final List<String> _ignoredSelfCopies = <String>[];
  static const int _maxIgnoredCopies = 8;

  static void ignoreText(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;
    _ignoredSelfCopies.remove(trimmed);
    _ignoredSelfCopies.add(trimmed);
    if (_ignoredSelfCopies.length > _maxIgnoredCopies) {
      _ignoredSelfCopies.removeAt(0);
    }
  }

  @visibleForTesting
  static void clearIgnoredCopies() => _ignoredSelfCopies.clear();

  static final _candidateUrl = RegExp(
    r'''(?:(?:https?|shiori)://|(?<![\w./@:-])(?:(?:www|m|next)\.)?(?:bgm\.tv|bangumi\.tv|chii\.in|anilist\.co)/)[^\s<>"'“”‘’《》【】（）「」，。]+''',
    caseSensitive: false,
  );
  static final _trailingPunct = RegExp(r'[\])},.;；!?！？]+$');

  static bool _mightContainSupportedHost(String raw) {
    final lower = raw.toLowerCase();
    return lower.contains('bgm.tv') ||
        lower.contains('bangumi.tv') ||
        lower.contains('chii.in') ||
        lower.contains('anilist.co') ||
        lower.contains('shiori://');
  }

  /// Extracts up to [maxLinks] distinct, validated Bangumi/AniList links from
  /// either a raw URL or mixed chat/share text.
  ///
  /// Rejects any text containing OAuth credentials/tokens or oversized blobs.
  static List<ResolvedClipboardLink> extractLinks(
    String raw, {
    int maxLinks = maxExtractedLinks,
  }) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty || trimmed.length > maxClipboardLength) {
      return const [];
    }
    if (!_mightContainSupportedHost(trimmed)) return const [];
    if (BangumiLink.sensitive(trimmed)) return const [];

    final seen = <String>{};
    final out = <ResolvedClipboardLink>[];
    for (final match in _candidateUrl.allMatches(trimmed)) {
      var candidate = match[0]!.replaceFirst(_trailingPunct, '');
      if (candidate.isEmpty) continue;
      if (candidate.indexOf('://') != candidate.lastIndexOf('://')) continue;

      final bgm = BangumiLink.parse(candidate);
      if (bgm != null) {
        final resolved = ResolvedClipboardLink.bangumi(bgm);
        if (seen.add(resolved.canonicalRoute)) {
          out.add(resolved);
          if (out.length >= maxLinks) break;
        }
        continue;
      }

      final al = AniListLink.parse(candidate);
      if (al != null) {
        final resolved = ResolvedClipboardLink.anilist(al, rawUrl: candidate);
        if (seen.add(resolved.canonicalRoute)) {
          out.add(resolved);
          if (out.length >= maxLinks) break;
        }
      }
    }
    return out;
  }

  final Future<bool> Function() _hasStrings;
  final Future<String?> Function() _readText;
  final DateTime Function() _now;
  final Duration cooldown;

  bool _checking = false;
  DateTime? _lastCheckedAt;
  String? _lastProcessedRaw;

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

  /// Reads the clipboard once (respecting cooldown, deduplication, and
  /// self-copy suppression) and returns any newly detected valid links.
  Future<List<ResolvedClipboardLink>> checkClipboard({
    bool force = false,
  }) async {
    if (_checking) return const [];
    final now = _now();
    if (!force &&
        _lastCheckedAt != null &&
        now.difference(_lastCheckedAt!) < cooldown) {
      return const [];
    }
    _checking = true;
    _lastCheckedAt = now;
    try {
      if (!await _hasStrings()) return const [];
      final text = await _readText();
      if (text == null) return const [];
      final trimmed = text.trim();
      if (trimmed.isEmpty) return const [];
      if (trimmed == _lastProcessedRaw) return const [];
      if (_ignoredSelfCopies.contains(trimmed)) {
        _lastProcessedRaw = trimmed;
        return const [];
      }
      _lastProcessedRaw = trimmed;
      return extractLinks(trimmed);
    } finally {
      _checking = false;
    }
  }

  void markHandled(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isNotEmpty) _lastProcessedRaw = trimmed;
  }

  /// Clears the burst cooldown when leaving the foreground so a fast
  /// switch-out -> copy -> switch-back always runs a fresh check on resume.
  void onBackgrounded() {
    _lastCheckedAt = null;
  }
}
