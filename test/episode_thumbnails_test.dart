import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shiori/data/episode_thumbnails.dart';

Dio _mockDio(
  Object? Function(RequestOptions options) responder, {
  int statusCode = 200,
}) {
  return Dio(BaseOptions(baseUrl: 'https://example.test'))
    ..interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          if (statusCode >= 400) {
            handler.reject(
              DioException(
                requestOptions: options,
                response: Response(
                  requestOptions: options,
                  statusCode: statusCode,
                ),
              ),
            );
            return;
          }
          handler.resolve(
            Response(
              requestOptions: options,
              statusCode: statusCode,
              data: responder(options),
            ),
          );
        },
      ),
    );
}

void main() {
  test(
    'EpisodeThumbnailSettings serializes cleanly and detects invalid input',
    () {
      const original = EpisodeThumbnailSettings(
        enabled: true,
        provider: EpisodeThumbnailProvider.tmdb,
        tmdbApiKey: '  abc123  ',
      );
      final restored = EpisodeThumbnailSettings.fromJson(original.toJson());
      expect(restored.enabled, isTrue);
      expect(restored.provider, EpisodeThumbnailProvider.tmdb);
      expect(restored.tmdbApiKey, 'abc123');
      expect(restored.hasTmdbKey, isTrue);
      expect(restored.usesThirdParty, isTrue);
      expect(
        EpisodeThumbnailSettings.fromJson('bad'),
        const EpisodeThumbnailSettings(),
      );
    },
  );

  test(
    'parseAniZipEpisodes keeps only positive integer keys and https URLs',
    () {
      final parsed = EpisodeThumbnailService.parseAniZipEpisodes({
        '1': {'image': 'https://artworks.thetvdb.com/ep1.jpg'},
        '2': {'image': 'https://artworks.thetvdb.com/ep2.jpg'},
        'S1': {'image': 'https://artworks.thetvdb.com/special.jpg'},
        '0': {'image': 'https://artworks.thetvdb.com/zero.jpg'},
        '3': {'image': 'http://insecure.example.com/ep3.jpg'},
        '4': {
          'title': {'en': 'No image'},
        },
      });

      expect(parsed, {
        1: 'https://artworks.thetvdb.com/ep1.jpg',
        2: 'https://artworks.thetvdb.com/ep2.jpg',
      });
    },
  );

  test(
    'pickBestTmdbTvId favors animation, Japanese language, and matching year',
    () {
      final id = EpisodeThumbnailService.pickBestTmdbTvId([
        {
          'id': 101,
          'original_language': 'en',
          'genre_ids': [18],
          'first_air_date': '2024-01-01',
        },
        {
          'id': 202,
          'original_language': 'ja',
          'genre_ids': [16, 35],
          'first_air_date': '2023-04-04',
        },
      ], year: 2023);
      expect(id, 202);
    },
  );

  test('disabled mode makes zero requests and returns empty map', () async {
    var aniListCalls = 0;
    var aniZipCalls = 0;
    final service = EpisodeThumbnailService(
      aniZipDio: _mockDio((_) {
        aniZipCalls++;
        return {};
      }),
    );

    final result = await service.fetch(
      settings: const EpisodeThumbnailSettings(enabled: false),
      aniListId: 141911,
      existing: {1: 'https://anilist.example/ep1.jpg'},
      fetchAniList: () async {
        aniListCalls++;
        return {2: 'https://anilist.example/ep2.jpg'};
      },
    );

    expect(result, isEmpty);
    expect(aniListCalls, 0);
    expect(aniZipCalls, 0);
  });

  test(
    'AniList-only mode queries AniList and never calls third-party',
    () async {
      var aniListCalls = 0;
      var aniZipCalls = 0;
      final service = EpisodeThumbnailService(
        aniZipDio: _mockDio((_) {
          aniZipCalls++;
          return {
            'episodes': {
              '1': {'image': 'https://artworks.thetvdb.com/ep1.jpg'},
            },
          };
        }),
      );

      final result = await service.fetch(
        settings: const EpisodeThumbnailSettings(
          enabled: true,
          provider: EpisodeThumbnailProvider.none,
        ),
        aniListId: 141911,
        fetchAniList: () async {
          aniListCalls++;
          return {1: 'https://anilist.example/ep1.jpg'};
        },
      );

      expect(result, {1: 'https://anilist.example/ep1.jpg'});
      expect(aniListCalls, 1);
      expect(aniZipCalls, 0);
    },
  );

  test(
    'AniZip mode tries AniList first and never overwrites AniList stills',
    () async {
      final order = <String>[];
      final service = EpisodeThumbnailService(
        aniZipDio: _mockDio((_) {
          order.add('anizip');
          return {
            'episodes': {
              '1': {
                'image': 'https://artworks.thetvdb.com/override-attempt.jpg',
              },
              '2': {'image': 'https://artworks.thetvdb.com/ep2.jpg'},
            },
          };
        }),
      );

      final result = await service.fetch(
        settings: const EpisodeThumbnailSettings(
          enabled: true,
          provider: EpisodeThumbnailProvider.aniZip,
        ),
        aniListId: 141911,
        expectedEpisodes: 2,
        fetchAniList: () async {
          order.add('anilist');
          return {1: 'https://anilist.example/ep1.jpg'};
        },
      );

      expect(order, ['anilist', 'anizip']);
      expect(result, {
        1: 'https://anilist.example/ep1.jpg',
        2: 'https://artworks.thetvdb.com/ep2.jpg',
      });
    },
  );

  test('TMDB mode supports v3 key and fills only missing episodes', () async {
    final seenPaths = <String>[];
    final seenKeys = <String?>[];
    final service = EpisodeThumbnailService(
      tmdbDio: _mockDio((options) {
        seenPaths.add(options.path);
        seenKeys.add(options.queryParameters['api_key']?.toString());
        if (options.path == '/search/tv') {
          return {
            'results': [
              {
                'id': 555,
                'original_language': 'ja',
                'genre_ids': [16],
                'first_air_date': '2023-04-04',
              },
            ],
          };
        }
        return {
          'episodes': [
            {'episode_number': 1, 'still_path': '/tmdb-ep1.jpg'},
            {'episode_number': 2, 'still_path': '/tmdb-ep2.jpg'},
          ],
        };
      }),
    );

    final result = await service.fetch(
      settings: const EpisodeThumbnailSettings(
        enabled: true,
        provider: EpisodeThumbnailProvider.tmdb,
        tmdbApiKey: 'v3-demo-key',
      ),
      aniListId: 141911,
      title: 'Skip to Loafer',
      year: 2023,
      expectedEpisodes: 2,
      fetchAniList: () async => {1: 'https://anilist.example/ep1.jpg'},
    );

    expect(seenPaths, ['/search/tv', '/tv/555/season/1']);
    expect(seenKeys, ['v3-demo-key', 'v3-demo-key']);
    expect(result, {
      1: 'https://anilist.example/ep1.jpg',
      2: 'https://image.tmdb.org/t/p/w500/tmdb-ep2.jpg',
    });
  });

  test(
    'TMDB mode sends Bearer header for v4 tokens and verifies key',
    () async {
      String? seenAuth;
      final token = 'eyJhbGciOiJIUzI1NiJ9.payload.sig';
      final okService = EpisodeThumbnailService(
        tmdbDio: _mockDio((options) {
          seenAuth = options.headers['Authorization']?.toString();
          return {'images': {}};
        }),
      );
      expect(await okService.testTmdbKey(token), isTrue);
      expect(seenAuth, 'Bearer $token');

      final failService = EpisodeThumbnailService(
        tmdbDio: _mockDio((_) => {}, statusCode: 401),
      );
      expect(await failService.testTmdbKey('bad-key'), isFalse);
      expect(await failService.testTmdbKey('   '), isFalse);
    },
  );

  test('AniZip falls back to ECH when direct HTTPS fails', () async {
    Uri? seenEchUri;
    final service = EpisodeThumbnailService(
      aniZipDio: _mockDio((_) => {}, statusCode: 503),
      aniZipEchGet: (uri) async {
        seenEchUri = uri;
        return {
          'episodes': {
            '1': {'image': 'https://artworks.thetvdb.com/ech-ep1.jpg'},
          },
        };
      },
    );

    final result = await service.fetch(
      settings: const EpisodeThumbnailSettings(
        enabled: true,
        provider: EpisodeThumbnailProvider.aniZip,
      ),
      aniListId: 2167,
      fetchAniList: () async => const {},
    );

    expect(
      seenEchUri.toString(),
      'https://api.ani.zip/mappings?anilist_id=2167',
    );
    expect(result, {1: 'https://artworks.thetvdb.com/ech-ep1.jpg'});
  });
}
