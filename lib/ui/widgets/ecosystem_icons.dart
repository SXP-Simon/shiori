import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Pure-vector, zero-asset ecosystem brand marks (Bangumi, Kazumi, Animeko)
/// styled to harmonize with [AniListIcon] and [PrismGlyphBadge] with ~0 KB
/// package overhead.

const Color _kBangumiBrand = Color(0xFFF09199);
const Color _kKazumiBrand = Color(0xFF2AA198);
const Color _kAnimekoBrand = Color(0xFF7B61FF);

Color _harmonize(Color brand, ColorScheme scheme, {bool muted = false}) {
  if (muted) return scheme.outline;
  final mix = scheme.brightness == Brightness.dark ? 0.22 : 0.14;
  return Color.lerp(brand, scheme.primary, mix) ?? brand;
}

/// Framed badge wrapper matching [PrismGlyphBadge] / [AniListGlyphBadge] geometry.
class _EcosystemBadgeFrame extends StatelessWidget {
  const _EcosystemBadgeFrame({
    required this.size,
    required this.tint,
    required this.child,
  });

  final double size;
  final Color tint;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: tint.withValues(alpha: 0.13),
        borderRadius: BorderRadius.circular(size * 0.315),
        border: Border.all(color: tint.withValues(alpha: 0.28), width: 0.9),
      ),
      child: child,
    );
  }
}

/// Bangumi "番组小电视 (TV-kun)" vector emblem.
class BangumiIcon extends StatelessWidget {
  const BangumiIcon({
    super.key,
    this.size = 18,
    this.color,
    this.muted = false,
  });

  final double size;
  final Color? color;
  final bool muted;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final tint = color ?? _harmonize(_kBangumiBrand, scheme, muted: muted);
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(painter: _BangumiPainter(color: tint)),
    );
  }
}

class BangumiGlyphBadge extends StatelessWidget {
  const BangumiGlyphBadge({super.key, this.size = 38, this.muted = false});

  final double size;
  final bool muted;

  @override
  Widget build(BuildContext context) {
    final tint = _harmonize(
      _kBangumiBrand,
      Theme.of(context).colorScheme,
      muted: muted,
    );
    return _EcosystemBadgeFrame(
      size: size,
      tint: tint,
      child: BangumiIcon(size: size * 0.56, color: tint),
    );
  }
}

class _BangumiPainter extends CustomPainter {
  const _BangumiPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(1.3, w * 0.095)
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true;

    final fill = Paint()
      ..color = color
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;

    // V-shaped TV antennas on top.
    canvas.drawLine(
      Offset(w * 0.33, h * 0.12),
      Offset(w * 0.46, h * 0.28),
      stroke,
    );
    canvas.drawLine(
      Offset(w * 0.67, h * 0.12),
      Offset(w * 0.54, h * 0.28),
      stroke,
    );

    // Rounded TV body.
    final body = RRect.fromRectAndRadius(
      Rect.fromLTRB(w * 0.11, h * 0.28, w * 0.89, h * 0.84),
      Radius.circular(w * 0.18),
    );
    canvas.drawRRect(body, stroke);

    // Cute Bangumi eyes & small smile inside the CRT frame.
    final eyeR = w * 0.062;
    canvas.drawCircle(Offset(w * 0.36, h * 0.53), eyeR, fill);
    canvas.drawCircle(Offset(w * 0.64, h * 0.53), eyeR, fill);

    final smile = Path()
      ..moveTo(w * 0.42, h * 0.66)
      ..quadraticBezierTo(w * 0.50, h * 0.74, w * 0.58, h * 0.66);
    canvas.drawPath(smile, stroke..strokeWidth = math.max(1.1, w * 0.075));

    // Tiny feet at bottom.
    canvas.drawLine(
      Offset(w * 0.29, h * 0.85),
      Offset(w * 0.25, h * 0.92),
      stroke,
    );
    canvas.drawLine(
      Offset(w * 0.71, h * 0.85),
      Offset(w * 0.75, h * 0.92),
      stroke,
    );
  }

  @override
  bool shouldRepaint(covariant _BangumiPainter oldDelegate) =>
      oldDelegate.color != color;
}

/// Kazumi geometric "K" prism-play emblem.
class KazumiIcon extends StatelessWidget {
  const KazumiIcon({super.key, this.size = 18, this.color, this.muted = false});

  final double size;
  final Color? color;
  final bool muted;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final tint = color ?? _harmonize(_kKazumiBrand, scheme, muted: muted);
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(painter: _KazumiPainter(color: tint)),
    );
  }
}

class KazumiGlyphBadge extends StatelessWidget {
  const KazumiGlyphBadge({
    super.key,
    this.size = 38,
    this.muted = false,
    this.cdn = false,
  });

  final double size;
  final bool muted;
  final bool cdn;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final tint = _harmonize(_kKazumiBrand, scheme, muted: muted);
    return _EcosystemBadgeFrame(
      size: size,
      tint: tint,
      child: Stack(
        alignment: Alignment.center,
        clipBehavior: Clip.none,
        children: [
          KazumiIcon(size: size * 0.54, color: tint),
          if (cdn)
            Positioned(
              right: -4,
              bottom: -4,
              child: Container(
                width: 14,
                height: 14,
                decoration: BoxDecoration(
                  color: scheme.surface,
                  shape: BoxShape.circle,
                ),
                alignment: Alignment.center,
                child: Icon(Icons.bolt_rounded, size: 11, color: tint),
              ),
            ),
        ],
      ),
    );
  }
}

class _KazumiPainter extends CustomPainter {
  const _KazumiPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final primary = Paint()
      ..color = color
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;
    final secondary = Paint()
      ..color = color.withValues(alpha: 0.72)
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;

    // Vertical spine of stylized "K".
    final stem = RRect.fromRectAndRadius(
      Rect.fromLTRB(w * 0.14, h * 0.12, w * 0.34, h * 0.88),
      Radius.circular(w * 0.08),
    );
    canvas.drawRRect(stem, primary);

    // Upper diagonal prism wing.
    final upperWing = Path()
      ..moveTo(w * 0.38, h * 0.49)
      ..lineTo(w * 0.68, h * 0.12)
      ..lineTo(w * 0.88, h * 0.12)
      ..lineTo(w * 0.56, h * 0.50)
      ..close();
    canvas.drawPath(upperWing, primary);

    // Lower diagonal play-shard wing.
    final lowerWing = Path()
      ..moveTo(w * 0.38, h * 0.51)
      ..lineTo(w * 0.56, h * 0.50)
      ..lineTo(w * 0.88, h * 0.88)
      ..lineTo(w * 0.68, h * 0.88)
      ..close();
    canvas.drawPath(lowerWing, secondary);
  }

  @override
  bool shouldRepaint(covariant _KazumiPainter oldDelegate) =>
      oldDelegate.color != color;
}

/// Animeko geometric cat-ear play emblem.
class AnimekoIcon extends StatelessWidget {
  const AnimekoIcon({
    super.key,
    this.size = 18,
    this.color,
    this.muted = false,
  });

  final double size;
  final Color? color;
  final bool muted;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final tint = color ?? _harmonize(_kAnimekoBrand, scheme, muted: muted);
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(painter: _AnimekoPainter(color: tint)),
    );
  }
}

class AnimekoGlyphBadge extends StatelessWidget {
  const AnimekoGlyphBadge({super.key, this.size = 38, this.muted = false});

  final double size;
  final bool muted;

  @override
  Widget build(BuildContext context) {
    final tint = _harmonize(
      _kAnimekoBrand,
      Theme.of(context).colorScheme,
      muted: muted,
    );
    return _EcosystemBadgeFrame(
      size: size,
      tint: tint,
      child: AnimekoIcon(size: size * 0.56, color: tint),
    );
  }
}

class _AnimekoPainter extends CustomPainter {
  const _AnimekoPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(1.3, w * 0.095)
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true;
    final fill = Paint()
      ..color = color
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;

    // Cat-eared rounded frame silhouette.
    final outline = Path()
      ..moveTo(w * 0.16, h * 0.42)
      ..lineTo(w * 0.21, h * 0.14)
      ..lineTo(w * 0.40, h * 0.29)
      ..lineTo(w * 0.60, h * 0.29)
      ..lineTo(w * 0.79, h * 0.14)
      ..lineTo(w * 0.84, h * 0.42)
      ..quadraticBezierTo(w * 0.89, h * 0.86, w * 0.50, h * 0.87)
      ..quadraticBezierTo(w * 0.11, h * 0.86, w * 0.16, h * 0.42)
      ..close();
    canvas.drawPath(outline, stroke);

    // Center play triangle inside the neko silhouette.
    final play = Path()
      ..moveTo(w * 0.42, h * 0.46)
      ..lineTo(w * 0.66, h * 0.59)
      ..lineTo(w * 0.42, h * 0.72)
      ..close();
    canvas.drawPath(play, fill);
  }

  @override
  bool shouldRepaint(covariant _AnimekoPainter oldDelegate) =>
      oldDelegate.color != color;
}

/// Dual-mark badge representing combined Kazumi + Animeko playback sources.
class SourceEcosystemGlyphBadge extends StatelessWidget {
  const SourceEcosystemGlyphBadge({super.key, this.size = 38});

  final double size;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final tint = scheme.primary;
    return _EcosystemBadgeFrame(
      size: size,
      tint: tint,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          KazumiIcon(size: size * 0.36),
          const SizedBox(width: 2),
          AnimekoIcon(size: size * 0.38),
        ],
      ),
    );
  }
}
