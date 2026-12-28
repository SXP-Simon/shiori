/// Unified T0–T6 reference tiers aligning Animeko upstream quality/ad weights,
/// Kazumi overlapping sites, and empirical Mainland direct-access observations.
///
/// Tier semantics follow the `animeko-subs` convention:
/// - `0`: Primary flagship (1080P+, clean streams, fast direct access)
/// - `1`: High-priority backup (wide coverage, fast startup)
/// - `2`: Solid secondary (reliable 1080P or strong catalog coverage)
/// - `3`: General fallback (WebView-dependent or lower bitrate)
/// - `4`: Low-priority fallback (ad risk, unstable, or currently gated by verification)
/// - `5`: Demoted channel (known ad injection or degraded quality)
/// - `6`: Heavily demoted / unavailable (broken server, TLS failure, or dead selectors)
const int defaultFallbackTier = 3;

/// Channels rated at or above this tier are tried only after clean channels
/// across enabled sources have been exhausted.
const int demotedChannelTier = 5;

String _normKey(String raw) => raw.trim().toLowerCase();

/// Reference tiers keyed by normalized Animeko `id`, Kazumi `name`, or source
/// display name. Rules with an explicit upstream `arguments.tier` keep their
/// upstream value accessible via `SourceEntry.upstreamTier`, while
/// [recommendedSourceTier] provides the unified cross-catalog ranking.
const Map<String, int> _referenceTierByIdOrName = {
  // T0: Flagship native 1080P, clean streams (D0)
  'girigirilove': 0,
  'girigiri-ai-dongman': 0,
  'girigiri愛動漫': 0,
  'girigiri爱动漫': 0,
  'xifan-dongman-next': 0,
  '稀饭动漫 next': 0,

  // T1: Wide coverage (including niche/older shows), fast startup
  '2k-dongman': 1,
  '2k动漫': 1,

  // T2: Strong empirical 1080P or fast API / Desktop-UA WebView sources
  'jibi-dongman': 2,
  '叽哔动漫': 2,
  'fanqie-dongman': 2,
  '番茄动漫': 2,
  'cyfz': 2,
  'qisefan': 2,
  '七色番': 2,
  '7sefun': 2,
  'lumanman': 2,
  '路漫漫': 2,
  'lmm': 2,
  'zakoway': 2,

  // T3: High-coverage WebView fallbacks & lower-bitrate native fallbacks
  'senzhiwu-dongman': 3,
  '森之屋动漫': 3,
  'dm84': 3,
  'lzizy': 3,
  'fantuan': 3,
  'yinghua-dongman': 3,
  '樱花动漫': 3,

  // T4: Low-priority fallbacks (ad risk, flaky, or verification-gated)
  'yingshi-senlin': 4,
  '影视森林': 4,
  'mifun': 4,
  'dida-yingshi': 4,
  '嘀嗒影视': 4,
  'ciyuan-fangzhou': 4,
  '次元方舟': 4,
  'anime7': 4,
  'e-acg': 4,
  'qukanba': 4,
  '去看吧': 4,
  'xinyouku': 4,
  '新优酷': 4,
  'rebo-zhijia': 4,
  '热播之家': 4,
  'dilidili': 4,
  '嘀哩嘀哩': 4,
  'aniwatch': 4,
  'age': 4,
  'dalvdm': 4,
  'mutefun': 4,
  'xzh': 4,
  'hanime1-1080p': 4,
  'hanime1_1080p': 4,
  'hanime1-720p': 4,
  'hanime1_720p': 4,

  // T6: Currently unavailable / broken upstream (500, TLS failure, timeouts)
  'xifan-dongman': 6,
  '稀饭动漫': 6,
  'moonci': 6,
  'dongman-gongheguo': 6,
  '动漫共和国': 6,
  'haixing-dongman': 6,
  '海星动漫': 6,
};

/// Secondary lookup by canonical host so renamed mirrors or Kazumi/Animeko
/// duplicates of the same site align cleanly.
const Map<String, int> _referenceTierByHost = {
  'bg.girigirilove.com': 0,
  'anime.girigirilove.com': 0,
  'api.xifanacg.com': 0,
  'www.mutefun.tv': 1,
  'www.lmm21.com': 2,
  'www.qkacg.top': 4,
  'dm1.xfdm.pro': 6,
};

/// Returns the unified reference tier (`0..6`) for a known Animeko or Kazumi
/// source, falling back to its explicit [upstreamTier] when unknown.
int? recommendedSourceTier({
  String? ruleId,
  required String name,
  String? host,
  int? upstreamTier,
}) {
  if (ruleId != null && ruleId.trim().isNotEmpty) {
    final byId = _referenceTierByIdOrName[_normKey(ruleId)];
    if (byId != null) return byId;
  }
  final byName = _referenceTierByIdOrName[_normKey(name)];
  if (byName != null) return byName;
  if (host != null && host.trim().isNotEmpty) {
    final byHost = _referenceTierByHost[_normKey(host)];
    if (byHost != null) return byHost;
  }
  return upstreamTier;
}

/// Formats a tier value (`0..6`) as a compact badge label such as `T0`.
String formatSourceTier(int tier) => 'T${tier.clamp(0, 6)}';
