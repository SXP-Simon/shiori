import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/widgets/anilist_sheets.dart';
import 'package:shiori_ui/shiori_ui.dart';

void main() {
  testWidgets('AniList client ID and both OAuth actions fit a narrow sheet', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(280, 480);
    addTearDown(tester.view.reset);
    final app = AppController();
    addTearDown(app.dispose);
    await tester.pumpWidget(
      MaterialApp(
        locale: AppLanguage.en.locale,
        supportedLocales: AppLanguage.supportedLocales,
        localizationsDelegates: AppLanguage.localizationsDelegates,
        theme: buildNouveauTheme(
          BotanicalPalette.defaultPalette,
          Brightness.light,
        ),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(2)),
          child: child!,
        ),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showAniListConnectSheet(context, app),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    final input = find.byType(TextField).first;
    final create = find.text('Create app');
    await tester.ensureVisible(input);
    await tester.pumpAndSettle();
    final width = tester.getSize(input).width;
    expect(width, greaterThan(150));
    expect(create.hitTestable(), findsOneWidget);
    await tester.enterText(input, '31abc415');
    await tester.pumpAndSettle();
    expect(find.text('31415'), findsOneWidget);
    expect(tester.getSize(input).width, closeTo(width, 1));
    expect(find.text('Get token').hitTestable(), findsOneWidget);
    tester.view.viewInsets = const FakeViewPadding(bottom: 180);
    await tester.pumpAndSettle();
    final token = find.byKey(const ValueKey('anilist-token'));
    await tester.ensureVisible(token);
    await tester.pumpAndSettle();
    expect(token.hitTestable(), findsOneWidget);
  });
}
