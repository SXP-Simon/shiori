import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/data/nine_anime/nine_anime_client.dart';
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/anilist/images.dart';
import 'package:shiori/ui/screens/discover_screen.dart';
import 'package:shiori/ui/screens/home_screen.dart';
import 'package:shiori/ui/screens/schedule_screen.dart';
import 'package:shiori_ui/shiori_ui.dart';

class _Source extends NineAnimeClient {
  final searches = <(String, int, Completer<List<AnimeCardItem>>)>[];
  final schedule = <Completer<List<ScheduleEntry>>>[];
  final home = <Completer<HomeFeed>>[];

  @override
  Future<List<AnimeCardItem>> search(String query, {int page = 1}) {
    final response = Completer<List<AnimeCardItem>>();
    searches.add((query, page, response));
    return response.future;
  }

  @override
  Future<List<ScheduleEntry>> fetchSchedule(DateTime jstDate) {
    final response = Completer<List<ScheduleEntry>>();
    schedule.add(response);
    return response.future;
  }

  @override
  Future<HomeFeed> fetchHome() {
    final response = Completer<HomeFeed>();
    home.add(response);
    return response.future;
  }
}

AnimeCardItem _item(String title) => AnimeCardItem(
  slug: title,
  infoUrl: 'https://example.invalid/$title',
  enTitle: title,
  jpTitle: '',
  posterUrl: '',
);

ScheduleEntry _airing(String title) => ScheduleEntry(
  timeJst: '19:00',
  dateJst: '2026-12-26',
  airingAtUtc: DateTime.utc(2026, 12, 26, 10),
  enTitle: title,
  jpTitle: '',
  episode: '1',
  infoUrl: 'https://example.invalid/schedule',
  posterUrl: '',
);

Widget _page(Widget body, {bool disableAnimations = false}) => MaterialApp(
  theme: buildNouveauTheme(BotanicalPalette.iris, Brightness.light),
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(context).copyWith(disableAnimations: disableAnimations),
    child: child!,
  ),
  home: Scaffold(body: body),
);

Future<void> _refresh(WidgetTester tester) async {
  unawaited(
    tester.state<RefreshIndicatorState>(find.byType(RefreshIndicator)).show(),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 250));
}

void main() {
  late AppController controller;
  late _Source source;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    source = _Source();
    controller = AppController(client: source);
    addTearDown(controller.dispose);
  });

  testWidgets(
    'Discover keeps the same-source grid steady and rejects a stale reply',
    (tester) async {
      await tester.pumpWidget(
        _page(DiscoverScreen(controller: controller, initialQuery: 'Alpha')),
      );
      source.searches.single.$3.complete([_item('Previous card')]);
      await tester.pumpAndSettle();
      expect(find.text('Previous card'), findsOneWidget);
      await _refresh(tester);
      final stale = source.searches.last.$3;

      await tester.enterText(find.byType(TextField), 'Beta');
      await tester.pump();
      expect(find.text('Previous card'), findsOneWidget);
      expect(find.byType(NouveauStreamingShimmer), findsOneWidget);
      expect(source.searches, hasLength(2));
      stale.complete([_item('Late card')]);

      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text('Late card'), findsNothing);
      expect(source.searches.last.$1, 'Beta');
      source.searches.last.$3.complete([_item('New card')]);
      await tester.pumpAndSettle();
      expect(find.text('New card'), findsOneWidget);
      expect(find.text('Previous card'), findsNothing);
      expect(find.byType(NouveauStreamingShimmer), findsNothing);
    },
  );

  testWidgets('Discover announces a static refresh with reduced motion', (
    tester,
  ) async {
    await tester.pumpWidget(
      _page(
        DiscoverScreen(controller: controller, initialQuery: 'Alpha'),
        disableAnimations: true,
      ),
    );
    source.searches.single.$3.complete([_item('Previous card')]);
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'Beta');
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle(
      const Duration(milliseconds: 100),
      EnginePhase.sendSemanticsUpdate,
      const Duration(seconds: 1),
    );

    final status = find.bySemanticsLabel('Updating search results');
    expect(source.searches.last.$1, 'Beta');
    expect(find.text('Previous card'), findsOneWidget);
    expect(status, findsOneWidget);
    expect(
      tester
          .getSemantics(status)
          .getSemanticsData()
          .flagsCollection
          .isLiveRegion,
      isTrue,
    );
    expect(tester.binding.transientCallbackCount, 0);

    source.searches.last.$3.complete([_item('New card')]);
    await tester.pumpAndSettle();
    expect(find.text('New card'), findsOneWidget);
    expect(status, findsNothing);
  });

  testWidgets('Discover retry retains results after a failed refresh', (
    tester,
  ) async {
    await tester.pumpWidget(
      _page(DiscoverScreen(controller: controller, initialQuery: 'Title')),
    );
    source.searches.single.$3.complete([_item('Original card')]);
    await tester.pumpAndSettle();
    await _refresh(tester);
    expect(find.text('Original card'), findsOneWidget);
    source.searches.last.$3.completeError(StateError('offline'));
    await tester.pumpAndSettle();

    const error = 'Could not refresh. Showing previous results.';
    expect(find.text('Original card'), findsOneWidget);
    await tester.tap(find.text(error));
    await tester.pump();
    expect(source.searches.map((request) => request.$2), [1, 1, 1]);
    source.searches.last.$3.complete([_item('Refreshed card')]);
    await tester.pumpAndSettle();
    expect(find.text('Refreshed card'), findsOneWidget);
    expect(find.text(error), findsNothing);
  });

  testWidgets('Discover pagination retry requests the same page', (
    tester,
  ) async {
    await tester.pumpWidget(
      _page(DiscoverScreen(controller: controller, initialQuery: 'Title')),
    );
    source.searches.single.$3.complete([
      for (var index = 0; index < 16; index++) _item('Card $index'),
    ]);
    await tester.pumpAndSettle();

    final scroll = tester
        .widget<CustomScrollView>(find.byType(CustomScrollView))
        .controller!;
    scroll.jumpTo(scroll.position.maxScrollExtent);
    await tester.pump();
    expect(source.searches.last.$2, 2);
    source.searches.last.$3.completeError(StateError('offline'));
    await tester.pumpAndSettle();

    final retry = find.text('Could not load more anime');
    scroll.jumpTo(scroll.position.maxScrollExtent);
    await tester.pump();
    await tester.ensureVisible(retry);
    await tester.tap(retry);
    await tester.pump();
    expect(source.searches.map((request) => request.$2), [1, 2, 2]);
    source.searches.last.$3.complete([_item('Page two')]);
    await tester.pumpAndSettle();
    expect(retry, findsNothing);
    expect(scroll.hasClients, isTrue);
  });

  testWidgets('failed Home refresh leaves cached posters and a retry', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 800);
    addTearDown(tester.view.reset);
    controller.seedForTest(
      feed: HomeFeed(
        featured: const [],
        fresh: [_item('Cached card')],
        topWeek: const [],
        topAll: const [],
      ),
    );
    await tester.pumpWidget(_page(HomeScreen(controller: controller)));
    await _refresh(tester);
    source.home.single.completeError(StateError('offline'));
    await tester.pumpAndSettle();
    expect(find.text('Cached card'), findsOneWidget);
    final message = find.text(
      'Could not refresh Home. Showing previous content.',
    );
    expect(
      tester.renderObject<RenderParagraph>(message).didExceedMaxLines,
      isFalse,
    );
    final retry = find.byTooltip('Retry');
    expect(retry.hitTestable(), findsOneWidget);
    final node = tester.getSemantics(message);
    expect(tester.getSemantics(retry).id, node.id);
    expect(node.flagsCollection.isButton, isTrue);
    expect(node.getSemanticsData().hasAction(ui.SemanticsAction.tap), isTrue);
    await tester.tap(message);
    await tester.pump();
    expect(source.home, hasLength(2));
    source.home.last.completeError(StateError('offline'));
    await tester.pumpAndSettle();
  });

  testWidgets('failed Schedule refresh leaves cached rows and a retry', (
    tester,
  ) async {
    await tester.pumpWidget(_page(ScheduleScreen(controller: controller)));
    source.schedule.single.complete([_airing('Cached airing')]);
    await tester.pumpAndSettle();
    await _refresh(tester);
    source.schedule.last.completeError(StateError('offline'));
    await tester.pumpAndSettle();
    expect(find.text('Cached airing'), findsOneWidget);
    final retry = find.text(
      'Could not refresh the schedule. Showing previous listings.',
    );
    await tester.tap(retry);
    await tester.pump();
    source.schedule.last.complete([_airing('New airing')]);
    await tester.pumpAndSettle();
    expect(find.text('New airing'), findsOneWidget);
    expect(retry, findsNothing);
  });

  testWidgets('inline portrait preserves its slot and opens uncropped viewer', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(350, 670);
    addTearDown(tester.view.reset);
    const url = 'https://example.invalid/portrait';
    const inline = AniListInlineImage(url: url, gallery: [url], index: 0);

    // Inject a delayed 60×120 decoded frame without an HTTP request.
    final key = await const ResizeImage(
      NetworkImage(url),
      width: 350,
      height: 239,
      policy: ResizeImagePolicy.fit,
    ).obtainKey(ImageConfiguration.empty);
    final frame = Completer<ImageInfo>();
    final cache = PaintingBinding.instance.imageCache;
    cache.putIfAbsent(key, () => OneFrameImageStreamCompleter(frame.future));
    addTearDown(() => cache.evict(key));

    await tester.pumpWidget(
      _page(const Column(children: [inline, Text('Next')])),
    );
    final nextPosition = tester.getTopLeft(find.text('Next'));
    expect(find.byType(NouveauStreamingShimmer), findsOneWidget);
    final portrait = await tester.runAsync(() async {
      final canvas = ui.PictureRecorder();
      Canvas(canvas).drawColor(Colors.red, BlendMode.src);
      final picture = canvas.endRecording();
      try {
        return await picture.toImage(60, 120);
      } finally {
        picture.dispose();
      }
    });
    frame.complete(ImageInfo(image: portrait!));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('Next')), nextPosition);
    expect(tester.widget<Image>(find.byType(Image)).fit, BoxFit.contain);
    final size = tester.getSize(find.byType(Image));
    expect(size.width, 350);
    expect(size.height, closeTo(238, .01));

    await tester.tap(find.byType(Image));
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pump();
    expect(find.byType(InteractiveViewer), findsOneWidget);
    final viewerImage = find.descendant(
      of: find.byType(InteractiveViewer),
      matching: find.byType(Image),
    );
    expect(tester.widget<Image>(viewerImage).fit, BoxFit.contain);
    expect(
      (tester.widget<Image>(viewerImage).image as ResizeImage).height,
      3072,
    );
  });
}
