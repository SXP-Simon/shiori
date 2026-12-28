import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shiori/data/bangumi_bridge.dart';
import 'package:shiori/data/bangumi_catalog.dart';
import 'package:shiori/data/sources/source_library.dart';
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/state/bangumi_session.dart';
import 'package:shiori/ui/bangumi/detail.dart';
import 'package:shiori/ui/bangumi/episodes.dart';
import 'package:shiori/ui/bangumi/shelf_pane.dart';
import 'package:shiori/ui/screens/theater_screen.dart';
import 'package:shiori_ui/shiori_ui.dart';

const _show = BangumiSubject(id: 21, name: 'Night train', eps: 12);
const _entry = BangumiEntry(subject: _show, progress: 1);
const _first = BangumiEpisode(
  id: 201,
  subjectId: 21,
  ep: 1,
  airdate: '2020-01-01',
);
const _second = BangumiEpisode(
  id: 202,
  subjectId: 21,
  ep: 2,
  airdate: '2020-01-08',
);

WatchProgress _saved(int number, {int seconds = 40, int? id}) => WatchProgress(
  slug: _show.slug,
  infoUrl: _show.siteUrl,
  enTitle: _show.name,
  jpTitle: '',
  posterUrl: '',
  episodeNumber: number,
  episodeWatchUrl: bangumiWatchUrl(21, id ?? 200 + number, number),
  positionSeconds: seconds,
  durationSeconds: 100,
  audio: AudioTrack.sub,
  updatedAtMs: 1,
);

class _Session extends BangumiSession {
  List<BangumiEntry> rows = [_entry];
  final marks = <int, BangumiEpisodeState>{};

  bool cloud = false;
  int nextPages = 0;
  @override
  bool get authenticated => cloud;
  @override
  BangumiUser? get viewer => cloud ? const BangumiUser(id: 1) : null;
  @override
  bool loadedFor(int type) => true;
  @override
  bool hasMoreFor(int type) => cloud && nextPages == 0;
  @override
  Future<void> loadMore({int type = 2}) async {
    nextPages++;
    rows.add(
      const BangumiEntry(subject: BangumiSubject(id: 4, name: 'Show 4')),
    );
    notifyListeners();
  }

  @override
  List<BangumiEntry> entriesFor(int type) => rows;
  @override
  BangumiEpisodeState episodeState(int id) =>
      marks[id] ?? BangumiEpisodeState.none;
}

class _Sources extends SourceLibrary {
  @override
  int get enabledCount => 1;
}

class _Cache extends PublicCatalogCache {
  @override
  Future<void> write(int id, Map<String, dynamic> data) async {}
}

class _App extends AppController {
  _App(_Session session)
    : super(bangumi: session, sources: _Sources(), catalogCache: _Cache());

  WatchProgress? saved;

  @override
  WatchProgress? progressFor(String slug) => saved?.slug == slug ? saved : null;
}

// Inspect actual route arguments before mounting any native playback plugins.
class _Routes extends NavigatorObserver {
  late MaterialPageRoute<void> destination;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is MaterialPageRoute<void>) destination = route;
  }

  Widget read() {
    final screen = destination.builder(navigator!.context);
    navigator!.removeRoute(destination);
    return screen;
  }
}

void main() {
  late _Session session;
  late _App app;
  late _Routes routes;

  setUp(() {
    session = _Session();
    app = _App(session);
    routes = _Routes();
  });
  tearDown(() => app.dispose());

  Future<void> mount(WidgetTester t) async {
    await t.pumpWidget(
      MaterialApp(
        navigatorObservers: [routes],
        theme: buildNouveauTheme(BotanicalPalette.azure, Brightness.light),
        home: Scaffold(body: BangumiShelfPane(controller: app)),
      ),
    );
    await t.pumpAndSettle();
  }

  for (final width in [390.0, 1024.0]) {
    testWidgets(
      'A 1,000-title shelf builds only visible rows at $width and restores each tab',
      (t) async {
        t.view.physicalSize = Size(width, 800);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);
        session.rows = List.generate(
          1000,
          (i) => BangumiEntry(
            subject: BangumiSubject(id: i + 1, name: 'Show ${i + 1}'),
          ),
        );
        await mount(t);

        final cards = find.byTooltip(
          'Edit tracking status',
          skipOffstage: false,
        );
        expect(cards.evaluate().length, inInclusiveRange(1, 24));
        expect(find.text('Show 1'), findsOneWidget);
        expect(find.text('Show 1000', skipOffstage: false), findsNothing);
        final list = find.byKey(
          PageStorageKey('shelf.bgm.${BangumiStatus.watching.code}'),
        );
        final scroller = find
            .descendant(of: list, matching: find.byType(Scrollable))
            .first;
        ScrollPosition position() =>
            t.state<ScrollableState>(scroller).position;
        position().jumpTo(2200);
        await t.pumpAndSettle();
        expect(find.text('Show 1', skipOffstage: false), findsNothing);
        expect(cards.evaluate().length, inInclusiveRange(1, 24));

        await t.ensureVisible(find.text('Plan to watch 0'));
        await t.pumpAndSettle();
        await t.tap(find.text('Plan to watch 0'));
        await t.pumpAndSettle();
        expect(find.text('No anime in Plan to watch'), findsOneWidget);
        await t.ensureVisible(find.text('Watching 1000'));
        await t.pumpAndSettle();
        await t.tap(find.text('Watching 1000'));
        await t.pumpAndSettle();
        expect(position().pixels, closeTo(2200, .01));
      },
    );
  }

  testWidgets(
    'Odd desktop rows keep half width and pagination adds the next title',
    (t) async {
      session.cloud = true;
      session.rows = List.generate(
        3,
        (i) => BangumiEntry(
          subject: BangumiSubject(id: i + 1, name: 'Show ${i + 1}'),
        ),
      );
      await mount(t);
      Rect title(int i) => t.getRect(find.text('Show $i'));
      expect(title(1).top, title(2).top);
      expect(title(3).top, greaterThan(title(1).bottom));
      expect(title(3).left, title(1).left);
      expect(title(3).width, title(1).width);
      await t.tap(find.text('Load more'));
      await t.pumpAndSettle();
      expect(session.nextPages, 1);
      expect(title(4).left, title(2).left);
      expect(title(4).top, title(3).top);
      expect(find.text('Load more'), findsNothing);
    },
  );

  testWidgets('The advertised episode matches the actual local checkpoint', (
    t,
  ) async {
    app.saved = _saved(7);
    await mount(t);
    final action = find.textContaining('Ep ');
    final label = t.widget<Text>(action).data;
    await t.tap(action);
    final screen = routes.read() as TheaterScreen;
    expect(screen.watchUrl, bangumiWatchUrl(21, 207, 7));
    expect(screen.initialProgress, same(app.saved));
    expect(label, 'Resume Ep 07');
  });

  testWidgets(
    'A source-only URL keeps its ID and a different subject never resumes',
    (t) async {
      app.saved = _saved(4, id: 0);
      await mount(t);
      await t.tap(find.text('Resume Ep 04'));
      expect(
        (routes.read() as TheaterScreen).watchUrl,
        bangumiWatchUrl(21, 0, 4),
      );

      app.saved = _saved(
        4,
      ).copyWith(episodeWatchUrl: bangumiWatchUrl(22, 204, 4));
      app.catalog.remember(_show, [_first, _second]);
      await t.pumpAndSettle();
      expect(find.textContaining('Ep '), findsNothing);
    },
  );

  testWidgets('Known marks pick the actual gap even for out-of-order viewing', (
    t,
  ) async {
    session.marks[202] = BangumiEpisodeState.watched;
    app.catalog.remember(_show, [_first, _second]);
    await mount(t);
    await t.tap(find.text('Watch Ep 01'));
    expect(
      (routes.read() as TheaterScreen).watchUrl,
      bangumiWatchUrl(21, 201, 1),
    );
  });

  testWidgets(
    'An aggregate count alone offers one route to episode selection',
    (t) async {
      await mount(t);
      expect(find.textContaining('Ep '), findsNothing);
      await t.tap(find.text('Episodes'));
      expect((routes.read() as BangumiDetailScreen).id, 21);
    },
  );

  testWidgets(
    'A finished checkpoint advances only to a verified aired episode',
    (t) async {
      session.marks[201] = BangumiEpisodeState.watched;
      app.saved = _saved(1, seconds: 100);
      await mount(t);
      expect(find.textContaining('Ep '), findsNothing);
      app.catalog.remember(_show, [_first, _second]);
      await t.pumpAndSettle();
      await t.tap(find.text('Watch Ep 02'));
      final screen = routes.read() as TheaterScreen;
      expect(screen.watchUrl, bangumiWatchUrl(21, 202, 2));
      expect(screen.initialProgress, isNull);
      await t.pumpAndSettle();
      await t.tap(find.text('Episodes'));
      expect((routes.read() as BgmEpisodeList).episodes, [_first, _second]);
    },
  );

  testWidgets(
    'Reassigned chapters, gaps and unconfirmed marks fall back to selection',
    (t) async {
      app.saved = _saved(1, id: 250);
      app.catalog.remember(_show, [_first, _second]);
      await mount(t);
      expect(find.textContaining('Ep '), findsNothing);

      app.saved = _saved(1, seconds: 100);
      session.marks[201] = BangumiEpisodeState.watched;
      app.catalog.remember(_show, [
        _first,
        const BangumiEpisode(
          id: 203,
          subjectId: 21,
          ep: 3,
          airdate: '2020-01-15',
        ),
      ]);
      await t.pumpAndSettle();
      expect(find.textContaining('Ep '), findsNothing);

      app.saved = null;
      session.marks.clear();
      app.catalog.remember(_show, [_first, _second]);
      await t.pumpAndSettle();
      expect(find.textContaining('Ep '), findsNothing);
    },
  );
}
