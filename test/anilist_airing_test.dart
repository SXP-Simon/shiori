import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/anilist/airing.dart';
import 'package:shiori/ui/screens/anilist_media_detail_screen.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'support/anilist_fixture.dart';
import 'support/credential_fixture.dart';

int _seconds(DateTime date) => date.millisecondsSinceEpoch ~/ 1000;

AniListJson _slot(int id, DateTime at, {int episode = 5, bool adult = false}) =>
    {
      'episode': episode,
      'airingAt': _seconds(at),
      'media': {
        'id': id,
        'title': {'english': 'Show $id'},
        'type': 'ANIME',
        'isAdult': adult,
        'status': 'RELEASING',
      },
    };

AniListJson _entry(
  int id,
  DateTime at, {
  String status = 'CURRENT',
  bool private = false,
  bool adult = false,
  int episode = 5,
}) {
  final item = _slot(id, at, episode: episode, adult: adult);
  final media = item.remove('media');
  return {
    'id': id + 100,
    'progress': 3,
    'status': status,
    'private': private,
    'media': {...media, 'nextAiringEpisode': item},
  };
}

AniListJson _list(List<AniListJson> rows, {int user = 42, bool more = false}) =>
    {
      'MediaListCollection': {
        'user': {'id': user},
        'hasNextChunk': more,
        'lists': [
          {'entries': rows},
          if (rows.isNotEmpty)
            {
              'entries': [rows.first, null],
            },
          null,
        ],
      },
    };

AniListJson _public(List<AniListJson> rows, {bool more = false}) => {
  'Page': {
    'pageInfo': {'hasNextPage': more},
    'airingSchedules': rows,
  },
};

DateTime _tomorrow([int hour = 12]) {
  final today = DateTime.now();
  return DateTime(today.year, today.month, today.day + 1, hour);
}

Future<AppController> _open(
  WidgetTester tester,
  AniListFixture api, {
  bool? authorized,
  Size size = const Size(390, 844),
  bool chinese = false,
  double scale = 1,
  Brightness brightness = Brightness.light,
  DateTime Function() now = DateTime.now,
}) async {
  SharedPreferences.setMockInitialValues({});
  final controller = AppController(anilist: api.client);
  addTearDown(controller.dispose);
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.runAsync(() async {
    await controller.bootstrap(fetchRemote: false);
    if (authorized == null) return;
    final respond = api.respond;
    api.respond = (q, _) => {
      q.contains('Viewer') ? 'Viewer' : 'User': {'id': 42, 'name': 'Reader'},
    };
    if (authorized) {
      await controller.connectAniListWithToken('fixture');
    } else {
      await controller.bindPublicAniListUser('Reader');
    }
    api.respond = respond;
    api.calls.clear();
  });
  await tester.pumpWidget(
    MaterialApp(
      locale: chinese ? AppLanguage.zh.locale : AppLanguage.en.locale,
      supportedLocales: AppLanguage.supportedLocales,
      localizationsDelegates: AppLanguage.localizationsDelegates,
      theme: buildNouveauTheme(BotanicalPalette.coralRose, brightness),
      home: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: AniListAiringScreen(controller: controller, now: now),
        ),
      ),
    ),
  );
  await tester.pump();
  return controller;
}

Future<void> _tap(WidgetTester tester, String text) async {
  final target = find.text(text).first;
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  setUp(mockCredentials);

  test(
    'Personal next episodes deduplicate custom lists, check privacy and sort actual future broadcasts',
    () async {
      final from = DateTime(2030, 3, 9, 18);
      final first = from.add(const Duration(seconds: 1));
      final api = AniListFixture()
        ..respond = (_, _) => _list([
          _entry(2, first),
          _entry(1, first),
          _entry(3, DateTime(2030, 8), status: 'PLANNING'),
          _entry(4, DateTime(2030, 4), status: 'REPEATING'),
          _entry(5, first, private: true),
          _entry(6, first, adult: true),
          _entry(7, from),
          _entry(8, first, status: 'PAUSED'),
          _entry(9, first, episode: 0),
          _entry(10, first)..['media']['nextAiringEpisode'] = null,
          _entry(11, first)..['media']['status'] = 'CANCELLED',
          _entry(12, first)..['media']['type'] = 'MANGA',
          _entry(13, first)..['media'] = null,
          _entry(14, first)
            ..['media']['nextAiringEpisode']['airingAt'] = 0x80000000,
        ], more: true);
      final result = await api.client.fetchAiringCalendar(
        from: from,
        userId: 42,
      );
      expect(result.items.map((e) => e.media.id), [1, 2, 4, 3]);
      expect(result.items.first.localTime, first);
      expect(result.hasNext, isTrue);
      expect(api.variables, {'user': 42, 'page': 1});
      expect(api.query, contains('status_in:[CURRENT,REPEATING,PLANNING]'));
      expect(api.query, contains('perChunk:500'));
      expect(api.query, isNot(contains('notes')));
      expect(api.query, isNot(contains('userPreferred')));
      expect(api.calls.single.headers.containsKey('Authorization'), isFalse);
      final mine = await api.client.fetchAiringCalendar(
        from: from,
        userId: 42,
        token: 'fixture',
        page: 2,
      );
      expect(api.query, contains('userPreferred'));
      expect(api.variables['page'], 2);
      expect(mine.items.map((e) => e.media.id), [1, 2, 5, 4, 3]);
      expect(mine.items[2].entry?.isPrivate, isTrue);
      expect(mine.items[2].entry?.progress, 3);
      api.respond = (_, _) => _list([], user: 43);
      await expectLater(
        api.client.fetchAiringCalendar(from: from, userId: 42),
        throwsStateError,
      );
      await expectLater(
        api.client.fetchAiringCalendar(from: from, userId: 0),
        throwsArgumentError,
      );
      await expectLater(
        api.client.fetchAiringCalendar(from: from, page: 0),
        throwsArgumentError,
      );
      expect(api.calls, hasLength(3));
    },
  );

  test(
    'Public bounds use local dates across a clock change and retain separate episodes',
    () async {
      final from = DateTime(2030, 3, 9, 23, 59);
      final end = DateTime(2030, 3, 16);
      expect(AniListAiring.publicWindowEnd(from.toUtc()), end);
      expect(
        AniListAiring.publicWindowEnd(DateTime(2028, 2, 25)),
        DateTime(2028, 3, 3),
      );
      expect(
        AniListAiring.publicWindowEnd(DateTime(2030, 11, 2, 18)),
        DateTime(2030, 11, 9),
      );
      final first = from.add(const Duration(seconds: 1));
      final last = end.subtract(const Duration(seconds: 1));
      final api = AniListFixture()
        ..respond = (_, _) => _public([
          _slot(9, end),
          _slot(9, from),
          _slot(1, first, adult: true),
          _slot(8, last, episode: 2),
          _slot(8, first, episode: 1),
          _slot(8, first, episode: 1),
        ]);
      final data = await api.client.fetchAiringCalendar(
        from: from,
        token: 'ignored',
      );
      expect(data.items.map((e) => e.episode), [1, 2]);
      expect(data.items.last.localTime, last);
      expect(data.items.first.entry, isNull);
      expect(api.query, contains('airingSchedules'));
      expect(api.query, isNot(contains('userPreferred')));
      expect(api.calls.single.headers.containsKey('Authorization'), isFalse);
      expect(api.variables, {
        'after': _seconds(from),
        'before': _seconds(end),
        'page': 1,
      });
    },
  );

  testWidgets(
    'Public profiles can filter by watch state locally and open a title',
    (tester) async {
      final api = AniListFixture()
        ..respond = (q, _) => q.contains('ListAirings')
            ? _list([
                _entry(3, _tomorrow(17), status: 'REPEATING'),
                _entry(1, _tomorrow(12)),
                _entry(2, _tomorrow(19), status: 'PLANNING'),
              ])
            : {'Media': null};
      await _open(tester, api, authorized: false);
      await tester.pumpAndSettle();
      expect(find.textContaining('Tomorrow ·'), findsOneWidget);
      expect(find.textContaining('Local time UTC'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Show 1')).dy,
        lessThan(tester.getTopLeft(find.text('Show 3')).dy),
      );
      await _tap(tester, 'Watching');
      expect(find.text('Show 1'), findsOneWidget);
      expect(find.text('Show 3'), findsNothing);
      await _tap(tester, 'Planned');
      expect(find.text('Show 2'), findsOneWidget);
      expect(find.text('Show 1'), findsNothing);
      expect(api.calls, hasLength(1));
      await _tap(tester, 'Show 2');
      expect(
        tester
            .widget<AniListMediaDetailScreen>(
              find.byType(AniListMediaDetailScreen),
            )
            .mediaId,
        2,
      );
    },
  );

  testWidgets(
    'Failed continuation preserves rows and retries the same window; refresh can clear it',
    (tester) async {
      final pending = Completer<AniListJson>();
      final api = AniListFixture()..respond = (_, _) => pending.future;
      await _open(tester, api);
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(NouveauStreamingShimmer), findsWidgets);
      final first = api.variables;
      pending.complete(_public([_slot(1, _tomorrow())], more: true));
      await tester.pumpAndSettle();
      expect(find.text('Connect'), findsOneWidget);
      api.respond = (_, _) => {'Page': null};
      await _tap(tester, 'Load more airings');
      expect(find.text('Show 1'), findsOneWidget);
      expect(api.variables, {...first, 'page': 2});
      api.respond = (_, _) =>
          _public([_slot(1, _tomorrow()), _slot(2, _tomorrow(18))]);
      await _tap(tester, 'Retry');
      expect(find.text('Show 1'), findsOneWidget);
      expect(find.text('Show 2'), findsOneWidget);
      expect(api.variables, {...first, 'page': 2});
      api.respond = (_, _) => _public([]);
      await tester.tap(find.byTooltip('Refresh calendar'));
      await tester.pumpAndSettle();
      expect(find.text('Show 1'), findsNothing);
      expect(find.text('No upcoming airings announced'), findsOneWidget);
      expect(api.variables['page'], 1);
      expect(api.calls, hasLength(4));
    },
  );

  testWidgets(
    'Midnight opens a fresh seven-day window even after an empty day',
    (tester) async {
      var now = DateTime(2030, 3, 9, 23, 59, 58);
      final api = AniListFixture()..respond = (_, _) => _public([]);
      await _open(tester, api, now: () => now);
      await tester.pumpAndSettle();
      expect(api.variables['before'], _seconds(DateTime(2030, 3, 16)));
      api.respond = (_, _) =>
          _public([_slot(7, DateTime(2030, 3, 16, 12))], more: true);
      now = DateTime(2030, 3, 10);
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(api.calls, hasLength(2));
      expect(api.variables, {
        'after': _seconds(now),
        'before': _seconds(DateTime(2030, 3, 17)),
        'page': 1,
      });
      expect(find.text('Show 7'), findsOneWidget);
      now = DateTime(2030, 3, 10, 1);
      final anchor = api.variables;
      await _tap(tester, 'Load more airings');
      expect(api.variables, {...anchor, 'page': 2});
      expect(api.calls, hasLength(3));
    },
  );

  testWidgets(
    'A covered calendar waits until visible after resume and retries a failed daily refresh manually',
    (tester) async {
      var now = DateTime(2030, 12, 30, 9);
      final api = AniListFixture()
        ..respond = (_, _) => _list([_entry(1, DateTime(2031, 1, 20))]);
      await _open(tester, api, authorized: true, now: () => now);
      await tester.pumpAndSettle();
      final navigator = tester.state<NavigatorState>(find.byType(Navigator));
      unawaited(
        navigator.push<void>(
          MaterialPageRoute(builder: (_) => const Scaffold()),
        ),
      );
      await tester.pumpAndSettle();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      now = DateTime(2031, 1, 8);
      api.respond = (_, _) => {'MediaListCollection': null};
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(api.calls, hasLength(1));
      navigator.pop();
      await tester.pumpAndSettle();
      expect(api.calls, hasLength(2));
      expect(find.text('Show 1'), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(api.calls, hasLength(2));
      api.respond = (_, _) => _list([_entry(2, DateTime(2031, 1, 10))]);
      await _tap(tester, 'Retry');
      expect(api.calls, hasLength(3));
      expect(api.variables, {'user': 42, 'page': 1});
      expect(find.text('Show 1'), findsNothing);
      expect(find.text('Show 2'), findsOneWidget);
    },
  );

  testWidgets(
    'Airing only updates local rows and a sign-out while paused defers public loading until resume',
    (tester) async {
      var now = DateTime(2030, 12, 31, 23, 59, 58);
      final api = AniListFixture()
        ..respond = (_, _) => _list([
          _entry(1, now.add(const Duration(seconds: 1)), private: true),
        ]);
      final app = await _open(tester, api, authorized: true, now: () => now);
      await tester.pumpAndSettle();
      expect(find.text('Show 1'), findsOneWidget);
      now = now.add(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Show 1'), findsNothing);
      expect(api.calls, hasLength(1));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      api.respond = (_, _) => _public([_slot(2, DateTime(2031, 1, 10))]);
      now = DateTime(2031, 1, 8);
      await app.disconnectAniList();
      await tester.pump(const Duration(seconds: 2));
      expect(api.calls, hasLength(1));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(api.calls, hasLength(2));
      expect(api.calls.last.headers.containsKey('Authorization'), isFalse);
      expect(api.variables['after'], _seconds(now));
      expect(find.text('Show 2'), findsOneWidget);
    },
  );

  testWidgets(
    'An old page completing after midnight triggers one new first page',
    (tester) async {
      var now = DateTime(2030, 12, 31, 23, 59, 58);
      final pending = Completer<AniListJson>();
      final api = AniListFixture()..respond = (_, _) => pending.future;
      await _open(tester, api, now: () => now);
      now = DateTime(2031);
      api.respond = (_, _) => _public([_slot(2, DateTime(2031, 1, 5))]);
      pending.complete(_public([_slot(1, DateTime(2031, 1, 5))], more: true));
      await tester.pumpAndSettle();
      expect(api.calls, hasLength(2));
      expect(api.variables['after'], _seconds(now));
      expect(api.variables['page'], 1);
      expect(find.text('Show 1'), findsNothing);
      expect(find.text('Show 2'), findsOneWidget);
      expect(find.text('Load more airings'), findsNothing);
    },
  );

  testWidgets(
    'Local list edits update the personal calendar without extra calls',
    (tester) async {
      final api = AniListFixture()
        ..respond = (_, _) => _list([_entry(3, _tomorrow(), private: true)]);
      final app = await _open(tester, api, authorized: true);
      await tester.pumpAndSettle();
      expect(find.textContaining('Private'), findsOneWidget);
      final session = app.aniListSession;
      const entry = AniListMediaListEntry(
        id: 103,
        mediaId: 3,
        status: AniListMediaStatus.planning,
        progress: 4,
      );
      session.recordEntry(3, entry, session.epoch);
      await tester.pumpAndSettle();
      expect(find.text('Plan to watch · 4 watched'), findsOneWidget);
      session.recordDeletion(entry, session.epoch);
      await tester.pumpAndSettle();
      expect(find.text('Show 3'), findsNothing);
      expect(api.calls, hasLength(1));
    },
  );

  testWidgets(
    'Sign-out discards a pending private calendar and removes credentials',
    (tester) async {
      final pending = Completer<AniListJson>();
      final api = AniListFixture()
        ..respond = (q, _) => q.contains('ListAirings')
            ? pending.future
            : _public([_slot(1, _tomorrow())]);
      final app = await _open(tester, api, authorized: true);
      await tester.pump(const Duration(milliseconds: 200));
      expect(api.calls.single.headers['Authorization'], 'Bearer fixture');
      final out = app.disconnectAniList();
      await tester.pumpAndSettle();
      await out;
      pending.complete(_list([_entry(8, _tomorrow(), private: true)]));
      await tester.pumpAndSettle();
      expect(api.calls, hasLength(2));
      expect(api.calls.last.headers.containsKey('Authorization'), isFalse);
      expect(find.text('Show 1'), findsOneWidget);
      expect(find.text('Show 8'), findsNothing);
    },
  );

  for (final size in [const Size(280, 580), const Size(1100, 720)]) {
    testWidgets('Chinese air dates and large text fit $size', (tester) async {
      final api = AniListFixture()
        ..respond = (_, _) => _list([_entry(9, _tomorrow())]);
      await _open(
        tester,
        api,
        authorized: false,
        chinese: true,
        size: size,
        scale: size.width < 300 ? 1.9 : 1,
        brightness: Brightness.dark,
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('明天 ·'), findsOneWidget);
      expect(find.text('第 5 集'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
