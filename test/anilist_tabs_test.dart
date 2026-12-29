import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shiori_ui/shiori_ui.dart';

void main() {
  for (final segmented in [true, false]) {
    testWidgets(
      'Deep links reveal off-screen tabs without moving the page (segmented $segmented)',
      (t) async {
        final page = ScrollController(initialScrollOffset: 170);
        addTearDown(page.dispose);
        final selected = ValueNotifier<int>(6);
        addTearDown(selected.dispose);
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = const Size(320, 568);
        addTearDown(t.view.reset);
        await t.pumpWidget(
          MaterialApp(
            theme: buildNouveauTheme(
              BotanicalPalette.coralRose,
              Brightness.light,
            ),
            home: Scaffold(
              body: SingleChildScrollView(
                controller: page,
                child: Column(
                  children: [
                    const SizedBox(height: 240),
                    ValueListenableBuilder(
                      valueListenable: selected,
                      builder: (context, index, child) => NouveauTabs<int>(
                        selected: index,
                        options: {for (var i = 0; i < 7; i++) i: 'Tab $i'},
                        style: segmented
                            ? NouveauTabStyle.segmented
                            : NouveauTabStyle.pills,
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        onSelect: (value) => selected.value = value,
                      ),
                    ),
                    const SizedBox(height: 820),
                  ],
                ),
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
        expect(find.text('Tab 6').hitTestable(), findsOneWidget);
        expect(page.offset, 170);
        selected.value = 0;
        await t.pumpAndSettle();
        expect(find.text('Tab 0').hitTestable(), findsOneWidget);
        expect(page.offset, 170);
        await t.tap(find.text('Tab 1'));
        await t.pumpAndSettle();
        expect(selected.value, 1);
        selected.value = 5;
        await t.pumpAndSettle();
        t.view.physicalSize = const Size(230, 568);
        await t.pumpAndSettle();
        expect(find.text('Tab 5').hitTestable(), findsOneWidget);
        expect(page.offset, 170);
        // A normal drag is allowed to take the selection out of view.
        await t.drag(find.byType(NouveauTabs<int>), const Offset(640, 0));
        await t.pumpAndSettle();
        expect(find.text('Tab 0').hitTestable(), findsOneWidget);
        expect(selected.value, 5);
        expect(t.takeException(), isNull);
      },
    );
  }
}
