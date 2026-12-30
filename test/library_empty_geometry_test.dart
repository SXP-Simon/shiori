import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/screens/root_shell.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'support/anilist_fixture.dart';
import 'support/home_fixture.dart';
import 'support/shiori_fonts.dart';

class _EmptySource extends HomeSource {
  int attempts = 0;

  @override
  Future<HomeFeed> fetchHome() async {
    attempts++;
    return const HomeFeed(featured: [], fresh: [], topWeek: [], topAll: []);
  }
}

Future<_EmptySource> _launch(
  WidgetTester tester,
  Size size, {
  double scale = 1,
  bool chinese = true,
  double bottom = 34,
}) async {
  SharedPreferences.setMockInitialValues({
    'shiori_viewing_mode_v1': ['english', 'aniList'],
    'shiori_app_language_v1': chinese ? 'zh' : 'en',
  });
  final source = _EmptySource()..rows = [];
  final app = AppController(
    client: source,
    anilist: AniListFixture().client,
    catalogCache: HomeCache(),
  );
  addTearDown(app.dispose);
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  tester.view.padding = FakeViewPadding(top: 18, bottom: bottom);
  tester.view.viewPadding = FakeViewPadding(top: 18, bottom: bottom);
  addTearDown(tester.view.reset);
  await tester.runAsync(() async {
    await app.bootstrap(fetchRemote: false);
    await app.refreshHome(includeSeason: false);
  });
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      locale: (chinese ? AppLanguage.zh : AppLanguage.en).locale,
      supportedLocales: AppLanguage.supportedLocales,
      localizationsDelegates: AppLanguage.localizationsDelegates,
      theme: buildNouveauTheme(BotanicalPalette.coralRose, Brightness.light),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: RootShell(controller: app),
    ),
  );
  await tester.pumpAndSettle();
  return source;
}

final _dock = find.byType(PrismGlassDock);
final _banner = find.byKey(const ValueKey('shelf-connect-anilist'));
final _empty = find.byType(NouveauCrestEmptyState);
final _crest = find.descendant(of: _empty, matching: find.byType(ShioriCrest));
final _cta = find.descendant(
  of: _empty,
  matching: find.byType(NouveauVineButton),
);

Future<void> _library(WidgetTester tester) async {
  await tester.tap(
    find.descendant(of: _dock, matching: find.byIcon(Icons.bookmark_rounded)),
  );
  await tester.pumpAndSettle();
  expect(_banner, findsOneWidget);
}

void main() {
  setUpAll(loadShioriFonts);

  for (final size in [
    const Size(360, 720),
    const Size(414, 896),
    const Size(1250, 850),
  ]) {
    testWidgets('empty groups balance space below their headers at $size', (
      t,
    ) async {
      await _launch(t, size, bottom: 48);
      final bottom = t.widget<PrismGlassDock>(_dock).vertical
          ? size.height - 48
          : t.getTopLeft(_dock).dy;
      void check(Finder top, Finder last) {
        final before = t.getTopLeft(_crest).dy - t.getBottomLeft(top).dy;
        final after = bottom - t.getBottomLeft(last).dy;
        expect(before, greaterThan(35));
        expect(after, greaterThan(35));
        expect((before - after).abs(), lessThan(54));
        expect(t.takeException(), isNull);
      }

      check(find.byTooltip('观看历史'), find.text('连接与诊断'));
      expect(
        t
            .widget<CustomScrollView>(
              find.byKey(const ValueKey('home-content')),
            )
            .controller!
            .position
            .maxScrollExtent,
        0,
      );
      await _library(t);
      check(_banner, _cta);
      expect(_cta.hitTestable(), findsOneWidget);
      await t.tap(_cta);
      await t.pumpAndSettle();
      expect(_banner, findsNothing);
    });
  }

  for (final size in [const Size(320, 548), const Size(740, 360)]) {
    testWidgets(
      'large text and a short viewport keep all actions above the dock at $size',
      (t) async {
        await _launch(t, size, scale: 2, chinese: false);
        Future<void> reach(Finder action) async {
          final scroll = find
              .ancestor(
                of: action,
                matching: find.byWidgetPredicate(
                  (w) =>
                      w is Scrollable && w.axisDirection == AxisDirection.down,
                ),
              )
              .last;
          final position = t.state<ScrollableState>(scroll).position;
          position.jumpTo(position.maxScrollExtent);
          await t.pumpAndSettle();
          expect(t.getBottomLeft(action).dy, lessThan(t.getTopLeft(_dock).dy));
          expect(action.hitTestable(), findsOneWidget);
          expect(t.takeException(), isNull);
        }

        await reach(find.text('Connections'));
        await _library(t);
        await reach(_cta);
      },
    );
  }
}
