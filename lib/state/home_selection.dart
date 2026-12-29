import 'dart:math' as math;

import 'package:shiori/data/anilist/anilist_match.dart';
import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/data/bangumi/bangumi_models.dart';
import 'package:shiori/data/bangumi_bridge.dart';
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/models/schedule_period.dart';
import 'package:shiori/services/home_recommendations.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/state/home_catalog.dart';

/// One snapshot per set of catalog results. Repainting, opening a sheet or
/// rotating the phone must not randomize the list underneath a viewer.
class HomeSelection {
  HomeSelection(this.app, this.mode, this.day, this.random) {
    _build();
  }

  final AppController app;
  final ViewingMode mode;
  final DateTime day;
  final math.Random random;
  late final period = SchedulePeriod.current(day);
  late final _extra = app.homeCatalog;
  bool get _current => _extra.matches(mode, period);
  bool get _mainland => mode == ViewingMode.mainland;
  final _items = <String, HomeCandidate>{};
  final _fallback = <HomeCandidate>[];
  late final _taste = HomeTaste(
    preferDub:
        app.personalizeHome &&
        !_mainland &&
        app.preferredAudio == AudioTrack.dub,
  );
  final trending = <HomeCandidate>[];
  final allTime = <HomeCandidate>[];
  final updates = <HomeCandidate>[];
  List<HomeCandidate> spotlight = const [], season = const [];
  List<HomeCandidate> picks = [];
  final _served = <String>{};
  Set<String> _lastBatch = const {};
  bool watching = false;
  bool get empty => _items.isEmpty;
  bool get seasonalBanner => spotlight.firstOrNull?.seasonal == true;
  bool get canAppend => _items.values.any(_available);
  bool _available(HomeCandidate item) =>
      !_served.contains(item.id) && !_taste.known(item);

  void _build() {
    if (_mainland) {
      _bangumi();
    } else {
      _english();
    }
    _profile();
  }

  void _bangumi() {
    final catalog = app.catalog;
    final chart = catalog.trending.where(HomeCatalog.visible).toList();
    final chartById = {for (final item in chart) item.id: item};
    final ranks = {
      for (final (i, item) in chart.indexed)
        item.id: 1 - i / math.max(1, chart.length),
    };
    final rows = [
      if (_current) ..._extra.bangumiSeason,
      for (final list in catalog.calendar.values) ...list,
      ...chart,
      if (_current) ..._extra.bangumiArchive,
    ];
    for (final s in rows) {
      if (!HomeCatalog.visible(s) || _items.containsKey(s.slug)) continue;
      final rich = chartById[s.id];
      final score = s.score > 0 ? s : rich ?? s;
      final activity = math.log(1 + s.popularity.clamp(0, 100000)) / 12;
      _items[s.slug] = HomeCandidate(
        s.toCard(),
        subject: s,
        seasonal: HomeCatalog.inSeason(s, period),
        quality: HomeCandidate.rating(score.score, score.votes),
        trend: math.max(activity, ranks[s.id] ?? 0),
        labels: rich?.metaTags ?? const [],
      );
    }
    void fill(List<HomeCandidate> dest, Iterable<BangumiSubject> items) {
      final seen = <String>{};
      for (final item in items) {
        final row = _items[item.slug];
        if (row != null && seen.add(row.id)) dest.add(row);
      }
    }

    fill(trending, chart);
    fill(updates, catalog.calendar[day.weekday] ?? const []);
    _fallback.addAll(trending.isEmpty ? updates : trending);
  }

  void _english() {
    final feed = app.homeFeed;
    final lookup = <String, AniListMediaInfo?>{};
    if (_current) {
      for (final media in _extra.metadata) {
        for (final title in [
          media.englishTitle,
          media.romajiTitle,
          media.nativeTitle,
        ]) {
          if (title.isEmpty) continue;
          final key = aniListTitleKey(title);
          if (!lookup.containsKey(key) || lookup[key]?.id == media.id) {
            lookup[key] = media;
          } else {
            // An ambiguous alias is not proof of a source match.
            lookup[key] = null;
          }
        }
      }
    }
    final tiles = feed?.featured ?? const <AnimeCardItem>[];
    final featured = <String, AnimeCardItem>{
      for (final card in tiles)
        if (HomeCatalog.validCard(card)) card.slug: card,
    };
    final popular = <String, double>{};
    void add(List<AnimeCardItem> items, double base) {
      for (final (i, card) in items.indexed) {
        popular[card.slug] = math.max(
          popular[card.slug] ?? 0,
          base * (1 - i / items.length),
        );
      }
    }

    add(feed?.topWeek ?? const [], 1);
    add(tiles, .85);
    if (_current) add(_extra.englishSeason, .85);
    final thisSeason = {
      if (_current)
        for (final row in _extra.englishSeason) row.slug,
    };
    final matched = <int>{};
    for (final card in [
      if (_current) ..._extra.englishSeason,
      ...featured.values,
      ...?feed?.fresh,
      ...?feed?.topWeek,
      ...?feed?.topAll,
      if (_current) ..._extra.englishArchive.values.map((v) => v.card),
    ]) {
      if (!HomeCatalog.validCard(card) || _items.containsKey(card.slug)) {
        continue;
      }
      final match =
          lookup[aniListTitleKey(card.enTitle)] ??
          lookup[aniListTitleKey(card.jpTitle)];
      final meta = match != null && matchesAniListSource(match, card)
          ? match
          : null;
      if (meta != null) matched.add(meta.id);
      final rating = meta?.averageScore;
      _items[card.slug] = HomeCandidate(
        featured[card.slug] ?? card,
        banner: meta?.bannerUrl ?? '',
        seasonal: thisSeason.contains(card.slug) || meta != null,
        trend: popular[card.slug] ?? 0,
        quality: rating == null ? .5 : HomeCandidate.rating(rating / 10, 350),
        labels: [
          ...card.genres,
          ...?meta?.genres,
          if (_current) ?_extra.englishArchive[card.slug]?.genre,
        ],
      );
    }
    // If the source's seasonal page is unavailable, retain AniList's native
    // details and discovery path. Never manufacture a playback URL from a title.
    if (_current && thisSeason.isEmpty) {
      for (final (i, media) in _extra.metadata.indexed) {
        if (matched.contains(media.id) || media.bestTitle.isEmpty) continue;
        final card = AnimeCardItem(
          slug: 'anilist:${media.id}',
          enTitle: media.englishTitle.isEmpty
              ? media.bestTitle
              : media.englishTitle,
          jpTitle: media.romajiTitle,
          infoUrl: media.siteUrl,
          posterUrl: media.coverUrl,
          backdropUrl: media.bannerUrl,
          genres: media.genres,
          latestEp: media.format,
        );
        _items[card.slug] = HomeCandidate(
          card,
          aniList: media,
          seasonal: true,
          trend: 1 - i / _extra.metadata.length,
          quality: HomeCandidate.rating((media.averageScore ?? 0) / 10, 350),
        );
      }
    }
    // Keep each strip in source order. Resolve duplicate or incomplete
    // cards once per selection.
    void fill(
      List<HomeCandidate> dest,
      List<AnimeCardItem>? items, [
      HomeCandidate Function(HomeCandidate, AnimeCardItem)? resolve,
    ]) {
      if (items == null || items.isEmpty) return;
      final rows = <String, HomeCandidate>{};
      for (final item in items) {
        final row = rows[item.slug] ?? _items[item.slug];
        if (row != null) rows[item.slug] = resolve?.call(row, item) ?? row;
      }
      dest.addAll(rows.values);
    }

    fill(_fallback, tiles);
    fill(
      trending,
      feed?.topWeek,
      (row, item) => row.card.subCount <= 0 && row.card.dubCount <= 0
          ? _withTracks(row, item)
          : row,
    );
    // The all-time chart carries its own artwork, title and episode counts.
    fill(
      allTime,
      feed?.topAll,
      (row, item) => !identical(item, row.card) && HomeCatalog.validCard(item)
          ? HomeCandidate(item)
          : row,
    );
    fill(updates, feed?.fresh, _withTracks);
  }

  // The original tile can omit available tracks. Preserve its watch link
  // and artwork while adding the counts from another card for the show.
  static HomeCandidate _withTracks(HomeCandidate row, AnimeCardItem item) {
    final card = row.card;
    final addsTrack =
        (item.subCount > 0 && card.subCount <= 0) ||
        (item.dubCount > 0 && card.dubCount <= 0);
    if (!addsTrack || !HomeCatalog.validCard(item)) return row;
    return HomeCandidate(
      AnimeCardItem(
        slug: card.slug,
        infoUrl: card.infoUrl,
        enTitle: card.enTitle,
        jpTitle: card.jpTitle,
        posterUrl: card.posterUrl,
        backdropUrl: card.backdropUrl,
        latestEp: card.latestEp,
        subCount: item.subCount > 0 ? item.subCount : card.subCount,
        dubCount: item.dubCount > 0 ? item.dubCount : card.dubCount,
        meta: card.meta,
        genres: card.genres,
        rank: card.rank,
        directWatchUrl: card.directWatchUrl,
        ref: card.ref,
        bangumiType: card.bangumiType,
      ),
    );
  }

  void _profile() {
    _taste.seen.addAll(app.hiddenRecommendations);
    if (_mainland || app.useBangumi) {
      final entries = app.bangumi.entriesFor(2);
      watching = entries.any((entry) => entry.status == BangumiStatus.watching);
      if (!app.personalizeHome) return;
      for (final (i, entry) in entries.indexed) {
        if (entry.isPrivate && app.bangumi.viewer != null) continue;
        if (i < 128) {
          _taste.collection(entry);
        } else {
          _taste.seen.add(entry.subject.slug);
        }
      }
    } else if (_current &&
        app.personalizeHome &&
        app.isAniListAuthenticated &&
        app.anilistAutoSync) {
      for (final media in _extra.recent) {
        final entry = media.mediaListEntry;
        if (entry == null || entry.isPrivate || media.isAdult) continue;
        _taste.record(
          id: '',
          titles: [media.englishTitle, media.romajiTitle, media.nativeTitle],
          labels: media.genres,
          weight: switch (entry.status) {
            AniListMediaStatus.dropped => -2,
            _ when entry.score > 0 && entry.score <= 4 => -1.5,
            _ when entry.score >= 8 => 2.5,
            AniListMediaStatus.planning => .6,
            AniListMediaStatus.paused => 0,
            _ => 1.5,
          },
        );
      }
    }
    if (!app.personalizeHome) return;
    Iterable<String> labels(String slug) {
      final id = app.bangumiSubjectFor(slug);
      if (id != null) {
        final item = app.catalog.memory(id)?.subject;
        if (item != null) return [...item.metaTags, ...item.tags];
      }
      return _items[slug]?.topics ?? const [];
    }

    for (final (i, item) in app.resumeListFor(mode: mode).indexed) {
      if (i < 80) {
        _taste.history(item, labels: labels(item.slug));
      } else {
        _taste.seen.add(item.slug);
      }
    }
    for (final (i, card) in app.bookmarks.indexed) {
      if (card.bangumiType != null && card.bangumiType != 2) continue;
      if (_mainland != (bangumiIdFromSlug(card.slug) != null)) continue;
      if (i < 80) {
        _taste.record(
          id: card.slug,
          titles: [card.enTitle, card.jpTitle],
          labels: [...card.genres, ...labels(card.slug)],
          weight: 1.25,
        );
      } else {
        _taste.seen.add(card.slug);
      }
    }
  }

  // Reuse the parsed catalog and local profile on repeated shuffles.
  // Prefer unseen items, then an older screen, then the previous screen.
  void start({bool shuffle = false}) {
    final older = _lastBatch;
    _lastBatch = shuffle
        ? {
            ...spotlight.map((s) => s.id),
            ...season.take(5).map((s) => s.id),
            ...picks.take(12).map((s) => s.id),
          }
        : const {};
    final previousPick = picks.firstOrNull?.id;
    _served.clear();
    picks = [];
    final eligible = _items.values.where(_available).toList();
    final current = eligible.where((c) => c.seasonal).toList();
    if (current.isEmpty && !shuffle) {
      spotlight = _fallback.where(_available).take(5).toList();
    } else {
      spotlight = pickHomeBatch(
        current.isEmpty ? _fallback : current,
        _taste,
        random,
        limit: current.isEmpty ? 5 : (current.length ~/ 3).clamp(1, 5),
        previousFirst: spotlight.firstOrNull?.id,
        recent: _lastBatch,
        older: older,
        spotlight: true,
      );
    }
    _served.addAll(spotlight.map((s) => s.id));
    final remaining = eligible.length - spotlight.length;
    season = pickHomeBatch(
      current,
      _taste,
      random,
      limit: math.min(14, remaining - math.min(12, remaining ~/ 3)),
      exclude: _served,
      recent: _lastBatch,
      older: older,
      previousFirst: season.firstOrNull?.id,
      spotlight: true,
    );
    // Reserve the whole seasonal strip, including its offscreen posters.
    final tray = season.isNotEmpty
        ? season
        : _mainland && updates.isEmpty
        ? trending
        : updates;
    _served.addAll(tray.map((s) => s.id));
    append(older: older, previousFirst: previousPick);
  }

  bool samePool(HomeSelection previous) =>
      (previous.seasonalBanner ||
          (_fallback.length == previous._fallback.length &&
              _fallback.indexed.every(
                (e) => e.$2.id == previous._fallback[e.$1].id,
              ))) &&
      _items.length == previous._items.length &&
      _items.values.every((e) => previous._items[e.id]?.seasonal == e.seasonal);

  /// An arriving page or a supplemental metadata response should not
  /// replace any visible items on screen while scrolling.
  void preserve(HomeSelection previous, {bool refreshPicks = false}) {
    List<HomeCandidate> retain(List<HomeCandidate> rows) => [
      for (final item in rows) _items[item.id] ?? item,
    ];
    spotlight = retain(previous.spotlight);
    season = retain(previous.season);
    _lastBatch = previous._lastBatch;
    _served.addAll(previous._served);
    if (refreshPicks) {
      _served.removeAll(previous.picks.map((item) => item.id));
      append();
    } else {
      for (final row in previous.picks) {
        if (!app.hiddenRecommendations.contains(row.id)) {
          picks.add(_items[row.id] ?? row);
          continue;
        }
        // Replace just the dismissed poster so the rest of the grid keeps
        // its position even when the viewer has scrolled several pages.
        final replacement = pickHomeBatch(
          _items.values,
          _taste,
          random,
          limit: 1,
          exclude: _served,
          recent: _lastBatch,
        ).firstOrNull;
        if (replacement != null) {
          _served.add(replacement.id);
          picks.add(replacement);
        }
      }
    }
  }

  void append({Set<String> older = const {}, String? previousFirst}) {
    final batch = pickHomeBatch(
      _items.values,
      _taste,
      random,
      limit: 12,
      exclude: _served,
      recent: _lastBatch,
      older: older,
      previousFirst: previousFirst,
    );
    _served.addAll(batch.map((s) => s.id));
    picks.addAll(batch);
  }
}
