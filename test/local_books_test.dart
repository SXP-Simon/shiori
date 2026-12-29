import 'dart:async';

import 'package:archive/archive.dart';
import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/data/reading/local_book_picker.dart';
import 'package:shiori/data/reading/local_reading_session.dart';
import 'package:shiori/data/reading/local_reading_store.dart';
import 'package:shiori/data/reading/reading_title.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/reading/book_finder.dart';
import 'package:shiori/ui/reading/cbz_reader_screen.dart';
import 'package:shiori/ui/reading/epub_reader_screen.dart';
import 'package:shiori/ui/reading/local_reader.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'support/comic_page.dart';

class _Picker extends FileSelectorPlatform {
  XFile? file;
  Completer<XFile?>? pending;
  int calls = 0;
  List<String> extensions = ['epub'];
  @override
  Future<XFile?> openFile({
    List<XTypeGroup>? acceptedTypeGroups,
    String? initialDirectory,
    String? confirmButtonText,
  }) async {
    calls++;
    expect(acceptedTypeGroups!.single.extensions, extensions);
    return pending == null ? file : await pending!.future;
  }
}

Uint8List _book() {
  final zip = Archive()
    ..add(
      ArchiveFile.string('mimetype', 'application/epub+zip')
        ..compression = CompressionType.none,
    )
    ..add(
      ArchiveFile.string(
        'META-INF/container.xml',
        '''
    <container><rootfiles><rootfile full-path="book.opf" media-type="application/oebps-package+xml"/></rootfiles></container>''',
      ),
    )
    ..add(
      ArchiveFile.string('book.opf', '''
    <package version="3.0" xmlns="http://www.idpf.org/2007/opf">
      <metadata><title>Night train</title></metadata>
      <manifest>
        <item id="a" href="一.xhtml" media-type="application/xhtml+xml"/>
        <item id="b" href="二.xhtml" media-type="application/xhtml+xml"/>
      </manifest>
      <spine><itemref idref="a"/><itemref idref="b"/></spine>
    </package>'''),
    )
    ..add(
      ArchiveFile.string(
        '一.xhtml',
        '<html><body><p>Waiting on the platform.</p></body></html>',
      ),
    )
    ..add(
      ArchiveFile.string(
        '二.xhtml',
        '<html><body><p>All aboard!</p></body></html>',
      ),
    );
  return ZipEncoder().encodeBytes(zip);
}

Future<void> _tap(WidgetTester t, Finder target) async {
  await t.ensureVisible(target);
  await t.pumpAndSettle();
  await t.tap(target);
  await t.pumpAndSettle();
}

Future<void> _start(WidgetTester t, {double scale = 1}) async {
  final app = AppController();
  addTearDown(app.dispose);
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = const Size(320, 620);
  addTearDown(t.view.reset);
  await t.pumpWidget(
    MaterialApp(
      locale: AppLanguage.en.locale,
      supportedLocales: AppLanguage.supportedLocales,
      localizationsDelegates: AppLanguage.localizationsDelegates,
      theme: buildNouveauTheme(BotanicalPalette.coralRose, Brightness.light),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: Scaffold(
        body: Center(
          child: BookFinderButton(
            controller: app,
            title: const ReadingTitle(
              name: 'Night train',
              names: ['Night train'],
              aniListId: 21,
              format: ReadingFormat.novel,
            ),
          ),
        ),
      ),
    ),
  );
  await _tap(t, find.text('Find book'));
  await _tap(t, find.text('Local books'));
}

Future<void> _openEpub(WidgetTester t) async {
  final target = find.text('Open EPUB');
  await t.ensureVisible(target);
  await t.pumpAndSettle();
  await t.tap(target);
  await t.pump();
  await _waitFor(
    t,
    () =>
        find.byType(LinearProgressIndicator).evaluate().isEmpty ||
        find.byType(EpubReaderScreen).evaluate().isNotEmpty,
  );
}

// The real parser, decoder and digest run outside the widget test clock.
Future<void> _waitFor(WidgetTester t, bool Function() ready) async {
  final clock = Stopwatch()..start();
  while (!ready() && clock.elapsed < const Duration(seconds: 8)) {
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await t.pump(const Duration(milliseconds: 16));
  }
  expect(ready(), isTrue, reason: 'Background book processing did not finish');
  await t.pumpAndSettle(
    const Duration(milliseconds: 80),
    EnginePhase.sendSemanticsUpdate,
    const Duration(seconds: 3),
  );
}

void main() {
  final desktop = TargetPlatformVariant.only(TargetPlatform.linux);
  late _Picker picker;
  setUp(() {
    SharedPreferences.setMockInitialValues({'other': true});
    final old = FileSelectorPlatform.instance;
    picker = _Picker();
    FileSelectorPlatform.instance = picker;
    addTearDown(() {
      FileSelectorPlatform.instance = old;
    });
  });

  test(
    'a dismissed EPUB leaves the previous session active until retry',
    () async {
      const format = LocalBookFormat.epub;
      final bytes = _book();
      final store = LocalReadingStore.instance;
      final previous = await store.open(format, bytes);
      var checks = 0;
      final dismissed = await loadLocalReader(
        format,
        () async => bytes,
        active: () => ++checks == 1,
      );
      expect(dismissed, isNull);
      expect(checks, 2);
      expect(
        await previous.save(const LocalReadingPosition(section: 1)),
        isTrue,
      );

      final selected = Uint8List.fromList(bytes);
      checks = 0;
      final retry = await loadLocalReader(
        format,
        () async => selected,
        active: () {
          // Reuse the picker buffer after parsing. The identity must come
          // from the same bytes as the text, without a second file transfer.
          if (++checks == 2) selected.fillRange(0, selected.length, 0);
          return true;
        },
      );
      final session = (retry as EpubReaderScreen).session;
      expect(session.initial?.section, 1);
      expect(await previous.forget(), isFalse);
      expect(await session.forget(), isTrue);
    },
  );

  testWidgets(
    'find book, read a real EPUB, resume, then confirm device-only clearing',
    (t) async {
      picker.file = XFile.fromData(_book());
      await _start(t);
      expect(picker.calls, 0);
      await _openEpub(t);
      expect(find.text('Waiting on the platform.'), findsOneWidget);
      await _tap(t, find.byTooltip('Next section'));
      expect(find.text('All aboard!'), findsOneWidget);
      await t.pageBack();
      await t.pumpAndSettle();
      await _openEpub(t);
      expect(find.text('All aboard!'), findsOneWidget);
      await t.pageBack();
      await t.pumpAndSettle();
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getKeys(), contains('shiori_reading_positions_v1'));
      await _tap(t, find.text('Clear all saved positions'));
      await _tap(t, find.text('Keep positions'));
      expect(prefs.getKeys(), contains('shiori_reading_positions_v1'));
      await _tap(t, find.text('Clear all saved positions'));
      await _tap(t, find.text('Clear positions'));
      expect(find.text('Saved positions cleared.'), findsOneWidget);
      expect(prefs.getKeys(), {'other'});
      await _openEpub(t);
      expect(find.text('Waiting on the platform.'), findsOneWidget);
      expect(picker.calls, 3);
      expect(t.takeException(), isNull);
    },
    variant: desktop,
  );

  testWidgets(
    'cancel and retry a malformed EPUB without exposing its path',
    (t) async {
      await _start(t, scale: 1.6);
      await _openEpub(t);
      expect(find.byType(EpubReaderScreen), findsNothing);
      expect(find.text('Open EPUB'), findsOneWidget);
      picker.file = XFile.fromData(
        Uint8List(32),
        name: 'private-book-name.epub',
      );
      await _openEpub(t);
      expect(find.textContaining('UTF-8'), findsOneWidget);
      expect(find.textContaining('private-book-name'), findsNothing);
      picker.file = XFile.fromData(_book());
      await _openEpub(t);
      expect(find.byType(EpubReaderScreen), findsOneWidget);
      expect(t.takeException(), isNull);
    },
    variant: desktop,
  );

  testWidgets('a late selection does not reopen a dismissed sheet', (t) async {
    await _start(t);
    final pending = picker.pending = Completer<XFile?>();
    await t.tap(find.text('Open EPUB'));
    await t.pump();
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    await t.tap(find.text('Open EPUB'));
    expect(picker.calls, 1);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    pending.complete(XFile.fromData(_book()));
    await t.pumpAndSettle();
    expect(find.text('Find book'), findsOneWidget);
    expect(find.byType(EpubReaderScreen), findsNothing);
    expect(t.takeException(), isNull);
  }, variant: desktop);

  testWidgets(
    'CBZ pages resume only after display and stay separate from EPUB positions',
    (t) async {
      // Widths identify the decoded pages even if the counter is correct.
      final zip = Archive()
        ..add(ArchiveFile.bytes('10.png', comicPageBytes(10, 8)))
        ..add(ArchiveFile.bytes('2.png', comicPageBytes(2, 8)));
      final bytes = ZipEncoder().encodeBytes(zip);
      picker
        ..extensions = ['cbz', 'zip']
        ..file = XFile.fromData(bytes);
      await _start(t, scale: 1.3);

      Future<void> page(String action, int number) async {
        final target = action == 'open'
            ? find.text('Open CBZ')
            : find.byTooltip('Next page');
        await t.ensureVisible(target);
        await t.pumpAndSettle();
        await t.tap(target);
        await t.pump();
        await _waitFor(
          t,
          () =>
              find.byType(CbzReaderScreen).evaluate().isNotEmpty &&
              find.text('$number / 2').evaluate().isNotEmpty &&
              find.byTooltip('Zoom in').evaluate().isNotEmpty,
        );
        expect(find.bySemanticsLabel('Page $number of 2'), findsWidgets);
        final image = find.descendant(
          of: find.byType(CbzReaderScreen),
          matching: find.byType(RawImage),
        );
        expect(t.widget<RawImage>(image).image!.width, number == 1 ? 2 : 10);
      }

      await page('open', 1);
      await page('next', 2);
      await t.pageBack();
      await t.pumpAndSettle();
      // A fresh store using the original whole-file digest sees the same page.
      final legacy = await t.runAsync(
        () => LocalReadingStore().open(LocalBookFormat.cbz, bytes),
      );
      expect(legacy?.initial?.section, 1);
      await page('open', 2);
      await t.pageBack();
      await t.pumpAndSettle();
      picker
        ..extensions = ['epub']
        ..file = XFile.fromData(_book());
      await _openEpub(t);
      expect(find.text('Waiting on the platform.'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
    variant: desktop,
  );
}
