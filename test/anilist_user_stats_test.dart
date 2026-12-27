import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/data/anilist/anilist_link.dart';
import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/anilist/common.dart';
import 'package:shiori/ui/anilist/discover.dart';
import 'package:shiori/ui/anilist/library.dart';
import 'package:shiori/ui/anilist/navigation.dart';
import 'package:shiori/ui/anilist/user_stats.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'support/anilist_fixture.dart';
import 'support/credential_fixture.dart';

AniListJson _reader({int id = 42, String genre = 'Adventure'}) => {
  'id': id,
  'name': 'Reader',
  'statistics': {
    'anime': {
      'count': 25,
      'meanScore': 80.5,
      'episodesWatched': 418,
      'minutesWatched': 8640,
      'statuses': [
        {'status': 'CURRENT', 'count': 4},
        {'status': 'COMPLETED', 'count': 20},
        {'status': 'PAUSED', 'count': 1},
        {'status': 'UNKNOWN', 'count': 800},
      ],
      'genres': [
        {'genre': genre, 'count': 12, 'minutesWatched': 122, 'meanScore': 79.7},
        {
          'genre': 'Romance',
          'count': 8,
          'minutesWatched': 1900,
          'meanScore': 87.5,
        },
      ],
      'scores': [
        null,
        {'score': null, 'count': 7},
        {'score': 80, 'count': 12, 'meanScore': 80, 'minutesWatched': 1453},
      ],
      'formats': [
        {
          'format': 'MOVIE',
          'count': 6,
          'meanScore': 87.3,
          'minutesWatched': 741,
        },
      ],
    },
    'manga': {
      'count': 34,
      'meanScore': 63.3,
      'chaptersRead': 123456,
      'volumesRead': 76,
      'scores': [
        {'score': 0, 'count': 11},
        {'score': 70, 'count': 20},
        {'score': 18, 'count': 3},
      ],
      'genres': [
        {
          'genre': 'Fantasy',
          'count': 26,
          'chaptersRead': 899,
          'meanScore': 74.6,
        },
      ],
      'statuses': [
        {'status': 'COMPLETED', 'count': 14},
      ],
    },
  },
};

AniListJson _ranking(AniListStatGroup group, AniListKind kind) => {
  'User': {
    'id': 42,
    'statistics': {
      kind.name: {
        group.name: [
          {
            group.field: switch (group) {
              AniListStatGroup.tags => {'name': 'Magic', 'isAdult': false},
              AniListStatGroup.studios => {'id': 12, 'name': 'Studio 12'},
              _ => {
                'id': 19,
                'name': {'full': 'M. Artist'},
              },
            },
            'count': 14,
            'minutesWatched': 123,
            'chaptersRead': 321,
            'meanScore': 76.54,
          },
          if (group == AniListStatGroup.tags) ...[
            {
              'tag': {'name': 'Adult', 'isAdult': true},
              'count': 13,
            },
            {
              'tag': {'name': 'Spoiler', 'isGeneralSpoiler': true},
              'count': 15,
            },
          ],
          null,
          {group.field: null, 'count': 14},
        ],
      },
    },
  },
};

AniListJson _withRanking(AniListStatGroup group, AniListKind kind) {
  final user = _reader();
  user['statistics'][kind.name].addAll(
    _ranking(group, kind)['User']['statistics'][kind.name],
  );
  return {'User': user};
}

int _seconds(int month, int day, [int hour = 0]) =>
    DateTime.utc(2024, month, day, hour).millisecondsSinceEpoch ~/ 1000;

AniListJson _calendar() => {
  'User': {
    'id': 42,
    'stats': {
      'activityHistory': [
        {'date': _seconds(2, 29, 23), 'amount': 3},
        {'date': _seconds(3, 1), 'amount': 7},
        {'date': _seconds(3, 2), 'amount': 0},
        {'date': _seconds(3, 5), 'amount': 1},
        null,
        {'date': -1, 'amount': 3},
        {'date': 0x80000000, 'amount': 8},
      ],
    },
  },
};

Future<AppController> _controller(
  WidgetTester tester,
  AniListFixture api,
) async {
  SharedPreferences.setMockInitialValues({});
  final controller = AppController(anilist: api.client);
  addTearDown(controller.dispose);
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.runAsync(() => controller.bootstrap(fetchRemote: false));
  return controller;
}

Widget _stats(
  AppController controller, {
  AniListJson? user,
  String? route,
  double scale = 1,
  bool chinese = false,
  Brightness brightness = Brightness.light,
}) => MaterialApp(
  locale: chinese ? AppLanguage.zh.locale : AppLanguage.en.locale,
  supportedLocales: AppLanguage.supportedLocales,
  localizationsDelegates: AppLanguage.localizationsDelegates,
  theme: buildNouveauTheme(BotanicalPalette.coralRose, brightness),
  home: Builder(
    builder: (context) => MediaQuery(
      data: MediaQuery.of(
        context,
      ).copyWith(textScaler: TextScaler.linear(scale)),
      child: route != null
          ? aniListLinkPage(controller, AniListLink.parse(route)!)
          : AniListPageScaffold(
              title: 'Reader',
              child: AniListUserStats(
                controller: controller,
                profile: AniListUserProfile.fromGraphQl(user ?? _reader()),
              ),
            ),
    ),
  ),
);

Future<void> _tap(WidgetTester tester, String label) async {
  final target = find.text(label).last;
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  setUp(mockCredentials);

  test('Stats links round-trip supported website sections only', () {
    AniListLink? parse(String suffix) =>
        AniListLink.parse('https://anilist.co/user/Reader/stats/$suffix');
    for (final kind in ['anime', 'manga']) {
      for (final tab in [
        'overview',
        'genres',
        'tags',
        'staff',
        if (kind == 'anime') ...['voiceActors', 'studios'],
      ]) {
        final link = parse('$kind/$tab/?extra=ignored')!;
        expect(link.section, 'stats');
        expect(link.stats?.sitePath, 'stats/$kind/$tab');
      }
    }
    expect(
      parse('anime/voiceactors')?.stats?.group,
      AniListStatGroup.voiceActors,
    );
    expect(parse('manga/studios')?.stats?.sitePath, 'stats/manga/overview');
    expect(parse('manga/voiceActors')?.stats?.group, isNull);
    expect(parse('manga/scores')?.stats?.sitePath, 'stats/manga/overview');
    expect(parse('other/studios')?.stats, isNull);
    expect(parse('anime/tags?code=private'), isNull);
    expect(parse('anime/tags%2Fsecret'), isNull);
    expect(
      AniListLink.parse(
        '/user/Reader/stats/manga/genres',
        relative: true,
      )?.stats?.kind,
      AniListKind.manga,
    );
  });

  test(
    'Overview reads both lists once without requesting IDs or personal notes',
    () async {
      final api = AniListFixture()..respond = (_, _) => {'User': _reader()};
      final data = await api.client.fetchUserStatistics(userId: 42);
      expect(api.calls, hasLength(1));
      expect(api.variables, {'id': 42});
      expect(api.calls.single.headers.containsKey('Authorization'), isFalse);
      expect(api.query, isNot(contains('mediaIds')));
      expect(api.query, isNot(contains('activityHistory')));
      expect(api.query, isNot(contains('notes')));
      final anime = data[AniListKind.anime]!;
      expect(anime.statuses, hasLength(3));
      expect(anime.minutes, 8640);
      expect(anime.groups[AniListStatGroup.scores]!.single.label, '80');
      expect(anime.groups[AniListStatGroup.formats]!.single.mean, 87.3);
      final manga = data[AniListKind.manga]!;
      expect(manga.volumes, 76);
      expect(manga.ratedCount, 23);
      expect(manga.groups[AniListStatGroup.genres]!.single.progress, 899);
      api.respond = (_, _) => {'User': _reader(id: 43)};
      await expectLater(
        api.client.fetchUserStatistics(userId: 42),
        throwsStateError,
      );
      await expectLater(
        api.client.fetchUserStatistics(userId: 0),
        throwsArgumentError,
      );
      expect(api.calls, hasLength(2));
    },
  );

  test('Each direct ranking shares one request with both summaries', () async {
    final api = AniListFixture();
    for (final kind in [AniListKind.anime, AniListKind.manga]) {
      for (final group in AniListStatGroup.values.where((g) => g.ranked)) {
        if (group.animeOnly && kind == AniListKind.manga) continue;
        api.respond = (_, _) => _withRanking(group, kind);
        final result = await api.client.fetchUserStatistics(
          userId: 42,
          ranking: (kind: kind, group: group, metric: AniListStatMetric.mean),
        );
        expect(api.query, contains('query ProfileStats'));
        expect('limit:20'.allMatches(api.query).length, 1);
        expect(api.variables['sort'], ['MEAN_SCORE_DESC']);
        expect(result, hasLength(2));
        expect(result[kind]?.groups[group]?.single.count, 14);
      }
    }
    expect(api.calls, hasLength(6));
  });

  test(
    'Rankings use bounded server sorting and omit adult or spoiler tags',
    () async {
      final api = AniListFixture();
      for (final group in AniListStatGroup.values.where((g) => g.ranked)) {
        for (final kind in [AniListKind.anime, AniListKind.manga]) {
          if (group.animeOnly && kind == AniListKind.manga) continue;
          api.respond = (_, _) => _ranking(group, kind);
          final result = await api.client.fetchUserRanking(
            userId: 42,
            kind: kind,
            group: group,
            metric: AniListStatMetric.progress,
            token: 'fixture',
          );
          expect(api.query, contains('${group.name}(limit:20,sort:\$sort)'));
          expect(api.variables, {
            'id': 42,
            'sort': ['PROGRESS_DESC'],
          });
          expect(api.calls.last.headers['Authorization'], 'Bearer fixture');
          final item = result.single;
          expect(item.count, 14);
          expect(item.progress, kind == AniListKind.anime ? 123 : 321);
          if (group == AniListStatGroup.tags) {
            expect(item.label, 'Magic');
            expect(item.credit, isNull);
          } else {
            expect(
              item.credit!.kind,
              group == AniListStatGroup.studios
                  ? AniListKind.studio
                  : AniListKind.staff,
            );
          }
        }
      }
      await expectLater(
        api.client.fetchUserRanking(
          userId: 42,
          kind: AniListKind.manga,
          group: AniListStatGroup.voiceActors,
          metric: AniListStatMetric.mean,
        ),
        throwsArgumentError,
      );
      expect(api.calls, hasLength(6));
    },
  );

  test(
    'Activity day keys stay in UTC and skip missing or invalid readings',
    () async {
      final api = AniListFixture()..respond = (_, _) => _calendar();
      expect(await api.client.fetchUserActivityHistory(userId: 42), {
        DateTime.utc(2024, 2, 29): 3,
        DateTime.utc(2024, 3, 1): 7,
        DateTime.utc(2024, 3, 5): 1,
      });
      expect(api.query, isNot(contains('statistics')));
    },
  );

  testWidgets('Profile data remains usable while statistics load or fail', (
    tester,
  ) async {
    final api = AniListFixture();
    final pending = Completer<AniListJson>();
    api.respond = (_, _) => pending.future;
    final controller = await _controller(tester, api);
    await tester.pumpWidget(_stats(controller, chinese: true));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(NouveauStreamingShimmer), findsWidgets);
    expect(find.text('冒险'), findsOneWidget);
    pending.complete({'User': null});
    await tester.pumpAndSettle();
    expect(find.text('Adventure'), findsOneWidget);
    api.respond = (_, _) => {'User': _reader(genre: 'Action')};
    await _tap(tester, '重试');
    expect(find.text('动作'), findsOneWidget);
    expect(api.calls, hasLength(2));
    expect(find.text('重试'), findsNothing);
  });

  testWidgets('Profile deep links and shares stay on the selected breakdown', (
    tester,
  ) async {
    final profile = Completer<AniListJson>();
    final pending = Completer<AniListJson>();
    final api = AniListFixture()
      ..respond = (q, _) =>
          q.contains('ProfileStats') ? pending.future : profile.future;
    final controller = await _controller(tester, api);
    const url = 'https://anilist.co/user/Reader/stats/anime/voiceActors';
    await tester.pumpWidget(_stats(controller, route: url));
    await tester.pump(const Duration(milliseconds: 300));
    expect(api.calls, hasLength(1));
    expect(api.variables['name'], 'Reader');
    profile.complete({'User': _reader()});
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(api.calls, hasLength(2));
    expect(api.query, contains('voiceActors(limit:20'));
    expect(api.variables['sort'], ['COUNT_DESC']);
    expect(find.byType(NouveauStreamingShimmer), findsWidgets);
    expect(
      tester
          .widget<IconButton>(
            find.widgetWithIcon(IconButton, Icons.refresh_rounded),
          )
          .onPressed,
      isNull,
    );
    pending.complete(
      _withRanking(AniListStatGroup.voiceActors, AniListKind.anime),
    );
    await tester.pumpAndSettle();
    expect(find.text('M. Artist'), findsOneWidget);
    await tester.tap(find.byTooltip('Share profile'));
    await tester.pumpAndSettle();
    expect(find.text(url), findsWidgets);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await _tap(tester, 'Manga');
    expect(find.text('Fantasy'), findsOneWidget);
    await tester.tap(find.byTooltip('Share profile'));
    await tester.pumpAndSettle();
    expect(
      find.text('https://anilist.co/user/Reader/stats/manga/genres'),
      findsWidgets,
    );
    expect(api.calls, hasLength(2));
  });

  testWidgets(
    'A failed ranking retries only on request and leaves the summary intact',
    (tester) async {
      final api = AniListFixture()
        ..respond = (q, _) =>
            q.contains('ProfileRanking') ? {'User': null} : {'User': _reader()};
      final controller = await _controller(tester, api);
      await tester.pumpWidget(_stats(controller));
      await tester.pumpAndSettle();
      await _tap(tester, 'Genres');
      await _tap(tester, 'Studios');
      expect(find.text('Retry'), findsOneWidget);
      expect(find.text('418'), findsOneWidget);
      await _tap(tester, 'Studios');
      await _tap(tester, 'Genres');
      expect(find.text('Retry'), findsNothing);
      await _tap(tester, 'Genres');
      await _tap(tester, 'Studios');
      expect(api.calls, hasLength(2));
      api.respond = (_, _) =>
          _ranking(AniListStatGroup.studios, AniListKind.anime);
      await _tap(tester, 'Retry');
      expect(api.calls, hasLength(3));
      expect(api.query, contains('query ProfileRanking'));
      expect(find.text('Studio 12'), findsOneWidget);
      expect(find.text('418'), findsOneWidget);
      expect(find.text('Retry'), findsNothing);
      api.respond = (_, _) =>
          _withRanking(AniListStatGroup.studios, AniListKind.anime);
      await tester.tap(find.byTooltip('Refresh stats'));
      await tester.pumpAndSettle();
      expect(api.calls, hasLength(4));
      expect(api.query, contains('query ProfileStats'));
      expect(api.query, contains('studios(limit:20'));
      expect(find.text('Studio 12'), findsOneWidget);
    },
  );

  testWidgets('Unavailable history and an empty month do not hide the lists', (
    tester,
  ) async {
    final api = AniListFixture()
      ..respond = (q, _) => q.contains('ProfileActivityHistory')
          ? {
              'User': {'id': 42, 'stats': null},
            }
          : {'User': _reader()};
    final controller = await _controller(tester, api);
    await tester.pumpWidget(_stats(controller));
    await tester.pumpAndSettle();
    await _tap(tester, 'Calendar');
    expect(find.text('Retry'), findsOneWidget);
    await _tap(tester, 'Anime');
    expect(find.text('Adventure'), findsOneWidget);
    await _tap(tester, 'Calendar');
    expect(api.calls, hasLength(2));
    api.respond = (_, _) => {
      'User': {
        'id': 42,
        'stats': {'activityHistory': []},
      },
    };
    await _tap(tester, 'Retry');
    expect(find.text('No activity in the past six months'), findsOneWidget);
    expect(find.text('View public posts'), findsNothing);
    expect(api.calls, hasLength(3));
  });

  testWidgets('Manga staff link adapts to large text on a narrow phone', (
    tester,
  ) async {
    final api = AniListFixture()
      ..respond = (q, _) => q.contains('ProfileStats')
          ? _withRanking(AniListStatGroup.staff, AniListKind.manga)
          : {'User': _reader()};
    final controller = await _controller(tester, api);
    tester.view.physicalSize = const Size(280, 580);
    await tester.pumpWidget(
      _stats(
        controller,
        scale: 1.9,
        brightness: Brightness.dark,
        route: 'shiori://anilist/user/Reader/stats/manga/staff',
      ),
    );
    await tester.pumpAndSettle();
    expect(api.calls, hasLength(2));
    expect(api.query, contains('staff(limit:20'));
    expect(find.text('123456'), findsOneWidget);
    await tester.drag(find.byType(ListView).first, const Offset(0, -660));
    await tester.pumpAndSettle();
    expect(find.text('M. Artist'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'Changing medium is local, and genres and statuses open the intended pages',
    (tester) async {
      final api = AniListFixture()
        ..respond = (query, _) {
          if (query.contains('MediaListCollection')) {
            return {
              'MediaListCollection': {'lists': []},
            };
          }
          if (query.contains('Page(')) {
            return {
              'Page': {'media': []},
            };
          }
          return {'User': _reader()};
        };
      final controller = await _controller(tester, api);
      await tester.pumpWidget(_stats(controller));
      await tester.pumpAndSettle();
      await _tap(tester, 'Manga');
      expect(find.text('123456'), findsOneWidget);
      expect(find.text('76'), findsOneWidget);
      expect(api.calls, hasLength(1));
      await _tap(tester, 'Fantasy');
      expect(find.byType(AniListDiscover), findsOneWidget);
      expect(api.variables['type'], 'MANGA');
      expect(api.variables['genre'], 'Fantasy');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await _tap(tester, 'Completed · 14');
      final list = tester.widget<AniListLibrary>(find.byType(AniListLibrary));
      expect(list.userId, 42);
      expect(list.initialManga, isTrue);
      expect(list.initialStatus, AniListMediaStatus.completed);
      expect(api.variables['type'], 'MANGA');
    },
  );

  testWidgets(
    'Views fetch rankings lazily, remember them per metric and discard them on account switches',
    (tester) async {
      final api = AniListFixture()
        ..respond = (query, _) {
          if (query.contains('ProfileRanking')) {
            return _ranking(AniListStatGroup.tags, AniListKind.anime);
          }
          if (query.contains('Viewer')) return {'Viewer': _reader(id: 123)};
          return {'User': _reader()};
        };
      final controller = await _controller(tester, api);
      await tester.pumpWidget(_stats(controller));
      await tester.pumpAndSettle();
      await _tap(tester, 'Genres');
      await _tap(tester, 'Tags');
      expect(find.text('Magic'), findsOneWidget);
      expect(api.variables['sort'], ['COUNT_DESC']);
      await _tap(tester, 'Titles');
      await _tap(tester, 'Mean score');
      expect(api.variables['sort'], ['MEAN_SCORE_DESC']);
      expect(find.text('76.5'), findsOneWidget);
      await _tap(tester, 'Mean score');
      await _tap(tester, 'Titles');
      expect(api.calls, hasLength(3));
      final connect = controller.connectAniListWithToken('second');
      await tester.pumpAndSettle();
      await connect;
      expect(find.text('Magic'), findsNothing);
      expect(find.text('Adventure'), findsOneWidget);
      expect(api.calls.last.headers['Authorization'], 'Bearer second');
      await _tap(tester, 'Genres');
      await _tap(tester, 'Tags');
      expect(api.query, contains('ProfileRanking'));
      expect(api.calls.last.headers['Authorization'], 'Bearer second');
    },
  );

  testWidgets(
    'The calendar is independent and drills into just the selected UTC day',
    (tester) async {
      final api = AniListFixture()
        ..respond = (query, _) {
          if (query.contains('ProfileActivityHistory')) return _calendar();
          if (query.contains('activities(')) {
            return {
              'Page': {'activities': []},
            };
          }
          return {'User': _reader()};
        };
      final controller = await _controller(tester, api);
      await tester.pumpWidget(_stats(controller));
      await tester.pumpAndSettle();
      expect(api.calls, hasLength(1));
      await _tap(tester, 'Calendar');
      expect(find.text('March 2024'), findsOneWidget);
      expect(find.text('2 active days · 8 activities'), findsOneWidget);
      await _tap(tester, '1');
      expect(find.textContaining(' · 7 activities'), findsOneWidget);
      await tester.tap(find.byTooltip('Previous active month'));
      await tester.pumpAndSettle();
      expect(find.text('February 2024'), findsOneWidget);
      expect(find.text('1 active day · 3 activities'), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp(r'29.*3 activities')), findsWidgets);
      final reload = Completer<AniListJson>();
      final respond = api.respond;
      api.respond = (_, _) => reload.future;
      await tester.tap(find.byTooltip('Refresh stats'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('February 2024'), findsOneWidget);
      reload.complete(_calendar());
      await tester.pumpAndSettle();
      expect(find.text('February 2024'), findsOneWidget);
      api.respond = respond;
      await _tap(tester, 'Anime');
      await _tap(tester, 'Calendar');
      expect(find.text('February 2024'), findsOneWidget);
      await _tap(tester, 'View public posts');
      expect(api.variables['user'], 42);
      expect(api.variables['after'], _seconds(2, 29) - 1);
      expect(api.variables['before'], _seconds(3, 1));
      expect(api.variables['types'], isNot(contains('MESSAGE')));
      expect(api.calls, hasLength(4));
    },
  );

  testWidgets('A late result from another profile never takes over the route', (
    tester,
  ) async {
    final api = AniListFixture();
    final pending = Completer<AniListJson>();
    api.respond = (_, vars) => vars['id'] == 42
        ? pending.future
        : {'User': _reader(id: 43, genre: 'Action')};
    final controller = await _controller(tester, api);
    await tester.pumpWidget(_stats(controller));
    await tester.pump();
    await tester.pumpWidget(_stats(controller, user: _reader(id: 43)));
    await tester.pumpAndSettle();
    expect(find.text('Action'), findsOneWidget);
    pending.complete({'User': _reader(genre: 'Horror')});
    await tester.pumpAndSettle();
    expect(find.text('Horror'), findsNothing);
    expect(find.text('Action'), findsOneWidget);
  });

  for (final (size, scale, brightness) in [
    (const Size(280, 580), 1.9, Brightness.dark),
    (const Size(1100, 720), 1.0, Brightness.light),
  ]) {
    testWidgets('Stats and heatmap adapt to $size at $scale×', (tester) async {
      final api = AniListFixture()
        ..respond = (query, _) => query.contains('ProfileActivityHistory')
            ? _calendar()
            : {'User': _reader()};
      final controller = await _controller(tester, api);
      tester.view.physicalSize = size;
      await tester.pumpWidget(
        _stats(controller, scale: scale, brightness: brightness),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.scrollUntilVisible(
        find.text('Adventure'),
        320,
        scrollable: find
            .descendant(
              of: find.byType(ListView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();
      expect(find.text('Adventure'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await _tap(tester, 'Calendar');
      expect(find.text('March 2024'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
