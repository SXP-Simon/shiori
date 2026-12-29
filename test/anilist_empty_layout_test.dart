import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/anilist/airing.dart';
import 'package:shiori/ui/anilist/catalog.dart';
import 'package:shiori/ui/anilist/common.dart';
import 'package:shiori/ui/anilist/library.dart';
import 'package:shiori/ui/screens/anilist_media_detail_screen.dart';
import 'package:shiori/ui/screens/anilist_screen.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'support/anilist_fixture.dart';

Future<void> _show(
  WidgetTester t,
  Widget page, {
  Size size = const Size(390, 844),
  double scale = 1,
  bool dark = false,
}) async {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = size;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    MaterialApp(
      locale: AppLanguage.en.locale,
      supportedLocales: AppLanguage.supportedLocales,
      localizationsDelegates: AppLanguage.localizationsDelegates,
      theme: buildNouveauTheme(
        BotanicalPalette.celadon,
        dark ? Brightness.dark : Brightness.light,
      ),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      // The root shell owns keyboard resizing. An outer Scaffold would
      // consume the view insets before the shell could hide its dock.
      home: page is NouveauAdaptiveShell ? page : Scaffold(body: page),
    ),
  );
  await t.pumpAndSettle();
}

Finder get _vertical => find.byWidgetPredicate(
  (widget) =>
      widget is Scrollable && widget.axisDirection == AxisDirection.down,
);

Widget _shell(Widget page) => NouveauAdaptiveShell(
  selectedIndex: 0,
  onSelect: (_) {},
  icons: const [Icons.search, Icons.person],
  pages: [page, const SizedBox.shrink()],
);

void _centered(WidgetTester t, Finder last, {double? top, double? bottom}) {
  final state = find.byType(NouveauCrestEmptyState);
  final crest = find.descendant(of: state, matching: find.byType(ShioriCrest));
  final group = t.getRect(crest).expandToInclude(t.getRect(last));
  final viewport = t.getRect(_vertical.first);
  final start = top ?? viewport.top;
  final end = bottom ?? viewport.bottom;
  // Include the emblem and any action. Allow a small optical adjustment.
  expect(group.center.dy, closeTo((start + end) / 2, (end - start) * .045));
  expect(group.center.dx, closeTo(viewport.center.dx, 1));
  expect(group.bottom, lessThan(end));
  expect(_vertical, findsOneWidget);
  expect(t.state<ScrollableState>(_vertical).position.maxScrollExtent, 0);
}

void main() {
  for (final size in [
    const Size(320, 640),
    const Size(390, 844),
    const Size(1120, 810),
  ]) {
    testWidgets(
      'Empty results fill the space between filters and the dock at $size',
      (t) async {
        var loads = 0;
        const header = SizedBox(key: ValueKey('filters'), height: 126);
        t.view.padding = const FakeViewPadding(bottom: 24);
        await _show(
          t,
          _shell(
            AniListPagedView<int>(
              requestKey: 1,
              posters: true,
              header: header,
              emptyLabel: 'No titles',
              load: (_) async {
                loads++;
                return const AniListPage([]);
              },
              itemBuilder: (_, _) => const Text('Unexpected'),
            ),
          ),
          size: size,
          scale: size.width == 320 ? 2 : 1,
          dark: size.width > 800,
        );
        _centered(
          t,
          find.text('No titles'),
          top: t.getBottomLeft(find.byKey(header.key!)).dy,
          bottom: size.width < 840
              ? t.getTopLeft(find.byType(PrismGlassDock)).dy
              : size.height - t.view.padding.bottom,
        );
        await t.drag(find.text('No titles'), const Offset(0, 420));
        await t.pumpAndSettle();
        expect(loads, 2);
      },
    );
  }

  testWidgets('The signed-out hub follows the dock and keyboard', (t) async {
    final api = AniListFixture()
      ..respond = (_, _) => {
        'Page': {'media': []},
      };
    final app = AppController(anilist: api.client);
    addTearDown(app.dispose);
    t.view.padding = const FakeViewPadding(bottom: 24);
    await _show(t, _shell(AniListScreen(controller: app, embedded: true)));
    await t.tap(find.text('Lists'));
    await t.pumpAndSettle();
    expect(find.text('Connect to manage your lists'), findsOneWidget);
    void check(double end) => _centered(
      t,
      find.byType(NouveauVineButton),
      top: t.getTopLeft(find.byType(NouveauCrestEmptyState)).dy,
      bottom: end,
    );
    check(t.getTopLeft(find.byType(PrismGlassDock)).dy);
    t.view.padding = const FakeViewPadding();
    t.view.viewInsets = const FakeViewPadding(bottom: 320);
    await t.pumpAndSettle();
    expect(find.byType(PrismGlassDock), findsNothing);
    check(t.view.physicalSize.height - t.view.viewInsets.bottom);
  });

  testWidgets(
    'Initial errors center the retry action; pagination errors follow the last item',
    (t) async {
      var attempts = 0;
      await _show(
        t,
        AniListPagedView<int>(
          requestKey: 1,
          header: const SizedBox(height: 120),
          load: (page) async {
            if (++attempts == 1 || page == 2) throw StateError('offline');
            return const AniListPage([1], hasNext: true);
          },
          itemBuilder: (_, _) => const Text('First result'),
        ),
      );
      _centered(t, find.byType(NouveauVineButton), top: 120);
      await t.tap(find.text('Retry'));
      await t.pumpAndSettle();
      await t.tap(find.text('Load more'));
      await t.pumpAndSettle();
      expect(find.byType(NouveauCrestEmptyState), findsNothing);
      expect(
        t.getTopLeft(find.text('Retry')).dy -
            t.getBottomLeft(find.text('First result')).dy,
        inInclusiveRange(0, 120),
      );
    },
  );

  testWidgets('Tall headers and large text use one scroll to reach retry', (
    t,
  ) async {
    var loads = 0;
    t.view.padding = const FakeViewPadding(bottom: 20);
    await _show(
      t,
      _shell(
        AniListPagedView<int>(
          requestKey: 1,
          header: const SizedBox(height: 360),
          load: (_) async {
            loads++;
            throw StateError('offline');
          },
          itemBuilder: (_, _) => const Text('Unexpected'),
        ),
      ),
      size: const Size(560, 280),
      scale: 2,
    );
    expect(_vertical, findsOneWidget);
    await t.scrollUntilVisible(find.text('Retry'), 110, scrollable: _vertical);
    await t.pumpAndSettle();
    expect(_vertical, findsOneWidget);
    expect(
      t.getBottomLeft(find.byType(NouveauVineButton)).dy,
      lessThan(t.getTopLeft(find.byType(PrismGlassDock)).dy),
    );
    await t.tap(find.text('Retry'));
    await t.pumpAndSettle();
    expect(loads, 2);
    expect(t.takeException(), isNull);
  });

  testWidgets(
    'List, calendar, stats and detail errors respect their own headers',
    (t) async {
      final api = AniListFixture()
        ..respond = (_, _) => {
          'MediaListCollection': {
            'user': {'id': 42},
            'lists': [],
          },
          'Page': {
            'pageInfo': {'hasNextPage': false},
            'airingSchedules': [],
          },
          'Media': {
            'id': 1,
            'stats': {'scoreDistribution': [], 'statusDistribution': []},
          },
        };
      final app = AppController(anilist: api.client);
      addTearDown(app.dispose);
      api.error = 'offline';
      await _show(t, AniListLibrary(controller: app, userId: 42));
      _centered(t, find.byType(NouveauVineButton));
      api.error = null;
      await t.tap(find.text('Retry'));
      await t.pumpAndSettle();
      _centered(
        t,
        find.text('No titles in this list'),
        top: t.getBottomLeft(find.text('All · 0')).dy,
      );
      api.error = 'offline';
      await _show(t, AniListAiringScreen(controller: app));
      _centered(
        t,
        find.byType(NouveauVineButton),
        top: t.getBottomLeft(find.byType(NouveauVineCard)).dy,
      );
      api.error = null;
      await t.tap(find.text('Retry'));
      await t.pumpAndSettle();
      _centered(
        t,
        find.textContaining('Refresh after'),
        top: t.getBottomLeft(find.byType(NouveauVineCard)).dy,
      );
      await _show(
        t,
        AniListMediaSectionScreen(
          controller: app,
          media: const AniListRef(
            kind: AniListKind.anime,
            id: 1,
            name: 'Title',
          ),
          tab: AniListMediaTab.stats,
        ),
      );
      _centered(t, find.text('No statistics available'));
      api.error = 'offline';
      await _show(t, AniListMediaDetailScreen(controller: app, mediaId: 1));
      _centered(
        t,
        find.byType(NouveauVineButton),
        top: t.getBottomLeft(find.byType(NouveauDetailHeroHeader)).dy,
      );
    },
  );
}
