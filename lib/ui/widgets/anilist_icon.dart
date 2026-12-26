import 'package:flutter/material.dart';

/// Custom icon font data containing the crisp geometric AniList "AL" glyph.
class ShioriIcons {
  const ShioriIcons._();

  static const IconData anilist = IconData(
    0xE900,
    fontFamily: 'ShioriIcons',
  );
}

/// Crisp geometric AniList "AL" emblem rendered with theme-harmonized colors
/// so AniList entry points are immediately recognizable without clashing hues.
class AniListIcon extends StatelessWidget {
  const AniListIcon({
    super.key,
    this.size = 18,
    this.color,
    this.accentColor,
  });

  final double size;
  final Color? color;
  final Color? accentColor;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final primary = color ?? scheme.primary;
    final secondary = accentColor ?? primary.withValues(alpha: 0.72);
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _AniListMarkPainter(primary: primary, secondary: secondary),
      ),
    );
  }
}

/// Framed badge wrapper matching [PrismGlyphBadge] geometry for Settings / lists.
class AniListGlyphBadge extends StatelessWidget {
  const AniListGlyphBadge({
    super.key,
    this.size = 38,
  });

  final double size;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: scheme.primary.withValues(alpha: 0.13),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: scheme.primary.withValues(alpha: 0.28),
          width: 0.9,
        ),
      ),
      child: AniListIcon(
        size: size * 0.54,
        color: scheme.primary,
        accentColor: scheme.secondary,
      ),
    );
  }
}

class _AniListMarkPainter extends CustomPainter {
  const _AniListMarkPainter({
    required this.primary,
    required this.secondary,
  });

  final Color primary;
  final Color secondary;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    final aPaint = Paint()
      ..color = primary
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;

    final lPaint = Paint()
      ..color = secondary
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;

    // Stylized geometric "A" (left)
    final aPath = Path()
      ..moveTo(w * 0.30, h * 0.14)
      ..lineTo(w * 0.45, h * 0.14)
      ..lineTo(w * 0.62, h * 0.86)
      ..lineTo(w * 0.46, h * 0.86)
      ..lineTo(w * 0.43, h * 0.72)
      ..lineTo(w * 0.25, h * 0.72)
      ..lineTo(w * 0.21, h * 0.86)
      ..lineTo(w * 0.06, h * 0.86)
      ..close();

    // Inner cutout for "A"
    final aHole = Path()
      ..moveTo(w * 0.36, h * 0.34)
      ..lineTo(w * 0.41, h * 0.59)
      ..lineTo(w * 0.28, h * 0.59)
      ..close();

    final aFinal = Path.combine(PathOperation.difference, aPath, aHole);
    canvas.drawPath(aFinal, aPaint);

    // Stylized geometric "L" (right)
    final lVertical = RRect.fromRectAndRadius(
      Rect.fromLTWH(w * 0.62, h * 0.14, w * 0.15, h * 0.72),
      Radius.circular(w * 0.045),
    );
    final lHorizontal = RRect.fromRectAndRadius(
      Rect.fromLTWH(w * 0.62, h * 0.71, w * 0.32, h * 0.15),
      Radius.circular(w * 0.045),
    );
    canvas.drawRRect(lVertical, lPaint);
    canvas.drawRRect(lHorizontal, lPaint);
  }

  @override
  bool shouldRepaint(covariant _AniListMarkPainter oldDelegate) =>
      oldDelegate.primary != primary || oldDelegate.secondary != secondary;
}
