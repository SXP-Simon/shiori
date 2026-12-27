import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shiori/data/nine_anime/nine_anime_client.dart';
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/screens/discover_screen.dart';
import 'package:shiori_ui/shiori_ui.dart';

class _Card extends AnimeCardItem {
  _Card(int id, {String? title})
    : super(
        slug: 'show-$id',
        infoUrl: '/info/show-$id',
        enTitle: title ?? 'Show $id',
        jpTitle: '',
        posterUrl: '',
      );

  int urlReads = 0;

  @override
  String get infoUrl {
    urlReads++;
    return super.infoUrl;
  }
}

class _Source extends NineAnimeClient {
  final requests = <(String, int)>[];
  final pending = <Completer<List<AnimeCardItem>>>[];

  @override
  Future<List<AnimeCardItem>> search(String query, {int page = 1}) {
    requests.add((query, page));
    final result = Completer<List<AnimeCardItem>>();
    pending.add(result);
    return result.future;
  }

  @override
  Future<List<AnimeCardItem>> browse(BrowseFilter filter) =>
      search(filter.query, page: filter.page);
}

void main() {
  late _Source source;

  Future<void> mount(WidgetTester tester, {String initial = 'first'}) async {
    source = _Source();
    final controller = AppController(client: source);
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildNouveauTheme(BotanicalPalette.celadon, Brightness.light),
        home: Scaffold(
          body: DiscoverScreen(controller: controller, initialQuery: initial),
        ),
      ),
    );
    expect(source.requests, [(initial, 1)]);
  }

  testWidgets('opening and closing image search preserves the text query', (
    tester,
  ) async {
    await mount(tester, initial: 'lighthouse');
    source.pending.single.complete([_Card(1)]);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Search by image'));
    await tester.pumpAndSettle();
    expect(find.text('Choose an anime screenshot'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('lighthouse'), findsOneWidget);
    expect(source.requests, [('lighthouse', 1)]);
  });

  int resultCount(WidgetTester tester) => tester
      .widget<SliverGrid>(find.byType(SliverGrid))
      .delegate
      .estimatedChildCount!;

  Future<void> loadNext(WidgetTester tester) async {
    final scroll = tester
        .widget<CustomScrollView>(find.byType(CustomScrollView))
        .controller!;
    final end = scroll.position.maxScrollExtent;
    expect(end, greaterThan(0));
    if (scroll.offset == end) scroll.jumpTo(0);
    scroll.jumpTo(end);
    await tester.pump();
  }

  testWidgets(
    'Appending a page checks only new URLs and stops on a repeated page',
    (tester) async {
      await mount(tester, initial: '');
      final first = List.generate(24, (i) => _Card(i));
      source.pending.single.complete([...first, _Card(0, title: 'Duplicate')]);
      await tester.pumpAndSettle();
      expect(resultCount(tester), 24);
      expect(find.text('Show 0'), findsOneWidget);
      expect(find.text('Duplicate'), findsNothing);
      final reads = first.map((card) => card.urlReads).toList();

      await loadNext(tester);
      expect(source.requests.last, ('', 2));
      source.pending.last.complete([
        _Card(23),
        _Card(24),
        _Card(24),
        _Card(25),
      ]);
      await tester.pumpAndSettle();
      expect(resultCount(tester), 26);
      await loadNext(tester);
      expect(source.requests.last, ('', 3));
      source.pending.last.complete([_Card(24), _Card(25)]);
      await tester.pumpAndSettle();
      expect(resultCount(tester), 26);
      await loadNext(tester);
      expect(source.requests, [('', 1), ('', 2), ('', 3)]);
      expect(first.map((card) => card.urlReads), reads);
    },
  );

  testWidgets('A stale page cannot append to a new query or reserve its URLs', (
    tester,
  ) async {
    await mount(tester);
    source.pending.single.complete(List.generate(24, (i) => _Card(i)));
    await tester.pumpAndSettle();
    await loadNext(tester);
    final oldPage = source.pending.last;
    await tester.enterText(find.byType(TextField), 'second');
    await tester.pump(const Duration(milliseconds: 330));
    expect(source.requests, [('first', 1), ('first', 2), ('second', 1)]);
    // Previous results remain available until the new first page succeeds.
    expect(resultCount(tester), 24);
    source.pending.last.complete(
      List.generate(18, (i) => _Card(i, title: 'New $i')),
    );
    await tester.pumpAndSettle();
    expect(resultCount(tester), 18);
    expect(find.text('New 0'), findsOneWidget);
    oldPage.complete([_Card(99, title: 'Stale')]);
    await tester.pumpAndSettle();
    expect(resultCount(tester), 18);
    await loadNext(tester);
    expect(source.requests.last, ('second', 2));
    source.pending.last.complete([_Card(0), _Card(99)]);
    await tester.pumpAndSettle();
    expect(resultCount(tester), 19);
  });

  testWidgets(
    'Retry and returning from an AniList link can show the same URL again',
    (tester) async {
      await mount(tester);
      final field = find.byType(TextField);
      source.pending.single.complete([_Card(1)]);
      await tester.pumpAndSettle();
      await tester.enterText(field, 'retry');
      await tester.pump(const Duration(milliseconds: 330));
      source.pending.last.completeError(StateError('source offline'));
      await tester.pumpAndSettle();
      expect(find.text('Show 1'), findsNothing);
      await tester.tap(find.text('Retry'));
      await tester.pump();
      source.pending.last.complete([_Card(1, title: 'Recovered')]);
      await tester.pumpAndSettle();
      expect(find.text('Recovered'), findsOneWidget);
      await tester.enterText(field, 'https://anilist.co/anime/42');
      await tester.pumpAndSettle();
      expect(find.text('Recovered'), findsNothing);
      expect(find.text('AniList link detected'), findsOneWidget);
      await tester.enterText(field, 'first');
      await tester.pump(const Duration(milliseconds: 330));
      source.pending.last.complete([_Card(1)]);
      await tester.pumpAndSettle();
      expect(find.text('Show 1'), findsOneWidget);
      expect(source.requests, [
        ('first', 1),
        ('retry', 1),
        ('retry', 1),
        ('first', 1),
      ]);
    },
  );
}
