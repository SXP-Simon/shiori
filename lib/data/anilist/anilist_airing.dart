part of 'anilist_models.dart';

/// Keep the original instant so a time zone change need not refetch the list.
class AniListAiring {
  const AniListAiring({
    required this.media,
    required this.episode,
    required this.airingAt,
    this.entry,
  });

  final AniListRef media;
  final int episode;
  final int airingAt;
  final AniListListItem? entry;

  /// Custom lists repeat titles. The public schedule can have several
  /// distinct episodes of the same title on one date.
  (int, int) get key => (media.id, entry == null ? episode : 0);

  DateTime get localTime =>
      DateTime.fromMillisecondsSinceEpoch(airingAt * 1000);

  static const tracking = {
    AniListMediaStatus.current,
    AniListMediaStatus.repeating,
    AniListMediaStatus.planning,
  };

  static int compare(AniListAiring a, AniListAiring b) {
    final time = a.airingAt.compareTo(b.airingAt);
    if (time != 0) return time;
    final title = a.media.id.compareTo(b.media.id);
    return title == 0 ? a.episode.compareTo(b.episode) : title;
  }

  /// The public calendar covers today and the following six local dates.
  /// Calendar arithmetic keeps the exclusive end at midnight across DST.
  static DateTime publicWindowEnd(DateTime from) {
    final local = from.toLocal();
    return DateTime(local.year, local.month, local.day + 7);
  }
}
