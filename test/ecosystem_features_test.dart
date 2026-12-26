import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/core/share/shiori_share.dart';
import 'package:shiori/data/anilist/anilist_client.dart';
import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/data/downloads/hls_download_manager.dart';
import 'package:shiori/data/nine_anime/nine_anime_client.dart';
import 'package:shiori/data/nine_anime/nine_anime_parser.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/screens/anime_detail_screen.dart';
import 'package:shiori/ui/screens/shelf_screen.dart';

const String _sampleDetailHtml = '''
<html><body>
  <div class="ix-cover"><img src="https://9anime.ms/bg.webp"/></div>
  <div class="ix-poster"><img src="https://9anime.ms/poster.webp"/></div>
  <h1 class="ix-flip" data-ix-en="Appraisal Skill S3" data-ix-jp="Tensei Kizoku S3">Appraisal Skill S3</h1>
  <div class="ix-meta">
    <span class="ix-tag">Series</span>
    <span class="ix-tag s">SUB 12</span>
    <span class="ix-tag d">DUB 11</span>
    <span class="ix-tag">2026</span>
    <span class="ix-tag">Score 7.4</span>
    <span class="ix-tag">Complete</span>
  </div>
  <section id="ix-t-about">
    <div class="ix-story">In the third chapter of Tensei Kizoku...</div>
    <dl class="ix-facts">
      <div><dt>Aired</dt><dd>27 Sep 2026</dd></div>
      <div><dt>Season</dt><dd><a href="https://9anime.ms/browse?season=FALL&amp;year=2026">Fall 2026</a></dd></div>
      <div><dt>Episodes</dt><dd>12</dd></div>
      <div><dt>Status</dt><dd>Complete</dd></div>
      <div><dt>Score</dt><dd>7.4 of 10</dd></div>
      <div><dt>Rated</dt><dd>PG</dd></div>
      <div><dt>Studio</dt><dd><a class="ix-chip" href="/studio/geyeg">GeyeG Pictures</a></dd></div>
      <div><dt>Genres</dt><dd><a class="ix-chip" href="/genre/adventure-anime">Adventure</a> <a class="ix-chip" href="/genre/fantasy-anime">Fantasy</a></dd></div>
      <div><dt>Japanese name</dt><dd><a href="/jp">Tensei Kizoku 3rd Season</a> <span class="ix-mute">転生貴族 第3期</span></dd></div>
      <div><dt>Elsewhere</dt><dd><a href="https://myanimelist.net/anime/60601">MyAnimeList</a> &middot; <a href="https://anilist.co/anime/185756">AniList</a></dd></div>
    </dl>
  </section>
  <section id="ix-t-eps">
    <a class="ix-ep" href="/watch-ep-1" data-ep="1" data-name="Episode 1"><i class="ix-tag s">SUB</i><i class="ix-tag d">DUB</i></a>
  </section>
  <footer>
    <a href="/genre/cars-anime">Cars</a>
    <a href="/genre/mecha-anime">Mecha</a>
  </footer>
</body></html>
''';

class _StubClient extends NineAnimeClient {
  _StubClient(this.detail);

  final AnimeDetail detail;

  @override
  Future<AnimeDetail> fetchDetail(String infoUrl) async => detail;
}

class _StubAniListClient extends AniListClient {
  @override
  Future<AniListMediaInfo?> fetchMedia({
    int? id,
    int? malId,
    String? search,
    String? token,
    bool includeRichDetails = false,
    bool includeRecommendations = false,
  }) async {
    return const AniListMediaInfo(
      id: 185756,
      idMal: 60601,
      siteUrl: 'https://anilist.co/anime/185756',
      englishTitle: 'Appraisal Skill S3',
      romajiTitle: 'Tensei Kizoku 3rd Season',
      nativeTitle: '転生貴族 第3期',
      averageScore: 76,
      popularity: 42000,
      favourites: 850,
      duration: 24,
      episodes: 12,
      source: 'LIGHT_NOVEL',
      studios: ['GeyeG Pictures'],
      genres: ['Adventure', 'Fantasy'],
      recommendations: [
        AniListRelatedItem(
          id: 154587,
          title: 'Frieren: Beyond Journey\'s End',
          averageScore: 91,
          format: 'TV',
        ),
      ],
    );
  }
}

void main() {
  test(
    'NineAnimeParser extracts full 9anime metadata including Elsewhere IDs',
    () {
      const parser = NineAnimeParser();
      final detail = parser.parseDetailHtml(
        _sampleDetailHtml,
        'https://9anime.ms/info/22f6c-appraisal-s3',
      );

      expect(detail.type, 'Series');
      expect(detail.aired, '27 Sep 2026');
      expect(detail.season, 'Fall 2026');
      expect(detail.episodesCount, '12');
      expect(detail.status, 'Complete');
      expect(detail.score, '7.4');
      expect(detail.rated, 'PG');
      expect(detail.studios, ['GeyeG Pictures']);
      expect(detail.genres, ['Adventure', 'Fantasy']);
      expect(detail.romajiTitle, 'Tensei Kizoku 3rd Season');
      expect(detail.nativeTitle, '転生貴族 第3期');
      expect(detail.malId, 60601);
      expect(detail.malUrl, 'https://myanimelist.net/anime/60601');
      expect(detail.anilistId, 185756);
      expect(detail.anilistUrl, 'https://anilist.co/anime/185756');
    },
  );

  test(
    'HLS master variant selection and local playlist rewriting work accurately',
    () {
      const master = '''
#EXTM3U
#EXT-X-STREAM-INF:BANDWIDTH=800000,RESOLUTION=640x360
low/index.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=3500000,RESOLUTION=1920x1080
high/index.m3u8
''';
      final best = selectBestHlsVariant(
        master,
        Uri.parse('https://cdn.example.com/hls/master.m3u8'),
      );
      expect(best, 'https://cdn.example.com/hls/high/index.m3u8');

      const media = '''
#EXTM3U
#EXT-X-VERSION:3
#EXT-X-KEY:METHOD=AES-128,URI="enc.key"
#EXT-X-MAP:URI="init.mp4"
#EXTINF:6.0,
part1.ts
#EXTINF:6.0,
https://cdn.example.com/hls/high/part2.ts
#EXT-X-ENDLIST
''';
      final parsed = parseHlsMediaPlaylist(
        media,
        Uri.parse('https://cdn.example.com/hls/high/index.m3u8'),
      );
      expect(parsed.auxFiles.length, 2);
      expect(
        parsed.auxFiles[0].remoteUrl,
        'https://cdn.example.com/hls/high/enc.key',
      );
      expect(parsed.auxFiles[0].localName, 'key_0.bin');
      expect(
        parsed.auxFiles[1].remoteUrl,
        'https://cdn.example.com/hls/high/init.mp4',
      );
      expect(parsed.auxFiles[1].localName, 'map_1.mp4');
      expect(parsed.segments.length, 2);
      expect(parsed.segments[0].localName, 'seg_00000.ts');
      expect(parsed.segments[1].localName, 'seg_00001.ts');
      expect(parsed.rewrittenPlaylist, contains('URI="key_0.bin"'));
      expect(parsed.rewrittenPlaylist, contains('URI="map_1.mp4"'));
      expect(parsed.rewrittenPlaylist, contains('seg_00000.ts'));
      expect(parsed.rewrittenPlaylist, contains('seg_00001.ts'));
    },
  );

  test(
    'AniList OAuth URL builder and share formatter produce expected output',
    () {
      expect(
        AniListClient.buildAuthorizeUrl('12345'),
        'https://anilist.co/api/v2/oauth/authorize?client_id=12345&response_type=token',
      );
      final shareText = ShioriShare.formatAnimeShareText(
        title: 'Appraisal Skill S3',
        episodeLabel: '第 8 集',
        score: '7.4',
        season: 'Fall 2026',
        url: 'https://anilist.co/anime/185756',
      );
      expect(shareText, contains('Appraisal Skill S3 · 第 8 集'));
      expect(shareText, contains('Fall 2026 · ★ 7.4'));
      expect(shareText, contains('https://anilist.co/anime/185756'));
    },
  );

  testWidgets(
    'AnimeDetailScreen displays full metadata archive and ecosystem actions',
    (WidgetTester tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final parsed = const NineAnimeParser().parseDetailHtml(
        _sampleDetailHtml,
        'https://9anime.ms/info/22f6c-appraisal-s3',
      );
      final controller = AppController(
        client: _StubClient(parsed),
        anilist: _StubAniListClient(),
      );
      await tester.runAsync(() => controller.bootstrap(fetchRemote: false));

      tester.view.physicalSize = const Size(420, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          locale: AppLanguage.zh.locale,
          supportedLocales: AppLanguage.supportedLocales,
          localizationsDelegates: AppLanguage.localizationsDelegates,
          theme: buildNouveauTheme(BotanicalPalette.celadon, Brightness.light),
          home: AnimeDetailScreen(
            controller: controller,
            infoUrl: parsed.infoUrl,
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 500));

      expect(find.text('离线缓存'), findsOneWidget);
      expect(find.text('分享'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.text('选集列表'),
        220,
        scrollable: find.byType(Scrollable).first,
      );
      final epsTop = tester.getTopLeft(find.text('选集列表')).dy;

      await tester.scrollUntilVisible(
        find.text('番剧档案'),
        220,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('番剧档案'), findsOneWidget);
      expect(find.text('2026 年 9 月 27 日'), findsOneWidget);
      expect(find.text('2026 秋季'), findsOneWidget);
      expect(find.text('冒险'), findsOneWidget);
      expect(find.text('已完结'), findsWidgets);
      expect(find.text('GeyeG Pictures'), findsWidgets);
      expect(find.text('MyAnimeList'), findsOneWidget);
      expect(find.text('Cars'), findsNothing);
      expect(epsTop, isNonNegative);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('ShelfScreen renders 离线缓存 pane and AniList settings card', (
    WidgetTester tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final controller = AppController(anilist: _StubAniListClient());
    await tester.runAsync(() => controller.bootstrap(fetchRemote: false));

    tester.view.physicalSize = const Size(420, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        locale: AppLanguage.zh.locale,
        supportedLocales: AppLanguage.supportedLocales,
        localizationsDelegates: AppLanguage.localizationsDelegates,
        theme: buildNouveauTheme(BotanicalPalette.azure, Brightness.dark),
        home: Scaffold(body: ShelfScreen(controller: controller)),
      ),
    );
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('离线缓存'), findsOneWidget);
    await tester.tap(find.text('离线缓存'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('暂无离线缓存'), findsOneWidget);

    await tester.pumpWidget(
      MaterialApp(
        locale: AppLanguage.zh.locale,
        supportedLocales: AppLanguage.supportedLocales,
        localizationsDelegates: AppLanguage.localizationsDelegates,
        theme: buildNouveauTheme(BotanicalPalette.azure, Brightness.dark),
        home: Scaffold(
          body: ShelfScreen(controller: controller, settingsOnly: true),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 400));

    await tester.scrollUntilVisible(
      find.text('AniList 生态'),
      220,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('AniList 生态'), findsOneWidget);
    await tester.tap(find.text('AniList 生态'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('连接 AniList 生态'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
