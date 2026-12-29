import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:shiori/models/playback_sections.dart';
import 'package:shiori/services/player/episode_sections.dart';
import 'package:shiori/services/player/subscribed_playlist.dart';

/// No URLs, chapter titles or source headers cross the gateway's isolate.
typedef HlsTimeline = ({
  Duration duration,
  List<PlaybackSection> sections,
  List<Duration> cuts,
});
typedef HlsReview = ({String? replacement, HlsTimeline? timeline});
typedef TimestampProbe = Future<Duration?> Function(String localUrl);

/// Read the first presentation timestamp of a clear video PES. A PAT, audio
/// packet, incomplete adaptation field or missing marker bit is not a clock.
Duration? firstVideoTimestamp(Uint8List data) {
  final offset = findDisguisedMpegTsOffset(data);
  if (offset == null) return null;
  for (int i = offset; i + 188 <= data.length; i += 188) {
    if (data[i] != 0x47) return null;
    if (data[i + 1] & 0xc0 != 0x40 || data[i + 3] & 0xd0 != 0x10) continue;
    int p = i + 4;
    if (data[i + 3] & 0x20 != 0) p += data[p] + 1;
    if (p + 14 > i + 188 ||
        data[p] != 0 ||
        data[p + 1] != 0 ||
        data[p + 2] != 1 ||
        data[p + 3] & 0xf0 != 0xe0 ||
        data[p + 6] & 0xf0 != 0x80 ||
        data[p + 7] & 0x80 == 0 ||
        data[p + 8] < 5 ||
        p + 9 + data[p + 8] > i + 188) {
      continue;
    }
    final hasDts = data[p + 7] & 0x40 != 0;
    if (hasDts && data[p + 8] < 10) continue;
    p += 9;
    if (data[p] & 0xf1 != (hasDts ? 0x31 : 0x21) ||
        data[p + 2].isEven ||
        data[p + 4].isEven) {
      continue;
    }
    final ticks =
        ((data[p] & 14) << 29) |
        (data[p + 1] << 22) |
        ((data[p + 2] & 254) << 14) |
        (data[p + 3] << 7) |
        (data[p + 4] >> 1);
    return Duration(microseconds: (ticks * 100 ~/ 9));
  }
  return null;
}

typedef _Part = ({
  Duration start,
  Duration length,
  String url,
  SectionKind? kind,
});
typedef _Break = ({int first, int after});

const _unchanged = (replacement: null, timeline: null);
const _drift = Duration(milliseconds: 350);
const _plainTags = {
  '#EXTM3U',
  '#EXT-X-VERSION',
  '#EXT-X-TARGETDURATION',
  '#EXT-X-MEDIA-SEQUENCE',
  '#EXT-X-ALLOW-CACHE',
  '#EXT-X-PLAYLIST-TYPE',
  '#EXT-X-INDEPENDENT-SEGMENTS',
};

/// Inspect a validated VOD playlist. Edits are allowed only on a single
/// independent timeline, with no keys, offsets, maps or external captions.
/// Offline files and sidecar sources use offers on the original clock.
Future<HlsReview> reviewHls(
  String text, {
  bool filterAds = true,
  bool allowEdits = false,
  TimestampProbe? probe,
}) async {
  if (!text.contains('#EXT-X-ENDLIST') || !text.contains('#EXTINF:')) {
    return _unchanged;
  }
  final lines = const LineSplitter().convert(text);
  final parts = <_Part>[];
  final boundaries = <int>[];
  final breaks = <_Break>[];
  final ranges = <Map<String, String>>[];
  final sections = <PlaybackSection>[];
  var time = Duration.zero;
  int? first, inf;
  SectionKind? kind;
  Duration? declared, length;
  DateTime? origin;
  bool reliableDates = true, ended = false, markers = false;
  var editable = filterAds && allowEdits;
  for (int i = 0; i < lines.length; i++) {
    final line = lines[i].trim();
    if (line.isEmpty) continue;
    if (ended || parts.length > 16000) return _unchanged;
    if (!line.startsWith('#')) {
      if (length == null || inf == null) return _unchanged;
      parts.add((start: time, length: length, url: line, kind: kind));
      time += length;
      length = null;
      inf = null;
      continue;
    }
    final colon = line.indexOf(':');
    final tag = colon < 0 ? line : line.substring(0, colon);
    final value = colon < 0 ? '' : line.substring(colon + 1);
    if (inf != null) editable = false;
    switch (tag) {
      case '#EXTINF':
        if (inf != null) return _unchanged;
        inf = i;
        final comma = value.indexOf(',');
        length = mediaTime(
          double.tryParse(comma < 0 ? value : value.substring(0, comma)),
        );
        if (length == null || length <= Duration.zero) return _unchanged;
        kind = comma < 0 ? null : sectionLabel(value.substring(comma + 1));
      case '#EXT-X-ENDLIST':
        ended = true;
      case '#EXT-X-DISCONTINUITY':
        if (boundaries.lastOrNull != parts.length) boundaries.add(parts.length);
      case '#EXT-X-CUE-OUT':
        markers = true;
        if (first != null) return _unchanged;
        first = parts.length;
        declared = mediaTime(double.tryParse(value));
      case '#EXT-X-CUE-IN':
        markers = true;
        if (first == null || first == parts.length) return _unchanged;
        final actual = time - parts[first].start;
        if (declared != null && (actual - declared).abs() > _drift) {
          return _unchanged;
        }
        if (declared == null) editable = false;
        breaks.add((first: first, after: parts.length));
        first = null;
      case '#EXT-X-PROGRAM-DATE-TIME':
        editable = false;
        final stamp = DateTime.tryParse(value);
        if (stamp == null || !stamp.isUtc) {
          reliableDates = false;
        } else {
          final base = stamp.subtract(time);
          origin ??= base;
          if (base.difference(origin).abs() > _drift) reliableDates = false;
        }
      case '#EXT-X-DATERANGE':
        editable = false;
        if (ranges.length < 32) ranges.add(dateRangeFields(value));
      default:
        if (!_plainTags.contains(tag) ||
            tag == '#EXT-X-PLAYLIST-TYPE' && value != 'VOD') {
          editable = false;
        }
    }
  }
  if (!ended ||
      inf != null ||
      first != null ||
      parts.isEmpty ||
      breaks.length > 12 ||
      time > const Duration(days: 1)) {
    return _unchanged;
  }

  Duration at(int i) => i == parts.length ? time : parts[i].start;
  PlaybackSection span(SectionKind kind, Duration start, Duration end) =>
      (kind: kind, start: start, end: end, source: SectionSource.playlist);
  for (int i = 0; i < parts.length;) {
    final from = i, label = parts[i].kind;
    do {
      i++;
    } while (i < parts.length && parts[i].kind == label);
    if (label != null) sections.add(span(label, at(from), at(i)));
  }
  if (reliableDates && origin != null) {
    for (final range in ranges) {
      final label = range['CLASS'] ?? '';
      final kind =
          sectionLabel(label) ??
          (filterAds &&
                  (const {
                        'ad',
                        'advertisement',
                      }.contains(label.toLowerCase()) ||
                      range.containsKey('SCTE35-OUT'))
              ? SectionKind.ad
              : null);
      final date = DateTime.tryParse(range['START-DATE'] ?? '');
      final stop = DateTime.tryParse(range['END-DATE'] ?? '');
      final length = mediaTime(double.tryParse(range['DURATION'] ?? ''));
      if (kind == null ||
          date == null ||
          !date.isUtc ||
          (stop == null && length == null)) {
        continue;
      }
      final start = date.difference(origin);
      if (stop != null &&
          (!stop.isUtc ||
              length != null &&
                  (stop.difference(date) - length).abs() > _drift)) {
        continue;
      }
      sections.add(
        span(kind, start, stop?.difference(origin) ?? start + length!),
      );
    }
  }

  // An unlabelled discontinuity can just as well be a studio bumper, the
  // opening, a track switch or an encoder reset. Only remove a short insert
  // whose surrounding video clock demonstrably continues *without* it.
  if (editable &&
      !markers &&
      probe != null &&
      boundaries.length >= 2 &&
      boundaries.length <= 8) {
    final windows = <_Break>[];
    for (var i = 1; i < boundaries.length; i++) {
      final first = boundaries[i - 1], after = boundaries[i];
      final length = at(after) - at(first);
      if (first == 0 ||
          after >= parts.length ||
          length < const Duration(seconds: 2) ||
          length > const Duration(minutes: 1) ||
          length > time * .15) {
        continue;
      }
      windows.add((first: first, after: after));
    }
    // At most six bounded prefix reads per playback, only at startup.
    if (windows.isNotEmpty && windows.length <= 2) {
      try {
        final found = await Future.wait([
          for (final window in windows) _isInsert(window, parts, probe),
        ]).timeout(const Duration(milliseconds: 1200));
        for (int i = 0; i < windows.length; i++) {
          if (found[i]) breaks.add(windows[i]);
        }
      } catch (_) {
        // A speculative read is never a source failure.
      }
    }
  }

  final cuts = <Duration>[];
  String? replacement;
  if (filterAds && breaks.isNotEmpty) {
    final ads = [
      for (final b in breaks) span(SectionKind.ad, at(b.first), at(b.after)),
    ];
    final removed = ads.fold(Duration.zero, (sum, s) => sum + s.end - s.start);
    if (removed > time * .2 ||
        ads.any(
          (s) =>
              s.end - s.start > const Duration(seconds: 120) ||
              s.end - s.start < const Duration(seconds: 2) ||
              sections.any(
                (other) => other.start < s.end && s.start < other.end,
              ),
        )) {
      editable = false;
    }
    if (editable) {
      // Every permitted inter-segment tag is known. Remove cue markers and
      // redundant discontinuities, retaining one boundary at each splice.
      final out = <String>[];
      int part = 0, block = 0;
      bool boundary = false, dropping = false, wroteSegment = false;
      for (final raw in lines) {
        final line = raw.trim();
        if (line.startsWith('#EXT-X-CUE-')) continue;
        if (line == '#EXT-X-DISCONTINUITY') {
          boundary = true;
          continue;
        }
        if (line.startsWith('#EXTINF:')) {
          if (block < breaks.length && part == breaks[block].after) {
            block++;
            boundary = true;
          }
          dropping = block < breaks.length && part >= breaks[block].first;
          if (!dropping && boundary && wroteSegment) {
            out.add('#EXT-X-DISCONTINUITY');
          }
          if (!dropping) wroteSegment = true;
          boundary = false;
          part++;
        }
        if (line == '#EXT-X-ENDLIST') dropping = false;
        if (!dropping) out.add(line);
      }
      replacement = '${out.join('\n')}\n';
      var offset = Duration.zero;
      for (final ad in ads) {
        cuts.add(ad.start - offset);
        offset += ad.end - ad.start;
      }
      Duration adjusted(Duration t) =>
          ads.fold(t, (v, ad) => ad.end <= t ? v - (ad.end - ad.start) : v);
      for (int i = 0; i < sections.length; i++) {
        final s = sections[i];
        sections[i] = span(s.kind, adjusted(s.start), adjusted(s.end));
      }
      time -= removed;
    } else {
      sections.addAll(ads);
    }
  }
  sections.removeWhere((s) => !usableSection(s, time));
  if (sections.isEmpty && cuts.isEmpty) return _unchanged;
  return (
    replacement: replacement,
    timeline: (duration: time, sections: sections, cuts: cuts),
  );
}

Future<bool> _isInsert(
  _Break window,
  List<_Part> parts,
  TimestampProbe probe,
) async {
  final before = parts[window.first - 1];
  final pts = await Future.wait([
    probe(before.url),
    probe(parts[window.first].url),
    probe(parts[window.after].url),
  ]);
  final left = pts[0], insert = pts[1], right = pts[2];
  if (left == null || insert == null || right == null) return false;
  return (right - left - before.length).abs() <= _drift &&
      insert < const Duration(seconds: 10) &&
      (right - insert).abs() > const Duration(seconds: 2);
}
