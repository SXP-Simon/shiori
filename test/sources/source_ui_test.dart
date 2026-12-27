import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/data/sources/source_library.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/ui/sources/source_settings.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'fixtures.dart';

Future<void> _open(
  WidgetTester tester,
  Widget page, {
  AppLanguage language = AppLanguage.en,
  Brightness brightness = Brightness.light,
  double scale = 1,
  Size size = const Size(410, 760),
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  await tester.pumpWidget(
    MaterialApp(
      theme: buildNouveauTheme(BotanicalPalette.defaultPalette, brightness),
      locale: language.locale,
      localizationsDelegates: AppLanguage.localizationsDelegates,
      supportedLocales: AppLanguage.supportedLocales,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: page,
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('failed GitHub catalog offers a manual mirror without saving', (
    tester,
  ) async {
    final reader = SourceFixture((request, _) {
      if (request.uri.toString() == kazumiDirectory) {
        throw const SourceFailure(SourceIssue.tls);
      }
      return xpathRule();
    });
    final library = SourceLibrary(reader: reader);
    addTearDown(library.dispose);
    await _open(
      tester,
      SourceSettingsScreen(library: library),
      size: const Size(410, 900),
    );
    await _tap(tester, find.text('Browse KazumiRules'));
    expect(find.textContaining('proxy certificates'), findsOneWidget);
    expect(reader.requests, hasLength(1));
    await _tap(tester, find.text('Browse via jsDelivr'));
    expect(reader.requests.last.uri.toString(), kazumiCdnDirectory);
    expect(find.text('cdn.jsdelivr.net'), findsOneWidget);
    expect(find.byType(CheckboxListTile), findsOneWidget);
    expect(library.entries, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'switching a mirror requires approval and preserves a disabled site',
    (tester) async {
      final reader = SourceFixture((_, _) => xpathRule());
      final library = SourceLibrary(reader: reader);
      addTearDown(library.dispose);
      final initial = await library.preview(kazumiDirectory);
      await library.install(initial.entries, enableNew: false);
      final oldId = library.entries.single.id;
      await _open(
        tester,
        SourceSettingsScreen(library: library),
        size: const Size(415, 900),
      );
      await _tap(tester, find.text('Browse via jsDelivr'));
      expect(find.textContaining('Switch mirror'), findsOneWidget);
      expect(
        tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
        isFalse,
      );
      expect(library.entries.single.directory.toString(), kazumiDirectory);
      await _tap(tester, find.byType(CheckboxListTile));
      await _tap(tester, find.text('Update 1'));
      expect(library.entries.single.directory.toString(), kazumiCdnDirectory);
      expect(library.entries.single.id, oldId);
      expect(library.enabledCount, 0);
      expect(reader.requests, hasLength(2));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('bulk updates never opt an existing site into new domains', (
    tester,
  ) async {
    final reader = SourceFixture((_, _) => xpathRule());
    final library = SourceLibrary(reader: reader);
    addTearDown(library.dispose);
    final initial = await library.preview(kazumiDirectory);
    await library.install(initial.entries);
    reader.reply = (_, _) => [
      xpathRule(version: '2.0')
        ..['baseURL'] = 'https://changed.example/'
        ..['searchURL'] = 'https://changed.example/find?q=@keyword',
      xpathRule(name: 'B'),
    ];
    await _open(
      tester,
      SourceSettingsScreen(library: library),
      size: const Size(415, 900),
    );
    await _tap(tester, find.text('Browse KazumiRules'));
    expect(find.textContaining('New host.'), findsOneWidget);
    await _tap(tester, find.text('Select all'));
    expect(
      tester
          .widget<CheckboxListTile>(find.byType(CheckboxListTile).first)
          .value,
      isFalse,
    );
    await _tap(tester, find.byType(CheckboxListTile).first);
    await _tap(tester, find.text('Deselect all'));
    expect(find.text('Select sources'), findsOneWidget);
    await _tap(tester, find.text('Select all'));
    await _tap(tester, find.text('Add and enable 1'));
    expect(library.entries.map((e) => e.base.host), ['a.example', 'b.example']);
    expect(
      reader.requests.every((r) => r.uri.host == 'raw.githubusercontent.com'),
      isTrue,
    );
  });

  test(
    'public numeric IDs distinguish identical titles without displaying private query values',
    () {
      const hit = SourceHit(
        sourceId: 'a',
        title: testName,
        reference: 'https://a.example/detail?id=308&token=fake-secret',
      );
      expect(hit.hint, 'a.example/detail · #308');
      const other = SourceHit(
        sourceId: 'a',
        title: testName,
        reference: 'https://a.example/detail?token=other&id=308',
      );
      expect(hit.identity, other.identity);
    },
  );

  testWidgets(
    'paste, review, enable, reorder and remove require explicit actions',
    (tester) async {
      final reader = SourceFixture();
      final library = SourceLibrary(reader: reader);
      addTearDown(library.dispose);
      await _open(tester, SourceSettingsScreen(library: library));
      await _tap(tester, find.text('Paste URL or JSON'));
      await tester.enterText(
        find.byType(TextField),
        jsonEncode([xpathRule(), xpathRule(name: 'B')]),
      );
      await _tap(tester, find.text('Review rules'));
      expect(find.text('Review sources'), findsOneWidget);
      expect(find.byType(CheckboxListTile), findsNWidgets(2));
      expect(library.entries, isEmpty);
      expect(reader.requests, isEmpty);
      await _tap(tester, find.text('Select all'));
      await _tap(tester, find.text('Add and enable 2'));
      expect(library.enabledCount, 2);
      expect(reader.requests, isEmpty);
      await _tap(tester, find.text('2. B'));
      await _tap(tester, find.text('Move to top'));
      expect(library.entries.first.name, 'B');
      await _tap(tester, find.byType(Switch).first);
      expect(library.enabledCount, 1);
      await _tap(tester, find.text('1. B'));
      await _tap(tester, find.text('Remove source'));
      await _tap(tester, find.text('Remove'));
      expect(library.entries.single.name, 'A');
      expect(reader.requests, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'manual match checks one site, persists only after explicit selection and clears',
    (tester) async {
      final reader = SourceFixture();
      final library = await installed(reader, [
        xpathRule(),
        xpathRule(name: 'B'),
      ]);
      addTearDown(library.dispose);
      Widget page() => SourceMatchScreen(
        library: library,
        titles: const [testName, 'Star Road Season 2'],
        subjectKey: 'bgm:12',
      );
      await _open(
        tester,
        Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute<void>(builder: (_) => page()),
              ),
              child: const Text('Go'),
            ),
          ),
        ),
        language: AppLanguage.zh,
      );
      await _tap(tester, find.text('Go'));
      expect(reader.requests, isEmpty);
      await _tap(tester, find.byTooltip('搜索'));
      await _tap(tester, find.text('a.example/detail/10'));
      expect(find.text('North'), findsOneWidget);
      await _tap(tester, find.text('试解析'));
      expect(find.textContaining('已找到链接'), findsOneWidget);
      expect(
        reader.requests.every((req) => req.uri.host == 'a.example'),
        isTrue,
      );
      final id = library.entries.first.id;
      expect(library.matchFor(id, 'bgm:12'), isNull);
      await _tap(tester, find.text('使用这个条目'));
      expect(library.matchFor(id, 'bgm:12'), testName);
      expect(library.matchFor(id, 'bgm:13'), isNull);
      expect(library.matchFor(library.entries.last.id, 'bgm:12'), isNull);
      await _tap(tester, find.text('Go'));
      await _tap(tester, find.text('解除'));
      expect(library.matchFor(id, 'bgm:12'), isNull);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'back interrupts a pending directory and its streaming placeholders',
    (tester) async {
      final index = Completer<Object>(), pending = Completer<Object>();
      final reader = SourceFixture(
        (request, _) => switch (request.uri.pathSegments.last) {
          'index.json' => index.future,
          'A.json' => xpathRule(),
          _ => pending.future,
        },
      );
      final library = SourceLibrary(reader: reader);
      addTearDown(library.dispose);
      await _open(tester, Scaffold(body: SourceSetupCard(library: library)));
      await _tap(tester, find.text('Add playback sources'));
      await tester.tap(find.text('Browse KazumiRules'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byType(NouveauStreamingShimmer), findsWidgets);
      expect(find.byType(NouveauCinemaSpinner), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(reader.requests.single.uri.toString(), kazumiDirectory);
      index.complete([
        {'name': 'A'},
        {'name': 'B'},
      ]);
      await tester.pump();
      await tester.pump();
      expect(find.byType(NouveauCinemaSpinner), findsNothing);
      expect(find.text('Checking rules 1 / 2'), findsOneWidget);
      expect(
        tester
            .widget<LinearProgressIndicator>(
              find.byType(LinearProgressIndicator),
            )
            .value,
        .5,
      );
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(reader.tokens.last.isCancelled, isTrue);
      pending.complete(xpathRule(name: 'B'));
      await tester.pumpAndSettle();
      expect(library.entries, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('cancel search, then inspect a site without matching episodes', (
    tester,
  ) async {
    final pending = Completer<Object>(), episodes = Completer<Object>();
    final reader = SourceFixture((_, _) => pending.future);
    final library = await installed(reader, [
      xpathRule(),
      xpathRule(name: 'B'),
    ]);
    addTearDown(library.dispose);
    await _open(
      tester,
      SourceMatchScreen(library: library, titles: const [testName]),
    );
    await tester.tap(find.byTooltip('Search'));
    await tester.pump();
    expect(find.byType(NouveauCinemaSpinner), findsOneWidget);
    expect(find.byType(NouveauStreamingShimmer), findsWidgets);
    await tester.tap(find.byTooltip('Stop searching'));
    await tester.pumpAndSettle();
    expect(reader.tokens.single.isCancelled, isTrue);
    await library.setEnabled(library.entries.first.id, false);
    await tester.pumpAndSettle();
    reader.reply = (req, _) =>
        req.uri.path == '/search' ? searchHtml() : episodes.future;
    await _tap(tester, find.byTooltip('Search'));
    await tester.tap(find.text('b.example/detail/10'));
    await tester.pump();
    expect(find.byType(NouveauCinemaSpinner), findsOneWidget);
    expect(find.byType(NouveauStreamingShimmer), findsWidgets);
    episodes.complete(roadHtml(contents: ''));
    pending.complete(searchHtml(title: 'Obsolete'));
    await tester.pumpAndSettle();
    expect(find.text('Obsolete'), findsNothing);
    expect(find.text('No matching episodes'), findsOneWidget);
    expect(find.text('Check link'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('changing titles cancels the old check and ignores late media', (
    tester,
  ) async {
    final old = Completer<Object>();
    final reader = SourceFixture(
      (request, _) => switch (request.uri.path) {
        '/search' => searchHtml() + searchHtml(title: 'New', id: '11'),
        '/detail/10' => roadHtml(),
        '/detail/11' => roadHtml(
          name: 'South',
          contents: '<a href="/ep/2">2</a>',
        ),
        '/ep/1' => old.future,
        _ => '<video src="https://new.example/show.m3u8"></video>',
      },
    );
    final library = await installed(reader, [xpathRule()]);
    addTearDown(library.dispose);
    await _open(
      tester,
      SourceMatchScreen(library: library, titles: const [testName]),
    );
    await _tap(tester, find.byTooltip('Search'));
    await _tap(tester, find.text('a.example/detail/10'));
    await tester.tap(find.text('Check link'));
    await tester.pump();
    final token = reader.tokens.last;
    expect(token.isCancelled, isFalse);
    expect(find.byType(NouveauCinemaSpinner), findsOneWidget);
    await tester.ensureVisible(find.text('New'));
    await tester.tap(find.text('New'));
    await tester.pumpAndSettle();
    expect(token.isCancelled, isTrue);
    expect(find.text('South'), findsOneWidget);
    await _tap(tester, find.text('Check link'));
    old.complete('<video src="https://old.example/show.m3u8"></video>');
    await tester.pumpAndSettle();
    expect(find.textContaining('South · 2 · new.example'), findsOneWidget);
    expect(find.textContaining('old.example'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  for (final language in AppLanguage.values) {
    testWidgets(
      '${language.name} dark compact settings, filtering and diagnostics at larger text',
      (tester) async {
        final reader = SourceFixture(
          (_, _) => [for (int i = 1; i <= 10; i++) xpathRule(name: 'Site$i')],
        );
        final library = SourceLibrary(reader: reader);
        addTearDown(library.dispose);
        await _open(
          tester,
          SourceSettingsScreen(library: library),
          language: language,
          brightness: Brightness.dark,
          scale: 1.8,
          size: const Size(320, 600),
        );
        await _tap(
          tester,
          find.text(language.tr('浏览 KazumiRules', 'Browse KazumiRules')),
        );
        final search = find.byType(TextField);
        await tester.scrollUntilVisible(
          search,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.enterText(search, 'site7');
        await tester.pumpAndSettle();
        expect(find.byType(CheckboxListTile), findsOneWidget);
        await _tap(tester, find.byType(CheckboxListTile));
        await _tap(
          tester,
          find.text(language.tr('添加并启用 1 项', 'Add and enable 1')),
        );
        expect(library.entries.single.name, 'Site7');
        await _tap(tester, find.text('1. Site7'));
        await _tap(
          tester,
          find.text(language.tr('测试搜索与选集', 'Check search and episodes')),
        );
        expect(find.text(language.tr('测试播放源', 'Check source')), findsOneWidget);
        reader.reply = (req, _) =>
            req.uri.path == '/search' ? searchHtml() : roadHtml();
        await tester.enterText(find.byType(TextField), testName);
        await _tap(tester, find.byIcon(Icons.search_rounded));
        await _tap(tester, find.text('site7.example/detail/10'));
        expect(find.text('North'), findsOneWidget);
        expect(
          find.text(language.tr('使用这个条目', 'Use this title')),
          findsNothing,
        );
        final pending = Completer<Object>();
        reader.reply = (_, _) => pending.future;
        final check = find.text(language.tr('试解析', 'Check link'));
        await tester.ensureVisible(check);
        await tester.pumpAndSettle();
        final center = tester.getCenter(check);
        await tester.tap(check);
        await tester.pump();
        final cancel = find.text(language.tr('取消', 'Cancel'));
        expect(tester.getCenter(cancel), center);
        final spinner = tester.widget<NouveauCinemaSpinner>(
          find.byType(NouveauCinemaSpinner),
        );
        expect(spinner.icon, Icons.link_rounded);
        expect(spinner.size, 20);
        expect(find.byType(LinearProgressIndicator), findsNothing);
        expect(find.byType(NouveauStreamingShimmer), findsNothing);
        await tester.tap(cancel);
        await tester.pumpAndSettle();
        expect(reader.tokens.last.isCancelled, isTrue);
        pending.complete('<video src="https://old.example/play.m3u8"></video>');
        await tester.pumpAndSettle();
        expect(find.byType(NouveauCinemaSpinner), findsNothing);
        expect(find.textContaining('old.example'), findsNothing);
        expect(check, findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
