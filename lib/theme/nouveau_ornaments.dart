import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../ui/widgets/prism_press.dart';
import 'nouveau_palette.dart';
import 'nouveau_theme.dart';

class NouveauWaveDivider extends StatelessWidget {
  const NouveauWaveDivider({
    super.key,
    this.height = 22,
    this.blossom = false,
  });

  final double height;
  final bool blossom;

  @override
  Widget build(BuildContext context) {
    final palette = context.nouveau;
    return SizedBox(
      height: height,
      width: double.infinity,
      child: CustomPaint(
        painter: _WaveDividerPainter(
          strokeColor: palette.goldStroke,
          blossomFill: palette.blossomFill,
          goldColor: NouveauColors.gold,
          blossom: blossom,
        ),
      ),
    );
  }
}

class _WaveDividerPainter extends CustomPainter {
  const _WaveDividerPainter({
    required this.strokeColor,
    required this.blossomFill,
    required this.goldColor,
    required this.blossom,
  });

  final Color strokeColor;
  final Color blossomFill;
  final Color goldColor;
  final bool blossom;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;

    const period = 120.0;
    const amplitude = 6.0;
    final midY = size.height / 2;

    final path = Path()..moveTo(0, midY);
    final halfPeriod = period / 2;
    var x = 0.0;
    var up = true;

    while (x < size.width) {
      final nextX = x + halfPeriod;
      final dir = up ? -amplitude : amplitude;
      path.cubicTo(
        x + halfPeriod * 0.32,
        midY + dir,
        x + halfPeriod * 0.68,
        midY + dir,
        nextX,
        midY,
      );
      x = nextX;
      up = !up;
    }

    final shader = LinearGradient(
      colors: [
        strokeColor.withValues(alpha: 0),
        strokeColor,
        strokeColor,
        strokeColor.withValues(alpha: 0),
      ],
      stops: const [0.0, 0.12, 0.88, 1.0],
    ).createShader(Offset.zero & size);

    final wavePaint = Paint()
      ..shader = shader
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0
      ..strokeCap = StrokeCap.round;

    canvas.drawPath(path, wavePaint);

    if (blossom) {
      final center = Offset(size.width / 2, midY);
      const petalCount = 5;
      const petalRadius = 5.4;
      final petalPaint = Paint()
        ..color = blossomFill.withValues(alpha: 0.88)
        ..style = PaintingStyle.fill;
      final petalStroke = Paint()
        ..color = goldColor.withValues(alpha: 0.65)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.7;

      for (var i = 0; i < petalCount; i++) {
        final angle = (i * 2 * math.pi / petalCount) - math.pi / 2;
        canvas.save();
        canvas.translate(center.dx, center.dy);
        canvas.rotate(angle);
        final petal = Path()
          ..moveTo(0, 0)
          ..cubicTo(
            -2.4,
            -petalRadius * 0.45,
            -2.0,
            -petalRadius,
            0,
            -petalRadius - 1.0,
          )
          ..cubicTo(
            2.0,
            -petalRadius,
            2.4,
            -petalRadius * 0.45,
            0,
            0,
          );
        canvas.drawPath(petal, petalPaint);
        canvas.drawPath(petal, petalStroke);
        canvas.restore();
      }

      canvas.drawCircle(
        center,
        1.8,
        Paint()..color = goldColor,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _WaveDividerPainter oldDelegate) =>
      oldDelegate.strokeColor != strokeColor ||
      oldDelegate.blossomFill != blossomFill ||
      oldDelegate.blossom != blossom;
}

class NouveauArchFrame extends StatelessWidget {
  const NouveauArchFrame({
    super.key,
    required this.child,
    this.width,
    this.height,
    this.aspectRatio,
  });

  final Widget child;
  final double? width;
  final double? height;
  final double? aspectRatio;

  static const BorderRadius _archRadius = BorderRadius.vertical(
    top: Radius.circular(999),
    bottom: Radius.circular(20),
  );

  @override
  Widget build(BuildContext context) {
    final palette = context.nouveau;

    Widget framed = Container(
      decoration: BoxDecoration(
        borderRadius: _archRadius,
        border: Border.all(
          color: palette.goldStroke,
          width: 1,
        ),
        boxShadow: [
          BoxShadow(
            color: palette.shadowColor,
            blurRadius: 22,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: Stack(
        fit: StackFit.passthrough,
        children: [
          ClipRRect(
            borderRadius: _archRadius,
            child: child,
          ),
          Positioned.fill(
            child: IgnorePointer(
              child: CustomPaint(
                painter: _ArchVolutePainter(
                  goldColor: palette.goldStroke,
                  vineColor: palette.vineStroke,
                ),
              ),
            ),
          ),
        ],
      ),
    );

    if (aspectRatio != null) {
      framed = AspectRatio(aspectRatio: aspectRatio!, child: framed);
    }

    if (width != null || height != null) {
      framed = SizedBox(width: width, height: height, child: framed);
    }

    return framed;
  }
}

class _ArchVolutePainter extends CustomPainter {
  const _ArchVolutePainter({
    required this.goldColor,
    required this.vineColor,
  });

  final Color goldColor;
  final Color vineColor;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width < 48 || size.height < 48) return;

    final paint = Paint()
      ..color = goldColor.withValues(alpha: 0.72)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0
      ..strokeCap = StrokeCap.round;

    final vinePaint = Paint()
      ..color = vineColor.withValues(alpha: 0.55)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.9
      ..strokeCap = StrokeCap.round;

    // Bottom-left and bottom-right corner curls
    _drawCornerCurl(canvas, Offset(8, size.height - 8), 1, -1, paint, vinePaint);
    _drawCornerCurl(
      canvas,
      Offset(size.width - 8, size.height - 8),
      -1,
      -1,
      paint,
      vinePaint,
    );

    // Top-left and top-right subtle arch-shoulder volutes
    final shoulderY = math.min(size.width * 0.42, size.height * 0.32);
    _drawCornerCurl(canvas, Offset(10, shoulderY), 1, 1, paint, vinePaint);
    _drawCornerCurl(
      canvas,
      Offset(size.width - 10, shoulderY),
      -1,
      1,
      paint,
      vinePaint,
    );
  }

  void _drawCornerCurl(
    Canvas canvas,
    Offset origin,
    double sx,
    double sy,
    Paint goldPaint,
    Paint vinePaint,
  ) {
    canvas.save();
    canvas.translate(origin.dx, origin.dy);
    canvas.scale(sx, sy);

    final curl = Path()
      ..moveTo(0, 16)
      ..cubicTo(0, 5, 4, 0, 15, 0)
      ..cubicTo(20, 0, 22, 4, 19, 7)
      ..cubicTo(16, 9, 13, 7, 14, 5);
    canvas.drawPath(curl, goldPaint);

    final tendril = Path()
      ..moveTo(4, 12)
      ..cubicTo(6, 7, 10, 5, 13, 4);
    canvas.drawPath(tendril, vinePaint);

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _ArchVolutePainter oldDelegate) =>
      oldDelegate.goldColor != goldColor || oldDelegate.vineColor != vineColor;
}

class NouveauVineCard extends StatelessWidget {
  const NouveauVineCard({
    super.key,
    required this.child,
    this.padding,
    this.radius = 28,
    this.showVine = true,
    this.color,
  });

  final Widget child;
  final EdgeInsetsGeometry? padding;
  final double radius;
  final bool showVine;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final palette = context.nouveau;
    final fill = color ?? palette.scheme.surfaceContainerLow;
    final borderRadius = BorderRadius.circular(radius);

    return Container(
      decoration: BoxDecoration(
        color: fill,
        borderRadius: borderRadius,
        border: Border.all(
          color: palette.goldStroke,
          width: 1,
        ),
        boxShadow: [
          BoxShadow(
            color: palette.shadowColor,
            blurRadius: 20,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: borderRadius,
        child: Stack(
          fit: StackFit.passthrough,
          children: [
            if (showVine)
              Positioned(
                top: 0,
                left: 0,
                width: 96,
                height: 64,
                child: IgnorePointer(
                  child: CustomPaint(
                    painter: _TopLeftVinePainter(
                      vineColor: palette.vineStroke,
                    ),
                  ),
                ),
              ),
            Padding(
              padding: padding ?? const EdgeInsets.all(18),
              child: child,
            ),
          ],
        ),
      ),
    );
  }
}

class _TopLeftVinePainter extends CustomPainter {
  const _TopLeftVinePainter({required this.vineColor});

  final Color vineColor;

  @override
  void paint(Canvas canvas, Size size) {
    final stemPaint = Paint()
      ..color = vineColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0
      ..strokeCap = StrokeCap.round;

    final leafFill = Paint()
      ..color = vineColor.withValues(alpha: 0.22)
      ..style = PaintingStyle.fill;

    final stem = Path()
      ..moveTo(6, 46)
      ..cubicTo(8, 22, 18, 10, 44, 7)
      ..cubicTo(60, 5, 74, 8, 86, 4);
    canvas.drawPath(stem, stemPaint);

    // 3 tapering botanical leaves along the top-left curve
    _drawLeaf(canvas, const Offset(15, 24), -0.85, 11, stemPaint, leafFill);
    _drawLeaf(canvas, const Offset(34, 11), -0.35, 12, stemPaint, leafFill);
    _drawLeaf(canvas, const Offset(60, 8), 0.15, 9.5, stemPaint, leafFill);
  }

  void _drawLeaf(
    Canvas canvas,
    Offset anchor,
    double angle,
    double length,
    Paint stroke,
    Paint fill,
  ) {
    canvas.save();
    canvas.translate(anchor.dx, anchor.dy);
    canvas.rotate(angle);
    final leaf = Path()
      ..moveTo(0, 0)
      ..cubicTo(length * 0.32, -length * 0.34, length * 0.72, -length * 0.22,
          length, 0)
      ..cubicTo(length * 0.72, length * 0.22, length * 0.32, length * 0.34, 0,
          0);
    canvas.drawPath(leaf, fill);
    canvas.drawPath(leaf, stroke);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _TopLeftVinePainter oldDelegate) =>
      oldDelegate.vineColor != vineColor;
}

class NouveauVineButton extends StatelessWidget {
  const NouveauVineButton({
    super.key,
    required this.onPressed,
    required this.label,
    this.icon,
    this.secondary = false,
  });

  final VoidCallback? onPressed;
  final String label;
  final IconData? icon;
  final bool secondary;

  @override
  Widget build(BuildContext context) {
    final palette = context.nouveau;
    final scheme = palette.scheme;
    final dark = palette.brightness == Brightness.dark;
    final disableMotion = MediaQuery.disableAnimationsOf(context);
    final enabled = onPressed != null;

    final bgColor = secondary
        ? scheme.surfaceContainerLow.withValues(alpha: enabled ? 0.92 : 0.45)
        : dark
            ? Color.alphaBlend(
                scheme.primary.withValues(alpha: enabled ? 0.26 : 0.12),
                const Color(0xE618181D),
              )
            : scheme.primary.withValues(alpha: enabled ? 1.0 : 0.42);
    final fgColor = secondary
        ? scheme.onSurface.withValues(alpha: enabled ? 1.0 : 0.45)
        : dark
            ? const Color(0xFFF5F5F8).withValues(alpha: enabled ? 1.0 : 0.5)
            : scheme.onPrimary.withValues(alpha: enabled ? 1.0 : 0.6);
    final borderColor = dark
        ? (secondary
            ? palette.goldStroke
            : scheme.primary.withValues(alpha: enabled ? 0.55 : 0.22))
        : NouveauColors.gold.withValues(alpha: enabled ? 0.52 : 0.2);

    return PrismPress(
      onTap: onPressed,
      scaleDown: 0.98,
      borderRadius: BorderRadius.circular(999),
      child: AnimatedContainer(
        duration: disableMotion
            ? Duration.zero
            : const Duration(milliseconds: 500),
        curve: NouveauMotion.curve,
        padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 13),
        decoration: BoxDecoration(
          color: bgColor,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: borderColor,
            width: 1,
          ),
          boxShadow: secondary || !enabled
              ? const []
              : [
                  BoxShadow(
                    color: palette.shadowColor,
                    blurRadius: 14,
                    offset: const Offset(0, 6),
                  ),
                ],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 18, color: fgColor),
              const SizedBox(width: 8),
            ],
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: fgColor,
                    fontSize: 13,
                  ),
            ),
          ],
        ),
      ),
    );
  }
}

class ShioriCrest extends StatelessWidget {
  const ShioriCrest({
    super.key,
    this.size = 72,
  });

  final double size;

  @override
  Widget build(BuildContext context) {
    final palette = context.nouveau;
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: ShioriCrestPainter(
          primaryColor: palette.scheme.primary,
          goldColor: NouveauColors.gold,
          blossomColor: palette.blossomFill,
          vineColor: palette.vineStroke,
        ),
      ),
    );
  }
}

class ShioriCrestPainter extends CustomPainter {
  const ShioriCrestPainter({
    required this.primaryColor,
    required this.goldColor,
    required this.blossomColor,
    required this.vineColor,
  });

  final Color primaryColor;
  final Color goldColor;
  final Color blossomColor;
  final Color vineColor;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final cx = w / 2;

    // Outer bookmark (Shiori) silhouette with arched crown & swallowtail notch
    final ribbon = Path()
      ..moveTo(cx, h * 0.06)
      ..cubicTo(w * 0.74, h * 0.06, w * 0.80, h * 0.16, w * 0.80, h * 0.30)
      ..lineTo(w * 0.80, h * 0.90)
      ..quadraticBezierTo(w * 0.65, h * 0.80, cx, h * 0.74)
      ..quadraticBezierTo(w * 0.35, h * 0.80, w * 0.20, h * 0.90)
      ..lineTo(w * 0.20, h * 0.30)
      ..cubicTo(w * 0.20, h * 0.16, w * 0.26, h * 0.06, cx, h * 0.06)
      ..close();

    final ribbonFill = Paint()
      ..color = primaryColor.withValues(alpha: 0.12)
      ..style = PaintingStyle.fill;
    final goldStroke = Paint()
      ..color = goldColor.withValues(alpha: 0.82)
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(1.1, w * 0.02)
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round;

    canvas.drawPath(ribbon, ribbonFill);
    canvas.drawPath(ribbon, goldStroke);

    // Top eyelet ring
    canvas.drawCircle(
      Offset(cx, h * 0.16),
      w * 0.045,
      goldStroke,
    );

    // Central stem & flanking leaves
    final stemPaint = Paint()
      ..color = vineColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(1.0, w * 0.018)
      ..strokeCap = StrokeCap.round;

    final stem = Path()
      ..moveTo(cx, h * 0.66)
      ..cubicTo(cx - w * 0.03, h * 0.56, cx + w * 0.02, h * 0.48, cx, h * 0.40);
    canvas.drawPath(stem, stemPaint);

    final leftLeaf = Path()
      ..moveTo(cx, h * 0.60)
      ..cubicTo(w * 0.34, h * 0.56, w * 0.30, h * 0.46, w * 0.34, h * 0.40)
      ..cubicTo(w * 0.41, h * 0.45, w * 0.45, h * 0.54, cx, h * 0.60);
    final rightLeaf = Path()
      ..moveTo(cx, h * 0.60)
      ..cubicTo(w * 0.66, h * 0.56, w * 0.70, h * 0.46, w * 0.66, h * 0.40)
      ..cubicTo(w * 0.59, h * 0.45, w * 0.55, h * 0.54, cx, h * 0.60);

    final leafFill = Paint()
      ..color = vineColor.withValues(alpha: 0.25)
      ..style = PaintingStyle.fill;
    canvas.drawPath(leftLeaf, leafFill);
    canvas.drawPath(leftLeaf, stemPaint);
    canvas.drawPath(rightLeaf, leafFill);
    canvas.drawPath(rightLeaf, stemPaint);

    // Art Nouveau 3-petal iris bloom
    final petalFill = Paint()
      ..color = blossomColor.withValues(alpha: 0.85)
      ..style = PaintingStyle.fill;
    final petalOutline = Paint()
      ..color = goldColor.withValues(alpha: 0.78)
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(0.8, w * 0.014);

    final centerPetal = Path()
      ..moveTo(cx, h * 0.44)
      ..cubicTo(w * 0.38, h * 0.35, w * 0.42, h * 0.24, cx, h * 0.22)
      ..cubicTo(w * 0.58, h * 0.24, w * 0.62, h * 0.35, cx, h * 0.44);
    final leftPetal = Path()
      ..moveTo(cx, h * 0.44)
      ..cubicTo(w * 0.34, h * 0.42, w * 0.27, h * 0.33, w * 0.34, h * 0.28)
      ..cubicTo(w * 0.42, h * 0.28, w * 0.46, h * 0.37, cx, h * 0.44);
    final rightPetal = Path()
      ..moveTo(cx, h * 0.44)
      ..cubicTo(w * 0.66, h * 0.42, w * 0.73, h * 0.33, w * 0.66, h * 0.28)
      ..cubicTo(w * 0.58, h * 0.28, w * 0.54, h * 0.37, cx, h * 0.44);

    for (final petal in [leftPetal, rightPetal, centerPetal]) {
      canvas.drawPath(petal, petalFill);
      canvas.drawPath(petal, petalOutline);
    }

    // Gold stamen dot
    canvas.drawCircle(
      Offset(cx, h * 0.37),
      w * 0.032,
      Paint()..color = goldColor,
    );
  }

  @override
  bool shouldRepaint(covariant ShioriCrestPainter oldDelegate) =>
      oldDelegate.primaryColor != primaryColor ||
      oldDelegate.goldColor != goldColor ||
      oldDelegate.blossomColor != blossomColor ||
      oldDelegate.vineColor != vineColor;
}
