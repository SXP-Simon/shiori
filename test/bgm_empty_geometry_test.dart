import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shiori/data/nine_anime/nine_anime_client.dart';
import 'package:shiori/data/title_index.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/state/bangumi_session.dart';
import 'package:shiori/ui/bangumi/browse.dart';
import 'package:shiori/ui/bangumi/common.dart';
import 'package:shiori/ui/bangumi/community.dart';
import 'package:shiori/ui/bangumi/front.dart';
import 'package:shiori/ui/bangumi/hub.dart';
import 'package:shiori/ui/bangumi/people.dart';
import 'package:shiori/ui/bangumi/picks.dart';
import 'package:shiori/ui/bangumi/shelf_pane.dart';
import 'package:shiori/ui/bangumi/up_next.dart';
import 'package:shiori/ui/screens/discover_screen.dart';
import 'package:shiori/ui/screens/schedule_screen.dart';
import 'package:shiori_ui/shiori_ui.dart';

class _Client extends BangumiClient {
  int attempts = 0;

  @override
  Future<BangumiSubject> subject(int id) async {
    if (++attempts == 1) throw StateError('offline');
    return BangumiSubject(id: id, name: 'Sora');
  }

  @override
  Future<List<BangumiPerson>> characters(int id) async => [];

  @override
  Future<BangumiPost> groupTopic(int id) async => throw StateError('offline');
}

class _Library extends BangumiSession {
  @override
  bool get hasEntries => true;

  @override
  List<BangumiEntry> entriesFor(int type) => [
    const BangumiEntry(subject: BangumiSubject(id: 1, name: 'Sora')),
  ];
}

class _Source extends NineAnimeClient {
  int scheduleRequests = 0;

  @override
  Future<List<ScheduleEntry>> fetchSchedule(DateTime jstDate) async {
    if (++scheduleRequests == 1) throw StateError('offline');
    return [];
  }

  @override
  Future<List<AnimeCardItem>> search(String query, {int page = 1}) async => [];
}

Future<void> _show(
  WidgetTester tester,
  Widget page, {
  Size size = const Size(390, 860),
  double scale = 1,
  bool shell = false,
  AppLanguage language = AppLanguage.en,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      locale: language.locale,
      supportedLocales: AppLanguage.supportedLocales,
      localizationsDelegates: AppLanguage.localizationsDelegates,
      theme: buildNouveauTheme(BotanicalPalette.celadon, Brightness.light),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: shell
          ? NouveauAdaptiveShell(
              selectedIndex: 0,
              onSelect: (_) {},
              icons: const [Icons.home_outlined, Icons.bookmark_outline],
              pages: [page, const SizedBox()],
            )
          : NouveauPage(body: page),
    ),
  );
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}

void _centered(
  WidgetTester tester, {
  required double top,
  required double bottom,
  required Finder last,
  Finder? first,
}) {
  final start = tester.getTopLeft(first ?? find.byType(ShioriCrest)).dy;
  final end = tester.getBottomLeft(last).dy;
  expect(start, greaterThan(top + 20));
  expect(end, lessThan(bottom - 20));
  expect((start + end) / 2, closeTo((top + bottom) / 2, (bottom - top) * .06));
}

Finder _verticalScroll(Finder child) => find.ancestor(
  of: child,
  matching: find.byWidgetPredicate(
    (w) =>
        w is Scrollable &&
        axisDirectionToAxis(w.axisDirection) == Axis.vertical,
  ),
);

void main() {
  late _Source source;
  late AppController app;
  setUp(() {
    source = _Source();
    app = AppController(
      client: source,
      titleIndex: TitleIndex(load: () async => ''),
    );
  });
  tearDown(() => app.dispose());

  for (final size in [const Size(390, 880), const Size(1180, 880)]) {
    testWidgets(
      'empty Bangumi shelf uses space between the connection notice and navigation at $size',
      (tester) async {
        var explored = false;
        await _show(
          tester,
          BangumiShelfPane(
            controller: app,
            onGoDiscover: () => explored = true,
          ),
          shell: true,
          size: size,
        );
        final action = find.widgetWithText(NouveauVineButton, 'Explore');
        _centered(
          tester,
          top: tester.getBottomLeft(find.byType(NouveauNoticeBanner)).dy,
          bottom: size.width < 840
              ? tester.getTopLeft(find.byType(PrismGlassDock)).dy
              : size.height,
          last: action,
        );
        expect(_verticalScroll(action), findsOneWidget);
        await tester.tap(action);
        expect(explored, isTrue);
      },
    );
  }

  testWidgets(
    'short shelf scrolls the entire empty state above the dock at 2x',
    (tester) async {
      var explored = false;
      await _show(
        tester,
        BangumiShelfPane(controller: app, onGoDiscover: () => explored = true),
        shell: true,
        size: const Size(620, 320),
        scale: 2,
        language: AppLanguage.zh,
      );
      final action = find.widgetWithText(NouveauVineButton, '去探索');
      final scroll = _verticalScroll(find.byType(NouveauNoticeBanner));
      expect(scroll, findsOneWidget);
      final position = tester.state<ScrollableState>(scroll).position;
      expect(position.maxScrollExtent, greaterThan(0));
      position.jumpTo(position.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(_verticalScroll(action), findsOneWidget);
      expect(
        tester.getBottomLeft(action).dy,
        lessThan(tester.getTopLeft(find.byType(PrismGlassDock)).dy),
      );
      await tester.tap(action.hitTestable());
      expect(explored, isTrue);
    },
  );

  testWidgets(
    'paged error and empty result share the space below filters and retain retry',
    (tester) async {
      int attempts = 0;
      await _show(
        tester,
        BgmPaged<int>(
          before: const [SizedBox(height: 128, child: Text('Filters'))],
          request: (offset) async {
            if (++attempts == 1) throw StateError('offline');
            return const BangumiPage<int>();
          },
          itemKey: (v) => v,
          sliver: (_) => const SliverToBoxAdapter(),
        ),
      );
      final notice = find.byType(NouveauNoticeBanner);
      _centered(tester, top: 128, bottom: 860, first: notice, last: notice);
      await tester.tap(notice);
      await tester.pumpAndSettle();
      expect(attempts, 2);
      _centered(tester, top: 128, bottom: 860, last: find.text('No results'));
      expect(_verticalScroll(find.byType(ShioriCrest)), findsOneWidget);
      await tester.dragFrom(const Offset(180, 200), const Offset(0, 420));
      await tester.pumpAndSettle();
      expect(attempts, 3);
      expect(find.text('No results'), findsOneWidget);
    },
  );

  testWidgets('empty library filter preserves the field and its focus', (
    tester,
  ) async {
    final local = AppController(bangumi: _Library());
    addTearDown(local.dispose);
    await _show(
      tester,
      BangumiHub(controller: local, embedded: true),
      shell: true,
      size: const Size(390, 940),
    );
    final field = find.byType(EditableText);
    await tester.enterText(field, 'x');
    await tester.pumpAndSettle();
    final notices = find.byType(NouveauNoticeBanner);
    expect(notices, findsNWidgets(2));
    _centered(
      tester,
      top: tester.getBottomLeft(notices.first).dy,
      bottom: tester.getTopLeft(find.byType(PrismGlassDock)).dy,
      first: notices.last,
      last: find.widgetWithText(NouveauButton, 'Find titles'),
    );
    expect(tester.widget<EditableText>(field).focusNode.hasFocus, isTrue);
    await tester.enterText(field, '');
    await tester.pumpAndSettle();
    expect(find.text('Sora'), findsOneWidget);
    expect(find.text('No matching titles.'), findsNothing);
  });

  testWidgets(
    'a failed next page stays next to existing items and retries the same offset',
    (tester) async {
      final requests = <int>[];
      await _show(
        tester,
        BgmPaged<int>(
          request: (offset) async {
            requests.add(offset);
            if (requests.length == 2) throw StateError('offline');
            return BangumiPage<int>(
              items: [offset],
              offset: offset,
              limit: 1,
              total: 2,
            );
          },
          itemKey: (v) => v,
          sliver: (items) => SliverList.list(
            children: [for (final item in items) Text('row $item')],
          ),
        ),
      );
      await tester.tap(find.text('Load more'));
      await tester.pumpAndSettle();
      final row = find.text('row 0');
      final retry = find.byType(NouveauNoticeBanner);
      expect(
        tester.getTopLeft(retry).dy - tester.getBottomLeft(row).dy,
        inInclusiveRange(0, 40),
      );
      await tester.tap(retry);
      await tester.pumpAndSettle();
      expect(requests, [0, 1, 1]);
      expect(row, findsOneWidget);
      expect(find.text('row 1'), findsOneWidget);
    },
  );

  testWidgets('credits page error keeps retry visible below the app bar', (
    tester,
  ) async {
    final client = _Client();
    final controller = AppController(bangumi: BangumiSession(client: client));
    addTearDown(controller.dispose);
    await _show(
      tester,
      BgmCreditsPage(controller: controller, subjectId: 1, characters: true),
    );
    final retry = find.byType(NouveauNoticeBanner);
    _centered(
      tester,
      top: tester.getBottomLeft(find.byType(NouveauAppBar)).dy,
      bottom: 860,
      first: retry,
      last: retry,
    );
    await tester.tap(retry);
    await tester.pumpAndSettle();
    expect(client.attempts, 2);
    expect(find.text('No characters'), findsOneWidget);
  });

  for (final name in ['For you', 'Up next']) {
    testWidgets('$name centers an empty shelf message on a narrow phone', (
      tester,
    ) async {
      await _show(
        tester,
        name == 'For you' ? BgmPicksPage(app: app) : BgmUpNextPage(app: app),
        size: const Size(320, 760),
        scale: 1.4,
      );
      final explore = name == 'For you';
      final notice = find.byType(NouveauNoticeBanner);
      _centered(
        tester,
        top: tester.getBottomLeft(find.byType(NouveauAppBar)).dy,
        bottom: 760,
        first: explore ? null : notice,
        last: explore
            ? find.widgetWithText(NouveauVineButton, 'Explore').hitTestable()
            : notice,
      );
    });
  }

  testWidgets('Bangumi character lookup hint leaves room below its filters', (
    tester,
  ) async {
    await _show(tester, BgmBrowse(controller: app, type: 10), shell: true);
    final message = find.byType(NouveauNoticeBanner);
    expect(find.text('Enter a name to search.'), findsOneWidget);
    _centered(
      tester,
      top: tester
          .getBottomLeft(find.byKey(const ValueKey('bgm-search-presets')))
          .dy,
      bottom: tester.getTopLeft(find.byType(PrismGlassDock)).dy,
      first: message,
      last: message,
    );
  });

  testWidgets(
    'group topic errors keep the web fallback beside the retry notice',
    (tester) async {
      final controller = AppController(
        bangumi: BangumiSession(client: _Client()),
      );
      addTearDown(controller.dispose);
      await _show(tester, BgmGroupTopicPage(controller: controller, id: 1));
      final fallback = find.widgetWithText(NouveauButton, 'View on Bangumi');
      _centered(
        tester,
        top: tester.getBottomLeft(find.byType(NouveauAppBar)).dy,
        bottom: 860,
        first: find.byType(NouveauNoticeBanner),
        last: fallback,
      );
      expect(fallback.hitTestable(), findsOneWidget);
    },
  );

  testWidgets('missing credits use the page below the app bar', (tester) async {
    await _show(
      tester,
      BgmCreditsPage(
        controller: app,
        subjectId: 1,
        characters: true,
        initial: const [],
      ),
    );
    _centered(
      tester,
      top: tester.getBottomLeft(find.byType(NouveauAppBar)).dy,
      bottom: 860,
      last: find.text('No characters'),
    );
  });

  testWidgets(
    'filtered credits center below search and clear the message when reset',
    (tester) async {
      await _show(
        tester,
        BgmCreditsList(
          controller: app,
          characters: false,
          items: const [BangumiPerson(id: 1, name: 'Sora')],
        ),
      );
      await tester.enterText(find.byType(EditableText), 'nonexistent');
      await tester.pumpAndSettle();
      _centered(
        tester,
        top: tester.getBottomLeft(find.byType(NouveauSearchBar)).dy,
        bottom: 860,
        last: find.text('No matching credits'),
      );
      await tester.enterText(find.byType(EditableText), '');
      await tester.pumpAndSettle();
      expect(find.text('Sora'), findsOneWidget);
    },
  );

  testWidgets(
    'mainland airing empty action clears the date caption and mobile dock',
    (tester) async {
      await _show(
        tester,
        BangumiCalendar(controller: app, today: DateTime.utc(2026, 12, 28)),
        shell: true,
      );
      final action = find.widgetWithText(NouveauVineButton, 'Find anime');
      _centered(
        tester,
        top: tester
            .getBottomLeft(find.textContaining('Sorted by popularity · JST'))
            .dy,
        bottom: tester.getTopLeft(find.byType(PrismGlassDock)).dy,
        last: action,
      );
      expect(_verticalScroll(action), findsOneWidget);
      expect(action.hitTestable(), findsOneWidget);
    },
  );

  testWidgets(
    'landscape schedule has one scrollable, with retry reachable above navigation',
    (tester) async {
      await _show(
        tester,
        ScheduleScreen(controller: app, today: DateTime.utc(2026, 12, 28)),
        shell: true,
        size: const Size(680, 360),
        scale: 1.5,
      );
      final action = find.widgetWithText(NouveauVineButton, 'Retry');
      final scroll = _verticalScroll(action);
      expect(scroll, findsOneWidget);
      final position = tester.state<ScrollableState>(scroll).position;
      position.jumpTo(position.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(
        tester.getBottomLeft(action).dy,
        lessThan(tester.getTopLeft(find.byType(PrismGlassDock)).dy),
      );
      await tester.tap(action.hitTestable());
      await tester.pumpAndSettle();
      expect(source.scheduleRequests, 2);
      expect(find.text('No shows scheduled for this day'), findsOneWidget);
    },
  );

  testWidgets('standalone Discover has no bottom dock to reserve', (
    tester,
  ) async {
    await _show(
      tester,
      DiscoverScreen(
        controller: app,
        initialQuery: 'missing',
        showBackButton: true,
      ),
    );
    final viewport = tester.getRect(find.byType(NouveauCrestEmptyState));
    _centered(
      tester,
      top: viewport.top,
      bottom: viewport.bottom,
      last: find.widgetWithText(NouveauVineButton, 'Reset filters'),
    );
  });
}
