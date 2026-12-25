import 'dart:math' as math;

import 'package:flutter/material.dart';

enum BotanicalPalette { celadon, iris, coralRose, azure }

abstract final class NouveauColors {
  static const Color forest = Color(0xFF2D5016);
  static const Color leaf = Color(0xFF4A7C3F);
  static const Color brightLeaf = Color(0xFF4BC542);
  static const Color ivory = Color(0xFFF5F0E1);
  static const Color softIvory = Color(0xFFFAF7EF);
  static const Color gold = Color(0xFFC9A227);
  static const Color wisteria = Color(0xFF8B6DB5);
  static const Color moonIris = Color(0xFFC4B5FD);
  static const Color nightSage = Color(0xFF95D084);
  static const Color coralRose = Color(0xFF9E475B);
  static const Color roseQuartz = Color(0xFFF4AFC0);
  static const Color azure = Color(0xFF2B6094);
  static const Color moonAzure = Color(0xFF8EC5F6);

  // Pure neutral obsidian & translucent smoked black tokens for Dark Mode
  static const Color obsidian = Color(0xFF08080A);
  static const Color obsidianDeep = Color(0xFF050507);
  static const Color smokedCard = Color(0xA8141418);
  static const Color smokedControl = Color(0xBD1C1C21);
  static const Color smokedElevated = Color(0xCF25252C);
  static const Color smokedHighest = Color(0xE02F2F38);
  static const Color smokedGlass = Color(0x940A0A0E);
  static const Color nightMoss = Color(0xFF0A0A0D);
  static const Color nightIris = Color(0xFF0A0A0D);
  static const Color nightWine = Color(0xFF0A0A0D);
}

@immutable
class NouveauPalette {
  const NouveauPalette({
    required this.kind,
    required this.brightness,
    required this.scheme,
    required this.goldStroke,
    required this.vineStroke,
    required this.blossomFill,
    required this.glassFill,
    required this.glassBorder,
    required this.shadowColor,
    required this.swatchColor,
  });

  final BotanicalPalette kind;
  final Brightness brightness;
  final ColorScheme scheme;
  final Color goldStroke;
  final Color vineStroke;
  final Color blossomFill;
  final Color glassFill;
  final Color glassBorder;
  final Color shadowColor;
  final Color swatchColor;

  /// Shared pure neutral obsidian + translucent black dark palette.
  /// Theme hue stays strictly on active accents & subtle badges—never on page backgrounds.
  static NouveauPalette _buildNeutralDark({
    required BotanicalPalette kind,
    required Color primary,
    required Color secondary,
    required Color tertiary,
    required Color error,
    required Color blossomFill,
  }) {
    const surface = NouveauColors.obsidian;
    const onSurface = Color(0xFFECECEF);
    const onSurfaceVariant = Color(0xFF9898A3);
    final primaryContainer = Color.alphaBlend(
      primary.withValues(alpha: 0.16),
      const Color(0xFF141418),
    );
    final secondaryContainer = Color.alphaBlend(
      secondary.withValues(alpha: 0.14),
      const Color(0xFF141418),
    );
    final tertiaryContainer = Color.alphaBlend(
      tertiary.withValues(alpha: 0.14),
      const Color(0xFF141418),
    );

    return NouveauPalette(
      kind: kind,
      brightness: Brightness.dark,
      scheme: ColorScheme(
        brightness: Brightness.dark,
        primary: primary,
        onPrimary: _contrastingInk(primary),
        primaryContainer: primaryContainer,
        onPrimaryContainer: onSurface,
        secondary: secondary,
        onSecondary: _contrastingInk(secondary),
        secondaryContainer: secondaryContainer,
        onSecondaryContainer: onSurface,
        tertiary: tertiary,
        onTertiary: _contrastingInk(tertiary),
        tertiaryContainer: tertiaryContainer,
        onTertiaryContainer: onSurface,
        error: error,
        onError: _contrastingInk(error),
        surface: surface,
        onSurface: onSurface,
        surfaceContainerLowest: NouveauColors.obsidianDeep,
        surfaceContainerLow: NouveauColors.smokedCard,
        surfaceContainer: NouveauColors.smokedControl,
        surfaceContainerHigh: NouveauColors.smokedElevated,
        surfaceContainerHighest: NouveauColors.smokedHighest,
        onSurfaceVariant: onSurfaceVariant,
        outline: const Color(0x24FFFFFF),
        outlineVariant: const Color(0x14FFFFFF),
        shadow: const Color(0x8A000000),
        scrim: const Color(0xBF000000),
        inverseSurface: NouveauColors.softIvory,
        onInverseSurface: NouveauColors.obsidian,
        inversePrimary: primary,
      ),
      goldStroke: const Color(0x1AFFFFFF),
      vineStroke: primary.withValues(alpha: 0.24),
      blossomFill: blossomFill,
      glassFill: NouveauColors.smokedGlass,
      glassBorder: const Color(0x21FFFFFF),
      shadowColor: const Color(0x73000000),
      swatchColor: primary,
    );
  }

  factory NouveauPalette.of(BotanicalPalette palette, Brightness brightness) {
    final isDark = brightness == Brightness.dark;

    switch (palette) {
      case BotanicalPalette.celadon:
        if (!isDark) {
          const surface = NouveauColors.ivory;
          const surfaceLow = NouveauColors.softIvory;
          const surfaceMid = Color(0xFFEEE7D4);
          const surfaceHigh = Color(0xFFE5DCC4);
          const primary = NouveauColors.forest;
          const secondary = NouveauColors.leaf;
          const tertiary = NouveauColors.wisteria;
          const primaryContainer = Color(0xFFDCE7CF);
          const secondaryContainer = Color(0xFFE4EDD8);
          const tertiaryContainer = Color(0xFFEBE4F5);
          const error = Color(0xFF9E3333);
          const onSurface = Color(0xFF1B2416);
          const onSurfaceVariant = Color(0xFF4A5643);

          return NouveauPalette(
            kind: palette,
            brightness: brightness,
            scheme: ColorScheme(
              brightness: Brightness.light,
              primary: primary,
              onPrimary: _contrastingInk(primary),
              primaryContainer: primaryContainer,
              onPrimaryContainer: _contrastingInk(primaryContainer),
              secondary: secondary,
              onSecondary: _contrastingInk(secondary),
              secondaryContainer: secondaryContainer,
              onSecondaryContainer: _contrastingInk(secondaryContainer),
              tertiary: tertiary,
              onTertiary: _contrastingInk(tertiary),
              tertiaryContainer: tertiaryContainer,
              onTertiaryContainer: _contrastingInk(tertiaryContainer),
              error: error,
              onError: _contrastingInk(error),
              surface: surface,
              onSurface: onSurface,
              surfaceContainerLowest: const Color(0xFFFFFDF8),
              surfaceContainerLow: surfaceLow,
              surfaceContainer: surfaceMid,
              surfaceContainerHigh: surfaceHigh,
              surfaceContainerHighest: const Color(0xFFDDD2B7),
              onSurfaceVariant: onSurfaceVariant,
              outline: NouveauColors.gold.withValues(alpha: 0.42),
              outlineVariant: NouveauColors.gold.withValues(alpha: 0.22),
              shadow: NouveauColors.forest.withValues(alpha: 0.14),
              scrim: Colors.black.withValues(alpha: 0.55),
              inverseSurface: NouveauColors.obsidian,
              onInverseSurface: NouveauColors.ivory,
              inversePrimary: NouveauColors.nightSage,
            ),
            goldStroke: NouveauColors.gold.withValues(alpha: 0.42),
            vineStroke: NouveauColors.leaf.withValues(alpha: 0.58),
            blossomFill: NouveauColors.wisteria,
            glassFill: NouveauColors.softIvory.withValues(alpha: 0.78),
            glassBorder: NouveauColors.gold.withValues(alpha: 0.36),
            shadowColor: NouveauColors.forest.withValues(alpha: 0.11),
            swatchColor: NouveauColors.leaf,
          );
        } else {
          return _buildNeutralDark(
            kind: palette,
            primary: NouveauColors.nightSage,
            secondary: const Color(0xFF6FB86B),
            tertiary: NouveauColors.moonIris,
            error: const Color(0xFFE57B7B),
            blossomFill: NouveauColors.nightSage,
          );
        }

      case BotanicalPalette.iris:
        if (!isDark) {
          const surface = Color(0xFFF4F0FA);
          const surfaceLow = Color(0xFFFAF8FE);
          const surfaceMid = Color(0xFFECE5F6);
          const surfaceHigh = Color(0xFFE2D8F0);
          const primary = Color(0xFF5D4289);
          const secondary = NouveauColors.wisteria;
          const tertiary = NouveauColors.leaf;
          const primaryContainer = Color(0xFFE7DDF7);
          const secondaryContainer = Color(0xFFEEE7FA);
          const tertiaryContainer = Color(0xFFDDEBD9);
          const error = Color(0xFF9E3342);
          const onSurface = Color(0xFF1D1729);
          const onSurfaceVariant = Color(0xFF524966);

          return NouveauPalette(
            kind: palette,
            brightness: brightness,
            scheme: ColorScheme(
              brightness: Brightness.light,
              primary: primary,
              onPrimary: _contrastingInk(primary),
              primaryContainer: primaryContainer,
              onPrimaryContainer: _contrastingInk(primaryContainer),
              secondary: secondary,
              onSecondary: _contrastingInk(secondary),
              secondaryContainer: secondaryContainer,
              onSecondaryContainer: _contrastingInk(secondaryContainer),
              tertiary: tertiary,
              onTertiary: _contrastingInk(tertiary),
              tertiaryContainer: tertiaryContainer,
              onTertiaryContainer: _contrastingInk(tertiaryContainer),
              error: error,
              onError: _contrastingInk(error),
              surface: surface,
              onSurface: onSurface,
              surfaceContainerLowest: const Color(0xFFFEFDFF),
              surfaceContainerLow: surfaceLow,
              surfaceContainer: surfaceMid,
              surfaceContainerHigh: surfaceHigh,
              surfaceContainerHighest: const Color(0xFFD8CBEB),
              onSurfaceVariant: onSurfaceVariant,
              outline: NouveauColors.gold.withValues(alpha: 0.42),
              outlineVariant: NouveauColors.gold.withValues(alpha: 0.22),
              shadow: primary.withValues(alpha: 0.14),
              scrim: Colors.black.withValues(alpha: 0.55),
              inverseSurface: NouveauColors.obsidian,
              onInverseSurface: surface,
              inversePrimary: NouveauColors.moonIris,
            ),
            goldStroke: NouveauColors.gold.withValues(alpha: 0.42),
            vineStroke: NouveauColors.wisteria.withValues(alpha: 0.54),
            blossomFill: NouveauColors.moonIris,
            glassFill: surfaceLow.withValues(alpha: 0.78),
            glassBorder: NouveauColors.gold.withValues(alpha: 0.34),
            shadowColor: primary.withValues(alpha: 0.11),
            swatchColor: NouveauColors.wisteria,
          );
        } else {
          return _buildNeutralDark(
            kind: palette,
            primary: NouveauColors.moonIris,
            secondary: const Color(0xFFA78BFA),
            tertiary: NouveauColors.nightSage,
            error: const Color(0xFFE98594),
            blossomFill: NouveauColors.moonIris,
          );
        }

      case BotanicalPalette.coralRose:
        if (!isDark) {
          const surface = Color(0xFFFAF1F3);
          const surfaceLow = Color(0xFFFDF8F9);
          const surfaceMid = Color(0xFFF3E5E8);
          const surfaceHigh = Color(0xFFEBD8DD);
          const primary = NouveauColors.coralRose;
          const secondary = Color(0xFFB56074);
          const tertiary = NouveauColors.leaf;
          const primaryContainer = Color(0xFFF6DCE2);
          const secondaryContainer = Color(0xFFF8E6EA);
          const tertiaryContainer = Color(0xFFDDEBD8);
          const error = Color(0xFF9E2B2B);
          const onSurface = Color(0xFF2B171D);
          const onSurfaceVariant = Color(0xFF664952);

          return NouveauPalette(
            kind: palette,
            brightness: brightness,
            scheme: ColorScheme(
              brightness: Brightness.light,
              primary: primary,
              onPrimary: _contrastingInk(primary),
              primaryContainer: primaryContainer,
              onPrimaryContainer: _contrastingInk(primaryContainer),
              secondary: secondary,
              onSecondary: _contrastingInk(secondary),
              secondaryContainer: secondaryContainer,
              onSecondaryContainer: _contrastingInk(secondaryContainer),
              tertiary: tertiary,
              onTertiary: _contrastingInk(tertiary),
              tertiaryContainer: tertiaryContainer,
              onTertiaryContainer: _contrastingInk(tertiaryContainer),
              error: error,
              onError: _contrastingInk(error),
              surface: surface,
              onSurface: onSurface,
              surfaceContainerLowest: const Color(0xFFFFFDFD),
              surfaceContainerLow: surfaceLow,
              surfaceContainer: surfaceMid,
              surfaceContainerHigh: surfaceHigh,
              surfaceContainerHighest: const Color(0xFFE3CCD2),
              onSurfaceVariant: onSurfaceVariant,
              outline: NouveauColors.gold.withValues(alpha: 0.42),
              outlineVariant: NouveauColors.gold.withValues(alpha: 0.22),
              shadow: primary.withValues(alpha: 0.14),
              scrim: Colors.black.withValues(alpha: 0.55),
              inverseSurface: NouveauColors.obsidian,
              onInverseSurface: surface,
              inversePrimary: NouveauColors.roseQuartz,
            ),
            goldStroke: NouveauColors.gold.withValues(alpha: 0.42),
            vineStroke: NouveauColors.coralRose.withValues(alpha: 0.52),
            blossomFill: NouveauColors.roseQuartz,
            glassFill: surfaceLow.withValues(alpha: 0.78),
            glassBorder: NouveauColors.gold.withValues(alpha: 0.34),
            shadowColor: primary.withValues(alpha: 0.11),
            swatchColor: NouveauColors.coralRose,
          );
        } else {
          return _buildNeutralDark(
            kind: palette,
            primary: NouveauColors.roseQuartz,
            secondary: const Color(0xFFE07A94),
            tertiary: NouveauColors.nightSage,
            error: const Color(0xFFFF8A8A),
            blossomFill: NouveauColors.roseQuartz,
          );
        }

      case BotanicalPalette.azure:
        if (!isDark) {
          const surface = Color(0xFFF2F6FA);
          const surfaceLow = Color(0xFFF8FBFE);
          const surfaceMid = Color(0xFFE5EEF6);
          const surfaceHigh = Color(0xFFD9E6F2);
          const primary = NouveauColors.azure;
          const secondary = Color(0xFF4B84B8);
          const tertiary = NouveauColors.wisteria;
          const primaryContainer = Color(0xFFD7E7F5);
          const secondaryContainer = Color(0xFFE3EEF8);
          const tertiaryContainer = Color(0xFFEBE4F5);
          const error = Color(0xFF9E3333);
          const onSurface = Color(0xFF14212E);
          const onSurfaceVariant = Color(0xFF45596D);

          return NouveauPalette(
            kind: palette,
            brightness: brightness,
            scheme: ColorScheme(
              brightness: Brightness.light,
              primary: primary,
              onPrimary: _contrastingInk(primary),
              primaryContainer: primaryContainer,
              onPrimaryContainer: _contrastingInk(primaryContainer),
              secondary: secondary,
              onSecondary: _contrastingInk(secondary),
              secondaryContainer: secondaryContainer,
              onSecondaryContainer: _contrastingInk(secondaryContainer),
              tertiary: tertiary,
              onTertiary: _contrastingInk(tertiary),
              tertiaryContainer: tertiaryContainer,
              onTertiaryContainer: _contrastingInk(tertiaryContainer),
              error: error,
              onError: _contrastingInk(error),
              surface: surface,
              onSurface: onSurface,
              surfaceContainerLowest: const Color(0xFFFCFEFF),
              surfaceContainerLow: surfaceLow,
              surfaceContainer: surfaceMid,
              surfaceContainerHigh: surfaceHigh,
              surfaceContainerHighest: const Color(0xFFCADBED),
              onSurfaceVariant: onSurfaceVariant,
              outline: NouveauColors.gold.withValues(alpha: 0.42),
              outlineVariant: NouveauColors.gold.withValues(alpha: 0.22),
              shadow: primary.withValues(alpha: 0.14),
              scrim: Colors.black.withValues(alpha: 0.55),
              inverseSurface: NouveauColors.obsidian,
              onInverseSurface: surface,
              inversePrimary: NouveauColors.moonAzure,
            ),
            goldStroke: NouveauColors.gold.withValues(alpha: 0.42),
            vineStroke: NouveauColors.azure.withValues(alpha: 0.52),
            blossomFill: const Color(0xFF6BAEE8),
            glassFill: surfaceLow.withValues(alpha: 0.78),
            glassBorder: NouveauColors.gold.withValues(alpha: 0.34),
            shadowColor: primary.withValues(alpha: 0.11),
            swatchColor: NouveauColors.azure,
          );
        } else {
          return _buildNeutralDark(
            kind: palette,
            primary: NouveauColors.moonAzure,
            secondary: const Color(0xFF6BAEE8),
            tertiary: NouveauColors.moonIris,
            error: const Color(0xFFFF8A8A),
            blossomFill: NouveauColors.moonAzure,
          );
        }
    }
  }

  /// Picks a WCAG 4.5:1+ readable ink color for [background], inspired by Panache.
  static Color _contrastingInk(
    Color background, {
    Color lightInk = NouveauColors.softIvory,
    Color darkInk = const Color(0xFF121316),
  }) {
    final lightRatio = _contrastRatio(background, lightInk);
    final darkRatio = _contrastRatio(background, darkInk);
    if (lightRatio >= 4.5 && lightRatio >= darkRatio) return lightInk;
    if (darkRatio >= 4.5 && darkRatio >= lightRatio) return darkInk;
    return lightRatio >= darkRatio ? Colors.white : Colors.black;
  }

  static double _contrastRatio(Color a, Color b) {
    final la = a.computeLuminance();
    final lb = b.computeLuminance();
    final lighter = math.max(la, lb);
    final darker = math.min(la, lb);
    return (lighter + 0.05) / (darker + 0.05);
  }

  NouveauPalette lerp(NouveauPalette other, double t) {
    return NouveauPalette(
      kind: t < 0.5 ? kind : other.kind,
      brightness: t < 0.5 ? brightness : other.brightness,
      scheme: ColorScheme.lerp(scheme, other.scheme, t),
      goldStroke: Color.lerp(goldStroke, other.goldStroke, t) ?? other.goldStroke,
      vineStroke: Color.lerp(vineStroke, other.vineStroke, t) ?? other.vineStroke,
      blossomFill:
          Color.lerp(blossomFill, other.blossomFill, t) ?? other.blossomFill,
      glassFill: Color.lerp(glassFill, other.glassFill, t) ?? other.glassFill,
      glassBorder:
          Color.lerp(glassBorder, other.glassBorder, t) ?? other.glassBorder,
      shadowColor:
          Color.lerp(shadowColor, other.shadowColor, t) ?? other.shadowColor,
      swatchColor:
          Color.lerp(swatchColor, other.swatchColor, t) ?? other.swatchColor,
    );
  }
}
