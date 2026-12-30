/// Animeko-inspired R18 / NSFW content restriction mode.
///
/// Defaults to [NsfwMode.hide] so age-restricted entries and rating filters
/// stay hidden until the user explicitly opts in with an 18+ confirmation.
enum NsfwMode {
  /// Default: strictly exclude all R18 / NSFW entries and hide rating filter
  /// options in search/explore.
  hide,

  /// Allow R18 / NSFW entries in search, explore, and details, while veiling
  /// sensitive covers with a frosted `R18` blur mask until tapped.
  blur,

  /// Show R18 / NSFW entries and covers directly with an `R18` tag indicator.
  show;

  /// Whether R18 / NSFW restriction is strictly active (default).
  bool get restricted => this == NsfwMode.hide;

  /// Whether R18 / NSFW covers should be blurred behind a frosted veil.
  bool get blurCovers => this == NsfwMode.blur;

  /// Whether R18 / NSFW entries may appear when browsing or searching.
  bool get allowAdult => this != NsfwMode.hide;

  String get storageKey => name;

  static NsfwMode parse(String? raw) => switch (raw?.trim().toLowerCase()) {
    'blur' => NsfwMode.blur,
    'show' => NsfwMode.show,
    _ => NsfwMode.hide,
  };
}

/// Resolves the effective `nsfw` / `isAdult` API filter parameter following
/// Animeko's precedence rule (PR #3540):
///
/// - When [mode] is [NsfwMode.hide], ALWAYS returns `false` (even if [r18Only]
///   was previously selected), preventing any bypass of the restriction.
/// - Otherwise, when [r18Only] is `true`, returns `true` (query only R18).
/// - Otherwise returns `null` (do not constrain the rating filter).
bool? resolveAdultQueryFilter({required NsfwMode mode, required bool r18Only}) {
  if (mode.restricted) return false;
  if (r18Only) return true;
  return null;
}
