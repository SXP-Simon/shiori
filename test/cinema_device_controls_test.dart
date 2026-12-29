import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:shiori/models/player_inputs.dart';
import 'package:shiori/services/player/cinema_host.dart';
import 'package:shiori/ui/player/cinema_controls.dart';
import 'package:shiori/ui/player/cinema_swipe_seek.dart';
import 'package:shiori_ui/shiori_ui.dart';

class _Player extends PlatformPlayer {
  _Player() : super(configuration: const PlayerConfiguration()) {
    state = state.copyWith(
      duration: const Duration(minutes: 25),
      position: const Duration(minutes: 4),
    );
  }

  int toggles = 0;

  @override
  Future<void> playOrPause() async {
    toggles++;
    state = state.copyWith(playing: !state.playing);
    playingController.add(state.playing);
  }

  final gains = <double>[];
  final seeks = <Duration>[];
  final rates = <double>[];

  @override
  Future<void> setVolume(double volume) async {
    gains.add(volume);
    state = state.copyWith(volume: volume);
    volumeController.add(volume);
  }

  @override
  Future<void> seek(Duration position) async => seeks.add(position);

  @override
  Future<void> setRate(double value) async {
    rates.add(value);
    state = state.copyWith(rate: value);
  }
}

class _Video extends Fake implements VideoController {
  _Video(this.player);

  @override
  final Player player;
  @override
  final notifier = ValueNotifier<PlatformVideoController?>(null);
}

const _channel = MethodChannel('io.shiori.nouveau.shiori/cinema');

Future<({CinemaDeviceControls controls, _Player backend, Player player})>
_mount(
  WidgetTester tester, {
  Future<dynamic> Function(MethodCall)? handler,
  TargetPlatform platform = TargetPlatform.android,
  VoidCallback? onToggleInfo,
  VoidCallback? onNext,
  PlayerInputs inputs = PlayerInputs.defaults,
  Widget next = const SizedBox.shrink(),
}) async {
  final backend = _Player();
  final controller = _Video(Player(platformPlayer: backend));
  final controls = CinemaDeviceControls(usePlatformChannel: handler != null);
  final swipe = CinemaSwipeSeek(
    player: controller.player,
    available: () => true,
    seekTo: controller.player.seek,
  );
  addTearDown(swipe.dispose);
  final mode = ValueNotifier(CinemaMode.inline);
  final style = ValueNotifier(const NouveauCaptionStyle());
  final title = ValueNotifier('Gesture checks');
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(_channel, handler);
  addTearDown(() => messenger.setMockMethodCallHandler(_channel, null));
  addTearDown(backend.dispose);
  addTearDown(controller.notifier.dispose);
  addTearDown(mode.dispose);
  addTearDown(style.dispose);
  addTearDown(title.dispose);
  addTearDown(controls.dispose);

  await tester.pumpWidget(
    MaterialApp(
      theme: buildNouveauTheme(
        BotanicalPalette.celadon,
        Brightness.dark,
      ).copyWith(platform: platform),
      home: Scaffold(
        body: SizedBox(
          width: 640,
          height: 360,
          child: Video(
            controller: controller,
            wakelock: false,
            onEnterFullscreen: () async {},
            onExitFullscreen: () async {},
            controls: (state) => CinemaControls(
              video: state,
              player: controller.player,
              window: mode,
              style: style,
              title: title,
              deviceControls: controls,
              swipeSeek: swipe,
              onToggleInfo: onToggleInfo,
              onNext: onNext,
              speed: const SizedBox.shrink(),
              subtitles: const SizedBox.shrink(),
              next: next,
              inputs: inputs,
              seek: (delta) => backend.seeks.add(Duration(seconds: delta)),
              seekTo: controller.player.seek,
              capture: (_) {},
              float: (_) {},
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  return (controls: controls, backend: backend, player: controller.player);
}

Future<void> _swipe(WidgetTester tester, double x, double dy) async {
  await tester.timedDragFrom(
    Offset(x, dy > 0 ? 82 : 233),
    Offset(0, dy),
    const Duration(milliseconds: 220),
  );
  await tester.pump(const Duration(milliseconds: 40));
}

Future<void> _settle(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 4));
}

void main() {
  test('short swipes stay fine and long movies use the same 90s cap', () {
    Duration offset(double dx, {double width = 360, int seconds = 1440}) =>
        cinemaSwipeOffset(
          dx: dx,
          width: width,
          duration: Duration(seconds: seconds),
        );
    expect(offset(12), Duration.zero);
    expect(offset(20), const Duration(milliseconds: 900));
    expect(offset(100), const Duration(milliseconds: 12600));
    expect(offset(100, seconds: 7200), offset(100));
    expect(offset(100, width: 800), const Duration(milliseconds: 4700));
    expect(offset(9999), const Duration(seconds: 90));
    expect(offset(-9999, seconds: 24), const Duration(seconds: -24));
    expect(offset(250, seconds: 0), Duration.zero);
    for (var dx = 1.0; dx <= 360; dx++) {
      expect(offset(dx), greaterThanOrEqualTo(offset(dx - 1)));
      expect(offset(dx), -offset(-dx));
    }
  });

  testWidgets('a moving clock never shifts the absolute swipe destination', (
    tester,
  ) async {
    final rig = await _mount(tester);
    const origin = Duration(minutes: 4, milliseconds: 250);
    rig.backend.state = rig.backend.state.copyWith(
      position: origin,
      playing: true,
    );
    final finger = await tester.startGesture(const Offset(196, 144));
    await finger.moveBy(const Offset(100, 0));
    await tester.pump();
    final hud = find.byType(NouveauCinemaSeekHud);
    final preview = tester.widget<NouveauCinemaSeekHud>(hud);
    expect(preview.origin, origin);
    expect(preview.position, origin + const Duration(milliseconds: 6100));
    expect(find.text('Forward 6.1 s'), findsOneWidget);
    expect(find.text('04:06.3'), findsOneWidget);
    expect(find.byType(NouveauCinemaSeekBar), findsNothing);
    expect(rig.backend.seeks, isEmpty);
    rig.backend.state = rig.backend.state.copyWith(
      position: origin + const Duration(seconds: 2),
    );
    await tester.pump(const Duration(seconds: 2));
    await finger.up();
    await tester.pump();
    expect(rig.backend.seeks, [preview.position]);
    expect(tester.widget<NouveauCinemaSeekHud>(hud).committed, isTrue);
    expect(rig.backend.state.playing, isTrue);
    expect(rig.controls.activeKind, isNull);
    await tester.pump(const Duration(milliseconds: 600));
    expect(hud, findsNothing);
    await _settle(tester);
  });

  for (final abort in ['system', 'up', 'origin', 'second finger']) {
    testWidgets('swipe cancellation by $abort leaves the player untouched', (
      tester,
    ) async {
      final rig = await _mount(tester);
      final finger = await tester.startGesture(const Offset(200, 168));
      await finger.moveBy(const Offset(100, 0));
      await tester.pump();
      expect(find.text('Forward 6.1 s'), findsOneWidget);
      switch (abort) {
        case 'system':
          await finger.cancel();
        case 'up':
          await finger.moveBy(const Offset(0, -116));
          await tester.pump();
          expect(find.text('Release to cancel'), findsOneWidget);
          await finger.up();
        case 'origin':
          await finger.moveBy(const Offset(-95, 0));
          await tester.pump();
          expect(find.text('No change'), findsOneWidget);
          await finger.up();
        case 'second finger':
          final second = await tester.startGesture(const Offset(400, 168));
          await second.up();
          await finger.up();
      }
      await tester.pump();
      expect(rig.backend.seeks, isEmpty);
      expect(find.byType(NouveauCinemaSeekHud), findsNothing);
      expect(rig.controls.activeKind, isNull);
      await _settle(tester);
    });
  }

  testWidgets('slide back down, reverse and seek precisely to zero', (
    tester,
  ) async {
    final rig = await _mount(tester, platform: TargetPlatform.iOS);
    rig.backend.state = rig.backend.state.copyWith(
      position: const Duration(milliseconds: 3200),
    );
    final finger = await tester.startGesture(const Offset(360, 178));
    await finger.moveBy(const Offset(55, 0));
    await finger.moveBy(const Offset(0, -120));
    await tester.pump();
    expect(find.text('Release to cancel'), findsOneWidget);
    await finger.moveBy(const Offset(-220, 120));
    await tester.pump();
    expect(find.text('Back 3.2 s'), findsOneWidget);
    expect(find.text('00:00.0'), findsOneWidget);
    expect(rig.backend.seeks, isEmpty);
    await finger.up();
    await tester.pump();
    expect(rig.backend.seeks, [Duration.zero]);
    expect(rig.backend.state.playing, isFalse);
    await _settle(tester);
  });

  testWidgets(
    'an opposite quick flick gets a fresh origin and no stale delta',
    (tester) async {
      final rig = await _mount(tester);
      for (final dx in [100.0, -25.0]) {
        final finger = await tester.startGesture(const Offset(244, 144));
        await finger.moveBy(Offset(dx, 0));
        await finger.up();
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(rig.backend.seeks, const [
        Duration(minutes: 4, milliseconds: 6100),
        Duration(minutes: 4, milliseconds: -800),
      ]);
      expect(find.text('Back 0.8 s'), findsOneWidget);
      await _settle(tester);
    },
  );

  testWidgets(
    'unknown duration and a swipe starting on a system edge do not seek',
    (tester) async {
      final rig = await _mount(tester);
      await tester.dragFrom(const Offset(4, 110), const Offset(112, 0));
      rig.backend.state = rig.backend.state.copyWith(duration: Duration.zero);
      await tester.dragFrom(const Offset(120, 110), const Offset(112, 0));
      await tester.pump();
      expect(rig.backend.seeks, isEmpty);
      expect(find.byType(NouveauCinemaSeekHud), findsNothing);
      await _settle(tester);
    },
  );

  testWidgets(
    'repeated side taps advance in tens then center double tap only plays',
    (tester) async {
      final rig = await _mount(tester);
      for (final x in [540.0, 540.0, 540.0, 320.0, 320.0]) {
        await tester.tapAt(Offset(x, 202));
        await tester.pump(const Duration(milliseconds: 90));
      }
      await tester.pump(const Duration(seconds: 1));
      expect(rig.backend.toggles, 1);
      expect(rig.backend.seeks, const [
        Duration(minutes: 4, seconds: 10),
        Duration(minutes: 4, seconds: 20),
      ]);
      await _settle(tester);
    },
  );

  for (final platform in [TargetPlatform.android, TargetPlatform.windows]) {
    testWidgets(
      '$platform double taps pause and resume without flashing the bars',
      (tester) async {
        final rig = await _mount(tester, platform: platform);
        rig.backend.state = rig.backend.state.copyWith(playing: true);
        for (final expected in [false, true]) {
          await tester.tapAt(const Offset(320, 154));
          await tester.pump(const Duration(milliseconds: 110));
          expect(find.byType(CinemaTransport), findsNothing);
          await tester.tapAt(const Offset(324, 156));
          await tester.pump();
          expect(
            find.byIcon(
              expected ? Icons.play_arrow_rounded : Icons.pause_rounded,
            ),
            findsOneWidget,
          );
          await tester.pump(const Duration(milliseconds: 500));
          expect(rig.backend.state.playing, expected);
          expect(find.byType(CinemaTransport), findsNothing);
        }
        expect(rig.backend.toggles, 2);
        expect(rig.backend.seeks, isEmpty);
        await _settle(tester);
      },
    );
  }

  testWidgets('a source change and a cancelled pointer break a tap pair', (
    tester,
  ) async {
    final rig = await _mount(tester);
    final controls = tester.widget<CinemaControls>(find.byType(CinemaControls));
    const point = Offset(315, 170);
    await tester.tapAt(point);
    await tester.pump(const Duration(milliseconds: 80));
    controls.swipeSeek!.cancel();
    await tester.tapAt(point);
    await tester.pump(const Duration(milliseconds: 80));
    final finger = await tester.startGesture(point);
    await finger.cancel();
    await tester.tapAt(point);
    await tester.pump(kDoubleTapTimeout);
    expect(rig.backend.toggles, 0);
    expect(find.byType(CinemaTransport), findsOneWidget);
    await _settle(tester);
  });

  testWidgets(
    'revealing the transport reads the current player even when paused',
    (tester) async {
      final rig = await _mount(tester);
      final clock = find.byType(NouveauCinemaPositionIndicator);
      final play = find.byType(NouveauCinemaPlayPauseButton);
      for (final playing in [true, false]) {
        expect(play, findsNothing);
        await rig.backend.playOrPause();
        rig.backend.state = rig.backend.state.copyWith(
          position: Duration(minutes: playing ? 5 : 8),
        );
        await tester.tapAt(const Offset(300, 180));
        await tester.pump(kDoubleTapTimeout);
        await tester.pumpAndSettle();
        expect(
          tester.widget<NouveauCinemaPlayPauseButton>(play).playing,
          playing,
        );
        expect(
          tester.widget<NouveauCinemaPositionIndicator>(clock).position,
          rig.backend.state.position,
        );
        await tester.pump(const Duration(seconds: 4));
        await tester.pumpAndSettle();
      }
      await _settle(tester);
    },
  );

  testWidgets('bottom play, next and seek have independent hit areas', (
    tester,
  ) async {
    var next = 0;
    final rig = await _mount(
      tester,
      next: NouveauCinemaNextButton(onPressed: () => next++),
    );
    await tester.tapAt(const Offset(300, 359));
    await tester.pump(kDoubleTapTimeout);
    await tester.pumpAndSettle();
    final play = find.byType(NouveauCinemaPlayPauseButton);
    expect(find.byTooltip('Play'), findsOneWidget);
    for (final playing in [true, false, true]) {
      await tester.tap(play);
      await tester.pumpAndSettle();
      expect(rig.backend.state.playing, playing);
      expect(
        tester.widget<NouveauCinemaPlayPauseButton>(play).playing,
        playing,
      );
      expect(find.byTooltip(playing ? 'Pause' : 'Play'), findsOneWidget);
    }
    expect(next, 0);
    expect(rig.backend.seeks, isEmpty);
    await tester.tap(find.byIcon(Icons.skip_next_rounded));
    await tester.pumpAndSettle();
    expect(next, 1);
    await tester.tap(find.byType(NouveauCinemaSeekBar));
    await tester.pump(kDoubleTapTimeout);
    await tester.pumpAndSettle();
    expect(rig.backend.seeks, isNotEmpty);
    expect(next, 1);
    expect(rig.backend.toggles, 3);
    expect(play, findsOneWidget);
    await _settle(tester);
  });

  for (final desktop in [false, true]) {
    final platform = desktop ? TargetPlatform.windows : TargetPlatform.android;
    testWidgets('the fullscreen button enters and exits on $platform', (
      tester,
    ) async {
      final rig = await _mount(tester, platform: platform);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      if (desktop) {
        await mouse.addPointer();
        addTearDown(mouse.removePointer);
      }
      final button = find
          .byType(NouveauCinemaFullscreenButton)
          .hitTestable()
          .last;
      final video = find.byType(CinemaControls).last;
      for (final fullscreen in [false, true]) {
        final center = tester.getCenter(video);
        if (desktop) {
          await mouse.moveTo(center);
        } else {
          await tester.tapAt(center);
          await tester.pump(kDoubleTapTimeout);
        }
        await tester.pumpAndSettle();
        expect(
          tester.widget<NouveauCinemaFullscreenButton>(button).fullscreen,
          fullscreen,
        );
        expect(
          find
              .byTooltip(fullscreen ? 'Exit fullscreen' : 'Fullscreen')
              .hitTestable(),
          findsOneWidget,
        );
        await tester.tap(
          button,
          kind: desktop ? PointerDeviceKind.mouse : PointerDeviceKind.touch,
        );
        await tester.pumpAndSettle();
        expect(isFullscreen(tester.element(video)), !fullscreen);
        expect(rig.backend.toggles, 0);
      }
      await _settle(tester);
    });
  }

  testWidgets('edge taps toggle the HUD, controls and drags do not leak taps', (
    tester,
  ) async {
    var next = 0;
    final rig = await _mount(
      tester,
      next: NouveauCinemaNextButton(onPressed: () => next++),
    );
    for (final point in [
      const Offset(310, 1),
      const Offset(300, 359),
      const Offset(2, 150),
    ]) {
      await tester.tapAt(point);
      await tester.pump(kDoubleTapTimeout);
      await tester.pumpAndSettle();
      expect(find.byType(CinemaTransport), findsOneWidget);
      await tester.tap(find.byIcon(Icons.skip_next_rounded));
      await tester.pump(kDoubleTapTimeout);
      expect(find.byType(CinemaTransport), findsOneWidget);
      await tester.tapAt(const Offset(295, 220));
      await tester.pump(kDoubleTapTimeout);
      await tester.pumpAndSettle();
      expect(find.byType(CinemaTransport), findsNothing);
    }
    await tester.dragFrom(const Offset(310, 2), const Offset(0, 100));
    await tester.pump(kDoubleTapTimeout);
    expect(find.byType(CinemaTransport), findsNothing);
    expect(rig.backend.seeks, isEmpty);
    expect(next, 3);
    expect(rig.backend.toggles, 0);
    await _settle(tester);
  });

  testWidgets(
    'custom chords honor modifiers, lock, focus and key-down ownership',
    (tester) async {
      final inputs = PlayerInputs.defaults
          .rebind(PlayerCommand.toggle, const [
            PlayerKey(LogicalKeyboardKey.keyP, PlayerKey.ctrl),
          ])
          .rebind(PlayerCommand.lock, const [
            PlayerKey(LogicalKeyboardKey.keyQ),
          ])
          .rebind(PlayerCommand.mute, const [])
          .gestures(seconds: 15);
      final rig = await _mount(tester, inputs: inputs);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyM);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyP);
      expect(rig.backend.toggles, 0);
      expect(rig.backend.gains, isEmpty);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyP);
      expect(rig.backend.toggles, 1);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowRight);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
      expect(rig.backend.seeks, isEmpty);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      expect(rig.backend.seeks, const [Duration(seconds: 15)]);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyQ);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.keyL);
      await tester.pump();
      expect(find.byIcon(Icons.lock_rounded), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyQ);
      await tester.pump();
      expect(find.byIcon(Icons.lock_rounded), findsNothing);
      await _settle(tester);
    },
  );

  testWidgets(
    'configured tap zones, seek distance and hold rate apply together',
    (tester) async {
      final rig = await _mount(
        tester,
        inputs: PlayerInputs.defaults.gestures(
          taps: {
            TapZone.left: DoubleTapAction.toggle,
            TapZone.center: DoubleTapAction.forward,
            TapZone.right: DoubleTapAction.none,
          },
          seconds: 30,
          rate: 2.5,
        ),
      );
      for (final x in [100.0, 320.0, 540.0]) {
        for (var i = 0; i < 2; i++) {
          await tester.tapAt(Offset(x, 180));
          await tester.pump(const Duration(milliseconds: 100));
        }
      }
      expect(rig.backend.toggles, 1);
      expect(rig.backend.seeks, const [Duration(minutes: 4, seconds: 30)]);
      final finger = await tester.startGesture(const Offset(120, 155));
      await tester.pump(const Duration(milliseconds: 700));
      expect(rig.backend.state.rate, 2.5);
      await finger.up();
      expect(rig.backend.state.rate, 1);
      await _settle(tester);
    },
  );

  testWidgets('focused text input and modal routes keep player shortcuts', (
    tester,
  ) async {
    final rig = await _mount(
      tester,
      next: const SizedBox(width: 52, child: TextField()),
    );
    await tester.tapAt(const Offset(320, 1));
    await tester.pump(kDoubleTapTimeout);
    await tester.pumpAndSettle();
    await tester.showKeyboard(find.byType(TextField));
    await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    expect(rig.backend.toggles, 0);
    expect(rig.backend.seeks, isEmpty);
    final host = tester.element(find.byType(CinemaControls));
    unawaited(
      showDialog<void>(
        context: host,
        builder: (_) => const AlertDialog(title: Text('Dialog')),
      ),
    );
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    expect(rig.backend.toggles, 0);
    Navigator.of(host).pop();
    await tester.pumpAndSettle();
    await _settle(tester);
  });

  testWidgets(
    'shortcuts work with hidden bars, ignore modifiers, repeats and lock',
    (tester) async {
      var info = 0;
      var next = 0;
      final rig = await _mount(
        tester,
        platform: TargetPlatform.linux,
        onToggleInfo: () => info++,
        onNext: () => next++,
      );
      await tester.sendKeyDownEvent(LogicalKeyboardKey.space);
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.space);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.space);
      expect(rig.backend.toggles, 1);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      expect(rig.backend.toggles, 1);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyI);
      expect(info, 1);
      expect(rig.backend.seeks, isEmpty);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyM);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyM);
      expect(rig.backend.gains, [95, 0, 95]);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyL);
      await tester.pump();
      expect(find.byIcon(Icons.lock_rounded), findsOneWidget);
      for (final key in [
        LogicalKeyboardKey.space,
        LogicalKeyboardKey.arrowRight,
        LogicalKeyboardKey.keyI,
        LogicalKeyboardKey.keyN,
      ]) {
        await tester.sendKeyEvent(key);
      }
      expect(rig.backend.toggles, 1);
      expect(rig.backend.seeks, const [
        Duration(seconds: -10),
        Duration(seconds: 10),
      ]);
      expect((info, next), (1, 0));
      await tester.sendKeyEvent(LogicalKeyboardKey.keyL);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
      await tester.sendKeyEvent(LogicalKeyboardKey.mediaTrackNext);
      expect(rig.backend.toggles, 2);
      expect(next, 1);
      await _settle(tester);
    },
  );

  testWidgets(
    'mouse double click and Escape change fullscreen without toggling playback',
    (tester) async {
      final rig = await _mount(tester, platform: TargetPlatform.linux);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      const point = Offset(300, 190);
      await mouse.addPointer(location: point);
      addTearDown(mouse.removePointer);
      for (var i = 0; i < 2; i++) {
        await mouse.down(point);
        await mouse.up();
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.pumpAndSettle();
      expect(
        isFullscreen(tester.element(find.byType(CinemaControls).last)),
        isTrue,
      );
      expect(rig.backend.toggles, 0);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(
        isFullscreen(tester.element(find.byType(CinemaControls).last)),
        isFalse,
      );
      await mouse.down(point);
      await mouse.up();
      await tester.pump(kDoubleTapTimeout);
      expect(rig.backend.toggles, 1);
      await _settle(tester);
    },
  );

  testWidgets('desktop video stays unobscured before any gesture', (
    tester,
  ) async {
    final rig = await _mount(tester, platform: TargetPlatform.linux);
    final dimmer = find.descendant(
      of: find.byType(CinemaControls),
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is ColoredBox &&
            widget.color ==
                Colors.black.withValues(alpha: rig.controls.visualDimOpacity) &&
            widget.color.a > 0,
      ),
    );
    expect(dimmer, findsNothing);
    expect(rig.controls.visualDimOpacity, 0);
    await _settle(tester);
  });

  for (final scenario in ['resize', 'hide']) {
    testWidgets(
      'desktop unmute restores the previous volume after a HUD $scenario',
      (tester) async {
        final rig = await _mount(tester, platform: TargetPlatform.linux);
        await rig.backend.setVolume(24);
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: const Offset(120, 130));
        addTearDown(mouse.removePointer);
        await mouse.moveTo(const Offset(140, 160));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        await tester.tap(find.byIcon(Icons.volume_down));
        await tester.pump();
        expect(rig.backend.state.volume, 0);
        if (scenario == 'resize') {
          await tester.binding.setSurfaceSize(const Size(460, 620));
          addTearDown(() => tester.binding.setSurfaceSize(null));
        } else {
          await tester.pump(const Duration(seconds: 4));
          await tester.pump(const Duration(milliseconds: 350));
          expect(find.byIcon(Icons.volume_off), findsNothing);
          await mouse.moveTo(const Offset(150, 160));
        }
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        await tester.tap(find.byIcon(Icons.volume_off));
        await tester.pump();
        expect(rig.backend.gains, [24, 0, 24]);
        await _settle(tester);
      },
    );
  }

  testWidgets('desktop volume slider and wheel take over from mute', (
    tester,
  ) async {
    final rig = await _mount(tester, platform: TargetPlatform.windows);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(120, 130));
    addTearDown(mouse.removePointer);
    await mouse.moveTo(const Offset(140, 160));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.tap(find.byIcon(Icons.volume_up));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    final button = tester.getCenter(find.byIcon(Icons.volume_off));
    await mouse.moveTo(button);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    final slider = tester.widget<Slider>(find.byType(Slider));
    slider.onChanged!(32);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.sendEventToBinding(
      PointerScrollEvent(position: button, scrollDelta: const Offset(0, -5)),
    );
    await tester.pump();
    expect(rig.backend.state.volume, 37);
    await tester.tap(find.byIcon(Icons.volume_down));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.tap(find.byIcon(Icons.volume_off));
    await tester.pump();
    expect(rig.backend.gains, [0, 32, 37, 0, 37]);
    await _settle(tester);
  });

  testWidgets('a down swipe still dims after the inline HUD was mounted', (
    tester,
  ) async {
    final rig = await _mount(tester);
    // Simulate the same player being dimmed in its separate fullscreen HUD.
    for (var i = 0; i < 20; ++i) {
      rig.controls.applyBrightnessTarget(0.35);
    }
    await _swipe(tester, 102, 106);
    expect(rig.controls.brightness, lessThan(.35));
    await _settle(tester);
  });

  testWidgets('external volume changes are honored when a swipe starts', (
    tester,
  ) async {
    final rig = await _mount(tester);
    await rig.backend.setVolume(35);
    await _swipe(tester, 520, 106);
    expect(rig.controls.volume, lessThan(.35));
    expect(rig.backend.gains.skip(1), everyElement(lessThan(35)));
    await _settle(tester);
  });

  testWidgets('seeks, button taps and long presses leave device levels alone', (
    tester,
  ) async {
    var next = 0;
    final rig = await _mount(
      tester,
      next: NouveauCinemaNextButton(onPressed: () => next++),
    );
    await tester.timedDragFrom(
      const Offset(92, 118),
      const Offset(79, 3),
      const Duration(milliseconds: 220),
    );
    await tester.pumpAndSettle();
    expect(rig.backend.seeks, hasLength(1));
    expect(rig.backend.seeks.first, greaterThan(rig.backend.state.position));
    if (find.byIcon(Icons.skip_next_rounded).evaluate().isEmpty) {
      await tester.tapAt(const Offset(323, 111));
      await tester.pump(kDoubleTapTimeout);
      await tester.pumpAndSettle();
    }
    await tester.tap(find.byIcon(Icons.skip_next_rounded));
    await tester.pump();
    expect(next, 1);
    expect(rig.backend.seeks, hasLength(1));
    final press = await tester.startGesture(const Offset(92, 118));
    await tester.pump(const Duration(milliseconds: 750));
    expect(rig.backend.rates, [2.0]);
    await press.up();
    await tester.pump();
    expect(rig.backend.rates, [2.0, 1.0]);
    expect(rig.backend.gains, isEmpty);
    expect(rig.controls.activeKind, isNull);
    await _settle(tester);
  });

  for (final scenario in ['cancel', 'resize', 'detach', 'change rate']) {
    testWidgets('temporary speed respects the selected rate on $scenario', (
      tester,
    ) async {
      final rig = await _mount(tester);
      await rig.backend.setRate(1.25);
      final press = await tester.startGesture(const Offset(92, 118));
      await tester.pump(const Duration(milliseconds: 750));
      expect(rig.backend.state.rate, 2);
      switch (scenario) {
        case 'cancel':
          await press.cancel();
        case 'resize':
          await tester.binding.setSurfaceSize(const Size(338, 630));
          addTearDown(() => tester.binding.setSurfaceSize(null));
          await tester.pump();
          await press.up();
        case 'detach':
          await tester.pumpWidget(const SizedBox());
          await press.up();
        case 'change rate':
          await rig.backend.setRate(1.5);
          await press.up();
      }
      await tester.pump();
      expect(rig.backend.state.rate, scenario == 'change rate' ? 1.5 : 1.25);
      expect(rig.backend.state.playing, isFalse);
      expect(rig.backend.gains, isEmpty);
      expect(rig.backend.seeks, isEmpty);
      await _settle(tester);
    });
  }

  testWidgets(
    'volume keys and fractional Android gain survive successive drags',
    (tester) async {
      var system = .4;
      final levels = <double>[];
      final rig = await _mount(
        tester,
        handler: (call) async {
          if (call.method == 'getVolume') return system;
          expect(call.method, 'setVolume');
          final level = call.arguments as double;
          levels.add(level);
          system = (level * 10).ceil() / 10;
          return [system, system == 0 ? 100.0 : level / system * 100.0];
        },
      );
      expect(levels, isEmpty);
      await _swipe(tester, 510, 76);
      expect(rig.controls.nativeVolume, isTrue);
      expect(levels.first, lessThan(.4));
      final previous = levels.last;
      expect(previous, lessThan(system));
      expect(system * rig.backend.gains.last, closeTo(previous * 100, 1e-6));
      levels.clear();
      await _swipe(tester, 510, 76);
      expect(levels.first, lessThan(previous));

      // Android's physical volume buttons have now changed the hardware step.
      system = .9;
      levels.clear();
      await _swipe(tester, 510, 76);
      expect(levels.first, inInclusiveRange(.855, .9));
      await _settle(tester);
    },
  );

  testWidgets('delayed hardware callbacks cannot replay a stale gesture', (
    tester,
  ) async {
    final brightness = Completer<double>();
    final firstVolume = Completer<List<double>>();
    var writes = 0;
    final rig = await _mount(
      tester,
      handler: (call) async {
        switch (call.method) {
          case 'getBrightness':
            return brightness.future;
          case 'getVolume':
            return 0.5;
          case 'setVolume':
            writes++;
            if (writes == 1) return firstVolume.future;
            return <double>[0.5, 90.0];
          default:
            fail('Unexpected call ${call.method}');
        }
      },
    );
    rig.controls.beginGesture(CinemaGestureKind.brightness, rig.player);
    rig.controls.updateGesture(-.3, rig.player);
    rig.controls.beginGesture(CinemaGestureKind.volume, rig.player);
    rig.controls.updateGesture(-.04, rig.player);
    await tester.pump();
    rig.controls.updateGesture(-.01, rig.player);
    await tester.pump();
    expect(writes, 2);
    expect(rig.backend.gains, [90.0]);
    brightness.complete(.7);
    firstVolume.completeError(PlatformException(code: 'obsolete'));
    await tester.pump(const Duration(milliseconds: 30));
    expect(rig.controls.brightness, 1);
    expect(rig.backend.gains, [90.0]);
    await _settle(tester);
  });

  testWidgets(
    'HUD removal preserves brightness but player reset cancels the final write',
    (tester) async {
      final calls = <MethodCall>[];
      final rig = await _mount(
        tester,
        handler: (call) async {
          calls.add(call);
          return call.method == 'getBrightness' ? 0.42 : null;
        },
      );
      expect(calls, isEmpty);
      await _swipe(tester, 118, 66);
      expect(rig.controls.nativeBrightness, isTrue);
      expect(rig.controls.visualDimOpacity, 0);
      expect(calls.first.method, 'getBrightness');
      expect(calls.last.method, 'setBrightness');
      expect(calls.last.arguments, lessThan(.42));
      await _settle(tester);
      expect(calls.last.method, 'setBrightness');
      rig.controls.applyBrightnessTarget(.75);
      rig.controls.reset();
      await tester.pump(const Duration(milliseconds: 40));
      expect(calls.last.method, 'resetBrightness');
      expect(rig.controls.activeKind, isNull);
      rig.controls.reset();
      expect(
        calls.where((call) => call.method == 'resetBrightness'),
        hasLength(1),
      );
    },
  );

  testWidgets('devices without media controls use bounded local volume', (
    tester,
  ) async {
    final rig = await _mount(
      tester,
      handler: (call) async {
        expect(call.method, 'getVolume');
        return null;
      },
    );
    await rig.backend.setVolume(20);
    await _swipe(tester, 499, -76);
    expect(rig.controls.nativeVolume, isFalse);
    expect(rig.backend.gains[1], inInclusiveRange(20, 24.5));
    expect(rig.backend.gains.last, greaterThan(20));
    await _settle(tester);
  });

  testWidgets(
    'a denied Android write changes only the local gain by the swipe delta',
    (tester) async {
      final rig = await _mount(
        tester,
        handler: (call) async {
          if (call.method == 'getVolume') return .2;
          throw PlatformException(code: 'cinema_unavailable');
        },
      );
      rig.controls.beginGesture(CinemaGestureKind.volume, rig.player);
      rig.controls.updateGesture(-.02, rig.player);
      await tester.pump();
      expect(rig.backend.gains.single, closeTo(98, 1e-6));
      expect(rig.controls.volume, closeTo(.98, 1e-6));
      expect(rig.controls.nativeVolume, isFalse);
      await _settle(tester);
    },
  );

  testWidgets('an old theater cannot reset a newer brightness override', (
    tester,
  ) async {
    var resets = 0;
    final rig = await _mount(
      tester,
      handler: (call) async {
        if (call.method == 'getBrightness') return .5;
        if (call.method == 'resetBrightness') resets++;
        return null;
      },
    );
    final second = CinemaDeviceControls();
    addTearDown(second.dispose);
    for (final owner in [rig.controls, second]) {
      owner.beginGesture(CinemaGestureKind.brightness, rig.player);
      owner.updateGesture(.025, rig.player);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 30));
    }
    rig.controls.reset();
    expect(resets, 0);
    second.reset();
    expect(resets, 1);
    await _settle(tester);
  });
}
