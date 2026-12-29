import 'package:shiori/models/playback_sections.dart';

// Only a chapter boundary or a complete labelled range supplies an endpoint.
// A scene called "Operation", "End of battle" or "After ED" is not a song.
final _opening = RegExp(
  r'^(?:op(?:\d{1,2})?|opening(?: (?:theme|credits|song))?|intro|片[头頭](?:曲)?|オープニング)(?:\s+\d{1,2}|\s*[-–—:：/／(（\[【「"].*)?$',
  caseSensitive: false,
);
final _ending = RegExp(
  r'^(?:ed(?:\d{1,2})?|ending(?: (?:theme|credits|song))?|end credits|outro|片尾(?:曲)?|エンディング)(?:\s+\d{1,2}|\s*[-–—:：/／(（\[【「"].*)?$',
  caseSensitive: false,
);
final _numbered = RegExp(
  r'^(?:(?:chapter|scene|part|章节|チャプター)\s*)?(?:\d{1,3})?$',
  caseSensitive: false,
);

SectionKind? sectionLabel(String name) {
  if (name.length > 120) return null;
  final value = name.trim();
  if (_opening.hasMatch(value)) return SectionKind.opening;
  if (_ending.hasMatch(value)) return SectionKind.ending;
  return null;
}

Duration? mediaTime(num? seconds) {
  if (seconds == null || !seconds.isFinite || seconds < 0 || seconds > 86400) {
    return null;
  }
  return Duration(
    microseconds: (seconds * Duration.microsecondsPerSecond).round(),
  );
}

/// Keep an ending's real endpoint, including the end of the file. Normal
/// completion, sleep timer and autoplay policy still belong to the player.
bool usableSection(PlaybackSection section, Duration duration) {
  final length = section.end - section.start;
  if (section.start.isNegative ||
      duration <= Duration.zero ||
      section.end > duration ||
      length > duration * .3) {
    return false;
  }
  if (section.kind == SectionKind.ad) {
    return length >= const Duration(seconds: 2) &&
        length <= const Duration(seconds: 120);
  }
  if (duration < const Duration(minutes: 5) ||
      length < const Duration(seconds: 10) ||
      length > const Duration(minutes: 3)) {
    return false;
  }
  return section.kind == SectionKind.opening
      ? section.start < duration * .35
      : section.end > duration * .65;
}

typedef ChapterStart = ({Duration time, String title});

/// A plausible length on its own is only a suggestion, even in automatic
/// mode. Prefer titles and leave named story chapters alone.
List<PlaybackSection> chapterSections(
  List<ChapterStart> chapters,
  Duration duration,
) {
  final result = <PlaybackSection>[];
  for (var i = 0; i < chapters.length; i++) {
    final chapter = chapters[i];
    final start = chapter.time;
    final last = i == chapters.length - 1;
    if (last &&
        start >= duration &&
        start - duration <= const Duration(seconds: 2)) {
      break;
    }
    var end = last ? duration : chapters[i + 1].time;
    if (end > duration && end - duration <= const Duration(seconds: 2)) {
      end = duration;
    }
    if (start.isNegative || end <= start || end > duration) return const [];
    final label = sectionLabel(chapter.title);
    if (last && label != SectionKind.ending && chapters.length < 3) continue;
    var kind = label;
    if (kind == null && _numbered.hasMatch(chapter.title.trim())) {
      final seconds = (end - start).inMilliseconds / 1000;
      final plausible = duration >= const Duration(minutes: 20)
          ? seconds >= 80 && seconds <= 95
          : duration >= const Duration(minutes: 10) &&
                seconds >= 55 &&
                seconds <= 65;
      if (plausible) {
        if (start <= duration * .15) {
          kind = SectionKind.opening;
        } else if (end >= duration * .85) {
          kind = SectionKind.ending;
        }
      }
    }
    if (kind == null) continue;
    final section = (
      kind: kind,
      start: start,
      end: end,
      source: label == null ? SectionSource.estimate : SectionSource.chapter,
    );
    if (usableSection(section, duration)) result.add(section);
  }
  return result;
}

/// Some embeds declare intervals directly on the selected video. Accept
/// numeric, paired endpoints in seconds only. Never treat an isolated
/// "start", a next-episode countdown or an ad configuration as an intro.
List<PlaybackSection> sourceSections(Map data, {Duration? duration}) {
  final result = <PlaybackSection>[];
  for (final (key, kind) in const [
    ('intro', SectionKind.opening),
    ('opening', SectionKind.opening),
    ('op', SectionKind.opening),
    ('outro', SectionKind.ending),
    ('ending', SectionKind.ending),
    ('ed', SectionKind.ending),
  ]) {
    final raw = data[key];
    if (raw is! Map) continue;
    final a = raw['start'] ?? raw['startTime'];
    final b = raw['end'] ?? raw['endTime'];
    if (a is! num || b is! num) continue;
    final start = mediaTime(a);
    var end = mediaTime(b);
    if (start != null &&
        end != null &&
        duration != null &&
        end > duration &&
        end - duration <= const Duration(seconds: 2)) {
      end = duration;
    }
    if (start != null && end != null && end > start) {
      result.add((
        kind: kind,
        start: start,
        end: end,
        source: SectionSource.site,
      ));
    }
  }
  return result;
}
