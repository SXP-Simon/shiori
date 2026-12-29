import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:shiori/data/anilist/anilist_client.dart';
import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/data/bangumi/bangumi_client.dart';
import 'package:shiori/data/bangumi/bangumi_tags.dart';
import 'package:shiori/data/bangumi_airing.dart';
import 'package:shiori/data/nine_anime/nine_anime_client.dart';
import 'package:shiori/data/storage/local_shelf_store.dart';
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/models/schedule_period.dart';

typedef _Scope = (ViewingMode, String, bool, int?);

/// Public seasonal results load independently of the home and schedule
/// requests. A private account response is only used in memory in its scope.
class HomeCatalog extends ChangeNotifier {
  HomeCatalog(this._store, this._source, this._bangumi, this._aniList);

  final LocalShelfStore _store;
  final NineAnimeClient _source;
  final BangumiClient _bangumi;
  final AniListClient _aniList;
  final _random = Random();
  final _pages = <int>[];
  static const _pageCount = 40;
  static const _window = 8 * 24;
  _Scope? _scope;
  int _generation = 0;
  bool _closed = false;
  Future<void>? _loading;
  DateTime? _updated;
  DateTime? _metadataAt;

  List<BangumiSubject> bangumiSeason = const [], bangumiArchive = const [];
  List<AnimeCardItem> englishSeason = const [];
  Map<String, ({AnimeCardItem card, String? genre})> englishArchive = const {};
  List<AniListMediaInfo> metadata = const [], recent = const [];
  bool get loading => _loading != null;
  bool loadingMore = false;
  bool failedMore = false;
  bool get hasMore => _pages.isNotEmpty;
  bool get ready => englishSeason.isNotEmpty || bangumiSeason.isNotEmpty;
  bool matches(ViewingMode mode, SchedulePeriod period) =>
      _scope?.$1 == mode && _scope?.$2 == period.startDate;

  @override
  void dispose() {
    _closed = true;
    _generation++;
    super.dispose();
  }

  void clear() {
    _generation++;
    _scope = null;
    _loading = null;
    _updated = null;
    _metadataAt = null;
    bangumiSeason = bangumiArchive = const [];
    englishSeason = const [];
    englishArchive = const {};
    recent = metadata = const [];
    loadingMore = failedMore = false;
    _pages.clear();
  }

  Future<void> load({
    required DateTime date,
    required ViewingMode mode,
    required bool useBangumi,
    int? viewer,
    String? token,
  }) {
    if (_closed) return Future.value();
    final period = SchedulePeriod.current(date);
    final withAniList = mode == ViewingMode.english && !useBangumi;
    final account =
        withAniList && token?.trim().isNotEmpty == true && (viewer ?? 0) > 0
        ? viewer
        : null;
    final scope = (mode, period.startDate, withAniList, account);
    if (scope != _scope) {
      clear();
      _scope = scope;
      // Limit each session to a sample of the first thousand public
      // rankings. Never put an account, genre or watch URL in these requests.
      _pages.addAll(List.generate(_pageCount, (i) => i + 1)..shuffle(_random));
      _restore(mode, period);
    }
    if (_loading case final task?) return task;
    final generation = _generation;
    final now = DateTime.now();
    bool fresh(DateTime? stamp, Duration ttl) =>
        stamp != null && !stamp.isAfter(now) && now.difference(stamp) < ttl;
    const lifetime = Duration(hours: 6);
    final fetchPublic = !ready || !fresh(_updated, lifetime);
    final fetchMetadata =
        withAniList &&
        !fresh(
          _metadataAt,
          metadata.isEmpty ? const Duration(minutes: 5) : lifetime,
        );
    if (!fetchPublic && !fetchMetadata) return Future.value();

    // The streaming site and AniList can fail independently. Never await one
    // to start the other or hold usable cards until both requests finish.
    final task = _loading =
        Future.wait([
          if (fetchPublic) _loadCards(generation, mode, period),
          if (fetchMetadata) _loadMetadata(generation, period, account, token),
        ]).then<void>((_) {
          if (_generation != generation) return;
          _loading = null;
          notifyListeners();
        });
    notifyListeners();
    return task;
  }

  Future<void> _loadCards(
    int generation,
    ViewingMode mode,
    SchedulePeriod period,
  ) async {
    try {
      if (mode == ViewingMode.mainland) {
        final page = await _bangumi.search(
          '',
          sort: 'heat',
          airDates: bgmBuildAirDates(
            year: period.startYear,
            season: period.season!.index + 1,
          ),
        );
        if (_generation != generation) return;
        final rows = page.items
            .where((s) => inSeason(s, period))
            .take(20)
            .toList();
        if (rows.isEmpty) return;
        bangumiSeason = rows;
      } else {
        final page = await _source.browse(seasonFilter(period));
        if (_generation != generation) return;
        final rows = page.where(validCard).take(24).toList();
        if (rows.isEmpty) return;
        englishSeason = rows;
      }
      unawaited(_save(mode, period));
      notifyListeners();
    } catch (_) {
      // Keep the week, charts and last good seasonal cards available.
    }
  }

  Future<void> _loadMetadata(
    int generation,
    SchedulePeriod period,
    int? account,
    String? token,
  ) async {
    try {
      final result = await _aniList.homeMetadata(
        year: period.startYear,
        season: period.season!.aniListName,
        viewer: account,
        token: account == null ? null : token,
      );
      if (_generation != generation) return;
      metadata = result.season;
      recent = result.recent;
      notifyListeners();
    } catch (_) {
      // Enrichment is optional and never gates a playable result.
    } finally {
      if (_generation == generation) _metadataAt = DateTime.now();
    }
  }

  static BrowseFilter seasonFilter(SchedulePeriod period) => BrowseFilter(
    year: '${period.startYear}',
    season: period.season!.aniListName,
    sort: 'popularity',
  );

  static bool validCard(AnimeCardItem c) =>
      c.slug.isNotEmpty &&
      (c.infoUrl.isNotEmpty ||
          RegExp(r'^[A-Za-z0-9_-]{1,255}$').hasMatch(c.slug)) &&
      (c.enTitle.isNotEmpty || c.jpTitle.isNotEmpty);
  static bool visible(BangumiSubject s) =>
      s.id > 0 && s.type == 2 && s.title.isNotEmpty && !s.nsfw && !s.locked;
  static bool inSeason(BangumiSubject s, SchedulePeriod period) =>
      visible(s) &&
      s.date.compareTo(period.startDate) >= 0 &&
      s.date.compareTo(period.endDate) <= 0 &&
      bangumiAirDate(s.date) != null;

  /// Start a single archive page once the viewer reaches recommendations
  /// or asks to shuffle. Never delay first paint or retry failures on scroll.
  void primeArchive() {
    if (_pages.length == _pageCount && !failedMore) unawaited(more());
  }

  // Mix general charts with a rotating sample of genre charts. The sample
  // depends only on the shuffled page numbers, never on viewer preferences.
  static BrowseFilter _archiveFilter(int page) {
    const genres = [
      'Action',
      'Adventure',
      'Comedy',
      'Drama',
      'Fantasy',
      'Romance',
      'Sci-Fi',
      'Slice of Life',
      'Mystery',
      'Sports',
    ];
    final index = (page - 1) ~/ 2;
    if (page.isOdd) {
      return BrowseFilter(
        sort: index.isEven ? 'rating' : 'popularity',
        page: index + 1,
      );
    }
    return BrowseFilter(
      sort: 'popularity',
      genres: {genres[index % genres.length]},
      page: index ~/ genres.length + 1,
    );
  }

  /// Limit the ranking pool to eight unique pages. Already rendered rows
  /// are retained separately by HomeSelection and cannot be served again.
  Future<void> more() async {
    if (_closed || loadingMore || !hasMore) return;
    final generation = _generation;
    final page = _pages.last;
    loadingMore = true;
    failedMore = false;
    notifyListeners();
    try {
      if (_scope?.$1 == ViewingMode.mainland) {
        final result = await _bangumi.browse(offset: (page - 1) * 24);
        if (_generation != generation) return;
        final rows = {
          for (final s in result.items.where(visible).take(24)) s.id: s,
          for (final s in bangumiArchive) s.id: s,
        };
        bangumiArchive = rows.values.take(_window).toList();
      } else {
        final filter = _archiveFilter(page);
        final result = await _source.browse(filter);
        if (_generation != generation) return;
        final rows = {
          for (final item in result.where(validCard).take(24))
            item.slug: (
              card: item,
              genre:
                  filter.genres.firstOrNull ?? englishArchive[item.slug]?.genre,
            ),
        };
        for (final row in englishArchive.entries) {
          if (rows.length == _window) break;
          rows.putIfAbsent(row.key, () => row.value);
        }
        englishArchive = rows;
      }
      _pages.removeLast();
    } catch (_) {
      if (_generation == generation) failedMore = true;
    } finally {
      if (_generation == generation) {
        loadingMore = false;
        notifyListeners();
      }
    }
  }

  void _restore(ViewingMode mode, SchedulePeriod period) {
    final json = _store.cachedSeason(mode);
    if (json == null || json['period'] != period.startDate) return;
    try {
      final rows = (json['cards'] as List).whereType<BangumiJson>();
      if (mode == ViewingMode.mainland) {
        bangumiSeason = rows
            .take(20)
            .map(BangumiSubject.fromJson)
            .where((item) => inSeason(item, period))
            .toList();
      } else {
        englishSeason = rows
            .take(24)
            .map(AnimeCardItem.fromJson)
            .where(validCard)
            .toList();
      }
      _updated = DateTime.tryParse(json['updated'] as String);
    } catch (_) {
      _updated = null;
    }
  }

  Future<void> _save(ViewingMode mode, SchedulePeriod period) async {
    _updated = DateTime.now();
    try {
      await _store.saveSeason(mode, {
        'period': period.startDate,
        'updated': _updated!.toIso8601String(),
        'cards': [
          for (final item in englishSeason) item.toJson(),
          for (final item in bangumiSeason)
            item.toJson()
              ..remove('summary')
              ..remove('info')
              ..remove('aliases'),
        ],
      });
    } catch (_) {
      // Cache errors do not invalidate the network response.
    }
  }
}
