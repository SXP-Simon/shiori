import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/ui/anilist/common.dart';
import 'package:shiori_ui/shiori_ui.dart';

Widget _page({
  required Future<AniListPage<String>> Function(int) load,
  String tag = 'first',
  bool grid = false,
  double scale = 1,
}) => MaterialApp(
  theme: buildNouveauTheme(BotanicalPalette.iris, Brightness.light),
  home: MediaQuery(
    data: MediaQueryData(textScaler: TextScaler.linear(scale)),
    child: Scaffold(
      body: AniListPagedView<String>(
        requestKey: tag,
        load: load,
        posters: grid,
        columns: true,
        header: const Text('Known header'),
        skeleton: const AniListSkeleton.credit(paired: true),
        itemBuilder: (_, item) => grid
            ? NouveauPosterCard(title: item, posterUrl: '', onTap: () {})
            : SizedBox(height: 86, child: Text(item)),
      ),
    ),
  ),
);

void main() {
  testWidgets('pending and appended rows share a sliver with retained items', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1000, 840);
    addTearDown(tester.view.reset);
    final one = Completer<AniListPage<String>>();
    final two = Completer<AniListPage<String>>();
    final requests = <int>[];
    await tester.pumpWidget(
      _page(
        load: (page) {
          requests.add(page);
          return page == 1 ? one.future : two.future;
        },
      ),
    );
    expect(find.byType(NouveauTimelineSkeleton), findsNothing);
    expect(find.byType(AniListSkeleton), findsNWidgets(8));
    expect(find.text('Known header'), findsOneWidget);
    final left = tester.getTopLeft(find.byType(AniListSkeleton).first);
    final right = tester.getTopLeft(find.byType(AniListSkeleton).at(1));
    one.complete(const AniListPage(['Row A'], hasNext: true));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('Row A')), left);
    await tester.tap(find.text('Load more'));
    await tester.pump();
    expect(tester.getTopLeft(find.text('Row A')), left);
    expect(tester.getTopLeft(find.byType(AniListSkeleton).first), right);
    expect(requests, [1, 2]);
    two.complete(const AniListPage(['Row B']));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('Row B')), right);
    expect(find.byType(NouveauStreamingShimmer), findsNothing);
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('a late grid response cannot replace the selected query', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 760);
    addTearDown(tester.view.reset);
    final one = Completer<AniListPage<String>>();
    final two = Completer<AniListPage<String>>();
    await tester.pumpWidget(
      _page(load: (_) => one.future, grid: true, scale: 1.8),
    );
    final loading = tester.getRect(find.byType(NouveauPosterSkeleton).first);
    await tester.pumpWidget(
      _page(load: (_) => two.future, tag: 'two', grid: true, scale: 1.8),
    );
    one.complete(const AniListPage(['Old title']));
    await tester.pump(const Duration(milliseconds: 340));
    expect(find.text('Old title'), findsNothing);
    expect(find.byType(NouveauPosterSkeleton), findsWidgets);
    two.complete(const AniListPage(['New title']));
    await tester.pumpAndSettle();
    expect(find.byType(NouveauPosterSkeleton), findsNothing);
    expect(find.text('New title'), findsOneWidget);
    expect(tester.getRect(find.byType(NouveauPosterCard)), loading);
    expect(tester.takeException(), isNull);
  });

  testWidgets('append failure keeps data and a retry with no stray animation', (
    tester,
  ) async {
    final two = Completer<AniListPage<String>>();
    await tester.pumpWidget(
      _page(
        load: (page) => page == 1
            ? Future.value(const AniListPage(['Existing'], hasNext: true))
            : two.future,
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Load more'));
    await tester.pump();
    expect(find.byType(AniListSkeleton), findsWidgets);
    two.completeError(StateError('offline'));
    await tester.pumpAndSettle();
    expect(find.byType(AniListSkeleton), findsNothing);
    expect(find.text('Existing'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
    expect(tester.binding.hasScheduledFrame, isFalse);
  });
}
