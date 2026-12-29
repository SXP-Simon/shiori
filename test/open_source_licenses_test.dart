import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shiori/services/bangumi_licenses.dart';
import 'package:shiori/services/updates/update_controller.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/screens/settings_subpages.dart';
import 'package:shiori_ui/shiori_ui.dart';

class _Settings extends Fake implements AppController {
  @override
  final updates = UpdateController();
}

void main() {
  testWidgets(
    'updates opens registered native notices and returns to settings',
    (tester) async {
      // Isolate this test from the SDK's own changing set of package licenses.
      LicenseRegistry.reset();
      addTearDown(LicenseRegistry.reset);
      registerBangumiLicenses();
      final settings = _Settings();
      addTearDown(settings.updates.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: buildNouveauTheme(BotanicalPalette.celadon, Brightness.light),
          home: AppUpdatesSettingsScreen(controller: settings),
        ),
      );
      final entry = find.text('Open-source licenses');
      await tester.ensureVisible(entry);
      await tester.pumpAndSettle();
      await tester.tap(entry);
      await tester.pumpAndSettle();
      expect(find.byType(NouveauLicensePage), findsOneWidget);
      expect(find.byType(LicensePage), findsNothing);
      expect(find.text('Shiori'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'libcurl');
      await tester.pumpAndSettle();
      final package = find.textContaining('ech_http (libcurl');
      await tester.tap(package);
      await tester.pumpAndSettle();
      expect(
        find.textContaining('COPYRIGHT AND PERMISSION NOTICE'),
        findsOneWidget,
      );
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(package, findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(AppUpdatesSettingsScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
