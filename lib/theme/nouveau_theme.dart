import 'package:flutter/material.dart';

import 'nouveau_palette.dart';

abstract final class NouveauMotion {
  static const Duration organic = Duration(milliseconds: 560);
  static const Duration quick = Duration(milliseconds: 260);
  static const Curve curve = Cubic(0.22, 1.0, 0.36, 1.0);
  static const Curve ease = Curves.easeInOutCubic;
}

@immutable
class NouveauThemeExtension extends ThemeExtension<NouveauThemeExtension> {
  const NouveauThemeExtension({
    required this.palette,
    required this.kind,
  });

  final NouveauPalette palette;
  final BotanicalPalette kind;

  @override
  NouveauThemeExtension copyWith({
    NouveauPalette? palette,
    BotanicalPalette? kind,
  }) {
    return NouveauThemeExtension(
      palette: palette ?? this.palette,
      kind: kind ?? this.kind,
    );
  }

  @override
  NouveauThemeExtension lerp(
    covariant ThemeExtension<NouveauThemeExtension>? other,
    double t,
  ) {
    if (other is! NouveauThemeExtension) return this;
    return NouveauThemeExtension(
      palette: palette.lerp(other.palette, t),
      kind: t < 0.5 ? kind : other.kind,
    );
  }
}

extension NouveauContextX on BuildContext {
  NouveauPalette get nouveau {
    final ext = Theme.of(this).extension<NouveauThemeExtension>();
    if (ext != null) return ext.palette;
    return NouveauPalette.of(
      BotanicalPalette.celadon,
      Theme.of(this).brightness,
    );
  }

  BotanicalPalette get nouveauKind {
    final ext = Theme.of(this).extension<NouveauThemeExtension>();
    return ext?.kind ?? BotanicalPalette.celadon;
  }
}

ThemeData buildNouveauTheme(BotanicalPalette palette, Brightness brightness) {
  final p = NouveauPalette.of(palette, brightness);
  final scheme = p.scheme;

  const displayFont = 'PlayfairDisplay';
  const cjkFont = 'LXGWWenKai';
  const cjkFallback = <String>[cjkFont];

  // Strictly 3 clean typographic tiers:
  // 1. Display / Show Title: 26-30sp, w700, height 1.15 (PlayfairDisplay + LXGWWenKai)
  // 2. Card / Item Title: 15.5-17sp, w600, height 1.28 (PlayfairDisplay + LXGWWenKai)
  // 3. Compact Factual Token: 11.5-12.5sp, w600, letterSpacing 0.06
  final textTheme = TextTheme(
    displaySmall: TextStyle(
      fontFamily: displayFont,
      fontFamilyFallback: cjkFallback,
      fontSize: 30,
      fontWeight: FontWeight.w700,
      height: 1.15,
      color: scheme.onSurface,
    ),
    headlineMedium: TextStyle(
      fontFamily: displayFont,
      fontFamilyFallback: cjkFallback,
      fontSize: 28,
      fontWeight: FontWeight.w700,
      height: 1.15,
      color: scheme.onSurface,
    ),
    titleLarge: TextStyle(
      fontFamily: displayFont,
      fontFamilyFallback: cjkFallback,
      fontSize: 26,
      fontWeight: FontWeight.w700,
      height: 1.15,
      color: scheme.onSurface,
    ),
    titleMedium: TextStyle(
      fontFamily: displayFont,
      fontFamilyFallback: cjkFallback,
      fontSize: 16.5,
      fontWeight: FontWeight.w600,
      height: 1.28,
      color: scheme.onSurface,
    ),
    bodyLarge: TextStyle(
      fontFamily: cjkFont,
      fontFamilyFallback: cjkFallback,
      fontSize: 16,
      fontWeight: FontWeight.w600,
      height: 1.32,
      color: scheme.onSurface,
    ),
    bodyMedium: TextStyle(
      fontFamily: cjkFont,
      fontFamilyFallback: cjkFallback,
      fontSize: 15,
      fontWeight: FontWeight.w400,
      height: 1.45,
      color: scheme.onSurfaceVariant,
    ),
    labelMedium: TextStyle(
      fontFamily: cjkFont,
      fontFamilyFallback: cjkFallback,
      fontSize: 12.5,
      fontWeight: FontWeight.w600,
      letterSpacing: 0.04,
      color: scheme.onSurface,
    ),
    labelSmall: TextStyle(
      fontFamily: cjkFont,
      fontFamilyFallback: cjkFallback,
      fontSize: 11.5,
      fontWeight: FontWeight.w500,
      letterSpacing: 0.04,
      color: scheme.onSurfaceVariant,
    ),
  );

  final stadiumBorder = OutlineInputBorder(
    borderRadius: BorderRadius.circular(999),
    borderSide: BorderSide(color: p.goldStroke, width: 1),
  );

  return ThemeData(
    useMaterial3: true,
    fontFamily: cjkFont,
    fontFamilyFallback: cjkFallback,
    brightness: brightness,
    colorScheme: scheme,
    scaffoldBackgroundColor: scheme.surface,
    textTheme: textTheme,
    extensions: [
      NouveauThemeExtension(palette: p, kind: palette),
    ],
    appBarTheme: AppBarTheme(
      backgroundColor: Colors.transparent,
      foregroundColor: scheme.onSurface,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: textTheme.titleLarge,
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      color: scheme.surfaceContainerLow,
      shadowColor: p.shadowColor,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(28),
        side: BorderSide(color: p.goldStroke, width: 1),
      ),
    ),
    chipTheme: ChipThemeData(
      shape: const StadiumBorder(),
      side: BorderSide(color: p.goldStroke, width: 1),
      backgroundColor: scheme.surfaceContainerLow,
      selectedColor: scheme.primaryContainer,
      labelStyle: textTheme.labelMedium,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: scheme.surfaceContainerLow,
      contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
      border: stadiumBorder,
      enabledBorder: stadiumBorder,
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(999),
        borderSide: BorderSide(color: scheme.primary, width: 1.4),
      ),
      hintStyle: textTheme.bodyMedium?.copyWith(
        color: scheme.onSurfaceVariant.withValues(alpha: 0.7),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: scheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(32),
        side: BorderSide(color: p.goldStroke, width: 1),
      ),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: scheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(32)),
        side: BorderSide(color: p.goldStroke, width: 1),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        shape: const StadiumBorder(),
        textStyle: textTheme.labelMedium,
        padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        shape: const StadiumBorder(),
        side: BorderSide(color: p.goldStroke, width: 1),
        textStyle: textTheme.labelMedium,
        padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(
        shape: const StadiumBorder(),
      ),
    ),
    dividerTheme: DividerThemeData(
      color: p.goldStroke,
      thickness: 1,
      space: 1,
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: scheme.inverseSurface,
      contentTextStyle: textTheme.labelMedium?.copyWith(
        color: scheme.onInverseSurface,
      ),
      shape: const StadiumBorder(),
    ),
  );
}
