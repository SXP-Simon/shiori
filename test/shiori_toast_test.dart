import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shiori/ui/widgets/shiori_toast.dart';
import 'package:shiori_ui/shiori_ui.dart';

final surface = find.byKey(const ValueKey('shiori-toast-surface'));

Future<BuildContext> _open(
  WidgetTester t, {
  Size size = const Size(390, 844),
  Brightness brightness = Brightness.dark,
  BotanicalPalette palette = BotanicalPalette.coralRose,
  double scale = 1,
  double keyboard = 0,
  bool reduced = false,
  bool accessible = false,
  VoidCallback? onTap,
}) async {
  t.view
    ..devicePixelRatio = 1
    ..physicalSize = size;
  addTearDown(t.view.reset);
  late BuildContext context;
  await t.pumpWidget(
    MaterialApp(
      theme: buildNouveauTheme(palette, brightness),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          viewPadding: const EdgeInsets.only(top: 27, bottom: 16),
          viewInsets: EdgeInsets.only(bottom: keyboard),
          textScaler: TextScaler.linear(scale),
          disableAnimations: reduced,
          accessibleNavigation: accessible,
        ),
        child: child!,
      ),
      home: Scaffold(
        body: Builder(
          builder: (ctx) {
            context = ctx;
            return GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onTap,
              child: const SizedBox.expand(),
            );
          },
        ),
      ),
    ),
  );
  return context;
}

Future<void> _shown(WidgetTester t) async {
  await t.pump();
  await t.pump(const Duration(milliseconds: 210));
  expect(surface, findsOneWidget);
  expect(t.takeException(), isNull);
}

void main() {
  for (final brightness in Brightness.values) {
    testWidgets(
      '$brightness uses a tonal, legible surface across all botanical palettes',
      (t) async {
        for (final palette in BotanicalPalette.values) {
          final context = await _open(
            t,
            palette: palette,
            brightness: brightness,
          );
          await t.pumpAndSettle();
          showSuccessToast(context, '已加入书签匣');
          await _shown(t);
          final card = t.widget<Container>(surface);
          final fill = (card.decoration as BoxDecoration).color!;
          final ink = t.widget<Text>(find.text('已加入书签匣')).style!.color!;
          final light = brightness == Brightness.light;
          final fallback = shioriSnackBarTheme(Theme.of(context));
          expect(fallback.backgroundColor, fill);
          expect(fallback.contentTextStyle?.color, ink);
          expect(ThemeData.estimateBrightnessForColor(fill), brightness);
          final a = fill.computeLuminance() + .05;
          final b = ink.computeLuminance() + .05;
          expect(light ? a / b : b / a, greaterThanOrEqualTo(4.5));
          final area = t.getRect(surface);
          expect(area.width, lessThan(320));
          expect(area.height, inInclusiveRange(48, 60));
          expect(area.bottom, lessThanOrEqualTo(844 - 92 - 16));
          expect(find.byIcon(Icons.check_rounded), findsOneWidget);
          expect(
            find.descendant(
              of: find.byType(ShioriToast),
              matching: find.byWidgetPredicate(
                (w) => w is Semantics && w.properties.liveRegion == true,
              ),
            ),
            findsOneWidget,
          );
          dismissToast(context);
          await t.pump();
        }
      },
    );
  }

  testWidgets(
    'only the latest result is shown, duplicate taps restart expiry and leave content tappable',
    (t) async {
      var taps = 0;
      final context = await _open(t, onTap: () => taps++);
      showToast(context, 'first');
      showErrorToast(context, 'second');
      showSuccessToast(context, 'last');
      await _shown(t);
      expect(find.text('first'), findsNothing);
      expect(find.text('second'), findsNothing);
      await t.tapAt(t.getCenter(surface));
      expect(taps, 1);
      await t.pump(const Duration(milliseconds: 1710));
      showSuccessToast(context, 'last');
      await t.pump();
      await t.pump(const Duration(milliseconds: 600));
      expect(find.text('last'), findsOneWidget);
      await t.pump(const Duration(seconds: 2));
      await t.pump(const Duration(milliseconds: 150));
      expect(find.byType(ShioriToast), findsNothing);
      await t.pump(const Duration(seconds: 5));
      expect(surface, findsNothing);
    },
  );

  testWidgets(
    'a sheet receives its own message above the sheet with large type and a keyboard',
    (t) async {
      final context = await _open(
        t,
        size: const Size(320, 620),
        scale: 1.8,
        keyboard: 240,
      );
      late BuildContext sheet;
      unawaited(
        showModalBottomSheet<void>(
          context: context,
          builder: (host) {
            sheet = host;
            return const SizedBox(height: 100);
          },
        ),
      );
      await t.pumpAndSettle();
      showErrorToast(sheet, '连接失败，请检查网络后重试。');
      await _shown(t);
      final bounds = t.getRect(surface);
      expect(bounds.top, greaterThanOrEqualTo(27));
      expect(bounds.bottom, lessThan(620 - 240));
      expect(bounds.left, greaterThanOrEqualTo(16));
      expect(bounds.right, lessThanOrEqualTo(304));
      expect(find.byIcon(Icons.report_gmailerrorred_rounded), findsOneWidget);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(sheet.mounted, isFalse);
      showToast(sheet, 'should be ignored');
      expect(find.text('should be ignored'), findsNothing);
    },
  );

  for (final (size, scale, keyboard) in [
    (const Size(320, 568), 2.0, 220.0),
    (const Size(568, 270), 2.0, 162.0),
    (const Size(1140, 820), 1.0, 0.0),
  ]) {
    testWidgets(
      'undo at $size, $scale× and $keyboard keyboard inset is a single reachable action',
      (t) async {
        final context = await _open(
          t,
          size: size,
          scale: scale,
          keyboard: keyboard,
          reduced: true,
        );
        var calls = 0;
        showSuccessToast(
          context,
          'History entry removed',
          action: (
            label: 'Undo',
            onTap: () {
              calls++;
              showSuccessToast(context, 'Restored');
            },
          ),
        );
        await t.pump();
        expect(find.text('Undo').hitTestable(), findsOneWidget);
        expect(t.getSize(surface).width, lessThanOrEqualTo(416));
        expect(t.getBottomRight(surface).dy, lessThan(size.height - keyboard));
        await t.tap(find.text('Undo'));
        await t.pump();
        expect(calls, 1);
        expect(find.text('Undo'), findsNothing);
        expect(find.text('Restored'), findsOneWidget);
        await t.pump(const Duration(seconds: 3));
        expect(surface, findsNothing);
        expect(t.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'screen readers get longer to read and no entry survives disposal',
    (t) async {
      final context = await _open(t, accessible: true);
      showToast(context, 'A long error', tone: ToastTone.warning);
      await t.pump();
      await t.pump(const Duration(seconds: 6));
      expect(surface, findsOneWidget);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 10));
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('a late result cannot replace the latest switch choice', (
    t,
  ) async {
    final context = await _open(t);
    final first = Completer<void>();
    var enabled = true;
    final toggle = reportAction(
      context,
      () => first.future,
      success: 'Enabled',
      failure: 'Not saved',
      isRelevant: () => enabled,
    );
    enabled = false;
    await reportAction(
      context,
      () async {},
      success: 'Disabled',
      failure: 'Not saved',
      isRelevant: () => !enabled,
    );
    await _shown(t);
    first.completeError(StateError('old response'));
    await toggle;
    await t.pump();
    expect(find.text('Disabled'), findsOneWidget);
    expect(find.text('Not saved'), findsNothing);
  });

  testWidgets('an expired action cannot return when navigating back', (
    t,
  ) async {
    final context = await _open(t);
    var undos = 0;
    showSuccessToast(
      context,
      'Removed',
      action: (label: 'Undo', onTap: () => undos++),
    );
    await _shown(t);
    final original = t.widget<TextButton>(
      find.widgetWithText(TextButton, 'Undo'),
    );
    unawaited(
      Navigator.of(
        context,
      ).push<void>(MaterialPageRoute(builder: (_) => const Scaffold())),
    );
    await t.pumpAndSettle();
    await t.pump(const Duration(seconds: 7));
    await t.pumpAndSettle();
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(find.text('Undo'), findsNothing);
    original.onPressed!();
    expect(undos, 0);
  });

  testWidgets(
    'a completed request does not report success above an unrelated page',
    (t) async {
      final context = await _open(t);
      final pending = Completer<void>();
      final task = reportAction(
        context,
        () => pending.future,
        success: 'Saved',
        failure: 'Failed',
      );
      expect(surface, findsNothing);
      unawaited(
        Navigator.of(
          context,
        ).push<void>(MaterialPageRoute(builder: (_) => const Scaffold())),
      );
      await t.pumpAndSettle();
      pending.complete();
      await task;
      await t.pumpAndSettle();
      expect(surface, findsNothing);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      await reportAction(
        context,
        () => Future.error(StateError('private data')),
        success: 'Saved',
        failure: 'Failed',
      );
      await _shown(t);
      expect(find.text('Failed'), findsOneWidget);
      expect(find.textContaining('private data'), findsNothing);
    },
  );
}
