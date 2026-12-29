import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shiori/data/reading/epub_book.dart';
import 'package:shiori/data/reading/local_reading_session.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/ui/reading/epub_reader_screen.dart';
import 'package:shiori_ui/shiori_ui.dart';

final _book = EpubBook(
  title: 'Night Ferry',
  author: 'Lin',
  sections: [
    const EpubSection(
      title: 'Harbor',
      paragraphs: ['Harbor', 'A distant light.'],
    ),
    EpubSection(
      title: 'Crossing',
      paragraphs: [for (var i = 0; i < 1000; i++) 'Paragraph $i'],
    ),
    const EpubSection(title: 'Return', paragraphs: ['Dawn.']),
  ],
);

void main() {
  late List<LocalReadingPosition> saved;
  late int forgotten;

  Future<void> mount(
    WidgetTester tester, {
    LocalReadingPosition? initial,
    EpubBook? book,
    bool compact = false,
    bool english = true,
    bool pushed = false,
    Future<bool> Function()? save,
    Future<bool> Function()? forget,
  }) async {
    saved = [];
    forgotten = 0;
    await tester.binding.setSurfaceSize(
      compact ? const Size(320, 480) : const Size(1180, 720),
    );
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final session = LocalReadingSession(
      initial: initial,
      save: (position) async {
        saved.add(position);
        return await save?.call() ?? true;
      },
      forget: () async {
        forgotten++;
        return await forget?.call() ?? true;
      },
    );
    final reader = EpubReaderScreen(
      key: UniqueKey(),
      book: book ?? _book,
      session: session,
    );
    await tester.pumpWidget(
      MaterialApp(
        locale: english ? AppLanguage.en.locale : AppLanguage.zh.locale,
        localizationsDelegates: AppLanguage.localizationsDelegates,
        supportedLocales: AppLanguage.supportedLocales,
        theme: buildNouveauTheme(
          BotanicalPalette.coralRose,
          compact ? Brightness.dark : Brightness.light,
        ),
        builder: (context, child) => compact
            ? MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: const TextScaler.linear(1.8)),
                child: child!,
              )
            : child!,
        home: pushed ? const Scaffold() : reader,
      ),
    );
    if (pushed) {
      final navigator = tester.state<NavigatorState>(find.byType(Navigator));
      unawaited(
        navigator.push<void>(MaterialPageRoute(builder: (_) => reader)),
      );
    }
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder target) async {
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  Future<void> scroll(WidgetTester tester, double to) async {
    final list = tester.widget<CustomScrollView>(find.byType(CustomScrollView));
    list.controller!.jumpTo(to);
    await tester.pumpAndSettle();
  }

  Finder paragraph(int i) => find.text('Paragraph $i');
  const start = LocalReadingPosition(section: 1, offset: 850);

  testWidgets(
    'shows one heading, moves via controls and anchored contents, and saves the chosen section',
    (tester) async {
      await mount(tester);
      expect(find.text('Harbor'), findsOneWidget);
      expect(find.text('EPUB · Lin'), findsOneWidget);
      expect(find.text('A distant light.'), findsOneWidget);
      expect(saved, isEmpty);
      await tap(tester, find.byTooltip('Next section'));
      expect(find.text('Crossing'), findsOneWidget);
      expect(paragraph(0), findsOneWidget);
      expect(saved.single.section, 1);
      await tap(tester, find.byTooltip('Contents'));
      await tap(tester, find.text('Return'));
      expect(find.text('Dawn.'), findsOneWidget);
      expect(find.text('3 / 3'), findsOneWidget);
      expect(saved.last.section, 2);
      await tap(tester, find.byTooltip('Previous section'));
      expect(saved.last.section, 1);
      expect(saved.last.offset, 0);
      expect(forgotten, 0);
    },
  );

  testWidgets(
    'two taps before repaint advance one chapter and respect the main story',
    (tester) async {
      await mount(
        tester,
        initial: const LocalReadingPosition(section: 1),
        book: EpubBook(
          title: _book.title,
          author: _book.author,
          sections: _book.sections,
          supplements: const [
            EpubSection(title: 'Map', paragraphs: ['North.']),
          ],
        ),
      );

      Future<void> twice(String tooltip, int section) async {
        final writes = saved.length;
        final button = find.byTooltip(tooltip);
        await tester.tap(button);
        await tester.tap(button);
        await tester.pumpAndSettle();
        expect(saved, hasLength(writes + 1));
        expect(saved.last.section, section);
      }

      await twice('Next section', 2);
      expect(find.text('Return'), findsOneWidget);
      await twice('Previous section', 1);
      await twice('Previous section', 0);
      expect(find.text('Harbor'), findsOneWidget);
    },
  );

  testWidgets(
    'opens extras from contents and resumes them without changing the main count',
    (tester) async {
      const book = EpubBook(
        title: 'Night ferry',
        author: 'Lin',
        sections: [
          EpubSection(title: 'Setting out', paragraphs: ['Dark harbor.']),
          EpubSection(title: 'End', paragraphs: ['Dawn.']),
        ],
        supplements: [
          EpubSection(title: 'Map notes', paragraphs: ['Here be stars.']),
          EpubSection(title: 'Credits', paragraphs: ['Thanks.']),
        ],
      );
      await mount(
        tester,
        book: book,
        initial: const LocalReadingPosition(section: 1),
      );
      expect(find.text('2 / 2'), findsOneWidget);
      IconButton button(String tooltip) => tester.widget<IconButton>(
        find.byWidgetPredicate((w) => w is IconButton && w.tooltip == tooltip),
      );
      expect(button('Next section').onPressed, isNull);
      await tap(tester, find.byTooltip('Contents'));
      expect(find.text('Extra'), findsNWidgets(2));
      await tap(tester, find.text('Map notes'));
      expect(find.text('Here be stars.'), findsOneWidget);
      expect(find.text('Extra 1 / 2'), findsOneWidget);
      expect(button('Previous section').onPressed, isNull);
      await tap(tester, find.byTooltip('Next section'));
      expect(saved.last.section, 3);
      await mount(tester, book: book, initial: saved.last);
      expect(find.text('Extra 2 / 2'), findsOneWidget);
      expect(find.text('Thanks.'), findsOneWidget);
      await tap(tester, find.byTooltip('Contents'));
      await tap(tester, find.text('End'));
      expect(find.text('Dawn.'), findsOneWidget);
      expect(saved.single.section, 1);
    },
  );

  testWidgets(
    'restores a late paragraph lazily and tracks both scrolling directions',
    (tester) async {
      await mount(tester, initial: start);
      expect(paragraph(850).hitTestable(), findsOneWidget);
      expect(paragraph(0), findsNothing);
      expect(paragraph(999), findsNothing);
      expect(saved, isEmpty);
      await scroll(tester, 460);
      expect(saved.last.section, 1);
      expect(saved.last.offset, inInclusiveRange(855, 865));
      await scroll(tester, -440);
      final restored = saved.last;
      expect(restored.offset, inInclusiveRange(835, 845));
      await mount(tester, initial: restored);
      expect(paragraph(restored.offset).hitTestable(), findsOneWidget);
      expect(paragraph(0), findsNothing);
      expect(saved, isEmpty);
    },
  );

  int firstVisible(WidgetTester tester) {
    final viewport = tester.getRect(find.byType(CustomScrollView));
    final visible = <int>[];
    for (final element in find.byType(Text).evaluate()) {
      final text = (element.widget as Text).data ?? '';
      if (!text.startsWith('Paragraph ')) continue;
      final box = tester.getRect(find.byWidget(element.widget));
      if (box.bottom > viewport.top && box.top < viewport.bottom) {
        visible.add(int.parse(text.substring('Paragraph '.length)));
      }
    }
    return (visible..sort()).first;
  }

  void expectReadingOrder(
    WidgetTester tester,
    Finder item,
    int index,
    int count,
  ) {
    final row = tester.getSemantics(item);
    expect(row.indexInParent, index);
    final list = row.parent!;
    expect(list.scrollChildCount, count);
    var next = list.scrollIndex!;
    list.visitChildren((child) {
      if (!child.flagsCollection.isHidden) expect(child.indexInParent, next++);
      return true;
    });
  }

  testWidgets('exposes paragraph positions on both sides of a saved place', (
    tester,
  ) async {
    await mount(tester, initial: start);
    expectReadingOrder(tester, paragraph(850), 850, 1000);
    for (final offset in [-180.0, -1600.0, 560.0]) {
      await scroll(tester, offset);
      final first = firstVisible(tester);
      expectReadingOrder(tester, paragraph(first), first, 1000);
    }
  });

  Future<int> fling(WidgetTester tester, {bool back = false}) async {
    final scrollable = find.byType(CustomScrollView);
    await tester.fling(scrollable, Offset(0, back ? 440 : -440), 2400);
    await tester.pump(const Duration(milliseconds: 70));
    final list = tester.widget<CustomScrollView>(scrollable);
    expect(list.controller!.position.isScrollingNotifier.value, isTrue);
    return firstVisible(tester);
  }

  testWidgets(
    'popping mid-fling saves what was visible before the transition',
    (tester) async {
      await mount(tester, initial: start, pushed: true);
      await scroll(tester, 500);
      final stopped = saved.single.offset;
      final visible = await fling(tester);
      expect(visible, greaterThan(stopped));
      expect(saved, hasLength(1));
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(EpubReaderScreen), findsNothing);
      expect(saved.last.section, start.section);
      expect(saved.last.offset, visible);
      expect(saved, hasLength(2));
    },
  );

  testWidgets(
    'a resize during a fling cannot move the next chapter past its opening',
    (tester) async {
      await mount(tester, initial: start);
      await fling(tester);
      // Resize before the reader has painted the one-paragraph chapter.
      await tester.tap(find.byTooltip('Next section'));
      await tester.binding.setSurfaceSize(const Size(420, 740));
      await tester.pumpAndSettle();
      expect(find.text('Return').hitTestable(), findsOneWidget);
      expect(find.text('Dawn.').hitTestable(), findsOneWidget);
      expect(saved.single.section, 2);
      expect(saved.single.offset, 0);
    },
  );

  testWidgets(
    'backgrounding a backward fling records the paragraph immediately',
    (tester) async {
      await mount(tester, initial: start);
      final visible = await fling(tester, back: true);
      expect(visible, lessThan(start.offset));
      expect(saved, isEmpty);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      try {
        await tester.pump();
        expect(saved.single.offset, visible);
      } finally {
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
      }
      await tester.pumpAndSettle();
      expect(saved.last.offset, firstVisible(tester));
    },
  );

  testWidgets('leaving cannot create an untouched or cleared position', (
    tester,
  ) async {
    await mount(tester, initial: start, pushed: true);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(saved, isEmpty);

    await mount(tester, initial: start, pushed: true);
    await tap(tester, find.byTooltip('Reading settings'));
    await tap(tester, find.text('Clear saved position'));
    await fling(tester);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(forgotten, 1);
    expect(saved, isEmpty);
  });

  testWidgets('system text scaling keeps the first visible paragraph', (
    tester,
  ) async {
    await mount(tester, initial: start);
    await scroll(tester, 2100);
    final position = firstVisible(tester);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    for (final factor in [1.6, 2.0, 1.0]) {
      tester.platformDispatcher.textScaleFactorTestValue = factor;
      await tester.pumpAndSettle();
      expect(firstVisible(tester), position);
    }
    expect(saved.single.offset, position);
  });

  for (final scale in [true, false]) {
    final change = scale ? 'system text scaling' : 'window resizing';
    testWidgets('mid-fling $change reflows around the painted paragraph', (
      tester,
    ) async {
      await mount(tester, initial: start);
      final position = await fling(tester, back: scale);
      if (scale) {
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        tester.platformDispatcher.textScaleFactorTestValue = 1.6;
      } else {
        await tester.binding.setSurfaceSize(const Size(320, 680));
      }
      await tester.pumpAndSettle();
      expect(firstVisible(tester), position);
      expect(saved.single.offset, position);
    });
  }

  testWidgets(
    'changing text size and width preserves the last visible paragraph',
    (tester) async {
      await mount(tester, initial: start);
      await scroll(tester, 350);
      final position = saved.last.offset;
      await tap(tester, find.byTooltip('Reading settings'));
      await tap(tester, find.text('26'));
      expect(tester.widget<Text>(paragraph(position)).style?.fontSize, 26);
      expect(paragraph(position).hitTestable(), findsOneWidget);
      await tester.binding.setSurfaceSize(const Size(320, 680));
      await tester.pumpAndSettle();
      expect(paragraph(position).hitTestable(), findsOneWidget);
      expect(saved.length, 1);
    },
  );

  testWidgets(
    'short contents reveal the active extra in landscape and large type',
    (tester) async {
      final book = EpubBook(
        title: 'Sea post',
        author: '',
        sections: [
          for (var i = 0; i < 4; i++)
            EpubSection(title: 'Letter $i', paragraphs: ['Note $i']),
        ],
        supplements: const [
          EpubSection(title: 'Map', paragraphs: ['The pier.']),
          EpubSection(title: 'Postscript', paragraphs: ['Thank you.']),
        ],
      );
      for (final compact in [false, true]) {
        await mount(
          tester,
          book: book,
          compact: compact,
          initial: const LocalReadingPosition(section: 5),
        );
        if (compact) {
          tester.view.viewInsets = FakeViewPadding(
            bottom: 110 * tester.view.devicePixelRatio,
          );
          addTearDown(tester.view.resetViewInsets);
        } else {
          await tester.binding.setSurfaceSize(const Size(740, 340));
        }
        await tester.pumpAndSettle();
        await tap(tester, find.byTooltip('Contents'));
        expect(find.byType(NouveauSearchBar), findsNothing);
        final sheet = find.byType(NouveauGlassBottomSheet);
        final current = find.descendant(
          of: sheet,
          matching: find.text('Postscript'),
        );
        expect(current.hitTestable(), findsOneWidget);
        expect(saved, isEmpty);
        await tap(
          tester,
          find.descendant(of: sheet, matching: find.text('Letter 0')),
        );
        expect(saved.single.section, 0);
      }
    },
  );

  testWidgets(
    'a long contents list opens at the active chapter without building its prefix',
    (tester) async {
      await mount(
        tester,
        initial: const LocalReadingPosition(section: 2046),
        book: EpubBook(
          title: 'Tide',
          author: '',
          sections: [
            for (var i = 0; i < 2048; i++)
              EpubSection(title: 'Chapter $i', paragraphs: ['Body $i']),
          ],
        ),
      );
      await tap(tester, find.byTooltip('Contents'));
      expect(find.text('Chapter 0'), findsNothing);
      final built = find.byType(
        NouveauSelectOptionTile<int>,
        skipOffstage: false,
      );
      expect(built.evaluate().length, lessThan(30));
      final active = find.text('Chapter 2046').hitTestable();
      expect(active, findsOneWidget);
      expect(find.text('Chapter 2045').hitTestable(), findsOneWidget);
      expectReadingOrder(tester, active, 2046, 2048);
      final previous = tester.getRect(
        find.ancestor(of: find.text('Chapter 2045'), matching: built),
      );
      await tester.tapAt(previous.bottomCenter - const Offset(0, 1));
      await tester.pumpAndSettle();
      expect(find.text('Body 2045'), findsOneWidget);
      expect(saved.single.section, 2045);
    },
  );

  testWidgets('filter titles locally and reset to the active chapter', (
    tester,
  ) async {
    await mount(
      tester,
      initial: const LocalReadingPosition(section: 1999),
      book: EpubBook(
        title: 'Tide',
        author: '',
        sections: [
          for (var i = 0; i < 2047; i++)
            EpubSection(title: 'Letter $i', paragraphs: ['Body $i']),
        ],
        supplements: const [
          EpubSection(title: 'Night map', paragraphs: ['By the lighthouse.']),
        ],
      ),
    );
    await tap(tester, find.byTooltip('Contents'));
    final field = find.byType(TextField);
    Future<void> search(String query) async {
      await tester.enterText(field, query);
      await tester.pumpAndSettle();
    }

    await search('letter');
    final tiles = find.byType(
      NouveauSelectOptionTile<int>,
      skipOffstage: false,
    );
    expect(tiles.evaluate().length, lessThan(30));
    expectReadingOrder(tester, find.text('Letter 0'), 0, 2047);
    await search('snow');
    expect(find.text('No matching chapters'), findsOneWidget);
    await tap(tester, find.byTooltip('Clear'));
    final active = find.text('Letter 1999').hitTestable();
    expect(active, findsOneWidget);
    expectReadingOrder(tester, active, 1999, 2048);
    await search('  niGHT  ');
    expect(find.text('Extra').hitTestable(), findsOneWidget);
    expect(saved, isEmpty);
    await tap(tester, find.text('Night map'));
    expect(find.text('By the lighthouse.'), findsOneWidget);
    expect(saved.single.section, 2047);
    await tap(tester, find.byTooltip('Contents'));
    expect(tester.widget<TextField>(field).controller!.text, isEmpty);
    expect(find.text('Letter 2046').hitTestable(), findsOneWidget);
  });

  testWidgets('a landscape keyboard keeps both filter and match reachable', (
    tester,
  ) async {
    await mount(
      tester,
      compact: true,
      english: false,
      book: EpubBook(
        title: '潮汐驿站',
        author: '',
        sections: [
          for (var i = 1; i <= 12; i++)
            EpubSection(title: '第$i话', paragraphs: ['信件 $i']),
          const EpubSection(title: '雪夜来客', paragraphs: ['灯塔的雪停了。']),
        ],
      ),
    );
    tester.view.physicalSize =
        const Size(640, 320) * tester.view.devicePixelRatio;
    addTearDown(tester.view.resetPhysicalSize);
    await tester.binding.setSurfaceSize(null);
    await tester.pumpAndSettle();
    await tap(tester, find.byTooltip('目录'));
    final field = find.byType(TextField);
    await tester.tap(field);
    await tester.pumpAndSettle();
    tester.view.viewInsets = FakeViewPadding(
      bottom: 220 * tester.view.devicePixelRatio,
    );
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    expect(tester.testTextInput.isVisible, isTrue);
    expect(field.hitTestable(), findsOneWidget);
    await tester.enterText(field, '雪夜');
    await tester.pumpAndSettle();
    final match = find.text('雪夜来客').hitTestable();
    expect(match, findsOneWidget);
    await tester.tap(match);
    await tester.pumpAndSettle();
    expect(saved.single.section, 12);
    expect(find.text('灯塔的雪停了。'), findsOneWidget);
  });

  testWidgets(
    'keeps only the latest queued paragraph even if the reader closes',
    (tester) async {
      final firstWrite = Completer<bool>();
      await mount(tester, initial: start, save: () => firstWrite.future);
      for (var i = 1; i <= 10; i++) {
        await scroll(tester, i * 92);
      }
      expect(saved, hasLength(1));
      await tester.pumpWidget(const SizedBox());
      firstWrite.complete(true);
      await tester.pumpAndSettle();
      expect(saved, hasLength(2));
      expect(saved.last.section, 1);
      expect(saved.last.offset, inInclusiveRange(868, 875));
    },
  );

  testWidgets(
    'clear waits behind a save, pauses autosave, and can be reversed',
    (tester) async {
      final firstWrite = Completer<bool>();
      await mount(tester, save: () => firstWrite.future);
      await tap(tester, find.byTooltip('Next section'));
      await scroll(tester, 300);
      await scroll(tester, 600);
      expect(saved.length, 1);
      await tap(tester, find.byTooltip('Reading settings'));
      await tap(tester, find.text('Clear saved position'));
      expect(forgotten, 0);
      firstWrite.complete(true);
      await tester.pumpAndSettle();
      expect(forgotten, 1);
      await tap(tester, find.byTooltip('Next section'));
      expect(saved.length, 1);
      await tap(tester, find.byTooltip('Reading settings'));
      await tap(tester, find.text('Remember my position'));
      expect(saved.length, 2);
      expect(saved.last.section, 2);
    },
  );

  testWidgets(
    'failed clearing leaves saving enabled and late writes survive exit',
    (tester) async {
      final pending = Completer<bool>();
      await mount(
        tester,
        initial: start,
        save: () => pending.future,
        forget: () async => false,
      );
      await tap(tester, find.byTooltip('Reading settings'));
      await tap(tester, find.text('Clear saved position'));
      expect(forgotten, 1);
      expect(find.textContaining('Could not update'), findsOneWidget);
      await tap(tester, find.byTooltip('Next section'));
      expect(saved.single.section, 2);
      await tester.pumpWidget(const SizedBox());
      pending.complete(false);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'large text settings and contents remain accessible on a small screen',
    (tester) async {
      await mount(
        tester,
        compact: true,
        english: false,
        initial: const LocalReadingPosition(section: 99, offset: 10000),
      );
      expect(find.text('1 / 3'), findsOneWidget);
      await tap(tester, find.byTooltip('目录'));
      await tap(tester, find.text('Crossing'));
      expect(find.text('2 / 3'), findsOneWidget);
      await tap(tester, find.byTooltip('阅读设置'));
      expect(find.textContaining('纯文字'), findsOneWidget);
      await tap(tester, find.text('清除本机阅读位置'));
      expect(forgotten, 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'unknown labels fall back to a section number, and a failed write never blocks reading',
    (tester) async {
      await mount(
        tester,
        compact: true,
        save: () => Future.error(StateError('private path')),
        book: const EpubBook(
          title: '',
          author: '',
          sections: [
            EpubSection(title: '', paragraphs: ['Text.']),
            EpubSection(title: '', paragraphs: ['End.']),
          ],
        ),
      );
      expect(find.text('Local EPUB'), findsOneWidget);
      expect(find.text('Section 1'), findsOneWidget);
      await tap(tester, find.byTooltip('Next section'));
      expect(find.text('Section 2'), findsOneWidget);
      expect(find.textContaining('Could not update'), findsOneWidget);
      expect(find.textContaining('private path'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
