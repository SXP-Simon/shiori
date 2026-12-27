import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/ui/player/player_overlays.dart';
import 'package:shiori_ui/shiori_ui.dart';

Future<void> _open(
  WidgetTester tester,
  void Function(BuildContext) onOpen, {
  Size size = const Size(320, 620),
  double scale = 1.0,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      theme: buildNouveauTheme(BotanicalPalette.celadon, Brightness.dark),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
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
      );
      expect(find.text('542–600').hitTestable(), findsOneWidget);
      expect(find.text('Title 298').hitTestable(), findsOneWidget);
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
