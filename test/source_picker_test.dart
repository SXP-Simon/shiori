import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/ui/player/source_picker.dart';
import 'package:shiori_ui/shiori_ui.dart';

void main() {
  for (final language in AppLanguage.values) {
    testWidgets(
      '${language.name} source choices, preference and retry are independent',
      (tester) async {
        var switched = 0;
        var pinned = 0;
        var retry = 0;
        var online = 0;
        var auto = false;
        Widget page(
          double width,
          double scale,
          Brightness brightness, {
          bool pending = false,
        }) => MaterialApp(
          theme: buildNouveauTheme(BotanicalPalette.defaultPalette, brightness),
          locale: language.locale,
          localizationsDelegates: AppLanguage.localizationsDelegates,
          supportedLocales: AppLanguage.supportedLocales,
          home: MediaQuery(
            data: MediaQueryData(
              size: Size(width, 560),
              textScaler: TextScaler.linear(scale),
            ),
            child: Scaffold(
              body: SizedBox(
                width: width,
                height: 560,
                child: PlayerSourcePicker(
                  items: [
                    PlayerSourceItem(
                      label: 'Source A',
                      description: 'Automatic · Source 1',
                      icon: Icons.public,
                      active: true,
                      onPlay: () => switched++,
                      onPin: () => pinned++,
                    ),
                    PlayerSourceItem(
                      label: '线路二 · ${'Streaming a long name ' * 6}',
                      description: 'This site needs sign-in or verification.',
                      icon: Icons.public,
                      failed: true,
                      pinned: true,
                      onPage: () => online++,
                      onPin: () => pinned++,
                      onPlay: () => switched++,
                    ),
                  ],
                  problems: const ['Source that was not matched'],
                  status: 'Checking subscriptions for Episode 42.',
                  pending: pending,
                  autoNext: auto,
                  onAutoNext: (value) => auto = value,
                  onRecheck: () => retry++,
                  onMatch: () {},
                  onManage: () {},
                  onClearPin: () {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpWidget(page(500, 1, Brightness.light));
        await tester.pumpAndSettle();
        await tester.tap(find.byIcon(Icons.push_pin_outlined).last);
        await tester.pumpAndSettle();
        expect((switched, pinned), (0, 1));
        await tester.tap(find.text('Source A'));
        await tester.pumpAndSettle();
        expect((switched, pinned), (1, 1));
        await tester.tap(find.byIcon(Icons.refresh_rounded));
        await tester.pumpAndSettle();
        expect(retry, 1);
        await tester.ensureVisible(find.byIcon(Icons.open_in_new_rounded));
        await tester.tap(find.byIcon(Icons.open_in_new_rounded));
        await tester.pumpAndSettle();
        expect((switched, online), (1, 1));
        await tester.ensureVisible(find.byType(Switch));
        await tester.tap(find.byType(Switch));
        await tester.pumpAndSettle();
        expect(auto, isTrue);
        for (final width in [260.0, 320.0, 389.0, 620.0]) {
          await tester.pumpWidget(
            page(width, 1.9, Brightness.dark, pending: true),
          );
          await tester.pump(const Duration(milliseconds: 300));
          expect(tester.takeException(), isNull);
          await tester.drag(find.byType(ListView), const Offset(0, -1400));
          await tester.pump(const Duration(milliseconds: 500));
          expect(tester.takeException(), isNull);
        }
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }
}
