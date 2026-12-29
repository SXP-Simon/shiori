import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/state/hikarinagi_session.dart';
import 'package:shiori/ui/hikarinagi/hikarinagi_auth_sheet.dart';
import 'package:shiori/ui/hikarinagi/hikarinagi_screen.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'support/shiori_fonts.dart';

const _credChannel = MethodChannel(
  'io.shiori.nouveau.shiori/anilist_credentials',
);

void _installFakeCredentialChannel() {
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(_credChannel, (call) async {
        final bytes = call.arguments as Uint8List;
        // Reversible XOR stub strictly for unit tests (never real crypto).
        return Uint8List.fromList([for (final b in bytes) b ^ 0x5A]);
      });
}

http.Response _json(
  Object body, {
  int status = 200,
  Map<String, String>? headers,
}) => http.Response(
  jsonEncode(body),
  status,
  headers: {'content-type': 'application/json; charset=utf-8', ...?headers},
);

Map<String, Object?> _sampleLightNovelJson({
  int id = 101,
  bool nsfw = false,
  int? sexual = 0,
  int? violence = 0,
  bool mt = true,
}) => {
  'type': 'LIGHT_NOVEL',
  'id': id,
  'url': 'https://www.hikarinagi.org/light-novels/$id',
  'title': {'original': '星屑の図書館', 'chinese': '星屑图书馆', 'reading': 'ほしくずのとしょかん'},
  'aliases': ['Stardust Library'],
  'intro': {
    'original': '古い図書館を守る司書たちの静かな冒険。',
    'chinese': '守护古老图书馆的司书们的宁静冒险。',
    'chinese_machine_translated': mt,
  },
  'cover': {
    'url': 'https://img.hikarinagi.org/covers/$id.jpg',
    'width': 600,
    'height': 840,
    'thumb_hash': null,
    'sexual': sexual,
    'violence': violence,
  },
  'publication_status': 'ONGOING',
  'start': {'date': '2024-04', 'precision': 'MONTH'},
  'volume_count': 2,
  'authors': [
    {'name': '佐藤 澪', 'person_id': 7, 'producer_id': null},
  ],
  'labels': [],
  'publishers': [],
  'website': null,
  'external_ids': [
    {
      'site': 'BANGUMI',
      'value': '458742',
      'url': 'https://bgm.tv/subject/458742',
    },
  ],
  'nsfw': nsfw,
  'otome': false,
  'tags': [
    {'id': 1, 'name': '奇幻', 'likes': 42},
  ],
  'rating': {
    'average': 8.4,
    'count': 128,
    'distribution': [],
    'statuses': {
      'PLAN': 10,
      'GOING': 30,
      'COMPLETED': 20,
      'ON_HOLD': 2,
      'DROPPED': 1,
    },
  },
  'created_at': '2024-04-01T00:00:00Z',
  'revised_at': '2025-01-10T00:00:00Z',
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadShioriFonts);

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    _installFakeCredentialChannel();
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_credChannel, null);
  });

  group('Hikarinagi PKCE & scopes', () {
    test(
      'generates S256 challenge, excludes catalog:full, validates state',
      () {
        final pkce = HikarinagiPkceSession.generate(
          clientId: 'shiori-demo-client',
          scopes: [...HikarinagiOAuthEndpoints.defaultScopes, 'catalog:full'],
          random: Random(42),
        );
        expect(pkce.scopes, isNot(contains('catalog:full')));
        expect(pkce.codeVerifier.length, greaterThanOrEqualTo(43));
        expect(
          pkce.codeChallenge,
          HikarinagiPkceSession.computeS256Challenge(pkce.codeVerifier),
        );

        final uri = pkce.buildAuthorizationUri();
        expect(uri.origin, 'https://id.hikarinagi.org');
        expect(uri.path, '/oidc/auth');
        expect(uri.queryParameters['response_type'], 'code');
        expect(uri.queryParameters['code_challenge_method'], 'S256');
        expect(uri.queryParameters['scope'], isNot(contains('catalog:full')));
        expect(uri.queryParameters['state'], pkce.state);

        final good =
            'shiori://oauth/hikarinagi?code=abc123&state=${pkce.state}';
        expect(pkce.parseCallbackCode(good), 'abc123');

        expect(
          () => pkce.parseCallbackCode(
            'shiori://oauth/hikarinagi?code=abc123&state=wrong-state',
          ),
          throwsA(isA<Object>()),
        );
        expect(
          () => pkce.parseCallbackCode('bare-code-without-state'),
          throwsA(isA<Object>()),
        );
      },
    );

    test('rotating refresh_token overwrites previous value in store', () async {
      final store = HikarinagiStore();
      var tokenCalls = 0;
      final oauth = HikarinagiOAuthClient(
        httpClient: MockClient((req) async {
          expect(req.followRedirects, isFalse);
          tokenCalls++;
          if (req.bodyFields['grant_type'] == 'authorization_code') {
            return _json({
              'access_token': 'acc-1',
              'refresh_token': 'ref-1',
              'expires_in': 120,
              'scope': 'openid catalog:read offline_access',
            });
          }
          expect(req.bodyFields['grant_type'], 'refresh_token');
          expect(req.bodyFields['refresh_token'], 'ref-1');
          return _json({
            'access_token': 'acc-2',
            'refresh_token': 'ref-2',
            'expires_in': 3600,
          });
        }),
      );
      final session = HikarinagiSession(oauth: oauth, store: store);
      addTearDown(session.dispose);

      final pkce = HikarinagiPkceSession.generate(clientId: 'client-1');
      final saved = await session.completePkceAuthorization(
        pkce: pkce,
        callbackUrl:
            'shiori://oauth/hikarinagi?code=code-1&state=${pkce.state}',
      );
      expect(saved, isTrue);
      expect(session.account?.refreshToken, 'ref-1');

      // Concurrent refreshes coalesce into one single-flight HTTP request.
      final results = await Future.wait([
        session.refreshAccessToken(failedToken: 'acc-1'),
        session.refreshAccessToken(failedToken: 'acc-1'),
      ]);
      expect(results, ['acc-2', 'acc-2']);
      expect(tokenCalls, 2);

      final reloaded = await store.restore();
      expect(reloaded?.accessToken, 'acc-2');
      expect(reloaded?.refreshToken, 'ref-2');
    });
  });

  group('HikarinagiClient v4 invariants', () {
    test(
      'does not retry on 401 AUTH_TOKEN_INVALID and blocks redirects',
      () async {
        var requests = 0;
        var refreshes = 0;
        var invalidated = false;
        final client = HikarinagiClient(
          httpClient: MockClient((req) async {
            requests++;
            expect(req.followRedirects, isFalse);
            expect(req.headers['Authorization'], 'Bearer bad-token');
            return _json({
              'success': false,
              'error': {
                'code': 'AUTH_TOKEN_INVALID',
                'message': 'Token invalid or revoked',
              },
            }, status: 401);
          }),
          tokenProvider: () async => 'bad-token',
          onRefreshToken: (_) async {
            refreshes++;
            return 'should-not-happen';
          },
          onAuthInvalid: () => invalidated = true,
        );
        addTearDown(client.dispose);

        await expectLater(
          () => client.lightNovel(101),
          throwsA(
            isA<HikarinagiApiError>().having(
              (e) => e.isTokenInvalid,
              'isTokenInvalid',
              isTrue,
            ),
          ),
        );
        expect(requests, 1);
        expect(refreshes, 0);
        expect(invalidated, isTrue);
      },
    );

    test('follows 404 WIKI_RESOURCE_MERGED exactly once', () async {
      final seenPaths = <String>[];
      final client = HikarinagiClient(
        httpClient: MockClient((req) async {
          seenPaths.add(req.url.path);
          if (req.url.path == '/v4/light-novels/10') {
            return _json({
              'success': false,
              'error': {
                'code': 'WIKI_RESOURCE_MERGED',
                'message': 'Merged',
                'details': {'merged_into': 101},
              },
            }, status: 404);
          }
          return _json({
            'success': true,
            'data': _sampleLightNovelJson(id: 101),
          });
        }),
        tokenProvider: () async => 'tok',
      );
      addTearDown(client.dispose);

      final work = await client.lightNovel(10);
      expect(work.id, 101);
      expect(seenPaths, ['/v4/light-novels/10', '/v4/light-novels/101']);
    });

    test(
      'stops after single merge hop if target also returns merged',
      () async {
        final seenPaths = <String>[];
        final client = HikarinagiClient(
          httpClient: MockClient((req) async {
            seenPaths.add(req.url.path);
            return _json({
              'success': false,
              'error': {
                'code': 'WIKI_RESOURCE_MERGED',
                'message': 'Merged loop',
                'details': {
                  'merged_into': req.url.path.endsWith('/10') ? 11 : 12,
                },
              },
            }, status: 404);
          }),
          tokenProvider: () async => 'tok',
        );
        addTearDown(client.dispose);

        await expectLater(
          () => client.lightNovel(10),
          throwsA(isA<HikarinagiApiError>()),
        );
        expect(seenPaths, ['/v4/light-novels/10', '/v4/light-novels/11']);
      },
    );

    test(
      'parses 429 COMMON_RATE_LIMITED with Retry-After and rate headers',
      () async {
        final client = HikarinagiClient(
          httpClient: MockClient((req) async {
            return _json(
              {
                'success': false,
                'error': {
                  'code': 'COMMON_RATE_LIMITED',
                  'message': 'Too many requests',
                },
              },
              status: 429,
              headers: {
                'retry-after': '17',
                'x-ratelimit-limit': '60',
                'x-ratelimit-remaining': '0',
              },
            );
          }),
          tokenProvider: () async => 'tok',
        );
        addTearDown(client.dispose);

        await expectLater(
          () => client.search(query: 'stardust'),
          throwsA(
            isA<HikarinagiApiError>()
                .having((e) => e.isRateLimited, 'rateLimited', isTrue)
                .having(
                  (e) => e.retryAfter,
                  'retryAfter',
                  const Duration(seconds: 17),
                )
                .having((e) => e.rateLimit?.remaining, 'remaining', 0),
          ),
        );
      },
    );

    test('filters NSFW works and masks explicit/unrated images', () async {
      expect(
        const CatalogImageDto(
          url: 'https://img.hikarinagi.org/a.jpg',
          sexual: 0,
          violence: 0,
        ).safeUrl,
        isNotNull,
      );
      expect(
        const CatalogImageDto(
          url: 'https://img.hikarinagi.org/b.jpg',
          sexual: 0,
          violence: 1,
        ).safeUrl,
        isNotNull,
      );
      expect(
        const CatalogImageDto(
          url: 'https://img.hikarinagi.org/c.jpg',
          sexual: 1,
          violence: 0,
        ).safeUrl,
        isNull,
      );
      expect(
        const CatalogImageDto(
          url: 'https://img.hikarinagi.org/d.jpg',
          sexual: 0,
          violence: 2,
        ).safeUrl,
        isNull,
      );
      expect(
        const CatalogImageDto(
          url: 'https://img.hikarinagi.org/e.jpg',
          sexual: null,
          violence: null,
        ).safeUrl,
        isNull,
      );

      final client = HikarinagiClient(
        httpClient: MockClient((req) async {
          return _json({
            'success': true,
            'data': {
              'items': [
                {
                  'type': 'LIGHT_NOVEL',
                  'id': 1,
                  'title': {'original': 'Safe Novel', 'chinese': '安全轻小说'},
                  'url': 'https://www.hikarinagi.org/light-novels/1',
                  'cover': null,
                  'date': {'date': '2025-01-01', 'precision': 'DAY'},
                  'makers': [],
                  'nsfw': false,
                  'otome': false,
                },
                {
                  'type': 'GALGAME',
                  'id': 2,
                  'title': {'original': 'Hidden Adult', 'chinese': null},
                  'url': 'https://www.hikarinagi.org/galgames/2',
                  'cover': null,
                  'date': {'date': null, 'precision': null},
                  'makers': [],
                  'nsfw': true,
                  'otome': false,
                },
              ],
              'meta': {
                'page': 1,
                'page_size': 20,
                'total_items': 2,
                'item_count': 2,
                'total_pages': 1,
              },
            },
          });
        }),
        tokenProvider: () async => 'tok',
      );
      addTearDown(client.dispose);

      final page = await client.search(query: 'test');
      expect(page.items.map((e) => e.id), [1]);
      expect(page.filteredNsfwCount, 1);
    });

    test('parses HikarinagiLink safely and extracts ISBN-13 from infobox', () {
      expect(
        HikarinagiLink.parse('https://www.hikarinagi.org/light-novels/123'),
        const HikarinagiLink(HikarinagiEntryType.lightNovel, 123),
      );
      expect(
        HikarinagiLink.parse('https://hikarinagi.org/manga-volumes/45'),
        const HikarinagiLink(HikarinagiEntryType.mangaVolume, 45),
      );
      expect(
        HikarinagiLink.parse('https://www.hikarinagi.org/galgames/77'),
        const HikarinagiLink(HikarinagiEntryType.galgame, 77),
      );
      expect(
        HikarinagiLink.parse(
          'https://www.hikarinagi.org/light-novels/123?access_token=secret',
        ),
        isNull,
      );
      expect(
        HikarinagiLink.parse('https://user:pass@www.hikarinagi.org/mangas/1'),
        isNull,
      );
      expect(
        HikarinagiLink.parse('https://www.hikarinagi.org:8443/mangas/1'),
        isNull,
      );
      expect(
        HikarinagiLink.parse('https://www.hikarinagi.org/mangas/../1'),
        isNull,
      );

      final isbns = extractIsbn13FromInfobox({
        'ISBN': '978-4-04-866001-3、4-04-866001-2',
        'EAN': 'invalid-code',
      });
      expect(isbns, contains('9784048660013'));
    });

    test(
      'sorts volumes by edition and position while keeping printed number',
      () {
        final sorted = CatalogVolumeItemDto.sortVolumes([
          CatalogVolumeItemDto.fromJson({
            'type': 'LIGHT_NOVEL_VOLUME',
            'id': 3,
            'url': 'https://www.hikarinagi.org/light-novel-volumes/3',
            'title': {'original': 'Vol 2', 'chinese': '第2卷'},
            'number': '2',
            'position': 2,
            'edition': {'id': 1, 'code': 'BUNKO', 'original': true},
            'release': {'date': '2024-08-01', 'precision': 'DAY'},
            'isbn': '9784048660020',
            'price': null,
            'pages': 280,
            'format': 'BUNKO',
            'cover': null,
          }),
          CatalogVolumeItemDto.fromJson({
            'type': 'LIGHT_NOVEL_VOLUME',
            'id': 1,
            'url': 'https://www.hikarinagi.org/light-novel-volumes/1',
            'title': {'original': 'Vol 0.5', 'chinese': '第0.5卷'},
            'number': '0.5',
            'position': 1,
            'edition': {'id': 1, 'code': 'BUNKO', 'original': true},
            'release': {'date': '2024-04', 'precision': 'MONTH'},
            'isbn': '9784048660013',
            'price': null,
            'pages': 260,
            'format': 'BUNKO',
            'cover': null,
          }),
        ]);
        expect(sorted.map((v) => v.number), ['0.5', '2']);
      },
    );
  });

  group('HikarinagiScreen & AuthSheet widgets', () {
    testWidgets('queries BANGUMI and ISBN lookups first and renders MT badge', (
      tester,
    ) async {
      final calls = <String>[];
      final client = HikarinagiClient(
        httpClient: MockClient((req) async {
          calls.add('${req.url.path}?${req.url.query}');
          if (req.url.path == '/v4/lookup') {
            if (req.url.queryParameters['site'] == 'BANGUMI') {
              return _json({
                'success': true,
                'data': {
                  'items': [
                    {
                      'value': '458742',
                      'matches': [
                        {'type': 'LIGHT_NOVEL', 'id': 101, 'parents': []},
                      ],
                    },
                  ],
                },
              });
            }
            return _json({
              'success': true,
              'data': {
                'items': [
                  {'value': '9784048660013', 'matches': []},
                ],
              },
            });
          }
          if (req.url.path == '/v4/light-novels/101') {
            return _json({
              'success': true,
              'data': _sampleLightNovelJson(id: 101, mt: true),
            });
          }
          if (req.url.path == '/v4/light-novels/101/volumes') {
            return _json({
              'success': true,
              'data': {
                'items': [
                  {
                    'type': 'LIGHT_NOVEL_VOLUME',
                    'id': 501,
                    'url': 'https://www.hikarinagi.org/light-novel-volumes/501',
                    'title': {'original': '第一巻', 'chinese': '第一卷'},
                    'number': '1',
                    'position': 1,
                    'edition': {'id': 1, 'code': 'BUNKO', 'original': true},
                    'release': {'date': '2024-04', 'precision': 'MONTH'},
                    'isbn': '9784048660013',
                    'price': null,
                    'pages': 280,
                    'format': 'BUNKO',
                    'cover': null,
                  },
                ],
              },
            });
          }
          return _json({'success': false}, status: 404);
        }),
      );
      final session = HikarinagiSession(client: client);
      await session.connectWithDirectToken('demo-token-123');
      final controller = AppController(hikarinagi: session);
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildNouveauTheme(BotanicalPalette.celadon, Brightness.light),
          locale: const Locale('zh', 'CN'),
          supportedLocales: AppLanguage.supportedLocales,
          localizationsDelegates: AppLanguage.localizationsDelegates,
          home: HikarinagiScreen(
            controller: controller,
            bangumiId: 458742,
            isbn13s: const ['9784048660013'],
            initialQuery: '星屑图书馆',
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(calls[0], contains('/v4/lookup?site=BANGUMI'));
      expect(calls[1], contains('/v4/lookup?site=ISBN'));
      expect(calls.where((c) => c.startsWith('/v4/search')), isEmpty);
      expect(find.text('星屑图书馆'), findsWidgets);
      expect(find.textContaining('机翻简介'), findsOneWidget);
      expect(find.textContaining('Bangumi ID 精确匹配'), findsWidgets);
      expect(find.textContaining('BUNKO'), findsOneWidget);
    });

    testWidgets('auth sheet renders cleanly at 320px @ 2.0x text scale', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final session = HikarinagiSession();
      addTearDown(session.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildNouveauTheme(BotanicalPalette.celadon, Brightness.light),
          locale: const Locale('zh', 'CN'),
          supportedLocales: AppLanguage.supportedLocales,
          localizationsDelegates: AppLanguage.localizationsDelegates,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(2.0)),
            child: child!,
          ),
          home: NouveauPage(
            body: Builder(
              builder: (context) => Center(
                child: NouveauVineButton(
                  label: 'Open',
                  onPressed: () =>
                      showHikarinagiAuthSheet(context, session: session),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      expect(find.text('连接 Hikarinagi'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('hikarinagi-callback-url')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  });
}
