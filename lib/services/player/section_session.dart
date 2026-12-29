import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart' show CancelToken;
import 'package:media_kit/media_kit.dart' show PlatformPlayer;
import 'package:shiori/data/ani_skip.dart';
import 'package:shiori/data/title_index.dart';
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/models/playback_sections.dart';
import 'package:shiori/services/player/episode_sections.dart';
import 'package:shiori/services/player/hls_sections.dart';
import 'package:shiori/services/player/media_tracks.dart';
import 'package:shiori/services/player/section_skip.dart';

/// Lives for one media generation. A slow read from a previous episode,
/// audio track, mirror or download must never move the new playhead.
class SectionSession {
  SectionSession(this.skip, this.lookup, {this.onConfigured});

  final SectionSkip skip;
  final SkipLookup lookup;
  final void Function()? onConfigured;
  bool _closed = false;
  bool _reading = false;
  int _chapterReads = 0;
  CancelToken? _request;
  (int, int?, int?, int?)? _identity;
  Duration? _requestedDuration;
  Duration _duration = Duration.zero;
  SkipSettings _settings = const SkipSettings();
  HlsTimeline? _hls;
  List<ChapterStart> _chapters = const [];
  List<PlaybackSection> _community = const [];
  HlsStreamSource? source;

  void close() {
    _closed = true;
    _request?.cancel();
  }

  void playlist(HlsTimeline timeline) {
    if (_closed) return;
    _hls = timeline;
    _refresh();
  }

  // Some demuxers publish the chapter list after the first duration.
  // Retry once at confirmed playback, never poll properties every frame.
  void retryChapters(PlatformPlayer? player) {
    if (_closed ||
        _reading ||
        _chapterReads >= 2 ||
        _chapters.isNotEmpty ||
        _settings.songs == SkipMode.off ||
        _duration <= Duration.zero) {
      return;
    }
    _reading = true;
    _chapterReads++;
    unawaited(
      readChapters(player, () => !_closed).then((chapters) {
        _reading = false;
        if (_closed) return;
        _chapters = chapters;
        _refresh();
      }),
    );
  }

  Future<void> offline(String path) async {
    if (!path.toLowerCase().endsWith('.m3u8')) return;
    try {
      final file = File(path);
      if (await file.length() > 2 * 1024 * 1024 || _closed) return;
      final result = await reviewHls(await file.readAsString());
      if (result.timeline case final timeline?) playlist(timeline);
    } catch (_) {
      // Cached playlists stay intact and never cause network lookups.
    }
  }

  void update({
    required SkipSettings settings,
    required Duration duration,
    required PlatformPlayer? player,
    required TitleIndex index,
    required int episode,
    required int? mal,
    required int? bangumi,
    required int? aniList,
    required bool local,
  }) {
    if (_closed) return;
    _settings = settings;
    _duration = duration;
    final identity = (episode, mal, bangumi, aniList);
    final known = _siteSections.map((s) => s.kind).toSet();
    final online =
        !local &&
        settings.community &&
        settings.songs != SkipMode.off &&
        !(known.contains(SectionKind.opening) &&
            known.contains(SectionKind.ending)) &&
        episode > 0 &&
        duration >= const Duration(minutes: 5);
    if (!online ||
        identity != _identity ||
        _requestedDuration != null && !_matches(_requestedDuration!)) {
      _request?.cancel();
      _request = null;
      _community = const [];
    }
    _refresh();
    if (settings.songs == SkipMode.off || duration <= Duration.zero) return;
    if (_chapterReads == 0) retryChapters(player);
    if (!online ||
        _request != null ||
        mal == null && bangumi == null && aniList == null) {
      return;
    }
    final token = _request = CancelToken();
    _identity = identity;
    _requestedDuration = duration;
    unawaited(() async {
      try {
        // Only exact service IDs, including the local cross-reference table.
        // A title search result or a guessed season offset is insufficient.
        final id =
            mal ?? (await index.find(bangumi: bangumi, aniList: aniList))?.mal;
        if (token.isCancelled || id == null || id <= 0) return;
        final sections = await lookup(id, episode, duration, token);
        if (token.isCancelled) return;
        _community = sections;
        _refresh();
      } catch (_) {
        // Playback and chapter hints work independently of network access.
      }
    }());
  }

  bool _matches(Duration duration) =>
      (duration - _duration).abs() <= const Duration(seconds: 2);

  Iterable<PlaybackSection> get _siteSections {
    final announced = mediaTime(source?.durationSeconds);
    if (_hls?.cuts.isNotEmpty == true ||
        announced != null && !_matches(announced)) {
      return const [];
    }
    return source?.sections.where((s) => usableSection(s, _duration)) ??
        const [];
  }

  void _refresh() {
    if (_closed || _duration <= Duration.zero) return;
    final hls = _hls;
    final matches = hls != null && _matches(hls.duration);
    skip.configure(
      duration: _duration,
      settings: _settings,
      cuts: matches ? hls.cuts : const [],
      sections: [
        ...chapterSections(_chapters, _duration),
        if (matches) ...hls.sections,
        ..._siteSections,
        ..._community,
      ],
    );
    onConfigured?.call();
  }
}
