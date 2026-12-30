import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shiori/data/episode_thumbnails.dart';

void main() {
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
    'EpisodeThumbnailService merges ani.zip and falls back to AniList',
    () async {
      final service = EpisodeThumbnailService(
        dio: Dio()
          ..interceptors.add(
            InterceptorsWrapper(
              onRequest: (options, handler) => handler.resolve(
                Response(
                  requestOptions: options,
                  data: {
                    'episodes': {
                      '1': {'image': 'https://artworks.thetvdb.com/ep1.jpg'},
                    },
                  },
                ),
              ),
            ),
          ),
      );
      final result = await service.fetch(
        malId: 444,
        fallback: () async => {2: 'https://img.example.com/ep2.jpg'},
      );
      expect(result, {1: 'https://artworks.thetvdb.com/ep1.jpg'});

      final emptyService = EpisodeThumbnailService(
        dio: Dio()
          ..interceptors.add(
            InterceptorsWrapper(
              onRequest: (options, handler) =>
                  handler.resolve(Response(requestOptions: options, data: {})),
            ),
          ),
      );
      final fallbackResult = await emptyService.fetch(
        aniListId: 141911,
        fallback: () async => {1: 'https://img1.ak.crunchyroll.com/ep1.jpg'},
      );
      expect(fallbackResult, {1: 'https://img1.ak.crunchyroll.com/ep1.jpg'});
    },
  );
}
