import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/data/storage/local_shelf_store.dart';
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/screens/shelf_screen.dart';
import 'package:shiori/ui/widgets/home_recommendation_sheet.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'support/home_fixture.dart';

class _Store extends LocalShelfStore {
  bool reject = false;

  @override
  Future<void> savePersonalizeHome(bool value) async {
    if (reject) throw StateError('disk full');
    await super.savePersonalizeHome(value);
  }

  @override
  Future<void> saveProgressMap(Map<String, WatchProgress> map) async {
    if (reject) throw StateError('disk full');
    await super.saveProgressMap(map);
  }

  @override
  Future<void> saveBookmarks(List<AnimeCardItem> items) async {
    if (reject) throw StateError('disk full');
    await super.saveBookmarks(items);
  }
}

void main() {
  final episode =
      homeHistory(
        homeCard(7),
        position: 380,
        episodes: const {1, 2, 3},
      ).copyWith(
        updatedAtMs: DateTime.utc(2026, 5, 3).millisecondsSinceEpoch,
        episodeNumber: 4,
        watchedSeconds: 4500,
        sourceName: 'Original source',
      );
  late _Store store;
  late AppController app;
  late ValueNotifier<int> pane;

  setUp(() async {
    PackageInfo.setMockInitialValues(
      appName: 'Shiori',
      packageName: 'io.shiori.nouveau.shiori',
      version: '1.0.0',
      buildNumber: '1',
      buildSignature: '',
    );
    SharedPreferences.setMockInitialValues({});
    store = _Store();
    await store.init();
    await store.saveProgressMap({episode.slug: episode});
    app = AppController(store: store)..seedForTest(progress: [episode]);
    pane = ValueNotifier(1);
  });

  tearDown(() {
    pane.dispose();
    app.dispose();
  });

  Future<void> remove(WidgetTester t) async {
    await t.pumpWidget(
      MaterialApp(
        theme: buildNouveauTheme(BotanicalPalette.coralRose, Brightness.dark),
        home: Scaffold(
          body: ShelfScreen(controller: app, paneNotifier: pane),
        ),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('Remove from history'));
    await t.pumpAndSettle();
  }

  testWidgets(
    'a rejected preference stays editable, the next attempt replaces the error',
    (t) async {
      await t.pumpWidget(
        MaterialApp(
          theme: buildNouveauTheme(
            BotanicalPalette.coralRose,
            Brightness.light,
          ),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showHomeRecommendationSheet(context, app),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      store.reject = true;
      await t.tap(find.text('Open'));
      await t.pumpAndSettle();
      await t.tap(find.byType(SwitchListTile));
      await t.pumpAndSettle();
      expect(app.personalizeHome, isTrue);
      expect(
        find.text('Could not save preferences. Please retry.'),
        findsOneWidget,
      );
      await t.pump(const Duration(seconds: 6));
      await t.pumpAndSettle();
      expect(
        find.text('Could not save preferences. Please retry.'),
        findsNothing,
      );
      store.reject = false;
      await t.tap(find.byType(SwitchListTile));
      await t.pumpAndSettle();
      expect(app.personalizeHome, isFalse);
      expect(
        find.text('Picks will no longer use your activity'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'Removing history offers Undo and preserves episode, timestamp and source on reload',
    (t) async {
      await remove(t);
      expect(app.resumeList, isEmpty);
      expect(store.loadProgressMap(), isEmpty);
      expect(find.text('History entry removed'), findsOneWidget);
      await t.tap(find.text('Undo'));
      await t.pumpAndSettle();
      expect(find.text('History entry restored'), findsOneWidget);
      expect(find.byTooltip('Remove from history'), findsOneWidget);
      expect(app.resumeList.single.toJson(), episode.toJson());
      final reopened = LocalShelfStore();
      await reopened.init();
      expect(
        reopened.loadProgressMap().values.single.toJson(),
        episode.toJson(),
      );
    },
  );

  testWidgets('Undo after resuming keeps the newer playback checkpoint', (
    t,
  ) async {
    await remove(t);
    await app.saveProgress(episode.copyWith(positionSeconds: 710));
    await t.pump();
    await t.tap(find.text('Undo'));
    await t.pumpAndSettle();
    expect(find.text('Kept the newer watch progress'), findsOneWidget);
    expect(store.loadProgressMap().values.single.positionSeconds, 710);
    expect(app.resumeList.single.positionSeconds, 710);
  });

  testWidgets('Write failures restore the row without offering a false Undo', (
    t,
  ) async {
    store.reject = true;
    await remove(t);
    expect(
      find.text('Could not remove the history entry. Try again.'),
      findsOneWidget,
    );
    expect(find.text('Undo'), findsNothing);
    expect(find.byTooltip('Remove from history'), findsOneWidget);
    expect(app.resumeList.single, same(episode));
    expect(store.loadProgressMap().length, 1);
  });

  testWidgets('A failed Undo leaves the deleted record off the shelf', (
    t,
  ) async {
    await remove(t);
    store.reject = true;
    await t.tap(find.text('Undo'));
    await t.pumpAndSettle();
    expect(find.text('Could not restore the history entry.'), findsOneWidget);
    expect(app.resumeList, isEmpty);
    expect(store.loadProgressMap(), isEmpty);
  });

  test(
    'Rejected history clear and bookmark changes roll back optimistic state',
    () async {
      final one = homeCard(1);
      final two = homeCard(2);
      app.seedForTest(bookmarks: [one, two]);
      store.reject = true;
      await expectLater(app.toggleBookmark(one), throwsStateError);
      await expectLater(app.toggleBookmark(homeCard(3)), throwsStateError);
      expect(app.bookmarks, [one, two]);
      await expectLater(app.clearProgress(), throwsStateError);
      expect(app.resumeList, [episode]);
    },
  );
}
