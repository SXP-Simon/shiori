/// Timings use the decoder's presentation clock, never wall time.
enum SectionKind { opening, ending, ad }

enum SectionSource { chapter, playlist, site, community, estimate }

typedef PlaybackSection = ({
  SectionKind kind,
  Duration start,
  Duration end,
  SectionSource source,
});

enum SkipMode { off, prompt, automatic }

class SkipSettings {
  const SkipSettings({
    this.songs = SkipMode.prompt,
    this.community = false,
    this.filterAds = true,
    this.forwardSeconds = 85,
  });

  final SkipMode songs;
  final bool community;
  final bool filterAds;
  final int forwardSeconds;

  SkipMode mode(SectionKind kind) => switch (kind) {
    SectionKind.opening || SectionKind.ending => songs,
    SectionKind.ad => filterAds ? SkipMode.prompt : SkipMode.off,
  };

  SkipSettings copyWith({
    SkipMode? songs,
    bool? community,
    bool? filterAds,
    int? forwardSeconds,
  }) => SkipSettings(
    songs: songs ?? this.songs,
    community: community ?? this.community,
    filterAds: filterAds ?? this.filterAds,
    forwardSeconds: forwardSeconds ?? this.forwardSeconds,
  );

  Map<String, Object> toJson() => {
    'songs': songs.name,
    'community': community,
    'filterAds': filterAds,
    'forwardSeconds': forwardSeconds,
  };

  factory SkipSettings.fromJson(Object? value) {
    if (value is! Map) return const SkipSettings();
    SkipMode mode(Object? raw) =>
        SkipMode.values.where((m) => m.name == raw).firstOrNull ??
        SkipMode.prompt;
    final seconds = value['forwardSeconds'];
    return SkipSettings(
      songs: mode(value['songs']),
      community: value['community'] == true,
      filterAds: value['filterAds'] != false,
      forwardSeconds: seconds is int && seconds >= 5 && seconds <= 180
          ? seconds
          : 85,
    );
  }
}
