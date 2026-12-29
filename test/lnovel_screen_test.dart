import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey, TextInputAction;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/data/reading/lnovel_catalog.dart';
import 'package:shiori/data/reading/lnovel_client.dart';
import 'package:shiori/data/reading/lnovel_history.dart';
import 'package:shiori/data/reading/reading_title.dart';
import 'package:shiori/data/title_index.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/ui/reading/novel_source_screen.dart';
import 'package:shiori/ui/widgets/shiori_toast.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'support/shiori_fonts.dart';

class _Directory extends Fake implements LNovelClient {
  @override
  ({DateTime until, Duration delay})? retryWindow;

  final refreshes = <bool>[];
  final requests = <Completer<LNovelCatalog>>[];
  final books = <int>[];
  final listings = <Completer<LNovelDetails>>[];

  @override
  Future<LNovelCatalog> catalog({bool refresh = false}) {
    refreshes.add(refresh);
    final request = Completer<LNovelCatalog>();
    requests.add(request);
    return request.future;
  }

  @override
  Future<LNovelDetails> details(LNovelBook book) {
    books.add(book.id);
    final request = Completer<LNovelDetails>();
    listings.add(request);
    return request.future;
  }
}

const _title = ReadingTitle(
  name: 'Night Voyage',
  names: ['夜航', 'Night Voyage', '夜の船'],
  format: ReadingFormat.novel,
  aniListId: 42,
);
const _book = {
  'nid': 7,
  'name': '夜航',
  'authors': [
    {'name': '千帆', 'position': 'author'},
  ],
  'labels': ['连载'],
  'isDeleted': false,
  'updatedAt': '2022-12-31T20:00:00Z',
};

Uint8List _data(Object data) => utf8.encode(
  jsonEncode({'ok': true, 'provider': 'bilinovel', 'data': data}),
);

final _catalog = LNovelCatalog.decode(
  _data([
    _book,
    {
      ..._book,
      'nid': 8,
      'name': '星空物语',
      'authors': [],
      'updatedAt': '+275760-09-13T00:00:00Z',
    },
    {..._book, 'nid': 9, 'name': '夜航 番外', 'isDeleted': true},
  ]),
);
LNovelDetails _volumes(int count) => LNovelDetails.decode(
  _data({
    ..._book,
    'volumes': [
      for (var i = 1; i <= count; ++i)
        {'nid': 7, 'vid': 100 + i, 'title': '夜航 $i'},
    ],
  }),
  7,
);

void main() {
  setUpAll(loadShioriFonts);

  late _Directory directory;
  late List<String> opened;
  late LNovelHistory history;

  Future<void> mount(
    WidgetTester tester, {
    ReadingTitle title = _title,
    TitleIndex? titleIndex,
    bool compact = false,
    Future<bool> Function()? handoff,
    LNovelHistory? storage,
    double? scale,
    bool reduceMotion = false,
  }) async {
    SharedPreferences.setMockInitialValues({});
    history = storage ?? LNovelHistory();
    directory = _Directory();
    opened = [];
    await tester.binding.setSurfaceSize(
      compact ? const Size(320, 680) : const Size(1200, 800),
    );
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: buildNouveauTheme(
          BotanicalPalette.coralRose,
          compact ? Brightness.dark : Brightness.light,
        ),
        locale: compact ? AppLanguage.zh.locale : AppLanguage.en.locale,
        localizationsDelegates: AppLanguage.localizationsDelegates,
        supportedLocales: AppLanguage.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(scale ?? (compact ? 1.8 : 1)),
            disableAnimations: reduceMotion,
          ),
          child: child!,
        ),
        home: NovelSourceScreen(
          title: title,
          client: directory,
          history: history,
          titleIndex: titleIndex,
          open: (context, url) async {
            opened.add(url);
            return handoff?.call() ?? true;
          },
        ),
      ),
    );
    await tester.pump();
  }

  Finder row(String title) => find
      .descendant(of: find.byType(NouveauListTile), matching: find.text(title))
      .last;

  String query(WidgetTester tester) => tester
      .widget<NouveauSearchBar>(find.byType(NouveauSearchBar))
      .controller
      .text;

  Future<void> tap(WidgetTester tester, Finder target) async {
    await tester.ensureVisible(target);
    await tester.pump();
    await tester.tap(target);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));
  }

  Future<void> showVolumes(WidgetTester tester, LNovelDetails listing) async {
    if (!directory.requests.single.isCompleted) {
      directory.requests.single.complete(_catalog);
      await tester.pumpAndSettle();
    }
    await tap(tester, row('夜航'));
    directory.listings.last.complete(listing);
    await tester.pumpAndSettle();
  }

  testWidgets(
    'page keys follow the catalog and Tab reveals a cached volume',
    (tester) async {
      await mount(tester);
      directory.requests.single.complete(
        LNovelCatalog.decode(
          _data([
            _book,
            for (var i = 11; i <= 40; i++)
              {..._book, 'nid': i, 'name': '夜航 第 $i 部'},
          ]),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(NouveauSearchBar), '夜航');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();

      Future<void> page(String label) async {
        final list = Scrollable.of(tester.element(row(label))).position;
        await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
        await tester.pumpAndSettle();
        expect(list.pixels, greaterThan(0));
        await tester.sendKeyEvent(LogicalKeyboardKey.pageUp);
        await tester.pumpAndSettle();
        expect(list.pixels, closeTo(0, .01));
      }

      await page('夜航');
      await history.remember(7, 853, Future.value(true));
      await showVolumes(tester, _volumes(1000));
      await page('Volume 753');
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      final viewport = tester.getRect(find.byType(CustomScrollView));
      expect(viewport.contains(primaryFocus!.rect.center), isTrue);
      expect(opened, isEmpty);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(opened, hasLength(1));
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'returns to an ID after reordering without launching a second link',
    (tester) async {
      await mount(tester);
      await showVolumes(tester, _volumes(80));
      await tap(tester, find.byTooltip('Reverse order'));
      await tap(tester, row('Volume 80'));
      expect(find.textContaining('Last opened'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();

      final reordered = LNovelDetails.decode(
        _data({
          ..._book,
          'volumes': [
            for (var i = 1; i <= 1000; ++i)
              {
                'nid': 7,
                'vid': i == 753 ? 180 : 1000 + i,
                'title': i == 753 ? '夜航 番外' : '夜航 $i',
              },
          ],
        }),
        7,
      );
      await showVolumes(tester, reordered);
      expect(opened, ['https://www.linovelib.com/novel/7/vol_180.html']);
      expect(find.textContaining('Last opened').hitTestable(), findsOneWidget);
      expect(find.text('番外').hitTestable(), findsOneWidget);
      expect(find.text('Volume 752').hitTestable(), findsOneWidget);
      expect(find.text('Volume 754').hitTestable(), findsOneWidget);
      expect(find.text('Volume 80'), findsNothing);
      expect(find.byType(NouveauListTile).evaluate().length, lessThan(50));

      void expectVolumeOrder(int index) {
        final row = tester.getSemantics(find.text('Volume 752'));
        expect(row.indexInParent, index);
        final list = row.parent!;
        expect(list.scrollChildCount, 1001); // One header, then 1,000 volumes.
        var next = list.scrollIndex!;
        list.visitChildren((child) {
          if (!child.flagsCollection.isHidden) {
            expect(child.indexInParent, next++);
          }
          return true;
        });
      }

      expectVolumeOrder(752);
      await tap(tester, find.byTooltip('Reverse order'));
      expect(find.text('Volume 1000').hitTestable(), findsOneWidget);
      await tap(tester, find.byTooltip('Refresh catalog'));
      directory.listings.last.complete(reordered);
      await tester.pumpAndSettle();
      expect(find.text('番外').hitTestable(), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Volume 754')).dy,
        lessThan(tester.getTopLeft(find.text('Volume 752')).dy),
      );
      expectVolumeOrder(249);
      await tap(tester, find.byTooltip('Refresh catalog'));
      directory.listings.last.complete(_volumes(10));
      await tester.pumpAndSettle();
      expect(find.textContaining('Last opened'), findsNothing);
      expect(await LNovelHistory().lastFor(7, [180]), isNull);
      expect(opened, hasLength(1));
    },
  );

  testWidgets(
    'book links, declined launches and pending prompts are not history',
    (tester) async {
      final pending = Completer<bool>();
      await mount(
        tester,
        handoff: () => switch (opened.length) {
          1 => Future.value(true),
          2 => Future.value(false),
          _ => pending.future,
        },
      );
      await showVolumes(tester, _volumes(4));
      await tap(tester, find.text('lnovel'));
      await tap(tester, row('Volume 2'));
      await tap(tester, row('Volume 3'));
      expect(find.textContaining('Last opened'), findsNothing);
      expect(await history.lastFor(7, [102, 103]), isNull);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await history.remember(9, 201, Future.value(true));
      await tap(tester, find.byTooltip('Clear volume history'));
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('Clear volume history?'), findsNothing);
      expect(await history.lastFor(9, [201]), 201);
      await tap(tester, find.byTooltip('Clear volume history'));
      await tap(tester, find.text('Cancel'));
      expect(await history.lastFor(9, [201]), 201);
      await tap(tester, find.byTooltip('Clear volume history'));
      await tap(tester, find.text('Clear'));
      pending.complete(true);
      await tester.pumpAndSettle();
      expect(await LNovelHistory().lastFor(9, [201]), isNull);
      expect(await LNovelHistory().lastFor(7, [102, 103]), isNull);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('the last volume and its clear action fit at 280 px and 2×', (
    tester,
  ) async {
    await mount(tester, compact: true, scale: 2, reduceMotion: true);
    final progress = tester.getSemantics(find.byType(NouveauProgressBar));
    expect(progress.label, contains('正在加载目录'));
    expect(progress.value, isEmpty);
    final refresh = find.widgetWithIcon(
      NouveauIconButton,
      Icons.refresh_rounded,
    );
    expect(tester.widget<NouveauIconButton>(refresh).onPressed, isNull);
    await history.remember(7, 180, Future.value(true));
    await history.remember(8, 222, Future.value(true));
    await showVolumes(tester, _volumes(80));
    await tester.binding.setSurfaceSize(const Size(280, 480));
    await tester.pumpAndSettle();
    expect(find.textContaining('上次打开 ·').hitTestable(), findsOneWidget);
    expect(find.byTooltip('清除此书的记录').hitTestable(), findsOneWidget);
    final volume = tester.getSemantics(find.text('第 80 卷'));
    final clear = tester.getSemantics(find.byTooltip('清除此书的记录'));
    expect(clear.id, isNot(volume.id));
    await tap(tester, find.byTooltip('清除此书的记录'));
    expect(await LNovelHistory().lastFor(7, [180]), isNull);
    expect(await LNovelHistory().lastFor(8, [222]), 222);
    expect(opened, isEmpty);
    expect(find.textContaining('上次打开 ·'), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tap(tester, find.byTooltip('清空分卷记录'));
    await tap(tester, find.text('清空'));
    expect(await LNovelHistory().lastFor(8, [222]), isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('an outage retains the pointer, a removed book clears it', (
    tester,
  ) async {
    await mount(tester);
    await history.remember(7, 101, Future.value(true));
    await showVolumes(tester, _volumes(1));
    expect(find.text('Volume 1').hitTestable(), findsOneWidget);
    expect(find.textContaining('Last opened').hitTestable(), findsOneWidget);
    await tap(tester, find.byTooltip('Refresh catalog'));
    directory.listings.last.completeError(LNovelFailure.network);
    await tester.pumpAndSettle();
    expect(await LNovelHistory().lastFor(7, [101]), 101);
    await tap(tester, find.text('Retry'));
    directory.listings.last.completeError(LNovelFailure.unavailable);
    await tester.pumpAndSettle();
    expect(await LNovelHistory().lastFor(7, [101]), isNull);
    expect(opened, isEmpty);
  });

  testWidgets('storage errors cannot block links or claim a successful clear', (
    tester,
  ) async {
    await mount(
      tester,
      storage: LNovelHistory(
        preferences: () async => throw StateError('storage offline'),
      ),
    );
    await showVolumes(tester, _volumes(1));
    // Repeat before the first notice expires. The last clear must not
    // wait behind or be followed by notices for earlier link handoffs.
    for (var i = 0; i < 3; i++) {
      await tap(tester, row('Volume 1'));
    }
    expect(opened, hasLength(3));
    expect(find.textContaining('could not be saved'), findsOneWidget);
    expect(find.textContaining('Last opened'), findsNothing);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tap(tester, find.byTooltip('Clear volume history'));
    await tap(tester, find.text('Clear'));
    expect(find.textContaining('could not be saved'), findsNothing);
    expect(find.byType(ShioriToast), findsOneWidget);
    expect(find.textContaining('Could not clear'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.byType(ShioriToast), findsNothing);
  });

  const series = ReadingTitle(
    name: 'Star Voyage',
    names: ['Star Voyage', '星空物語系列'],
    format: ReadingFormat.novel,
  );

  testWidgets('a shorter title needs a tap and only changes local results', (
    tester,
  ) async {
    await mount(tester, title: series, compact: true, scale: 2);
    await history.remember(8, 201, Future.value(true));
    directory.requests.single.complete(_catalog);
    await tester.pumpAndSettle();
    expect(query(tester), series.name);
    expect(find.byType(NouveauListTile), findsNothing);
    await tap(tester, find.textContaining('改搜「星空物语」'));
    expect(query(tester), '星空物语');
    expect(row('星空物语'), findsOneWidget);
    await tester.enterText(find.byType(EditableText), series.name);
    await tester.pumpAndSettle();
    expect(find.byType(NouveauNoticeBanner), findsNothing);
    expect(directory.requests, hasLength(1));
    expect(directory.books, isEmpty);
    expect(opened, isEmpty);
    expect(await history.lastFor(8, [201]), 201);
  });

  testWidgets('a late suggestion never displaces manual input', (tester) async {
    await mount(tester, title: series);
    await tester.enterText(find.byType(EditableText), 'Missing title');
    directory.requests.single.complete(_catalog);
    await tester.pumpAndSettle();
    expect(query(tester), 'Missing title');
    expect(find.byType(NouveauNoticeBanner), findsNothing);
  });

  testWidgets(
    'a Traditional title stays editable and searches only the local catalog',
    (tester) async {
      await mount(tester);
      directory.requests.single.complete(_catalog);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(NouveauSearchBar), '星空物語');
      await tester.pumpAndSettle();
      expect(query(tester), '星空物語');
      expect(row('星空物语'), findsOneWidget);
      expect(directory.refreshes, [false]);
      expect(directory.books, isEmpty);
      expect(opened, isEmpty);
    },
  );

  testWidgets(
    'chooses a local alias, requests volumes on tap, and only opens explicitly selected links',
    (tester) async {
      await mount(tester);
      expect(directory.refreshes, [false]);
      expect(query(tester), 'Night Voyage');
      directory.requests.single.complete(_catalog);
      await tester.pumpAndSettle();
      expect(query(tester), '夜航');
      expect(find.textContaining('千帆 · Ongoing'), findsOneWidget);
      expect(find.textContaining('Updated Jan 1, 2023'), findsOneWidget);
      expect(find.text('夜航 番外'), findsNothing);
      expect(directory.books, isEmpty);
      expect(opened, isEmpty);
      await tap(tester, row('夜航'));
      expect(directory.books, [7]);
      directory.listings.single.complete(_volumes(80));
      await tester.pumpAndSettle();
      expect(find.text('Volume 1'), findsOneWidget);
      expect(find.text('Volume 80'), findsNothing);
      expect(opened, isEmpty);
      await tap(tester, find.byTooltip('Reverse order'));
      expect(find.text('Volume 80'), findsOneWidget);
      await tap(tester, find.text('lnovel'));
      await tap(tester, row('Volume 80'));
      expect(opened, [
        'https://lnovel.animes.garden/bili/novel/7',
        'https://www.linovelib.com/novel/7/vol_180.html',
      ]);
      expect(directory.books, [7]);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(query(tester), '夜航');
      expect(directory.refreshes, [false]);
    },
  );

  testWidgets(
    'a delayed catalog cannot overwrite user edits, even on a failed refresh',
    (tester) async {
      await mount(tester);
      await tester.enterText(find.byType(NouveauSearchBar), '星空');
      directory.requests.single.complete(_catalog);
      await tester.pumpAndSettle();
      expect(query(tester), '星空');
      expect(find.text('星空物语'), findsOneWidget);
      expect(find.text('Ongoing'), findsOneWidget);
      await tester.enterText(find.byType(NouveauSearchBar), '千帆');
      await tester.pumpAndSettle();
      expect(row('夜航'), findsOneWidget);
      expect(directory.refreshes, [false]);
      await tap(tester, find.byTooltip('Refresh catalog'));
      directory.retryWindow = (
        until: DateTime(2026, 7, 15, 0, 2, 29, 500),
        delay: const Duration(seconds: 6),
      );
      directory.requests.last.completeError(LNovelFailure.limited);
      await tester.pumpAndSettle();
      expect(find.textContaining('7/15'), findsOneWidget);
      expect(find.textContaining('00:02:30'), findsOneWidget);
      expect(find.text('Retry'), findsNothing);
      final refresh = find.widgetWithIcon(
        NouveauIconButton,
        Icons.refresh_rounded,
      );
      expect(tester.widget<NouveauIconButton>(refresh).onPressed, isNull);
      expect(row('夜航'), findsOneWidget);
      directory.retryWindow = null;
      await tester.pump(const Duration(seconds: 6));
      expect(directory.refreshes, [false, true]);
      expect(tester.widget<NouveauIconButton>(refresh).onPressed, isNotNull);
      expect(find.textContaining('00:02:30'), findsNothing);
      await tap(tester, find.text('Retry'));
      directory.requests.last.complete(_catalog);
      await tester.pumpAndSettle();
      expect(directory.refreshes, [false, true, true]);
      expect(query(tester), '千帆');
      expect(find.byType(NouveauNoticeBanner), findsNothing);
      await tap(tester, find.byTooltip('Clear'));
      expect(find.text('Find a light novel'), findsOneWidget);
      expect(find.text('星空物语'), findsNothing);
      expect(directory.books, isEmpty);
    },
  );

  testWidgets('volume retries respect a longer shared limit and stop on exit', (
    tester,
  ) async {
    await mount(tester, compact: true);
    directory.requests.single.complete(_catalog);
    await tester.pumpAndSettle();
    await tap(tester, row('夜航'));
    directory.retryWindow = (
      until: DateTime(2026, 7, 14, 22, 10, 15),
      delay: const Duration(seconds: 4),
    );
    directory.listings.single.completeError(LNovelFailure.limited);
    await tester.pumpAndSettle();
    expect(find.textContaining('22:10:15'), findsOneWidget);
    expect(find.text('重试'), findsNothing);
    directory.retryWindow = (
      until: DateTime(2026, 7, 14, 22, 20, 15),
      delay: const Duration(minutes: 10),
    );
    await tester.pump(const Duration(seconds: 5));
    expect(find.textContaining('22:20:15'), findsOneWidget);
    expect(find.text('重试'), findsNothing);
    expect(directory.books, [7]);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(row('夜航'), findsOneWidget);
    expect(opened, isEmpty);
  });

  testWidgets(
    'narrow Chinese layout supports title switching, retry and an empty volume listing',
    (tester) async {
      await mount(tester, compact: true);
      directory.requests.single.complete(_catalog);
      await tester.pumpAndSettle();
      await tap(tester, find.byTooltip('其他书名'));
      await tap(tester, find.text('Night Voyage'));
      await tester.pumpAndSettle();
      expect(find.text('未找到匹配的书目'), findsOneWidget);
      await tester.enterText(find.byType(NouveauSearchBar), '夜航');
      await tester.pumpAndSettle();
      await tap(tester, row('夜航'));
      directory.listings.single.completeError(LNovelFailure.unavailable);
      await tester.pumpAndSettle();
      expect(find.textContaining('已下架'), findsOneWidget);
      expect(find.text('lnovel'), findsNothing);
      expect(opened, isEmpty);
      await tap(tester, find.text('重试'));
      directory.listings.last.complete(_volumes(0));
      await tester.pumpAndSettle();
      expect(find.text('此书暂时没有分卷。'), findsOneWidget);
      expect(directory.books, [7, 7]);
      await tap(tester, find.byTooltip('刷新目录'));
      directory.listings.last.complete(_volumes(4));
      await tester.pumpAndSettle();
      await tap(tester, row('第 1 卷'));
      expect(opened.single, 'https://www.linovelib.com/novel/7/vol_101.html');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'failed loads can be retried and late completions are harmless on exit',
    (tester) async {
      await mount(tester);
      directory.requests.single.completeError(LNovelFailure.network);
      await tester.pumpAndSettle();
      expect(find.textContaining('Could not reach'), findsOneWidget);
      await tap(tester, find.text('Retry'));
      expect(directory.refreshes, [false, true]);
      await tester.pumpWidget(const SizedBox());
      directory.requests.last.complete(_catalog);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(opened, isEmpty);
    },
  );

  testWidgets(
    'surfaces user-confirmable local TitleIndex Chinese aliases only on zero hits without auto-applying',
    (tester) async {
      const anilistOnly = ReadingTitle(
        name: 'Starry Voyage',
        names: ['Starry Voyage', '星海の旅'],
        candidateNames: ['未收录译名'],
        format: ReadingFormat.novel,
        aniListId: 99,
      );
      expect(anilistOnly.withName('星海の旅').candidateNames, ['未收录译名']);
      final index = TitleIndex(
        load: () async => [
          '101\t99\t202\t20240401\tTV\t\t\t\t星空物語\t星海の旅\tStarry Voyage\t星空物语',
          '102\t100\t203\t20240401\tTV\t\t\t\t无匹配译名\t星海の旅\tStarry Voyage\t',
          '103\t101\t204\t20240401\tTV\t\t\t\t星海子串\t星海の旅人\tStarry Voyage Extra\t',
        ].join('\n'),
      );
      await mount(
        tester,
        title: anilistOnly,
        titleIndex: index,
        compact: true,
        scale: 2,
      );
      directory.requests.single.complete(_catalog);
      await tester.pumpAndSettle();

      // Primary query stays unchanged; local Chinese hints are never auto-applied.
      expect(query(tester), 'Starry Voyage');
      expect(find.byType(NouveauListTile), findsNothing);
      expect(find.text('尝试改用本地关联译名'), findsOneWidget);
      expect(find.widgetWithText(NouveauChip, '星空物語'), findsOneWidget);
      expect(find.widgetWithText(NouveauChip, '未收录译名'), findsOneWidget);
      // Duplicate folded Han alias and anime-index entries missing from catalog are suppressed.
      expect(find.widgetWithText(NouveauChip, '星空物语'), findsNothing);
      expect(find.widgetWithText(NouveauChip, '无匹配译名'), findsNothing);
      expect(find.widgetWithText(NouveauChip, '星海子串'), findsNothing);

      // Verified picker excludes unverified candidateNames / anime-index hints.
      await tap(tester, find.byTooltip('其他书名'));
      expect(find.text('星空物語'), findsOneWidget); // chip behind sheet
      expect(
        find.descendant(
          of: find.byType(NouveauGlassBottomSheet),
          matching: find.text('星空物語'),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: find.byType(NouveauGlassBottomSheet),
          matching: find.text('未收录译名'),
        ),
        findsNothing,
      );
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      await tap(tester, find.widgetWithText(NouveauChip, '星空物語'));
      expect(query(tester), '星空物語');
      expect(row('星空物语'), findsOneWidget);
      expect(directory.books, isEmpty);
      expect(opened, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('late TitleIndex lookup completion is harmless after exit', (
    tester,
  ) async {
    final pendingIndex = Completer<String>();
    final index = TitleIndex(load: () => pendingIndex.future);
    await mount(
      tester,
      title: const ReadingTitle(
        name: 'Starry Voyage',
        names: ['Starry Voyage'],
        format: ReadingFormat.novel,
      ),
      titleIndex: index,
    );
    await tester.pumpWidget(const SizedBox());
    pendingIndex.complete(
      '101\t99\t202\t20240401\tTV\t\t\t\t星空物语\t星海の旅\tStarry Voyage\t',
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
