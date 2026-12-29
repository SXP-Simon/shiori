import 'package:flutter_test/flutter_test.dart';
import 'package:shiori/data/anilist/anilist_models.dart';

import 'support/anilist_fixture.dart';

AniListJson _media(int id) => {
  'id': id,
  'type': 'ANIME',
  'isAdult': false,
  'seasonYear': 2026,
  'format': 'TV',
  'genres': ['Comedy'],
  'averageScore': 81,
  'title': {'english': 'A seasonal show $id', 'romaji': 'Title $id'},
};

AniListJson _entry(int id) => {
  'id': 100 + id,
  'mediaId': id,
  'status': 'COMPLETED',
  'private': false,
  'score': 8.5,
  'media': _media(id),
};

void main() {
  test(
    'home season query never sends a viewer or a token for an anonymous or read-only viewer',
    () async {
      final api = AniListFixture();
      api.respond = (_, _) => {
        'season': {
          'media': [
            _media(1),
            {..._media(2), 'isAdult': true},
            {..._media(3), 'isRecommendationBlocked': true},
            _media(0),
            null,
          ],
        },
        'recent': {
          'mediaList': [_entry(5)],
        },
      };
      for (final (viewer, token) in <(int?, String?)>[
        (null, null),
        (3, null),
        (null, 'unused'),
        (4, ''),
      ]) {
        final data = await api.client.homeMetadata(
          year: 2026,
          season: 'FALL',
          viewer: viewer,
          token: token,
        );
        expect(api.variables, {
          'year': 2026,
          'season': 'FALL',
          'signed': false,
        });
        expect(api.calls.last.headers.containsKey('Authorization'), isFalse);
        expect(api.query, contains(r'@include(if:$signed)'));
        expect(api.query, contains('isAdult:false'));
        expect(data.season.single.id, 1);
        expect(data.season.single.genres, ['Comedy']);
        expect(data.recent, isEmpty);
      }
    },
  );

  test(
    'one signed request enriches public season and selects validated public entries only',
    () async {
      final api = AniListFixture();
      api.respond = (_, _) => {
        'season': {
          'media': [_media(1)],
        },
        'recent': {
          'mediaList': [
            _entry(2),
            {..._entry(3), 'private': true},
            {
              ..._entry(4),
              'media': {..._media(4), 'isAdult': true},
            },
            {..._entry(5), 'mediaId': 6},
            {..._entry(6), 'private': null},
            {..._entry(7), 'media': null},
            null,
          ],
        },
      };
      final data = await api.client.homeMetadata(
        year: 2026,
        season: 'FALL',
        viewer: 45,
        token: 'mock',
      );
      expect(api.calls.single.headers['Authorization'], 'Bearer mock');
      expect(api.variables, {
        'year': 2026,
        'season': 'FALL',
        'signed': true,
        'viewer': 45,
      });
      expect(api.query, isNot(contains('notes')));
      expect(api.query, isNot(contains('mutation')));
      expect(data.season.single.averageScore, 81);
      final media = data.recent.single;
      expect(media.mediaListEntry?.id, 102);
      expect(media.mediaListEntry?.score, 8.5);
      expect(media.mediaListEntry?.status, AniListMediaStatus.completed);
    },
  );
}
