import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/anilist/library.dart';
import 'package:shiori/ui/screens/shelf_screen.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'support/anilist_fixture.dart';
import 'support/credential_fixture.dart';

const _bookmark = AnimeCardItem(
  slug: 'local',
  infoUrl: '',
  enTitle: 'Local bookmark',
  jpTitle: '',
  posterUrl: '',
);

AniListJson _list(int user, String kind) => {
  'MediaListCollection': {
    'hasNextChunk': false,
    'lists': [
      {
        'entries': [
          for (int i = 1; i <= 40; i++)
            {
              'id': i + 100,
              'mediaId': i,
              'status': kind == 'MANGA' && i.isEven ? 'PLANNING' : 'CURRENT',
              'progress': 3,
              'media': {
                'title': {'english': 'Sky $user $kind $i'},
                'isAdult': false,
              },
            },
        ],
      },
    ],
  },
};

void main() {
  late AppController app;
  late List<(int, String)> reads;
  Completer<AniListJson>? pending;

  setUp(() {
    mockCredentials();
    SharedPreferences.setMockInitialValues({
      'shiori_viewing_mode_v1': 'english',
    });
    reads = [];
    pending = null;
    final api = AniListFixture();
    api.respond = (query, vars) {
      if (query.contains('Viewer')) {
        final id = api.calls.last.headers['Authorization'] == 'Bearer first'
            ? 42
            : 43;
        return {
          'Viewer': {'id': id, 'name': 'Reader $id'},
        };
      }
      final user = vars['user'] as int;
      final kind = vars['type'] as String;
      reads.add((user, kind));
      if (user == 42 && kind == 'MANGA' && pending != null) {
        return pending!.future;
      }
      return _list(user, kind);
    };
    app = AppController(anilist: api.client);
    addTearDown(app.dispose);
  });

  Future<void> mount(WidgetTester t, {bool bookmark = true}) async {
    await t.runAsync(() async {
      await app.bootstrap(fetchRemote: false);
      await app.connectAniListWithToken('first');
      if (bookmark) await app.toggleBookmark(_bookmark);
    });
    await t.pumpWidget(
      MaterialApp(
        theme: buildNouveauTheme(BotanicalPalette.azure, Brightness.light),
        home: Scaffold(body: ShelfScreen(controller: app)),
      ),
    );
    await t.pumpAndSettle();
    expect(find.text('Sky 42 ANIME 1'), findsOneWidget);
  }

  Future<void> tap(WidgetTester t, String text) async {
    await t.tap(find.text(text));
    await t.pumpAndSettle();
  }

  ScrollPosition listPosition(WidgetTester t) => t
      .state<ScrollableState>(
        find
            .descendant(
              of: find.byType(AniListLibrary),
              matching: find.byWidgetPredicate(
                (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
              ),
            )
            .first,
      )
      .position;

  testWidgets(
    'A visit to local bookmarks keeps AniList filters and scroll without a refetch',
    (t) async {
      await mount(t);
      await tap(t, 'Manga');
      await t.enterText(find.byType(TextField), 'Sky 42');
      await t.pumpAndSettle();
      await tap(t, 'Plan to read · 20');
      listPosition(t).jumpTo(650);
      await t.pumpAndSettle();
      await tap(t, 'Local 1');
      expect(find.text('Local bookmark'), findsOneWidget);
      await tap(t, 'AniList');

      expect(reads, [(42, 'ANIME'), (42, 'MANGA')]);
      expect(
        t.widget<TextField>(find.byType(TextField)).controller!.text,
        'Sky 42',
      );
      expect(listPosition(t).pixels, closeTo(650, .01));
      listPosition(t).jumpTo(0);
      await t.pumpAndSettle();
      expect(find.text('Sky 42 MANGA 2'), findsOneWidget);
      expect(find.text('Sky 42 MANGA 1'), findsNothing);
    },
  );

  testWidgets(
    'First and last local bookmark changes leave the live AniList view intact',
    (t) async {
      await mount(t, bookmark: false);
      await tap(t, 'Manga');
      await app.toggleBookmark(_bookmark);
      await t.pumpAndSettle();
      expect(find.text('Sky 42 MANGA 1'), findsOneWidget);
      await tap(t, 'Local 1');
      await app.toggleBookmark(_bookmark);
      await t.pumpAndSettle();
      expect(find.text('Sky 42 MANGA 1'), findsOneWidget);
      await app.toggleBookmark(_bookmark);
      await t.pumpAndSettle();
      expect(find.text('Local 1'), findsOneWidget);
      expect(find.text('Sky 42 MANGA 1'), findsOneWidget);
      expect(reads, [(42, 'ANIME'), (42, 'MANGA')]);
    },
  );

  testWidgets(
    'Signing out while hidden does not request the former user again',
    (t) async {
      await mount(t);
      await tap(t, 'Local 1');
      expect(find.byType(AniListLibrary, skipOffstage: false), findsOneWidget);
      await app.disconnectAniList();
      await t.pumpAndSettle();
      expect(reads, [(42, 'ANIME')]);
      expect(find.byType(AniListLibrary, skipOffstage: false), findsNothing);
      expect(find.text('Local bookmark'), findsOneWidget);
    },
  );

  testWidgets(
    'Switching accounts while hidden drops the old viewer and late list',
    (t) async {
      await mount(t);
      pending = Completer<AniListJson>();
      await t.tap(find.text('Manga'));
      await t.pump();
      await tap(t, 'Local 1');
      final login = app.connectAniListWithToken('second');
      await t.pumpAndSettle();
      await login;
      pending!.complete(_list(42, 'MANGA'));
      await t.pumpAndSettle();
      expect(reads, [(42, 'ANIME'), (42, 'MANGA'), (43, 'ANIME')]);
      expect(find.text('Sky 43 ANIME 1'), findsOneWidget);
      expect(find.textContaining('Sky 42', skipOffstage: false), findsNothing);
    },
  );
}
