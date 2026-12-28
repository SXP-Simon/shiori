import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/data/reading/lnovel_catalog.dart';
import 'package:shiori/data/reading/lnovel_client.dart';
import 'package:shiori/data/reading/reading_title.dart';
import 'package:shiori/data/title_index.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/ui/reading/novel_source_screen.dart';
import 'package:shiori_ui/shiori_ui.dart';

class _Directory extends Fake implements LNovelClient {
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

  Future<void> mount(
    WidgetTester tester, {
    bool compact = false,
    ReadingTitle title = _title,
    TitleIndex? index,
  }) async {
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
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(compact ? 1.8 : 1)),
          child: child!,
        ),
        home: NovelSourceScreen(
          title: title,
          titleIndex: index,
          client: directory,
          open: (context, url) async => opened.add(url),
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
        expect(await title.relatedAnimeTranslation(index), isNull);
      }
      expect(loads, 0);
      final novel = _novel(relation: 'SOURCE');
      expect(await novel.relatedAnimeTranslation(index), '夜航');
      expect(loads, 1);
      for (final rows in [
        _rows.replaceFirst('夜航', 'https://example.org'),
        _rows.replaceFirst('夜航\t夜の船', '夜航\t夜の船 2'),
        _rows.replaceFirst('4654', '4655'),
      ]) {
        expect(
          await novel.relatedAnimeTranslation(
            TitleIndex(load: () async => rows),
          ),
          isNull,
        );
      }
      final missing = TitleIndex(
        load: () async => throw StateError('unavailable'),
      );
      expect(await novel.relatedAnimeTranslation(missing), isNull);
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
      expect(await multiple.relatedAnimeTranslation(conflicting), isNull);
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
      directory.requests.last.completeError(LNovelFailure.limited);
      await tester.pumpAndSettle();
      expect(find.textContaining('rate limiting'), findsOneWidget);
      expect(row('夜航'), findsOneWidget);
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
