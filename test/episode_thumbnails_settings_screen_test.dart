import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/data/episode_thumbnails.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/screens/episode_thumbnails_settings_screen.dart';
import 'package:shiori_ui/shiori_ui.dart';

void main() {
  testWidgets(
    'EpisodeThumbnailsSettingsScreen toggles stills, switches provider, and saves TMDB key',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final controller = AppController();
      await controller.store.init();

      await tester.pumpWidget(
        MaterialApp(
          theme: buildNouveauTheme(
            BotanicalPalette.defaultPalette,
            Brightness.light,
          ),
          home: EpisodeThumbnailsSettingsScreen(controller: controller),
        ),
      );

      expect(find.text('Show episode stills'), findsOneWidget);
      expect(find.text('AniZip community'), findsOneWidget);
      expect(find.text('TMDB'), findsOneWidget);

      // Select TMDB -> reveals sensitive key field
      await tester.tap(find.text('TMDB'));
      await tester.pumpAndSettle();
      expect(
        controller.episodeThumbnailSettings.provider,
        EpisodeThumbnailProvider.tmdb,
      );
      expect(find.byType(NouveauTextField), findsOneWidget);

      // Enter key and save
      await tester.enterText(find.byType(TextField), 'demo-tmdb-key');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(controller.episodeThumbnailSettings.tmdbApiKey, 'demo-tmdb-key');

      // Disable stills completely -> hides provider section
      await tester.tap(find.byType(NouveauSwitch));
      await tester.pumpAndSettle();
      expect(controller.episodeThumbnailSettings.enabled, isFalse);
      expect(find.text('Fallback provider'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
