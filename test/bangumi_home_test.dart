import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shiori/data/bangumi_catalog.dart';
import 'package:shiori/data/title_index.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/state/bangumi_session.dart';
import 'package:shiori/ui/bangumi/front.dart';
import 'package:shiori/ui/bangumi/spotlight.dart';
import 'package:shiori_ui/shiori_ui.dart';

const _local = BangumiSubject(id: 1, name: 'Bundled');
const _airing = BangumiSubject(id: 2, name: 'Airing');
const _popular = BangumiSubject(id: 3, name: 'Popular');
const _old = BangumiSubject(id: 4, name: 'Earlier');

class _Api extends BangumiClient {
  late final week = Completer<BangumiWeek>();
  late final chart = Completer<BangumiPage<BangumiSubject>>();
  int weeks = 0, charts = 0;
  @override
  Future<BangumiWeek> calendar() {
    weeks++;
    return week.future;
  }

  @override
  Future<BangumiPage<BangumiSubject>> trending({
    int offset = 0,
    int limit = 20,
  }) {
    charts++;
    return chart.future;
  }
}

class _Index extends TitleIndex {
  int reads = 0;
  Completer<void>? delay;
  @override
  Future<BangumiWeek> week(DateTime date) async {
    reads++;
    await delay?.future;
    return const {
      1: [_local],
    };
  }
}

class _Cache extends PublicCatalogCache {
  Map<String, dynamic>? home;
  Completer<void>? delay;
  @override
  Future<Map<String, dynamic>?> read(int id) async {
    await delay?.future;
    return home;
  }

  @override
  Future<void> write(int id, Map<String, dynamic> data) async {
    expectSync(id, 0);
    home = data;
  }

  void seed() {
    home = {
      'days': {
        '1': [_old.toJson()],
      },
      'top': [_popular.toJson()],
    };
  }
}

void main() {
  late _Api api;
  late _Index index;
  late _Cache cache;
  late AppController app;
  late BangumiCatalog catalog;
  setUp(() {
    api = _Api();
    index = _Index();
    cache = _Cache();
    app = AppController(
      bangumi: BangumiSession(client: api),
      titleIndex: index,
      catalogCache: cache,
    );
    catalog = app.catalog;
  });
  tearDown(() => app.dispose());

  testWidgets('slow Home shows local airtimes, never a made-up chart', (
    t,
  ) async {
    final loading = catalog.refresh();
    await t.pumpWidget(
      MaterialApp(
        theme: buildNouveauTheme(app.palette, Brightness.light),
        home: Scaffold(
          body: BangumiFront(
            controller: app,
            today: DateTime.utc(2026, 12, 28),
            onSearch: () {},
            onHistory: () {},
          ),
        ),
      ),
    );
    BangumiSpotlight banner() => t.widget(find.byType(BangumiSpotlight));
    expect(banner().items, isEmpty);
    await t.pump(const Duration(seconds: 1));
    await t.pump();
    expect(banner().items.single.id, _local.id);
    expect(banner().fromChart, isFalse);
    expect(cache.home, isNull);
    expect(catalog.refresh(), same(loading));
    api.chart.complete(const BangumiPage(items: [_popular]));
    await t.pump();
    await t.pump();
    expect(banner().items.single.id, _popular.id);
    expect(banner().fromChart, isTrue);
    expect(cache.home!['days'], isEmpty);
    expect(cache.home!['top'].single['id'], _popular.id);
    api.week.completeError(StateError('offline'));
    await loading;
    expect(catalog.calendar[1]!.single.id, _local.id);
    expect(cache.home!['days'], isEmpty);
    expect((index.reads, api.weeks, api.charts), (1, 1, 1));
  });

  testWidgets('a fast calendar is cached with the old chart while refreshing', (
    t,
  ) async {
    cache.seed();
    final loading = catalog.refresh();
    await t.pump(const Duration(seconds: 1));
    expect(catalog.calendar[1]!.single.id, _old.id);
    expect(catalog.trending.single.id, _popular.id);
    api.week.complete(const {
      1: [_airing],
    });
    await t.pump();
    expect(catalog.loading, isTrue);
    expect(cache.home!['days']['1'].single['id'], _airing.id);
    expect(cache.home!['top'].single['id'], _popular.id);
    api.chart.completeError(StateError('offline'));
    await loading;
    expect(catalog.trending.single.id, _popular.id);
    expect(catalog.trendingOffline, isTrue);
    expect(index.reads, 0);
  });

  testWidgets('late disk and local results cannot replace a fresh schedule', (
    t,
  ) async {
    cache.seed();
    cache.delay = Completer<void>();
    index.delay = Completer<void>();
    final loading = catalog.refresh();
    await t.pump(const Duration(milliseconds: 700));
    expect((api.weeks, api.charts, index.reads), (1, 1, 1));
    api.week.complete(const {
      1: [_airing],
    });
    await t.pump();
    expect(catalog.calendar[1]!.single.id, _airing.id);
    cache.delay!.complete();
    await t.pump();
    index.delay!.complete();
    api.chart.completeError(StateError('offline'));
    await loading;
    expect(catalog.calendar[1]!.single.id, _airing.id);
    expect(catalog.trending.single.id, _popular.id);
    expect(cache.home!['days']['1'].single['id'], _airing.id);
  });

  testWidgets('a blocked disk cannot prevent a fast online refresh', (t) async {
    cache.delay = Completer<void>();
    final loading = catalog.refresh();
    api.week.complete(const {
      1: [_airing],
    });
    api.chart.complete(const BangumiPage(items: [_popular]));
    await t.pump();
    expect(catalog.calendar[1]!.single.id, _airing.id);
    expect(catalog.trending.single.id, _popular.id);
    expect(catalog.loading, isFalse);
    await t.pump(const Duration(seconds: 1));
    await loading;
    expect(index.reads, 0);
    expect(cache.home!.keys, unorderedEquals(['at', 'days', 'top']));
    expect(cache.home!['at'], isNotNull);
    cache.delay!.complete();
    await t.pump();
  });

  testWidgets(
    'an early failure shows the local week without waiting for the chart',
    (t) async {
      final loading = catalog.refresh();
      api.week.completeError(StateError('offline'));
      await t.pump();
      expect(catalog.calendar[1]!.single.id, _local.id);
      expect(catalog.weekLoading, isFalse);
      expect(catalog.trendingLoading, isTrue);
      api.chart.completeError(StateError('offline'));
      await loading;
      await t.pump(const Duration(seconds: 1));
      expect(index.reads, 1);
      expect(cache.home, isNull);
    },
  );
}
