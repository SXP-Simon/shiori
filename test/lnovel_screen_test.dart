import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shiori/data/reading/lnovel_catalog.dart';
import 'package:shiori/data/reading/lnovel_client.dart';
import 'package:shiori/data/reading/reading_title.dart';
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

void main() {
  late _Directory directory;
  late List<String> opened;

  Future<void> mount(WidgetTester tester, {bool compact = false}) async {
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
          title: _title,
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
