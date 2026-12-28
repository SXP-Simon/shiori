import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/models/anime_models.dart';

/// Public, non-secret identifiers. Never use an expiring media URL, a user
/// preference, or a row's current position as a cache or playback key.
String sourceDigest(List<Object?> fields) =>
    sha256.convert(utf8.encode(jsonEncode(fields))).toString();

List<String> sourceTitles(AnimeDetail detail) => <String>{
  for (final title in [
    detail.enTitle,
    detail.jpTitle,
    detail.altTitle,
    ...detail.aliases,
    detail.nativeTitle,
    detail.romajiTitle,
  ])
    if (title.trim().isNotEmpty) title.trim(),
}.toList(growable: false);

enum SourceIssue {
  network,
  offline,
  timeout,
  tls,
  redirect,
  blocked,
  limited,
  verification,
  invalid,
  unavailable,
  unsupported,
  cancelled,
  missing,
}

/// Carries no request, URLs, headers, or raw network error into UI or logs.
class SourceFailure implements Exception {
  const SourceFailure(this.issue);

  final SourceIssue issue;

  @override
  String toString() => 'SourceFailure(${issue.name})';

  String message(AppLanguage language) => switch (issue) {
    SourceIssue.network => language.tr('无法连接此站点', 'Could not reach this site'),
    SourceIssue.offline => language.tr(
      '网络已断开，请联网后重试',
      'You appear to be offline',
    ),
    SourceIssue.timeout => language.tr('此站点响应超时', 'This site timed out'),
    SourceIssue.tls => language.tr(
      'HTTPS 安全连接失败，请检查系统时间和代理的证书设置',
      'HTTPS connection failed. Check the device clock and proxy certificates.',
    ),
    SourceIssue.redirect => language.tr(
      '目录跳转到了其他地址，已停止读取',
      'The catalog redirected to another address. Loading stopped.',
    ),
    SourceIssue.blocked => language.tr(
      '访问受限或地址不安全',
      'Access denied or unsafe address',
    ),
    SourceIssue.limited => language.tr(
      '站点限流，请稍后再试',
      'Too many requests. Try again later.',
    ),
    SourceIssue.verification => language.tr(
      '站点要求登录或验证',
      'Sign-in or verification required',
    ),
    SourceIssue.invalid => language.tr(
      '规则或站点数据格式有误',
      'Invalid rule or site response',
    ),
    SourceIssue.unavailable => language.tr('此源暂时不可用', 'Source unavailable'),
    SourceIssue.unsupported => language.tr(
      '暂不支持此格式或动态网页',
      'Unsupported format or dynamic page',
    ),
    SourceIssue.cancelled => language.tr('已取消', 'Cancelled'),
    SourceIssue.missing => language.tr('未匹配到正片', 'No matching episodes'),
  };
}

/// Never include the resolved addresses or URL in user-visible errors.
class NonPublicSourceAddress extends SourceFailure {
  const NonPublicSourceAddress() : super(SourceIssue.blocked);

  @override
  String message(AppLanguage language) => language.tr(
    '域名解析到了非公网地址。若使用代理，请为此站点关闭 Fake-IP 后重试。',
    'The host resolved to a non-public address. If using a proxy, disable Fake-IP for this site and retry.',
  );
}

/// Cross-origin redirect to a validated public HTTPS host (for example when a
/// site migrates domains such as `.xyz` → `.cc`). Retains [SourceIssue.blocked]
/// so SSRF and same-origin boundaries stay unchanged while giving an actionable hint.
class SourceHostMigrated extends SourceFailure {
  const SourceHostMigrated(this.targetHost) : super(SourceIssue.blocked);

  final String targetHost;

  @override
  String message(AppLanguage language) => language.tr(
    '站点已跳转至新域名 $targetHost，为安全起见已停止读取。请检查订阅更新。',
    'This site redirected to $targetHost. Loading stopped for safety; check for a subscription update.',
  );
}

/// The API refused the episode lookup itself, before selecting a channel.
/// Other channels using this exact request cannot fix it. A denial from a
/// particular media server, on the other hand, applies only to that stream.
class EpisodeLookupRefused extends SourceFailure {
  const EpisodeLookupRefused(super.issue)
    : assert(issue == SourceIssue.limited || issue == SourceIssue.verification);
}

class SourceRoad {
  const SourceRoad({
    required this.id,
    required this.sourceId,
    required this.sourceName,
    required this.title,
    required this.detailUrl,
    required this.name,
    required this.episodes,
    required this.priority,
    this.tier,
    this.rememberable = true,
  });

  /// Includes the source revision, subject on that site, and stable channel.
  final String id;
  final String sourceId;
  final String sourceName;
  final String title;
  final String detailUrl;
  final String name;
  final int priority;

  /// Effective channel/source tier (`0..6`), where `5` and `6` indicate
  /// demoted channels (e.g. ad-injected or unstable mirrors).
  final int? tier;

  bool get demoted => (tier ?? 0) >= 5;

  /// Indistinguishable channels may be tried, but never carried between episodes.
  final bool rememberable;

  /// In-memory only. Keys are real episode numbers, not playlist positions.
  /// JSON API rules keep opaque episode IDs. Other rules use URLs or a
  /// placeholder requesting a new short-lived link at playback time.
  final Map<int, String> episodes;
}

class SourceBatch {
  const SourceBatch({
    required this.sourceId,
    required this.sourceName,
    required this.priority,
    this.roads = const [],
    this.failure,
  });

  final String sourceId;
  final String sourceName;
  final int priority;
  final List<SourceRoad> roads;
  final SourceFailure? failure;
}

class SourceHit {
  const SourceHit({
    required this.sourceId,
    required this.title,
    required this.reference,
  });

  final String sourceId;
  final String title;
  final String reference;

  static final _itemKey = RegExp(
    r'^(?:id|vod_id|subject_id|vid|slug|aid)$',
    caseSensitive: false,
  );

  /// Distinguish same-name results using public numeric IDs. Other query
  /// values, in particular temporary signatures, are not exposed in the UI.
  String get hint {
    final uri = Uri.tryParse(reference);
    if (uri == null || !uri.hasAuthority) return '#$reference';
    final key = uri.queryParameters.entries
        .where(
          (e) =>
              _itemKey.hasMatch(e.key) &&
              RegExp(r'^\d{1,18}$').hasMatch(e.value),
        )
        .firstOrNull;
    return '${uri.host}${uri.path}${key == null ? '' : ' · #${key.value}'}';
  }

  /// Query signatures are not stable identifiers. Only item-like parameters
  /// may distinguish two pages which otherwise share a path.
  String get identity {
    final uri = Uri.tryParse(reference);
    if (uri == null || !uri.hasScheme) {
      return sourceDigest([sourceId, reference]);
    }
    final ids =
        uri.queryParameters.entries
            .where((entry) => _itemKey.hasMatch(entry.key))
            .map((e) => [e.key, e.value])
            .toList()
          ..sort((a, b) => a.first.compareTo(b.first));
    return sourceDigest([sourceId, uri.origin, uri.path, ids]);
  }
}
