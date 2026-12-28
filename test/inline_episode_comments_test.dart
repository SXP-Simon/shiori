import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shiori/data/anilist/anilist_client.dart';
import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/data/bangumi_bridge.dart';
import 'package:shiori/data/bangumi_catalog.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/state/bangumi_session.dart';
import 'package:shiori/ui/anilist/community.dart';
import 'package:shiori/ui/bangumi/source_panel.dart';
import 'package:shiori_ui/shiori_ui.dart';

const _bgmShow = BangumiSubject(id: 15, name: 'Test Anime', nameCn: '测试番剧');
const _bgmEp1 = BangumiEpisode(
  id: 101,
  subjectId: 15,
  ep: 1,
  sort: 1,
  name: 'Start',
  nameCn: '起始',
);
const _bgmEp2 = BangumiEpisode(
  id: 102,
  subjectId: 15,
  ep: 2,
  sort: 2,
  name: 'Journey',
  nameCn: '旅程',
);

class _FakeBgmCache extends PublicCatalogCache {
  @override
  Future<BangumiJson?> read(int id) async => {
    'subject': _bgmShow.toJson(),
    'episodes': [_bgmEp1.toJson(), _bgmEp2.toJson()],
  };

  @override
  Future<void> write(int id, BangumiJson data) async {}
}

class _FakeBgmClient extends BangumiClient {
  final requestedEpisodes = <int>[];

  @override
  Future<List<BangumiPost>> episodeComments(int episodeId) async {
    requestedEpisodes.add(episodeId);
    final url = 'https://bgm.tv/ep/$episodeId';
    return [
      BangumiPost.fromJson({
        'id': episodeId * 10 + 1,
        'createdAt': 1700000100,
        'content': 'Older comment on ep $episodeId',
        'user': {'id': 1, 'username': 'alice', 'nickname': 'Alice'},
        'replies': [
          {
            'id': episodeId * 10 + 2,
            'createdAt': 1700000200,
            'content': 'Nested reply on ep $episodeId',
            'user': {'id': 2, 'username': 'bob', 'nickname': 'Bob'},
          },
        ],
      }, siteUrl: url),
      BangumiPost.fromJson({
        'id': episodeId * 10 + 3,
        'createdAt': 1700000900,
        'content': 'Newest comment on ep $episodeId',
        'user': {'id': 3, 'username': 'carol', 'nickname': 'Carol'},
      }, siteUrl: url),
    ];
  }
}

class _FakeAniListClient extends AniListClient {
  final List<AniListActivityItem> threads;
  final Map<int, List<AniListActivityItem>> repliesByThread;
  int threadQueries = 0;

  _FakeAniListClient({required this.threads, required this.repliesByThread});

  @override
  Future<AniListPage<AniListActivityItem>> fetchThreads({
    int? mediaId,
    int page = 1,
    String? token,
    String? search,
    int? categoryId,
    String sort = 'REPLIED_AT_DESC',
    bool subscribed = false,
  }) async {
    threadQueries++;
    return AniListPage(threads);
  }

  @override
  Future<AniListPage<AniListActivityItem>> fetchReplies(
    int id, {
    bool thread = false,
    bool newest = false,
    int? commentId,
    int page = 1,
    String? token,
  }) async {
    final items = repliesByThread[id] ?? const <AniListActivityItem>[];
    return AniListPage(newest ? items.reversed.toList() : items);
  }
}

Widget _wrap(Widget child, {AppLanguage lang = AppLanguage.zh}) => MaterialApp(
  locale: lang.locale,
  supportedLocales: AppLanguage.supportedLocales,
  localizationsDelegates: AppLanguage.localizationsDelegates,
  theme: buildNouveauTheme(BotanicalPalette.defaultPalette, Brightness.light),
  home: Scaffold(
    body: SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: child,
    ),
  ),
);

void main() {
  test('aniListThreadMatchesEpisode matches exact episode boundaries only', () {
    expect(
      aniListThreadMatchesEpisode('Frieren - Episode 1 discussion', 1),
      isTrue,
    );
    expect(aniListThreadMatchesEpisode('Episode 05 Discussion', 5), isTrue);
    expect(aniListThreadMatchesEpisode('Ep. 12 - Finale', 12), isTrue);
    expect(aniListThreadMatchesEpisode('EP3 reactions', 3), isTrue);
    expect(aniListThreadMatchesEpisode('E09 spoilers', 9), isTrue);
    expect(aniListThreadMatchesEpisode('Show #4 thread', 4), isTrue);
    expect(aniListThreadMatchesEpisode('第 7 话讨论', 7), isTrue);
    expect(aniListThreadMatchesEpisode('第8集吐槽', 8), isTrue);

    expect(aniListThreadMatchesEpisode('Episode 12 discussion', 1), isFalse);
    expect(aniListThreadMatchesEpisode('Episode 10 discussion', 1), isFalse);
    expect(aniListThreadMatchesEpisode('Season 2 announcement', 2), isFalse);
    expect(aniListThreadMatchesEpisode('Episode 1', 0), isFalse);
    expect(aniListThreadMatchesEpisode('', 1), isFalse);
  });

  testWidgets(
    'BgmInlineEpisodeComments renders inline comments, sorts, and updates on episode change without pausing',
    (t) async {
      final client = _FakeBgmClient();
      final app = AppController(
        bangumi: BangumiSession(client: client),
        catalogCache: _FakeBgmCache(),
      );
      addTearDown(app.dispose);
      var paused = 0;

      await t.pumpWidget(
        _wrap(
          BgmInlineEpisodeComments(
            controller: app,
            detail: null,
            slug: bangumiSlug(15),
            currentEpisode: 1,
            watchUrl: bangumiWatchUrl(15, 101, 1),
            beforeOpen: () async => paused++,
          ),
        ),
      );
      await t.pumpAndSettle();

      expect(client.requestedEpisodes, [101]);
      expect(paused, 0);
      expect(find.textContaining('第 1 话 · 起始 (2)'), findsOneWidget);
      expect(find.text('Older comment on ep 101'), findsOneWidget);
      expect(find.text('Nested reply on ep 101'), findsOneWidget);
      expect(find.text('Newest comment on ep 101'), findsOneWidget);

      // Default order puts older comment above newest.
      expect(
        t.getTopLeft(find.text('Older comment on ep 101')).dy,
        lessThan(t.getTopLeft(find.text('Newest comment on ep 101')).dy),
      );

      // Toggle sort to newest-first without leaving the player.
      await t.tap(find.text('默认顺序'));
      await t.pumpAndSettle();
      expect(find.text('最新优先'), findsOneWidget);
      expect(
        t.getTopLeft(find.text('Newest comment on ep 101')).dy,
        lessThan(t.getTopLeft(find.text('Older comment on ep 101')).dy),
      );

      // Switching episodes refreshes comments inline without pausing video.
      await t.pumpWidget(
        _wrap(
          BgmInlineEpisodeComments(
            controller: app,
            detail: null,
            slug: bangumiSlug(15),
            currentEpisode: 2,
            watchUrl: bangumiWatchUrl(15, 102, 2),
            beforeOpen: () async => paused++,
          ),
        ),
      );
      await t.pumpAndSettle();

      expect(client.requestedEpisodes, [101, 102]);
      expect(paused, 0);
      expect(find.textContaining('第 2 话 · 旅程 (2)'), findsOneWidget);
      expect(find.text('Older comment on ep 102'), findsOneWidget);
    },
  );

  testWidgets(
    'AniListInlineEpisodeComments matches current episode thread and displays comments inline',
    (t) async {
      const threadEp2 = AniListActivityItem(
        id: 7002,
        kind: 'thread',
        summary: 'Episode 2 thread body',
        subject: 'Frieren - Episode 2 discussion',
        replyCount: 12,
        viewCount: 340,
        createdAt: 1700000000,
      );
      const threadEp1 = AniListActivityItem(
        id: 7001,
        kind: 'thread',
        summary: 'Episode 1 thread body',
        subject: 'Frieren - Episode 1 discussion',
        replyCount: 8,
        viewCount: 200,
        createdAt: 1699990000,
      );
      const reply = AniListActivityItem(
        id: 8001,
        kind: 'threadComment',
        summary: 'Loved the soundtrack in episode 2!',
        author: AniListRef(kind: AniListKind.user, id: 99, name: 'Mina'),
        createdAt: 1700000500,
      );
      final fakeApi = _FakeAniListClient(
        threads: const [threadEp2, threadEp1],
        repliesByThread: const {
          7002: [reply],
        },
      );
      final app = AppController(anilist: fakeApi);
      addTearDown(app.dispose);
      const media = AniListMediaInfo(
        id: 154587,
        romajiTitle: 'Sousou no Frieren',
        englishTitle: 'Frieren: Beyond Journey’s End',
        siteUrl: 'https://anilist.co/anime/154587',
      );

      await t.pumpWidget(
        _wrap(
          AniListInlineEpisodeComments(
            controller: app,
            media: media,
            currentEpisode: 2,
          ),
        ),
      );
      await t.pumpAndSettle();

      expect(find.text('Frieren - Episode 2 discussion'), findsOneWidget);
      expect(
        find.textContaining(
          'Loved the soundtrack in episode 2!',
          findRichText: true,
        ),
        findsOneWidget,
      );
      expect(find.text('回复本集'), findsOneWidget);
      expect(find.text('完整讨论串'), findsOneWidget);

      // Episode 9 has no dedicated thread -> falls back gracefully to anime threads.
      await t.pumpWidget(
        _wrap(
          AniListInlineEpisodeComments(
            controller: app,
            media: media,
            currentEpisode: 9,
          ),
        ),
      );
      await t.pumpAndSettle();

      expect(find.textContaining('未匹配到第 9 集专属讨论串'), findsOneWidget);
      expect(find.text('Frieren - Episode 2 discussion'), findsOneWidget);
    },
  );
}
