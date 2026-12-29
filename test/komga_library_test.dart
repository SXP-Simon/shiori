import 'dart:async';
import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/data/reading/komga.dart';
import 'package:shiori/data/reading/local_book_picker.dart';
import 'package:shiori/data/reading/local_reading_session.dart';
import 'package:shiori/data/reading/local_reading_store.dart';
import 'package:shiori/data/reading/reading_title.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/reading/book_finder.dart';
import 'package:shiori/ui/reading/cbz_reader_screen.dart';
import 'package:shiori/ui/reading/komga_library.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'komga_fixtures.dart';
import 'support/comic_page.dart';

const _title = ReadingTitle(
  name: 'Star chart',
  names: ['星见手札', 'Star chart'],
  aniListId: 420,
);
const _address = 'https://books.example/shelf';
const _key = 'fixture-only';

Future<void> _settle(WidgetTester t) => t.pumpAndSettle(
  const Duration(milliseconds: 100),
  EnginePhase.sendSemanticsUpdate,
  const Duration(seconds: 5),
);

Future<void> _tap(WidgetTester t, Finder target, {bool pending = false}) async {
  await t.ensureVisible(target);
  if (find.byType(LinearProgressIndicator).evaluate().isEmpty) {
    await _settle(t);
  } else {
    await t.pump(const Duration(milliseconds: 80));
  }
  await t.tap(target);
  await t.pump();
  if (!pending) await _settle(t);
}

Future<void> _app(
  WidgetTester t,
  Widget home, {
  double scale = 1,
  Size size = const Size(390, 790),
  AppLanguage language = AppLanguage.en,
}) async {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = size;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    MaterialApp(
      theme: buildNouveauTheme(BotanicalPalette.coralRose, Brightness.light),
      locale: language.locale,
      supportedLocales: AppLanguage.supportedLocales,
      localizationsDelegates: AppLanguage.localizationsDelegates,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: home,
    ),
  );
  await _settle(t);
}

Future<List<http.Request>> _launch(
  WidgetTester t,
  MockClientHandler handler, {
  ReadingTitle? title = _title,
  double scale = 1,
  Size size = const Size(390, 790),
  AppLanguage language = AppLanguage.en,
}) async {
  final requests = <http.Request>[];
  await _app(
    t,
    KomgaLibraryPage(
      title: title,
      createClient: ({required address, required apiKey}) => KomgaClient(
        address: address,
        apiKey: apiKey,
        client: MockClient((request) {
          requests.add(request);
          return handler(request);
        }),
      ),
    ),
    scale: scale,
    size: size,
    language: language,
  );
  expect(requests, isEmpty);
  return requests;
}

Future<void> _connect(
  WidgetTester t, {
  String button = 'Connect',
  String address = _address,
  bool pending = false,
}) async {
  final fields = find.byType(TextField);
  expect(t.widget<TextField>(fields.last).obscureText, isTrue);
  expect(
    t.widget<TextField>(fields.last).enableIMEPersonalizedLearning,
    isFalse,
  );
  await t.enterText(fields.first, address);
  await t.enterText(fields.last, _key);
  await _settle(t);
  await _tap(t, find.text(button), pending: pending);
}

Future<void> _waitFor(WidgetTester t, bool Function() ready) async {
  final clock = Stopwatch()..start();
  while (!ready() && clock.elapsed < const Duration(seconds: 8)) {
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await t.pump(const Duration(milliseconds: 16));
  }
  expect(ready(), isTrue);
  await _settle(t);
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets(
    'Find book keeps both file actions and only passes the chosen alias as a hint',
    (t) async {
      final app = AppController();
      addTearDown(app.dispose);
      await _app(
        t,
        Scaffold(
          body: Center(
            child: BookFinderButton(
              controller: app,
              title: _title.withName('星见手札'),
            ),
          ),
        ),
      );
      await _tap(t, find.text('Find book'));
      await _tap(t, find.text('星见手札'));
      await _tap(t, find.text('Star chart'));
      await _tap(t, find.text('Local books'));
      expect(find.text('Open EPUB'), findsOneWidget);
      expect(find.text('Open CBZ'), findsOneWidget);
      await _tap(t, find.text('Komga library'));
      expect(
        t.widget<KomgaLibraryPage>(find.byType(KomgaLibraryPage)).title?.name,
        'Star chart',
      );
      expect(find.byType(TextField), findsNWidgets(2));
      await t.pageBack();
      await _settle(t);
      expect(find.text('Open EPUB'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'invalid URL and a streaming-only account never send a title or keep a submitted key',
    (t) async {
      final requests = await _launch(
        t,
        (_) async => komgaAccount(['PAGE_STREAMING']),
        scale: 1.8,
        size: const Size(320, 480),
      );
      await _connect(t, address: 'http://books.example');
      expect(requests, isEmpty);
      expect(find.textContaining('Use an HTTPS'), findsOneWidget);
      await _connect(t);
      expect(requests.single.url.path, '/shelf/api/v2/users/me');
      expect(requests.single.bodyBytes, isEmpty);
      expect(find.textContaining('File download access'), findsOneWidget);
      expect(
        t.widget<TextField>(find.byType(TextField).last).controller!.text,
        isEmpty,
      );
      expect(find.text('Star chart'), findsNothing);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'alias, typing and scope changes do not search until submit, then disconnect forgets everything',
    (t) async {
      final requests = await _launch(
        t,
        (request) async {
          if (request.url.path.endsWith('/me')) return komgaAccount();
          return komgaRows([]);
        },
        scale: 1.5,
        size: const Size(320, 540),
        language: AppLanguage.zh,
      );
      await _connect(t, button: '连接');
      expect(find.text('Star chart'), findsOneWidget);
      await _tap(t, find.text('切换书名'));
      await _tap(t, find.text('星见手札'));
      await _tap(t, find.text('单册'));
      await t.enterText(find.byType(TextField), 'https://bad.example');
      await _tap(t, find.byTooltip('搜索'));
      expect(find.textContaining('160'), findsOneWidget);
      await t.enterText(find.byType(TextField), '星见');
      expect(requests, hasLength(1));
      await t.testTextInput.receiveAction(TextInputAction.search);
      await _settle(t);
      expect(requests, hasLength(2));
      expect(requests.last.url.path, endsWith('/books/list'));
      final body = jsonDecode(utf8.decode(requests.last.bodyBytes)) as Map;
      expect(body['fullTextSearch'], '星见');
      expect(body.keys, unorderedEquals(['fullTextSearch', 'condition']));
      expect(find.textContaining('未找到'), findsOneWidget);
      await _tap(t, find.byTooltip('断开连接'));
      for (final field in t.widgetList<TextField>(find.byType(TextField))) {
        expect(field.controller!.text, isEmpty);
      }
      expect(requests, hasLength(2));
      expect((await SharedPreferences.getInstance()).getKeys(), isEmpty);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'page keys follow the submitted series and its books',
    (t) async {
      final requests = await _launch(t, (request) async {
        final path = request.url.path;
        if (path.endsWith('/me')) return komgaAccount();
        final series = path.endsWith('/series/list');
        final row = series ? komgaSeries : komgaBook;
        return komgaRows([
          for (var i = 1; i <= 20; i++) {...row, 'id': series ? 's$i' : 'b$i'},
        ]);
      });
      await _connect(t);
      await t.enterText(find.byType(TextField), 'Star chart');
      await t.testTextInput.receiveAction(TextInputAction.search);
      await _settle(t);

      Future<void> page(Finder first) async {
        final list = Scrollable.of(t.element(first)).position;
        await t.sendKeyEvent(LogicalKeyboardKey.pageDown);
        await _settle(t);
        expect(list.pixels, greaterThan(0));
        await t.sendKeyEvent(LogicalKeyboardKey.pageUp);
        await _settle(t);
        expect(list.pixels, 0);
      }

      final series = find.text('星见手札').first;
      await page(series);
      await _tap(t, series);
      await page(find.text('第一话').first);

      await t.sendKeyEvent(LogicalKeyboardKey.pageDown);
      await _settle(t);
      await t.sendKeyEvent(LogicalKeyboardKey.tab);
      await _settle(t);
      final viewport = t.getRect(find.byType(CustomScrollView));
      expect(viewport.contains(primaryFocus!.rect.center), isTrue);
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await _settle(t);
      expect(find.text('Download?'), findsOneWidget);
      expect(requests, hasLength(3));
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'same-title books keep their number through download confirmation',
    (t) async {
      const numbers = ['05', '#06', '# 06.5', '＃07', 'EX', ' ', '月光'];
      final requests = await _launch(t, (request) async {
        final path = request.url.path;
        if (path.endsWith('/me')) return komgaAccount();
        if (path.endsWith('/series/list')) {
          return komgaRows([
            {...komgaSeries, 'booksCount': numbers.length},
          ]);
        }
        expect(path, endsWith('/books/list'));
        return komgaRows([
          for (final (i, number) in numbers.indexed)
            {
              ...komgaBook,
              'id': 'part$i',
              'metadata': {'title': '月光', 'number': number},
            },
        ]);
      });
      await _connect(t);
      await _tap(t, find.byTooltip('Search'));
      await _tap(t, find.text('星见手札'));
      for (final tag in ['#05', '#06', '# 06.5', '＃07', '#EX']) {
        expect(find.text('$tag · CBZ · 6 B'), findsOneWidget);
      }
      expect(find.text('CBZ · 6 B'), findsNWidgets(2));
      await _tap(t, find.text('# 06.5 · CBZ · 6 B'));
      expect(find.text('星见手札 · # 06.5 · CBZ · 6 B'), findsOneWidget);
      await _tap(t, find.text('Cancel'));
      await t.pageBack();
      await _settle(t);
      await _tap(t, find.text('Books'));
      await _tap(t, find.byTooltip('Search'));
      await _tap(t, find.text('星见手札 · #05 · CBZ · 6 B'));
      expect(find.text('Download?'), findsOneWidget);
      await _tap(t, find.text('Cancel'));
      expect(requests, hasLength(4));
    },
  );

  testWidgets(
    'stale catalog responses are discarded and failed pages retry without losing or duplicating results',
    (t) async {
      final old = Completer<http.Response>();
      var pages = 0;
      final requests = await _launch(t, (request) async {
        if (request.url.path.endsWith('/me')) return komgaAccount();
        return switch (++pages) {
          1 => old.future,
          2 => komgaRows([komgaSeries], last: false),
          3 => http.Response('private response', 503),
          _ => komgaRows([
            komgaSeries,
            {
              ...komgaSeries,
              'id': 'second',
              'metadata': {'title': 'Chapter two'},
            },
          ], page: 1),
        };
      }, size: const Size(1100, 720));
      await _connect(t);
      await _tap(t, find.byTooltip('Search'), pending: true);
      await t.enterText(find.byType(TextField), 'new query');
      await _settle(t);
      await _tap(t, find.byTooltip('Search'));
      old.complete(
        komgaRows([
          {
            ...komgaSeries,
            'metadata': {'title': 'obsolete'},
          },
        ]),
      );
      await _settle(t);
      expect(find.text('obsolete'), findsNothing);
      await _tap(t, find.text('Load more'));
      expect(find.text('星见手札'), findsOneWidget);
      expect(find.text('private response'), findsNothing);
      await _tap(t, find.text('Retry'));
      expect(find.text('Chapter two'), findsOneWidget);
      expect(find.text('星见手札'), findsOneWidget);
      expect(requests.map((r) => r.url.queryParameters['page']), [
        null,
        '0',
        '0',
        '1',
        '1',
      ]);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'unsupported entries cannot download, an expired grant returns to sign in',
    (t) async {
      final requests = await _launch(
        t,
        (request) async {
          final path = request.url.path;
          if (path.endsWith('/me')) return komgaAccount();
          if (path.endsWith('/series/list')) return komgaRows([komgaSeries]);
          if (path.endsWith('/books/list')) {
            return komgaRows([
              {
                ...komgaBook,
                'id': 'pdf',
                'metadata': {'title': 'PDF title'},
                'media': {'status': 'READY', 'mediaType': 'application/pdf'},
              },
              {
                ...komgaBook,
                'id': 'large',
                'metadata': {'title': 'Large title'},
                'sizeBytes': 33 << 20,
              },
              komgaBook,
            ]);
          }
          return http.Response('no access', 403);
        },
        size: const Size(320, 540),
        scale: 1.4,
      );
      await _connect(t);
      await _tap(t, find.byTooltip('Search'));
      await _tap(t, find.text('星见手札'));
      expect(find.textContaining('Unsupported format'), findsOneWidget);
      expect(find.textContaining('Exceeds the 32 MiB limit'), findsOneWidget);
      await _tap(t, find.text('PDF title'));
      await _tap(t, find.text('Large title'));
      expect(find.text('Download?'), findsNothing);
      await _tap(t, find.text('第一话'));
      expect(find.text('Download?'), findsOneWidget);
      expect(requests, hasLength(3));
      await _tap(t, find.text('Download and read'));
      expect(requests.last.url.path, endsWith('/b1/file'));
      expect(find.textContaining('File download access'), findsOneWidget);
      expect(find.text('Star chart'), findsNothing);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'declining a file, cancelling a transfer and leaving during sign-in suppress late results',
    (t) async {
      final pending = Completer<http.Response>();
      final secondLogin = Completer<http.Response>();
      var signIns = 0;
      final requests = await _launch(t, (request) async {
        if (request.url.path.endsWith('/me')) {
          if (++signIns == 1) return komgaAccount();
          return secondLogin.future;
        }
        if (request.url.path.endsWith('/books/list')) {
          return komgaRows([komgaBook]);
        }
        return pending.future;
      }, title: null);
      await _connect(t);
      expect(
        t.widget<TextField>(find.byType(TextField)).controller!.text,
        isEmpty,
      );
      await t.enterText(find.byType(TextField), 'comic');
      await _tap(t, find.text('Books'));
      await _tap(t, find.byTooltip('Search'));
      await _tap(t, find.text('第一话'));
      await _tap(t, find.text('Cancel'));
      expect(requests, hasLength(2));
      await _tap(t, find.text('第一话'));
      await _tap(t, find.text('Download and read'), pending: true);
      await _tap(t, find.text('Cancel'));
      pending.complete(
        http.Response.bytes(
          [80, 75, 3, 4, 10, 12],
          200,
          headers: {'content-type': 'application/zip'},
        ),
      );
      await _settle(t);
      expect(requests, hasLength(3));
      expect(find.byType(CbzReaderScreen), findsNothing);
      expect(find.text('第一话'), findsOneWidget);
      await _tap(t, find.byTooltip('Disconnect'));
      await _connect(t, pending: true);
      await _tap(t, find.text('Cancel'));
      secondLogin.complete(komgaAccount());
      await _settle(t);
      expect(find.text('Connect'), findsOneWidget);
      expect(find.byTooltip('Search'), findsNothing);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'only explicit download opens the existing reader and shares positions by file content',
    (t) async {
      final bytes = ZipEncoder().encodeBytes(
        Archive()
          ..add(ArchiveFile.bytes('1.png', comicPageBytes(4, 8)))
          ..add(ArchiveFile.bytes('2.png', comicPageBytes(8, 8))),
      );
      final store = LocalReadingStore.instance;
      await t.runAsync(() async {
        final existing = await store.open(LocalBookFormat.cbz, bytes);
        expect(
          await existing.save(const LocalReadingPosition(section: 1)),
          isTrue,
        );
      });
      final requests = await _launch(t, (request) async {
        final path = request.url.path;
        if (path.endsWith('/me')) return komgaAccount();
        if (path.endsWith('/series/list')) return komgaRows([komgaSeries]);
        if (path.endsWith('/books/list')) {
          return komgaRows([
            {...komgaBook, 'sizeBytes': bytes.length},
          ]);
        }
        return http.Response.bytes(
          bytes,
          200,
          headers: {'content-type': 'application/zip'},
        );
      });
      await _connect(t);
      await _tap(t, find.byTooltip('Search'));
      await _tap(t, find.text('星见手札'));
      await _tap(t, find.text('第一话'));
      expect(requests, hasLength(3));
      await _tap(t, find.text('Download and read'), pending: true);
      await _waitFor(
        t,
        () =>
            find.byType(CbzReaderScreen).evaluate().isNotEmpty &&
            find.text('2 / 2').evaluate().isNotEmpty &&
            find.byTooltip('Zoom in').evaluate().isNotEmpty,
      );
      expect(requests, hasLength(4));
      expect(requests.last.url.path, endsWith('/b1/file'));
      await _tap(t, find.byTooltip('Previous page'), pending: true);
      await _waitFor(
        t,
        () =>
            find.text('1 / 2').evaluate().isNotEmpty &&
            find.byTooltip('Zoom in').evaluate().isNotEmpty,
      );
      await t.pageBack();
      await _settle(t);
      expect(find.text('第一话'), findsOneWidget);
      final local = await t.runAsync(
        () => store.open(LocalBookFormat.cbz, bytes),
      );
      expect(local?.initial?.section, 0);
      expect(requests, hasLength(4));
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getKeys(), {'shiori_reading_positions_v1'});
      final positions =
          jsonDecode(prefs.getString('shiori_reading_positions_v1')!) as Map;
      expect(positions.keys.single, matches(RegExp(r'^cbz:[0-9a-f]{64}$')));
      expect(positions.values.single, [0, 0]);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'closing the library ends an in-flight login even if the server later accepts it',
    (t) async {
      final stalled = Completer<http.Response>();
      late KomgaClient session;
      await _app(
        t,
        KomgaLibraryPage(
          createClient: ({required address, required apiKey}) =>
              session = KomgaClient(
                address: address,
                apiKey: apiKey,
                client: MockClient((_) => stalled.future),
              ),
        ),
      );
      await _connect(t, pending: true);
      await t.pumpWidget(const SizedBox.shrink());
      await _settle(t);
      stalled.complete(komgaAccount());
      await _settle(t);
      await expectLater(session.verify(), throwsA(KomgaFailure.cancelled));
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'a visible selection interrupts a stalled next page and leaves the first page usable',
    (t) async {
      final stalled = Completer<http.Response>();
      final requests = await _launch(t, (request) async {
        if (request.url.path.endsWith('/me')) return komgaAccount();
        if (request.url.queryParameters['page'] == '1') return stalled.future;
        if (request.url.path.endsWith('/series/list')) {
          return komgaRows([komgaSeries], last: false);
        }
        return komgaRows([komgaBook]);
      });
      await _connect(t);
      await _tap(t, find.byTooltip('Search'));
      await _tap(t, find.text('Load more'), pending: true);
      await _tap(t, find.text('星见手札'));
      expect(find.text('第一话'), findsOneWidget);
      stalled.complete(komgaRows([], page: 1));
      await t.pageBack();
      await _settle(t);
      expect(find.text('星见手札'), findsOneWidget);
      expect(find.text('Load more'), findsOneWidget);
      expect(requests, hasLength(4));
      expect(t.takeException(), isNull);
    },
  );
}
