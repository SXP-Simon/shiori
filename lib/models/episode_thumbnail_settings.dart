import 'package:flutter/foundation.dart';

/// Third-party fallback source for episode stills after AniList
/// `streamingEpisodes` has been checked first.
enum EpisodeThumbnailProvider {
  /// Only use AniList `streamingEpisodes`; never contact third-party services.
  none,

  /// Try AniList first, then fill missing episodes from `api.ani.zip`.
  aniZip,

  /// Try AniList first, then fill missing episodes from user-configured TMDB.
  tmdb,
}

/// User-configurable episode still resolution preferences.
///
/// Stored locally on the device. API keys are never logged or transmitted to
/// any host other than the selected provider itself.
@immutable
class EpisodeThumbnailSettings {
  const EpisodeThumbnailSettings({
    this.enabled = true,
    this.provider = EpisodeThumbnailProvider.aniZip,
    this.tmdbApiKey = '',
  });

  /// Master switch. When `false`, Shiori skips all episode still network
  /// requests and hides thumbnail photos on episode cards.
  final bool enabled;

  /// Fallback provider queried only after AniList `streamingEpisodes`.
  final EpisodeThumbnailProvider provider;

  /// Optional user-supplied TMDB v3 API key or v4 Read Access Token.
  final String tmdbApiKey;

  /// Whether [tmdbApiKey] contains a non-empty trimmed value.
  bool get hasTmdbKey => tmdbApiKey.trim().isNotEmpty;

  /// Whether a third-party provider is currently enabled and runnable.
  bool get usesThirdParty =>
      enabled &&
      (provider == EpisodeThumbnailProvider.aniZip ||
          (provider == EpisodeThumbnailProvider.tmdb && hasTmdbKey));

  /// Stable cache partition key reflecting the effective provider setup.
  String get cacheKey {
    if (!enabled) return 'off';
    final keyTag = provider == EpisodeThumbnailProvider.tmdb
        ? tmdbApiKey.trim().hashCode.toRadixString(16)
        : '';
    return '${provider.name}:$keyTag';
  }

  EpisodeThumbnailSettings copyWith({
    bool? enabled,
    EpisodeThumbnailProvider? provider,
    String? tmdbApiKey,
  }) => EpisodeThumbnailSettings(
    enabled: enabled ?? this.enabled,
    provider: provider ?? this.provider,
    tmdbApiKey: tmdbApiKey ?? this.tmdbApiKey,
  );

  Map<String, Object?> toJson() => {
    'enabled': enabled,
    'provider': provider.name,
    'tmdbApiKey': tmdbApiKey.trim(),
  };

  factory EpisodeThumbnailSettings.fromJson(Object? raw) {
    if (raw is! Map) return const EpisodeThumbnailSettings();
    final enabled = raw['enabled'] is bool ? raw['enabled'] as bool : true;
    final providerName = raw['provider']?.toString() ?? '';
    final provider = EpisodeThumbnailProvider.values.firstWhere(
      (item) => item.name == providerName,
      orElse: () => EpisodeThumbnailProvider.aniZip,
    );
    final key = (raw['tmdbApiKey'] ?? '').toString().trim();
    return EpisodeThumbnailSettings(
      enabled: enabled,
      provider: provider,
      tmdbApiKey: key,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is EpisodeThumbnailSettings &&
      other.enabled == enabled &&
      other.provider == provider &&
      other.tmdbApiKey.trim() == tmdbApiKey.trim();

  @override
  int get hashCode => Object.hash(enabled, provider, tmdbApiKey.trim());
}
