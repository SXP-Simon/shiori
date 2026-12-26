import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shiori/ui/player/cinema_source_rect.dart';

void main() {
  test(
    'portrait stage excludes the status inset and vertical letterboxing',
    () {
      expect(
        cinemaSourceRect(
          bounds: const Rect.fromLTWH(12, 26, 360, 220),
          video: const Size(1920, 1080),
          physicalViewSize: const Size(768, 1280),
          devicePixelRatio: 2,
        ),
        const Rect.fromLTRB(24, 70, 744, 475),
      );
    },
  );

  test('fullscreen stage excludes horizontal letterboxing', () {
    expect(
      cinemaSourceRect(
        bounds: const Rect.fromLTWH(0, 0, 880, 410),
        video: const Size(1920, 1080),
        physicalViewSize: const Size(1760, 820),
        devicePixelRatio: 2,
      ),
      const Rect.fromLTRB(151, 0, 1609, 820),
    );
  });

  test('a rotated portrait source uses the window-relative content box', () {
    expect(
      cinemaSourceRect(
        bounds: const Rect.fromLTWH(18, 70, 278, 154),
        video: const Size(1080, 1920),
        physicalViewSize: const Size(480, 600),
        devicePixelRatio: 1.5,
      ),
      const Rect.fromLTRB(171, 105, 300, 336),
    );
  });

  test('clipped or unavailable video has no hint', () {
    for (final (bounds, video) in [
      (const Rect.fromLTWH(-22, 0, 384, 216), const Size(1920, 1080)),
      (const Rect.fromLTWH(0, 0, 384, 216), const Size(1, 1)),
    ]) {
      expect(
        cinemaSourceRect(
          bounds: bounds,
          video: video,
          physicalViewSize: const Size(768, 1280),
          devicePixelRatio: 2,
        ),
        isNull,
      );
    }
  });

  testWidgets('actual stage bounds use FlutterView density only once', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 2;
    tester.view.physicalSize = const Size(768, 1280);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
      const Directionality(
        textDirection: TextDirection.ltr,
        child: Stack(
          children: [
            Positioned(
              left: 12,
              top: 26,
              width: 360,
              height: 220,
              child: SizedBox(),
            ),
          ],
        ),
      ),
    );
    final stage = tester.element(find.byType(SizedBox));
    expect(cinemaSourceHint(stage, const Size(1920, 1080)), (
      rect: const Rect.fromLTRB(24, 70, 744, 475),
      viewSize: const Size(768, 1280),
    ));
  });

  testWidgets('an in-flight transform does not produce a window crop', (
    tester,
  ) async {
    await tester.pumpWidget(
      Center(
        child: Transform.rotate(
          angle: 0.1,
          child: const SizedBox(width: 320, height: 180),
        ),
      ),
    );
    final stage = tester.element(find.byType(SizedBox));
    expect(cinemaSourceHint(stage, const Size(1920, 1080)), isNull);
  });
}
