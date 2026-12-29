import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/data/anilist/anilist_link.dart';
import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/state/anilist_session.dart';
import 'package:shiori/state/app_controller.dart';

import 'support/anilist_fixture.dart';
import 'support/credential_fixture.dart';

const _person = {
  'id': 281250,
  'name': {
    'full': 'Miyu Suzuki',
    'native': '鈴木みゆ',
    'alternativeSpoiler': ['secret'],
  },
  'image': {'large': 'portrait'},
};
const _edge = {
  'role': 'MAIN',
  'node': _person,
  'voiceActors': [
    null,
    {'id': 0},
    {
      'id': 126963,
      'languageV2': 'Japanese',
      'name': {'full': 'Sayumi Suzushiro'},
    },
    {
      'id': 987,
      'languageV2': 'English',
      'name': {'native': 'Another actor'},
    },
  ],
};
const _cast = {
  'pageInfo': {'hasNextPage': true},
  'edges': [
    null,
    {'node': null},
    {'node': {}},
    _edge,
  ],
};
const _record = {
  'id': 101,
  'mediaId': 17,
  'private': true,
  'progress': 3,
  'status': 'REPEATING',
  'score': 8.3,
};
const _ref = AniListRef(
  kind: AniListKind.character,
  id: 281250,
  name: 'Miyu',
  favourites: 500,
);

void main() {
  setUp(mockCredentials);
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'In-flight reads join only for matching fields, variables and credentials',
    () async {
      final f = AniListFixture();
      f.respond = (_, vars) => {
        'Media': {'id': vars['id']},
      };
      final results = await Future.wait([
        f.client.fetchMedia(id: 4),
        f.client.fetchMedia(id: 4),
        f.client.fetchMedia(id: 4, token: 'one'),
        f.client.fetchMedia(id: 4, token: 'two'),
        f.client.fetchMedia(id: 5),
        f.client.fetchMedia(id: 4, includeRichDetails: true),
      ]);
      expect(f.calls.length, 5);
      expect(results.map((m) => m?.id), [4, 4, 4, 4, 5, 4]);
      await f.client.fetchMedia(id: 4);
      expect(f.calls.length, 6);
      f.error = 'Temporary failure';
      await expectLater(f.client.fetchMedia(id: 4), throwsStateError);
      f.error = null;
      expect((await f.client.fetchMedia(id: 4))?.id, 4);
      f.respond = (_, _) => {
        'Page': {'notifications': []},
      };
      await Future.wait([
        f.client.markNotificationsRead('one'),
        f.client.markNotificationsRead('one'),
      ]);
      expect(f.calls.length, 10);
    },
  );

  test(
    'Signing out during login cancels the old result and public readers cannot write',
    () async {
      SharedPreferences.setMockInitialValues({});
      final f = AniListFixture();
      final delayed = Completer<AniListJson>();
      f.respond = (q, _) => q.contains('Viewer')
          ? delayed.future
          : {
              'User': {'id': 7, 'name': 'Reader'},
            };
      final controller = AppController(anilist: f.client);
      addTearDown(controller.dispose);
      await controller.bootstrap(fetchRemote: false);
      final signIn = controller.connectAniListWithToken('old');
      await controller.disconnectAniList();
      await controller.bindPublicAniListUser('Reader');
      delayed.complete({
        'Viewer': {'id': 5, 'name': 'Old'},
      });
      await expectLater(signIn, throwsStateError);
      expect(controller.anilistUser!.name, 'Reader');
      expect(controller.isAniListAuthenticated, isFalse);
      expect(controller.store.loadAniListToken(), '');
      expect(
        await controller.syncAniListProgress(mediaId: 1, episodeNumber: 3),
        isNull,
      );
      expect(await controller.postAniListActivity('test'), isNull);
      expect(f.calls.length, 2);
    },
  );

  test('Disabled or unavailable favourites do not trigger a write', () async {
    final f = AniListFixture();
    final session = AniListSession(f.client);
    addTearDown(session.dispose);
    const blocked = AniListRef(
      kind: AniListKind.anime,
      id: 3,
      name: 'Work',
      favouriteBlocked: true,
    );
    await expectLater(
      session.toggleFavourite('token', blocked),
      throwsStateError,
    );
    expect(session.isBusy(blocked.key), isFalse);
    expect(f.calls, isEmpty);
  });

  test(
    'AniList and Shiori links route only to supported records and search',
    () {
      for (final prefix in [
        'https://anilist.co',
        'https://www.anilist.co',
        'shiori://anilist',
      ]) {
        final link = AniListLink.parse(
          '$prefix/anime/210031/Title/characters/?x=y#ref',
        )!;
        expect(
          (link.page, link.id, link.section),
          ('anime', 210031, 'characters'),
        );
        expect(AniListLink.parse('$prefix/character/281250/')!.id, 281250);
        expect(AniListLink.parse('$prefix/staff/126963/name')!.page, 'staff');
        expect(AniListLink.parse('$prefix/forum/thread/82/3')!.id, 82);
        expect(
          AniListLink.parse('$prefix/user/Someone/favorites')!.name,
          'Someone',
        );
      }
      final search = AniListLink.parse(
        '/search/characters?search=Suzuki%20Miyu',
        relative: true,
      )!;
      expect(search.name, 'character');
      expect(search.query['search'], 'Suzuki Miyu');
      for (final bad in [
        'https://anilist.co.example/anime/1',
        'https://evil@anilist.co/anime/1',
        'https://anilist.co/api/v2/oauth/pin',
        'shiori://anilist/staff/-1',
        '/manga/33',
        'https://anilist.co/character/0',
        'https://anilist.co/character/9999999999',
        'https://anilist.co/user/a%2Fb',
        'javascript:alert(1)',
        'https://anilist.co/user/%ff',
      ]) {
        expect(AniListLink.parse(bad), isNull, reason: bad);
      }
    },
  );

  test(
    'Media keeps stable actor IDs, separates manga, studios and spoiler tags',
    () async {
      final f = AniListFixture()
        ..respond = (_, _) => {
          'Media': {
            'id': 210031,
            'type': 'ANIME',
            'title': {'native': '正反対な君と僕'},
            'characters': _cast,
            'tags': [
              {'name': 'School'},
              {'name': 'Hidden', 'isMediaSpoiler': true},
              {'name': 'Explicit', 'isAdult': true},
            ],
            'studios': {
              'edges': [
                {
                  'isMain': true,
                  'node': {'id': 6213, 'name': 'Lapin Track'},
                },
                {
                  'isMain': false,
                  'node': {'id': 123, 'name': 'Producer'},
                },
              ],
            },
            'relations': {
              'edges': [
                {
                  'relationType': 'ADAPTATION',
                  'node': {
                    'id': 2,
                    'type': 'MANGA',
                    'title': {'romaji': 'Source'},
                  },
                },
                {
                  'node': {
                    'id': 3,
                    'isAdult': true,
                    'title': {'romaji': 'Filtered'},
                  },
                },
              ],
            },
          },
        };
      final m = (await f.client.fetchMedia(
        id: 210031,
        malId: 20,
        search: 'other',
        includeRichDetails: true,
      ))!;
      expect(f.variables, {'id': 210031});
      expect(f.query, contains('voiceActors(language:JAPANESE'));
      expect(f.calls.single.headers.containsKey('Authorization'), isFalse);
      expect(m.characters.single.character.id, 281250);
      expect(m.characters.single.voiceActors.map((a) => a.id), [126963, 987]);
      expect(m.characters.single.vaName, 'Sayumi Suzushiro');
      expect(m.details.hasMoreCharacters, isTrue);
      expect(m.tags, ['School']);
      expect(m.details.tags.last.spoiler, isTrue);
      expect(m.studios, ['Lapin Track']);
      expect(m.details.companies.map((e) => e.id), [6213, 123]);
      expect(m.relations.single.ref.siteUrl, 'https://anilist.co/manga/2');
      expect(m.bestTitle, '正反対な君と僕');
      await f.client.fetchMedia(malId: 20, token: ' fixture ');
      expect(f.variables, {'idMal': 20, 'type': 'ANIME'});
      expect(f.calls.last.headers['Authorization'], 'Bearer fixture');
      expect(f.query, contains('mediaListEntry'));
      await f.client.fetchMedia(search: '  Test  ');
      expect(f.variables, {'search': 'Test', 'type': 'ANIME'});
      expect(f.calls.last.headers.containsKey('Authorization'), isFalse);
    },
  );

  test(
    'Cast pagination sends the selected role and language and handles partial nodes',
    () async {
      final f = AniListFixture()
        ..respond = (_, _) => {
          'Media': {'characters': _cast},
        };
      final page = await f.client.fetchCast(
        mediaId: 1,
        role: 'MAIN',
        language: 'ENGLISH',
        page: 3,
      );
      expect(page.hasNext, isTrue);
      expect(page.items.single.nativeName, '鈴木みゆ');
      expect(f.variables, {
        'id': 1,
        'role': 'MAIN',
        'language': 'ENGLISH',
        'page': 3,
      });
      final all = await f.client.fetchCast(mediaId: 1, language: null);
      expect(f.variables, {'id': 1, 'page': 1});
      expect(all.items.single.voiceActors.last.name, 'Another actor');
      f.respond = (_, _) => {
        'profile': {
          ..._person,
          'dateOfBirth': {'month': 3, 'day': 30},
          'gender': 'Female',
        },
      };
      final profile = await f.client.fetchProfile(
        kind: AniListKind.character,
        id: 281250,
      );
      expect(profile.facts, {'生日': '3 月 30 日', '性别': '女'});
      expect(profile.spoilerAliases, ['secret']);
      expect(profile.aliases, isEmpty);
    },
  );

  test(
    'Manga uses chapters, month-independent year filtering and deduplicated list IDs',
    () async {
      final f = AniListFixture();
      const entry = {
        'id': 11,
        'mediaId': 7,
        'media': {
          'chapters': 21,
          'title': {'english': 'Comic'},
        },
      };
      f.respond = (_, _) => {
        'MediaListCollection': {
          'lists': [
            {
              'entries': [
                entry,
                {'id': 22, 'mediaId': 8, 'media': null},
              ],
            },
            {
              'entries': [entry],
            },
          ],
        },
      };
      final list = await f.client.fetchUserAnimeList(
        userId: 33,
        kind: AniListKind.manga,
      );
      expect(list.single.totalEpisodes, 21);
      expect(list.single.siteUrl, 'https://anilist.co/manga/7');
      expect(f.variables['type'], 'MANGA');
      await f.client.browseMedia(kind: AniListKind.manga, seasonYear: 2025);
      expect(f.variables['year'], '2025%');
      expect(f.variables, isNot(contains('seasonYear')));
    },
  );

  test(
    'Missing media is optional, authentication errors and rate limits are actionable',
    () async {
      final f = AniListFixture()..status = 404;
      expect(await f.client.fetchMedia(id: 4), isNull);
      f.status = 401;
      await expectLater(
        f.client.fetchViewer('x'),
        throwsA(predicate((e) => e.toString().contains('授权已失效'))),
      );
      f.status = 429;
      await expectLater(
        f.client.fetchViewer('x'),
        throwsA(predicate((e) => e.toString().contains('31 秒'))),
      );
      await expectLater(f.client.fetchMedia(id: 4), throwsStateError);
      expect(f.calls, hasLength(3));
    },
  );

  test(
    'A duplicate tap makes one request and late responses cannot cross accounts',
    () async {
      final response = Completer<AniListJson>();
      final f = AniListFixture()..respond = (_, _) => response.future;
      final session = AniListSession(f.client);
      addTearDown(session.dispose);
      final pending = session.toggleFavourite('fixture', _ref);
      expect(session.isBusy(_ref.key), isTrue);
      await session.toggleFavourite('fixture', _ref);
      session.reset();
      response.complete({
        'ToggleFavourite': {'__typename': 'Favourites'},
      });
      await pending;
      expect(f.calls, hasLength(1));
      expect(session.favourite(_ref), (selected: false, count: 500));
      expect(session.favouritesRevision, 0);
      expect(session.isBusy(_ref.key), isFalse);
    },
  );

  test(
    'Favourites are keyed by type and independent of the first page of favourites',
    () async {
      final f = AniListFixture()
        ..respond = (query, _) => query.contains('FavouriteState')
            ? {
                'target': {
                  '__typename': 'Character',
                  'id': _ref.id,
                  'isFavourite': true,
                  'isFavouriteBlocked': false,
                  'favourites': 512,
                },
              }
            : {
                'ToggleFavourite': {'__typename': 'Favourites'},
              };
      final session = AniListSession(f.client);
      addTearDown(session.dispose);
      await session.toggleFavourite('fixture', _ref);
      expect(f.query, contains('ToggleFavourite(characterId:'));
      expect(session.favourite(_ref), (selected: true, count: 501));
      const staff = AniListRef(
        id: 281250,
        name: 'Another',
        kind: AniListKind.staff,
      );
      expect(session.favourite(staff).selected, isFalse);
      f.error = 'Forbidden';
      await expectLater(
        session.toggleFavourite('fixture', _ref),
        throwsStateError,
      );
      expect(session.favourite(_ref), (selected: true, count: 501));
      expect(session.isBusy(_ref.key), isFalse);
      f.error = null;
      await session.toggleFavourite('fixture', _ref);
      expect(f.query, contains('ToggleFavourite(characterId:'));
      expect(session.favourite(_ref), (selected: false, count: 511));
      await expectLater(
        f.client.toggleFavourite(token: ' ', kind: staff.kind, id: staff.id),
        throwsStateError,
      );
      expect(f.calls, hasLength(4));
    },
  );

  test(
    'Thread and activity reactions use server counts and never share the same ID space',
    () async {
      final f = AniListFixture()
        ..respond = (_, _) => {
          'ToggleLikeV2': {'likeCount': 33, 'isLiked': true},
        };
      final session = AniListSession(f.client);
      addTearDown(session.dispose);
      for (final type in ['text', 'reply', 'thread', 'comment']) {
        final item = AniListActivityItem(
          id: 42,
          kind: type,
          summary: 'fixture',
        );
        expect(session.reaction(item).isLiked, isFalse);
        await session.toggleLike('fixture', item);
        expect(f.variables['type'], item.likeType.apiValue);
        expect(session.reaction(item), (isLiked: true, likeCount: 33));
      }
    },
  );

  test('A lost like receipt is checked only on an explicit retry', () async {
    final f = AniListFixture();
    final session = AniListSession(f.client);
    addTearDown(session.dispose);
    for (final (kind, field) in const [
      ('text', 'Activity'),
      ('reply', 'ActivityReply'),
      ('thread', 'Thread'),
      ('comment', 'ThreadComment'),
    ]) {
      final liked = kind == 'reply' || kind == 'comment';
      final post = AniListActivityItem(
        id: 42,
        kind: kind,
        summary: '',
        isLiked: liked,
      );
      final target = {'id': 42, 'isLiked': !liked, 'likeCount': 19};
      int writes = 0;
      int checks = 0;
      f.respond = (q, vars) {
        if (q.contains('ToggleLikeV2')) {
          writes++;
          return {'ToggleLikeV2': null};
        }
        checks++;
        expect(q, contains('$field(id:'));
        expect(vars, {'id': 42});
        return {
          field: kind == 'comment'
              ? [
                  {
                    'id': 7,
                    'threadId': 12,
                    'isLiked': liked,
                    'likeCount': 0,
                    'childComments': [
                      {...target, 'threadId': 12},
                    ],
                  },
                ]
              : target,
        };
      };
      await expectLater(session.toggleLike('fixture', post), throwsStateError);
      expect((writes, checks), (1, 0));
      await session.toggleLike('fixture', post);
      expect((writes, checks), (1, 1));
      expect(session.reaction(post), (isLiked: !liked, likeCount: 19));
    }
  });

  test('An ambiguous thread comment cannot authorize a new toggle', () async {
    const post = AniListActivityItem(id: 7, kind: 'comment', summary: '');
    const row = {'id': 7, 'threadId': 2, 'isLiked': false, 'likeCount': 4};
    final f = AniListFixture();
    final session = AniListSession(f.client);
    addTearDown(session.dispose);
    Future<void> tap() => session.toggleLike('fixture', post);
    int writes = 0;
    Object? rows;
    f.respond = (query, _) {
      if (query.contains('ToggleLikeV2')) {
        writes++;
        return {
          'ToggleLikeV2': writes == 1
              ? null
              : {'id': 7, 'isLiked': true, 'likeCount': 5},
        };
      }
      return {'ThreadComment': rows};
    };
    await expectLater(tap(), throwsStateError);
    for (rows in [
      null,
      [
        {...row, 'id': 8, 'childComments': 'unavailable'},
      ],
      [
        {...row, 'isLiked': null},
      ],
      [
        {...row, 'likeCount': -1},
      ],
      [row, row],
    ]) {
      await expectLater(tap(), throwsStateError);
      expect(writes, 1);
    }
    rows = [row];
    await tap();
    expect(writes, 2);
    expect(session.reaction(post), (isLiked: true, likeCount: 5));
  });

  test('A pending like check stops at an account change', () async {
    const post = AniListActivityItem(id: 7, kind: 'text', summary: '');
    final check = Completer<AniListJson>();
    final started = Completer<void>();
    final f = AniListFixture();
    final session = AniListSession(f.client);
    addTearDown(session.dispose);
    f.respond = (_, _) {
      if (f.calls.length == 1) return {'ToggleLikeV2': null};
      started.complete();
      return check.future;
    };
    await expectLater(session.toggleLike('first', post), throwsStateError);
    final retry = session.toggleLike('first', post);
    await started.future;
    await session.toggleLike('first', post);
    session.reset();
    check.complete({
      'Activity': {'id': 7, 'isLiked': false, 'likeCount': 7},
    });
    await retry;
    expect(f.calls, hasLength(2));
    f.respond = (_, _) => {
      'ToggleLikeV2': {'id': 7, 'isLiked': true, 'likeCount': 8},
    };
    await session.toggleLike('second', post);
    expect(f.calls, hasLength(3));
    expect(f.query, contains('ToggleLikeV2'));
  });

  test(
    'A stale fetch never undoes a like and a newer web edit reaches all routes',
    () async {
      final f = AniListFixture()
        ..respond = (q, _) => q.contains('ToggleFavourite')
            ? {
                'ToggleFavourite': {'__typename': 'Favourites'},
              }
            : {
                'ToggleLikeV2': {'isLiked': true, 'likeCount': 7},
              };
      final session = AniListSession(f.client);
      addTearDown(session.dispose);
      final stale = Completer<AniListProfile>();
      final pending = session.refreshFrom(stale.future);
      await session.toggleFavourite('auth', _ref);
      stale.complete(const AniListProfile(ref: _ref));
      await pending;
      expect(session.favourite(_ref), (selected: true, count: 501));
      await session.refreshFrom(Future.value(const AniListProfile(ref: _ref)));
      expect(session.favourite(_ref), (selected: false, count: 500));

      const reply = AniListActivityItem(
        id: 6,
        kind: 'comment',
        summary: 'text',
        likeCount: 6,
      );
      await session.toggleLike('auth', reply);
      expect(session.reaction(reply).isLiked, isTrue);
      await session.refreshFrom(
        Future.value(
          const AniListPage([
            AniListActivityItem(
              id: 4,
              kind: 'comment',
              summary: 'parent',
              children: [reply],
            ),
          ]),
        ),
      );
      expect(session.reaction(reply), (isLiked: false, likeCount: 6));
    },
  );

  test(
    'A re-added private entry wins over the deleted entry and automatic updates serialize',
    () async {
      SharedPreferences.setMockInitialValues({});
      final f = AniListFixture();
      final writes = <AniListJson>[];
      final save = Completer<AniListJson>();
      final started = Completer<void>();
      final readded = {..._record, 'id': 102, 'progress': 10};
      f.respond = (q, vars) {
        if (q.contains('Viewer')) {
          return {
            'Viewer': {'id': 1, 'name': 'A'},
          };
        }
        if (q.contains('DeleteMediaListEntry')) {
          return {
            'DeleteMediaListEntry': {'deleted': true},
          };
        }
        if (q.contains('SaveMediaListEntry')) {
          writes.add(vars);
          if (!started.isCompleted) started.complete();
          return save.future;
        }
        return {
          'Media': {'id': 17, 'episodes': 16, 'mediaListEntry': readded},
        };
      };
      final controller = AppController(anilist: f.client);
      addTearDown(controller.dispose);
      await controller.bootstrap(fetchRemote: false);
      await controller.connectAniListWithToken('token');
      await controller.deleteAniListEntry(
        AniListMediaListEntry.fromGraphQl(_record),
      );
      const row = AniListListItem(
        entryId: 102,
        mediaId: 17,
        status: AniListMediaStatus.current,
        progress: 10,
        title: 'New',
        isPrivate: true,
      );
      expect(controller.aniListSession.listItem(row), same(row));
      Future<AniListMediaListEntry?> sync(int episode) =>
          controller.syncAniListProgress(
            mediaId: 17,
            episodeNumber: episode,
            automatic: true,
          );
      expect((await sync(2))!.progress, 10);
      expect(writes, isEmpty);
      final forward = sync(14);
      await started.future;
      final behind = sync(12);
      await Future<void>.delayed(Duration.zero);
      expect(writes, hasLength(1));
      expect(writes.single['private'], true);
      save.complete({
        'SaveMediaListEntry': {...readded, 'progress': 14},
      });
      expect((await forward)!.progress, 14);
      expect((await behind)!.progress, 14);
      expect(writes, hasLength(1));
      await controller.setAniListAutoSync(false);
      expect(await sync(15), isNull);
      expect(writes, hasLength(1));
    },
  );

  test('A request after a mutation cannot join an older response', () async {
    final f = AniListFixture();
    final stale = Completer<AniListJson>();
    var reads = 0;
    f.respond = (query, vars) {
      if (query.contains('ToggleFavourite')) {
        return {
          'ToggleFavourite': {'__typename': 'Favourites'},
        };
      }
      if (++reads == 1) return stale.future;
      return {
        'Media': {'id': 7, 'isFavourite': true},
      };
    };
    final old = f.client.fetchMedia(id: 7, token: 't');
    await f.client.toggleFavourite(token: 't', kind: AniListKind.anime, id: 7);
    final fresh = f.client.fetchMedia(id: 7, token: 't');
    stale.complete({
      'Media': {'id': 7, 'isFavourite': false},
    });
    expect((await old)!.ref.isFavourite, isFalse);
    expect((await fresh)!.ref.isFavourite, isTrue);
    expect(reads, 2);
  });

  test(
    'Notification links preserve the target comment and reviewed submission',
    () async {
      final api = AniListFixture()
        ..respond = (_, _) => {
          'Page': {
            'notifications': [
              {
                'id': 8,
                'type': 'THREAD_COMMENT_REPLY',
                'thread': {'id': 88020},
                'commentId': 3106987,
              },
              {
                'id': 9,
                'type': 'CHARACTER_SUBMISSION_UPDATE',
                'character': _person,
                'notes': 'ok',
                'status': 'ACCEPTED',
              },
            ],
          },
        };
      final list = (await api.client.fetchNotifications(token: 'test')).items;
      expect(api.query, contains('commentId'));
      expect(list.first.destination, '/forum/thread/88020/comment/3106987');
      final target = AniListLink.parse(
        list.first.destination!,
        relative: true,
      )!;
      expect((target.id, target.commentId), (88020, 3106987));
      final slugged = AniListLink.parse(
        'https://anilist.co/forum/thread/88020/episode-discussion/comment/3106987',
      )!;
      expect((slugged.id, slugged.commentId), (88020, 3106987));
      final anchored = AniListLink.parse(
        'https://anilist.co/forum/thread/88020#comment-3106987',
      )!;
      expect((anchored.id, anchored.commentId), (88020, 3106987));
      expect(
        AniListLink.fromText('推荐 https://anilist.co/anime/154587/Frieren/')?.id,
        154587,
      );
      expect(
        AniListLink.parse('https://anilist.co/forum/thread/123/comment/0'),
        isNull,
      );
      expect(list.last.destination, 'https://anilist.co/character/281250');
      expect(list.last.text, contains('已通过'));
      expect(list.last.detail, 'ok');
    },
  );

  test(
    'Tracking uses scoreRaw, preserves privacy and never rewinds or completes an airing series early',
    () async {
      SharedPreferences.setMockInitialValues({});
      final f = AniListFixture();
      final writes = <AniListJson>[];
      f.respond = (query, vars) {
        if (query.contains('Viewer')) {
          return {
            'Viewer': {'id': 1, 'name': 'tester'},
          };
        }
        if (query.contains('DeleteMediaListEntry')) {
          return {
            'DeleteMediaListEntry': {'deleted': true},
          };
        }
        if (query.contains('SaveMediaListEntry')) {
          writes.add(vars);
          return {
            'SaveMediaListEntry': {
              ..._record,
              ...vars,
              'id': 101,
              'score': 8.3,
            },
          };
        }
        return {
          'Media': {'id': 17, 'episodes': null, 'mediaListEntry': _record},
        };
      };
      final controller = AppController(anilist: f.client);
      addTearDown(controller.dispose);
      await controller.bootstrap(fetchRemote: false);
      expect(
        await controller.syncAniListProgress(mediaId: 17, episodeNumber: 3),
        isNull,
      );
      await controller.connectAniListWithToken('fixture');
      await controller.syncAniListProgress(
        mediaId: 17,
        episodeNumber: 2,
        totalEpisodes: 2,
        automatic: true,
      );
      expect(writes, isEmpty);
      await controller.syncAniListProgress(
        mediaId: 17,
        episodeNumber: 4,
        totalEpisodes: 4,
        automatic: true,
      );
      expect(writes.single, {
        'entryId': 101,
        'status': 'REPEATING',
        'private': true,
        'progress': 4,
      });
      final saved = await controller.syncAniListProgress(
        mediaId: 17,
        episodeNumber: 13,
        totalEpisodes: 12,
        score: 8.3,
        notes: 'memo',
        repeat: 1,
        isPrivate: true,
      );
      expect(writes.last, {
        'id': 17,
        'status': 'COMPLETED',
        'progress': 12,
        'score': 83,
        'private': true,
        'notes': 'memo',
        'repeat': 1,
      });
      expect(saved!.score, 8.3);
      final media = AniListMediaInfo.fromGraphQl({
        'id': 17,
        'mediaListEntry': _record,
      });
      expect(controller.aniListSession.entry(media)!.progress, 12);
      await controller.deleteAniListEntry(saved);
      expect(f.variables, {'id': 101});
      expect(controller.aniListSession.entry(media), isNull);
    },
  );
}
