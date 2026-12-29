import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/state/bangumi_session.dart';
import 'package:shiori/ui/bangumi/profile.dart';
import 'package:shiori/ui/bangumi/shelf_pane.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'support/credential_fixture.dart';
import 'support/shiori_fonts.dart';

const _token = 'bookshelf-test-token';
const _reader = BangumiUser(id: 1, username: 'reader', nickname: 'Reader');
const _animeDone = BangumiSubject(
  id: 101,
  type: 2,
  name: 'Paper Lanterns',
  nameCn: '纸灯笼',
  eps: 12,
  totalEpisodes: 15,
);
const _bookVolOnly = BangumiSubject(
  id: 201,
  type: 1,
  name: 'Salt Archive',
  nameCn: '海盐档案',
  volumes: 6,
);
const _bookBoth = BangumiSubject(
  id: 202,
  type: 1,
  name: 'Winter Almanac',
  nameCn: '冬日年鉴',
  eps: 24,
  volumes: 8,
);
const _bookDone = BangumiSubject(
  id: 203,
  type: 1,
  name: 'Quiet Station',
  nameCn: '静谧车站',
  volumes: 5,
);

class _FakeServer extends BangumiClient {
  final collectionCalls = <(int, int)>[];
  final itemsByType = <int, List<BangumiEntry>>{2: [], 1: []};
  int pageSize = 100;

  @override
  Future<BangumiUser> me({String? verifying}) async => _reader;

  @override
  Future<BangumiPage<BangumiEntry>> collections(
    String username, {
    BangumiStatus? status,
    int type = 2,
    int offset = 0,
    int limit = 24,
  }) async {
    collectionCalls.add((type, offset));
    final rows = itemsByType[type] ?? const [];
    return BangumiPage(
      items: rows.skip(offset).take(pageSize).toList(),
      offset: offset,
      limit: pageSize,
      total: rows.length,
    );
  }

  @override
  Future<BangumiProfile> profile(String username) async => BangumiProfile(
    user: _reader,
    counts: {
      2: {
        for (final s in BangumiStatus.values)
          s: (itemsByType[2] ?? const []).where((e) => e.status == s).length,
      },
      1: {
        for (final s in BangumiStatus.values)
          s: (itemsByType[1] ?? const []).where((e) => e.status == s).length,
      },
    },
  );

  @override
  Future<BangumiPage<BangumiEntry>> publicCollections(
    String username, {
    BangumiStatus? status,
    int type = 2,
    int offset = 0,
    int limit = 24,
  }) async {
    final rows = (itemsByType[type] ?? const [])
        .where((e) => status == null || e.status == status)
        .toList();
    return BangumiPage(
      items: rows,
      offset: offset,
      limit: limit,
      total: rows.length,
    );
  }
}

Finder _k(String key) => find.byKey(ValueKey(key));

Future<void> _tap(WidgetTester t, Finder finder) async {
  await t.ensureVisible(finder);
  await t.pumpAndSettle();
  await t.tap(finder);
  await t.pumpAndSettle();
}

Future<AppController> _mountShelf(
  WidgetTester t,
  _FakeServer server, {
  Size size = const Size(390, 844),
  double textScale = 1,
  bool shell = false,
  bool chinese = true,
  Brightness brightness = Brightness.light,
}) async {
  SharedPreferences.setMockInitialValues({});
  final session = BangumiSession(client: server);
  final app = AppController(bangumi: session);
  addTearDown(app.dispose);
  await session.bootstrap(fetchRemote: false);
  await session.setAutoSync(false);
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);

  final pane = BangumiShelfPane(controller: app, onGoDiscover: () {});
  await t.pumpWidget(
    MaterialApp(
      locale: (chinese ? AppLanguage.zh : AppLanguage.en).locale,
      supportedLocales: AppLanguage.supportedLocales,
      localizationsDelegates: AppLanguage.localizationsDelegates,
      theme: buildNouveauTheme(BotanicalPalette.azure, brightness),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: shell
          ? NouveauAdaptiveShell(
              selectedIndex: 0,
              onSelect: (_) {},
              icons: const [Icons.bookmark_outline, Icons.explore_outlined],
              pages: [pane, const SizedBox()],
            )
          : NouveauPage(body: pane),
    ),
  );
  await t.pumpAndSettle();
  return app;
}

void main() {
  setUpAll(loadShioriFonts);
  setUp(mockCredentials);

  testWidgets(
    'Anime and Books shelves preserve independent status tabs and scroll positions',
    (t) async {
      final server = _FakeServer();
      final app = await _mountShelf(t, server);
      for (var i = 1; i <= 30; i++) {
        await app.bangumi.save(
          BangumiEntry(
            subject: BangumiSubject(id: i, type: 2, name: 'Anime $i', eps: 12),
            status: BangumiStatus.watching,
            progress: 1,
          ),
        );
        await app.bangumi.save(
          BangumiEntry(
            subject: BangumiSubject(
              id: 500 + i,
              type: 1,
              name: 'Book $i',
              volumes: 10,
            ),
            status: BangumiStatus.wish,
          ),
        );
      }
      await t.pumpAndSettle();

      // Scroll down on Anime -> Watching.
      final animeList = find.byKey(
        PageStorageKey('shelf.bgm.${BangumiStatus.watching.code}'),
      );
      ScrollPosition posOf(Finder list) => t
          .state<ScrollableState>(
            find.descendant(of: list, matching: find.byType(Scrollable)).first,
          )
          .position;
      posOf(animeList).jumpTo(900);
      await t.pumpAndSettle();

      // Switch to Books; default fallback picks non-empty 想读 tab.
      await _tap(t, _k('bgm-shelf-type-book'));
      expect(find.text('想读 30'), findsOneWidget);
      final bookList = find.byKey(
        PageStorageKey('shelf.bgm.1.${BangumiStatus.wish.code}'),
      );
      posOf(bookList).jumpTo(650);
      await t.pumpAndSettle();

      // Pick 在读 on Books (empty tab with book-specific empty state).
      await _tap(t, find.text('在读 0'));
      expect(find.text('「在读」暂无书籍'), findsOneWidget);

      // Switch back to Anime -> Watching tab and scroll 900px are preserved.
      await _tap(t, _k('bgm-shelf-type-anime'));
      expect(find.text('在看 30'), findsOneWidget);
      expect(posOf(animeList).pixels, closeTo(900, 0.1));

      // Switch back to Books -> user-picked 在读 tab is preserved.
      await _tap(t, _k('bgm-shelf-type-book'));
      expect(find.text('「在读」暂无书籍'), findsOneWidget);
      await _tap(t, find.text('想读 30'));
      expect(posOf(bookList).pixels, closeTo(650, 0.1));
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'Books shelf lazy loads on demand, paginates, and reloads after manual sync',
    (t) async {
      final server = _FakeServer()..pageSize = 1;
      server.itemsByType[2] = [
        const BangumiEntry(
          subject: _animeDone,
          status: BangumiStatus.completed,
        ),
      ];
      server.itemsByType[1] = [
        const BangumiEntry(
          subject: _bookVolOnly,
          status: BangumiStatus.watching,
          volStatus: 3,
        ),
        const BangumiEntry(
          subject: _bookBoth,
          status: BangumiStatus.watching,
          progress: 12,
          volStatus: 3,
        ),
      ];
      final app = await _mountShelf(t, server);
      await app.bangumi.login(_token);
      await t.pumpAndSettle();
      // Switching to Books triggers loadCollection(1) on demand.
      await _tap(t, _k('bgm-shelf-type-book'));
      expect(server.collectionCalls, contains((1, 0)));
      expect(find.text('海盐档案'), findsOneWidget);
      expect(find.text('3 / 6 卷'), findsOneWidget);

      // Load more paginates type 1.
      await _tap(t, find.text('加载更多'));
      expect(server.collectionCalls, contains((1, 1)));
      expect(find.text('冬日年鉴'), findsOneWidget);
      expect(find.textContaining('12 话 · 3 卷'), findsOneWidget);

      // Manual sync for anime (default type 2) triggers reload of active Books tab.
      server.collectionCalls.clear();
      await app.bangumi.refresh();
      await t.pumpAndSettle();
      expect(server.collectionCalls.map((c) => c.$1), containsAll([2, 1]));
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'Completed books and anime hide empty 0% progress bars while showing totals',
    (t) async {
      final server = _FakeServer();
      final app = await _mountShelf(t, server);
      await app.bangumi.save(
        const BangumiEntry(
          subject: _animeDone,
          status: BangumiStatus.completed,
        ),
      );
      await app.bangumi.save(
        const BangumiEntry(subject: _bookDone, status: BangumiStatus.completed),
      );
      await t.pumpAndSettle();

      // Completed anime uses subject.eps (12), not totalEpisodes (15), with no bar.
      expect(find.textContaining('已看完 · 全 12 话'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(NouveauCollectionCard),
          matching: find.byType(NouveauProgressBar),
        ),
        findsNothing,
      );

      await _tap(t, _k('bgm-shelf-type-book'));
      expect(find.textContaining('读过 · 全 5 卷'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(NouveauCollectionCard),
          matching: find.byType(NouveauProgressBar),
        ),
        findsNothing,
      );
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'Profile cards render volume-only, chapter+volume, and completed book/anime summaries',
    (t) async {
      final server = _FakeServer();
      server.itemsByType[2] = [
        const BangumiEntry(
          subject: _animeDone,
          status: BangumiStatus.completed,
        ),
      ];
      server.itemsByType[1] = [
        const BangumiEntry(
          subject: _bookVolOnly,
          status: BangumiStatus.watching,
          volStatus: 3,
        ),
        const BangumiEntry(
          subject: _bookBoth,
          status: BangumiStatus.watching,
          progress: 12,
          volStatus: 3,
        ),
        const BangumiEntry(subject: _bookDone, status: BangumiStatus.completed),
      ];
      SharedPreferences.setMockInitialValues({});
      final app = AppController(bangumi: BangumiSession(client: server));
      addTearDown(app.dispose);
      t.view.physicalSize = const Size(390, 844);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        MaterialApp(
          locale: AppLanguage.zh.locale,
          supportedLocales: AppLanguage.supportedLocales,
          localizationsDelegates: AppLanguage.localizationsDelegates,
          theme: buildNouveauTheme(BotanicalPalette.azure, Brightness.light),
          home: BgmUserPage(
            key: const ValueKey('profile-anime'),
            controller: app,
            username: 'reader',
            initialSection: 'anime',
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.textContaining('全 12 话'), findsOneWidget);

      await t.pumpWidget(
        MaterialApp(
          locale: AppLanguage.zh.locale,
          supportedLocales: AppLanguage.supportedLocales,
          localizationsDelegates: AppLanguage.localizationsDelegates,
          theme: buildNouveauTheme(BotanicalPalette.azure, Brightness.light),
          home: BgmUserPage(
            key: const ValueKey('profile-book'),
            controller: app,
            username: 'reader',
            initialSection: 'book',
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(
        find.textContaining('3 / 6 卷', skipOffstage: false),
        findsOneWidget,
      );
      expect(
        find.textContaining('12 话 · 3 卷', skipOffstage: false),
        findsOneWidget,
      );
      expect(find.textContaining('全 5 卷', skipOffstage: false), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'Empty book shelf stays balanced in shell and fits 320x480 at 2x text scale',
    (t) async {
      final server = _FakeServer();
      await _mountShelf(
        t,
        server,
        size: const Size(390, 844),
        shell: true,
        chinese: true,
      );
      await _tap(t, _k('bgm-shelf-type-book'));
      expect(find.text('「在读」暂无书籍'), findsOneWidget);
      final dockTop = t.getTopLeft(find.byType(PrismGlassDock)).dy;
      final exploreBottom = t
          .getBottomLeft(find.widgetWithText(NouveauVineButton, '去探索'))
          .dy;
      expect(exploreBottom, lessThan(dockTop));

      await _mountShelf(
        t,
        server,
        size: const Size(320, 480),
        textScale: 2,
        brightness: Brightness.dark,
        chinese: true,
      );
      await _tap(t, _k('bgm-shelf-type-book'));
      expect(t.takeException(), isNull);
    },
  );
}
