import 'package:flutter/services.dart';
import 'package:shiori_ui/shiori_ui.dart';

/// Measure both scripts with the fonts used in the app. The square glyphs in
/// Flutter's default test font force compact Latin headings into the wrapping
/// layout even at ordinary phone widths.
Future<void> loadShioriFonts() async {
  for (final (family, asset) in [
    (kNouveauDisplayFont, 'PlayfairDisplay-Variable.ttf'),
    (kNouveauCjkFont, 'ShioriText-Regular.ttf'),
  ]) {
    final loader = FontLoader(family);
    loader.addFont(rootBundle.load('packages/shiori_ui/assets/fonts/$asset'));
    await loader.load();
  }
}
