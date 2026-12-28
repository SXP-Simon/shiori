import 'package:shiori/data/anilist/anilist_client.dart';
import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/data/title_index.dart';
import 'package:shiori/models/anime_models.dart';

typedef AniListOrigin = ({int id, int? malId});
typedef _SourceTitle = ({String en, String jp, String meta});

// Punctuation can distinguish seasons, e.g. K-ON! and K-ON!!.
String aniListTitleKey(String value) =>
    value.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

bool matchesAniListSource(AniListMediaInfo media, AnimeCardItem item) =>
    _matchesTitle(media, (en: item.enTitle, jp: item.jpTitle, meta: item.meta));

bool _matchesTitle(AniListMediaInfo media, _SourceTitle source) {
  final titles = {
    media.englishTitle,
    media.romajiTitle,
    media.nativeTitle,
  }.map(aniListTitleKey).toSet();
  final names = {source.en, source.jp}.map(aniListTitleKey).toSet()..remove('');
  if (names.isEmpty || !titles.containsAll(names)) return false;

  final year = RegExp(r'\b(?:19|20)\d{2}\b').firstMatch(source.meta)?[0];
  if (year != null &&
      media.seasonYear != null &&
      int.parse(year) != media.seasonYear) {
    return false;
  }
  final format = RegExp(
    r'\b(SERIES|TV|MOVIE|OVA|ONA|SPECIAL|MUSIC)\b',
  ).firstMatch(source.meta.toUpperCase())?[0];
  if (format == 'SERIES' && media.format.isNotEmpty) {
    return const {'TV', 'TV_SHORT', 'ONA'}.contains(media.format);
  }
  return format == null || media.format.isEmpty || format == media.format;
}

int? _positive(int? id) => id != null && id > 0 ? id : null;

/// Keep the IDs supplied by the source separate from the title evidence
/// needed when only the originating AniList page knows the IDs.
typedef AniListSourceQuery = ({
  int? id,
  int? malId,
  _SourceTitle? title,
  bool conflict,
});

AniListSourceQuery aniListSourceQuery({
  AnimeDetail? detail,
  WatchSession? session,
  AniListOrigin? origin,
}) {
  final sessionId = _positive(session?.anilistId);
  final detailId = _positive(detail?.anilistId);
  final sourceId = sessionId ?? detailId;
  final sourceMal = _positive(detail?.malId);
  final expectedId = _positive(origin?.id);
  final expectedMal = _positive(origin?.malId);
  final titleOnly = sourceId == null && sourceMal == null;
  var conflict =
      (sessionId != null && detailId != null && sessionId != detailId) ||
      (sourceId != null && expectedId != null && sourceId != expectedId) ||
      (sourceMal != null && expectedMal != null && sourceMal != expectedMal);
  if (titleOnly && detail != null && session != null) {
    final details = {
      detail.enTitle,
      detail.jpTitle,
      detail.nativeTitle,
      detail.romajiTitle,
    }.map(aniListTitleKey).toSet()..remove('');
    final watched = {
      session.enTitle,
      session.jpTitle,
    }.map(aniListTitleKey).toSet()..remove('');
    conflict =
        details.isNotEmpty &&
        watched.isNotEmpty &&
        !watched.any(details.contains);
  }
  return (
    id: sourceId ?? expectedId,
    malId: sourceMal ?? expectedMal,
    title: !titleOnly
        ? null
        : (
            en: detail?.enTitle.trim().isNotEmpty == true
                ? detail!.enTitle.trim()
                : session?.enTitle.trim() ?? '',
            jp: detail?.jpTitle.trim().isNotEmpty == true
                ? detail!.jpTitle.trim()
                : session?.jpTitle.trim() ?? '',
            meta: detail == null
                ? ''
                : [detail.type, detail.year].join(' ').trim(),
          ),
    conflict: conflict,
  );
}

extension AniListSourceLookup on AniListSourceQuery {
  String get searchTitle =>
      title?.en.isNotEmpty == true ? title!.en : title?.jp ?? '';

  Future<AniListMediaInfo?> fetch(
    AniListClient client, {
    TitleIndex? index,
    String? token,
    bool rich = false,
    bool Function()? isCurrent,
  }) async {
    if (conflict) return null;
    var queryId = id;
    final sourceTitle = title;

    // Fast O(1) local resolution: map MAL ID -> AniList ID from the bundled
    // TitleIndex when available, avoiding extra remote search/fallback queries.
    if (queryId == null && malId != null && index != null) {
      final local = await index.find(mal: malId);
      if (isCurrent?.call() == false) return null;
      if (local?.aniList case final int resolved when resolved > 0) {
        queryId = resolved;
      }
    }

    // For title-only sources, try an exact local title match first to skip
    // AniList's rate-limited browseMedia GraphQL search. fetchMedia below
    // still verifies _matchesTitle on the authoritative AniList record.
    if (queryId == null &&
        malId == null &&
        sourceTitle != null &&
        searchTitle.isNotEmpty &&
        index != null) {
      final yearStr = RegExp(
        r'\b(?:19|20)\d{2}\b',
      ).firstMatch(sourceTitle.meta)?[0];
      final localRows = await index.searchRows(
        searchTitle,
        year: yearStr == null ? null : int.tryParse(yearStr),
        limit: 8,
      );
      if (isCurrent?.call() == false) return null;
      final wanted = {
        sourceTitle.en,
        sourceTitle.jp,
      }.map(aniListTitleKey).where((v) => v.isNotEmpty).toSet();
      final exactIds = <int>{};
      for (final row in localRows) {
        final alId = row.aniList;
        if (alId == null || alId <= 0) continue;
        final rowKeys = {
          row.nameEnglish,
          row.nameNative,
          row.nameCn,
        }.map(aniListTitleKey).where((v) => v.isNotEmpty).toSet();
        if (wanted.isNotEmpty && rowKeys.containsAll(wanted)) {
          exactIds.add(alId);
        }
      }
      if (exactIds.length == 1) {
        queryId = exactIds.single;
      }
    }

    if (queryId == null && malId == null) {
      if (searchTitle.isEmpty || sourceTitle == null) return null;
      // Media(search:...) returns only the best fuzzy hit. Inspect the
      // matching titles before asking for cast or tracking information.
      final results = await client.browseMedia(
        kind: AniListKind.anime,
        search: searchTitle,
        token: token,
        perPage: 50,
      );
      // More pages could contain another release under the same title.
      if (isCurrent?.call() == false || results.hasNext) return null;
      final exact = {
        for (final item in results.items)
          if (item.kind == AniListKind.anime &&
              item.id > 0 &&
              _matchesTitle(item, sourceTitle))
            item.id,
      };
      if (exact.length != 1) return null;
      queryId = exact.single;
    }
    final media = await client.fetchMedia(
      id: queryId,
      malId: queryId == null ? malId : null,
      token: token,
      includeRichDetails: rich,
      includeRecommendations: !rich,
    );
    if (media == null ||
        media.kind != AniListKind.anime ||
        media.id <= 0 ||
        (queryId != null && media.id != queryId) ||
        (malId != null && media.idMal != malId) ||
        (sourceTitle != null && !_matchesTitle(media, sourceTitle))) {
      return null;
    }
    return media;
  }
}

/// A watch session and its detail page resolve independently. A later
/// lookup must invalidate the earlier recommendations and sync target.
class AniListPlaybackMatch {
  AniListSourceQuery? _query;
  int _generation = 0;
  AniListMediaInfo? _media;
  DateTime? _retryAfter;
  bool get canRetry => _retryAfter?.isAfter(DateTime.now()) == false;
  bool _loading = false;
  bool get loading => _loading;
  bool get failed => _retryAfter != null;
  AniListMediaInfo? get media => _media;
  int? get id => _media?.id;
  List<AniListRelatedItem> get recommendations =>
      _media?.recommendations ?? const [];

  void clear() {
    _generation++;
    _loading = false;
    _query = null;
    _media = null;
    _retryAfter = null;
  }

  Future<bool> update(
    AniListClient client,
    AniListSourceQuery query, {
    TitleIndex? index,
  }) async {
    if (query == _query) return false;
    _query = query;
    _loading = true;
    _media = null;
    _retryAfter = null;
    final generation = ++_generation;
    try {
      final media = await query.fetch(
        client,
        index: index,
        isCurrent: () => generation == _generation,
      );
      if (generation != _generation) return false;
      _media = media;
    } catch (_) {
      if (generation != _generation) return false;
      _query = null;
      _retryAfter = DateTime.now().add(const Duration(minutes: 1));
    } finally {
      if (generation == _generation) _loading = false;
    }
    return true;
  }
}
