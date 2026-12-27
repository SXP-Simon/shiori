import 'dart:async';
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/data/anilist/anilist_client.dart';
import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/anilist/library.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'support/anilist_fixture.dart';
import 'support/credential_fixture.dart';

class _Favorites {
  _Favorites({this.kind = AniListKind.anime}) {
    api.respond = (query, variables) {
      if (query.contains('UpdateFavouriteOrder')) {
        writes.add(variables);
        if (apply) {
          ids = (variables['ids'] as List).cast<int>();
          ranks = (variables['order'] as List).cast<int>();
        }
        return writing?.future ??
            {
              'UpdateFavouriteOrder': uncertain
                  ? null
                  : {'__typename': 'Favourites'},
            };
      }
      if (query.contains('query FavouriteOrder')) {
        reads++;
        return pending?.future ?? page(variables['page'] as int);
      }
      if (query.contains('Viewer')) {
        return {
          'Viewer': {'id': 41, 'name': 'Viewer'},
        };
      }
      if (query.contains('User(') && query.contains('favourites')) {
        libraryReads++;
        return {
          'User': {
            'favourites': {
              'items': {
                'pageInfo': {'hasNextPage': false},
                'nodes': [for (final id in ids) node(id)],
              },
            },
          },
        };
      }
      throw StateError('Unexpected operation');
    };
  }

  final api = AniListFixture();
  final AniListKind kind;
  late final app = AppController(anilist: api.client);
  List<int> ids = [14, 24, 34];
  List<int?> ranks = [1, 5, 9];
  int pageSize = 2;
  int owner = 41;
  int? hidden;
  int? missing;
  bool active = true;
  bool apply = true;
  bool uncertain = false;
  Completer<AniListJson>? pending;
  Completer<AniListJson>? writing;
  int reads = 0;
  int libraryReads = 0;
  int attempts = 0;
  final writes = <AniListJson>[];

  AniListJson node(int id) {
    final title = switch (id) {
      14 => 'Garden',
      24 => 'Seabreeze',
      34 => 'Sunrise',
      _ => 'Other',
    };
    return {
      'id': id,
      if (kind.isMedia) ...{
        'title': {'userPreferred': title},
        'isAdult': hidden == id,
        'type': kind.type,
        'format': 'TV',
        'seasonYear': 2024,
      } else if (kind.isPerson)
        'name': {'full': title}
      else
        'name': title,
    };
  }

  AniListJson page(int page) {
    final start = (page - 1) * pageSize;
    final end = (start + pageSize).clamp(0, ids.length);
    return {
      'Viewer': {
        'id': owner,
        'favourites': {
          'items': {
            'pageInfo': {'currentPage': page, 'hasNextPage': end < ids.length},
            'edges': [
              for (var i = start; i < end; i++)
                {
                  'favouriteOrder': ranks[i],
                  'node': missing == ids[i] ? null : node(ids[i]),
                },
            ],
          },
        },
      },
    };
  }

  Future<AniListFavouriteOrder> fetch() => api.client.fetchFavouriteOrder(
    token: 'fixture',
    kind: kind,
    viewerId: 41,
    isActive: () => active,
  );

  Future<bool> save(
    AniListFavouriteOrder original,
    List<int> order, {
    bool checkOnly = false,
  }) => api.client.updateFavouriteOrder(
    token: 'fixture',
    original: original,
    ids: order,
    isActive: () => active,
    checkOnly: checkOnly,
    onSubmit: () => attempts++,
  );

  Future<void> open(
    WidgetTester t, {
    bool signedIn = true,
    int userId = 41,
    Size size = const Size(390, 760),
    double scale = 1,
    bool chinese = false,
    bool dark = false,
  }) async {
    SharedPreferences.setMockInitialValues({});
    addTearDown(app.dispose);
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.runAsync(() async {
      await app.bootstrap(fetchRemote: false);
      if (signedIn) await app.connectAniListWithToken('fixture');
    });
    await t.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        locale: (chinese ? AppLanguage.zh : AppLanguage.en).locale,
        supportedLocales: AppLanguage.supportedLocales,
        localizationsDelegates: AppLanguage.localizationsDelegates,
        theme: buildNouveauTheme(
          BotanicalPalette.coralRose,
          dark ? Brightness.dark : Brightness.light,
        ),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: Scaffold(
          body: AniListFavourites(controller: app, userId: userId),
        ),
      ),
    );
    await t.pumpAndSettle();
  }
}

Future<void> _tap(WidgetTester t, Finder finder, {bool settle = true}) async {
  await t.ensureVisible(finder);
  await t.pump();
  await t.tap(finder);
  if (settle) {
    await t.pumpAndSettle();
  } else {
    await t.pump(const Duration(milliseconds: 280));
  }
}

void main() {
  setUp(mockCredentials);
  for (final kind in AniListKind.values.where((k) => k != AniListKind.user)) {
    test(
      'Saving ${kind.name} verifies all pages, keeps existing slots and only sends the selected category',
      () async {
        final c = _Favorites(kind: kind);
        final initial = await c.fetch();
        expect(c.reads, 2);
        expect(initial.edges.first.item.name, 'Garden');
        expect(c.api.query, contains('${kind.collection}(page:'));
        expect(c.api.query, contains('favouriteOrder'));
        expect(c.api.query, isNot(contains('total')));
        expect(await c.save(initial, [14, 24, 34]), isFalse);
        expect(c.reads, 2);
        expect(c.writes, isEmpty);
        expect(await c.save(initial, [34, 14, 24]), isTrue);
        expect(c.reads, 6);
        expect(c.writes.single, {
          'ids': [34, 14, 24],
          'order': [1, 5, 9],
        });
        final mutation = c.api.calls[4].data['query'] as String;
        expect(mutation, contains('${kind.name}Ids:\$ids'));
        expect(mutation, contains('${kind.name}Order:\$order'));
        for (final other in AniListKind.values.where((k) => k != kind)) {
          expect(mutation, isNot(contains('${other.name}Ids:')));
        }
        expect(c.api.query, isNot(contains('title')));
        expect(c.api.query, isNot(contains('image')));
        expect(c.api.query, isNot(contains('name')));
      },
    );
  }

  test(
    'New favorites without ranks get an ascending order and invalid permutations never write',
    () async {
      final c = _Favorites()..ranks = [null, null, 5];
      final initial = await c.fetch();
      for (final order in [
        [14, 24],
        [34, 24, 24],
        [14, 24, 44],
      ]) {
        await expectLater(c.save(initial, order), throwsArgumentError);
      }
      expect(c.reads, 2);
      expect(await c.save(initial, [34, 14, 24]), isTrue);
      expect(c.writes.single['order'], [1, 2, 3]);
    },
  );

  test(
    'Unknown, duplicate, hidden and missing favorites cannot become a partial reorder',
    () async {
      final c = _Favorites();
      final initial = await c.fetch();
      c.hidden = 34;
      await expectLater(
        c.save(initial, [24, 14, 34]),
        throwsA(isA<AniListFavouriteOrderUnavailable>()),
      );
      c.hidden = null;
      c.missing = 24;
      await expectLater(
        c.fetch(),
        throwsA(isA<AniListFavouriteOrderUnavailable>()),
      );
      c.missing = null;
      c.ids = [14, 24, 14];
      await expectLater(
        c.fetch(),
        throwsA(isA<AniListFavouriteOrderUnavailable>()),
      );
      c.owner = 123;
      await expectLater(c.fetch(), throwsA(isA<AniListAuthorizationError>()));
      c.active = false;
      final reads = c.reads;
      await expectLater(
        c.save(initial, [34, 14, 24]),
        throwsA(isA<AniListAuthorizationError>()),
      );
      expect(c.reads, reads);
      expect(c.attempts, 0);
      expect(c.writes, isEmpty);
    },
  );

  test(
    'Changed ranks or membership block stale saves, and checking an uncertain save never retries it',
    () async {
      final c = _Favorites();
      final initial = await c.fetch();
      c.ranks = [1, 5, 8];
      await expectLater(
        c.save(initial, [14, 34, 24]),
        throwsA(isA<AniListFavouriteOrderConflict>()),
      );
      c.ranks = [1, 5, 9];
      c.ids = [14, 24, 44];
      await expectLater(
        c.save(initial, [14, 34, 24]),
        throwsA(isA<AniListFavouriteOrderConflict>()),
      );
      expect(c.attempts, 0);
      c.ids = [14, 24, 34];
      c.apply = false;
      expect(await c.save(initial, [14, 34, 24]), isFalse);
      expect(await c.save(initial, [14, 34, 24], checkOnly: true), isFalse);
      c.ids = [14, 34, 24];
      expect(await c.save(initial, [14, 34, 24], checkOnly: true), isTrue);
      expect(c.writes, hasLength(1));
    },
  );

  test(
    'A second order cannot race the preflight, write or read-back',
    () async {
      final c = _Favorites()..pageSize = 3;
      final initial = await c.fetch();
      c.pending = Completer();
      c.writing = Completer();
      final first = c.save(initial, [34, 14, 24]);
      Future<void> reject() async {
        await pumpEventQueue();
        final calls = c.api.calls.length;
        await expectLater(c.save(initial, [14, 34, 24]), throwsStateError);
        expect(c.api.calls, hasLength(calls));
      }

      await reject();
      expect(c.reads, 2);
      expect(c.writes, isEmpty);
      // An unrelated category is still writable on this client.
      final manga = _Favorites(kind: AniListKind.manga);
      final mangaOrder = await manga.fetch();
      final animeRequests = c.api.respond;
      c.api.respond = manga.api.respond;
      expect(
        await c.api.client.updateFavouriteOrder(
          token: 'fixture',
          original: mangaOrder,
          ids: [14, 34, 24],
          isActive: () => true,
          onSubmit: () {},
        ),
        isTrue,
      );
      expect(manga.writes, hasLength(1));
      c.api.respond = animeRequests;
      c.pending!.complete(c.page(1));
      await reject();
      expect(c.writes, hasLength(1));
      c.pending = Completer();
      c.writing!.complete({
        'UpdateFavouriteOrder': {'__typename': 'Favourites'},
      });
      await reject();
      expect(c.reads, 3);
      c.pending!.complete(c.page(1));
      expect(await first, isTrue);
      expect(c.attempts, 1);
      expect(await c.save(initial, [34, 14, 24], checkOnly: true), isTrue);
      expect(c.reads, 4);
      expect(c.writes, hasLength(1));
    },
  );

  testWidgets('Only an authenticated owner sees an on-demand reorder action', (
    t,
  ) async {
    final c = _Favorites();
    await c.open(t, signedIn: false);
    expect(find.byTooltip('Reorder favorites'), findsNothing);
    final other = _Favorites();
    await other.open(t, userId: 42);
    expect(find.byTooltip('Reorder favorites'), findsNothing);
    expect(c.reads + other.reads, 0);
  });

  testWidgets('Repeated retry callbacks load one copy of each favorite', (
    t,
  ) async {
    final c = _Favorites()
      ..owner = 0
      ..pageSize = 3;
    await c.open(t);
    await _tap(t, find.byTooltip('Reorder favorites'));
    expect(c.reads, 1);
    c.owner = 41;
    c.pending = Completer();
    await t.tap(find.text('Retry'));
    await t.tap(find.text('Retry'));
    await t.pump();
    c.pending!.complete(c.page(1));
    await t.pumpAndSettle();
    expect(c.reads, 2);
    expect(find.text('Garden'), findsOneWidget);
    expect(find.text('Seabreeze'), findsOneWidget);
    expect(find.text('Sunrise'), findsOneWidget);
    expect(c.writes, isEmpty);
  });

  testWidgets(
    'Repeated undo before the next frame cannot read an empty history',
    (t) async {
      final c = _Favorites();
      await c.open(t);
      await _tap(t, find.byTooltip('Reorder favorites'));
      await _tap(t, find.byTooltip('Move Garden down'));
      await t.tap(find.byTooltip('Undo last move'));
      await t.tap(find.byTooltip('Undo last move'));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(find.byTooltip('Undo last move'), findsNothing);
      expect(
        t.getTopLeft(find.text('Garden')).dy,
        lessThan(t.getTopLeft(find.text('Seabreeze')).dy),
      );
      expect(c.writes, isEmpty);
    },
  );

  testWidgets(
    'Moves and undo stay local, leaving needs confirmation and discarding never writes',
    (t) async {
      final c = _Favorites();
      await c.open(t);
      expect(c.reads, 0);
      await _tap(t, find.byTooltip('Reorder favorites'));
      expect(c.reads, 2);
      expect(
        t.widget<TextButton>(find.widgetWithText(TextButton, 'Save')).onPressed,
        isNull,
      );
      await _tap(t, find.byTooltip('Move Garden down'));
      expect(
        t.getTopLeft(find.text('Seabreeze')).dy,
        lessThan(t.getTopLeft(find.text('Garden')).dy),
      );
      await _tap(t, find.byTooltip('Undo last move'));
      expect(
        t.getTopLeft(find.text('Garden')).dy,
        lessThan(t.getTopLeft(find.text('Seabreeze')).dy),
      );
      await _tap(t, find.byTooltip('Move Seabreeze up'));
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      await _tap(t, find.text('Keep editing'));
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      await _tap(t, find.text('Discard'));
      expect(c.writes, isEmpty);
      expect(c.reads, 2);
      expect(c.libraryReads, 1);
    },
  );

  for (final device in [PointerDeviceKind.mouse, PointerDeviceKind.touch]) {
    testWidgets(
      'Dragging with ${device.name} and saving refreshes the selected favorites',
      (t) async {
        final c = _Favorites();
        await c.open(t);
        await _tap(t, find.byTooltip('Reorder favorites'));
        final first = find.byType(ReorderableDragStartListener).first;
        final gesture = await t.startGesture(t.getCenter(first), kind: device);
        final distance =
            t.getCenter(find.byType(ReorderableDragStartListener).at(1)) -
            t.getCenter(first);
        for (var step = 0; step < 10; step++) {
          await gesture.moveBy(distance / 10);
          await t.pump(const Duration(milliseconds: 16));
        }
        await t.pump(const Duration(milliseconds: 320));
        await gesture.up();
        await t.pumpAndSettle();
        expect(
          t.getTopLeft(find.text('Seabreeze')).dy,
          lessThan(t.getTopLeft(find.text('Garden')).dy),
        );
        expect(c.writes, isEmpty);
        await _tap(t, find.text('Save'));
        expect(c.writes.single['ids'], [24, 14, 34]);
        expect(c.reads, 6);
        expect(c.libraryReads, 2);
        expect(c.app.aniListSession.favouritesRevision, 1);
        expect(find.text('Favorites reordered'), findsOneWidget);
      },
    );
  }

  testWidgets(
    'A hidden media item stops the whole category without exposing the title',
    (t) async {
      final c = _Favorites()..hidden = 34;
      await c.open(t);
      await _tap(t, find.byTooltip('Reorder favorites'));
      expect(find.textContaining('hidden or unavailable'), findsOneWidget);
      expect(find.text('Sunrise'), findsNothing);
      expect(find.text('Save'), findsNothing);
      expect(c.writes, isEmpty);
    },
  );

  testWidgets(
    'A character can be moved to the end using Flutter reorder semantics',
    (t) async {
      final c = _Favorites(kind: AniListKind.character);
      await c.open(t);
      await _tap(t, find.text('Characters'));
      await _tap(t, find.byTooltip('Reorder favorites'));
      expect(find.text('Characters · 3'), findsOneWidget);
      final first = find.text('Garden');
      final label = WidgetsLocalizations.of(t.element(first)).reorderItemToEnd;
      final parents = find.ancestor(
        of: first,
        matching: find.byType(Semantics),
      );
      final move = t
          .widgetList<Semantics>(parents)
          .expand(
            (widget) =>
                widget.properties.customSemanticsActions?.entries ??
                const <MapEntry<CustomSemanticsAction, VoidCallback>>[],
          )
          .singleWhere((entry) => entry.key.label == label);
      move.value();
      await t.pumpAndSettle();
      expect(c.writes, isEmpty);
      await _tap(t, find.text('Save'));
      expect(c.writes.single['ids'], [24, 34, 14]);
      expect(
        c.api.calls
            .singleWhere(
              (e) => e.data['query'].contains('UpdateFavouriteOrder'),
            )
            .data['query'],
        contains('characterIds:'),
      );
    },
  );

  testWidgets(
    'An ambiguous response offers a read-only check instead of a second write',
    (t) async {
      final c = _Favorites()..uncertain = true;
      await c.open(t);
      await _tap(t, find.byTooltip('Reorder favorites'));
      await _tap(t, find.byTooltip('Move Garden down'));
      await _tap(t, find.text('Save'));
      expect(find.text('Check order'), findsOneWidget);
      await _tap(t, find.text('Check order'));
      expect(c.writes, hasLength(1));
      expect(find.text('Favorites reordered'), findsOneWidget);
    },
  );

  testWidgets(
    'Switching accounts while preflighting removes the editor and cancels before the next page',
    (t) async {
      final c = _Favorites();
      await c.open(t);
      await _tap(t, find.byTooltip('Reorder favorites'));
      await _tap(t, find.byTooltip('Move Garden down'));
      c.pending = Completer();
      await _tap(t, find.text('Save'), settle: false);
      expect(c.reads, 3);
      await c.app.disconnectAniList();
      c.pending!.complete(c.page(1));
      await t.pumpAndSettle();
      expect(c.writes, isEmpty);
      expect(c.reads, 3);
      expect(find.text('Garden'), findsNothing);
      expect(find.textContaining('Account changed'), findsOneWidget);
      expect(c.app.aniListSession.favouritesRevision, 0);
    },
  );

  testWidgets(
    'A completed save closes only the editor under a newer deep link',
    (t) async {
      final c = _Favorites()..writing = Completer();
      await c.open(t);
      await _tap(t, find.byTooltip('Reorder favorites'));
      await _tap(t, find.byTooltip('Move Garden down'));
      await _tap(t, find.text('Save'), settle: false);
      expect(c.writes, hasLength(1));
      final navigator = t.state<NavigatorState>(find.byType(Navigator));
      unawaited(
        navigator.push<void>(
          MaterialPageRoute(
            builder: (_) => const Scaffold(body: Text('Deep link')),
          ),
        ),
      );
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      c.writing!.complete({
        'UpdateFavouriteOrder': {'__typename': 'Favourites'},
      });
      await t.pumpAndSettle();
      expect(find.text('Deep link'), findsOneWidget);
      expect(find.text('Favorites reordered'), findsNothing);
      expect(c.app.aniListSession.favouritesRevision, 1);
      navigator.pop();
      await t.pumpAndSettle();
      expect(find.byType(AniListFavourites), findsOneWidget);
      expect(find.byType(ReorderableListView), findsNothing);
    },
  );

  testWidgets(
    'An old write cannot refresh or read back under new credentials',
    (t) async {
      final c = _Favorites()..writing = Completer();
      await c.open(t);
      await _tap(t, find.byTooltip('Reorder favorites'));
      await _tap(t, find.byTooltip('Move Garden down'));
      await _tap(t, find.text('Save'), settle: false);
      expect(c.reads, 4);
      expect(c.writes, hasLength(1));
      await c.app.disconnectAniList();
      await t.pumpAndSettle();
      final login = c.app.connectAniListWithToken('new-fake-token');
      await t.pumpAndSettle();
      await login;
      c.writing!.complete({
        'UpdateFavouriteOrder': {'__typename': 'Favourites'},
      });
      await t.pumpAndSettle();
      expect(c.reads, 4);
      expect(find.textContaining('Account changed'), findsOneWidget);
      expect(c.app.aniListSession.favouritesRevision, 0);
      expect(find.text('Favorites reordered'), findsNothing);
    },
  );

  testWidgets(
    'Remote conflicts require confirmation before discarding the local order',
    (t) async {
      final c = _Favorites();
      await c.open(t);
      await _tap(t, find.byTooltip('Reorder favorites'));
      await _tap(t, find.byTooltip('Move Garden down'));
      c.ids = [14, 24, 44];
      await _tap(t, find.text('Save'));
      expect(find.textContaining('These favorites changed'), findsOneWidget);
      await _tap(t, find.text('Reload'));
      await _tap(t, find.text('Discard and reload'));
      expect(find.text('Other'), findsOneWidget);
      expect(find.text('Sunrise'), findsNothing);
      expect(c.writes, isEmpty);
    },
  );

  for (final size in [
    const Size(280, 560),
    const Size(500, 300),
    const Size(1100, 740),
  ]) {
    testWidgets('Reorder controls at $size with 200 percent text', (t) async {
      final c = _Favorites();
      await c.open(t, size: size, scale: 2, chinese: true, dark: true);
      await _tap(t, find.byTooltip('调整喜欢顺序'));
      for (final finder in [
        find
            .widgetWithIcon(IconButton, Icons.keyboard_arrow_down_rounded)
            .first,
        find.byType(ReorderableDragStartListener).first,
      ]) {
        expect(
          t.getSize(finder).shortestSide,
          greaterThanOrEqualTo(kMinInteractiveDimension),
        );
      }
      await _tap(t, find.byTooltip('下移 Garden'));
      expect(t.takeException(), isNull);
      await _tap(t, find.byTooltip('保存'));
      expect(c.writes, hasLength(1));
      expect(t.takeException(), isNull);
    });
  }
}
