import 'dart:async';
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/data/storage/local_shelf_store.dart';
import 'package:shiori/services/player/cinema_host.dart';
import 'package:shiori/ui/player/caption_controls.dart';
import 'package:shiori/ui/player/cinema_controls.dart';
import 'package:shiori/ui/player/cinema_web_transition.dart';
import 'package:shiori_ui/shiori_ui.dart';

class _Player extends PlatformPlayer {
  _Player() : super(configuration: const PlayerConfiguration()) {
    state = state.copyWith(
      duration: const Duration(hours: 2, minutes: 15, seconds: 12),
      position: const Duration(hours: 1, minutes: 2, seconds: 3),
      subtitle: ['Shiori · 字幕 · テスト', ''],
    );
  }

  void clearCue() => subtitleController.add(['', '']);
}

class _Video extends Fake implements VideoController {
  _Video(this.player);

  @override
  final Player player;
  @override
  final notifier = ValueNotifier<PlatformVideoController?>(null);
}

void main() {
  for (final platform in [TargetPlatform.android, TargetPlatform.windows]) {
    testWidgets(
      '$platform HUD at small sizes keeps captions and all actions reachable',
      (tester) async {
        final backend = _Player();
        final controller = _Video(Player(platformPlayer: backend));
        final mode = ValueNotifier(CinemaMode.inline);
        final title = ValueNotifier(
          'EP 26 · 長いタイトル · An unusually long episode title',
        );
        final style = ValueNotifier(const NouveauCaptionStyle());
        addTearDown(backend.dispose);
        addTearDown(controller.notifier.dispose);
        addTearDown(mode.dispose);
        addTearDown(title.dispose);
        addTearDown(style.dispose);
        var captures = 0;
        var floated = 0;
        final seeks = <int>[];

        final video = Video(
          controller: controller,
          wakelock: false,
          subtitleViewConfiguration: const SubtitleViewConfiguration(
            visible: false,
          ),
          controls: (state) => CinemaControls(
            video: state,
            player: controller.player,
            window: mode,
            style: style,
            title: title,
            speed: NouveauCinemaSpeedPopupButton(
              currentRate: 1.75,
              onSelected: (_) {},
            ),
            subtitles: NouveauCinemaSubtitlePopupButton(
              tracks: const [
                NouveauCinemaSubtitleTrack(label: 'English', lang: 'en'),
              ],
              activeIndex: 0,
              onSelected: (_) {},
              onStyle: () {},
            ),
            next: NouveauCinemaNextButton(onPressed: () {}),
            seek: seeks.add,
            capture: (_) => captures++,
            float: (_) => floated++,
          ),
        );
        Widget page(double width) => MaterialApp(
          theme: buildNouveauTheme(
            BotanicalPalette.celadon,
            Brightness.light,
          ).copyWith(platform: platform),
          home: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(1.75)),
            child: Scaffold(
              body: Center(
                child: SizedBox(
                  width: width,
                  height: width * 9 / 16,
                  child: video,
                ),
              ),
            ),
          ),
        );
        await tester.pumpWidget(page(320));
        await tester.pump();
        final captions = find.text('Shiori · 字幕 · テスト');
        expect(captions, findsOneWidget);
        expect(
          tester.widget<Text>(captions).style!.fontSize,
          greaterThanOrEqualTo(15),
        );
        if (platform == TargetPlatform.android) {
          await tester.tapAt(tester.getCenter(find.byType(Video)));
        } else {
          final mouse = await tester.createGesture(
            kind: PointerDeviceKind.mouse,
          );
          await mouse.addPointer();
          addTearDown(mouse.removePointer);
          await mouse.moveTo(tester.getCenter(find.byType(Video)));
        }
        await tester.pump(const Duration(milliseconds: 380));
        await tester.pump(const Duration(milliseconds: 250));
        expect(find.byType(CinemaTransport), findsOneWidget);
        for (final width in [280.0, 320.0, 390.0, 475.0, 600.0, 800.0]) {
          await tester.pumpWidget(page(width));
          await tester.pump(const Duration(milliseconds: 180));
          expect(tester.takeException(), isNull);
          final videoRect = tester.getRect(find.byType(Video));
          if (platform == TargetPlatform.android) {
            final play = tester.getRect(find.byType(MaterialPlayOrPauseButton));
            final cue = tester.getRect(captions);
            final scrub = tester.getTopLeft(find.byType(MaterialSeekBar));
            expect(
              cue.top,
              greaterThanOrEqualTo(play.bottom),
              reason: 'play at $width',
            );
            expect(
              cue.bottom,
              lessThanOrEqualTo(scrub.dy),
              reason: 'seek at $width',
            );
          }
          for (final icon in [
            Icons.photo_camera_outlined,
            Icons.picture_in_picture_alt_outlined,
            Icons.skip_next_rounded,
            Icons.closed_caption_rounded,
          ]) {
            final button = find.byIcon(icon);
            expect(
              button.hitTestable(),
              findsOneWidget,
              reason: '$icon at $width',
            );
            expect(videoRect.contains(tester.getCenter(button)), isTrue);
          }
          expect(find.text('+85s').hitTestable(), findsOneWidget);
          expect(find.text('1.75×').hitTestable(), findsOneWidget);
          expect(
            tester.getBottomLeft(captions).dy,
            lessThan(tester.getTopLeft(find.byType(CinemaTransport)).dy),
          );
        }
        await tester.tap(find.byIcon(Icons.photo_camera_outlined));
        await tester.tap(find.byIcon(Icons.picture_in_picture_alt_outlined));
        expect((captures, floated), (1, 1));
        if (platform == TargetPlatform.android) {
          await tester.tap(find.byIcon(Icons.forward_10_rounded));
          await tester.tap(find.byIcon(Icons.replay_10_rounded));
          expect(seeks, [10, -10]);
        }
        mode.value = CinemaMode.floating;
        await tester.pumpWidget(page(220));
        // media_kit retains the one-shot auto-hide timer for three seconds.
        // It must not remount controls or update the disposed overlay.
        await tester.pump(const Duration(seconds: 4));
        await tester.pumpAndSettle();
        expect(captions, findsOneWidget);
        expect(find.byType(CinemaTransport), findsNothing);
        expect(find.byIcon(Icons.photo_camera_outlined), findsNothing);
        backend.clearCue();
        await tester.pump();
        await tester.pump();
        expect(captions, findsNothing);
        await tester.pumpWidget(const SizedBox());
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );
  }

  test('style storage is independent of other playback settings', () async {
    SharedPreferences.setMockInitialValues({'shiori_caption_style_v1': 'bad'});
    final store = LocalShelfStore();
    await store.init();
    expect(readCaptionStyle(store).size, NouveauCaptionSize.standard);
    await store.saveCaptionStyle(
      size: 'large',
      systemFont: true,
      backdrop: false,
    );
    final style = readCaptionStyle(store);
    expect(style.size, NouveauCaptionSize.large);
    expect(style.systemFont, isTrue);
    expect(style.backdrop, isFalse);
  });

  test('web fallback waits for PiP and cancels a superseded switch', () async {
    final mode = ValueNotifier(CinemaMode.entering);
    final transition = CinemaWebTransition(mode);
    addTearDown(mode.dispose);
    addTearDown(transition.dispose);

    final superseded = transition.waitUntilInline();
    expect(transition.waiting, isTrue);
    mode.value = CinemaMode.floating;
    expect(transition.waiting, isTrue);
    transition.cancel();
    expect(await superseded, isFalse);

    final current = transition.waitUntilInline();
    expect(transition.waiting, isTrue);
    mode.value = CinemaMode.inline;
    expect(await current, isTrue);
    expect(transition.waiting, isFalse);
  });

  testWidgets(
    'web fallback leaves the video fullscreen route after its dialog',
    (tester) async {
      final backend = _Player();
      final controller = _Video(Player(platformPlayer: backend));
      final mode = ValueNotifier(CinemaMode.inline);
      final transition = CinemaWebTransition(mode);
      addTearDown(backend.dispose);
      addTearDown(controller.notifier.dispose);
      addTearDown(mode.dispose);
      addTearDown(transition.dispose);
      late BuildContext inlineHost;
      late BuildContext fullscreenHost;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Video(
              controller: controller,
              wakelock: false,
              onEnterFullscreen: () async => transition.fullscreenEntered(),
              onExitFullscreen: () async => transition.fullscreenExited(),
              controls: (_) => Builder(
                builder: (context) {
                  if (isFullscreen(context)) {
                    fullscreenHost = context;
                    transition.trackFullscreenRoute(ModalRoute.of(context));
                    return const Text('Fullscreen video');
                  }
                  inlineHost = context;
                  return const Text('Inline video');
                },
              ),
            ),
          ),
        ),
      );
      await enterFullscreen(inlineHost);
      await tester.pumpAndSettle();
      expect(find.text('Fullscreen video'), findsOneWidget);

      unawaited(
        showDialog<void>(
          context: fullscreenHost,
          builder: (_) => const AlertDialog(content: Text('Screenshot dialog')),
        ),
      );
      await tester.pumpAndSettle();
      final fallback = transition.waitUntilInline();
      expect(transition.waiting, isTrue);
      expect(find.text('Screenshot dialog'), findsOneWidget);

      Navigator.of(fullscreenHost).pop();
      await tester.pumpAndSettle();
      expect(transition.waiting, isFalse);
      expect(await fallback, isTrue);
      expect(find.text('Fullscreen video'), findsNothing);
      expect(find.text('Inline video'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('multiline subtitles fit a mini player with extra-large text', (
    tester,
  ) async {
    final style = ValueNotifier(const NouveauCaptionStyle());
    addTearDown(style.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 285,
            child: SingleChildScrollView(child: CaptionControls(style: style)),
          ),
        ),
      ),
    );
    for (final option in ['System', 'Extra large', 'Outline']) {
      await tester.ensureVisible(find.text(option));
      await tester.tap(find.text(option));
      await tester.pumpAndSettle();
    }
    expect(style.value.systemFont, isTrue);
    expect(style.value.size, NouveauCaptionSize.extraLarge);
    expect(style.value.backdrop, isFalse);
    const cue = 'One very long caption / テスト\n两行或更多字幕的显示效果\nA third line';
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: SizedBox(
            width: 214,
            height: 120,
            child: NouveauCinemaCaption(
              cue: cue,
              style: style.value,
              pip: true,
            ),
          ),
        ),
      ),
    );
    expect(
      tester
          .getRect(find.byType(NouveauCinemaCaption))
          .contains(tester.getBottomRight(find.text(cue))),
      isTrue,
    );
    expect(tester.takeException(), isNull);
  });
}
