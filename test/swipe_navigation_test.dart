import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/data/nine_anime/nine_anime_client.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/state/bangumi_session.dart';
import 'package:shiori/ui/bangumi/front.dart';
import 'package:shiori/ui/bangumi/hub.dart';
import 'package:shiori/ui/screens/root_shell.dart';
import 'package:shiori/ui/screens/schedule_screen.dart';
import 'package:shiori/ui/screens/shelf_screen.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'support/anilist_fixture.dart';
import 'support/home_fixture.dart';
import 'support/shiori_fonts.dart';

class _StubBangumiClient extends BangumiClient {
  @override
  Future<Map<int, List<BangumiSubject>>> calendar() async => {
    for (var day = 1; day <= 7; day++)
      day: [
        BangumiSubject(
          id: 900 + day,
          name: 'Day $day Show',
          nameCn: '周$day热番',
          score: 8.2,
          votes: 1200,
          collection: const {'doing': 500},
        ),
      ],
  };
}

class _StubScheduleSource extends NineAnimeClient {
  @override
  Future<List<ScheduleEntry>> fetchSchedule(DateTime jstDate) async {
    final y = jstDate.year.toString().padLeft(4, '0');
    final m = jstDate.month.toString().padLeft(2, '0');
    final d = jstDate.day.toString().padLeft(2, '0');
    return [
      ScheduleEntry(
        timeJst: '23:00',
        dateJst: '$y-$m-$d',
        airingAtUtc: DateTime.utc(jstDate.year, jstDate.month, jstDate.day, 14),
        enTitle: 'Show ${jstDate.month}-${jstDate.day}',
        jpTitle: 'ショウ ${jstDate.day}',
        episode: 'EP 1',
        infoUrl: 'https://example.com/show/${jstDate.day}',
        posterUrl: '',
      ),
    ];
  }
}

Future<AppController> _createApp(
  WidgetTester tester, {
  List<String> mode = const ['mainland', 'bangumi'],
}) async {
  SharedPreferences.setMockInitialValues({
    'shiori_viewing_mode_v1': mode,
    'shiori_app_language_v1': 'zh',
  });
  final source = _StubScheduleSource();
  final app = AppController(
    client: source,
    anilist: AniListFixture().client,
    catalogCache: HomeCache(),
    bangumi: BangumiSession(client: _StubBangumiClient()),
  );
  addTearDown(app.dispose);
  await tester.runAsync(() => app.bootstrap(fetchRemote: false));
  return app;
}

Widget _wrap(Widget child) => MaterialApp(
  debugShowCheckedModeBanner: false,
  locale: AppLanguage.zh.locale,
  supportedLocales: AppLanguage.supportedLocales,
  localizationsDelegates: AppLanguage.localizationsDelegates,
  theme: buildNouveauTheme(BotanicalPalette.coralRose, Brightness.light),
  home: child,
);

void main() {
  setUpAll(loadShioriFonts);

  testWidgets(
    'ShelfScreen swipes horizontally across My Anime, History, and Cache',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(390, 844);
      addTearDown(t.view.reset);

      final app = await _createApp(t, mode: const ['english', 'aniList']);
      final pane = ValueNotifier<int>(0);
      addTearDown(pane.dispose);

      await t.pumpWidget(
        _wrap(
          NouveauPage(
            body: ShelfScreen(controller: app, paneNotifier: pane),
          ),
        ),
      );
      await t.pumpAndSettle();

      expect(pane.value, 0);
      expect(find.byType(NouveauSwipePager), findsOneWidget);

      await t.fling(find.byType(NouveauSwipePager), const Offset(-260, 0), 900);
      await t.pumpAndSettle();
      expect(pane.value, 1);

      await t.fling(find.byType(NouveauSwipePager), const Offset(-260, 0), 900);
      await t.pumpAndSettle();
      expect(pane.value, 2);

      await t.fling(find.byType(NouveauSwipePager), const Offset(260, 0), 900);
      await t.pumpAndSettle();
      expect(pane.value, 1);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('BangumiHub swipes horizontally across sub-tabs', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(390, 844);
    addTearDown(t.view.reset);

    final app = await _createApp(t);
    await t.pumpWidget(
      _wrap(NouveauPage(body: BangumiHub(controller: app, embedded: true))),
    );
    await t.pumpAndSettle();

    final pager = find.byType(NouveauSwipePager);
    expect(pager, findsOneWidget);
    // Guest embedded mode starts on index 1 (探索)
    expect(t.widget<NouveauSwipePager>(pager).index, 1);

    // Swipe right -> index 0 (收藏)
    await t.fling(pager, const Offset(260, 0), 900);
    await t.pumpAndSettle();
    expect(t.widget<NouveauSwipePager>(pager).index, 0);

    // Swipe left twice -> index 2 (人物)
    await t.fling(pager, const Offset(-260, 0), 900);
    await t.pumpAndSettle();
    await t.fling(pager, const Offset(-260, 0), 900);
    await t.pumpAndSettle();
    expect(t.widget<NouveauSwipePager>(pager).index, 2);
    expect(t.takeException(), isNull);
  });

  testWidgets(
    'BangumiCalendar swipes horizontally across days and opens filter sheet',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(390, 844);
      addTearDown(t.view.reset);

      final app = await _createApp(t);
      await t.runAsync(() => app.catalog.refresh());
      final today = DateTime(2026, 4, 6); // Monday
      await t.pumpWidget(
        _wrap(
          NouveauPage(
            body: BangumiCalendar(controller: app, today: today),
          ),
        ),
      );
      await t.pumpAndSettle();

      final pager = find.byType(NouveauSwipePager);
      expect(pager, findsOneWidget);
      expect(t.widget<NouveauSwipePager>(pager).index, 0);
      expect(find.textContaining('周1热番'), findsOneWidget);

      // Swipe left to Tuesday
      await t.fling(pager, const Offset(-260, 0), 900);
      await t.pumpAndSettle();
      expect(t.widget<NouveauSwipePager>(pager).index, 1);
      expect(find.textContaining('周2热番'), findsOneWidget);

      // Open filter sheet from compact filter pill
      await t.tap(find.textContaining('筛选'));
      await t.pumpAndSettle();
      expect(find.text('放送表筛选'), findsOneWidget);
      expect(find.text('隐藏已抛弃'), findsOneWidget);
      expect(find.text('精简冷门杂项'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('ScheduleScreen swipes horizontally across days', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(390, 844);
    addTearDown(t.view.reset);

    final app = await _createApp(t, mode: const ['english', 'aniList']);
    await t.pumpWidget(
      _wrap(
        NouveauPage(
          body: ScheduleScreen(
            controller: app,
            today: DateTime.utc(2026, 4, 6),
          ),
        ),
      ),
    );
    await t.pump(const Duration(milliseconds: 300));
    await t.pump(const Duration(milliseconds: 300));

    final pager = find.byType(NouveauSwipePager);
    expect(pager, findsOneWidget);
    final initial = t.widget<NouveauSwipePager>(pager).index;

    await t.fling(pager, const Offset(-260, 0), 900);
    await t.pump(const Duration(milliseconds: 300));
    await t.pump(const Duration(milliseconds: 300));
    expect(t.widget<NouveauSwipePager>(pager).index, initial + 1);
    expect(t.takeException(), isNull);
  });

  testWidgets('RootShell re-tapping active dock tab scrolls back to top', (
    t,
  ) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(390, 844);
    addTearDown(t.view.reset);

    final app = await _createApp(t);
    await t.pumpWidget(_wrap(RootShell(controller: app)));
    await t.pumpAndSettle();

    final dock = find.byType(PrismGlassDock);
    final scheduleIcon = find.descendant(
      of: dock,
      matching: find.byIcon(Icons.schedule_rounded),
    );
    await t.tap(scheduleIcon);
    await t.pumpAndSettle();

    await t.tap(scheduleIcon);
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  });

  testWidgets(
    'ShelfScreen + BangumiShelfPane 2-level nested pager hands off at inner boundary',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(390, 844);
      addTearDown(t.view.reset);

      final app = await _createApp(t);
      final pane = ValueNotifier<int>(0);
      addTearDown(pane.dispose);

      await t.pumpWidget(
        _wrap(
          NouveauPage(
            body: ShelfScreen(controller: app, paneNotifier: pane),
          ),
        ),
      );
      await t.pumpAndSettle();

      final innerPager = find.byKey(const ValueKey('bgm-shelf-status-pager'));
      expect(innerPager, findsOneWidget);
      expect(pane.value, 0);

      // Swipe across remaining inner Bangumi status tabs to the rightmost edge
      final innerWidget = t.widget<NouveauSwipePager>(innerPager);
      final startIdx = innerWidget.index;
      final lastIdx = innerWidget.count - 1;
      for (var step = startIdx + 1; step <= lastIdx; step++) {
        await t.fling(innerPager, const Offset(-260, 0), 900);
        await t.pumpAndSettle();
        expect(t.widget<NouveauSwipePager>(innerPager).index, step);
        expect(pane.value, 0);
      }

      // Now at rightmost inner status tab: one more swipe left hands off to ShelfScreen (0 -> 1: 观看历史)!
      await t.fling(innerPager, const Offset(-260, 0), 900);
      await t.pumpAndSettle();
      expect(pane.value, 1);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'BangumiCalendar boundary swipe seamlessly crosses from Next7 to Past7',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(390, 844);
      addTearDown(t.view.reset);

      final app = await _createApp(t);
      await t.runAsync(() => app.catalog.refresh());
      final today = DateTime(2026, 4, 6); // Monday
      await t.pumpWidget(
        _wrap(
          NouveauPage(
            body: BangumiCalendar(controller: app, today: today),
          ),
        ),
      );
      await t.pumpAndSettle();

      // At index 0 (Today in Next7), drag right past left boundary -> flips to Past7 (Yesterday = Sunday = 周7热番)
      await t.drag(find.byType(NouveauSwipePager), const Offset(150, 0));
      await t.pumpAndSettle();
      expect(find.textContaining('周7热番'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );
}
