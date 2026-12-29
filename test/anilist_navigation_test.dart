import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/core/rules/kazumi_rule.dart';
import 'package:shiori/core/rules/xpath_rule_engine.dart';
import 'package:shiori/data/anilist/anilist_client.dart';
import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/data/nine_anime/nine_anime_client.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/main.dart';
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/anilist/cast.dart';
import 'package:shiori/ui/anilist/catalog.dart';
import 'package:shiori/ui/anilist/common.dart';
import 'package:shiori/ui/anilist/profile.dart';
import 'package:shiori/ui/anilist/rich_text.dart';
import 'package:shiori/ui/screens/anilist_media_detail_screen.dart';
import 'package:shiori/ui/screens/anime_detail_screen.dart';
import 'package:shiori/ui/screens/discover_screen.dart';
import 'package:shiori/ui/widgets/anilist_sheets.dart';
import 'package:shiori/ui/widgets/download_batch_sheet.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'support/credential_fixture.dart';

const _actor = AniListRef(
  id: 126963,
  name: 'Sayumi Suzushiro',
  nativeName: '鈴代紗弓',
  kind: AniListKind.staff,
);
const _cast = AniListCharacterItem(
  id: 281250,
  name: 'Miyu Suzuki',
  nativeName: '鈴木みゆ',
  role: 'MAIN',
  voiceActors: [_actor],
);
const _anime = AniListMediaInfo(
  id: 210031,
  idMal: 60601,
  siteUrl: 'https://anilist.co/anime/210031',
  englishTitle: 'Polar Opposites',
  nativeTitle: '正反対な君と僕',
  characters: [_cast],
  episodes: 13,
  description: 'Fixture description',
  favourites: 400,
  details: AniListMediaDetails(
    staff: [_actor],
    tags: [(name: 'Hidden ending', rank: 80, spoiler: true, description: '')],
  ),
  relations: [
    AniListRelatedItem(
      id: 7,
      kind: AniListKind.manga,
      title: 'Comic',
      relationType: 'ADAPTATION',
    ),
  ],
);
const _source = AnimeCardItem(
  slug: 'polar',
  infoUrl: 'https://example.org/polar',
  enTitle: 'Polar Opposites',
  jpTitle: '正反対な君と僕',
  posterUrl: '',
);
const _detail = AnimeDetail(
  slug: 'polar',
  infoUrl: 'https://example.org/polar',
  enTitle: 'Polar Opposites',
  jpTitle: '正反対な君と僕',
  posterUrl: '',
  anilistId: 210031,
  episodes: [EpisodeItem(number: 1, title: 'First', watchUrl: 'watch-1')],
  watchOrder: [
    SeasonOrderItem(order: 1, title: 'First', infoUrl: '1', posterUrl: ''),
    SeasonOrderItem(
      order: 2,
      title: 'Second',
      infoUrl: '2',
      posterUrl: '',
      isCurrent: true,
    ),
  ],
);

class _Source extends NineAnimeClient {
  _Source({this.detail = _detail, this.card = _source});

  final AnimeDetail detail;
  final AnimeCardItem card;
  final searches = <String>[];
  int detailCalls = 0;
  Completer<void>? pendingDetail;

  @override
  Future<AnimeDetail> fetchDetail(String infoUrl) async {
    detailCalls++;
    if (pendingDetail case final wait?) await wait.future;
    return detail;
  }

  @override
  Future<List<AnimeCardItem>> search(String query, {int page = 1}) async {
    searches.add(query);
    return [card];
  }
}

class _RuleEngine extends XPathRuleEngine {
  final searches = <(String, String)>[];

  @override
  Future<List<RuleSearchResult>> search(KazumiRule rule, String keyword) async {
    searches.add((rule.name, keyword));
    return const [
      RuleSearchResult(
        title: 'Custom source',
        url: 'https://example.org/custom',
      ),
    ];
  }
}

class _PartialSource extends _Source {
  @override
  Future<List<AnimeCardItem>> search(String query, {int page = 1}) async {
    if (query == _anime.nativeTitle) throw StateError('offline');
    return const [
      AnimeCardItem(
        slug: 'polar',
        infoUrl: 'https://example.org/polar',
        enTitle: 'Different title',
        jpTitle: '',
        posterUrl: '',
      ),
    ];
  }
}

class _AliasSource extends _Source {
  static const alternate = AnimeDetail(
    slug: 'alternate',
    infoUrl: 'https://example.org/alternate',
    enTitle: '正反対な君と僕',
    jpTitle: '',
    posterUrl: '',
    anilistId: 210031,
  );

  @override
  Future<List<AnimeCardItem>> search(String query, {int page = 1}) async => [
    query == _anime.nativeTitle ? alternate.toCardItem() : _source,
  ];

  @override
  Future<AnimeDetail> fetchDetail(String infoUrl) async {
    if (infoUrl == _source.infoUrl) throw StateError('Unavailable');
    return alternate;
  }
}

class _Catalog extends AniListClient {
  AniListMediaInfo anime = _anime;
  final mediaRequests = <(int?, int?, String?)>[];
  int likes = 0;
  final favourited = <AniListKey>{};
  bool fail = false;
  bool missing = false;
  final profiles = <AniListKey>[];
  final credits = <AniListCreditType>[];
  final roles = <(String?, String?)>[];
  final staffRequests = <int>[];

  @override
  Future<AniListPage<AniListRef>> fetchStaff({
    required int mediaId,
    int page = 1,
    String? token,
  }) async {
    staffRequests.add(mediaId);
    return const AniListPage([_actor]);
  }

  @override
  Future<AniListUser> fetchViewer(String token) async =>
      const AniListUser(id: 1, name: 'fixture');

  @override
  Future<AniListMediaInfo?> fetchMedia({
    int? id,
    int? malId,
    String? search,
    String? token,
    bool includeRichDetails = false,
    bool includeRecommendations = false,
  }) async {
    mediaRequests.add((id, malId, search));
    if (fail) throw StateError('offline');
    if (missing) return null;
    if (id == 7) {
      return const AniListMediaInfo(
        id: 7,
        kind: AniListKind.manga,
        siteUrl: 'https://anilist.co/manga/7',
        englishTitle: 'Comic',
      );
    }
    return anime;
  }

  @override
  Future<AniListPage<AniListMediaInfo>> browseMedia({
    required AniListKind kind,
    String sort = 'TRENDING_DESC',
    String? search,
    String? season,
    int? seasonYear,
    String? genre,
    String? tag,
    String? country,
    String? format,
    String? status,
    int page = 1,
    int perPage = 24,
    String? token,
  }) async => AniListPage([anime]);

  @override
  Future<void> toggleFavourite({
    required String token,
    required AniListKind kind,
    required int id,
  }) async {
    likes++;
    if (!favourited.add((kind, id))) favourited.remove((kind, id));
  }

  @override
  Future<AniListProfile> fetchProfile({
    required AniListKind kind,
    required int id,
    String? token,
  }) async {
    profiles.add((kind, id));
    final ref = kind == AniListKind.staff ? _actor : _cast.character;
    return AniListProfile(
      ref: AniListRef(
        id: id,
        kind: kind,
        name: ref.name,
        nativeName: ref.nativeName,
        isFavourite: favourited.contains((kind, id)),
        favourites: favourited.contains((kind, id)) ? 13 : 12,
      ),
      facts: const {'生日': '3 月 30 日'},
      aliases: const ['Other'],
      spoilerAliases: const ['Surprise'],
      description: 'A profile',
    );
  }

  @override
  Future<AniListPage<AniListCredit>> fetchCredits({
    required AniListRef person,
    required AniListCreditType type,
    bool animeOnly = false,
    String sort = 'START_DATE_DESC',
    String? language = 'JAPANESE',
    int page = 1,
    String? token,
  }) async {
    credits.add(type);
    return AniListPage([
      AniListCredit(
        media: _anime.ref,
        voiceActors: const [_actor],
        characters: [_cast.character],
      ),
    ]);
  }

  @override
  Future<AniListPage<AniListCharacterItem>> fetchCast({
    required int mediaId,
    int page = 1,
    String? token,
    String? language = 'JAPANESE',
    String? role,
  }) async {
    roles.add((language, role));
    return const AniListPage([_cast]);
  }
}

Future<AppController> _boot(
  WidgetTester tester,
  _Catalog api, {
  NineAnimeClient? source,
  XPathRuleEngine? ruleEngine,
  bool auth = false,
  Size size = const Size(900, 1100),
}) async {
  SharedPreferences.setMockInitialValues({'shiori_app_language_v1': 'zh'});
  final controller = AppController(
    client: source ?? _Source(),
    anilist: api,
    ruleEngine: ruleEngine,
  );
  await tester.runAsync(() async {
    await controller.bootstrap(fetchRemote: false);
    if (auth) await controller.connectAniListWithToken('fixture');
  });
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  return controller;
}

Widget _app(
  Widget page, {
  Brightness brightness = Brightness.light,
  double scale = 1,
}) => MaterialApp(
  locale: AppLanguage.zh.locale,
  supportedLocales: AppLanguage.supportedLocales,
  localizationsDelegates: AppLanguage.localizationsDelegates,
  theme: buildNouveauTheme(BotanicalPalette.celadon, brightness),
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
    child: child!,
  ),
  home: page,
);

Future<void> _tap(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  setUp(mockCredentials);
  testWidgets(
    'Tied aliases require a choice and a failed source leaves the other available',
    (tester) async {
      final controller = await _boot(
        tester,
        _Catalog(),
        source: _AliasSource(),
      );
      await tester.pumpWidget(
        _app(
          AniListMediaDetailScreen(controller: controller, mediaId: _anime.id),
        ),
      );
      await tester.pumpAndSettle();
      await _tap(tester, find.text('在 Shiori 搜源观看'));
      expect(find.text('选择匹配的番剧'), findsOneWidget);
      expect(find.byType(AnimeDetailScreen), findsNothing);
      await _tap(tester, find.text(_anime.englishTitle).last);
      expect(find.text('选择匹配的番剧'), findsOneWidget);
      await _tap(tester, find.text(_anime.nativeTitle).last);
      final page = tester.widget<AnimeDetailScreen>(
        find.byType(AnimeDetailScreen),
      );
      expect(page.infoUrl, _AliasSource.alternate.infoUrl);
      expect(page.aniListOrigin, (id: _anime.id, malId: _anime.idMal));
    },
  );

  testWidgets(
    'A punctuation-only season change requires a choice and conflicting IDs stop navigation',
    (tester) async {
      const firstSeason = AnimeDetail(
        slug: 'first',
        infoUrl: 'https://example.org/first',
        posterUrl: '',
        enTitle: 'K-ON!',
        jpTitle: '',
        anilistId: 1,
      );
      final source = _Source(
        detail: firstSeason,
        card: firstSeason.toCardItem(),
      );
      final api = _Catalog()
        ..anime = const AniListMediaInfo(
          id: 2,
          idMal: 22,
          siteUrl: '',
          englishTitle: 'K-ON!!',
        );
      final controller = await _boot(tester, api, source: source);
      await tester.pumpWidget(
        _app(AniListMediaDetailScreen(controller: controller, mediaId: 2)),
      );
      await tester.pumpAndSettle();
      await _tap(tester, find.text('在 Shiori 搜源观看'));
      expect(find.text('选择匹配的番剧'), findsOneWidget);
      expect(find.byType(AnimeDetailScreen), findsNothing);
      expect(source.detailCalls, 0);
      await _tap(tester, find.text('K-ON!'));
      expect(source.detailCalls, 1);
      expect(find.byType(AnimeDetailScreen), findsNothing);
      expect(find.textContaining('片源与所选 AniList 作品不一致'), findsOneWidget);
      expect(api.mediaRequests, [(2, null, null)]);
    },
  );

  testWidgets('An exact source title does not override a different MAL ID', (
    tester,
  ) async {
    const detail = AnimeDetail(
      slug: 'polar',
      infoUrl: 'https://example.org/polar',
      posterUrl: '',
      enTitle: 'Polar Opposites',
      jpTitle: '',
      malId: 9999,
    );
    final source = _Source(detail: detail);
    final controller = await _boot(tester, _Catalog(), source: source);
    await tester.pumpWidget(
      _app(
        AniListMediaDetailScreen(controller: controller, mediaId: _anime.id),
      ),
    );
    await tester.pumpAndSettle();
    await _tap(tester, find.text('在 Shiori 搜源观看'));
    expect(source.detailCalls, 1);
    expect(find.byType(AnimeDetailScreen), findsNothing);
    expect(find.textContaining('已排除该片源'), findsOneWidget);
  });

  testWidgets(
    'A verified title carries both original IDs and reuses the fetched detail',
    (tester) async {
      const detail = AnimeDetail(
        slug: 'polar',
        infoUrl: 'https://example.org/polar',
        posterUrl: '',
        enTitle: 'Polar Opposites',
        jpTitle: '',
      );
      final source = _Source(detail: detail);
      final api = _Catalog();
      final controller = await _boot(tester, api, source: source);
      await tester.pumpWidget(
        _app(
          AniListMediaDetailScreen(controller: controller, mediaId: _anime.id),
        ),
      );
      await tester.pumpAndSettle();
      await _tap(tester, find.text('在 Shiori 搜源观看'));
      final page = tester.widget<AnimeDetailScreen>(
        find.byType(AnimeDetailScreen),
      );
      expect(page.aniListOrigin, (id: _anime.id, malId: _anime.idMal));
      expect(source.detailCalls, 1);
      // Title-only sources still need an authoritative lookup.
      expect(api.mediaRequests, [
        (_anime.id, null, null),
        (_anime.id, null, null),
      ]);
      expect(find.byType(AniListCastSection), findsOneWidget);
    },
  );

  testWidgets(
    'Unverified native source titles cannot prefill manual progress',
    (tester) async {
      const detail = AnimeDetail(
        slug: 'second',
        infoUrl: 'https://example.org/second',
        posterUrl: '',
        enTitle: 'K-ON!!',
        jpTitle: '',
        episodes: [EpisodeItem(number: 1, title: 'First', watchUrl: 'watch-1')],
      );
      final api = _Catalog()
        ..anime = const AniListMediaInfo(
          id: 1,
          siteUrl: '',
          englishTitle: 'K-ON!',
          characters: [_cast],
        );
      final controller = await _boot(
        tester,
        api,
        source: _Source(detail: detail),
        auth: true,
      );
      await tester.pumpWidget(
        _app(
          AnimeDetailScreen(controller: controller, infoUrl: detail.infoUrl),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('选集列表'), findsOneWidget);
      expect(find.byType(AniListCastSection), findsNothing);
      await _tap(tester, find.text('同步 AniList'));
      expect(find.text('选择匹配的 AniList 作品'), findsOneWidget);
      expect(find.text('AniList 追番记录'), findsNothing);
      expect(api.mediaRequests, isEmpty);
    },
  );

  testWidgets(
    'Custom rules use the active search and retain the originating IDs',
    (tester) async {
      final source = _Source();
      final engine = _RuleEngine();
      final controller = await _boot(
        tester,
        _Catalog(),
        source: source,
        ruleEngine: engine,
      );
      await controller.addCustomRule(KazumiRule.fromJson({'name': 'Fixture'}));
      controller.selectRule(controller.rules.length - 1);
      await tester.pumpWidget(
        _app(
          AniListMediaDetailScreen(controller: controller, mediaId: _anime.id),
        ),
      );
      await tester.pumpAndSettle();
      await _tap(tester, find.text('在 Shiori 搜源观看'));
      expect(find.byType(DiscoverScreen), findsOneWidget);
      expect(source.searches, isEmpty);
      expect(engine.searches, [('Fixture', _anime.bestTitle)]);
      await _tap(tester, find.text('Custom source'));
      final page = tester.widget<AnimeDetailScreen>(
        find.byType(AnimeDetailScreen),
      );
      expect(page.aniListOrigin, (id: _anime.id, malId: _anime.idMal));
    },
  );

  testWidgets(
    'A failed second source query still offers the candidates already found',
    (tester) async {
      final controller = await _boot(
        tester,
        _Catalog(),
        source: _PartialSource(),
      );
      await tester.pumpWidget(
        _app(AniListMediaDetailScreen(controller: controller, mediaId: 210031)),
      );
      await tester.pumpAndSettle();
      await _tap(tester, find.text('在 Shiori 搜源观看'));
      expect(find.text('选择匹配的番剧'), findsOneWidget);
      await _tap(tester, find.text('Different title'));
      expect(find.byType(AnimeDetailScreen), findsOneWidget);
    },
  );

  testWidgets(
    'Cache selections are track-specific and unavailable tracks cannot be queued',
    (tester) async {
      final controller = await _boot(
        tester,
        _Catalog(),
        size: const Size(340, 680),
      );
      await tester.pumpWidget(
        _app(
          Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showEpisodeDownloadSheet(
                  context,
                  controller: controller,
                  detail: _detail,
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      await _tap(tester, find.text('Open'));
      await _tap(tester, find.text('全选未缓存'));
      expect(find.text('开始缓存（1 集）'), findsOneWidget);
      await _tap(tester, find.text('DUB'));
      expect(find.text('该音轨暂无可缓存的剧集'), findsOneWidget);
      expect(find.text('全选未缓存'), findsNothing);
      expect(find.text('请选择集数'), findsOneWidget);
      await _tap(tester, find.text('SUB'));
      expect(find.text('请选择集数'), findsOneWidget);
      await _tap(tester, find.text('1'));
      expect(find.text('开始缓存（1 集）'), findsOneWidget);
      await _tap(tester, find.text('取消全选'));
      expect(find.text('请选择集数'), findsOneWidget);
    },
  );
  testWidgets(
    'Source detail places cast between episodes and watch order with separate working targets',
    (tester) async {
      final api = _Catalog();
      final controller = await _boot(tester, api, size: const Size(720, 1620));
      await tester.pumpWidget(
        _app(
          AnimeDetailScreen(controller: controller, infoUrl: _detail.infoUrl),
        ),
      );
      await tester.pumpAndSettle();
      double top(String text) => tester.getTopLeft(find.text(text)).dy;
      expect(top('角色与声优'), greaterThan(top('选集列表')));
      expect(top('角色与声优'), lessThan(top('系列观看顺序')));
      await _tap(tester, find.byKey(const ValueKey('cast-character-281250')));
      expect(find.text('角色档案'), findsOneWidget);
      expect(api.profiles.single, (AniListKind.character, 281250));
      expect(api.credits.single, AniListCreditType.appearances);
      expect(find.text('Surprise'), findsNothing);
      await _tap(tester, find.text('显示剧透别名'));
      expect(find.textContaining('Surprise'), findsOneWidget);
      await _tap(tester, find.text('Sayumi Suzushiro'));
      expect(api.profiles.last, (AniListKind.staff, 126963));
      expect(api.credits.last, AniListCreditType.voice);
      await _tap(tester, find.text('参与制作'));
      expect(api.credits.last, AniListCreditType.production);
      for (var i = 0; i < 2; i++) {
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
      }
      await _tap(
        tester,
        find.byKey(const ValueKey('cast-actor-281250-126963')),
      );
      expect(find.text('声优与制作人员'), findsOneWidget);
      expect(api.profiles.last, (AniListKind.staff, 126963));
      expect(tester.takeException(), isNull);
    },
  );

  for (final more in [false, true, null]) {
    testWidgets('Cast and staff reuse only complete previews (next: $more)', (
      tester,
    ) async {
      AniListJson roster(int id, String name) => {
        if (more != null) 'pageInfo': {'hasNextPage': more},
        'edges': [
          {
            'node': {
              'id': id,
              'name': {'full': name},
            },
          },
        ],
      };
      final api = _Catalog()
        ..anime = AniListMediaInfo.fromGraphQl({
          'id': _anime.id,
          'type': 'ANIME',
          'title': {'english': 'Polar Opposites'},
          'characters': roster(111, 'Preview character'),
          'staff': roster(222, 'Preview director'),
        });
      final controller = await _boot(tester, api);
      await tester.pumpWidget(
        _app(
          AniListMediaDetailScreen(controller: controller, mediaId: _anime.id),
        ),
      );
      await tester.pumpAndSettle();
      Finder all(bool staff) => find.descendant(
        of: find.byWidgetPredicate(
          (w) => w is AniListCastSection && w.staff == staff,
        ),
        matching: find.text('全部'),
      );
      await _tap(tester, all(false));
      expect(api.roles, hasLength(more == false ? 0 : 1));
      if (more == false) {
        expect(find.text('Preview character'), findsOneWidget);
        await _tap(tester, find.text('日语').first);
        await _tap(tester, find.text('英语').last);
        expect(api.roles.single, ('ENGLISH', null));
        expect(find.text('Preview character'), findsNothing);
        controller.aniListSession.reset();
        await tester.pumpAndSettle();
        expect(api.roles, [('ENGLISH', null), ('ENGLISH', null)]);
      }
      expect(find.text(_cast.name), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await _tap(tester, all(true));
      expect(api.staffRequests, hasLength(more == false ? 0 : 1));
      if (more == false) {
        expect(find.text('Preview director'), findsOneWidget);
        await tester
            .widget<RefreshIndicator>(find.byType(RefreshIndicator))
            .onRefresh();
        await tester.pumpAndSettle();
        expect(find.text('Preview director'), findsNothing);
      }
      expect(api.staffRequests.single, _anime.id);
      expect(find.text(_actor.name), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'Same-name anime links show only safe origins and keep their targets',
    (tester) async {
      const name = 'Official Site';
      const first = 'https://show.example.org/series?from=editor#preview';
      const second = 'https://anime.example.org/watch';
      const third = 'https://anime.example.org:8443/other';
      const sameOrigin = 'https://show.example.org/trailer';
      final api = _Catalog()
        ..anime = AniListMediaInfo(
          id: _anime.id,
          siteUrl: _anime.siteUrl,
          englishTitle: _anime.englishTitle,
          details: AniListMediaDetails.fromGraphQl({
            'externalLinks': [
              for (final url in [
                first,
                second,
                second,
                third,
                sameOrigin,
                '/staff/${_actor.id}',
                'https://private:password@hidden.example.org/series',
                'ftp://server.example.org/path',
                '/relative-link',
                'https://[broken.example.org',
              ])
                {'site': name, 'language': 'Japanese', 'url': url},
              {'site': name, 'language': 'English', 'url': first},
              {'site': name, 'language': 'English', 'url': '/not-a-route'},
              {
                'site': name,
                'language': 'English',
                'url': second,
                'isDisabled': true,
              },
            ],
          }),
        );
      final opened = <String>[];
      const channel = MethodChannel('plugins.flutter.io/url_launcher');
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        opened.add(call.arguments['url'] as String);
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final controller = await _boot(tester, api, size: const Size(320, 2800));
      await tester.pumpWidget(
        _app(
          AniListMediaDetailScreen(controller: controller, mediaId: _anime.id),
          scale: 1.65,
        ),
      );
      await tester.pumpAndSettle();
      expect(opened, isEmpty);
      final rows = tester.widgetList<PrismListRow>(
        find.widgetWithText(PrismListRow, 'Official Site · Japanese'),
      );
      expect(rows.map((row) => row.subtitle), [
        'https://show.example.org',
        'https://anime.example.org',
        'https://anime.example.org:8443',
        'https://show.example.org',
        'AniList',
      ]);
      final privateParts = RegExp(
        r'/series|/trailer|from=editor|#preview|private:|password|'
        r'hidden\.example|server\.example|relative-link|broken\.example',
      );
      expect(find.textContaining(privateParts), findsNothing);
      expect(
        find.bySemanticsLabel(RegExp(r'https://show\.example\.org')),
        findsWidgets,
      );
      expect(find.bySemanticsLabel(privateParts), findsNothing);
      for (final target in [
        find.text('https://anime.example.org'),
        find.text('https://anime.example.org:8443'),
        find.text('https://show.example.org').last,
        find.text('https://show.example.org').first,
        find.widgetWithText(NouveauTheaterRoutePill, 'Official Site · English'),
      ]) {
        await _tap(tester, target);
      }
      await _tap(tester, find.widgetWithText(PrismListRow, 'AniList'));
      expect(api.profiles, [_actor.key]);
      expect(opened, [second, third, sameOrigin, first, first]);
      expect(api.mediaRequests, hasLength(1));
      expect(tester.takeException(), isNull);
    },
  );

  for (final format in ['MANGA', 'NOVEL']) {
    testWidgets('$format links share the safe site labels', (tester) async {
      const first = 'https://book.example.org/series?id=13';
      const second = 'https://publication.example.org/work/13';
      final api = _Catalog()
        ..anime = AniListMediaInfo(
          id: 13,
          kind: AniListKind.manga,
          format: format,
          siteUrl: 'https://anilist.co/manga/13',
          englishTitle: 'Starlight Express',
          details: AniListMediaDetails.fromGraphQl({
            'externalLinks': [
              for (final url in [
                first,
                second,
                second,
                'https://guest:secret@hidden.example.org/series',
              ])
                {'site': 'Official Site', 'language': 'Japanese', 'url': url},
            ],
          }),
        );
      final controller = await _boot(tester, api, size: const Size(320, 2800));
      await tester.pumpWidget(
        _app(
          AniListMediaDetailScreen(
            controller: controller,
            mediaId: 13,
            initialKind: AniListKind.manga,
          ),
          scale: 1.65,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Official Site · Japanese'), findsNWidgets(2));
      expect(find.text('https://book.example.org'), findsOneWidget);
      expect(find.text('https://publication.example.org'), findsOneWidget);
      expect(
        find.bySemanticsLabel(RegExp(r'guest|secret|hidden\.example|id=13')),
        findsNothing,
      );
      expect(api.mediaRequests, hasLength(1));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('Anime with no usable links omits the external links section', (
    tester,
  ) async {
    final api = _Catalog()
      ..anime = const AniListMediaInfo(
        id: 21,
        siteUrl: 'https://anilist.co/anime/21',
        englishTitle: 'Evening Tide',
        details: AniListMediaDetails(
          externalLinks: [
            (site: 'Password', url: 'https://login:secret@example.org'),
            (site: 'Unsupported', url: 'ftp://example.org'),
            (site: 'Unknown route', url: '/not-a-route'),
          ],
        ),
      );
    final controller = await _boot(tester, api, size: const Size(390, 2400));
    await tester.pumpWidget(
      _app(AniListMediaDetailScreen(controller: controller, mediaId: 21)),
    );
    await tester.pumpAndSettle();
    expect(find.text('作品档案'), findsOneWidget);
    expect(find.text('相关链接'), findsNothing);
    for (final site in ['Password', 'Unsupported', 'Unknown route']) {
      expect(find.text(site), findsNothing);
    }
  });

  testWidgets(
    'A verified source keeps the selected cast when AniList goes offline',
    (tester) async {
      final api = _Catalog();
      final controller = await _boot(tester, api, size: const Size(780, 1540));
      await tester.pumpWidget(
        _app(AniListMediaDetailScreen(controller: controller, mediaId: 210031)),
      );
      await tester.pumpAndSettle();
      api.fail = true;
      await _tap(tester, find.text('在 Shiori 搜源观看'));
      expect(find.byType(AnimeDetailScreen), findsOneWidget);
      expect(find.text('选集列表'), findsOneWidget);
      expect(api.mediaRequests, [(_anime.id, null, null)]);
      expect(find.byType(AniListCastSection), findsOneWidget);
      expect(find.text('角色与声优暂未加载'), findsNothing);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(AniListMediaDetailScreen), findsOneWidget);
      expect(api.mediaRequests, hasLength(1));
    },
  );

  testWidgets('A late source result leaves the cast list on top', (
    tester,
  ) async {
    final match = Completer<void>();
    final source = _Source()..pendingDetail = match;
    final controller = await _boot(tester, _Catalog(), source: source);
    await tester.pumpWidget(
      _app(
        AniListMediaDetailScreen(controller: controller, mediaId: _anime.id),
      ),
    );
    await tester.pumpAndSettle();
    await _tap(tester, find.text('在 Shiori 搜源观看'));
    expect(source.detailCalls, 1);
    await tester.tap(find.text('全部').first);
    await tester.pumpAndSettle();
    expect(find.text('全部角色'), findsOneWidget);
    match.complete();
    await tester.pumpAndSettle();
    expect(find.byType(AnimeDetailScreen), findsNothing);
    expect(find.text('全部角色'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await _tap(tester, find.text('在 Shiori 搜源观看'));
    expect(find.byType(AnimeDetailScreen), findsOneWidget);
  });

  testWidgets('A previous viewer cannot open or block the new source match', (
    tester,
  ) async {
    final old = Completer<void>();
    final source = _Source()..pendingDetail = old;
    final api = _Catalog();
    final controller = await _boot(tester, api, auth: true, source: source);
    await tester.pumpWidget(
      _app(
        AniListMediaDetailScreen(controller: controller, mediaId: _anime.id),
      ),
    );
    await tester.pumpAndSettle();
    await _tap(tester, find.text('在 Shiori 搜源观看'));
    expect(source.detailCalls, 1);
    await controller.disconnectAniList();
    await tester.pumpAndSettle();
    expect(find.text('在 Shiori 搜源观看'), findsOneWidget);
    source.pendingDetail = Completer<void>();
    await _tap(tester, find.text('在 Shiori 搜源观看'));
    expect(source.detailCalls, 2);
    old.complete();
    await tester.pumpAndSettle();
    expect(find.byType(AnimeDetailScreen), findsNothing);
    expect(find.text('正在匹配片源…'), findsOneWidget);
    source.pendingDetail!.complete();
    await tester.pumpAndSettle();
    expect(find.byType(AnimeDetailScreen), findsOneWidget);
    expect(api.mediaRequests, hasLength(2));
  });

  testWidgets(
    'A direct source keeps episodes usable when cast fails and supports retry',
    (tester) async {
      final api = _Catalog()..fail = true;
      final controller = await _boot(tester, api, size: const Size(780, 1540));
      await tester.pumpWidget(
        _app(
          AnimeDetailScreen(controller: controller, infoUrl: _detail.infoUrl),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('选集列表'), findsOneWidget);
      expect(find.text('角色与声优暂未加载'), findsOneWidget);
      api.fail = false;
      await _tap(tester, find.text('角色与声优暂未加载'));
      expect(find.byType(AniListCastSection), findsOneWidget);
      await _tap(
        tester,
        find.descendant(
          of: find.byType(AniListCastSection),
          matching: find.text('全部'),
        ),
      );
      expect(api.roles.single, ('JAPANESE', null));
      await _tap(tester, find.text('日语').first);
      await _tap(tester, find.text('英语').last);
      expect(api.roles.last, ('ENGLISH', null));
      await _tap(tester, find.text('全部角色'));
      await _tap(tester, find.text('配角').last);
      expect(api.roles.last, ('ENGLISH', 'SUPPORTING'));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Guest favourites require sign in and missing source matches keep the rest usable',
    (tester) async {
      final api = _Catalog()..missing = true;
      final controller = await _boot(tester, api, size: const Size(390, 960));
      await tester.pumpWidget(
        _app(
          AnimeDetailScreen(controller: controller, infoUrl: _detail.infoUrl),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('角色与声优暂未加载'), findsNothing);
      expect(find.text('选集列表'), findsOneWidget);
      await tester.pumpWidget(
        _app(
          AniListProfileScreen(
            controller: controller,
            initial: _cast.character,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await _tap(tester, find.text('喜欢 · 12'));
      expect(find.text('连接 AniList'), findsWidgets);
      expect(api.likes, 0);
    },
  );

  testWidgets(
    'Cold and warm links preserve the back stack and shared favourite state',
    (tester) async {
      final api = _Catalog();
      final controller = await _boot(tester, api, auth: true);
      await tester.pumpWidget(
        ShioriApp(
          controller: controller,
          initialLink: 'shiori://anilist/character/281250',
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(AniListProfileScreen), findsOneWidget);
      await _tap(tester, find.text('喜欢 · 12'));
      expect(find.text('已喜欢 · 13'), findsOneWidget);
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        SystemChannels.navigation.name,
        const JSONMethodCodec().encodeMethodCall(
          const MethodCall('pushRouteInformation', {
            'location': 'https://anilist.co/anime/210031/title/characters',
          }),
        ),
        null,
      );
      await tester.pumpAndSettle();
      expect(find.byType(AniListMediaSectionScreen), findsOneWidget);
      await _tap(tester, find.text('Miyu Suzuki'));
      expect(find.text('已喜欢 · 13'), findsOneWidget);
      await _tap(tester, find.text('已喜欢 · 13'));
      for (var i = 0; i < 2; i++) {
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
      }
      expect(find.text('喜欢 · 12'), findsOneWidget);
      expect(api.likes, 2);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Broken cross-block AniList spoilers stay hidden until tapped, including links',
    (tester) async {
      final controller = await _boot(tester, _Catalog());
      await tester.pumpWidget(
        _app(
          Scaffold(
            body: AniListRichText(
              controller: controller,
              source:
                  '<p>Roles<br><span class="markdown_spoiler"><span>first</p>'
                  '<ul><li>secret</li><li><a href="/character/1">last</a></span></span></li></ul>'
                  '<p>After</p><script>invalid</script>',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      Finder rich(String label) =>
          find.textContaining(label, findRichText: true);
      expect(rich('secret'), findsNothing);
      expect(rich('last'), findsNothing);
      expect(rich('invalid'), findsNothing);
      expect(rich('After'), findsWidgets);
      await tester.tapOnText(find.textRange.ofSubstring('查看剧透'));
      await tester.pumpAndSettle();
      expect(rich('secret'), findsWidgets);
      await tester.tapOnText(find.textRange.ofSubstring('收起剧透'));
      await tester.pumpAndSettle();
      expect(rich('secret'), findsNothing);
    },
  );

  testWidgets(
    'Changing search drops stale responses and a failed next page is retried in place',
    (tester) async {
      final old = Completer<AniListPage<String>>();
      var calls = 0;
      Widget results(String key) => _app(
        Scaffold(
          body: AniListPagedView<String>(
            requestKey: key,
            load: (page) async {
              if (key == 'old') return old.future;
              if (page == 1) return const AniListPage(['fresh'], hasNext: true);
              if (++calls == 1) throw StateError('try again');
              return const AniListPage(['second']);
            },
            itemBuilder: (_, item) => Text(item),
          ),
        ),
      );
      await tester.pumpWidget(results('old'));
      await tester.pumpWidget(results('now'));
      await tester.pumpAndSettle();
      old.complete(const AniListPage(['stale']));
      await tester.pumpAndSettle();
      expect(find.text('stale'), findsNothing);
      await _tap(tester, find.text('加载更多'));
      expect(find.text('fresh'), findsOneWidget);
      await _tap(tester, find.text('重试'));
      expect(find.text('second'), findsOneWidget);
      expect(find.text('fresh'), findsOneWidget);
    },
  );
  for (final size in [
    const Size(280, 520),
    const Size(320, 640),
    const Size(480, 320),
    const Size(1150, 750),
  ]) {
    testWidgets(
      'Large text in full cast, profiles and native sheets at $size',
      (tester) async {
        final controller = await _boot(
          tester,
          _Catalog(),
          auth: true,
          size: size,
        );
        final scale = size.width < 400 ? 2.0 : 1.55;
        Widget page(Widget child) =>
            _app(child, brightness: Brightness.dark, scale: scale);
        for (final screen in <Widget>[
          AniListMediaDetailScreen(controller: controller, mediaId: 210031),
          AniListProfileScreen(
            controller: controller,
            initial: _cast.character,
          ),
          AniListMediaSectionScreen(
            controller: controller,
            media: _anime.ref,
            tab: AniListMediaTab.characters,
          ),
          AnimeDetailScreen(controller: controller, infoUrl: _detail.infoUrl),
        ]) {
          await tester.pumpWidget(page(screen));
          await tester.pumpAndSettle();
          final scroll = find.byWidgetPredicate(
            (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
          );
          if (scroll.evaluate().isNotEmpty) {
            for (var i = 0; i < 7; i++) {
              await tester.drag(scroll.first, Offset(0, -size.height * .6));
              await tester.pumpAndSettle();
            }
          }
          expect(
            tester.takeException(),
            isNull,
            reason: screen.runtimeType.toString(),
          );
        }
        for (final sheet in <void Function(BuildContext)>[
          (context) => showAniListConnectSheet(context, controller),
          (context) => showAniListEntrySheet(context, controller, _anime),
          (context) => showEpisodeDownloadSheet(
            context,
            controller: controller,
            detail: _detail,
          ),
        ]) {
          await tester.pumpWidget(
            page(
              Scaffold(
                body: Builder(
                  builder: (context) => TextButton(
                    onPressed: () => sheet(context),
                    child: const Text('Open'),
                  ),
                ),
              ),
            ),
          );
          await _tap(tester, find.text('Open'));
          expect(tester.takeException(), isNull);
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
        }
      },
    );
  }
}
