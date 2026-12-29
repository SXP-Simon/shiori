import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shiori/core/share/shiori_share.dart';
import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/data/bangumi/bangumi_models.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/services/clipboard_link_service.dart';
import 'package:shiori_ui/shiori_ui.dart';

const _show = BangumiSubject(
  id: 93739,
  name: 'ピンポン THE ANIMATION',
  nameCn: '乒乓',
  platform: 'TV',
  date: '2014-04-10',
  eps: 11,
  totalEpisodes: 14,
  score: 8.7,
  summary: '两个少年从小一起练球。球台两侧，迎接他们的是不同的挑战。',
  metaTags: ['TV', '日本', '运动', '漫画改'],
  tags: ['运动', '2014年', '热血', 'spoiler'],
  info: {'导演': '湯浅政明', '官方网站': 'https://example.org/private'},
);

final _intro = AnimeShare(title: '乒乓', chinese: true, bangumi: _show);

void main() {
  test('AniList volumes are independent of chapters and anime episodes', () {
    String facts(AniListMediaInfo media, {bool chinese = false}) =>
        AnimeShare(title: 'Post', chinese: chinese, aniList: media).facts;
    const novel = AniListMediaInfo(
      id: 3,
      kind: AniListKind.manga,
      format: 'NOVEL',
      siteUrl: 'https://anilist.co/manga/3',
      details: AniListMediaDetails(volumes: 1),
    );
    expect(facts(novel), 'Novel · 1 volume');
    expect(facts(novel, chinese: true), '小说 · 1 卷');
    const comic = AniListMediaInfo(
      id: 4,
      kind: AniListKind.manga,
      format: 'MANGA',
      siteUrl: 'https://anilist.co/manga/4',
      details: AniListMediaDetails(chapters: 36, volumes: 4),
    );
    expect(facts(comic), 'Manga · 36 chapters · 4 volumes');
    expect(facts(comic, chinese: true), '漫画 · 36 话 · 4 卷');
    expect(
      facts(
        const AniListMediaInfo(
          id: 5,
          siteUrl: 'https://anilist.co/anime/5',
          episodes: 12,
          details: AniListMediaDetails(volumes: 3),
        ),
      ),
      '12 episodes',
    );
    for (final unknown in [null, 0, -1]) {
      expect(
        facts(
          AniListMediaInfo(
            id: 6,
            kind: AniListKind.manga,
            siteUrl: 'https://anilist.co/manga/6',
            details: AniListMediaDetails(volumes: unknown),
          ),
        ),
        isEmpty,
      );
    }
  });

  test(
    'Bangumi text includes its original title, main episode count, genre, credit and synopsis',
    () {
      final text = _intro.text(_show.siteUrl);
      expect(text, '''《乒乓》
ピンポン THE ANIMATION
2014 年 4 月 · TV · 11 集 · ★ 8.7
运动 / 漫画改 / 热血 · 导演 湯浅政明

${_show.summary}
https://bgm.tv/subject/93739''');
      expect(ClipboardLinkDetector.extractLinks(text), hasLength(1));
      expect(
        ClipboardLinkDetector.extractLinks(text.replaceAll('\n', '')),
        hasLength(1),
      );
    },
  );

  test(
    'AniList uses public percent, avoids private list fields, markup, extra URLs and spoilers',
    () {
      final media = AniListMediaInfo.fromGraphQl({
        'id': 20607,
        'type': 'ANIME',
        'title': {'english': 'Ping Pong', 'native': 'ピンポン'},
        'seasonYear': 2014,
        'season': 'SPRING',
        'averageScore': 85,
        'format': 'TV',
        'episodes': 11,
        'genres': ['Sports', 'Drama'],
        'description':
            '<p>Friends &amp; rivals.<br>Matches begin.</p>'
            '<span class="spoiler">SECRET</span> https://example.com/hidden ~!the final result!~',
        'mediaListEntry': {
          'id': 12,
          'mediaId': 20607,
          'status': 'CURRENT',
          'progress': 4,
          'private': true,
          'score': 2,
          'notes': 'private note',
        },
      });
      expect(media.mediaListEntry?.isPrivate, isTrue);
      final intro = AnimeShare(
        title: 'Ping Pong',
        chinese: false,
        aniList: media,
      );
      expect(intro.facts, 'Spring 2014 · TV · 11 episodes · ★ 85%');
      expect(intro.summary, 'Friends & rivals. Matches begin.');
      expect(intro.credits, 'Sports / Drama');
      expect(intro.text(media.siteUrl), isNot(contains('private')));
      expect(
        ClipboardLinkDetector.extractLinks(intro.text(media.siteUrl)),
        hasLength(1),
      );
      final zh = AnimeShare(title: 'Ping Pong', chinese: true, aniList: media);
      expect(zh.facts, '2014 年春季 · TV · 11 集 · ★ 85%');
      expect(zh.credits, '运动 / 剧情');
    },
  );

  test(
    'one episode shares the series facts and does not invent an episode count or a score',
    () {
      const source = AnimeDetail(
        slug: 's',
        enTitle: 'First Serve',
        jpTitle: 'First Serve',
        posterUrl: '',
        infoUrl: 'https://9anime.ms/info/s',
        year: '2023',
        season: 'Fall 2023',
        type: 'TV',
        synopsis: 'A new player takes the court. (Source: Example)',
        score: '7.4 of 10',
        episodesCount: '?',
        genres: ['Sports'],
        studios: ['Studio 1'],
      );
      final item = AnimeShare(
        title: 'First Serve',
        chinese: false,
        source: source,
        episode: 'Episode 3',
      );
      expect(item.text(source.infoUrl), '''First Serve · Episode 3
Fall 2023 · TV · ★ 7.4
Sports · Studio 1

A new player takes the court.
https://9anime.ms/info/s''');
      expect(AnimeShare(title: 'Title', chinese: false).text(''), 'Title');
      expect(
        AnimeShare(
          title: '小书',
          chinese: true,
          bangumi: const BangumiSubject(id: 1, type: 1, eps: 30),
        ).text(''),
        '《小书》',
      );
    },
  );

  test(
    'manga chapter units, Unicode boundaries and short complete sentences',
    () {
      final media = AniListMediaInfo(
        id: 123,
        kind: AniListKind.manga,
        format: 'MANGA',
        siteUrl: 'https://anilist.co/manga/123',
        details: const AniListMediaDetails(chapters: 36),
        description:
            'After a long journey a traveler returns to an empty village. ${'x' * 220}',
      );
      final item = AnimeShare(title: 'A', chinese: false, aniList: media);
      expect(item.facts, 'Manga · 36 chapters');
      expect(
        item.summary,
        'After a long journey a traveler returns to an empty village.',
      );
      final long = AnimeShare(
        title: '小书',
        chinese: true,
        bangumi: BangumiSubject(id: 1, summary: '球台${'🧑‍🤝‍🧑' * 120}'),
      );
      expect(long.summary.characters.length, 80);
      expect(long.summary.endsWith('🧑‍🤝‍🧑…'), isTrue);
    },
  );

  const shareChannel = MethodChannel('dev.fluttercommunity.plus/share');
  String? copied, shared, draft;
  Future<void> open(WidgetTester t, {String? url, bool small = false}) async {
    final messenger = t.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied = call.arguments['text'] as String;
      }
      return null;
    });
    messenger.setMockMethodCallHandler(shareChannel, (call) async {
      shared = call.arguments['text'] as String;
      return 'test';
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(SystemChannels.platform, null);
      messenger.setMockMethodCallHandler(shareChannel, null);
      t.view.reset();
    });
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = small ? const Size(320, 568) : const Size(390, 844);
    await t.pumpWidget(
      MaterialApp(
        theme: buildNouveauTheme(
          BotanicalPalette.coralRose,
          small ? Brightness.dark : Brightness.light,
        ),
        locale: AppLanguage.zh.locale,
        supportedLocales: AppLanguage.supportedLocales,
        localizationsDelegates: AppLanguage.localizationsDelegates,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(small ? 1.8 : 1)),
          child: child!,
        ),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => ShioriShare.showShareSheet(
                context,
                title: '乒乓',
                primaryUrl: url ?? _show.siteUrl,
                anime: _intro,
                onPostToAniList: (text) => draft = text,
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('Open'));
    await t.pumpAndSettle();
    expect(find.text(_intro.facts), findsOneWidget);
    expect(find.text(_intro.summary), findsOneWidget);
    expect(t.takeException(), isNull);
  }

  testWidgets(
    'OS share, copy details and the optional draft all receive the same preview',
    (t) async {
      await open(t);
      final expected = _intro.text(_show.siteUrl);
      for (final action in ['系统分享', '复制番剧信息', '复制链接', '发布到 AniList 公开动态']) {
        if (action != '系统分享') {
          await t.tap(find.text('Open'));
          await t.pumpAndSettle();
        }
        final target = find.text(action);
        await t.ensureVisible(target);
        await t.pumpAndSettle();
        await t.tap(target);
        await t.pumpAndSettle();
        switch (action) {
          case '系统分享':
            expect(shared, expected);
          case '复制番剧信息':
            expect(copied, expected);
          case '复制链接':
            expect(copied, _show.siteUrl);
          case '发布到 AniList 公开动态':
            expect(draft, expected);
        }
        expect(t.takeException(), isNull);
      }
    },
  );

  testWidgets(
    'on compact screens an unsafe stream address is omitted even if the user copies the details',
    (t) async {
      await open(
        t,
        url: 'http://127.0.0.1:5000/secret.m3u8?token=xxx',
        small: true,
      );
      expect(find.text('复制链接'), findsNothing);
      final tap = find.text('复制番剧信息');
      await t.ensureVisible(tap);
      await t.pumpAndSettle();
      await t.tap(tap);
      await t.pumpAndSettle();
      expect(copied, _intro.text(''));
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'AniList slugs do not leak extra parameters into the public link',
    (t) async {
      await open(
        t,
        url: 'https://anilist.co/anime/20607/Ping-Pong-THE-ANIMATION/',
      );
      await t.tap(find.text('复制链接'));
      await t.pumpAndSettle();
      expect(copied, 'https://anilist.co/anime/20607');
    },
  );
}
