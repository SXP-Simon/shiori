import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/data/reading/lnovel_catalog.dart';
import 'package:shiori/data/reading/lnovel_client.dart';
import 'package:shiori/data/reading/lnovel_history.dart';
import 'package:shiori/data/reading/reading_title.dart';
import 'package:shiori/data/title_index.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/ui/reading/novel_source_screen.dart';
import 'package:shiori/ui/widgets/shiori_toast.dart';
import 'package:shiori_ui/shiori_ui.dart';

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

const _anime = {
  'id': 4654,
  'type': 'ANIME',
  'isAdult': false,
  'title': {'native': '夜の船', 'english': 'Night Voyage'},
};
const _rows =
    '108\t42\t123\t20230301\ttv\t\t\t\t数字冲突\t夜の船\t\t\n'
    '110\t4654\t5678\t20240401\ttv\t\t\t\t夜航\t夜の船\t\t';

ReadingTitle _novel({
  String relation = 'ADAPTATION',
  String format = 'NOVEL',
  List<AniListJson> nodes = const [_anime],
}) {
  final media = AniListMediaInfo.fromGraphQl({
    'id': 42,
    'idMal': 123,
    'type': 'MANGA',
    'format': format,
    'isAdult': false,
    'title': {'native': '夜の船', 'english': 'Night Voyage'},
    'relations': {
      'edges': [
        for (final node in nodes) {'relationType': relation, 'node': node},
      ],
    },
  });
  return ReadingTitle.fromAniList(
    media,
    media.nativeTitle,
  )!.withName('Night Voyage');
}

void main() {
  late _Directory directory;
  late List<String> opened;
  late LNovelHistory history;

  Future<void> mount(
    WidgetTester tester, {
    bool compact = false,
    ReadingTitle title = _title,
    TitleIndex? index,
    Future<bool> Function()? handoff,
    LNovelHistory? storage,
    double? scale,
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
          ),
          child: child!,
        ),
        home: NovelSourceScreen(
          title: title,
          titleIndex: index,
          client: directory,
          history: history,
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
      .descendant(of: find.byType(PrismPress), matching: find.text(title))
      .last;

  String query(WidgetTester tester) =>
      tester.widget<TextField>(find.byType(TextField)).controller!.text;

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
      expect(find.byType(PrismPress).evaluate().length, lessThan(50));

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
    await mount(tester, compact: true, scale: 2);
    await history.remember(7, 180, Future.value(true));
    await history.remember(8, 222, Future.value(true));
    await showVolumes(tester, _volumes(80));
    await tester.binding.setSurfaceSize(const Size(280, 480));
    await tester.pumpAndSettle();
    expect(find.textContaining('上次打开 ·').hitTestable(), findsOneWidget);
    expect(find.byTooltip('清除此书的记录').hitTestable(), findsOneWidget);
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

  testWidgets(
    'a Traditional title stays editable and searches only the local catalog',
    (tester) async {
      await mount(tester);
      directory.requests.single.complete(_catalog);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '星空物語');
      await tester.pumpAndSettle();
      expect(query(tester), '星空物語');
      expect(row('星空物语'), findsOneWidget);
      expect(directory.refreshes, [false]);
      expect(directory.books, isEmpty);
      expect(opened, isEmpty);
    },
  );

  testWidgets(
    'a distinct regional alias can offer an editable search when the primary name is missing',
    (tester) async {
      final rows = _rows.replaceFirst('夜航', '星空之旅');
      await mount(
        tester,
        compact: true,
        title: _novel(),
        index: TitleIndex(load: () async => '$rows星空物語'),
      );
      await tester.binding.setSurfaceSize(const Size(320, 480));
      directory.requests.single.complete(_catalog);
      await tester.pumpAndSettle();
      expect(query(tester), 'Night Voyage');
      expect(find.text('星空物語'), findsOneWidget);
      expect(find.text('星空物语'), findsNothing);
      expect(find.text('用关联动画译名搜索').hitTestable(), findsOneWidget);
      expect(find.text('未找到匹配的书目'), findsNothing);
      await tester.tap(find.text('用关联动画译名搜索'));
      await tester.pumpAndSettle();
      expect(query(tester), '星空物語');
      expect(row('星空物语'), findsOneWidget);
      expect(directory.refreshes, [false]);
      expect(directory.books, isEmpty);
      expect(opened, isEmpty);
    },
  );

  test(
    'regional hints never drop a season or a side story qualifier',
    () async {
      final title = _novel();
      for (final name in ['夜航 第二季', '夜航 第2クール', '夜航 外传', '夜航 番外']) {
        final rows = _rows.replaceFirst('夜航', name);
        final index = TitleIndex(load: () async => '$rows星空物語');
        expect(await title.relatedAnimeTranslations(index), [name]);
      }
    },
  );

  testWidgets(
    'skip regional hints when both titles exist, including editions and side stories',
    (tester) async {
      await mount(
        tester,
        title: _novel(),
        index: TitleIndex(load: () async => '$_rows星空物語'),
      );
      directory.requests.single.complete(_catalog);
      await tester.pumpAndSettle();
      expect(find.textContaining('related anime'), findsNothing);
      for (final titles in [
        ['星空物語 外传'],
        ['星空物語', '星空物语'],
      ]) {
        await tap(tester, find.byTooltip('Refresh catalog'));
        directory.requests.last.complete(
          LNovelCatalog.decode(
            _data([
              for (var i = 0; i < titles.length; i++)
                {..._book, 'nid': i + 1, 'name': titles[i]},
            ]),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('related anime'), findsNothing);
      }
      expect(directory.books, isEmpty);
      expect(opened, isEmpty);
    },
  );

  testWidgets(
    'an explicit anime relation offers a local search without picking a book',
    (tester) async {
      var loads = 0;
      final index = TitleIndex(
        load: () async {
          loads++;
          return _rows;
        },
      );
      final title = _novel();
      await mount(tester, compact: true, title: title, index: index);
      expect(loads, 0);
      directory.requests.single.complete(
        LNovelCatalog.decode(
          _data([
            _book,
            {..._book, 'nid': 8, 'name': '夜航 if'},
          ]),
        ),
      );
      await tester.pumpAndSettle();
      expect(query(tester), 'Night Voyage');
      expect(find.text('用关联动画译名搜索'), findsOneWidget);
      await tap(tester, find.text('用关联动画译名搜索'));
      expect(query(tester), '夜航');
      expect(row('夜航'), findsOneWidget);
      expect(row('夜航 if'), findsOneWidget);
      expect(loads, 1);
      expect(directory.refreshes, [false]);
      expect(directory.books, isEmpty);
      expect(opened, isEmpty);
      expect((title.aniListId, title.malId), (42, 123));
      expect(title.names, ['夜の船', 'Night Voyage']);
      await tap(tester, find.byTooltip('其他书名'));
      await tap(tester, find.text('夜の船'));
      await tester.pumpAndSettle();
      expect(query(tester), '夜の船');
    },
  );

  test(
    'Only the ID of an explicitly related, same-name anime can supply a hint',
    () async {
      var loads = 0;
      final index = TitleIndex(
        load: () async {
          loads++;
          return _rows;
        },
      );
      for (final title in [
        _novel(format: 'MANGA'),
        _novel(format: ''),
        _novel(relation: 'PREQUEL'),
        _novel(relation: 'OTHER'),
        _novel(nodes: const []),
        for (final invalid in [
          {'id': 42},
          {'type': 'MANGA'},
          {'type': null},
          {'isAdult': true},
          {'isAdult': null},
          {
            'title': {'native': '夜の船 2'},
          },
        ])
          _novel(
            nodes: [
              {..._anime, ...invalid},
            ],
          ),
      ]) {
        expect(await title.relatedAnimeTranslations(index), isNull);
      }
      expect(loads, 0);
      final novel = _novel(relation: 'SOURCE');
      expect(await novel.relatedAnimeTranslations(index), ['夜航']);
      expect(loads, 1);
      for (final rows in [
        _rows.replaceFirst('夜航', 'https://example.org'),
        _rows.replaceFirst('夜航\t夜の船', '夜航\t夜の船 2'),
        _rows.replaceFirst('4654', '4655'),
      ]) {
        expect(
          await novel.relatedAnimeTranslations(
            TitleIndex(load: () async => rows),
          ),
          isNull,
        );
      }
      final missing = TitleIndex(
        load: () async => throw StateError('unavailable'),
      );
      expect(await novel.relatedAnimeTranslations(missing), isNull);
      final multiple = _novel(
        nodes: [
          _anime,
          {..._anime, 'id': 867},
        ],
      );
      final conflicting = TitleIndex(
        load: () async =>
            '$_rows\n117\t867\t80\t20230101\ttv\t\t\t\t星空\t夜の船\t\t',
      );
      expect(await multiple.relatedAnimeTranslations(conflicting), isNull);
      final regions = TitleIndex(
        load: () async =>
            '$_rows星河\n117\t867\t80\t20230101\ttv\t\t\t\t夜航\t夜の船\t\t銀河',
      );
      expect(await multiple.relatedAnimeTranslations(regions), isNull);
      final unsafe = TitleIndex(
        load: () async => '${_rows}https://example.org/星河',
      );
      expect(await novel.relatedAnimeTranslations(unsafe), ['夜航']);
    },
  );

  testWidgets('An existing book match needs no anime index', (tester) async {
    var loads = 0;
    await mount(
      tester,
      title: _novel(),
      index: TitleIndex(
        load: () async {
          loads++;
          return _rows;
        },
      ),
    );
    directory.requests.single.complete(
      LNovelCatalog.decode(
        _data([
          {..._book, 'name': 'Night Voyage'},
        ]),
      ),
    );
    await tester.pumpAndSettle();
    expect(row('Night Voyage'), findsOneWidget);
    expect(loads, 0);
    expect(directory.books, isEmpty);
  });

  testWidgets('A delayed lookup never overwrites a search being edited', (
    tester,
  ) async {
    final rows = Completer<String>();
    var loads = 0;
    await mount(
      tester,
      title: _novel(),
      index: TitleIndex(
        load: () {
          loads++;
          return rows.future;
        },
      ),
    );
    directory.requests.single.complete(_catalog);
    await tester.pumpAndSettle();
    expect(loads, 1);
    await tester.enterText(find.byType(TextField), '星空');
    rows.complete(_rows);
    await tester.pumpAndSettle();
    expect(query(tester), '星空');
    expect(row('星空物语'), findsOneWidget);
    expect(find.textContaining('related anime'), findsNothing);
  });

  testWidgets('No suggestion for partial or duplicate catalog matches', (
    tester,
  ) async {
    await mount(
      tester,
      title: _novel(),
      index: TitleIndex(load: () async => _rows),
    );
    directory.requests.single.complete(
      LNovelCatalog.decode(
        _data([
          {..._book, 'name': '夜航 if'},
        ]),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('related anime'), findsNothing);
    await tap(tester, find.byTooltip('Refresh catalog'));
    directory.requests.last.complete(
      LNovelCatalog.decode(
        _data([
          _book,
          {..._book, 'nid': 8, 'name': '夜·航！'},
        ]),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('related anime'), findsNothing);
    await tap(tester, find.byTooltip('Refresh catalog'));
    directory.requests.last.complete(_catalog);
    await tester.pumpAndSettle();
    expect(find.textContaining('related anime'), findsOneWidget);
    expect(directory.books, isEmpty);
  });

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
      await tester.enterText(find.byType(TextField), '星空');
      directory.requests.single.complete(_catalog);
      await tester.pumpAndSettle();
      expect(query(tester), '星空');
      expect(find.text('星空物语'), findsOneWidget);
      expect(find.text('Ongoing'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '千帆');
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
      final refresh = find.widgetWithIcon(IconButton, Icons.refresh_rounded);
      expect(tester.widget<IconButton>(refresh).onPressed, isNull);
      expect(row('夜航'), findsOneWidget);
      directory.retryWindow = null;
      await tester.pump(const Duration(seconds: 6));
      expect(directory.refreshes, [false, true]);
      expect(tester.widget<IconButton>(refresh).onPressed, isNotNull);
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
      await tester.enterText(find.byType(TextField), '夜航');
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
}
