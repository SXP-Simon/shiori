import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/anilist/common.dart';
import 'package:shiori/ui/anilist/images.dart';
import 'package:shiori_ui/shiori_ui.dart';

class _SignedIn extends AppController {
  @override
  bool get isAniListAuthenticated => true;
}

double _contrast(Color foreground, Color background) {
  final a = Color.alphaBlend(foreground, background).computeLuminance();
  final b = background.computeLuminance();
  return (math.max(a, b) + .05) / (math.min(a, b) + .05);
}

Color _pillBackground(WidgetTester tester, Finder label, Color surface) {
  final pill = tester.widget<Container>(
    find.ancestor(of: label, matching: find.byType(Container)).first,
  );
  return Color.alphaBlend((pill.decoration! as BoxDecoration).color!, surface);
}

void main() {
  testWidgets('selected AniList favorites stay readable on every palette', (
    tester,
  ) async {
    final controller = _SignedIn();
    addTearDown(controller.dispose);
    final platform = tester.binding.platformDispatcher;
    addTearDown(platform.clearPlatformBrightnessTestValue);
    for (final brightness in Brightness.values) {
      platform.platformBrightnessTestValue = brightness == Brightness.light
          ? Brightness.dark
          : Brightness.light;
      for (final palette in BotanicalPalette.values) {
        final theme = buildNouveauTheme(palette, brightness);
        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            themeAnimationDuration: Duration.zero,
            home: Scaffold(
              body: AniListFavouriteButton(
                controller: controller,
                ref: const AniListRef(
                  kind: AniListKind.anime,
                  id: 17,
                  name: 'Example',
                  isFavourite: true,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final label = find.text('Favorited');
        final background = _pillBackground(
          tester,
          label,
          theme.colorScheme.surface,
        );
        final icon = tester.widget<Icon>(find.byIcon(Icons.favorite_rounded));
        final reason = '$palette, $brightness';
        expect(
          _contrast(tester.widget<Text>(label).style!.color!, background),
          greaterThanOrEqualTo(4.5),
          reason: reason,
        );
        expect(
          _contrast(icon.color!, background),
          greaterThanOrEqualTo(3),
          reason: reason,
        );
      }
    }
  });

  for (final private in [false, true]) {
    testWidgets(
      'dark gallery owns both bars until dismissed (private: $private)',
      (tester) async {
        final controller = _SignedIn();
        addTearDown(controller.dispose);
        tester.binding.platformDispatcher.platformBrightnessTestValue =
            Brightness.dark;
        addTearDown(
          tester.binding.platformDispatcher.clearPlatformBrightnessTestValue,
        );
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(390, 780);
        tester.view.padding = tester.view.viewPadding = const FakeViewPadding(
          top: 24,
          bottom: 18,
        );
        addTearDown(tester.view.reset);
        const url = 'https://example.invalid/portrait';
        final key = await const ResizeImage(
          NetworkImage(url),
          width: 3072,
          height: 3072,
          policy: ResizeImagePolicy.fit,
        ).obtainKey(ImageConfiguration.empty);
        final frame = Completer<ImageInfo>();
        final cache = PaintingBinding.instance.imageCache;
        cache.putIfAbsent(
          key,
          () => OneFrameImageStreamCompleter(frame.future),
        );
        addTearDown(() => cache.evict(key));

        await tester.pumpWidget(
          MaterialApp(
            theme: buildNouveauTheme(BotanicalPalette.iris, Brightness.light),
            themeMode: ThemeMode.light,
            builder: (context, child) => AnnotatedRegion<SystemUiOverlayStyle>(
              value: nouveauSystemBars(Brightness.light),
              child: child!,
            ),
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => showAniListImage(
                    context,
                    url,
                    'Portrait',
                    privateSession: private ? controller.aniListSession : null,
                  ),
                  child: const Text('View image'),
                ),
              ),
            ),
          ),
        );

        void expectIcons(Brightness icons) {
          final layer = tester.binding.renderViews.single.debugLayer!;
          final top = layer.find<SystemUiOverlayStyle>(const Offset(195, 12));
          final bottom = layer.find<SystemUiOverlayStyle>(
            const Offset(195, 771),
          );
          expect(top?.statusBarIconBrightness, icons);
          expect(bottom?.systemNavigationBarIconBrightness, icons);
          expect(
            top?.statusBarBrightness,
            icons == Brightness.light ? Brightness.dark : Brightness.light,
          );
        }

        expectIcons(Brightness.dark);
        await tester.tap(find.text('View image'));
        await tester.pump();
        frame.completeError(StateError('offline'));
        await tester.pumpAndSettle();
        expectIcons(Brightness.light);
        final close = find.byTooltip('Close');
        expect(tester.getTopLeft(close).dy, greaterThanOrEqualTo(24));
        // The title may be drawn directly over white artwork.
        final title = find.text('Portrait');
        final background = _pillBackground(tester, title, Colors.white);
        expect(
          _contrast(tester.widget<Text>(title).style!.color!, background),
          greaterThanOrEqualTo(4.5),
        );
        expect(
          find.byTooltip('Copy image link'),
          private ? findsNothing : findsOneWidget,
        );
        expect(
          find.text('Open original'),
          private ? findsNothing : findsOneWidget,
        );
        if (private) {
          controller.aniListSession.reset();
          await tester.pumpAndSettle();
          expect(find.byType(InteractiveViewer), findsNothing);
          expectIcons(Brightness.light);
          final notice = find.text('Account changed. Close');
          final context = tester.element(notice);
          expect(context.nouveauKind, BotanicalPalette.iris);
          expect(Theme.of(context).brightness, Brightness.dark);
          await tester.tap(notice);
        } else {
          await tester.tap(close);
        }
        await tester.pumpAndSettle();
        expectIcons(Brightness.dark);
      },
    );
  }
}
