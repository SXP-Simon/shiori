import 'package:flutter_test/flutter_test.dart';
import 'package:shiori/data/anilist/anilist_models.dart';

void main() {
  test('parseAniListStreamingThumbnails maps numbered https entries only', () {
    final result = parseAniListStreamingThumbnails([
      {
        'title': 'Episode 1 - First Steps',
        'thumbnail': 'https://img.example.com/ep1.jpg',
      },
      {
        'title': 'Ep. 02: Morning Train',
        'thumbnail': 'https://img.example.com/ep2.jpg',
      },
      {
        'title': '3. Across the Bridge',
        'thumbnail': 'https://img.example.com/ep3.jpg',
      },
      {
        'title': 'Recap Special',
        'thumbnail': 'https://img.example.com/recap.jpg',
      },
      {
        'title': 'Episode 4 - Insecure URL',
        'thumbnail': 'http://img.example.com/ep4.jpg',
      },
      {
        'title': 'Episode 1 - Duplicate',
        'thumbnail': 'https://img.example.com/dup.jpg',
      },
    ]);

    expect(result, {
      1: 'https://img.example.com/ep1.jpg',
      2: 'https://img.example.com/ep2.jpg',
      3: 'https://img.example.com/ep3.jpg',
    });
  });

  test('AniListMediaInfo.fromGraphQl parses streamingEpisodes', () {
    final info = AniListMediaInfo.fromGraphQl({
      'id': 123,
      'type': 'ANIME',
      'title': {'romaji': 'Test Show'},
      'streamingEpisodes': [
        {
          'title': 'Episode 5 - Starlight',
          'thumbnail': 'https://img.example.com/ep5.jpg',
        },
      ],
    });

    expect(info.episodeThumbnails, {5: 'https://img.example.com/ep5.jpg'});
    expect(info.copyWith(isFavourite: true).episodeThumbnails, {
      5: 'https://img.example.com/ep5.jpg',
    });
  });
}
