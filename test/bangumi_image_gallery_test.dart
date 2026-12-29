import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shiori/ui/bangumi/rich_text.dart';
import 'package:shiori_ui/shiori_ui.dart';

void main() {
  testWidgets('hidden Bangumi images never enter the resolver or gallery', (
    t,
  ) async {
    const visible = 'https://lain.bgm.tv/pic/photo/l/aa/01/1.jpg';
    const hidden = 'https://lain.bgm.tv/pic/photo/l/bb/02/2.jpg';
    final resolved = <String>[];
    await t.pumpWidget(
      MaterialApp(
        theme: buildNouveauTheme(BotanicalPalette.coralRose, Brightness.light),
        builder: (context, child) => NouveauNetworkImageScope(
          resolve: (image) {
            resolved.add(image.url);
            return image;
          },
          child: child!,
        ),
        home: const Scaffold(
          body: SingleChildScrollView(
            child: BgmBody(
              '[img=210x120]$visible[/img]\n'
              '[mask][img]$hidden[/img][/mask]',
              full: true,
            ),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    final inline = find.byType(NouveauInlineImage);
    expect(t.widget<NouveauInlineImage>(inline).width, 210);
    expect(t.widget<NouveauInlineImage>(inline).height, 120);
    expect(resolved, isNotEmpty);
    expect(resolved, everyElement(visible));
    await t.tapAt(t.getTopLeft(inline) + const Offset(10, 10));
    await t.pumpAndSettle();
    final gallery = find.byType(NouveauImageGallery);
    expect(t.widget<NouveauImageGallery>(gallery).images, const [
      NetworkImage(visible),
    ]);
    expect(resolved, everyElement(visible));
    expect(find.byTooltip('Next image'), findsNothing);
    await t.tap(find.byTooltip('Close'));
    await t.pumpAndSettle();
    await t.tap(find.text('Show spoilers'));
    await t.pumpAndSettle();
    expect(inline, findsNWidgets(2));
    expect(resolved, contains(hidden));
    await t.tapAt(t.getTopLeft(inline.last) + const Offset(10, 10));
    await t.pumpAndSettle();
    expect(find.text('2 / 2'), findsOneWidget);
    expect(t.widget<NouveauImageGallery>(gallery).images, const [
      NetworkImage(visible),
      NetworkImage(hidden),
    ]);
  });
}
