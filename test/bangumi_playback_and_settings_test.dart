import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/data/bangumi_catalog.dart';
import 'package:shiori/data/nine_anime/nine_anime_client.dart';
import 'package:shiori/data/sources/source_catalog.dart';
import 'package:shiori/data/sources/source_http.dart';
import 'package:shiori/data/sources/source_library.dart';
import 'package:shiori/data/sources/source_matching.dart';
import 'package:shiori/data/title_index.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/services/player/subscribed_playlist.dart';
import 'package:shiori/services/watch_network.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/state/bangumi_session.dart';
import 'package:shiori/ui/screens/shelf_screen.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'sources/fixtures.dart';

const _sampleKey = 'sb_publishable_OBIVAWACIX6lPXrO98_z24_HcsmalkA';

Map<String, dynamic> _jsonApiRule({String headers = 'apikey: $_sampleKey'}) => {
  'id': 'xifan-next',
  'version': 2,
  'factoryId': 'json-api',
  'arguments': {
    'name': '稀饭动漫 Next',
    'searchConfig': {
      'baseUrl': 'https://next.xifanacg.com',
      'requestInterval': 0,
      'headers': headers,
      'search': {
        'request': {
          'url': 'https://api.shows.example/rest/v1/rpc/search_anime',
          'method': 'POST',
          'headers': 'Origin: https://next.xifanacg.com',
          'body': '{"query":"{keyword}"}',
        },
        'selectItems': r'$[*]',
        'selectName': r'$.title',
        'selectId': r'$.id',
      },
      'subject': {
        'request': {
          'url': 'https://api.shows.example/rest/v1/rpc/get_detail',
          'method': 'POST',
          'body': '{"anime_id":"{id}"}',
        },
        'channelFormatId': 'grouped',
        'channelFormatGrouped': {
          'selectChannels': r'$.sources[*]',
          'selectChannelName': r'$.name',
        },
        'episodes': {
          'selectEpisodes': r'$.episodes[*]',
          'selectName': r'$.title',
          'selectId': r'$.id',
          'selectSort': r'$.episode_number',
          'selectType': r'$.kind',
          'typeMapping': 'main=MainStory\nspecial=SP',
        },
      },
      'play': {
        'request': {
          'url': 'https://api.shows.example/rest/v1/rpc/issue_playback',
          'method': 'POST',
          'body': '{"episode_id":"{id}"}',
        },
        'selectCandidates': r'$.candidates[*]',
        'selectCandidateChannel': r'$.channel',
        'selectVideoUrl': r'$.url',
      },
    },
  },
};

class _StubEnglish extends NineAnimeClient {
  @override
  Future<HomeFeed> fetchHome() async =>
      const HomeFeed(featured: [], fresh: [], topWeek: [], topAll: []);
}

class _StubBangumi extends BangumiClient {
  @override
  Future<Map<int, List<BangumiSubject>>> calendar() async => const {};
}

class _StubCache extends PublicCatalogCache {
  @override
  Future<Map<String, dynamic>?> read(int id) async => null;
  @override
  Future<void> write(int id, Map<String, dynamic> value) async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    PackageInfo.setMockInitialValues(
      appName: 'Shiori',
      packageName: 'io.shiori.nouveau.shiori',
      version: '0.0.6',
      buildNumber: '10',
      buildSignature: '',
    );
  });

  group('source helpers and json-api rules', () {
    test('isPublicPublishableKey accepts only Supabase publishable keys', () {
      expect(isPublicPublishableKey(_sampleKey), isTrue);
      expect(isPublicPublishableKey('sb_secret_1234567890abcdef'), isFalse);
      expect(isPublicPublishableKey('Bearer $_sampleKey'), isFalse);
      expect(isPublicPublishableKey('short'), isFalse);
    });

    test('sourceDirectoryUri maps animeko-subs repo URLs to css1.json', () {
      expect(
        sourceDirectoryUri(
          'https://github.com/creamycake-anime/animeko-subs',
        ).toString(),
        animekoSubsDirectory,
      );
      expect(
        sourceDirectoryUri(
          'https://github.com/creamycake-anime/animeko-subs/tree/main',
        ).toString(),
        animekoSubsDirectory,
      );
    });

    test('buildSourceQueries adds bounded fallback keywords', () {
      expect(buildSourceQueries(['CLANNAD ~AFTER STORY~']), [
        'CLANNAD ~AFTER STORY~',
        'CLANNAD AFTER STORY',
        'CLANNAD',
      ]);
      expect(buildSourceQueries(['葬送的芙莉莲']), ['葬送的芙莉莲']);
    });

    test(
      'json-api strips publishable Authorization and rejects Cookie/private Auth',
      () {
        final parsed = SourceEntry.parse(
          _jsonApiRule(
            headers: 'apikey: $_sampleKey\nAuthorization: Bearer $_sampleKey',
          ),
        );
        expect(parsed.format, SourceFormat.jsonApi);
        final serialized = jsonEncode(parsed.toStorage());
        expect(serialized, isNot(contains('Authorization')));
        expect(serialized, contains(_sampleKey));
        final restored = SourceEntry.parse(
          (jsonDecode(serialized) as Map<String, dynamic>)['rule']
              as Map<String, dynamic>,
        );
        expect(restored.format, SourceFormat.jsonApi);
        expect(restored.id, parsed.id);

        expect(
          () => SourceEntry.parse(_jsonApiRule(headers: 'Cookie: b=b1')),
          throwsA(
            isA<SourceFailure>().having(
              (e) => e.issue,
              'issue',
              SourceIssue.unsupported,
            ),
          ),
        );
        expect(
          () => SourceEntry.parse(
            _jsonApiRule(headers: 'Authorization: Bearer private-token-12345'),
          ),
          throwsA(
            isA<SourceFailure>().having(
              (e) => e.issue,
              'issue',
              SourceIssue.unsupported,
            ),
          ),
        );
      },
    );

    test(
      'json-api resolves matching channel and skips non-443 candidates',
      () async {
        final reader = SourceFixture((request, _) {
          if (request.uri.path.endsWith('/search_anime')) {
            return SourceDocument(
              request.uri,
              jsonEncode([
                {'id': 'a1', 'title': testName},
              ]),
              mime: 'application/json',
            );
          }
          if (request.uri.path.endsWith('/get_detail')) {
            return SourceDocument(
              request.uri,
              jsonEncode({
                'sources': [
                  {
                    'name': '稀饭备用-1',
                    'episodes': [
                      {
                        'id': 'ep-1',
                        'title': '01',
                        'episode_number': 1,
                        'kind': 'main',
                      },
                      {
                        'id': 'ep-sp',
                        'title': 'SP',
                        'episode_number': 1,
                        'kind': 'special',
                      },
                    ],
                  },
                ],
              }),
              mime: 'application/json',
            );
          }
          return SourceDocument(
            request.uri,
            jsonEncode({
              'candidates': [
                {
                  'channel': 'bad-port',
                  'url': 'https://play.xfvod.pro:8088/ep1.m3u8',
                },
                {
                  'channel': '稀饭备用-1',
                  'url': 'https://cdn.shows.example/01.m3u8',
                },
              ],
            }),
            mime: 'application/json',
          );
        });
        final library = await installed(reader, _jsonApiRule());
        addTearDown(library.dispose);
        final batch = await library.search([testName]).single;
        expect(batch.roads, hasLength(1));
        expect(batch.roads.single.episodes.keys, [1]);
        final media = await library.resolve(batch.roads.single, 1);
        expect(media.m3u8Url, 'https://cdn.shows.example/01.m3u8');
        expect(
          reader.requests.every((r) => r.headers['apikey'] == _sampleKey),
          isTrue,
        );
      },
    );

    test('MacCMS encrypt=1 and strict Base64 encrypt=2 decode safely', () async {
      final reader = SourceFixture();
      final library = await installed(reader, xpathRule());
      addTearDown(library.dispose);
      final road = (await library.search([testName]).single).roads.single;

      reader.reply = (_, _) =>
          '<script>var player_aaaa={"url":"https%3A%2F%2Fcdn.example%2F01.m3u8","encrypt":1};</script>';
      final encoded = await library.resolve(road, 1);
      expect(encoded.m3u8Url, 'https://cdn.example/01.m3u8');

      final b64 = base64Encode(utf8.encode('https://cdn.example/02.mp4'));
      reader.reply = (_, _) =>
          '<script>var player_aaaa={"url":"$b64","encrypt":2};</script>';
      final decoded = await library.resolve(road, 1);
      expect(decoded.m3u8Url, 'https://cdn.example/02.mp4');

      reader.reply = (_, _) =>
          '<script>var player_info={"url":"/private.m3u8","encrypt":2};</script>';
      await expectLater(
        library.resolve(road, 1),
        throwsA(
          isA<SourceFailure>().having(
            (e) => e.issue,
            'issue',
            SourceIssue.unsupported,
          ),
        ),
      );
    });
  });

  group('disguised MPEG-TS detection', () {
    test('findDisguisedMpegTsOffset detects plain and PNG-prefixed TS', () {
      final plain = Uint8List(188 * 3)
        ..[0] = 0x47
        ..[188] = 0x47
        ..[376] = 0x47;
      final out = BytesBuilder()
        ..add(const [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        ..add(Uint8List(605))
        ..add(plain);
      expect(findDisguisedMpegTsOffset(plain), 0);
      expect(findDisguisedMpegTsOffset(out.toBytes()), 613);
      expect(
        findDisguisedMpegTsOffset(Uint8List.fromList(utf8.encode('<html>'))),
        isNull,
      );
      expect(
        findDisguisedMpegTsOffset(Uint8List.fromList(utf8.encode('<MPD/>'))),
        isNull,
      );
    });
  });

  group('WatchNetwork routing and probes', () {
    test('routes known and dynamically registered 9anime stream hosts', () {
      final network = WatchNetwork()
        ..configure('127.0.0.1:7890', {NetworkService.nineAnime});
      expect(
        network.routed(Uri.parse('https://s1.maplerivet.work/a.m3u8')),
        isTrue,
      );
      expect(
        network.routed(Uri.parse('https://s1.quietharbor.live/a.m3u8')),
        isTrue,
      );
      expect(
        network.routed(Uri.parse('https://edge.newcdn.example/a.m3u8')),
        isFalse,
      );
      network.registerNineAnimeHosts(['https://edge.newcdn.example/path']);
      expect(
        network.routed(Uri.parse('https://edge.newcdn.example/a.m3u8')),
        isTrue,
      );
      expect(WatchProbe.animekoSubs.uri.toString(), animekoSubsDirectory);
      expect(WatchProbe.kazumiRules.uri.toString(), kazumiDirectory);
    });
  });

  group('Settings hierarchy mode-conditional visibility', () {
    Future<AppController> makeApp(
      WidgetTester tester, {
      required ViewingMode mode,
      TrackingService tracker = TrackingService.aniList,
    }) async {
      final app = AppController(
        client: _StubEnglish(),
        bangumi: BangumiSession(client: _StubBangumi()),
        catalogCache: _StubCache(),
        titleIndex: TitleIndex(load: () async => ''),
      );
      addTearDown(app.dispose);
      await tester.runAsync(() async {
        await app.bootstrap(fetchRemote: false);
        await app.setViewingMode(mode, tracker: tracker);
      });
      return app;
    }

    Widget host(Widget child) => MaterialApp(
      locale: AppLanguage.zh.locale,
      supportedLocales: AppLanguage.supportedLocales,
      localizationsDelegates: AppLanguage.localizationsDelegates,
      theme: buildNouveauTheme(BotanicalPalette.azure, Brightness.light),
      home: Scaffold(body: child),
    );

    testWidgets(
      'Mainland mode shows Bangumi ecosystem and hides AniList & rule sources',
      (tester) async {
        final app = await makeApp(tester, mode: ViewingMode.mainland);
        await tester.pumpWidget(
          host(ShelfScreen(controller: app, settingsOnly: true)),
        );
        await tester.pump(const Duration(milliseconds: 300));

        expect(find.text('Bangumi 生态'), findsOneWidget);
        expect(find.text('追番动漫源'), findsOneWidget);
        expect(find.text('AniList 生态'), findsNothing);
        expect(find.text('英配动漫源'), findsNothing);
        expect(find.textContaining('SUB · EN'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'English mode with AniList shows AniList ecosystem and rule sources',
      (tester) async {
        final app = await makeApp(
          tester,
          mode: ViewingMode.english,
          tracker: TrackingService.aniList,
        );
        await tester.pumpWidget(
          host(ShelfScreen(controller: app, settingsOnly: true)),
        );
        await tester.pump(const Duration(milliseconds: 300));

        expect(find.text('AniList 生态'), findsOneWidget);
        expect(find.text('英配动漫源'), findsOneWidget);
        expect(find.text('追番动漫源'), findsOneWidget);
        expect(find.text('Bangumi 生态'), findsNothing);
        expect(find.textContaining('SUB · EN'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
