import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shiori/data/reading/epub_book.dart';
import 'package:shiori/data/reading/local_reading_session.dart';
import 'package:shiori/ui/reading/epub_reader_screen.dart';
import 'package:shiori_ui/shiori_ui.dart';

void main() {
  final book = EpubBook(
    title: 'Night Ferry',
    author: '',
    sections: [
      for (var i = 0; i < 32; i++)
        EpubSection(
          title: 'Chapter $i',
          paragraphs: [for (var j = 0; j < 160; j++) 'Paragraph $j'],
        ),
    ],
  );
  late List<LocalReadingPosition> saved;
  setUp(() => saved = []);

  EpubReaderScreen readerAt(int section) => EpubReaderScreen(
    book: book,
    session: LocalReadingSession(
      initial: LocalReadingPosition(section: section, offset: 62),
      save: (position) async {
        saved.add(position);
        return true;
      },
      forget: () async => true,
    ),
  );

  Future<void> mount(WidgetTester tester, Widget home) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildNouveauTheme(BotanicalPalette.coralRose, Brightness.light),
        home: home,
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await tester.pumpAndSettle();
  }

  ScrollPosition position(WidgetTester tester) {
    final view = find
        .byWidgetPredicate(
          (widget) => widget is CustomScrollView && widget.center != null,
        )
        .last;
    return tester.widget<CustomScrollView>(view).controller!.position;
  }

  testWidgets('page keys follow the reader and its nested contents', (
    tester,
  ) async {
    await mount(tester, readerAt(8));
    final body = position(tester);
    await press(tester, LogicalKeyboardKey.pageDown);
    expect(saved.single.offset, greaterThan(62));
    await press(tester, LogicalKeyboardKey.pageUp);
    expect(saved.last.offset, 62);
    expect(body.pixels, closeTo(0, .01));

    await tester.tap(find.byTooltip('Contents'));
    await tester.pumpAndSettle();
    await press(tester, LogicalKeyboardKey.pageDown);
    expect(position(tester).pixels, greaterThan(0));
    await tester.enterText(find.byType(TextField), 'Chapter');
    await tester.pumpAndSettle();
    expect(
      tester.widget<EditableText>(find.byType(EditableText)).focusNode.hasFocus,
      isTrue,
    );
    await press(tester, LogicalKeyboardKey.pageDown);
    expect(body.pixels, closeTo(0, .01));
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Reading settings'));
    await tester.pumpAndSettle();
    await press(tester, LogicalKeyboardKey.pageDown);
    expect(body.pixels, closeTo(0, .01));
    expect(saved, hasLength(2));
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await press(tester, LogicalKeyboardKey.pageDown);
    expect(body.pixels, greaterThan(0));
  });

  testWidgets('changing chapters by keyboard leaves a sibling list alone', (
    tester,
  ) async {
    final shelf = ScrollController(initialScrollOffset: 140);
    addTearDown(shelf.dispose);
    await mount(
      tester,
      PrimaryScrollController(
        controller: shelf,
        child: Row(
          children: [
            Expanded(
              child: ListView.builder(
                controller: shelf,
                itemCount: 100,
                itemExtent: 56,
                itemBuilder: (_, i) => Text('Book $i'),
              ),
            ),
            Expanded(child: readerAt(8)),
          ],
        ),
      ),
    );
    await press(tester, LogicalKeyboardKey.pageDown);
    expect(position(tester).pixels, greaterThan(0));
    Focus.of(
      tester.element(find.byIcon(Icons.chevron_right_rounded)),
    ).requestFocus();
    await tester.pumpAndSettle();
    await press(tester, LogicalKeyboardKey.enter);
    expect(saved.last.section, 9);
    expect(position(tester).pixels, 0);
    await press(tester, LogicalKeyboardKey.pageDown);
    expect(saved.last.offset, greaterThan(0));
    expect(shelf.offset, 140);
  });

  testWidgets(
    'page keys work after switching windows on the way to the last chapter',
    (tester) async {
      final last = book.sections.length - 1;
      await mount(tester, readerAt(last - 2));
      final next = Focus.of(
        tester.element(find.byIcon(Icons.chevron_right_rounded)),
      );
      // Traverse the other controls so the scope has a real focus history.
      for (var i = 0; i < 6 && !next.hasFocus; i++) {
        await press(tester, LogicalKeyboardKey.tab);
      }
      expect(next.hasFocus, isTrue);
      await press(tester, LogicalKeyboardKey.enter);
      expect(saved.single.section, last - 1);
      expect(next.hasFocus, isTrue);

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      try {
        await tester.pumpAndSettle();
      } finally {
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
      }
      await tester.pumpAndSettle();
      expect(saved.last.section, last);
      expect(saved.last.offset, 0);
      await press(tester, LogicalKeyboardKey.pageDown);
      expect(saved.last.offset, greaterThan(0));
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );
}
