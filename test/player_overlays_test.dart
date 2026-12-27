import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/ui/player/player_overlays.dart';
import 'package:shiori_ui/shiori_ui.dart';

const _screen = Key('screen');

Future<void> _open(
  WidgetTester tester,
  void Function(BuildContext) onOpen, {
  Size size = const Size(320, 620),
  double scale = 1.0,
  ThemeMode mode = ThemeMode.dark,
  BotanicalPalette palette = BotanicalPalette.celadon,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  tester.platformDispatcher.platformBrightnessTestValue =
      mode == ThemeMode.light ? Brightness.dark : Brightness.light;
  addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
  await tester.pumpWidget(
    MaterialApp(
      theme: buildNouveauTheme(palette, Brightness.light),
      darkTheme: buildNouveauTheme(palette, Brightness.dark),
      themeMode: mode,
      builder: (context, child) => RepaintBoundary(
        key: _screen,
        child: MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: AnnotatedRegion<SystemUiOverlayStyle>(
            value: nouveauSystemBars(Theme.of(context).brightness),
            child: child!,
          ),
        ),
      ),
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => onOpen(context),
            child: const Text('Open'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open'));
  await tester.pumpAndSettle();
}

// RawChip paints its ink on a second Material. Looking at backgroundColor
// alone misses the light canvas behind translucent, unselected options.
Future<void> _checkContrast(
  WidgetTester tester,
  String text, {
  bool selected = false,
}) async {
  final chip = find.widgetWithText(RawChip, text);
  final label = find.descendant(of: chip, matching: find.text(text));
  await tester.ensureVisible(chip);
  await tester.pumpAndSettle();
  final bounds = tester.getRect(chip);
  final point = bounds.centerLeft + const Offset(9, 0);
  final screen = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(_screen),
  );
  final layer = screen.debugLayer! as OffsetLayer;
  final background = (await tester.runAsync(() async {
    final image = await layer.toImage(point & const Size(1, 1));
    final bytes = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    image.dispose();
    return Color.fromARGB(
      255,
      bytes!.getUint8(0),
      bytes.getUint8(1),
      bytes.getUint8(2),
    );
  }))!;
  final ink = tester.renderObject<RenderParagraph>(label).text.style!.color!;
  final foreground = Color.alphaBlend(ink, background).computeLuminance();
  final paper = background.computeLuminance();
  final ratio = (foreground + .05) / (paper + .05);
  expect(
    selected ? 1 / ratio : ratio,
    greaterThanOrEqualTo(4.5),
    reason: '$text rendered $ink on $background',
  );
}

Future<void> _tap(WidgetTester tester, String text) async {
  final target = find.text(text);
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Future<void> _timer(
  WidgetTester tester,
  ValueChanged<Duration> onStart, {
  Size size = const Size(320, 620),
  double scale = 1,
}) async {
  final sleep = ValueNotifier(const SleepTimerState());
  final info = ValueNotifier(false);
  final fit = ValueNotifier(BoxFit.contain);
  addTearDown(sleep.dispose);
  addTearDown(info.dispose);
  addTearDown(fit.dispose);
  await _open(
    tester,
    (context) => showCinemaMoreSheet(
      context,
      sleepTimer: sleep,
      onSelectSleepTimer: (mode, {customDuration}) {
        expect(mode, SleepTimerMode.custom);
        onStart(customDuration!);
      },
      showInfo: info,
      onShowInfoChanged: (_) {},
      videoFit: fit,
      onVideoFitChanged: (_) {},
    ),
    size: size,
    scale: scale,
  );
  await _tap(tester, 'Sleep timer');
  await _tap(tester, 'Custom');
}

void main() {
  for (final (mode, size) in [
    (ThemeMode.light, const Size(800, 360)),
    (ThemeMode.light, const Size(360, 780)),
    (ThemeMode.dark, const Size(360, 780)),
    (ThemeMode.dark, const Size(800, 360)),
  ]) {
    testWidgets('cinema contrast at $size with $mode against system', (
      tester,
    ) async {
      final timer = ValueNotifier(const SleepTimerState());
      final info = ValueNotifier(false);
      final fit = ValueNotifier(BoxFit.contain);
      addTearDown(timer.dispose);
      addTearDown(info.dispose);
      addTearDown(fit.dispose);
      await _open(
        tester,
        (context) => showCinemaMoreSheet(
          context,
          sleepTimer: timer,
          onSelectSleepTimer: (mode, {customDuration}) => timer.value =
              SleepTimerState(mode: mode, remaining: customDuration),
          showInfo: info,
          onShowInfoChanged: (v) => info.value = v,
          videoFit: fit,
          onVideoFitChanged: (v) => fit.value = v,
          autoNext: true,
          onAutoNextChanged: (_) {},
        ),
        size: size,
        mode: mode,
        palette: BotanicalPalette.coralRose,
      );
      expect(
        SystemChrome.latestStyle!.systemNavigationBarIconBrightness,
        Brightness.light,
      );
      expect(find.byType(Switch), findsNWidgets(2));
      for (final context in find.byType(Switch).evaluate()) {
        expect(Theme.of(context).brightness, Brightness.dark);
        expect(context.nouveauKind, BotanicalPalette.coralRose);
      }
      await _tap(tester, 'Sleep timer');
      await _checkContrast(tester, '15 min');
      await _checkContrast(tester, 'Custom');
      await _tap(tester, '15 min');
      await _checkContrast(tester, '15 min', selected: true);
      await _tap(tester, 'Custom');
      await _checkContrast(tester, '20 m');
      final field = find.byType(EditableText);
      final editor = tester.widget<EditableText>(field);
      final theme = Theme.of(tester.element(field));
      expect(theme.brightness, Brightness.dark);
      expect(editor.keyboardAppearance, Brightness.dark);
      expect(editor.style.color, Colors.white);
      expect(
        theme.inputDecorationTheme.fillColor!.computeLuminance(),
        lessThan(0.18),
      );
      await tester.enterText(field, '0');
      await tester.pumpAndSettle();
      expect(find.text('Enter 1 to 180 minutes'), findsOneWidget);
      await _tap(tester, 'Cancel');
      await _checkContrast(tester, 'Crop');
      await _tap(tester, 'Crop');
      expect(fit.value, BoxFit.cover);
      await _checkContrast(tester, 'Fit');
      await _checkContrast(tester, 'Crop', selected: true);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(
        Theme.of(tester.element(find.text('Open'))).brightness,
        mode == ThemeMode.light ? Brightness.light : Brightness.dark,
      );
      expect(
        SystemChrome.latestStyle!.systemNavigationBarIconBrightness,
        mode == ThemeMode.light ? Brightness.dark : Brightness.light,
      );
    });
  }

  testWidgets('empty or invalid input never reuses the previous timer', (
    tester,
  ) async {
    final starts = <Duration>[];
    await _timer(tester, starts.add);
    final button = find.widgetWithText(FilledButton, 'Start');
    for (final text in ['', '0', '181', '999999999999999999999999']) {
      await tester.enterText(find.byType(TextField), text);
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(button).onPressed, isNull);
      expect(starts, isEmpty);
    }
    await _tap(tester, '20 m');
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      '20',
    );
    await _tap(tester, 'Start');
    expect(starts, [const Duration(minutes: 20)]);
  });

  testWidgets('custom timer scrolls with a landscape keyboard and large text', (
    tester,
  ) async {
    final starts = <Duration>[];
    await _timer(tester, starts.add, size: const Size(650, 340), scale: 1.5);
    addTearDown(tester.view.resetViewInsets);
    tester.view.viewInsets = const FakeViewPadding(bottom: 124);
    await tester.pumpAndSettle();
    final input = find.byType(TextField);
    await tester.ensureVisible(input);
    await tester.enterText(input, '180');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(starts, [const Duration(minutes: 180)]);
  });

  testWidgets(
    'episode ranges and initial viewport follow actual episode numbers',
    (tester) async {
      final items = [
        for (var i = 1; i <= 330; i++)
          EpisodeItem(number: i * 2, title: 'Title $i', watchUrl: 'watch/$i'),
      ];
      String? selected;
      await _open(
        tester,
        (context) => showCinemaEpisodesSheet(
          context,
          episodes: items,
          currentEpisode: 596,
          watchedEpisodes: const {2, 4},
          onSelect: (url) => selected = url,
        ),
        scale: 1.6,
        mode: ThemeMode.light,
      );
      expect(find.text('542–600').hitTestable(), findsOneWidget);
      expect(find.text('Title 298').hitTestable(), findsOneWidget);
      await _checkContrast(tester, '602–660');
      await _tap(tester, '602–660');
      expect(find.text('Title 301').hitTestable(), findsOneWidget);
      await _tap(tester, '542–600');
      expect(find.text('Title 298').hitTestable(), findsOneWidget);
      await tester.tap(find.text('Title 298'));
      await tester.pumpAndSettle();
      expect(selected, 'watch/298');
      expect(tester.takeException(), isNull);
    },
  );
}
