import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shiori/data/bangumi/bangumi_client.dart';

class _Probe {
  _Probe() {
    final dio = Dio(
      BaseOptions(
        headers: {
          'Authorization': 'unrelated credential',
          'Cookie': 'other cookie',
          'X-Api-Key': 'unrelated API',
        },
        queryParameters: {'token': 'unrelated'},
      ),
    );
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (request, handler) async {
          calls.add(request);
          final reply = await handle(request);
          if (reply is DioException) {
            handler.reject(reply);
            return;
          }
          handler.resolve(
            Response<dynamic>(
              requestOptions: request,
              statusCode: status,
              headers: Headers.fromMap(headers),
              data: reply,
            ),
          );
        },
      ),
    );
    addTearDown(() => dio.close(force: true));
    client = BangumiClient(dio: dio);
    addTearDown(client.dispose);
  }
  late final BangumiClient client;
  final calls = <RequestOptions>[];
  int status = 200;
  Map<String, List<String>> headers = {};
  FutureOr<Object?> Function(RequestOptions) handle = (_) => null;
}

const _subject = {
  'id': 15,
  'type': 2,
  'name_cn': '示例',
  'name': 'Example',
  'date': '2024-04-03',
  'eps': 12,
  'total_episodes': 14,
  'infobox': [
    {
      'key': '别名',
      'value': [
        {'v': 'Japanese'},
        {'k': 'en', 'v': 'English'},
      ],
    },
    {'key': '导演', 'value': 'Someone'},
  ],
  'tags': [
    {'name': '日常', 'count': 999},
    '生活',
  ],
  'images': {'large': 'http://lain.bgm.tv/pic/cover/l/ab/image.jpg'},
  'rating': {
    'score': 8.1,
    'rank': 17,
    'count': {'9': 192},
    'total': 810,
  },
  'collection': {'doing': 100, 'on_hold': 9},
};

Matcher _status(int status) =>
    throwsA(isA<BangumiError>().having((e) => e.status, 'status', status));

void main() {
  setUpAll(
    () => PackageInfo.setMockInitialValues(
      appName: 'Shiori',
      packageName: 'io.shiori.nouveau.shiori',
      version: '0.0.5',
      buildNumber: '8',
      buildSignature: '',
    ),
  );

  const card = {
    'id': 15,
    'name': 'Season 2',
    'nameCN': '第二季',
    'type': 2,
    'nsfw': false,
    'locked': false,
    'redirect': 0,
    'airtime': {'date': '2021-01-07'},
    'collection': {'3': 5, '2': 2},
    'infobox': [
      {
        'key': '别名',
        'values': [
          {'v': 'Second'},
        ],
      },
    ],
  };
  Map<String, dynamic> episodeRow(int id, num sort, [int type = 0]) => {
    'id': id,
    'subjectID': 15,
    'type': type,
    'sort': sort,
    'disc': 0,
    'nameCN': '第 $sort 集',
  };

  test(
    'After a temporary outage only equivalent anonymous reads move to the web API',
    () async {
      final f = _Probe();
      f.client.bind(const BangumiUser(id: 7, username: 'reader'), 'fake-token');
      final rows = [
        episodeRow(72, 14),
        episodeRow(70, 1, 1),
        episodeRow(71, 13),
      ];
      f.handle = (request) {
        if (request.uri.host == 'api.bgm.tv') {
          f.status = 503;
          return 'Not available';
        }
        f.status = 200;
        return switch (request.uri.path) {
          '/p1/calendar' => {
            '4': [
              {'subject': card},
              {
                'subject': {...card, 'nsfw': true},
              },
              {
                'subject': {...card, 'locked': true},
              },
              {
                'subject': {...card, 'redirect': 11},
              },
            ],
          },
          '/p1/subjects/15' => card,
          '/p1/subjects/15/episodes' => {'total': rows.length, 'data': rows},
          '/p1/episodes/72' => {...rows.first, 'subject': card},
          '/p1/search/subjects' => {
            'data': [card],
            'total': 1,
          },
          '/p1/subjects' => {
            'data': [card],
            'total': 3,
          },
          _ => null,
        };
      };
      expect((await f.client.calendar())[4]!.single.title, '第二季');
      expect(f.calls.first.receiveTimeout, const Duration(seconds: 6));
      expect(f.calls.last.receiveTimeout, const Duration(seconds: 10));
      final show = await f.client.subject(15);
      expect(show.date, '2021-01-07');
      expect(show.aliases, ['Second']);
      expect(show.collection, {'doing': 5, 'collect': 2});
      expect(BangumiSubject.fromJson(show.toJson()).info['别名'], 'Second');
      final chapters = await f.client.episodes(15);
      expect(chapters.map((e) => e.ep), [2, 0, 1]);
      expect(chapters.map((e) => e.sort), [14, 1, 13]);
      expect(chapters.first.nameCn, '第 14 集');
      expect((await f.client.episodes(15, type: 0)).map((e) => e.id), [72, 71]);
      expect((await f.client.episode(72)).number, 2);
      await f.client.search(
        'Season',
        tags: ['日常'],
        metaTags: ['TV'],
        airDates: ['>=2020-01-01'],
      );
      expect(f.calls.last.data['filter'], {
        'type': [2],
        'nsfw': false,
        'tags': ['日常'],
        'metaTags': ['TV'],
        'date': ['>=2020-01-01'],
      });
      final page = await f.client.browse(offset: 24);
      expect(f.calls.last.uri.queryParameters['page'], '2');
      expect(page.hasMore, isTrue);
      expect((await f.client.browse(offset: 48)).hasMore, isFalse);
      expect(f.calls.skip(1).every((e) => e.uri.host == 'next.bgm.tv'), isTrue);
      for (final request in f.calls) {
        expect(request.followRedirects, isFalse);
        expect(request.headers['Authorization'], isNull);
        expect(request.headers['Cookie'], isNull);
        expect(request.uri.queryParameters.containsKey('token'), isFalse);
      }
      // The alternate API has no vote-count filter or custom browse page size.
      await expectLater(
        f.client.search('', ratingCount: ['>=50']),
        _status(503),
      );
      await expectLater(f.client.browse(limit: 5), _status(503));
      await expectLater(f.client.me(), _status(503));
      expect(
        f.calls.reversed.take(3).every((e) => e.uri.host == 'api.bgm.tv'),
        isTrue,
      );
      expect(f.calls.last.headers['Authorization'], 'Bearer fake-token');
    },
  );

  test(
    'The alternate catalogue rejects partial, duplicate, cross-season and changed chapter data',
    () async {
      final f = _Probe();
      Object? data = card;
      f.handle = (request) {
        f.status = request.uri.host == 'api.bgm.tv' ? 502 : 200;
        return data;
      };
      await f.client.subject(15);
      for (final body in [
        {
          'total': 2,
          'data': [episodeRow(1, 13)],
        },
        {
          'total': 2,
          'data': [episodeRow(1, 13), episodeRow(1, 14)],
        },
        {
          'total': 1,
          'data': [
            {...episodeRow(1, 13), 'subjectID': 27},
          ],
        },
        {
          'total': 1,
          'data': [
            {...episodeRow(1, 13), 'sort': null},
          ],
        },
      ]) {
        data = body;
        await expectLater(f.client.episodes(15), _status(422));
      }
      data = {
        'total': 101,
        'data': List.generate(100, (i) => episodeRow(i + 1, i + 13)),
      };
      await expectLater(f.client.episodes(15), _status(422));
      expect(f.calls.last.uri.queryParameters['offset'], '100');
      data = {...card, 'redirect': 24};
      await expectLater(f.client.subject(15), _status(422));
      data = {...card, 'locked': true};
      await expectLater(f.client.subject(15), _status(422));
      data = {...card, 'nsfw': true};
      await expectLater(f.client.subject(15), _status(422));
    },
  );

  test(
    'A refused, throttled or malformed v0 response never starts a fallback',
    () async {
      for (final status in [301, 401, 403, 404, 422, 429, 200]) {
        final f = _Probe()..status = status;
        f.handle = (_) => {'id': 15, 'name': 'Private', 'locked': true};
        await expectLater(
          f.client.subject(15),
          _status(status == 200 ? 422 : status),
        );
        expect(f.calls.single.uri.host, 'api.bgm.tv');
      }
    },
  );

  test(
    'a public profile respects refusal, rate limits and invalid replies',
    () async {
      for (final status in [301, 401, 403, 404, 429, 200]) {
        final f = _Probe()..status = status;
        f.handle = (_) => {'id': 7}; // Missing username on HTTP 200.
        await expectLater(
          f.client.profile('reader'),
          _status(status == 200 ? 422 : status),
        );
        expect(f.calls.single.uri.host, 'next.bgm.tv');
      }
    },
  );

  test(
    'profile fallback is anonymous and only follows a temporary outage',
    () async {
      for (final kind in [
        DioExceptionType.receiveTimeout,
        DioExceptionType.badCertificate,
        DioExceptionType.cancel,
      ]) {
        final f = _Probe();
        f.client.bind(
          const BangumiUser(id: 7, username: 'reader'),
          'fake-token',
        );
        f.handle = (request) => request.uri.host == 'next.bgm.tv'
            ? DioException(requestOptions: request, type: kind)
            : {'id': 7, 'username': 'reader'};
        final result = f.client.profile('reader');
        if (kind == DioExceptionType.receiveTimeout) {
          expect((await result).user.id, 7);
          expect(f.calls.map((r) => r.uri.host), ['next.bgm.tv', 'api.bgm.tv']);
        } else {
          await expectLater(result, throwsA(isA<BangumiError>()));
          expect(f.calls.single.uri.host, 'next.bgm.tv');
        }
        for (final request in f.calls) {
          expect(request.headers['Authorization'], isNull);
          expect(request.headers['Cookie'], isNull);
        }
      }
    },
  );

  test(
    'Timeouts may fall back, certificate errors and cancellation may not',
    () async {
      for (final kind in [
        DioExceptionType.receiveTimeout,
        DioExceptionType.badCertificate,
        DioExceptionType.cancel,
      ]) {
        final calls = <String>[];
        final dio = Dio();
        addTearDown(() => dio.close(force: true));
        dio.interceptors.add(
          InterceptorsWrapper(
            onRequest: (request, next) {
              calls.add(request.uri.host);
              if (request.uri.host == 'api.bgm.tv') {
                next.reject(DioException(requestOptions: request, type: kind));
              } else {
                next.resolve(
                  Response(
                    requestOptions: request,
                    statusCode: 200,
                    data: card,
                  ),
                );
              }
            },
          ),
        );
        final service = BangumiClient(dio: dio);
        addTearDown(service.dispose);
        if (kind == DioExceptionType.receiveTimeout) {
          expect((await service.subject(15)).title, '第二季');
          expect(calls, ['api.bgm.tv', 'next.bgm.tv']);
        } else {
          await expectLater(service.subject(15), throwsA(isA<BangumiError>()));
          expect(calls, ['api.bgm.tv']);
        }
      }
    },
  );
  test(
    'Edit history is anonymous and the snapshot must match the selected version',
    () async {
      final f = _Probe();
      f.client.bind(const BangumiUser(id: 7, username: 'reader'), 'fake-token');
      const row = {
        'id': 25,
        'created_at': '2021-03-04T12:03:04+08:00',
        'creator': {'username': 'some_editor', 'nickname': 'Public editor'},
        'summary': 'Added an alias',
      };
      for (final kind in BangumiWiki.values) {
        f.handle = (_) => {
          'total': 21,
          'offset': 20,
          'data': [row],
        };
        final item = (await f.client.revisions(
          kind,
          15,
          offset: 20,
        )).items.single;
        final request = f.calls.last;
        expect(request.uri.path, '/v0/revisions/${kind.name}s');
        expect(request.uri.queryParameters, {
          'offset': '20',
          'limit': '20',
          '${kind.name}_id': '15',
        });
        expect(item.creator.displayName, 'Public editor');
        expect(item.summary, 'Added an alias');
        final nested = {
          '24': {'name': 'older'},
          '25': {'name': 'chosen'},
        };
        f.handle = (_) => {
          ...row,
          'data': kind == BangumiWiki.subject
              ? {'name': 'chosen', 'field_eps': 12, 'subject_id': 15}
              : nested,
        };
        final snap = await f.client.snapshot(item);
        expect(snap.name, 'chosen');
        expect(snap.episodes, kind == BangumiWiki.subject ? 12 : 0);
        expect(f.calls.last.uri.path, '/v0/revisions/${kind.name}s/25');
        f.handle = (_) => {...row, 'id': 26, 'data': nested};
        await expectLater(f.client.snapshot(item), _status(422));
        f.handle = (_) => {
          ...row,
          'data': kind == BangumiWiki.subject
              ? {'name': 'conflict', 'subject_id': 65}
              : {
                  '24': {'name': 'wrong'},
                },
        };
        if (kind == BangumiWiki.subject) {
          await expectLater(f.client.snapshot(item), _status(422));
        } else {
          expect((await f.client.snapshot(item)).name, isEmpty);
        }
      }
      for (final request in f.calls) {
        expect(request.uri.host, 'api.bgm.tv');
        expect(request.headers['Authorization'], isNull);
        expect(request.headers['Cookie'], isNull);
        expect(request.method, 'GET');
      }
    },
  );

  if (Platform.environment['SHIORI_BANGUMI_PUBLIC_READS'] == '1') {
    test(
      'Public wiki lists and selected snapshots are readable without an account',
      () async {
        final client = BangumiClient();
        addTearDown(client.dispose);
        for (final (kind, id) in const [
          (BangumiWiki.subject, 262897),
          (BangumiWiki.character, 56775),
          (BangumiWiki.person, 10503),
          (BangumiWiki.episode, 994798),
        ]) {
          final page = await client.revisions(kind, id);
          expect(page.items, isNotEmpty);
          final snapshot = await client.snapshot(page.items.first);
          if (kind == BangumiWiki.subject) {
            expect(snapshot.name, contains('ゆるキャン'));
          }
        }
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );
    test(
      'Anonymous catalogue continuity with a simulated v0 outage and real Bangumi web reads',
      () async {
        final dio = Dio();
        addTearDown(() => dio.close(force: true));
        dio.interceptors.add(
          InterceptorsWrapper(
            onRequest: (opts, next) {
              if (opts.uri.host == 'api.bgm.tv') {
                next.resolve(Response(requestOptions: opts, statusCode: 503));
              } else {
                next.next(opts);
              }
            },
          ),
        );
        final service = BangumiClient(dio: dio);
        addTearDown(service.dispose);
        expect((await service.calendar()).length, 7);
        const id = 262897;
        expect((await service.subject(id)).nameCn, contains('露营'));
        final chapters = await service.episodes(id);
        expect(chapters.where((v) => v.isMain), hasLength(13));
        expect((await service.episode(chapters.first.id)).subjectId, id);
        expect(
          (await service.search('莉可丽丝')).items.any((s) => s.id == 364450),
          isTrue,
        );
        expect((await service.browse()).items, isNotEmpty);
        expect(
          (await service.relations(id)).any((s) => s.relation.isNotEmpty),
          isTrue,
        );
        expect(
          (await service.characters(id)).any((p) => p.actors.isNotEmpty),
          isTrue,
        );
        expect(
          (await service.persons(id)).any((p) => p.relation.isNotEmpty),
          isTrue,
        );
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );
    test(
      'Anonymous timeline, public groups and replies use official read endpoints',
      () async {
        final service = BangumiClient();
        addTearDown(service.dispose);
        final user = (await service.profile('sai')).user;
        final timeline = await service.userTimeline(user, limit: 5);
        expect(timeline.items, isNotEmpty);
        expect(timeline.until, isNotNull);
        final older = await service.userTimeline(
          user,
          limit: 4,
          until: timeline.until,
        );
        expect(older.items.every((v) => v.post.id < timeline.until!), isTrue);
        final posts = await service.userTimeline(user, category: 5, limit: 5);
        final status = posts.items.firstWhere((e) => e.post.replies > 0);
        expect(await service.timelineReplies(status), isNotEmpty);
        expect((await service.groups(user: user, limit: 8)).items, isNotEmpty);
        expect((await service.groups(limit: 8)).items, isNotEmpty);
        final group = await service.group('dev');
        final list = await service.groupTopics(group, limit: 10);
        final item = list.items.firstWhere((e) => e.replies > 0);
        final topic = await service.groupTopic(item.id);
        expect(topic.group?.id, group.id);
        expect(topic.children, isNotEmpty);
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );
    // Opt-in live API contract. Never read saved credentials or send writes.
    test(
      'Public v0 search, catalog, relations, cast and collection endpoints',
      () async {
        final client = BangumiClient();
        addTearDown(client.dispose);
        expect((await client.calendar()).length, 7);
        final items = await client.search('莉可丽丝');
        expect(items.items.any((s) => s.id == 364450), isTrue);
        final show = await client.subject(364450);
        expect(show.title, isNotEmpty);
        expect(show.aliases, isNotEmpty);
        expect(show.coverUrl, startsWith('https://'));
        expect(
          (await client.search('', tags: ['日常'], sort: 'heat')).items,
          isNotEmpty,
        );
        expect((await client.browse(limit: 4)).items, isNotEmpty);
        final episodes = await client.episodes(show.id);
        expect(episodes.length, greaterThanOrEqualTo(13));
        expect((await client.episode(episodes.first.id)).subjectId, show.id);
        expect(await client.relations(show.id), isNotEmpty);
        final character = (await client.characters(show.id)).first;
        expect(
          (await client.person(character.id, isCharacter: true)).id,
          character.id,
        );
        expect(
          await client.personSubjects(character.id, isCharacter: true),
          isNotEmpty,
        );
        expect(
          await client.personPeers(character.id, isCharacter: true),
          isNotEmpty,
        );
        expect(
          (await client.searchPeople(character.name, isCharacter: true)).items,
          isNotEmpty,
        );
        final creator = (await client.persons(show.id)).first;
        expect(
          (await client.person(creator.id, isCharacter: false)).id,
          creator.id,
        );
        expect(
          await client.personSubjects(creator.id, isCharacter: false),
          isNotEmpty,
        );
        expect(
          (await client.searchPeople(creator.name, isCharacter: false)).items,
          isNotEmpty,
        );
        expect((await client.user('sai')).id, 1);
        expect((await client.collections('sai', limit: 2)).items, isNotEmpty);
        final person = (await client.favorites(
          'sai',
          isCharacter: false,
          limit: 2,
        )).items.first;
        expect(await client.isFavorite('sai', person), isTrue);
      },
      timeout: const Timeout(Duration(minutes: 3)),
    );
    test(
      'Anonymous web recommendations, comments, topics and reviews',
      () async {
        final client = BangumiClient();
        addTearDown(client.dispose);
        expect((await client.trending()).items, isNotEmpty);
        const id = 364450;
        expect(
          await client.recommendations(const BangumiSubject(id: id)),
          isNotEmpty,
        );
        expect((await client.comments(id)).items, isNotEmpty);
        final topic = (await client.topics(id)).items.first;
        expect((await client.topic(topic.id)).title, isNotEmpty);
        final review = (await client.reviews(id)).items.first;
        expect((await client.review(review.id)).content, isNotEmpty);
        expect(await client.episodeComments(1111258), isNotEmpty);
        expect(
          await client.personComments(108663, isCharacter: true),
          isNotEmpty,
        );
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );
    test(
      'Public profile counts, collections, blogs and curated indexes',
      () async {
        final client = BangumiClient();
        addTearDown(client.dispose);
        final profile = await client.profile('sai');
        expect(profile.user.id, 1);
        expect(profile.total(2), greaterThan(10));
        expect(
          (await client.publicCollections('sai', limit: 3)).items,
          isNotEmpty,
        );
        expect((await client.friends('sai', limit: 3)).items, isNotEmpty);
        expect(
          (await client.friends('sai', followers: true, limit: 3)).items,
          isNotEmpty,
        );
        expect(
          (await client.blogs(profile.user, limit: 3)).items.first.user.id,
          1,
        );
        expect(
          (await client.indexes(profile.user, limit: 3)).items,
          isNotEmpty,
        );
        expect(
          (await client.indexes(profile.user, saved: true, limit: 3)).items,
          isNotEmpty,
        );
        expect(
          (await client.subjectIndexes(364450, limit: 3)).items,
          isNotEmpty,
        );
        final index = await client.index(36858);
        expect(index.title, isNotEmpty);
        final item = (await client.indexSubjects(36858, limit: 3)).items.first;
        final row = await client.previewIndexItem(index, item);
        expect(row.rowId, greaterThan(0));
        expect(row.item.comment, item.comment);
        expect(await client.blogSubjects(369787), isNotEmpty);
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );
  }

  test(
    'v0/calendar and compact cached subjects preserve main episode totals and names',
    () {
      final show = BangumiSubject.fromJson(_subject);
      expect(show.aliases, ['Japanese', 'English']);
      expect(show.title, '示例');
      expect(show.info['导演'], 'Someone');
      expect(show.tags, ['日常', '生活']);
      expect(show.episodeCount, 12);
      expect(show.popularity, 109);
      expect(show.ratings[9], 192);
      expect(show.coverUrl, 'https://lain.bgm.tv/pic/cover/l/ab/image.jpg');
      final restored = BangumiSubject.fromJson(
        jsonDecode(jsonEncode(show.toJson())) as BangumiJson,
      );
      expect(restored.toJson(), show.toJson());
      for (final bad in [
        'http://localhost/x',
        'https://lain.bgm.tv@example.org/pic',
        'file:///etc/hosts',
      ]) {
        expect(
          BangumiSubject.fromJson({'id': 3, 'image': bad}).coverUrl,
          isEmpty,
        );
      }
      final special = BangumiEpisode.fromJson({
        'id': 33,
        'sort': 1.5,
        'ep': 99,
        'type': 1,
      }, subjectId: 15);
      expect(special.number, 1.5);
      expect(BangumiEpisode.fromJson(special.toJson()).subjectId, 15);
    },
  );

  test(
    'Only private v0 reads receive a credential, never public v0 or next',
    () async {
      final f = _Probe();
      f.client.bind(const BangumiUser(id: 7, username: 'reader'), 'fake-token');
      f.handle = (request) => switch (request.uri.path) {
        '/v0/me' => {'id': 7, 'username': 'reader'},
        '/v0/subjects/15' => _subject,
        '/calendar' => [
          {
            'weekday': {'id': 6},
            'items': [_subject],
          },
        ],
        _ => {'total': 0, 'data': []},
      };
      await f.client.me();
      await f.client.collections('reader');
      await f.client.subject(15);
      await f.client.calendar();
      await f.client.collections('public');
      await f.client.search('key');
      await f.client.recommendations(const BangumiSubject(id: 15));
      for (final (index, request) in f.calls.indexed) {
        expect(request.uri.scheme, 'https');
        expect(request.uri.host, index == 6 ? 'next.bgm.tv' : 'api.bgm.tv');
        expect(
          request.headers['Authorization'],
          index <= 1 ? 'Bearer fake-token' : null,
        );
        expect(request.headers['Cookie'], isNull);
        expect(request.followRedirects, isFalse);
        expect(request.maxRedirects, 0);
        expect(request.headers['x-api-key'], isNull);
        expect(request.headers['accept'], 'application/json');
        expect(request.uri.queryParameters.containsKey('token'), isFalse);
        expect(
          request.headers['User-Agent'],
          allOf(
            startsWith('SXP-Simon/shiori/'),
            contains('https://github.com/SXP-Simon/shiori'),
          ),
        );
      }
    },
  );

  test(
    'Account binding cancels slow requests and stale 401 responses',
    () async {
      final f = _Probe();
      f.client.bind(const BangumiUser(id: 8, username: 'old'), 'fake-token');
      int revoked = 0;
      f.client.onUnauthorized = () => revoked++;
      final first = Completer<void>(), respond = Completer<void>();
      f.handle = (request) async {
        first.complete();
        await respond.future;
        f.status = 401;
        return null;
      };
      final old = f.client.me();
      await first.future;
      f.client.bind(
        const BangumiUser(id: 9, username: 'new'),
        'other-test-token',
      );
      respond.complete();
      await expectLater(old, throwsA(isA<BangumiError>()));
      expect(revoked, 0);
    },
  );

  test(
    'Redirects and unusable replies do not reveal server content or invalidate the account',
    () async {
      final f = _Probe();
      f.client.bind(const BangumiUser(id: 7, username: 'reader'), 'fake-token');
      int revoked = 0;
      f.client.onUnauthorized = () => revoked++;
      f.handle = (_) => 'fake-token';
      for (final status in [307, 403, 502, 200]) {
        f.status = status;
        await expectLater(
          f.client.me(),
          throwsA(
            isA<BangumiError>().having(
              (e) => '${e.message} ${e.english}',
              'safe message',
              isNot(contains('fake-token')),
            ),
          ),
        );
      }
      expect(revoked, 0);
      f.status = 401;
      await expectLater(f.client.me(verifying: 'wrong-token'), _status(401));
      expect(revoked, 0);
      await expectLater(f.client.me(), _status(401));
      expect(revoked, 1);
    },
  );

  test('Rate limits are respected separately on both origins', () async {
    final f = _Probe()
      ..status = 429
      ..headers = {
        'retry-after': ['37'],
      };
    await expectLater(f.client.subject(15), _status(429));
    await expectLater(f.client.subject(16), _status(429));
    expect(f.calls, hasLength(1));
    f.handle = (_) => {'total': 0, 'data': []};
    f.status = 200;
    expect((await f.client.trending()).items, isEmpty);
    expect(f.calls, hasLength(2));
  });

  test(
    'Episode paging preserves specials and IDs, deduplicating simultaneous detail reads',
    () async {
      final f = _Probe();
      f.handle = (request) {
        if (request.uri.path == '/v0/subjects/15') return _subject;
        final offset = int.parse(request.uri.queryParameters['offset']!);
        return {
          'limit': 1,
          'total': 2,
          'offset': offset,
          'data': [
            {
              'id': 7 + offset,
              'sort': offset + 1,
              'subject_id': 15,
              'type': offset,
            },
          ],
        };
      };
      await Future.wait([f.client.subject(15), f.client.subject(15)]);
      expect(f.calls, hasLength(1));
      final rows = await f.client.episodes(15);
      expect(rows.map((v) => v.id), [7, 8]);
      expect(rows.map((v) => v.isMain), [true, false]);
      f.handle = (_) => {
        'total': 1,
        'data': [
          {'id': 9, 'subject_id': 111},
        ],
      };
      await expectLater(f.client.episodes(15), _status(422));
    },
  );

  test(
    'Search transmits AND filters, honors limits and tolerates missing results',
    () async {
      final f = _Probe();
      f.handle = (_) => {
        'total': 80,
        'limit': 20,
        'offset': 20,
        'data': [
          _subject,
          {..._subject, 'id': 16, 'nsfw': true},
          {..._subject, 'id': 17, 'locked': true},
        ],
      };
      final page = await f.client.search(
        'Example',
        limit: 100,
        offset: 20,
        sort: 'heat',
        tags: ['日常', '旅行'],
        airDates: ['>=2024-01-01', '<2025-01-01'],
      );
      final request = f.calls.single;
      expect(request.method, 'POST');
      expect(request.uri.queryParameters['limit'], '20');
      expect(request.data, {
        'keyword': 'Example',
        'sort': 'heat',
        'filter': {
          'type': [2],
          'nsfw': false,
          'tag': ['日常', '旅行'],
          'air_date': ['>=2024-01-01', '<2025-01-01'],
        },
      });
      expect(page.items.single.id, 15);
      expect(page.hasMore, isTrue);
      expect(page.nextOffset, 40);
      await expectLater(f.client.search('', offset: 1001), throwsArgumentError);
    },
  );

  test(
    'Recommendations use anonymous similarity data, not catalog relations',
    () async {
      final f = _Probe();
      f.handle = (_) => {
        'total': 4,
        'data': [
          for (final id in [13, 15, 13, 99])
            {
              'subject': {
                'id': id,
                'nameCN': '推荐',
                'type': id == 99 ? 4 : 2,
                'rating': {
                  'score': 8.4,
                  'count': [7, 12],
                },
              },
            },
        ],
      };
      final data = await f.client.recommendations(const BangumiSubject(id: 15));
      expect(f.calls.single.uri.path, '/p1/subjects/15/recs');
      expect(data.single.id, 13);
      expect(data.single.title, '推荐');
      expect(data.single.ratings, {1: 7, 2: 12});
    },
  );

  test(
    'Topic starter is separate from replies and blog IDs use the entry ID',
    () async {
      final f = _Probe();
      f.handle = (req) => req.uri.path.endsWith('reviews')
          ? {
              'total': 1,
              'data': [
                {
                  'id': 111,
                  'entry': {
                    'id': 77,
                    'title': 'Review',
                    'summary': 'Short',
                    'createdAt': 30,
                  },
                },
              ],
            }
          : {
              'id': 33,
              'title': 'Topic',
              'creatorID': 42,
              'creator': {'id': 42},
              'createdAt': 8,
              'replies': [
                {
                  'id': 50,
                  'creator': {'id': 42},
                  'createdAt': 8,
                  'content': 'Opening',
                },
                {
                  'id': 51,
                  'creator': {'id': 59},
                  'createdAt': 10,
                  'content': 'Reply',
                },
              ],
            };
      final post = await f.client.topic(33);
      expect(post.content, 'Opening');
      expect(post.children.single.id, 51);
      final review = (await f.client.reviews(15)).items.single;
      expect(review.id, 77);
      expect(review.siteUrl, 'https://bgm.tv/blog/77');
    },
  );

  test(
    'Private book reads distinguish explicit zeros from invalid counters',
    () async {
      final f = _Probe();
      f.client.bind(const BangumiUser(id: 7, username: 'reader'), 'fake-token');
      final book = <String, dynamic>{
        'subject': {'id': 15, 'type': 1, 'volumes': 0},
        'type': 3,
        'ep_status': 0,
        'vol_status': 0,
      };
      f.handle = (request) => request.uri.path.endsWith('/15')
          ? book
          : {
              'total': 1,
              'data': [book],
            };
      Future<BangumiPage<BangumiEntry>> page(String user) =>
          f.client.collections(user, type: 1);
      expect((await f.client.collection(15))!.progress, 0);
      expect((await page('reader')).items.single.volumeProgress, 0);
      Future<void> reject() async {
        await expectLater(f.client.collection(15), _status(422));
        await expectLater(page('reader'), _status(422));
      }

      for (final key in ['ep_status', 'vol_status']) {
        book.remove(key);
        await reject();
        for (final invalid in [null, '0', 0.5, -1, false]) {
          book[key] = invalid;
          await reject();
        }
        book[key] = 0;
      }
      book.remove('vol_status');
      expect((await page('another')).items.single.volumeProgress, isNull);
      expect(f.calls.last.headers['Authorization'], isNull);
    },
  );

  test(
    'Only a matching book permits nonnegative integer reading counters',
    () async {
      final f = _Probe();
      f.client.bind(const BangumiUser(id: 7, username: 'reader'), 'fake-token');
      f.status = 204;
      const book = BangumiSubject(id: 15, type: 1);
      for (final key in ['ep_status', 'vol_status']) {
        for (final subject in [
          null,
          const BangumiSubject(id: 15),
          const BangumiSubject(id: 16, type: 1),
        ]) {
          expect(
            () => f.client.saveCollection(
              15,
              {key: 3},
              create: false,
              book: subject,
            ),
            throwsArgumentError,
          );
        }
        for (final value in [-1, 0x80000000, '2', 2.5, null]) {
          expect(
            () => f.client.saveCollection(
              15,
              {key: value},
              create: true,
              book: book,
            ),
            throwsArgumentError,
          );
        }
      }
      expect(f.calls, isEmpty);
      await f.client.saveCollection(
        15,
        {'ep_status': 5, 'vol_status': 0},
        create: false,
        book: book,
      );
      expect(f.calls.single.method, 'PATCH');
      expect(f.calls.single.uri.path, '/v0/users/-/collections/15');
      expect(f.calls.single.data, {'ep_status': 5, 'vol_status': 0});
    },
  );

  test(
    'Mutation payloads follow v0 and never use ep_status for animation',
    () async {
      final f = _Probe();
      f.client.bind(const BangumiUser(id: 7, username: 'reader'), 'fake-token');
      f.status = 202;
      await f.client.saveCollection(15, {
        'type': 3,
        'private': true,
      }, create: true);
      expect(f.calls.last.method, 'POST');
      expect(f.calls.last.uri.path, '/v0/users/-/collections/15');
      f.status = 204;
      await f.client.saveCollection(15, {'rate': 8}, create: false);
      expect(f.calls.last.method, 'PATCH');
      expect(f.calls.last.data, {'rate': 8});
      await f.client.saveEpisodes(15, [
        70,
        71,
        71,
      ], BangumiEpisodeState.watched);
      expect(f.calls.last.uri.path, '/v0/users/-/collections/15/episodes');
      expect(f.calls.last.data, {
        'episode_id': [70, 71],
        'type': 2,
      });
      expect(
        () => f.client.saveCollection(15, {'ep_status': 4}, create: false),
        throwsArgumentError,
      );
      await f.client.addFavorite(const BangumiPerson(id: 6, isCharacter: true));
      expect(f.calls.last.uri.path, '/v0/characters/6/collect');
      expect(
        f.calls.every((r) => r.headers['Authorization'] == 'Bearer fake-token'),
        isTrue,
      );
    },
  );

  test(
    'Public requests coalesce across sign-in and complete without a retained Future',
    () async {
      final f = _Probe();
      final first = Completer<void>(), respond = Completer<void>();
      f.handle = (_) async {
        if (!first.isCompleted) first.complete();
        await respond.future;
        return _subject;
      };
      final a = f.client.subject(15);
      await first.future;
      f.client.bind(
        const BangumiUser(id: 9, username: 'new'),
        'other-test-token',
      );
      final b = f.client.subject(15);
      respond.complete();
      expect((await a).id, 15);
      expect((await b).id, 15);
      expect(f.calls.length, 1);
      await f.client.subject(15);
      expect(f.calls.length, 2);
    },
  );

  test(
    'Only an explicit not-collected response permits creating a missing row',
    () async {
      final probe = _Probe()..status = 404;
      probe.client.bind(
        const BangumiUser(id: 7, username: 'reader'),
        'fixture-token',
      );
      for (final reason in [
        "resource can't be found",
        "user doesn't exist or has been removed",
        'subject locked or merged',
        '',
      ]) {
        probe.handle = (_) => {'description': reason};
        await expectLater(probe.client.collection(15), _status(404));
      }
      probe.handle = (_) => '<html>Not found</html>';
      await expectLater(probe.client.collection(15), _status(404));
      probe.handle = (_) =>
          jsonEncode({'description': 'subject is not collected by user'});
      expect(await probe.client.collection(15), isNull);
      const actor = BangumiPerson(id: 17, isCharacter: false);
      await expectLater(probe.client.isFavorite('reader', actor), _status(404));
      probe.handle = (_) => {'description': 'person is not collected by user'};
      expect(await probe.client.isFavorite('reader', actor), isFalse);
    },
  );

  test(
    'Insufficient collection permissions do not revoke a read-only token',
    () async {
      final probe = _Probe()..status = 403;
      probe.client.bind(
        const BangumiUser(id: 7, username: 'reader'),
        'fixture-token',
      );
      var revoked = false;
      probe.client.onUnauthorized = () => revoked = true;
      probe.handle = (_) => {'description': 'insufficient token scope'};
      await expectLater(
        probe.client.saveCollection(15, {'rate': 5}, create: false),
        throwsA(
          isA<BangumiError>().having(
            (e) => e.english,
            'scope',
            contains('write:collection'),
          ),
        ),
      );
      expect(revoked, isFalse);
    },
  );

  test(
    'Completed requests release their cancellation handles before an account switch',
    () async {
      final probe = _Probe();
      probe.client.bind(
        const BangumiUser(id: 7, username: 'reader'),
        'fixture-token',
      );
      probe.handle = (request) => request.uri.path == '/v0/me'
          ? {'id': 7, 'username': 'reader'}
          : _subject;
      await probe.client.me();
      await probe.client.me();
      await probe.client.subject(15);
      await probe.client.subject(15);
      final tokens = probe.calls.map((r) => r.cancelToken!).toSet();
      expect(tokens, hasLength(4));
      probe.client.bind(null, '');
      expect(tokens.where((token) => token.isCancelled), isEmpty);
    },
  );
}
