import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/data/bangumi_catalog.dart';
import 'package:shiori/data/title_index.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/state/bangumi_session.dart';
import 'package:shiori/ui/bangumi/front.dart';
import 'package:shiori/ui/screens/root_shell.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'support/home_fixture.dart';

class _Api extends HomeBangumi {
  _Api() {
    rows = const [];
  }
  int weeks = 0, charts = 0;
  bool offline = false;

  @override
  Future<BangumiWeek> calendar() async {
    weeks++;
    if (offline) throw StateError('offline');
    return {
      for (var i = 1; i <= 7; i++) i: [BangumiSubject(id: i, name: 'Show $i')],
    };
  }

  @override
  Future<BangumiPage<BangumiSubject>> trending({
    int offset = 0,
    int limit = 20,
  }) async {
    charts++;
    if (offline) throw StateError('offline');
    return const BangumiPage(items: [BangumiSubject(id: 10, name: 'Top')]);
  }
}

class _English extends HomeSource {
  @override
  Future<HomeFeed> fetchHome() async =>
      const HomeFeed(featured: [], fresh: [], topWeek: [], topAll: []);
}

class _Cache extends PublicCatalogCache {
  @override
  Future<Map<String, dynamic>?> read(int id) async => null;
  @override
  Future<void> write(int id, Map<String, dynamic> value) async {}
}

Future<(_Api, AppController)> _open(
  WidgetTester t,
  DateTime Function() now,
) async {
  SharedPreferences.setMockInitialValues({});
  t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  t.view.physicalSize = const Size(390, 844);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final api = _Api();
  final first =
      DateTime.utc(2026, 12, 31, 15, 30).millisecondsSinceEpoch ~/ 60000;
  final app = AppController(
    bangumi: BangumiSession(client: api),
    client: _English(),
    catalogCache: _Cache(),
    titleIndex: TitleIndex(
      load: () async => '5\t\t\t20270101\ttv\t$first\t\t\tShow 5\n',
    ),
  );
  addTearDown(app.dispose);
  await t.runAsync(() async {
    await app.bootstrap(fetchRemote: false);
    await app.setViewingMode(ViewingMode.mainland);
    await app.catalog.refresh();
  });
  await t.pumpWidget(
    MaterialApp(
      locale: AppLanguage.en.locale,
      supportedLocales: AppLanguage.supportedLocales,
      localizationsDelegates: AppLanguage.localizationsDelegates,
      theme: buildNouveauTheme(app.palette, Brightness.light),
      home: RootShell(controller: app, now: now),
    ),
  );
  await t.pump();
  expect((api.weeks, api.charts), (1, 1));
  return (api, app);
}

void main() {
  test('JST day changes at 15:00 UTC regardless of device timezone or DST', () {
    final before = DateTime.parse('2026-12-31T22:59:59.999999+08:00');
    expect(bangumiDay(before), (
      date: DateTime.utc(2026, 12, 31),
      untilTomorrow: const Duration(microseconds: 1),
    ));
    for (final value in [
      DateTime.utc(2026, 12, 31, 15),
      DateTime.parse('2027-01-01T00:00:00+09:00'),
      DateTime.parse('2026-12-31T07:00:00-08:00').toLocal(),
    ]) {
      expect(bangumiDay(value), (
        date: DateTime.utc(2027),
        untilTomorrow: const Duration(days: 1),
      ));
    }
    final afterDst = DateTime.parse('2028-03-12T08:00:00-07:00');
    expect(bangumiDay(afterDst.toLocal()).date, DateTime.utc(2028, 3, 13));
  });

  testWidgets(
    'Home and selected Today roll over together once at JST midnight',
    (t) async {
      var now = DateTime.utc(2026, 12, 31, 14, 59, 59);
      final (api, _) = await _open(t, () => now);
      expect(find.text('Thu · JST'), findsOneWidget);
      await t.tap(find.text('Schedule'));
      await t.pump();
      await t.tap(find.text('Today'));
      await t.pump();
      expect(find.text('Show 4'), findsOneWidget);
      now = now.add(const Duration(milliseconds: 999));
      await t.pump(const Duration(milliseconds: 999));
      expect((api.weeks, api.charts), (1, 1));
      now = now.add(const Duration(milliseconds: 1));
      await t.pump(const Duration(milliseconds: 1));
      await t.pump();
      expect((api.weeks, api.charts), (2, 2));
      expect(api.searches.last.dates, ['>=2027-01-01', '<2027-04-01']);
      expect(find.text('Show 5'), findsOneWidget);
      expect(find.text('Show 4'), findsNothing);
      final strip = t.widget<NouveauDayPillStrip>(
        find.byType(NouveauDayPillStrip),
      );
      expect(strip.selectedIndex, 0);
      expect(strip.items.first.dateLabel, '01');
      await t.tap(find.byTooltip('Show airtimes'));
      await t.pump();
      expect(
        find.text('Beijing 12/31 23:30  ·  JST 1/1 00:30'),
        findsOneWidget,
      );
      await t.tap(find.text('Home'));
      await t.pump();
      expect(find.text('Fri · JST'), findsOneWidget);
      expect(find.text('Thu · JST'), findsNothing);
      expect((api.weeks, api.charts), (2, 2));
    },
  );

  testWidgets('Sleeping through multiple days refreshes once, even offline', (
    t,
  ) async {
    var now = DateTime.utc(2026, 12, 31, 14, 59, 59);
    final (api, _) = await _open(t, () => now);
    api.offline = true;
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    now = now.add(const Duration(days: 3));
    await t.pump(const Duration(days: 3));
    expect((api.weeks, api.charts), (1, 1));
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.pump();
    expect((api.weeks, api.charts), (2, 2));
    expect(find.text('Sun · JST'), findsOneWidget);
    for (int i = 0; i < 3; i++) {
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await t.pump();
    }
    expect((api.weeks, api.charts), (2, 2));
    now = now.add(const Duration(seconds: 1));
    await t.pump(const Duration(seconds: 1));
    expect((api.weeks, api.charts), (3, 3));
    expect(find.text('Mon · JST'), findsOneWidget);
  });

  testWidgets(
    'Hold future choices until they pass and avoid Bangumi requests in English mode',
    (t) async {
      var now = DateTime.utc(2026, 12, 31, 14, 59, 59);
      final (api, app) = await _open(t, () => now);
      await t.tap(find.text('Schedule'));
      await t.pump();
      await t.tap(find.text('Sat'));
      await t.pumpAndSettle();
      now = now.add(const Duration(seconds: 1));
      await t.pump(const Duration(seconds: 1));
      await t.pumpAndSettle();
      expect(find.text('Show 6'), findsOneWidget);
      final strip = t.widget<NouveauDayPillStrip>(
        find.byType(NouveauDayPillStrip),
      );
      expect(strip.selectedIndex, 1);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      now = now.add(const Duration(days: 2));
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await t.pumpAndSettle();
      expect(find.text('Show 7'), findsOneWidget);
      expect((api.weeks, api.charts), (3, 3));
      await t.tap(find.text('Home'));
      await t.pump();
      await app.setViewingMode(
        ViewingMode.english,
        tracker: TrackingService.bangumi,
      );
      await t.pump();
      now = now.add(const Duration(days: 1));
      await t.pump(const Duration(days: 1));
      expect((api.weeks, api.charts), (3, 3));
      await app.setViewingMode(ViewingMode.mainland);
      await t.pump();
      expect(find.text('Mon · JST'), findsOneWidget);
      expect((api.weeks, api.charts), (4, 4));
    },
  );
}
