import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/core/rules/kazumi_rule.dart';
import 'package:shiori/data/bangumi/bangumi_models.dart';
import 'package:shiori/data/bangumi_airing.dart';
import 'package:shiori/data/title_index.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/models/schedule_period.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/anilist/discover.dart';
import 'package:shiori/ui/bangumi/browse.dart';
import 'package:shiori/ui/bangumi/spotlight.dart';
import 'package:shiori/ui/bangumi/up_next.dart';
import 'package:shiori/ui/screens/discover_screen.dart';
import 'package:shiori/ui/screens/home_screen.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'support/anilist_fixture.dart';
import 'support/home_fixture.dart';

final _home = find.byKey(const ValueKey('home-content'));
final _shuffle = find.byKey(const ValueKey('home-shuffle'));
final _recommended = find.byWidgetPredicate(
  (w) => w is NouveauPosterCard && w.onSecondaryAction != null,
);

// Keep all three categories visible regardless of the day the tests run.
class _TodayBangumi extends HomeBangumi {
  _TodayBangumi(this.weekday);
  final int weekday;

  @override
  Future<Map<int, List<BangumiSubject>>> calendar() async => {weekday: rows};
}

class _Fixture {
  _Fixture(this.mainland, {this.mixed = false, this.watching = false});
  final bool mainland, mixed, watching;
  final today = bangumiDay(DateTime.now()).date;
  late final bgm = _TodayBangumi(today.weekday);
  final source = HomeSource();
  final api = AniListFixture();
  late final app = AppController(
    client: source,
    anilist: api.client,
    bangumi: HomeSession(
      client: bgm,
      rows: [if (watching) BangumiEntry(subject: homeSubject(1))],
    ),
    titleIndex: TitleIndex(load: () async => ''),
    catalogCache: HomeCache(),
  );
  int history = 0, searches = 0;
  Future<void> launch(
    WidgetTester tester, {
    Size size = const Size(390, 844),
    double scale = 1,
    bool zh = true,
    bool loading = false,
  }) async {
    SharedPreferences.setMockInitialValues({
      'shiori_viewing_mode_v1': [
        mainland ? 'mainland' : 'english',
        mainland || mixed ? 'bangumi' : 'aniList',
      ],
      'shiori_app_language_v1': zh ? 'zh' : 'en',
    });
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    addTearDown(app.dispose);
    bgm.rows = List.generate(
      75,
      (i) => homeSubject(i + 1, date: today.toIso8601String().substring(0, 10)),
    );
    bgm.chart = [bgm.rows[5], bgm.rows[3]];
    await tester.runAsync(() async {
      await app.bootstrap(fetchRemote: false);
      if (loading) return;
      await app.refreshHome();
      await app.loadSeason(day: today);
    });
    if (loading) unawaited(app.loadSeason(day: today));
    await tester.pumpWidget(
      MaterialApp(
        locale: (zh ? AppLanguage.zh : AppLanguage.en).locale,
        supportedLocales: AppLanguage.supportedLocales,
        localizationsDelegates: AppLanguage.localizationsDelegates,
        theme: buildNouveauTheme(
          BotanicalPalette.coralRose,
          zh ? Brightness.dark : Brightness.light,
        ),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: Scaffold(
          body: HomeScreen(
            controller: app,
            mainland: mainland,
            today: today,
            onNavigateTab: () => history++,
            onSearch: () => searches++,
          ),
        ),
      ),
    );
    if (!loading) await tester.pumpAndSettle();
  }

  String first(WidgetTester tester) => mainland
      ? tester
            .widget<BangumiSpotlight>(find.byType(BangumiSpotlight))
            .items
            .first
            .title
      : tester
            .widget<NouveauHeroSpotlightCarousel>(
              find.byType(NouveauHeroSpotlightCarousel),
            )
            .slides
            .first
            .title;

  ScrollController controller(WidgetTester tester) =>
      tester.widget<CustomScrollView>(_home).controller!;
}

void main() {
  // Measure both scripts with the bundled fonts. Square fallback glyphs can't
  // represent short Latin labels or the display face's fallback to Chinese.
  setUpAll(() async {
    for (final (family, asset) in [
      (kNouveauDisplayFont, 'PlayfairDisplay-Variable.ttf'),
      (kNouveauCjkFont, 'ShioriText-Regular.ttf'),
    ]) {
      final loader = FontLoader(family);
      loader.addFont(rootBundle.load('packages/shiori_ui/assets/fonts/$asset'));
      await loader.load();
    }
  });

  for (final mainland in [true, false]) {
    final mode = mainland ? 'Bangumi' : 'AniList';
    for (final (width, scale) in [(320.0, 2.0), (390.0, 1.0), (1320.0, 1.0)]) {
      testWidgets(
        '$mode keeps its spotlight and next section in place at $width, $scale×',
        (t) async {
          final f = _Fixture(mainland);
          if (mainland) {
            f.bgm.gate = Completer();
          } else {
            f.source.gate = Completer();
          }
          await f.launch(
            t,
            size: Size(width, 900),
            scale: scale,
            loading: true,
          );
          final heading = find.byWidgetPredicate((w) => w is NouveauHeadingBar);
          final skeleton = t.getRect(
            find.byType(mainland ? BangumiSpotlight : NouveauSpotlightSkeleton),
          );
          expect(f.app.homeCatalog.loading, isTrue);
          expect(skeleton.center.dx, width / 2);
          expect(
            skeleton.width,
            lessThanOrEqualTo(NouveauPosterLayout.maxContentWidth),
          );
          expect(t.getTopLeft(heading).dy - skeleton.bottom, closeTo(8, .01));
          if (mainland) {
            f.bgm.gate!.complete(BangumiPage(items: f.bgm.rows));
          } else {
            f.source.gate!.complete(f.source.rows);
          }
          await t.pumpAndSettle();
          expect(f.app.homeCatalog.loading, isFalse);
          expect(f.first(t), isNotEmpty);
          final hero = t.getRect(
            find.byType(
              mainland ? BangumiSpotlight : NouveauHeroSpotlightCarousel,
            ),
          );
          expect(hero, skeleton);
          expect(t.getTopLeft(heading).dy - hero.bottom, closeTo(8, .01));
          expect(t.takeException(), isNull);
        },
      );
    }

    testWidgets(
      '$mode opens discovery from Home in one tap and keeps the shelf shortcut',
      (t) async {
        final f = _Fixture(mainland);
        await f.launch(t);
        expect(find.text('当季新番'), findsOneWidget);
        expect(find.text('猜你喜欢'), findsOneWidget);
        expect(find.text('继续观看'), findsNothing);
        expect(find.text(mainland ? '热门番剧' : '本周热门'), findsOneWidget);
        expect(find.text('探索'), findsOneWidget);
        await t.tap(find.byTooltip('观看历史'));
        await t.tap(find.byTooltip('搜索番剧'));
        expect((f.history, f.searches), (1, 1));
        await t.tap(find.byTooltip('探索 $mode'));
        await t.pumpAndSettle();
        if (mainland) {
          final route = t.widget<BgmBrowse>(find.byType(BgmBrowse));
          expect(route.sort, 'trend');
          expect(route.focus, isFalse);
          expect(f.bgm.trends, 2);
        } else {
          final route = t.widget<AniListDiscover>(find.byType(AniListDiscover));
          expect(route.initialSection, 'this-season');
        }
        expect(t.takeException(), isNull);
      },
    );

    testWidgets(
      '$mode preserves a selection on rebuild and redraws instantly on shuffle and pull',
      (t) async {
        final f = _Fixture(mainland);
        await f.launch(t);
        final before = f.first(t);
        int seasonRequests() =>
            f.source.requests.where((r) => r.season.isNotEmpty).length +
            f.bgm.searches.length;
        final requests = seasonRequests();
        await f.app.setPalette(BotanicalPalette.celadon);
        await t.pumpAndSettle();
        expect(f.first(t), before);
        await t.tap(_shuffle);
        await t.pumpAndSettle();
        final second = f.first(t);
        expect(second, isNot(before));
        expect(seasonRequests(), requests);
        expect(
          f.bgm.pages.length +
              f.source.requests.where((r) => r.season.isEmpty).length,
          1,
        );
        final refresh = t.widget<RefreshIndicator>(
          find.byType(RefreshIndicator),
        );
        await refresh.onRefresh();
        await t.pumpAndSettle();
        expect(f.first(t), isNot(second));
        expect(t.takeException(), isNull);
      },
    );

    testWidgets(
      '$mode seasonal chevron carries the actual quarter into the full results',
      (t) async {
        final f = _Fixture(mainland);
        await f.launch(t);
        final period = SchedulePeriod.current(f.today);
        await t.tap(find.byTooltip('查看全部'));
        await t.pumpAndSettle();
        if (mainland) {
          final route = t.widget<BgmBrowse>(find.byType(BgmBrowse));
          expect(route.sort, 'heat');
          expect(route.season, period.season!.index + 1);
          expect(route.year, period.startYear);
          expect(f.bgm.searches.last.dates.first, '>=${period.startDate}');
        } else {
          final filter = t
              .widget<DiscoverScreen>(find.byType(DiscoverScreen))
              .initialFilter;
          expect(filter.year, '${period.startYear}');
          expect(
            find.text('${period.startYear} 年 ${period.startMonth} 月新番'),
            findsOneWidget,
          );
          expect(f.source.requests.last.season, period.season!.aniListName);
          expect(f.source.requests.last.sort, 'popularity');
        }
        expect(t.takeException(), isNull);
      },
    );

    for (final (size, scale) in [
      (const Size(320, 640), 1.8),
      (const Size(1220, 800), 1.2),
    ]) {
      testWidgets('$mode keeps discovery reachable at $size and text $scale×', (
        t,
      ) async {
        final f = _Fixture(mainland);
        await f.launch(t, size: size, scale: scale, zh: false);
        final discover = find.byTooltip(
          mainland ? 'Explore Bangumi' : 'Discover on AniList',
        );
        expect(discover.hitTestable(), findsOneWidget);
        await t.scrollUntilVisible(
          _shuffle,
          160,
          scrollable: find
              .descendant(of: _home, matching: find.byType(Scrollable))
              .first,
        );
        await t.pumpAndSettle();
        expect(_shuffle.hitTestable(), findsOneWidget);
        expect(t.takeException(), isNull);
      });
    }
  }

  testWidgets(
    'all four English shortcuts are reachable without swiping on a phone',
    (t) async {
      final f = _Fixture(false);
      await f.launch(t, size: const Size(320, 640), zh: false);
      for (final label in ['Season', 'Weekly', 'Latest', 'All time']) {
        final tab = find.text(label);
        expect(tab.hitTestable(), findsOneWidget);
        expect(
          t.getRect(tab).right,
          lessThan(t.getRect(find.byTooltip('View all').first).left),
        );
      }
      await t.tap(find.text('All time'));
      await t.pumpAndSettle();

      // A partial refresh can remove the selected chart, leaving three tabs.
      f.app.seedForTest(feed: homeFeed()..topAll.clear());
      await t.pumpAndSettle();
      expect(find.text('All time'), findsNothing);
      final latest = find.text('Latest');
      expect(latest.hitTestable(), findsOneWidget);
      expect(
        t.getRect(latest).right,
        lessThan(t.getRect(find.byTooltip('View all').first).left),
      );
      expect(t.widget<Text>(latest).semanticsLabel, 'Latest updates');
      await t.tap(latest);
      await t.pumpAndSettle();
      await t.tap(find.byTooltip('View all'));
      await t.pumpAndSettle();
      expect(f.source.requests.last.sort, 'latest');
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'the seasonal listing still works with a custom keyword search source',
    (t) async {
      final f = _Fixture(false);
      await f.launch(t);
      final custom = KazumiRule.fromJson({'name': 'Example'});
      await f.app.addCustomRule(custom);
      f.app.selectRule(f.app.rules.indexOf(custom));
      await t.pumpAndSettle();
      final count = f.source.requests.length;
      await t.tap(find.byTooltip('查看全部'));
      await t.pumpAndSettle();
      expect(f.source.requests.length, count + 1);
      expect(f.source.requests.last.season, isNotEmpty);
      expect(f.app.activeRule, same(custom));
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'English plus Bangumi keeps the playable feed and opens Bangumi without querying AniList',
    (t) async {
      final f = _Fixture(false, mixed: true);
      await f.launch(t);
      expect(f.api.calls, isEmpty);
      expect(find.byType(NouveauHeroSpotlightCarousel), findsOneWidget);
      await t.tap(find.byTooltip('探索 Bangumi'));
      await t.pumpAndSettle();
      expect(find.byType(BgmBrowse), findsOneWidget);
      expect(f.api.calls, isEmpty);
    },
  );

  testWidgets(
    'a near-bottom scroll appends cached results and keeps the reading position while the next page arrives',
    (t) async {
      final f = _Fixture(true);
      await f.launch(t);
      expect(f.bgm.pages, isEmpty);
      final gate = f.bgm.next = Completer<BangumiPage<BangumiSubject>>();
      final scroll = f.controller(t);
      final bottom = scroll.position.maxScrollExtent;
      scroll.jumpTo(bottom - 120);
      await t.pump();
      await t.pump();
      expect(f.bgm.pages, hasLength(1));
      expect(scroll.position.maxScrollExtent, greaterThan(bottom));
      final visible = t
          .widgetList<NouveauPosterCard>(find.byType(NouveauPosterCard))
          .map((e) => e.key)
          .toList();
      expect(visible, isNotEmpty);
      expect(visible.toSet(), hasLength(visible.length));
      gate.complete(BangumiPage(items: f.bgm.archive));
      await t.pumpAndSettle();
      expect(scroll.offset, closeTo(bottom - 120, 1));
      expect(
        t
            .widgetList<NouveauPosterCard>(find.byType(NouveauPosterCard))
            .map((e) => e.key),
        visible,
      );
      expect(f.bgm.pages, hasLength(1));
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'a failed archive request does not loop and retry works in place',
    (t) async {
      final f = _Fixture(true);
      await f.launch(t);
      final gate = f.bgm.next = Completer<BangumiPage<BangumiSubject>>();
      final scroll = f.controller(t);
      scroll.jumpTo(scroll.position.maxScrollExtent - 1);
      await t.pump();
      gate.completeError(StateError('offline'));
      await t.pumpAndSettle();
      scroll.jumpTo(scroll.position.maxScrollExtent);
      await t.pumpAndSettle();
      expect(f.bgm.pages, hasLength(1));
      final retry = find.text('加载失败，点按重试');
      expect(retry, findsOneWidget);
      f.bgm.next = null;
      await t.tap(retry);
      await t.pumpAndSettle();
      expect(f.bgm.pages, hasLength(2));
      expect(f.bgm.pages.first, f.bgm.pages.last);
      expect(find.text('加载失败，点按重试'), findsNothing);
    },
  );

  testWidgets(
    'long press replaces one recommendation, restores visibility, and can turn off personalization',
    (t) async {
      final f = _Fixture(true);
      await f.launch(t);
      final scroll = f.controller(t);
      scroll.jumpTo(510);
      await t.pumpAndSettle();
      List<Key?> visibleKeys() => t
          .widgetList<NouveauPosterCard>(_recommended.hitTestable())
          .map((w) => w.key)
          .toList();
      final before = visibleKeys();
      expect(before.length, greaterThanOrEqualTo(3));
      await t.longPress(_recommended.hitTestable().first);
      await t.pumpAndSettle();
      await t.tap(find.text('不感兴趣'));
      await t.pumpAndSettle();
      expect(f.app.hiddenRecommendations, hasLength(1));
      expect(find.text('已从推荐中隐藏'), findsOneWidget);
      final after = visibleKeys();
      expect(after.first, isNot(before.first));
      expect(after.skip(1), before.skip(1));
      expect(scroll.offset, 510);
      scroll.jumpTo(0);
      await t.pumpAndSettle();
      await t.tap(find.byTooltip('推荐偏好'));
      await t.pumpAndSettle();
      await t.tap(find.text('恢复 1 部已隐藏的作品'));
      await t.pumpAndSettle();
      expect(f.app.hiddenRecommendations, isEmpty);
      expect(find.text('已恢复 1 部作品的推荐资格'), findsOneWidget);
      await t.tap(find.text('个性化推荐'));
      await t.pumpAndSettle();
      expect(f.app.personalizeHome, isFalse);
      expect(find.text('推荐将不再参考个人记录'), findsOneWidget);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(find.text('随便看看'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('Shift+F10 hides only the focused recommendation', (t) async {
    final f = _Fixture(false);
    await f.launch(t);
    f.controller(t).jumpTo(510);
    await t.pumpAndSettle();
    final cards = _recommended.hitTestable();
    final card = t.widget<NouveauPosterCard>(cards.at(1));
    final id = (card.key! as ValueKey<String>).value.substring(
      'recommended-'.length,
    );
    Finder caption(int index) => find.descendant(
      of: cards.at(index),
      matching: find.text(t.widget<NouveauPosterCard>(cards.at(index)).title),
    );
    Focus.of(t.element(caption(0))).requestFocus();
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.tab);
    await t.pumpAndSettle();
    final focused = Focus.of(t.element(caption(1)));
    expect(focused.hasPrimaryFocus, isTrue);
    expect(t.getSemantics(caption(1)).hintOverrides?.onLongPressHint, '推荐偏好');
    final sheet = find.byType(NouveauGlassBottomSheet);
    await t.sendKeyEvent(LogicalKeyboardKey.contextMenu);
    await t.pumpAndSettle();
    expect(sheet, findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(sheet, findsNothing);
    expect(focused.hasPrimaryFocus, isTrue);
    expect(f.app.hiddenRecommendations, isEmpty);
    await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await t.sendKeyDownEvent(LogicalKeyboardKey.f10);
    await t.sendKeyRepeatEvent(LogicalKeyboardKey.f10);
    await t.sendKeyUpEvent(LogicalKeyboardKey.f10);
    await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await t.pumpAndSettle();
    expect(sheet, findsOneWidget);
    expect(
      find.descendant(of: sheet, matching: find.text(card.title)),
      findsOneWidget,
    );
    final hide = find.text('不感兴趣');
    expect(hide, findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.tab);
    await t.pumpAndSettle();
    expect(Focus.of(t.element(hide)).hasPrimaryFocus, isTrue);
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    expect(sheet, findsNothing);
    expect(f.app.hiddenRecommendations, {id});
    expect(find.byKey(card.key!), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets(
    'Bangumi phone menu stays outside the shelf and opens each destination',
    (t) async {
      final f = _Fixture(true);
      await f.launch(t);
      final menu = find.byTooltip('Bangumi 快捷入口');
      final all = find.byTooltip('查看全部');
      expect(menu.hitTestable(), findsOneWidget);
      expect(t.getSemantics(menu).tooltip, 'Bangumi 快捷入口');
      expect(
        find.ancestor(of: menu, matching: find.byType(NouveauScrollStrip)),
        findsNothing,
      );
      expect(t.getRect(menu).right, lessThanOrEqualTo(t.getRect(all).left));
      for (final label in ['当季新番', '热门番剧', '今日放送']) {
        final tab = find.text(label);
        expect(tab.hitTestable(), findsOneWidget);
        expect(t.getRect(tab).right, lessThanOrEqualTo(t.getRect(menu).left));
      }
      expect(find.text('排行榜'), findsNothing);
      await t.tap(find.text('今日放送'));
      await t.pumpAndSettle();
      expect(all, findsNothing);
      final date = find.textContaining(' · JST');
      expect(date.hitTestable(), findsOneWidget);
      expect(t.getRect(date).right, lessThanOrEqualTo(390));
      expect(t.getRect(date).left, greaterThanOrEqualTo(t.getRect(menu).right));

      for (final label in ['排行榜', '新作', '离线番库']) {
        await t.tap(menu);
        await t.pumpAndSettle();
        expect(find.text('追番更新'), findsNothing);
        await t.tap(find.text(label));
        await t.pumpAndSettle();
        final route = t.widget<BgmBrowse>(find.byType(BgmBrowse));
        switch (label) {
          case '排行榜':
            expect(route.sort, 'rank');
          case '新作':
            expect((route.sort, route.year), ('date', f.today.year));
          case '离线番库':
            expect(route.offline, isTrue);
        }
        await t.binding.handlePopRoute();
        await t.pumpAndSettle();
      }
      await t.tap(find.text('热门番剧'));
      await t.pumpAndSettle();
      expect(all.hitTestable(), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );

  for (final zh in [true, false]) {
    testWidgets(
      'Short ${zh ? 'Chinese' : 'English'} Bangumi tabs keep full names for screen readers',
      (t) async {
        final f = _Fixture(true);
        await f.launch(t, size: const Size(320, 844), zh: zh);
        final menu = find.byTooltip(zh ? 'Bangumi 快捷入口' : 'Bangumi shortcuts');
        final labels = zh
            ? {'新番': '当季新番', '热门': '热门番剧', '今日': '今日放送'}
            : {
                'Season': 'This season',
                'Trending': 'Trending',
                'Today': 'Airing today',
              };
        final menuRect = t.getRect(menu);
        for (final entry in labels.entries) {
          final tab = find.text(entry.key);
          expect(tab.hitTestable(), findsOneWidget);
          expect(t.getSemantics(tab).label, entry.value);
          expect(t.getRect(tab).right, lessThan(menuRect.left));
        }
        await t.tap(find.text(labels.keys.last));
        await t.pumpAndSettle();
        expect(t.getRect(menu), menuRect);
        expect(find.textContaining(' · JST').hitTestable(), findsOneWidget);
        expect(t.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'Large English Bangumi categories wrap and the menu keeps Up next',
    (t) async {
      final f = _Fixture(true, watching: true);
      await f.launch(t, size: const Size(320, 960), scale: 1.8, zh: false);
      final menu = find.byTooltip('Bangumi shortcuts');
      expect(menu.hitTestable(), findsOneWidget);
      expect(find.byTooltip('View all').hitTestable(), findsOneWidget);
      for (final label in ['This season', 'Trending', 'Airing today']) {
        expect(find.text(label).hitTestable(), findsOneWidget);
      }
      await t.tap(find.text('Airing today'));
      await t.pumpAndSettle();
      expect(find.textContaining(' · JST').hitTestable(), findsOneWidget);
      await t.tap(menu);
      await t.pumpAndSettle();
      for (final label in [
        'Up next',
        'Top rated',
        'New releases',
        'Offline catalog',
      ]) {
        expect(find.text(label).hitTestable(), findsOneWidget);
      }
      await t.tap(find.text('Up next'));
      await t.pumpAndSettle();
      expect(find.byType(BgmUpNextPage), findsOneWidget);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('Roomy Bangumi shelves keep every shortcut directly accessible', (
    t,
  ) async {
    final f = _Fixture(true, watching: true);
    await f.launch(t, size: const Size(1220, 800), zh: false);
    expect(find.byTooltip('Bangumi shortcuts'), findsNothing);
    final all = find.byTooltip('View all');
    for (final label in [
      'Up next',
      'Top rated',
      'New releases',
      'Offline catalog',
    ]) {
      final link = find.text(label);
      expect(link.hitTestable(), findsOneWidget);
      expect(t.getRect(link).right, lessThan(t.getRect(all).left));
      expect(
        find.ancestor(of: link, matching: find.byType(NouveauScrollStrip)),
        findsNothing,
      );
    }
    await t.tap(find.text('Top rated'));
    await t.pumpAndSettle();
    expect(t.widget<BgmBrowse>(find.byType(BgmBrowse)).sort, 'rank');
    expect(t.takeException(), isNull);
  });
}
