import 'dart:async';
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/data/storage/local_shelf_store.dart';
import 'package:shiori/models/anime_models.dart' show EpisodeItem;
import 'package:shiori/models/playback_sections.dart';
import 'package:shiori/services/player/cinema_host.dart';
import 'package:shiori/services/player/section_skip.dart';
import 'package:shiori/ui/player/caption_controls.dart';
import 'package:shiori/ui/player/cinema_controls.dart';
import 'package:shiori/ui/player/cinema_swipe_seek.dart';
import 'package:shiori/ui/player/cinema_web_transition.dart';
import 'package:shiori/ui/player/player_overlays.dart';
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

  void updateTimeline() {
    state = state.copyWith(
      duration: const Duration(hours: 3),
      position: const Duration(minutes: 70),
      buffer: const Duration(minutes: 75),
    );
    durationController.add(state.duration);
    bufferController.add(state.buffer);
    positionController.add(state.position);
  }
}

class _Video extends Fake implements VideoController {
  _Video(this.player);

  @override
  final Player player;
  @override
  final notifier = ValueNotifier<PlatformVideoController?>(null);
}

void main() {
  for (final platform in [
    TargetPlatform.android,
    TargetPlatform.iOS,
    TargetPlatform.windows,
  ]) {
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
            onEpisodes: (_) {},
            seek: seeks.add,
            seekTo: controller.player.seek,
            capture: (_) => captures++,
            float: (_) => floated++,
            onToggleInfo: () {},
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
        // The info shortcut's Focus must not claim the cue for the entire video.
        expect(
          tester.getSemantics(captions).rect.size,
          tester.getSize(captions),
        );
        expect(
          tester.widget<Text>(captions).style!.fontSize,
          greaterThanOrEqualTo(15),
        );
        if (platform != TargetPlatform.windows) {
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
          final mobile = platform != TargetPlatform.windows;
          final play = find.byType(NouveauCinemaPlayPauseButton);
          final time = find.byType(NouveauCinemaPositionIndicator);
          final full = find.byType(NouveauCinemaFullscreenButton);
          expect(full.hitTestable(), findsOneWidget);
          expect(find.text('01:02:03 / 02:15:12'), findsOneWidget);
          final scrub = tester.getRect(find.byType(NouveauCinemaSeekBar));
          final transport = tester.getRect(find.byType(CinemaTransport));
          final next = tester.getCenter(find.byIcon(Icons.skip_next_rounded));
          expect(play.hitTestable(), findsOneWidget);
          expect(transport.contains(tester.getCenter(play)), isTrue);
          expect(transport.contains(next), isTrue);
          expect(next.dx, greaterThan(tester.getCenter(play).dx));
          expect(next.dx, lessThan(tester.getTopLeft(time).dx));
          expect(
            tester.getCenter(full).dx,
            greaterThan(
              tester.getCenter(find.byIcon(Icons.closed_caption_rounded)).dx,
            ),
          );
          expect(
            tester.getBottomLeft(captions).dy,
            lessThanOrEqualTo(scrub.top + (mobile ? 4 : 0)),
          );
          expect(scrub.bottom, closeTo(transport.top, 0.1));
          expect(transport.height, lessThanOrEqualTo(44));
          if (mobile && width >= 600) {
            final theme = tester
                .widget<NouveauCinemaSeekBar>(find.byType(NouveauCinemaSeekBar))
                .style!;
            final track =
                scrub.center.dy +
                theme.touchTrackAlignment.y *
                    (scrub.height - theme.trackHeight) /
                    2;
            expect(scrub.height, greaterThanOrEqualTo(36));
            expect(transport.center.dy - track, lessThanOrEqualTo(31));
          }
          for (final icon in [
            if (!mobile) Icons.photo_camera_outlined,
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
          expect(find.text('85').hitTestable(), findsOneWidget);
          if (mobile) {
            expect(find.byIcon(Icons.photo_camera_outlined), findsNothing);
            expect(find.byIcon(Icons.lock_open_rounded), findsNothing);
            expect(find.byIcon(Icons.forward_10_rounded), findsNothing);
            expect(find.byType(NouveauCinemaEpisodesButton), findsNothing);
            expect(find.text(title.value), findsNothing);
          }
          expect(find.text('1.75×').hitTestable(), findsOneWidget);
          expect(
            tester.getBottomLeft(captions).dy,
            lessThan(tester.getTopLeft(find.byType(CinemaTransport)).dy),
          );
        }
        await tester.tap(find.byIcon(Icons.picture_in_picture_alt_outlined));
        expect(floated, 1);
        if (platform == TargetPlatform.windows) {
          await tester.tap(find.byIcon(Icons.photo_camera_outlined));
          expect(captures, 1);
          await tester.tap(find.byIcon(Icons.forward_10_rounded));
          await tester.tap(find.byIcon(Icons.replay_10_rounded));
          expect(seeks, [10, -10]);
        }
        await tester.tap(find.text('85'));
        expect(seeks.last, 85);
        mode.value = CinemaMode.floating;
        await tester.pumpWidget(page(220));
        // A pending auto-hide timer must not remount controls in PiP.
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

  test(
    'playback speed storage persists global rate and validates bounds',
    () async {
      SharedPreferences.setMockInitialValues({
        'shiori_playback_rate_v1': 'bad',
      });
      final store = LocalShelfStore();
      await store.init();
      expect(store.loadPlaybackRate(), 1.0);
      expect(store.loadRememberPlaybackRate(), isTrue);

      await store.savePlaybackRate(2.5);
      expect(store.loadPlaybackRate(), 2.5);

      await store.savePlaybackRate(99.0);
      expect(store.loadPlaybackRate(), LocalShelfStore.maxPlaybackRate);

      await store.savePlaybackRate(0.01);
      expect(store.loadPlaybackRate(), LocalShelfStore.minPlaybackRate);

      await store.saveRememberPlaybackRate(false);
      expect(store.loadRememberPlaybackRate(), isFalse);
    },
  );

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

  testWidgets(
    'seekbar follows playback and palette without rebuilding the transport',
    (tester) async {
      final backend = _Player();
      final controller = _Video(Player(platformPlayer: backend));
      final mode = ValueNotifier(CinemaMode.inline);
      final style = ValueNotifier(const NouveauCaptionStyle());
      final title = ValueNotifier('Frieren');
      addTearDown(backend.dispose);
      addTearDown(controller.notifier.dispose);
      addTearDown(mode.dispose);
      addTearDown(style.dispose);
      addTearDown(title.dispose);

      Widget buildWith(BotanicalPalette palette) => MaterialApp(
        theme: buildNouveauTheme(palette, Brightness.dark),
        home: Scaffold(
          body: SizedBox(
            width: 640,
            height: 360,
            child: Video(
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
                speed: const SizedBox.shrink(),
                subtitles: const SizedBox.shrink(),
                next: const SizedBox.shrink(),
                seek: (_) {},
                seekTo: controller.player.seek,
                capture: (_) {},
                float: (_) {},
              ),
            ),
          ),
        ),
      );

      final celadonAccent = NouveauPalette.of(
        BotanicalPalette.celadon,
        Brightness.dark,
      ).cinemaAccent;
      final azureAccent = NouveauPalette.of(
        BotanicalPalette.azure,
        Brightness.dark,
      ).cinemaAccent;
      expect(celadonAccent, isNot(equals(azureAccent)));

      final bar = find.byType(NouveauCinemaSeekBar);
      await tester.pumpWidget(buildWith(BotanicalPalette.celadon));
      await tester.pump();
      await tester.tapAt(tester.getCenter(find.byType(Video)));
      await tester.pump(const Duration(milliseconds: 380));
      await tester.pumpAndSettle();
      final celadon = tester.widget<NouveauCinemaSeekBar>(bar).style!;
      expect(celadon.accent, celadonAccent);
      expect(celadon.buffered, celadonAccent.withValues(alpha: .30));
      expect(celadon.accent, isNot(equals(NouveauColors.cinemaGold)));

      final transport = tester.widget(find.byType(CinemaTransport));
      backend.updateTimeline();
      await tester.pump();
      await tester.pump();
      final updated = tester.widget<NouveauCinemaSeekBar>(bar);
      expect(updated.duration, backend.state.duration);
      expect(updated.position, backend.state.position);
      expect(updated.buffered, backend.state.buffer);
      expect(find.text('01:10:00 / 03:00:00'), findsOneWidget);
      expect(tester.widget(find.byType(CinemaTransport)), same(transport));

      await tester.pumpWidget(buildWith(BotanicalPalette.azure));
      await tester.pumpAndSettle();
      final azure = tester.widget<NouveauCinemaSeekBar>(bar).style!;
      expect(azure.accent, azureAccent);
      expect(azure.buffered, azureAccent.withValues(alpha: .30));
      expect(azure.accent, isNot(equals(NouveauColors.cinemaGold)));
      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'mobile fullscreen shows title, subtitle, clock, episodes button, and active more dot',
    (tester) async {
      final backend = _Player();
      final controller = _Video(Player(platformPlayer: backend));
      final mode = ValueNotifier(CinemaMode.inline);
      final style = ValueNotifier(const NouveauCaptionStyle());
      final title = ValueNotifier('葬送的芙莉莲');
      final subtitle = ValueNotifier('08 · 葬送的芙莉莲');
      final moreActive = ValueNotifier(true);
      addTearDown(backend.dispose);
      addTearDown(controller.notifier.dispose);
      addTearDown(mode.dispose);
      addTearDown(style.dispose);
      addTearDown(title.dispose);
      addTearDown(subtitle.dispose);
      addTearDown(moreActive.dispose);
      var episodesOpened = 0;
      var moreOpened = 0;

      await tester.pumpWidget(
        MaterialApp(
          theme: buildNouveauTheme(
            BotanicalPalette.celadon,
            Brightness.dark,
          ).copyWith(platform: TargetPlatform.android),
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 640,
                height: 360,
                child: Video(
                  controller: controller,
                  wakelock: false,
                  onEnterFullscreen: () async {},
                  onExitFullscreen: () async {},
                  subtitleViewConfiguration: const SubtitleViewConfiguration(
                    visible: false,
                  ),
                  controls: (state) => CinemaControls(
                    video: state,
                    player: controller.player,
                    window: mode,
                    style: style,
                    title: title,
                    subtitle: subtitle,
                    clockText: '21:45',
                    speed: const SizedBox.shrink(),
                    subtitles: const SizedBox.shrink(),
                    next: const SizedBox.shrink(),
                    seek: (_) {},
                    seekTo: controller.player.seek,
                    capture: (_) {},
                    float: (_) {},
                    onEpisodes: (_) => episodesOpened++,
                    onMore: (_) => moreOpened++,
                    moreActive: moreActive,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await enterFullscreen(tester.element(find.byType(CinemaControls)));
      await tester.pumpAndSettle();
      await tester.tapAt(tester.getCenter(find.byType(Video)));
      await tester.pump(const Duration(milliseconds: 350));

      expect(find.text('葬送的芙莉莲'), findsOneWidget);
      expect(find.text('08 · 葬送的芙莉莲'), findsOneWidget);
      expect(find.text('21:45'), findsOneWidget);
      expect(
        find.byIcon(Icons.photo_camera_outlined).hitTestable(),
        findsOneWidget,
      );
      expect(
        find.byIcon(Icons.lock_open_rounded).hitTestable(),
        findsOneWidget,
      );
      expect(find.byIcon(Icons.forward_10_rounded), findsNothing);
      expect(find.byIcon(Icons.replay_10_rounded), findsNothing);
      expect(find.text('85'), findsOneWidget);
      expect(find.byType(NouveauCinemaEpisodesButton), findsOneWidget);
      final moreButton = tester.widget<NouveauCinemaMoreButton>(
        find.byType(NouveauCinemaMoreButton),
      );
      expect(moreButton.active, isTrue);

      await tester.tap(find.byType(NouveauCinemaEpisodesButton));
      await tester.tap(find.byType(NouveauCinemaMoreButton));
      expect((episodesOpened, moreOpened), (1, 1));
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('CinemaDeviceControls clamps sudden jumps and exposes dimmer', (
    tester,
  ) async {
    final backend = _Player();
    final player = Player(platformPlayer: backend);
    final controls = CinemaDeviceControls(usePlatformChannel: false);
    addTearDown(backend.dispose);
    addTearDown(controls.dispose);

    expect(controls.brightness, 1.0);
    expect(controls.volume, 1.0);
    final initialDim = controls.visualDimOpacity;
    expect(initialDim, 0.0);

    controls.applyBrightnessTarget(0.0);
    expect(controls.brightness, closeTo(0.955, 1e-6));
    expect(controls.activeKind, CinemaGestureKind.brightness);
    expect(controls.visualDimOpacity, greaterThan(initialDim));

    controls.applyVolumeTarget(0.0, player);
    expect(controls.volume, closeTo(0.955, 1e-6));
    expect(controls.activeKind, CinemaGestureKind.volume);

    await tester.pump(const Duration(seconds: 1));
    expect(controls.activeKind, isNull);
  });

  testWidgets(
    'vertical swipe gestures adjust brightness on left and volume on right',
    (tester) async {
      final backend = _Player();
      final controller = _Video(Player(platformPlayer: backend));
      final mode = ValueNotifier(CinemaMode.inline);
      final style = ValueNotifier(const NouveauCaptionStyle());
      final title = ValueNotifier('Gesture Test');
      final deviceControls = CinemaDeviceControls(usePlatformChannel: false);
      addTearDown(backend.dispose);
      addTearDown(controller.notifier.dispose);
      addTearDown(mode.dispose);
      addTearDown(style.dispose);
      addTearDown(title.dispose);
      addTearDown(deviceControls.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildNouveauTheme(
            BotanicalPalette.azure,
            Brightness.dark,
          ).copyWith(platform: TargetPlatform.android),
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 640,
                height: 360,
                child: Video(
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
                    speed: const SizedBox.shrink(),
                    subtitles: const SizedBox.shrink(),
                    next: const SizedBox.shrink(),
                    seek: (_) {},
                    seekTo: controller.player.seek,
                    capture: (_) {},
                    float: (_) {},
                    deviceControls: deviceControls,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      await tester.timedDragFrom(
        const Offset(120, 120),
        const Offset(0, 140),
        const Duration(milliseconds: 240),
      );
      await tester.pump();
      expect(deviceControls.brightness, lessThan(1.0));
      expect(find.byType(NouveauCinemaGestureHud), findsOneWidget);
      expect(find.text('Brightness'), findsOneWidget);

      await tester.timedDragFrom(
        const Offset(520, 120),
        const Offset(0, 140),
        const Duration(milliseconds: 240),
      );
      await tester.pump();
      expect(deviceControls.volume, lessThan(1.0));
      expect(find.byType(NouveauCinemaGestureHud), findsOneWidget);
      expect(find.text('Volume'), findsOneWidget);

      // Let the gesture HUD timer settle.
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(NouveauCinemaGestureHud), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('player info overlay renders live stream stats and closes', (
    tester,
  ) async {
    final backend = _Player();
    backend.state = backend.state.copyWith(
      width: 1920,
      height: 1080,
      rate: 1.25,
      buffer: const Duration(hours: 1, minutes: 2, seconds: 25),
      track: const Track(
        video: VideoTrack(
          '1',
          'Main',
          'jpn',
          codec: 'hevc',
          decoder: 'h265',
          fps: 23.976,
          bitrate: 4500000,
        ),
        audio: AudioTrack(
          '1',
          'AAC',
          'jpn',
          codec: 'aac',
          samplerate: 48000,
          channelscount: 2,
          bitrate: 192000,
        ),
      ),
    );
    final controller = _Video(Player(platformPlayer: backend));
    final mode = ValueNotifier(CinemaMode.inline);
    final style = ValueNotifier(const NouveauCaptionStyle());
    final title = ValueNotifier('Stats Test');
    final showInfo = ValueNotifier(false);
    addTearDown(backend.dispose);
    addTearDown(controller.notifier.dispose);
    addTearDown(mode.dispose);
    addTearDown(style.dispose);
    addTearDown(title.dispose);
    addTearDown(showInfo.dispose);

    await tester.pumpWidget(
      MaterialApp(
        theme: buildNouveauTheme(BotanicalPalette.celadon, Brightness.dark),
        home: Scaffold(
          body: SizedBox(
            width: 640,
            height: 360,
            child: Video(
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
                speed: const SizedBox.shrink(),
                subtitles: const SizedBox.shrink(),
                next: const SizedBox.shrink(),
                seek: (_) {},
                seekTo: controller.player.seek,
                capture: (_) {},
                float: (_) {},
                showInfo: showInfo,
                onToggleInfo: () => showInfo.value = !showInfo.value,
                sourceLabelBuilder: (_) => 'Girigiri · HLS',
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byType(NouveauCinemaInfoOverlay), findsNothing);

    showInfo.value = true;
    await tester.pump();
    expect(find.byType(NouveauCinemaInfoOverlay), findsOneWidget);
    expect(find.textContaining('1920×1080'), findsOneWidget);
    expect(find.textContaining('23.98 fps'), findsOneWidget);
    expect(find.textContaining('hevc'), findsOneWidget);
    expect(find.textContaining('4.50 Mbps'), findsOneWidget);
    expect(find.textContaining('Girigiri · HLS'), findsOneWidget);
    expect(find.textContaining('1.25×'), findsOneWidget);

    await tester.tap(
      find.descendant(
        of: find.byType(NouveauCinemaInfoOverlay),
        matching: find.byType(IconButton),
      ),
    );
    await tester.pump();
    expect(showInfo.value, isFalse);
    expect(find.byType(NouveauCinemaInfoOverlay), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'showCinemaEpisodesSheet groups >30 episodes into range chips and selects',
    (tester) async {
      final episodes = [
        for (var i = 1; i <= 36; i++)
          EpisodeItem(
            number: i,
            title: 'Episode $i',
            watchUrl: 'https://example.com/ep/$i',
          ),
      ];
      String? selectedUrl;

      await tester.pumpWidget(
        MaterialApp(
          theme: buildNouveauTheme(BotanicalPalette.celadon, Brightness.dark),
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => showCinemaEpisodesSheet(
                  context,
                  episodes: episodes,
                  currentEpisode: 8,
                  watchedEpisodes: const {1, 2, 7},
                  onSelect: (url) => selectedUrl = url,
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(find.text('1–30'), findsOneWidget);
      expect(find.text('31–36'), findsOneWidget);

      await tester.tap(find.text('31–36'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('32'));
      await tester.pumpAndSettle();
      expect(selectedUrl, 'https://example.com/ep/32');
      expect(find.text('31–36'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'showCinemaMoreSheet toggles info, aspect ratio, and sleep timer presets/custom',
    (tester) async {
      final sleepTimer = ValueNotifier(const SleepTimerState());
      final showInfo = ValueNotifier(false);
      final videoFit = ValueNotifier(BoxFit.contain);
      addTearDown(sleepTimer.dispose);
      addTearDown(showInfo.dispose);
      addTearDown(videoFit.dispose);
      final picked = <(SleepTimerMode, Duration?)>[];

      await tester.pumpWidget(
        MaterialApp(
          theme: buildNouveauTheme(BotanicalPalette.azure, Brightness.dark),
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => showCinemaMoreSheet(
                  context,
                  sleepTimer: sleepTimer,
                  onSelectSleepTimer: (mode, {customDuration}) {
                    picked.add((mode, customDuration));
                    sleepTimer.value = SleepTimerState(
                      mode: mode,
                      remaining: customDuration ?? mode.presetDuration,
                    );
                  },
                  showInfo: showInfo,
                  onShowInfoChanged: (value) => showInfo.value = value,
                  videoFit: videoFit,
                  onVideoFitChanged: (fit) => videoFit.value = fit,
                ),
                child: const Text('More'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('More'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Player info'));
      await tester.pumpAndSettle();
      expect(showInfo.value, isTrue);

      await tester.tap(find.text('Crop'));
      await tester.pumpAndSettle();
      expect(videoFit.value, BoxFit.cover);

      await tester.tap(find.text('Sleep timer'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('15 min'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('After ep'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Custom'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '42');
      await tester.tap(find.text('Start'));
      await tester.pumpAndSettle();

      expect(picked, const [
        (SleepTimerMode.minutes15, null),
        (SleepTimerMode.afterEpisode, null),
        (SleepTimerMode.custom, Duration(minutes: 42)),
      ]);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'right-edge screenshot and screen lock block gestures, intercept back, and restore HUD on unlock',
    (tester) async {
      final backend = _Player();
      final controller = _Video(Player(platformPlayer: backend));
      final mode = ValueNotifier(CinemaMode.inline);
      final style = ValueNotifier(const NouveauCaptionStyle());
      final title = ValueNotifier('Lock Test');
      final locked = ValueNotifier(false);
      final deviceControls = CinemaDeviceControls(usePlatformChannel: false);
      final swipeSeeks = <Duration>[];
      final swipeSeek = CinemaSwipeSeek(
        player: controller.player,
        available: () => !locked.value,
        seekTo: swipeSeeks.add,
      );
      addTearDown(backend.dispose);
      addTearDown(controller.notifier.dispose);
      addTearDown(mode.dispose);
      addTearDown(style.dispose);
      addTearDown(title.dispose);
      addTearDown(locked.dispose);
      addTearDown(deviceControls.dispose);
      addTearDown(swipeSeek.dispose);

      var captures = 0;
      late NavigatorState nav;

      await tester.pumpWidget(
        MaterialApp(
          theme: buildNouveauTheme(
            BotanicalPalette.celadon,
            Brightness.dark,
          ).copyWith(platform: TargetPlatform.android),
          home: Builder(
            builder: (context) {
              nav = Navigator.of(context);
              return Scaffold(
                body: Center(
                  child: ElevatedButton(
                    onPressed: () {
                      nav.push(
                        MaterialPageRoute<void>(
                          builder: (_) => Scaffold(
                            body: Center(
                              child: SizedBox(
                                width: 640,
                                height: 360,
                                child: Video(
                                  controller: controller,
                                  onEnterFullscreen: () async {},
                                  onExitFullscreen: () async {},
                                  wakelock: false,
                                  subtitleViewConfiguration:
                                      const SubtitleViewConfiguration(
                                        visible: false,
                                      ),
                                  controls: (state) => CinemaControls(
                                    video: state,
                                    player: controller.player,
                                    window: mode,
                                    style: style,
                                    title: title,
                                    speed: const SizedBox.shrink(),
                                    subtitles: const SizedBox.shrink(),
                                    next: const SizedBox.shrink(),
                                    seek: (_) {},
                                    seekTo: controller.player.seek,
                                    capture: (_) => captures++,
                                    float: (_) {},
                                    deviceControls: deviceControls,
                                    swipeSeek: swipeSeek,
                                    locked: locked,
                                    onLockChanged: (value) =>
                                        locked.value = value,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                    child: const Text('Open Player'),
                  ),
                ),
              );
            },
          ),
        ),
      );

      await tester.tap(find.text('Open Player'));
      await tester.pumpAndSettle();

      await enterFullscreen(tester.element(find.byType(CinemaControls)));
      await tester.pumpAndSettle();

      // Reveal HUD with a tap on the video surface.
      await tester.tapAt(tester.getCenter(find.byType(Video)));
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump(const Duration(milliseconds: 250));

      final videoRect = tester.getRect(find.byType(Video));
      final shotFinder = find.byIcon(Icons.photo_camera_outlined);
      final lockFinder = find.byIcon(Icons.lock_open_rounded);
      expect(shotFinder.hitTestable(), findsOneWidget);
      expect(lockFinder.hitTestable(), findsOneWidget);

      // Both controls live on the right edge, with lock below screenshot.
      final shotCenter = tester.getCenter(shotFinder);
      final lockCenterBefore = tester.getCenter(lockFinder);
      expect(shotCenter.dx, greaterThan(videoRect.center.dx + 200));
      expect(lockCenterBefore.dx, closeTo(shotCenter.dx, 1.0));
      expect(lockCenterBefore.dy, greaterThan(shotCenter.dy));

      // Tapping right-edge screenshot must not trigger swipe double-tap seek.
      await tester.tap(shotFinder);
      await tester.pump();
      expect(captures, 1);
      expect(swipeSeeks, isEmpty);

      // Lock the screen: top/bottom HUD and screenshot disappear, captions remain,
      // and unlock button stays at the exact same vertical spot.
      await tester.tap(lockFinder);
      await tester.pump(const Duration(milliseconds: 220));
      expect(locked.value, isTrue);
      expect(find.byType(CinemaTransport), findsNothing);
      expect(find.byIcon(Icons.photo_camera_outlined), findsNothing);
      expect(find.text('Shiori · 字幕 · テスト'), findsOneWidget);

      final unlockFinder = find.byIcon(Icons.lock_rounded);
      expect(unlockFinder.hitTestable(), findsOneWidget);
      expect(
        tester.getCenter(unlockFinder).dy,
        closeTo(lockCenterBefore.dy, 1.0),
      );

      // Unlock button auto-hides after 2 seconds while locked.
      await tester.pump(const Duration(seconds: 2, milliseconds: 250));
      expect(unlockFinder.hitTestable(), findsNothing);

      // Gestures (brightness/volume vertical drag & horizontal swipe) are blocked.
      await tester.timedDragFrom(
        videoRect.centerLeft + const Offset(60, 0),
        const Offset(0, 120),
        const Duration(milliseconds: 200),
      );
      await tester.timedDragFrom(
        videoRect.center,
        const Offset(140, 0),
        const Duration(milliseconds: 200),
      );
      await tester.pump();
      expect(deviceControls.brightness, 1.0);
      expect(deviceControls.volume, 1.0);
      expect(swipeSeeks, isEmpty);
      expect(find.byType(NouveauCinemaGestureHud), findsNothing);

      // Wait for gesture-triggered unlock hint to hide, then test back press interception.
      await tester.pump(const Duration(seconds: 3, milliseconds: 250));
      expect(unlockFinder.hitTestable(), findsNothing);

      await nav.maybePop();
      await tester.pump(const Duration(milliseconds: 220));
      expect(find.byType(CinemaControls), findsOneWidget);
      expect(find.text('Open Player'), findsNothing);
      expect(unlockFinder.hitTestable(), findsOneWidget);
      expect(find.text('Screen locked · tap right to unlock'), findsOneWidget);

      // Tap unlock button -> restores HUD immediately and re-enables back navigation.
      await tester.tap(find.byTooltip('Unlock screen'));
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pump(const Duration(milliseconds: 250));
      expect(locked.value, isFalse);
      expect(find.byType(CinemaTransport), findsOneWidget);
      expect(
        find.byIcon(Icons.photo_camera_outlined).hitTestable(),
        findsOneWidget,
      );
      expect(
        find.byIcon(Icons.lock_open_rounded).hitTestable(),
        findsOneWidget,
      );

      await exitFullscreen(tester.element(find.byType(CinemaControls)));
      await tester.pumpAndSettle();
      await nav.maybePop();
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      expect(find.byType(CinemaControls), findsNothing);
      expect(find.text('Open Player'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'OP/ED skip hint anchors bottom-left above timeline and lifts captions cleanly',
    (tester) async {
      final backend = _Player();
      final controller = _Video(Player(platformPlayer: backend));
      final mode = ValueNotifier(CinemaMode.inline);
      final title = ValueNotifier('EP 01');
      final style = ValueNotifier(const NouveauCaptionStyle());
      final skips = SectionSkip()
        ..configure(
          duration: const Duration(minutes: 24),
          settings: const SkipSettings(songs: SkipMode.automatic),
          sections: [
            (
              kind: SectionKind.opening,
              start: const Duration(seconds: 10),
              end: const Duration(seconds: 100),
              source: SectionSource.chapter,
            ),
          ],
        );
      addTearDown(backend.dispose);
      addTearDown(controller.notifier.dispose);
      addTearDown(mode.dispose);
      addTearDown(title.dispose);
      addTearDown(style.dispose);
      addTearDown(skips.dispose);

      var activated = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: buildNouveauTheme(BotanicalPalette.coralRose, Brightness.dark),
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 640,
                height: 360,
                child: Video(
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
                      currentRate: 1.0,
                      onSelected: (_) {},
                    ),
                    subtitles: NouveauCinemaSubtitlePopupButton(
                      tracks: const [],
                      activeIndex: 0,
                      onSelected: (_) {},
                      onStyle: () {},
                    ),
                    next: NouveauCinemaNextButton(onPressed: () {}),
                    skips: skips,
                    onSection: () => activated++,
                    seek: (_) {},
                    seekTo: controller.player.seek,
                    capture: (_) {},
                    float: (_) {},
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      // Trigger countdown prompt with bars hidden first.
      skips.sample(
        now: const Duration(seconds: 6),
        position: const Duration(seconds: 6),
        visible: true,
        playing: true,
        rate: 1,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      final videoRect = tester.getRect(find.byType(Video));
      final hintHidden = find.text('Skipping intro in 5s');
      expect(hintHidden, findsOneWidget);
      final hintRectHidden = tester.getRect(hintHidden);
      final captionFinder = find.text('Shiori · 字幕 · テスト');
      final captionHiddenRect = tester.getRect(captionFinder);
      expect(hintRectHidden.left, lessThan(videoRect.center.dx));
      expect(hintRectHidden.top, greaterThan(videoRect.center.dy));
      expect(captionHiddenRect.bottom, lessThanOrEqualTo(hintRectHidden.top));

      // Reveal bars -> skip hint moves above seek bar / play-pause button.
      await tester.tapAt(videoRect.center);
      await tester.pump(const Duration(milliseconds: 380));
      await tester.pump(const Duration(milliseconds: 250));
      final hintRectShown = tester.getRect(hintHidden);
      final scrubRect = tester.getRect(find.byType(NouveauCinemaSeekBar));
      final playRect = tester.getRect(
        find.byType(NouveauCinemaPlayPauseButton),
      );
      final captionShownRect = tester.getRect(captionFinder);
      expect(hintRectShown.bottom, lessThan(scrubRect.top));
      expect(hintRectShown.bottom, lessThan(playRect.top));
      expect(hintRectShown.bottom, lessThan(hintRectHidden.bottom));
      expect(hintRectShown.left, lessThan(videoRect.center.dx));
      expect(captionShownRect.bottom, lessThanOrEqualTo(hintRectShown.top));

      // Tap countdown -> dismisses it.
      await tester.tap(hintHidden);
      await tester.pump();
      expect(skips.value, isNull);

      // Re-arm and switch to manual offer -> tap triggers onSection.
      skips.manualSeek();
      skips.sample(
        now: const Duration(seconds: 20),
        position: const Duration(seconds: 20),
        visible: true,
        playing: true,
        rate: 1,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      final offer = find.text('Skip intro');
      expect(offer, findsOneWidget);
      await tester.tap(offer);
      expect(activated, 1);
      expect(tester.takeException(), isNull);
    },
  );
}
