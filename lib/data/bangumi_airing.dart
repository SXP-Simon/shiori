import 'package:shiori/data/bangumi/bangumi_models.dart';
import 'package:shiori/data/bangumi_bridge.dart';
import 'package:shiori/models/anime_models.dart';

const bangumiJstOffset = Duration(hours: 9);

/// UTC calendar components represent the Japanese date even on a device
/// crossing a daylight saving boundary. The duration is real elapsed time.
({DateTime date, Duration untilTomorrow}) bangumiDay(DateTime instant) {
  final now = instant.toUtc().add(bangumiJstOffset);
  final date = DateTime.utc(now.year, now.month, now.day);
  return (
    date: date,
    untilTomorrow: date.add(const Duration(days: 1)).difference(now),
  );
}

/// Episode dates are calendar dates in Japan. Reject invalid dates rather
/// than letting DateTime normalize, for example, February 31 into March.
DateTime? bangumiAirDate(String value) {
  if (value.length != 10) return null;
  final day = DateTime.tryParse('${value}T00:00:00Z');
  if (day == null ||
      day.year < 1 ||
      !day.toIso8601String().startsWith('${value}T')) {
    return null;
  }
  return day;
}

/// The collection counter alone cannot identify a missing episode, especially
/// after out-of-order viewing. Only describe gaps backed by episode marks.
class BangumiAiring {
  BangumiAiring({
    required BangumiEntry entry,
    required List<BangumiEpisode> episodes,
    required DateTime today,
    required bool hasHistory,
    required BangumiEpisodeState Function(int) stateOf,
    WatchProgress? progress,
  }) {
    final slots = playbackEpisodes(entry.subjectId, episodes);
    // Some server counters include specials or skipped episodes. Count each
    // marked chapter once when checking for missing history, but never use
    // those counters to pick a chapter or establish its watch state.
    final marks = <int, BangumiEpisodeState>{
      for (final ep in episodes)
        if (ep.id > 0 && (ep.subjectId == 0 || ep.subjectId == entry.subjectId))
          ep.id: stateOf(ep.id),
    };
    final marked = marks.values
        .where((v) => v != BangumiEpisodeState.none)
        .length;
    historyKnown = hasHistory && entry.progress <= marked;
    for (final number in slots.keys.toList()..sort()) {
      final ep = slots[number]!;
      final date = bangumiAirDate(ep.airdate);
      if (date == null) continue;
      hasDates = true;
      final state = marks[ep.id];
      if (state != BangumiEpisodeState.none &&
          state != BangumiEpisodeState.watched) {
        continue;
      }
      // Playback may mark a chapter watched before the credits. Its exact
      // checkpoint is still useful, even though it is no longer a gap.
      if (historyKnown &&
          !date.isAfter(today) &&
          progress != null &&
          progress.slug == entry.subject.slug &&
          progress.positionSeconds > 0 &&
          progress.progressRatio < .95 &&
          progress.episodeNumber == number &&
          progress.episodeWatchUrl ==
              bangumiWatchUrl(entry.subjectId, ep.id, number)) {
        resume = number;
      }
      if (state == BangumiEpisodeState.watched) continue;
      if (date.isBefore(today)) {
        if (historyKnown) past.add(number);
      } else if (date == today) {
        scheduled.add(number);
      } else if (next == null || date.isBefore(next!.date)) {
        next = (date: date, number: number);
      }
    }
  }

  bool hasDates = false;
  late final bool historyKnown;
  final past = <int>[], scheduled = <int>[];
  ({DateTime date, int number})? next;
  int? resume;
  int? get play => resume ?? past.firstOrNull;
}
