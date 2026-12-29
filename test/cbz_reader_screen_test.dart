import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart' show PointerScrollEvent;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/data/reading/cbz_book.dart';
import 'package:shiori/data/reading/local_book_picker.dart';
import 'package:shiori/data/reading/local_reading_session.dart';
import 'package:shiori/data/reading/local_reading_store.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/ui/reading/cbz_reader_screen.dart';
import 'package:shiori/ui/widgets/shiori_toast.dart';
import 'package:shiori_ui/shiori_ui.dart';

ui.Image _image({int width = 100, int height = 150}) {
  final recorder = ui.PictureRecorder();
  Canvas(recorder).drawColor(Colors.amber, BlendMode.src);
  final picture = recorder.endRecording();
  final image = picture.toImageSync(width, height);
  picture.dispose();
  return image;
}

class _Book implements CbzBook {
  int count = 5;
  bool closed = false;
  void Function()? onClose;
  CbzFailure? failure;
  final requested = <int>[];
  final images = <ui.Image>[];
  final pending = <int, Completer<ui.Image>>{};
  final damaged = <int>{};

  @override
  late final LocalBookFingerprint fingerprint;

  @override
  Future<int> open(Uint8List bytes) async {
    if (failure != null) throw failure!;
    return count;
  }

  @override
  Future<ui.Image> page(int index) async {
    requested.add(index);
    if (damaged.contains(index)) throw CbzFailure.damagedPage;
    final image = await pending[index]?.future ?? _image();
    images.add(image);
    return image;
  }

  @override
  void close() {
    closed = true;
    onClose?.call();
  }
}

class _IndexingBook extends _Book {
  final indexing = Completer<int>.sync();

  @override
  Future<int> open(Uint8List bytes) => indexing.future;

  @override
  void close() {
    super.close();
    if (!indexing.isCompleted) indexing.completeError(CbzFailure.closed);
  }
}

class _Harness {
  final book = _Book();
  final writes = <int?>[];
  final offsets = <int>[];
  final nav = GlobalKey<NavigatorState>();
  Future<bool> Function()? save;
  Future<bool> Function()? forget;

  Future<void> show(
    WidgetTester tester, {
    int? initial,
    int offset = 0,
    Size size = const Size(320, 640),
    double scale = 1,
    AppLanguage language = AppLanguage.en,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: nav,
        theme: buildNouveauTheme(BotanicalPalette.celadon, Brightness.light),
        locale: language.locale,
        supportedLocales: AppLanguage.supportedLocales,
        localizationsDelegates: AppLanguage.localizationsDelegates,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: const Scaffold(),
      ),
    );
    final screen = CbzReaderScreen(
      bytes: Uint8List(1),
      createBook: () => book,
      session: LocalReadingSession(
        initial: initial == null
            ? null
            : LocalReadingPosition(section: initial, offset: offset),
        save: (position) async {
          writes.add(position.section);
          offsets.add(position.offset);
          return await save?.call() ?? true;
        },
        forget: () async {
          writes.add(null);
          return await forget?.call() ?? true;
        },
      ),
    );
    unawaited(
      nav.currentState!.push<void>(MaterialPageRoute(builder: (_) => screen)),
    );
    await tester.pumpAndSettle();
  }
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Future<void> _key(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(key);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('closing an in-flight index can cancel synchronously', (
    tester,
  ) async {
    final app = _Harness();
    await app.show(tester);
    final book = _IndexingBook();
    final screen = CbzReaderScreen(bytes: Uint8List(1), createBook: () => book);
    unawaited(
      app.nav.currentState!.push<void>(
        MaterialPageRoute(builder: (_) => screen),
      ),
    );
    await tester.pump();
    await tester.pumpWidget(const SizedBox.shrink());
    expect(book.closed, isTrue);
    expect(book.requested, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'an index arriving during exit cannot replace the active session',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final app = _Harness();
      await app.show(tester);
      final bytes = Uint8List.fromList([1, 2, 3]);
      final book = _IndexingBook()..fingerprint = LocalBookFingerprint(bytes);
      final previous = await LocalReadingStore.instance.openIdentified(
        LocalBookFormat.cbz,
        book.fingerprint,
        active: () => true,
      );
      final screen = CbzReaderScreen(bytes: bytes, createBook: () => book);
      unawaited(
        app.nav.currentState!.push<void>(
          MaterialPageRoute(builder: (_) => screen),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      app.nav.currentState!.pop();
      book.indexing.complete(2);
      await tester.pump();
      expect(book.closed, isFalse);
      await tester.pumpAndSettle();
      expect(book.closed, isTrue);
      expect(book.requested, isEmpty);
      expect(await previous!.forget(), isTrue);
    },
  );

  testWidgets('a remounted screen opens the current reading session', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final app = _Harness();
    await app.show(tester);
    final bytes = Uint8List.fromList([4, 5, 6]);
    final fingerprint = LocalBookFingerprint(bytes);
    late _Book book;
    final screen = CbzReaderScreen(
      bytes: bytes,
      createBook: () => book = _Book()..fingerprint = fingerprint,
    );
    for (final page in [1, 3]) {
      final previous = await LocalReadingStore.instance.openIdentified(
        LocalBookFormat.cbz,
        fingerprint,
        active: () => true,
      );
      expect(await previous!.save(LocalReadingPosition(section: page)), isTrue);
      unawaited(
        app.nav.currentState!.push<void>(
          MaterialPageRoute(builder: (_) => screen),
        ),
      );
      await tester.pumpAndSettle();
      expect(book.requested, [page]);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(book.closed, isTrue);
    }
  });

  testWidgets(
    'resumes a displayed page and releases old images on navigation',
    (tester) async {
      final app = _Harness();
      await app.show(tester, size: const Size(1200, 760), initial: 1);
      expect(app.writes, [1]);
      expect(find.text('2 / 5'), findsOneWidget);
      expect(find.bySemanticsLabel('Page 2 of 5'), findsWidgets);
      expect(app.book.images.single.debugDisposed, isFalse);
      await _key(tester, LogicalKeyboardKey.pageDown);
      expect(app.book.images.first.debugDisposed, isTrue);
      await _key(tester, LogicalKeyboardKey.end);
      await _key(tester, LogicalKeyboardKey.arrowRight);
      await _key(tester, LogicalKeyboardKey.home);
      await _key(tester, LogicalKeyboardKey.pageUp);
      expect(app.writes, [1, 2, 4, 0]);
      await _tap(tester, find.byType(BackButton));
      expect(app.book.closed, isTrue);
      expect(app.book.images.every((image) => image.debugDisposed), isTrue);
    },
  );

  testWidgets('an invalid saved index and an unreadable page can be skipped', (
    tester,
  ) async {
    final app = _Harness();
    app.book.damaged.add(1);
    await app.show(tester, initial: 100, scale: 1.5, language: AppLanguage.zh);
    await _tap(tester, find.byTooltip('下一页'));
    expect(find.textContaining('损坏'), findsOneWidget);
    expect(app.writes, [0]);
    await _tap(tester, find.byTooltip('下一页'));
    expect(find.text('3 / 5'), findsOneWidget);
    expect(app.writes, [0, 2]);
  });

  testWidgets('fast turns discard stale pages and a late frame after exit', (
    tester,
  ) async {
    final app = _Harness();
    final first = app.book.pending[1] = Completer<ui.Image>();
    final last = app.book.pending[4] = Completer<ui.Image>();
    await app.show(tester);
    for (var i = 0; i < 3; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
    }
    expect(app.book.requested, [0, 1]);
    final stale = _image();
    first.complete(stale);
    await tester.pumpAndSettle();
    expect(stale.debugDisposed, isTrue);
    expect(app.book.requested, [0, 1, 3]);
    expect(app.writes, [0, 3]);

    await tester.sendKeyEvent(LogicalKeyboardKey.end);
    await tester.pump();
    expect(app.book.requested.last, 4);
    app.nav.currentState!.pop();
    await tester.pumpAndSettle();
    final other = _Harness();
    await other.show(tester, initial: 2);
    final late = _image();
    last.complete(late);
    await tester.pumpAndSettle();
    expect(late.debugDisposed, isTrue);
    expect(app.book.closed, isTrue);
    expect(app.writes, [0, 3]);
    expect(other.writes, [2]);
    expect(find.text('3 / 5'), findsOneWidget);
  });

  testWidgets('clearing follows the in-flight save and pauses until resumed', (
    tester,
  ) async {
    final firstSave = Completer<bool>();
    final app = _Harness()..save = () => firstSave.future;
    await app.show(tester, scale: 1.8, size: const Size(320, 480));
    await _key(tester, LogicalKeyboardKey.arrowRight);
    await _tap(tester, find.byTooltip('Reader settings'));
    await _tap(tester, find.text('Clear position and pause saving'));
    expect(app.writes, [0]);
    firstSave.complete(true);
    await tester.pumpAndSettle();
    expect(app.writes, [0, null]);
    expect(find.textContaining('Position cleared'), findsOneWidget);
    expect(find.byType(ShioriToast), findsOneWidget);
    await _key(tester, LogicalKeyboardKey.arrowRight);
    expect(app.writes, [0, null]);
    await _tap(tester, find.byTooltip('Reader settings'));
    await _tap(tester, find.text('Resume saving'));
    expect(app.writes, [0, null, 2]);
    expect(find.textContaining('Position cleared'), findsNothing);
  });

  testWidgets('closing the reader still honors a pending clear', (
    tester,
  ) async {
    final firstSave = Completer<bool>();
    final app = _Harness()..save = () => firstSave.future;
    await app.show(tester, language: AppLanguage.zh);
    await _tap(tester, find.byTooltip('阅读设置'));
    await _tap(tester, find.text('清除位置并暂停记录'));
    await _tap(tester, find.byType(BackButton));
    expect(app.book.closed, isTrue);
    expect(app.writes, [0]);
    firstSave.complete(true);
    await tester.pumpAndSettle();
    expect(app.writes, [0, null]);
    expect(find.byType(ShioriToast), findsNothing);
  });

  testWidgets('storage failures leave the reader usable and redact details', (
    tester,
  ) async {
    final app = _Harness();
    app.save = () async => throw Exception('private filename');
    app.forget = () async => false;
    await app.show(tester);
    expect(find.textContaining('Could not save'), findsOneWidget);
    expect(find.textContaining('private'), findsNothing);
    await _key(tester, LogicalKeyboardKey.arrowRight);
    await _tap(tester, find.byTooltip('Reader settings'));
    await _tap(tester, find.text('Clear position and pause saving'));
    expect(find.textContaining('Could not clear'), findsOneWidget);
    expect(app.writes, [0, 1, null]);
  });

  testWidgets('swipes respect direction and never advance while zoomed', (
    tester,
  ) async {
    final app = _Harness();
    await app.show(tester);
    final canvas = find.byType(InteractiveViewer);
    expect(tester.getSize(canvas).height, greaterThan(500));
    expect(
      tester.getSize(find.byType(Slider)).height,
      lessThanOrEqualTo(kToolbarHeight),
    );
    Future<void> swipe(double dx) async {
      await tester.drag(canvas, Offset(dx, 0));
      await tester.pumpAndSettle();
    }

    await swipe(-120);
    expect(find.text('2 / 5'), findsOneWidget);
    await _tap(tester, find.byTooltip('Zoom in'));
    await swipe(-120);
    expect(find.text('2 / 5'), findsOneWidget);
    await _tap(tester, find.byTooltip('Reset zoom'));
    await _tap(tester, find.byTooltip('Reader settings'));
    await _tap(tester, find.text('Right to left'));
    expect(tester.getCenter(find.byTooltip('Next page')).dx, lessThan(160));
    await swipe(120);
    await _key(tester, LogicalKeyboardKey.arrowLeft);
    expect(app.writes, [0, 1, 2, 3]);
  });

  testWidgets('double tap zooms around the touch and a new page resets zoom', (
    tester,
  ) async {
    final app = _Harness();
    await app.show(tester);
    final canvas = find.byType(InteractiveViewer);
    final touch = tester.getTopLeft(canvas) + const Offset(80, 120);
    await tester.tapAt(touch);
    await tester.pump(const Duration(milliseconds: 90));
    await tester.tapAt(touch);
    await tester.pumpAndSettle();
    expect(find.byTooltip('Reset zoom'), findsOneWidget);
    final controller = tester
        .widget<InteractiveViewer>(canvas)
        .transformationController!;
    expect(controller.toScene(const Offset(80, 120)), const Offset(80, 120));
    await _key(tester, LogicalKeyboardKey.arrowRight);
    expect(find.byTooltip('Zoom in'), findsOneWidget);
    expect(controller.value.isIdentity(), isTrue);
  });

  testWidgets(
    'fit width scrolls tall pages without zooming or decoding again',
    (tester) async {
      final app = _Harness();
      for (final index in [0, 1]) {
        app.book.pending[index] = Completer<ui.Image>()
          ..complete(_image(width: 256, height: 4096));
      }
      await app.show(tester);
      final viewer = find.byType(InteractiveViewer);
      final raw = find.byType(RawImage);
      final bounds = tester.getSize(viewer);
      expect(tester.getSize(raw), bounds);
      final image = tester.widget<RawImage>(raw).image;
      await _tap(tester, find.byTooltip('Reader settings'));
      await _tap(tester, find.text('Fit width'));
      final controller = tester
          .widget<InteractiveViewer>(viewer)
          .transformationController!;
      expect(tester.getSize(raw), Size(bounds.width, bounds.width * 16));
      expect(tester.widget<RawImage>(raw).image, same(image));
      expect(app.book.requested, [0]);
      expect(app.writes, [0]);
      Future<void> wheel(double by) async {
        await tester.sendEventToBinding(
          PointerScrollEvent(
            kind: ui.PointerDeviceKind.mouse,
            position: tester.getCenter(viewer),
            scrollDelta: Offset(0, by),
          ),
        );
        await tester.pumpAndSettle();
      }

      await wheel(280);
      expect(controller.value.getTranslation().y, -280);
      expect(controller.value.getMaxScaleOnAxis(), 1);
      await wheel(6000);
      expect(
        controller.value.getTranslation().y,
        bounds.height - bounds.width * 16,
      );
      await tester.tap(viewer);
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      expect(find.byType(AppBar), findsNothing);
      expect(
        controller.value.getTranslation().y,
        tester.getSize(viewer).height - bounds.width * 16,
      );
      await tester.tap(viewer);
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      await wheel(-6000);
      expect(controller.value.isIdentity(), isTrue);
      tester.semantics.scrollUp();
      await tester.pumpAndSettle();
      expect(controller.value.getTranslation().y, -bounds.height * .8);
      tester.semantics.scrollDown();
      await tester.pumpAndSettle();
      expect(controller.value.isIdentity(), isTrue);
      await _key(tester, LogicalKeyboardKey.arrowDown);
      expect(controller.value.getTranslation().y, -bounds.height * .8);
      final center = bounds.center(Offset.zero);
      final panel = controller.toScene(center);
      await _tap(tester, find.byTooltip('Zoom in'));
      expect(controller.value.getMaxScaleOnAxis(), 2);
      expect(controller.toScene(center).dy, closeTo(panel.dy, .001));
      await wheel(100);
      expect(controller.value.getMaxScaleOnAxis(), 2);
      expect(controller.toScene(center).dy, closeTo(panel.dy + 50, .001));
      await _tap(tester, find.byTooltip('Reset zoom'));
      expect(controller.toScene(center).dy, closeTo(panel.dy + 50, .001));

      await _tap(tester, find.byTooltip('Next page'));
      expect(controller.value.isIdentity(), isTrue);
      expect(tester.getSize(raw).height, bounds.width * 16);
      await wheel(140);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await wheel(-100);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      expect(controller.value.getMaxScaleOnAxis(), greaterThan(1));
      await _tap(tester, find.byTooltip('Reader settings'));
      await _tap(tester, find.text('Fit page'));
      expect(controller.value.isIdentity(), isTrue);
      expect(tester.getSize(raw), bounds);
      expect(app.book.requested, [0, 1]);
      expect(app.writes, [0, 1]);
    },
  );

  testWidgets(
    'fit width keeps a strip in view through vertical drag and resize',
    (tester) async {
      final app = _Harness();
      app.book.pending[0] = Completer<ui.Image>()
        ..complete(_image(width: 100, height: 500));
      await app.show(
        tester,
        size: const Size(320, 480),
        scale: 1.8,
        language: AppLanguage.zh,
      );
      final viewer = find.byType(InteractiveViewer);
      await _tap(tester, find.byTooltip('阅读设置'));
      await _tap(tester, find.text('适合宽度'));
      final controller = tester
          .widget<InteractiveViewer>(viewer)
          .transformationController!;
      await tester.drag(viewer, const Offset(-20, -152));
      await tester.pumpAndSettle();
      final y = controller.value.getTranslation().y;
      expect(y, lessThan(0));
      expect(app.book.requested, [0]);
      tester.view.physicalSize = const Size(640, 320);
      await tester.pumpAndSettle();
      expect(controller.value.getTranslation().y, closeTo(y * 2, .01));

      await _key(tester, LogicalKeyboardKey.arrowUp);
      expect(controller.value.getTranslation().y, greaterThan(y * 2));
      await _tap(tester, find.byTooltip('阅读设置'));
      await _tap(tester, find.text('从右向左翻页'));
      await tester.drag(viewer, const Offset(120, 0));
      await tester.pumpAndSettle();
      expect(app.book.requested, [0, 1]);
      expect(controller.value.isIdentity(), isTrue);
    },
  );

  _Harness strip() {
    final app = _Harness();
    app.book.pending[0] = Completer<ui.Image>()
      ..complete(_image(width: 100, height: 500));
    return app;
  }

  double top(WidgetTester t) => t
      .widget<InteractiveViewer>(find.byType(InteractiveViewer))
      .transformationController!
      .toScene(Offset.zero)
      .dy;

  const portrait = Size(320, 640);
  const landscape = Size(640, 320);
  Future<void> resize(WidgetTester t, Size size) async {
    t.view.physicalSize = size;
    await t.pumpAndSettle();
  }

  testWidgets('a page that temporarily fits keeps its saved landscape panel', (
    tester,
  ) async {
    final app = _Harness();
    await app.show(tester, initial: 0, offset: 600000, size: portrait);
    expect(top(tester), 0);
    await resize(tester, landscape);
    expect(top(tester), closeTo(640 * 1.5 * .6, .01));

    // Both choices have an identity transform while the whole page fits.
    await resize(tester, portrait);
    for (final choice in ['Fit page', 'Fit width']) {
      await _tap(tester, find.byTooltip('Reader settings'));
      await _tap(tester, find.text(choice));
    }
    await resize(tester, landscape);
    expect(top(tester), 0);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(app.offsets, [600000, 0]);
  });

  testWidgets('a clamped strip returns to the same panel until the user pans', (
    tester,
  ) async {
    final app = strip();
    await app.show(tester, initial: 0, offset: 920000, size: landscape);
    final panel = top(tester);
    await resize(tester, portrait);
    final edge = top(tester);
    expect(edge, lessThan(panel / 2));
    try {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
    } finally {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    }
    expect(app.offsets, [920000]);
    await resize(tester, landscape);
    expect(top(tester), closeTo(panel, .01));

    await resize(tester, portrait);
    await _key(tester, LogicalKeyboardKey.arrowUp);
    expect(top(tester), lessThan(edge));
    await _key(tester, LogicalKeyboardKey.arrowDown);
    expect(top(tester), closeTo(edge, .01));
    await resize(tester, landscape);
    expect(top(tester), closeTo(edge * 2, .01));
    expect(app.book.requested, [0]);
  });

  testWidgets('a new page never inherits a clamped position', (tester) async {
    final app = _Harness();
    await app.show(tester, initial: 0, offset: 600000, size: portrait);
    await _key(tester, LogicalKeyboardKey.pageDown);
    await resize(tester, landscape);
    expect(top(tester), 0);
    expect(app.writes, [0, 1]);
    expect(app.offsets, [600000, 0]);
  });

  testWidgets(
    'a reopened strip starts at the same panel across viewport sizes',
    (tester) async {
      final app = strip();
      await app.show(tester);
      await _tap(tester, find.byTooltip('Reader settings'));
      await _tap(tester, find.text('Fit width'));
      await _key(tester, LogicalKeyboardKey.arrowDown);
      await _key(tester, LogicalKeyboardKey.arrowDown);
      final before = top(tester);
      expect(before, greaterThan(500));
      expect(app.writes, [0]);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(app.offsets.last, greaterThan(0));

      final next = strip();
      await next.show(
        tester,
        initial: 0,
        offset: app.offsets.last,
        size: const Size(640, 320),
      );
      expect(top(tester), closeTo(before * 2, .01));
      expect(next.book.requested, [0]);
      expect(next.offsets.single, app.offsets.last);
      await _tap(tester, find.byTooltip('Next page'));
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(next.writes, [0, 1]);
      expect(next.offsets.last, 0);
    },
  );

  testWidgets('snapshot a strip once on interruption and honor fit page', (
    tester,
  ) async {
    final app = strip();
    await app.show(tester);
    await _tap(tester, find.byTooltip('Reader settings'));
    await _tap(tester, find.text('Fit width'));
    await _key(tester, LogicalKeyboardKey.arrowDown);
    final before = top(tester);
    await _tap(tester, find.byTooltip('Zoom in'));
    final shifted = top(tester);
    expect(shifted, greaterThan(before));
    try {
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
        await tester.pump();
      }
    } finally {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    }
    expect(app.writes, [0, 0]);
    final offset = app.offsets.last;
    expect(offset, greaterThan(0));
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(app.writes, [0, 0]);

    final next = strip();
    await next.show(tester, initial: 0, offset: offset);
    expect(top(tester), closeTo(shifted, .01));
    expect(find.byTooltip('Zoom in'), findsOneWidget);
    await _tap(tester, find.byTooltip('Reader settings'));
    await _tap(tester, find.text('Fit page'));
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(next.offsets, [offset, 0]);
  });

  testWidgets('an unreadable next page keeps the last panel on exit', (
    tester,
  ) async {
    final app = strip();
    app.book.damaged.addAll([1, 2]);
    await app.show(tester, initial: 0, offset: 100000);
    await _key(tester, LogicalKeyboardKey.arrowDown);
    final panel = top(tester) / tester.getSize(find.byType(RawImage)).height;
    await _key(tester, LogicalKeyboardKey.pageDown);
    await _key(tester, LogicalKeyboardKey.pageDown);
    expect(app.writes, [0]);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(app.writes, [0, 0]);
    expect(app.offsets.last, (panel * 1000000).round());
  });

  testWidgets(
    'returning from a failed turn restores the last displayed strip',
    (tester) async {
      final app = strip();
      app.book.damaged.add(1);
      await app.show(tester, initial: 0, offset: 100000);
      await _key(tester, LogicalKeyboardKey.arrowDown);
      final panel = top(tester);
      await _key(tester, LogicalKeyboardKey.pageDown);
      expect(app.book.images.single.debugDisposed, isTrue);
      app.book.pending[0] = Completer<ui.Image>()
        ..complete(_image(width: 100, height: 500));
      await _key(tester, LogicalKeyboardKey.pageUp);
      expect(top(tester), closeTo(panel, .01));
      await _key(tester, LogicalKeyboardKey.arrowDown);
      await _key(tester, LogicalKeyboardKey.pageDown);
      await _key(tester, LogicalKeyboardKey.pageDown);
      expect(app.writes, [0, 0, 2]);
      expect(app.offsets.last, 0);
    },
  );

  testWidgets('closing during decode can synchronously cancel the worker', (
    tester,
  ) async {
    final app = strip();
    final pending = app.book.pending[1] = Completer<ui.Image>.sync();
    app.book.onClose = () => pending.completeError(CbzFailure.closed);
    await app.show(tester, initial: 0, offset: 100000);
    await _key(tester, LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(app.writes, [0, 0]);
    expect(app.offsets.last, greaterThan(100000));
    expect(app.book.closed, isTrue);
  });

  testWidgets('clearing on an error never revives a previous panel', (
    tester,
  ) async {
    final app = strip();
    app.book.damaged.add(1);
    await app.show(tester, initial: 0, offset: 100000);
    await _key(tester, LogicalKeyboardKey.arrowDown);
    await _key(tester, LogicalKeyboardKey.pageDown);
    await _tap(tester, find.byTooltip('Reader settings'));
    await _tap(tester, find.text('Clear position and pause saving'));
    await _tap(tester, find.byTooltip('Reader settings'));
    await _tap(tester, find.text('Resume saving'));
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(app.writes, [0, null]);
  });

  testWidgets('an interrupted turn saves once and still respects fit page', (
    tester,
  ) async {
    final app = strip();
    app.book.damaged.add(1);
    await app.show(tester, initial: 0, offset: 100000);
    await _key(tester, LogicalKeyboardKey.arrowDown);
    await _key(tester, LogicalKeyboardKey.pageDown);
    try {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
    } finally {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    }
    expect(app.writes, [0, 0]);
    expect(app.offsets.last, greaterThan(100000));
    await _tap(tester, find.byTooltip('Reader settings'));
    await _tap(tester, find.text('Fit page'));
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(app.writes, [0, 0, 0]);
    expect(app.offsets.last, 0);
  });

  testWidgets('invalid strip positions and paused saves stay out of history', (
    tester,
  ) async {
    final app = strip();
    await app.show(tester, initial: 0, offset: 0x7fffffff);
    expect(
      tester.getSize(find.byType(RawImage)),
      tester.getSize(find.byType(InteractiveViewer)),
    );
    expect(app.offsets, [0]);
    await _tap(tester, find.byTooltip('Reader settings'));
    await _tap(tester, find.text('Fit width'));
    await _key(tester, LogicalKeyboardKey.arrowDown);
    await _tap(tester, find.byTooltip('Reader settings'));
    await _tap(tester, find.text('Clear position and pause saving'));
    await _key(tester, LogicalKeyboardKey.arrowDown);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(app.writes, [0, null]);
  });

  testWidgets(
    'explicitly resuming saves the new strip panel behind a slow write',
    (tester) async {
      final app = strip();
      await app.show(tester, initial: 0, offset: 999999);
      final viewer = find.byType(InteractiveViewer);
      final height = tester.getSize(find.byType(RawImage)).height;
      expect(top(tester), closeTo(height - tester.getSize(viewer).height, .01));
      await _tap(tester, find.byTooltip('Reader settings'));
      await _tap(tester, find.text('Clear position and pause saving'));
      await _key(tester, LogicalKeyboardKey.arrowUp);
      final slow = Completer<bool>();
      app.save = () => slow.future;
      await _tap(tester, find.byTooltip('Reader settings'));
      await _tap(tester, find.text('Resume saving'));
      final resumed = app.offsets.last;
      expect(resumed, greaterThan(0));
      expect(resumed, lessThan(999999));
      await _key(tester, LogicalKeyboardKey.arrowUp);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(app.writes, [0, null, 0]);
      slow.complete(true);
      await tester.pumpAndSettle();
      expect(app.writes, [0, null, 0, 0]);
      expect(app.offsets.last, lessThan(resumed));
      expect(app.offsets.last, greaterThan(0));
    },
  );

  testWidgets('slider previews without decoding until released', (
    tester,
  ) async {
    final app = _Harness();
    await app.show(tester);
    final slider = tester.getRect(find.byType(Slider));
    final gesture = await tester.startGesture(
      slider.centerLeft + const Offset(24, 0),
    );
    await gesture.moveTo(slider.center);
    await tester.pump();
    expect(app.book.requested, [0]);
    await gesture.moveTo(slider.centerRight - const Offset(24, 0));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(app.book.requested, [0, 4]);
    expect(app.writes, [0, 4]);
  });

  testWidgets('a tap hides and restores controls on a single page', (
    tester,
  ) async {
    final app = _Harness();
    app.book.count = 1;
    await app.show(tester);
    expect(find.byType(Slider), findsNothing);
    final canvas = find.byType(InteractiveViewer);
    for (final visible in [false, true]) {
      await tester.tap(canvas);
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      expect(find.byType(AppBar), visible ? findsOneWidget : findsNothing);
    }
    expect(app.writes, [0]);
  });

  testWidgets('an unreadable archive displays a local error without progress', (
    tester,
  ) async {
    final app = _Harness();
    app.book.failure = CbzFailure.encrypted;
    await app.show(tester, scale: 1.8, size: const Size(320, 400));
    expect(find.textContaining('Encrypted'), findsOneWidget);
    expect(find.byType(Slider), findsNothing);
    expect(app.writes, isEmpty);
    await _tap(tester, find.byType(BackButton));
    expect(app.book.closed, isTrue);
  });
}
