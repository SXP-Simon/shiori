import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/data/anilist/anilist_link.dart';
import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/data/title_index.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/state/anilist_session.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/anilist/library.dart';
import 'package:shiori/ui/anilist/navigation.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'support/anilist_fixture.dart';
import 'support/credential_fixture.dart';

const _reader = {'id': 42, 'name': 'Reader'};

AniListJson _entry(
  int id,
  String title, {
  int updated = 1,
  String status = 'CURRENT',
  int progress = 3,
  bool adult = false,
  Map<String, String> titles = const {},
}) => {
  'id': id + 100,
  'mediaId': id,
  'status': status,
  'progress': progress,
  'updatedAt': updated,
  'media': {
    'title': {'english': title, ...titles},
    'isAdult': adult,
    'episodes': 12,
    'chapters': 23,
  },
};

AniListJson _collection(List<Object?> entries, {bool more = false}) => {
  'MediaListCollection': {
    'hasNextChunk': more,
    'lists': [
      {'entries': entries},
    ],
  },
};

AniListJson _editorMedia(AniListJson entry) => {
  'id': 5,
  'type': 'ANIME',
  'isAdult': false,
  'episodes': 12,
  'title': {'english': 'Sky'},
  'mediaListEntry': entry,
};

Future<AppController> _boot(
  WidgetTester tester,
  AniListFixture api, {
  bool login = false,
  TitleIndex? titleIndex,
  Size size = const Size(800, 1000),
}) async {
  SharedPreferences.setMockInitialValues({'shiori_app_language_v1': 'zh'});
  final controller = AppController(anilist: api.client, titleIndex: titleIndex);
  addTearDown(controller.dispose);
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.runAsync(() async {
    await controller.bootstrap(fetchRemote: false);
    if (login) await controller.connectAniListWithToken('first');
  });
  return controller;
}

Widget _app(Widget home) => MaterialApp(
  locale: AppLanguage.zh.locale,
  supportedLocales: AppLanguage.supportedLocales,
  localizationsDelegates: AppLanguage.localizationsDelegates,
  theme: buildNouveauTheme(BotanicalPalette.celadon, Brightness.light),
  home: home,
);

Widget _profile(AppController controller, String path) => _app(
  aniListLinkPage(
    controller,
    AniListLink.parse('https://anilist.co/user/$path')!,
  ),
);

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _reconnect(WidgetTester tester, AppController controller) async {
  final login = controller.connectAniListWithToken('second');
  await tester.pumpAndSettle();
  await login;
}

void main() {
  setUp(mockCredentials);

  for (final (episodes, stamp, requests) in [
    (12, 12, 1),
    (13, 12, 2),
    (12, 9, 2),
    (12, 0, 2),
  ]) {
    testWidgets(
      'Anime +1 validates the receipt ($episodes episodes, updated $stamp)',
      (t) async {
        final api = AniListFixture();
        final row = {..._entry(5, 'Sky', updated: 10), 'private': true};
        var reads = 0, checks = 0, writes = 0;
        api.respond = (query, vars) {
          if (query.contains('Viewer')) return {'Viewer': _reader};
          if (query.contains('ProgressTarget')) {
            checks++;
            return {
              'Media': {
                'id': 5,
                'type': 'ANIME',
                'episodes': episodes,
                'mediaListEntry': row,
              },
            };
          }
          if (query.contains('SaveMediaListEntry')) {
            writes++;
            expect(vars['private'], isTrue);
            return {
              'SaveMediaListEntry': {...row, 'progress': 4, 'updatedAt': stamp},
            };
          }
          reads++;
          return _collection([
            writes == 0 ? row : {...row, 'progress': 4, 'updatedAt': 14},
          ]);
        };
        final controller = await _boot(t, api, login: true);
        await t.pumpWidget(
          _app(
            Scaffold(body: AniListLibrary(controller: controller, userId: 42)),
          ),
        );
        await t.pumpAndSettle();
        await _tap(t, find.byTooltip('进度 +1'));
        expect((checks, writes, reads), (1, 1, requests));
        expect(find.textContaining('4 / 12'), findsOneWidget);
      },
    );
  }
  test(
    'All chunks share filters and credentials and merge custom lists by latest update',
    () async {
      final api = AniListFixture();
      final first = _entry(4, 'Earlier', updated: 2);
      api.respond = (_, vars) => switch (vars['chunk']) {
        1 => {
          'MediaListCollection': {
            'hasNextChunk': true,
            'lists': [
              null,
              {'entries': null},
              {
                'entries': [first, _entry(3, 'Third', updated: 7)],
              },
              {
                'isCustomList': true,
                'entries': [first, _entry(2, 'Custom only', updated: 7)],
              },
            ],
          },
        },
        2 => _collection([
          null,
          _entry(5, 'Filtered', adult: true),
          {...first, 'media': null},
          {...first, 'id': null, 'mediaId': 8},
        ], more: true),
        _ => _collection([
          {..._entry(4, 'Latest', updated: 10, progress: 9), 'private': true},
          _entry(8, 'Final'),
        ]),
      };
      final items = await api.client.fetchUserAnimeList(
        userId: 42,
        token: 'fixture',
        kind: AniListKind.manga,
        status: AniListMediaStatus.current,
      );
      expect(api.calls, hasLength(3));
      expect(api.query, contains(r'chunk:$chunk'));
      expect(api.query, contains('hasNextChunk'));
      expect(api.query, contains('perChunk:500'));
      for (final (i, call) in api.calls.indexed) {
        expect(call.data['variables'], {
          'chunk': i + 1,
          'user': 42,
          'type': 'MANGA',
          'status': 'CURRENT',
        });
        expect(call.headers['Authorization'], 'Bearer fixture');
      }
      expect(items.map((e) => e.title), [
        'Latest',
        'Custom only',
        'Third',
        'Final',
      ]);
      expect(items.first.isPrivate, isTrue);
      expect(items.first.progress, 9);
      expect(items.first.totalEpisodes, 23);
      expect(items.first.siteUrl, 'https://anilist.co/manga/4');
    },
  );

  test(
    'A failed continuation never masquerades as a complete collection',
    () async {
      final api = AniListFixture();
      var fail = true;
      api.respond = (_, vars) => vars['chunk'] == 1
          ? _collection([_entry(1, 'First')], more: true)
          : fail
          ? {'MediaListCollection': null}
          : _collection([_entry(2, 'Second')]);
      await expectLater(
        api.client.fetchUserAnimeList(userId: 42),
        throwsStateError,
      );
      fail = false;
      final items = await api.client.fetchUserAnimeList(userId: 42);
      expect(items.map((e) => e.mediaId), [1, 2]);
      expect(api.calls.map((c) => c.data['variables']['chunk']), [1, 2, 1, 2]);
      expect(
        api.calls.every((c) => !c.headers.containsKey('Authorization')),
        isTrue,
      );
    },
  );

  test(
    'A repeated continuation stops instead of requesting pages indefinitely',
    () async {
      final api = AniListFixture()
        ..respond = (_, vars) =>
            _collection([_entry(7, 'Stuck')], more: vars['chunk'] != 3);
      await expectLater(
        api.client.fetchUserAnimeList(userId: 42),
        throwsStateError,
      );
      expect(api.calls, hasLength(2));
    },
  );

  const aliases =
      '123\t5\t\t20260401\ttv\t\t\t\t蓝色信封\t青い封筒\tBlue Letter\t藍色信封\n'
      '124\t6\t\t20260401\ttv\t\t\t\t蓝色信封续篇\t続編\tSecond Letter\t藍色信封續篇';

  Widget library(AppController app, {int user = 42}) => _app(
    Scaffold(
      body: AniListLibrary(controller: app, userId: user),
    ),
  );

  Future<void> search(WidgetTester t, String query) async {
    await t.enterText(find.byType(TextField), query);
    await t.pumpAndSettle();
  }

  testWidgets('Search uses all AniList names even if the offline index fails', (
    t,
  ) async {
    const names = {
      'userPreferred': 'A Letter',
      'native': '青い封筒',
      'romaji': 'Aoi Fuutou',
    };
    final api = AniListFixture()
      ..respond = (query, vars) => query.contains('Viewer')
          ? {'Viewer': _reader}
          : _collection([
              _entry(5, 'Blue Letter', titles: names),
              _entry(8, 'Moon'),
            ]);
    var loads = 0;
    final app = await _boot(
      t,
      api,
      login: true,
      titleIndex: TitleIndex(
        load: () async {
          loads++;
          throw StateError('missing asset');
        },
      ),
    );
    await t.pumpWidget(library(app));
    await t.pumpAndSettle();
    for (final query in ['a letter', '  BLUE letter  ', 'aOi']) {
      await search(t, query);
      expect(find.text('A Letter'), findsOneWidget);
      expect(find.text('Moon'), findsNothing);
    }
    expect(loads, 0);
    await search(t, '青い');
    expect(loads, 1);
    expect(find.text('A Letter'), findsOneWidget);
    expect(api.calls, hasLength(2));
    app.aniListSession.recordEntry(
      5,
      AniListMediaListEntry.fromGraphQl(_entry(5, '', progress: 4, updated: 2)),
      app.aniListSession.epoch,
    );
    await t.pump();
    await t.pumpAndSettle();
    expect(find.textContaining('4 / 12 集'), findsOneWidget);
    expect(find.text('A Letter'), findsOneWidget);
    await search(t, '缺失');
    expect(find.text('没有匹配的作品'), findsOneWidget);
    expect(loads, 1);
  });

  testWidgets('Only anime matches the bundled aliases for its AniList ID', (
    t,
  ) async {
    var loads = 0;
    final api = AniListFixture()
      ..respond = (query, vars) => vars['type'] == 'ANIME'
          ? _collection([
              _entry(5, 'Letter'),
              _entry(6, 'Filtered', adult: true),
              _entry(7, 'Moon'),
            ])
          : _collection([
              _entry(5, 'Comic', titles: {'native': '月の手紙'}),
            ]);
    final app = await _boot(
      t,
      api,
      titleIndex: TitleIndex(
        load: () async {
          loads++;
          return aliases;
        },
      ),
    );
    await t.pumpWidget(library(app));
    await t.pumpAndSettle();
    expect(loads, 0);
    for (final query in ['蓝色 信封', '藍色信封']) {
      await search(t, query);
      expect(find.text('Letter'), findsOneWidget);
      expect(find.text('全部 · 1'), findsOneWidget);
      expect(find.text('Filtered'), findsNothing);
    }
    expect(loads, 1);
    expect(api.calls, hasLength(1));
    await _tap(t, find.text('漫画'));
    await search(t, '蓝色信封');
    expect(find.text('没有匹配的作品'), findsOneWidget);
    await search(t, '月の手紙');
    expect(find.text('Comic'), findsOneWidget);
    expect(api.calls, hasLength(2));
  });

  testWidgets('Mixed Han aliases keep seasons and remakes selectable', (
    t,
  ) async {
    final index = TitleIndex(
      load: () async =>
          '101\t5\t\t20260401\ttv\t\t\t\t药屋手记\t\tNotes\t藥師·日記\n'
          '102\t6\t\t20260401\ttv\t\t\t\t药屋手记 第二季\t\t\t藥師日記 第二季\n'
          '103\t7\t\t20260401\ttv\t\t\t\t药师日记 新作',
    );
    final api = AniListFixture()
      ..respond = (_, _) => _collection([
        _entry(5, 'Diary'),
        _entry(6, 'Season two'),
        _entry(7, 'Remake'),
        _entry(8, 'Other'),
      ]);
    final app = await _boot(t, api, titleIndex: index);
    await t.pumpWidget(library(app));
    await t.pumpAndSettle();
    for (final query in ['药师 日记', '藥師日記']) {
      await search(t, query);
      expect(find.text('全部 · 3'), findsOneWidget);
      expect(find.text('Diary'), findsOneWidget);
      expect(find.text('Season two'), findsOneWidget);
      expect(find.text('Remake'), findsOneWidget);
      expect(find.text('Other'), findsNothing);
    }
    await search(t, '药师日记 第二季');
    expect(find.text('全部 · 1'), findsOneWidget);
    expect(find.text('Season two'), findsOneWidget);
    await search(t, '师');
    expect(find.text('全部 · 1'), findsOneWidget);
    expect(find.text('Remake'), findsOneWidget);
    expect(api.calls, hasLength(1));
    // Shared catalog lookups and automatic cross-references remain strict.
    expect(await index.searchRows('药师日记 第二季'), isEmpty);
  });

  test('Two Han characters only add whole aliases when folded', () async {
    final index = TitleIndex(
      load: () async =>
          '101\t5\t\t20260401\ttv\t\t\t\tDragon\t\t\t龍族\n'
          '102\t6\t\t20260401\ttv\t\t\t\t龙之信条\t\t\t龍族教義\n'
          '103\t7\t\t20260401\ttv\t\t\t\t龙族 第二季',
    );
    await index.prepare();
    final simplified = index.aniListTitleMatcher('龙族')!;
    expect(simplified(5), isTrue);
    expect(simplified(6), isFalse);
    expect(simplified(7), isTrue); // Original substring match.
    final traditional = index.aniListTitleMatcher('龍族')!;
    expect(traditional(6), isTrue);
    expect(traditional(7), isFalse);
  });

  testWidgets(
    'A delayed title index respects the current profile, query and media kind',
    (t) async {
      final index = Completer<String>();
      final api = AniListFixture()
        ..respond = (query, vars) => _collection([
          _entry(5, 'Letter ${vars['user']}'),
          _entry(7, 'Moon ${vars['user']}'),
        ]);
      final app = await _boot(
        t,
        api,
        titleIndex: TitleIndex(load: () => index.future),
      );
      await t.pumpWidget(library(app));
      await t.pumpAndSettle();
      await search(t, '蓝色信封');
      expect(find.text('正在搜索本地译名…'), findsOneWidget);
      expect(find.text('没有匹配的作品'), findsNothing);
      await search(t, 'Moon');
      expect(find.text('Moon 42'), findsOneWidget);
      await search(t, '蓝色信封');
      await t.pumpWidget(library(app, user: 43));
      await t.pumpAndSettle();
      await _tap(t, find.text('漫画'));
      await search(t, 'Moon');
      index.complete(aliases);
      await t.pumpAndSettle();
      expect(find.text('Moon 43'), findsOneWidget);
      expect(find.text('Letter 43'), findsNothing);
      expect(find.text('Letter 42'), findsNothing);
      await _tap(t, find.text('动画'));
      await search(t, '蓝色信封');
      expect(find.text('Letter 43'), findsOneWidget);
      expect(api.calls, hasLength(4));
    },
  );

  testWidgets(
    'Manga links search every chunk, share the current list and retain the selected kind',
    (tester) async {
      final api = AniListFixture();
      api.respond = (query, vars) {
        if (query.contains('User(')) return {'User': _reader};
        if (vars['type'] == 'ANIME') return _collection([_entry(7, 'Show')]);
        return vars['chunk'] == 1
            ? _collection([_entry(2, 'Moon')], more: true)
            : _collection([_entry(3, 'Sky', status: 'PLANNING', progress: 4)]);
      };
      final controller = await _boot(tester, api);
      await tester.pumpWidget(_profile(controller, 'Reader/mangalist'));
      await tester.pumpAndSettle();
      expect(api.calls.first.data['variables'], {'name': 'Reader'});
      expect(api.variables['user'], 42);
      expect(api.variables['type'], 'MANGA');
      expect(find.textContaining('3 / 23 话'), findsOneWidget);
      expect(find.byTooltip('进度 +1'), findsNothing);
      await _tap(tester, find.text('最近更新'));
      await _tap(tester, find.text('按已读话数'));
      expect(
        tester.getTopLeft(find.text('Sky')).dy,
        lessThan(tester.getTopLeft(find.text('Moon')).dy),
      );
      await tester.enterText(find.byType(TextField), ' sKy ');
      await tester.pumpAndSettle();
      expect(find.text('全部 · 1'), findsOneWidget);
      expect(find.text('Moon'), findsNothing);
      await _tap(tester, find.text('想读 · 1'));
      await _tap(tester, find.byTooltip('清除'));
      expect(find.text('全部 · 2'), findsOneWidget);
      expect(find.text('Sky'), findsOneWidget);
      expect(find.text('Moon'), findsNothing);
      expect(api.calls.length, 3);
      await _tap(tester, find.byTooltip('分享主页'));
      final copyLink = find.widgetWithText(PrismListRow, '复制链接');
      expect(
        tester.widget<PrismListRow>(copyLink).subtitle,
        'https://anilist.co/user/Reader/mangalist',
      );
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await _tap(tester, find.text('动画'));
      expect(find.textContaining('3 / 12 集'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'sho');
      await tester.pumpAndSettle();
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        'sho',
      );
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      await _tap(tester, find.text('统计'));
      await _tap(tester, find.text('列表'));
      expect(api.variables['type'], 'ANIME');
      expect(find.text('Show'), findsOneWidget);
      await _tap(tester, find.byTooltip('分享主页'));
      expect(
        tester.widget<PrismListRow>(copyLink).subtitle,
        'https://anilist.co/user/Reader/animelist',
      );
    },
  );

  testWidgets(
    'Changing user links resets the section and social pagination to the new profile',
    (tester) async {
      final api = AniListFixture();
      api.respond = (query, vars) {
        if (query.contains('favourites {')) {
          return {
            'User': {
              'favourites': {
                'items': {
                  'nodes': [
                    {
                      'id': 8,
                      'title': {'english': 'Favourite'},
                    },
                  ],
                },
              },
            },
          };
        }
        if (query.contains('User(')) {
          return {
            'User': {
              'name': vars['name'],
              'id': vars['name'] == 'Reader' ? 42 : 43,
              'statistics': {
                'manga': {
                  'genres': [
                    {'genre': 'Fantasy', 'count': 25},
                  ],
                },
              },
            },
          };
        }
        if (query.contains('MediaListCollection')) {
          return _collection([_entry(4, 'Show')]);
        }
        final followers = query.contains('followers(');
        return {
          'Page': {
            'pageInfo': {'hasNextPage': !followers && vars['page'] == 1},
            'users': [
              {
                'id': 80 + (vars['page'] as int),
                'name': followers ? 'Follower' : "Friend ${vars['page']}",
              },
            ],
          },
        };
      };
      final controller = await _boot(tester, api);
      Future<void> open(String path) async {
        await tester.pumpWidget(_profile(controller, path));
        await tester.pumpAndSettle();
      }

      await open('Reader/animelist');
      expect(api.variables['type'], 'ANIME');
      await open('Reader/favorites');
      expect(find.text('Favourite'), findsOneWidget);
      await open('Reader/stats');
      expect(find.text('Fantasy'), findsOneWidget);
      expect(find.text('个人简介'), findsNothing);
      await open('Reader/social');
      expect(api.variables, {'page': 1, 'id': 42});
      await _tap(tester, find.text('加载更多'));
      expect(find.text('Friend 1'), findsOneWidget);
      expect(find.text('Friend 2'), findsOneWidget);
      await _tap(tester, find.text('关注者'));
      expect(find.text('Follower'), findsOneWidget);
      expect(find.text('Friend 1'), findsNothing);
      await open('Other/social');
      expect(api.variables, {'page': 1, 'id': 43});
      expect(find.text('Friend 1'), findsOneWidget);
      expect(find.text('Follower'), findsNothing);
    },
  );

  testWidgets(
    'An old pending follow cannot lock the new viewer or change its result',
    (tester) async {
      final api = AniListFixture();
      final old = Completer<AniListJson>();
      var writes = 0;
      api.respond = (query, vars) {
        if (query.contains('Viewer')) {
          return {
            'Viewer': {
              'id': api.calls.last.headers['Authorization'] == 'Bearer first'
                  ? 9
                  : 10,
              'name': 'Viewer',
            },
          };
        }
        if (query.contains('ToggleFollow')) {
          return ++writes == 1
              ? old.future
              : {
                  'ToggleFollow': {'isFollowRequested': true},
                };
        }
        return {
          'User': {..._reader, 'isLocked': true},
        };
      };
      final controller = await _boot(tester, api, login: true);
      await tester.pumpWidget(_profile(controller, 'Reader'));
      await tester.pumpAndSettle();
      await _tap(tester, find.text('申请关注'));
      expect(writes, 1);
      await _reconnect(tester, controller);
      await _tap(tester, find.text('申请关注'));
      expect(writes, 2);
      expect(api.calls.last.headers['Authorization'], 'Bearer second');
      old.complete({
        'ToggleFollow': {'isFollowing': true},
      });
      await tester.pumpAndSettle();
      expect(find.text('已申请'), findsOneWidget);
      expect(find.text('已关注'), findsNothing);
    },
  );

  testWidgets('Public favourites become live after login on the same page', (
    tester,
  ) async {
    final api = AniListFixture();
    var added = false;
    api.respond = (query, _) {
      if (query.contains('Viewer')) return {'Viewer': _reader};
      if (query.contains('ToggleFavourite')) {
        added = true;
        return {
          'ToggleFavourite': {'__typename': 'Favourites'},
        };
      }
      return {
        'User': {
          'favourites': {
            'items': {
              'nodes': [
                if (added)
                  {
                    'id': 4,
                    'title': {'english': 'New favourite'},
                  },
              ],
            },
          },
        },
      };
    };
    final controller = await _boot(tester, api);
    await tester.pumpWidget(
      _app(
        Scaffold(body: AniListFavourites(controller: controller, userId: 42)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('还没有喜欢的动画'), findsOneWidget);
    await _reconnect(tester, controller);
    final update = controller.aniListSession.toggleFavourite(
      controller.anilistToken,
      const AniListRef(kind: AniListKind.anime, id: 4, name: 'New favourite'),
    );
    await tester.pumpAndSettle();
    await update;
    expect(find.text('New favourite'), findsOneWidget);
  });

  testWidgets(
    'A fresh editor read resolves same-second changes and converted scores without another list reload',
    (tester) async {
      final api = AniListFixture();
      final old = {
        ..._entry(5, 'Sky', updated: 100),
        'private': true,
        'notes': 'old draft',
        'score': 8.2,
        'viewerScore': 8.2,
      };
      final fresh = {...old, 'notes': 'updated online', 'viewerScore': 82};
      var collections = 0;
      var edits = 0;
      api.respond = (query, vars) {
        if (query.contains('Viewer')) {
          return {
            'Viewer': {
              ..._reader,
              'mediaListOptions': {'scoreFormat': 'POINT_100'},
            },
            if (query.contains('CheckSavedEntry'))
              'MediaList': {...fresh, 'userId': 42},
          };
        }
        if (query.contains('MediaListCollection')) {
          collections++;
          return _collection([fresh]);
        }
        if (query.contains('SaveMediaListEntry')) {
          edits++;
          return {
            'SaveMediaListEntry': {...fresh, ...vars, 'updatedAt': 101},
          };
        }
        return {'Media': _editorMedia(fresh)};
      };
      final app = await _boot(tester, api, login: true);
      final session = app.aniListSession;
      session.recordEntry(
        5,
        AniListMediaListEntry.fromGraphQl(old),
        session.epoch,
      );
      final revision = session.listRevision;
      final stalePage = AniListMediaInfo.fromGraphQl(_editorMedia(old));
      await tester.pumpWidget(
        _app(Scaffold(body: AniListLibrary(controller: app, userId: 42))),
      );
      await tester.pumpAndSettle();
      await _tap(tester, find.byTooltip('编辑记录'));
      expect(find.text('updated online'), findsOneWidget);
      expect(tester.widget<Slider>(find.byType(Slider)).value, 82);
      expect(session.entry(stalePage)?.viewerScore, 82);
      expect(session.listRevision, revision);
      expect(collections, 1);
      await tester.enterText(
        find.widgetWithText(TextField, 'updated online'),
        'new edit',
      );
      await _tap(tester, find.text('保存并同步'));
      expect(edits, 1);
      expect(session.entry(stalePage)?.notes, 'new edit');
    },
  );

  test(
    'Late editor reads cannot undo a write, deletion, or account change',
    () async {
      final api = AniListFixture();
      final session = AniListSession(api.client);
      addTearDown(session.dispose);
      final row = {
        ..._entry(5, 'Sky', updated: 100),
        'notes': 'stale response',
      };
      final media = AniListMediaInfo.fromGraphQl(_editorMedia(row));
      final saved = AniListMediaListEntry.fromGraphQl({
        ...row,
        'notes': 'newer write',
      });
      late Completer<AniListJson> response;
      api.respond = (_, _) => response.future;
      Future<AniListMediaInfo?> read() {
        response = Completer<AniListJson>();
        return session.fetchEntryForEdit(
          token: 'fixture',
          item: const AniListListItem(
            entryId: 105,
            mediaId: 5,
            title: 'Sky',
            status: AniListMediaStatus.current,
            progress: 3,
          ),
          isCurrent: () => true,
        );
      }

      session.recordEntry(5, media.mediaListEntry!, session.epoch);
      final old = read();
      session.recordEntry(5, saved, session.epoch);
      response.complete({'Media': _editorMedia(row)});
      await old;
      expect(session.entry(media), same(saved));

      final busy = read();
      final gate = Completer<void>();
      final editing = session.editEntry(5, () => gate.future);
      response.complete({'Media': _editorMedia(row)});
      await busy;
      gate.complete();
      await editing;
      expect(session.entry(media), same(saved));

      final removed = read();
      session.recordDeletion(saved, session.epoch);
      response.complete({'Media': _editorMedia(row)});
      await removed;
      expect(session.entry(media), isNull);

      final switched = read();
      session.reset();
      response.complete({'Media': _editorMedia(row)});
      expect(await switched, isNull);
    },
  );

  testWidgets(
    'A new login can update private rereads while the previous progress write is in flight',
    (tester) async {
      final api = AniListFixture();
      final old = Completer<AniListJson>();
      final writes = <AniListJson>[];
      final row = {..._entry(5, 'Manga', status: 'REPEATING'), 'private': true};
      api.respond = (query, vars) {
        if (query.contains('Viewer')) return {'Viewer': _reader};
        if (query.contains('ProgressTarget')) {
          return {
            'Media': {
              'id': 5,
              'type': 'MANGA',
              'chapters': 23,
              'mediaListEntry': row,
            },
          };
        }
        if (query.contains('SaveMediaListEntry')) {
          writes.add(vars);
          return writes.length == 1
              ? old.future
              : {
                  'SaveMediaListEntry': {...row, 'progress': 4, 'updatedAt': 9},
                };
        }
        return _collection([row]);
      };
      final controller = await _boot(tester, api, login: true);
      await tester.pumpWidget(
        _app(
          Scaffold(
            body: AniListLibrary(
              controller: controller,
              userId: 42,
              initialManga: true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await _tap(tester, find.byTooltip('进度 +1'));
      await _tap(tester, find.byTooltip('进度 +1'));
      expect(writes, hasLength(1));
      expect(find.byType(AniListLibrary), findsOneWidget);
      await controller.disconnectAniList();
      await tester.pumpAndSettle();
      expect(find.byTooltip('进度 +1'), findsNothing);
      await _reconnect(tester, controller);
      await _tap(tester, find.byTooltip('进度 +1'));
      expect(writes, hasLength(2));
      expect(writes.last, {
        'entryId': 105,
        'status': 'REPEATING',
        'private': true,
        'progress': 4,
      });
      old.complete({
        'SaveMediaListEntry': {...row, 'progress': 8, 'updatedAt': 15},
      });
      await tester.pumpAndSettle();
      expect(find.textContaining('4 / 23 话'), findsOneWidget);
      expect(find.textContaining('8 / 23 话'), findsNothing);
    },
  );

  testWidgets(
    'A failed list in a short window still offers the other media kind',
    (tester) async {
      final api = AniListFixture()
        ..respond = (_, vars) => vars['type'] == 'ANIME'
            ? {'MediaListCollection': null}
            : _collection([_entry(7, 'Comic')]);
      final controller = await _boot(tester, api, size: const Size(420, 224));
      await tester.pumpWidget(
        _app(
          Scaffold(body: AniListLibrary(controller: controller, userId: 42)),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('加载失败'), findsOneWidget);
      await _tap(tester, find.text('漫画'));
      expect(api.variables['type'], 'MANGA');
      expect(find.text('Comic'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
