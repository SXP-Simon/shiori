import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shiori/core/share/shiori_share.dart';
import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/data/bangumi/bangumi_models.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'support/shiori_fonts.dart';

const _bgmLightNovel = BangumiSubject(
  id: 301001,
  type: 1,
  name: '霧海の書簡',
  nameCn: '雾海书简',
  platform: '小说',
  date: '2025-04-01',
  eps: 99,
  score: 8.6,
  summary: '在被潮雾环绕的旧港町，年轻的档案员整理着来自海上的无署名书信。',
  metaTags: ['轻小说', '奇幻', '悬疑'],
  info: {'册数': '14卷', '作者': '白石遥', '插图': '青木凛'},
);

const _bgmMangaZeroVol = BangumiSubject(
  id: 301002,
  type: 1,
  name: 'ガラス温室ノート',
  nameCn: '玻璃温室手记',
  platform: '漫画',
  eps: 30,
  score: 8.2,
  metaTags: ['漫画', '悬疑'],
  info: {'册数': '0', '话数': '未知', '原作': '林川', '作画': '南野'},
);

const _bgmArtbook = BangumiSubject(
  id: 301003,
  type: 1,
  name: '灯台スケッチ集',
  platform: '画集',
  info: {'册数': '1'},
);

void main() {
  setUpAll(loadShioriFonts);

  test(
    'Bangumi light novel share shows format, volume count, author and illustrator without leaking eps',
    () {
      final zh = AnimeShare(
        title: '雾海书简',
        chinese: true,
        bangumi: _bgmLightNovel,
      );
      expect(zh.release, '2025 年 4 月 · 轻小说 · 14 卷');
      expect(zh.facts, '2025 年 4 月 · 轻小说 · 14 卷 · ★ 8.6');
      expect(zh.credits, '奇幻 / 悬疑 · 作者 白石遥 · 插图 青木凛');
      expect(zh.text(_bgmLightNovel.siteUrl), isNot(contains('99')));
      expect(
        AnimeShare.bookSubjectLabel(chinese: true, bangumi: _bgmLightNovel),
        '小说',
      );

      final en = AnimeShare(
        title: 'Letters from the Mist',
        chinese: false,
        bangumi: _bgmLightNovel,
      );
      expect(en.release, 'Apr 2025 · Light novel · 14 vols');
      expect(en.credits, '奇幻 / 悬疑 · Author 白石遥 · Illust. 青木凛');
      expect(
        AnimeShare.bookSubjectLabel(chinese: false, bangumi: _bgmLightNovel),
        'Novel',
      );
    },
  );

  test(
    'Bangumi manga and artbook hide invalid zero/unknown totals and credit original/art creators',
    () {
      final manga = AnimeShare(
        title: '玻璃温室手记',
        chinese: true,
        bangumi: _bgmMangaZeroVol,
      );
      expect(manga.release, '漫画');
      expect(manga.credits, '悬疑 · 原作 林川 · 作画 南野');
      expect(manga.text(_bgmMangaZeroVol.siteUrl), isNot(contains('0 卷')));
      expect(manga.release, isNot(contains('30')));
      expect(manga.text(_bgmMangaZeroVol.siteUrl), isNot(contains('30 话')));
      expect(manga.text(_bgmMangaZeroVol.siteUrl), isNot(contains('30 集')));
      expect(
        AnimeShare.bookSubjectLabel(chinese: true, bangumi: _bgmMangaZeroVol),
        '漫画',
      );

      final artbook = AnimeShare(
        title: '灯台スケッチ集',
        chinese: false,
        bangumi: _bgmArtbook,
      );
      expect(artbook.release, 'Artbook · 1 vol');
      expect(
        AnimeShare.bookSubjectLabel(chinese: false, bangumi: _bgmArtbook),
        'Book',
      );
      expect(
        AnimeShare.bookSubjectLabel(chinese: true, bangumi: _bgmArtbook),
        '书籍',
      );
    },
  );

  test(
    'AniList light novel hides zero chapters, credits public story/illustration staff, and never leaks private entry fields',
    () {
      final novel = AniListMediaInfo.fromGraphQl({
        'id': 401001,
        'type': 'MANGA',
        'format': 'NOVEL',
        'source': 'LIGHT_NOVEL',
        'siteUrl': 'https://anilist.co/manga/401001',
        'title': {'english': 'Letters from the Mist', 'native': '霧海の書簡'},
        'startDate': {'year': 2025, 'month': 4, 'day': 1},
        'chapters': 0,
        'volumes': 14,
        'averageScore': 86,
        'genres': ['Fantasy', 'Mystery'],
        'description': 'A fictional coastal chronicle.',
        'staff': {
          'edges': [
            {
              'role': 'Assistant Editor',
              'node': {
                'id': 9,
                'name': {'full': 'Ignored Person'},
              },
            },
            {
              'role': 'Story',
              'node': {
                'id': 1,
                'name': {'full': 'Haru Shiraishi'},
              },
            },
            {
              'role': 'Illustration',
              'node': {
                'id': 2,
                'name': {'full': 'Rin Aoki'},
              },
            },
          ],
        },
        'mediaListEntry': {
          'id': 99,
          'mediaId': 401001,
          'status': 'CURRENT',
          'progress': 7,
          'progressVolumes': 3,
          'private': true,
          'score': 9.8,
          'notes': 'secret private note',
        },
      });

      final zh = AnimeShare(title: '雾海书简', chinese: true, aniList: novel);
      expect(zh.release, '2025 年 4 月 · 轻小说 · 14 卷');
      expect(zh.credits, '奇幻 / 悬疑 · 原作 Haru Shiraishi · 插图 Rin Aoki');
      final zhText = zh.text(novel.siteUrl);
      expect(zhText, isNot(contains('0 话')));
      expect(zhText, isNot(contains('Ignored Person')));
      expect(zhText, isNot(contains('secret private note')));
      expect(zhText, isNot(contains('9.8')));
      expect(zhText, isNot(contains('3 / 14')));

      final en = AnimeShare(
        title: 'Letters from the Mist',
        chinese: false,
        aniList: novel,
      );
      expect(en.release, 'Apr 2025 · Light novel · 14 vols');
      expect(
        en.credits,
        'Fantasy / Mystery · Story Haru Shiraishi · Illust. Rin Aoki',
      );
      expect(
        AnimeShare.bookSubjectLabel(chinese: false, aniList: novel),
        'Novel',
      );
    },
  );

  test(
    'AniList manga formats chapters and volumes with proper singular/plural and hides zeros',
    () {
      final both = AniListMediaInfo(
        id: 401002,
        kind: AniListKind.manga,
        format: 'MANGA',
        siteUrl: 'https://anilist.co/manga/401002',
        details: const AniListMediaDetails(
          chapters: 1,
          volumes: 1,
          staff: [
            AniListRef(
              kind: AniListKind.staff,
              id: 3,
              name: 'Mina Sato',
              subtitle: 'Story & Art',
            ),
          ],
        ),
      );
      final en = AnimeShare(
        title: 'Glasshouse Notes',
        chinese: false,
        aniList: both,
      );
      expect(en.release, 'Manga · 1 chapter · 1 vol');
      expect(en.credits, 'Story & Art Mina Sato');

      final zh = AnimeShare(title: '玻璃温室手记', chinese: true, aniList: both);
      expect(zh.release, '漫画 · 1 话 · 1 卷');
      expect(zh.credits, '编绘 Mina Sato');

      final unknownTotals = AniListMediaInfo(
        id: 401003,
        kind: AniListKind.manga,
        format: 'MANGA',
        siteUrl: 'https://anilist.co/manga/401003',
        details: const AniListMediaDetails(chapters: 0, volumes: 0),
      );
      expect(
        AnimeShare(
          title: 'Dusk Passage',
          chinese: true,
          aniList: unknownTotals,
        ).release,
        '漫画',
      );
    },
  );

  testWidgets(
    'Book share sheet preview and copy action use specific subject labels and public facts only at 320px/2x',
    (tester) async {
      String? copied;
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = call.arguments['text'] as String;
        }
        return null;
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(SystemChannels.platform, null);
        tester.view.reset();
        tester.platformDispatcher.clearTextScaleFactorTestValue();
      });

      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 640);
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;

      final share = AnimeShare(
        title: '雾海书简',
        chinese: true,
        bangumi: _bgmLightNovel,
      );
      await tester.pumpWidget(
        MaterialApp(
          locale: AppLanguage.zh.locale,
          supportedLocales: AppLanguage.supportedLocales,
          localizationsDelegates: AppLanguage.localizationsDelegates,
          theme: buildNouveauTheme(BotanicalPalette.celadon, Brightness.light),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => ShioriShare.showShareSheet(
                  context,
                  title: '雾海书简',
                  primaryUrl: _bgmLightNovel.siteUrl,
                  subject: AnimeShare.bookSubjectLabel(
                    chinese: true,
                    bangumi: _bgmLightNovel,
                  ),
                  anime: share,
                ),
                child: const Text('Open share'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open share'));
      await tester.pumpAndSettle();

      expect(find.text(share.facts), findsOneWidget);
      expect(find.text(share.credits), findsOneWidget);
      expect(find.text('复制小说信息'), findsOneWidget);
      expect(find.text('复制条目信息'), findsNothing);
      expect(find.text('复制番剧信息'), findsNothing);

      await tester.ensureVisible(find.text('复制小说信息'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('复制小说信息'));
      await tester.pumpAndSettle();

      expect(copied, share.text(_bgmLightNovel.siteUrl));
      expect(copied, contains('轻小说 · 14 卷'));
      expect(copied, contains('作者 白石遥 · 插图 青木凛'));
      expect(copied, isNot(contains('99')));
      expect(tester.takeException(), isNull);
    },
  );
}
