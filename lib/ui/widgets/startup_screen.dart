import 'dart:ui' show PointMode;

import 'package:flutter/material.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/l10n/app_language.dart';

/// A font-free first frame. The bookmark stays in the same position as the
/// Android launch drawable while local state is restored in the background.
class StartupScreen extends StatelessWidget {
  const StartupScreen({super.key, this.onRetry});

  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final retry = onRetry;
    if (retry != null) {
      return Scaffold(
        body: SafeArea(
          child: NouveauCrestEmptyState(
            title: context.tr('暂时无法读取本地数据', 'Could not open your library'),
            subtitle: context.tr(
              '请解锁设备后重试。',
              'Unlock your device and try again.',
            ),
            actionIcon: Icons.refresh_rounded,
            actionLabel: context.tr('重试', 'Retry'),
            onAction: retry,
          ),
        ),
      );
    }

    final still = MediaQuery.disableAnimationsOf(context);
    // Match the native launch screen before the saved accent is available.
    final scheme = NouveauPalette.of(
      BotanicalPalette.defaultPalette,
      MediaQuery.platformBrightnessOf(context),
    ).scheme;
    final accent = scheme.primary;
    return Semantics(
      label: context.tr('正在打开 Shiori', 'Opening Shiori'),
      excludeSemantics: true,
      child: ColoredBox(
        color: scheme.surface,
        child: Center(
          child: SizedBox(
            width: 108,
            height: 144,
            child: Stack(
              alignment: Alignment.center,
              children: [
                CustomPaint(
                  size: const Size(68, 80),
                  painter: _Bookmark(accent),
                ),
                if (!still)
                  Positioned(
                    bottom: 4,
                    width: 96,
                    child: LinearProgressIndicator(
                      minHeight: 3,
                      borderRadius: BorderRadius.circular(3),
                      color: accent,
                      backgroundColor: accent.withValues(alpha: .16),
                      stopIndicatorRadius: 0,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Draw the strokes of 栞 rather than decoding either CJK font just to launch.
class _Bookmark extends CustomPainter {
  const _Bookmark(this.accent);
  final Color accent;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 34, size.height / 40);
    final paper = Path()
      ..moveTo(21.5, 4.5)
      ..cubicTo(12.8, 1.6, 2.5, 5.1, 2.5, 15)
      ..quadraticBezierTo(2.5, 28, 1.7, 35.6)
      ..quadraticBezierTo(1.4, 38.5, 4.4, 37)
      ..quadraticBezierTo(10.2, 33.7, 16, 32.5)
      ..quadraticBezierTo(21.8, 33.7, 27.6, 37)
      ..quadraticBezierTo(30.6, 38.5, 30.3, 35.6)
      ..quadraticBezierTo(29.5, 28, 29.5, 13);
    final ink = Paint()
      ..color = accent
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.35
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round;
    canvas.drawPath(paper, Paint()..color = accent.withValues(alpha: .10));
    canvas.drawPath(paper, ink);
    canvas.drawPath(
      Path()
        ..moveTo(22.5, 9.5)
        ..cubicTo(22.9, 4.7, 27.1, 2, 33, 1.5)
        ..cubicTo(31.6, 7.1, 28.5, 9.5, 22.5, 9.5),
      Paint()..color = accent,
    );
    canvas.drawCircle(
      const Offset(32, 10.5),
      1.35,
      Paint()..color = const Color(0xFFE6B569),
    );
    canvas.drawPoints(PointMode.lines, const [
      Offset(8, 11.5),
      Offset(14, 11.5),
      Offset(18, 11.5),
      Offset(24, 11.5),
      Offset(7, 15.5),
      Offset(15, 15.5),
      Offset(17, 15.5),
      Offset(25, 15.5),
      Offset(11, 12),
      Offset(11, 18),
      Offset(21, 12),
      Offset(21, 18),
      Offset(7, 21),
      Offset(25, 21),
      Offset(16, 18),
      Offset(16, 29.5),
    ], ink);
    canvas.drawPath(
      Path()
        ..moveTo(15.5, 21)
        ..quadraticBezierTo(12, 25, 7, 27)
        ..moveTo(16.5, 21)
        ..quadraticBezierTo(20, 25, 25, 27),
      ink,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_Bookmark oldDelegate) => accent != oldDelegate.accent;
}
