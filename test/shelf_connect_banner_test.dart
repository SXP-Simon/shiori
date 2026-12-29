import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/screens/shelf_screen.dart';
import 'package:shiori_ui/shiori_ui.dart';

class _ShelfController extends AppController {
  _ShelfController(this.useBangumi);

  @override
  final bool useBangumi;
}

void main() {
  for (final service in ['Bangumi', 'AniList']) {
    for (final (width, scale, language) in [
      (280.0, 2.0, AppLanguage.en),
      (280.0, 2.0, AppLanguage.zh),
      (320.0, 1.5, AppLanguage.en),
      (320.0, 1.5, AppLanguage.zh),
    ]) {
      testWidgets(
        'signed-out $service shelf opens the account sheet at $width × $scale in $language',
        (tester) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = Size(width, 480);
          addTearDown(tester.view.reset);
          final app = _ShelfController(service == 'Bangumi');
          addTearDown(app.dispose);
          await tester.pumpWidget(
            MaterialApp(
              locale: language.locale,
              supportedLocales: AppLanguage.supportedLocales,
              localizationsDelegates: AppLanguage.localizationsDelegates,
              theme: buildNouveauTheme(
                BotanicalPalette.defaultPalette,
                Brightness.light,
              ),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: TextScaler.linear(scale)),
                child: child!,
              ),
              home: Scaffold(body: ShelfScreen(controller: app)),
            ),
          );
          await tester.pumpAndSettle();
          final label = language.tr('连接 $service', 'Connect $service');
          final text = find.text(label);
          expect(text, findsOneWidget);
          expect(
            tester.renderObject<RenderParagraph>(text).didExceedMaxLines,
            isFalse,
          );
          await tester.ensureVisible(text);
          await tester.pumpAndSettle();
          final data = tester.getSemantics(text).getSemanticsData();
          expect(data.flagsCollection.isButton, isTrue);
          expect(data.hasAction(SemanticsAction.tap), isTrue);
          expect(data.label, contains(label));
          await tester.tap(text);
          await tester.pumpAndSettle();
          expect(
            find.descendant(
              of: find.byType(NouveauGlassBottomSheet),
              matching: find.text(label),
            ),
            findsOneWidget,
          );
          expect(tester.takeException(), isNull);
        },
      );
    }
  }
}
