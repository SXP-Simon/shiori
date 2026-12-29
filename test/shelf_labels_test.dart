import 'dart:ui' show Tristate;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/screens/shelf_screen.dart';
import 'package:shiori_ui/shiori_ui.dart';

void main() {
  const english = ['Saved', 'History', 'Offline'];
  for (final (width, scale, language, labels) in [
    (320.0, 1.5, AppLanguage.zh, ['我的追番', '观看历史', '离线缓存']),
    (280.0, 2.0, AppLanguage.zh, ['追番', '历史', '离线']),
    (280.0, 2.0, AppLanguage.en, english),
    (320.0, 1.5, AppLanguage.en, english),
    (1180.0, 1.0, AppLanguage.en, english),
  ]) {
    testWidgets(
      'library labels stay readable and selectable at $width × $scale in $language',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(width, width == 280 ? 480 : 720);
        addTearDown(tester.view.reset);
        final pane = ValueNotifier(1);
        final app = AppController();
        addTearDown(pane.dispose);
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
            home: Scaffold(
              body: ShelfScreen(controller: app, paneNotifier: pane),
            ),
          ),
        );
        await tester.pumpAndSettle();
        void verify(int selected) {
          for (final (index, label) in labels.indexed) {
            final text = find.text(label);
            expect(text.hitTestable(), findsOneWidget);
            final paragraph = tester.renderObject<RenderParagraph>(
              find.descendant(of: text, matching: find.byType(RichText)),
            );
            expect(paragraph.didExceedMaxLines, isFalse, reason: label);
            final flags = tester
                .getSemantics(text)
                .getSemanticsData()
                .flagsCollection;
            expect(flags.isButton, isTrue);
            expect(
              flags.isSelected,
              index == selected ? Tristate.isTrue : Tristate.isFalse,
            );
          }
        }

        verify(1);
        await tester.tap(find.text(labels[2]));
        await tester.pumpAndSettle();
        expect(pane.value, 2);
        verify(2);
        await tester.tap(find.text(labels.first));
        await tester.pumpAndSettle();
        expect(pane.value, 0);
        verify(0);
        pane.value = 1;
        await tester.pumpAndSettle();
        verify(1);
        if (width == 1180) {
          expect(find.byIcon(Icons.history_rounded), findsOneWidget);
        }
      },
    );
  }
}
