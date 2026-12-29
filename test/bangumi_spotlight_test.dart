import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shiori/data/bangumi/bangumi_models.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/bangumi/spotlight.dart';
import 'package:shiori_ui/shiori_ui.dart';

void main() {
  testWidgets('a new feed resets the poster while seasonal labels stay local', (
    t,
  ) async {
    final app = AppController();
    addTearDown(app.dispose);
    const shows = [
      BangumiSubject(
        id: 1,
        name: 'Morning',
        nameCn: '清晨',
        platform: 'TV',
        score: 8.32,
        summary: '12话 / 2026年1月7日 / 東京',
      ),
      BangumiSubject(
        id: 2,
        name: 'Evening',
        nameCn: '日暮',
        date: '2024-02-03',
        eps: 1,
        summary: '5话 / 2020年2月',
      ),
    ];
    Future<void> show({required bool chart, String? season}) async {
      await t.pumpWidget(
        MaterialApp(
          theme: buildNouveauTheme(app.palette, Brightness.dark),
          locale: AppLanguage.zh.locale,
          supportedLocales: AppLanguage.supportedLocales,
          localizationsDelegates: AppLanguage.localizationsDelegates,
          home: Scaffold(
            body: Align(
              alignment: Alignment.topCenter,
              child: BangumiSpotlight(
                app: app,
                items: shows,
                fromChart: chart,
                seasonLabel: season,
              ),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
    }

    await show(chart: true);
    final slides = t
        .widget<NouveauPosterSpotlight>(find.byType(NouveauPosterSpotlight))
        .slides;
    expect(slides.first.metadata, ['TV', '2026', '12 集']);
    expect(slides.first.rating, '8.3');
    expect(slides.last.metadata, ['2024', '1 集']);
    expect(shows.first.episodeCount, 0);
    expect(find.text('人气精选'), findsOneWidget);
    await t.tap(find.byTooltip('下一个推荐'));
    await t.pumpAndSettle();
    expect(find.text('日暮'), findsOneWidget);

    await show(chart: false);
    expect(find.text('今日放送'), findsOneWidget);
    expect(find.text('清晨'), findsOneWidget);
    expect(find.byTooltip('加入 Shiori 书签'), findsOneWidget);

    await show(chart: false, season: '1 月新番');
    expect(find.text('1 月新番'), findsOneWidget);
    expect(find.text('今日放送'), findsNothing);
    expect(find.byIcon(Icons.local_florist_rounded), findsOneWidget);
  });
}
