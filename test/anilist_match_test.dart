import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shiori/data/anilist/anilist_match.dart';
import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/data/nine_anime/stream_resolver.dart';
import 'package:shiori/models/anime_models.dart';

import 'support/anilist_fixture.dart';

AnimeDetail _detail({int? id, int? mal, String year = ''}) => AnimeDetail(
  slug: 'show',
  infoUrl: 'info',
  posterUrl: '',
  enTitle: 'K-ON!!',
  jpTitle: '',
  anilistId: id,
  malId: mal,
  year: year,
);

WatchSession _session([int? id]) => WatchSession(
  animeSlug: 'show',
  watchUrl: 'watch',
  enTitle: 'K-ON!!',
  jpTitle: '',
  episodeNumber: 1,
  episodeTitle: '',
  lang: AudioTrack.sub,
  anilistId: id,
);

AniListJson _media(
  int id, {
  int? mal,
  String title = 'K-ON!!',
  int? year,
  int? recommendation,
}) => {
  'id': id,
  'idMal': mal,
  'type': 'ANIME',
  'seasonYear': year,
  'title': {'english': title},
  if (recommendation != null)
    'recommendations': {
      'nodes': [
        {'mediaRecommendation': _media(recommendation)},
      ],
    },
};

AniListJson _page(List<AniListJson> media) => {
  'Page': {'media': media},
};

void main() {
  test(
    'Watch pages treat non-positive al as missing, preserving the episode',
    () async {
      final dio = Dio();
      addTearDown(() => dio.close(force: true));
      final resolver = StreamResolver(dio: dio);
      for (final value in [0, -1, 42]) {
        dio.interceptors
          ..clear()
          ..add(
            InterceptorsWrapper(
              onRequest: (request, handler) {
                handler.resolve(
                  Response<String>(
                    requestOptions: request,
                    data:
                        '''<article data-ix-watch='{"ep":3,"al":"$value"}'></article>''',
                  ),
                );
              },
            ),
          );
        final session = await resolver.resolveWatch('https://example.org/show');
        expect(session.episodeNumber, 3);
        expect(session.anilistId, value > 0 ? value : null);
      }
    },
  );

  test('Invalid watch IDs do not mask a valid detail ID or MAL ID', () async {
    final f = AniListFixture();
    f.respond = (_, _) => {'Media': _media(10, mal: 11)};
    for (final bad in [0, -1]) {
      final query = aniListSourceQuery(
        detail: _detail(id: 10),
        session: _session(bad),
      );
      expect((await query.fetch(f.client))?.id, 10);
      expect(f.variables, {'id': 10});
      final malOnly = aniListSourceQuery(
        detail: _detail(id: bad, mal: 11),
        session: _session(bad),
      );
      expect((await malOnly.fetch(f.client))?.id, 10);
      expect(f.variables, {'idMal': 11, 'type': 'ANIME'});
    }
  });

  test(
    'Conflicting source, session and origin IDs cannot become sync targets',
    () async {
      final f = AniListFixture();
      const origin = (id: 10, malId: 11);
      for (final query in [
        aniListSourceQuery(detail: _detail(id: 9), origin: origin),
        aniListSourceQuery(detail: _detail(id: 10, mal: 20), origin: origin),
        aniListSourceQuery(detail: _detail(id: 10), session: _session(9)),
        aniListSourceQuery(session: _session(9), origin: origin),
      ]) {
        expect(query.conflict, isTrue);
        expect(await query.fetch(f.client), isNull);
      }
      expect(f.calls, isEmpty);
    },
  );

  test(
    'A returned record must agree with every supplied ID and be an anime',
    () async {
      final f = AniListFixture();
      final query = aniListSourceQuery(detail: _detail(id: 10, mal: 11));
      for (final bad in [
        _media(0, mal: 11),
        _media(9, mal: 11),
        _media(10, mal: 12),
        _media(10),
        {..._media(10, mal: 11), 'type': 'MANGA'},
      ]) {
        f.respond = (_, _) => {'Media': bad};
        expect(await query.fetch(f.client), isNull);
      }
      f.respond = (_, _) => {'Media': _media(10, mal: 11)};
      expect((await query.fetch(f.client))?.id, 10);
    },
  );

  test('An originating ID alone cannot certify the wrong season', () async {
    final f = AniListFixture();
    final query = aniListSourceQuery(
      detail: _detail(),
      origin: (id: 10, malId: 11),
    );
    f.respond = (_, _) => {'Media': _media(10, mal: 11, title: 'K-ON!')};
    expect(await query.fetch(f.client), isNull);
    expect(f.variables, {'id': 10});
  });

  test('Conflicting live and detail titles cannot be used as a fallback', () {
    const other = AnimeDetail(
      slug: 'first',
      infoUrl: 'info',
      posterUrl: '',
      enTitle: 'K-ON!',
      jpTitle: '',
    );
    expect(
      aniListSourceQuery(detail: other, session: _session()).conflict,
      isTrue,
    );
    expect(aniListSourceQuery(detail: other, session: _session(20)).id, 20);
  });

  test('An incomplete search cannot establish a unique match', () async {
    final f = AniListFixture();
    f.respond = (_, _) => {
      'Page': {
        'media': [_media(2)],
        'pageInfo': {'hasNextPage': true},
      },
    };
    final match = AniListPlaybackMatch();
    await match.update(f.client, aniListSourceQuery(session: _session()));
    expect(match.id, isNull);
    expect(f.calls, hasLength(1));
  });

  test(
    'Clearing an unresolved search cancels the subsequent detail request',
    () async {
      final f = AniListFixture();
      final delayed = Completer<AniListJson>();
      f.respond = (_, _) => delayed.future;
      final match = AniListPlaybackMatch();
      final pending = match.update(
        f.client,
        aniListSourceQuery(session: _session()),
      );
      match.clear();
      delayed.complete(_page([_media(2)]));
      expect(await pending, isFalse);
      expect(f.calls, hasLength(1));
      expect(match.id, isNull);
    },
  );

  test(
    'A lookup error can be retried without retaining an earlier sync target',
    () async {
      final f = AniListFixture();
      f.respond = (_, vars) => {'Media': _media(vars['id'] as int)};
      final match = AniListPlaybackMatch();
      await match.update(f.client, aniListSourceQuery(session: _session(1)));
      expect(match.id, 1);
      f.error = 'Temporary failure';
      final query = aniListSourceQuery(session: _session(2));
      await match.update(f.client, query);
      expect(match.id, isNull);
      expect(match.canRetry, isFalse);
      f.error = null;
      await match.update(f.client, query);
      expect(match.id, 2);
    },
  );

  test(
    'A unique exact title can sync, duplicate or fuzzy results cannot',
    () async {
      final f = AniListFixture();
      final match = AniListPlaybackMatch();
      final query = aniListSourceQuery(session: _session());
      for (final items in [
        [_media(1, title: 'K-ON!')],
        [_media(2, year: 2009), _media(3, year: 2010)],
      ]) {
        f.respond = (_, _) => _page(items);
        await match.update(f.client, query);
        expect(f.variables['search'], 'K-ON!!');
        expect(match.id, isNull);
        match.clear();
      }
      f.respond = (_, vars) => vars.containsKey('search')
          ? _page([_media(2, year: 2009), _media(3, year: 2010)])
          : {'Media': _media(3, title: '  k-on!!  ', year: 2010)};
      await match.update(
        f.client,
        aniListSourceQuery(detail: _detail(year: '2010')),
      );
      expect(match.id, 3);
      expect(match.recommendations, isEmpty);
      expect(f.variables, {'id': 3});
    },
  );

  test(
    'A late title result cannot overwrite a newer MAL match on resume',
    () async {
      final f = AniListFixture();
      final match = AniListPlaybackMatch();
      final delayed = Completer<AniListJson>();
      final started = Completer<void>();
      f.respond = (_, vars) {
        if (vars.containsKey('search')) return _page([_media(1)]);
        if (vars['id'] == 1) {
          started.complete();
          return delayed.future;
        }
        return {'Media': _media(2, mal: 22, recommendation: 202)};
      };
      final first = match.update(
        f.client,
        aniListSourceQuery(session: _session()),
      );
      await started.future;
      final stronger = aniListSourceQuery(
        detail: _detail(mal: 22),
        session: _session(),
      );
      expect(await match.update(f.client, stronger), isTrue);
      expect(f.variables, {'idMal': 22, 'type': 'ANIME'});
      expect(match.id, 2);
      delayed.complete({'Media': _media(1, recommendation: 101)});
      expect(await first, isFalse);
      expect(match.id, 2);
      expect(match.recommendations.single.id, 202);
      expect(await match.update(f.client, stronger), isFalse);
      expect(f.calls, hasLength(3));
    },
  );

  test(
    'Explicit IDs supersede pending MAL and clear on later conflicts',
    () async {
      final f = AniListFixture();
      final match = AniListPlaybackMatch();
      final delayed = Completer<AniListJson>();
      f.respond = (_, vars) => vars.containsKey('idMal')
          ? delayed.future
          : {'Media': _media(2, mal: 22, recommendation: 8)};
      final detail = _detail(mal: 22);
      final first = match.update(f.client, aniListSourceQuery(detail: detail));
      await match.update(
        f.client,
        aniListSourceQuery(detail: detail, session: _session(2)),
      );
      expect(f.variables, {'id': 2});
      delayed.complete({'Media': _media(1, mal: 22)});
      await first;
      expect(match.id, 2);
      await match.update(
        f.client,
        aniListSourceQuery(detail: _detail(id: 3), session: _session(2)),
      );
      expect(match.id, isNull);
      expect(match.recommendations, isEmpty);
    },
  );
}
