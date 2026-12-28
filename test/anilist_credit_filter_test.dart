import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/data/reading/reading_title.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/anilist/profile.dart';
import 'package:shiori/ui/reading/book_finder.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'support/anilist_fixture.dart';
import 'support/credential_fixture.dart';

const _viewer = {
  'Viewer': {'id': 15, 'name': 'Test'},
};
const _book = {
  'id': 81,
  'type': 'MANGA',
  'format': 'NOVEL',
  'isAdult': false,
  'title': {'native': '夏日列车'},
  'startDate': {'year': 2015},
};
AniListJson _anime(int id, String name) => {
  'id': id,
  'type': 'ANIME',
  'format': 'TV',
  'isAdult': false,
  'title': {'native': name},
  'seasonYear': 2024,
};

AniListJson _profile(AniListKind kind) => {
  'profile': {
    'id': 62,
    'name': kind == AniListKind.studio ? '晴川' : {'full': '夏希'},
    'favourites': 136,
    if (kind == AniListKind.staff) ...{
      'characterMedia': {'edges': []},
      'staffMedia': {
        'edges': [
          {'id': 1},
        ],
      },
    },
  },
};

AniListJson _page(List<AniListJson> nodes, {bool more = false}) => {
  'profile': {
    'credits': {
      'pageInfo': {'hasNextPage': more},
      'edges': [
        for (final node in nodes) {'node': node, 'characterRole': 'MAIN'},
      ],
    },
  },
};

AniListFixture _fixture({AniListKind kind = AniListKind.character}) {
  return AniListFixture()
    ..respond = (query, variables) {
      if (query.contains('Media(id:')) return {'Media': _book};
      if (!query.contains('credits:')) return _profile(kind);
      if (variables['type'] == 'MANGA') {
        return kind == AniListKind.staff ? _page([]) : _page([_book]);
      }
      if (variables['page'] == 2) return _page([_book]);
      return _page([
        _anime(80, '夏日列车'),
        _anime(82, '夜色海岸'),
        _anime(83, '风起时'),
        for (var i = 4; i <= 24; i++) _anime(100 + i, '天空来信 $i'),
      ], more: true);
    };
}

Future<AppController> _show(
  WidgetTester t,
  AniListFixture api, {
  AniListKind kind = AniListKind.character,
  bool compact = false,
  bool pending = false,
}) async {
  SharedPreferences.setMockInitialValues({});
  final app = AppController(anilist: api.client);
  addTearDown(app.dispose);
  await t.runAsync(() => app.bootstrap(fetchRemote: false));
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = compact ? const Size(320, 720) : const Size(420, 920);
  addTearDown(t.view.reset);
  await t.pumpWidget(
    MaterialApp(
      locale: compact ? AppLanguage.en.locale : AppLanguage.zh.locale,
      supportedLocales: AppLanguage.supportedLocales,
      localizationsDelegates: AppLanguage.localizationsDelegates,
      theme: buildNouveauTheme(app.palette, Brightness.light),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(compact ? 1.35 : 1)),
        child: child!,
      ),
      home: AniListProfileScreen(
        controller: app,
        initial: AniListRef(kind: kind, id: 62, name: '夏希'),
      ),
    ),
  );
  if (pending) {
    await t.pump(const Duration(milliseconds: 100));
  } else {
    await t.pumpAndSettle();
  }
  return app;
}

Future<void> _tap(WidgetTester t, String text) async {
  final target = find.text(text).last;
  await t.ensureVisible(target);
  await t.pumpAndSettle();
  await t.tap(target);
  await t.pumpAndSettle();
}

// A pending response keeps the skeleton animating, so settle the tap only.
Future<void> _tapWhileLoading(WidgetTester t, String text) async {
  await t.tap(find.text(text));
  await t.pump();
  await t.pump(const Duration(milliseconds: 150));
  await t.pump(const Duration(milliseconds: 450));
}

void main() {
  setUp(mockCredentials);

  testWidgets(
    'Characters can jump past a full page of anime to a same-name novel',
    (t) async {
      final api = _fixture();
      await _show(t, api);
      expect(api.calls, hasLength(2));
      expect(api.variables, isNot(contains('type')));
      expect(find.text('夏日列车'), findsOneWidget);
      expect(find.textContaining('2015 · 小说'), findsNothing);
      expect(find.text('全部类型'), findsOneWidget);
      await _tap(t, '全部类型');
      await _tap(t, '漫画与小说');
      expect(api.calls, hasLength(3));
      expect(api.variables, {
        'id': 62,
        'page': 1,
        'sort': ['POPULARITY_DESC'],
        'type': 'MANGA',
      });
      expect(api.query, contains(r'type:$type'));
      expect(api.query, isNot(contains('voiceActors')));
      expect(find.text('日语'), findsNothing);
      expect(find.text('夜色海岸'), findsNothing);
      expect(find.textContaining('2015 · 小说'), findsOneWidget);
      await _tap(t, '夏日列车');
      final title = t
          .widget<BookFinderButton>(find.byType(BookFinderButton))
          .title;
      expect((title.aniListId, title.format), (81, ReadingFormat.novel));
      expect(api.variables, {'id': 81});
    },
  );

  testWidgets(
    'An empty staff filter stays changeable and never filters voice roles',
    (t) async {
      const kind = AniListKind.staff;
      final api = _fixture(kind: kind);
      await _show(t, api, kind: kind, compact: true);
      expect(api.calls, hasLength(2));
      expect(api.query, contains('credits: staffMedia'));
      expect(find.text('All media'), findsOneWidget);
      await _tap(t, 'All media');
      await _tap(t, 'Manga & novels');
      expect(api.variables['type'], 'MANGA');
      expect(find.textContaining('No titles of this type'), findsOneWidget);
      await _tap(t, 'Voice roles');
      expect(api.query, contains('credits: characterMedia'));
      expect(api.query, isNot(contains('MediaType')));
      expect(api.variables, isNot(contains('type')));
      expect(find.text('Manga & novels'), findsNothing);
      await _tap(t, 'Staff credits');
      expect(api.variables['type'], 'MANGA');
      await _tap(t, 'Manga & novels');
      await _tap(t, 'All media');
      expect(api.variables, isNot(contains('type')));
      expect(find.text('夏日列车'), findsOneWidget);
      expect(api.calls, hasLength(6));
    },
  );

  testWidgets('Studio productions omit unsupported media filtering', (t) async {
    const kind = AniListKind.studio;
    final api = _fixture(kind: kind);
    await _show(t, api, kind: kind);
    expect(api.calls, hasLength(2));
    expect(api.query, contains('credits: media'));
    expect(api.query, isNot(contains('MediaType')));
    expect(api.variables, isNot(contains('type')));
    expect(find.text('全部类型'), findsNothing);
  });

  testWidgets(
    'Sorting and voice language survive leaving and restoring anime',
    (t) async {
      final api = _fixture();
      await _show(t, api);
      await _tap(t, '日语');
      await _tap(t, '英语');
      await _tap(t, '人气优先');
      await _tap(t, '最新优先');
      await _tap(t, '全部类型');
      await _tap(t, '漫画与小说');
      expect(api.variables['sort'], ['START_DATE_DESC']);
      expect(api.variables, isNot(contains('language')));
      await _tap(t, '漫画与小说');
      await _tap(t, '动画');
      expect(api.variables, {
        'id': 62,
        'page': 1,
        'sort': ['START_DATE_DESC'],
        'type': 'ANIME',
        'language': 'ENGLISH',
      });
      expect(api.query, contains('voiceActors'));
      expect(find.text('英语'), findsOneWidget);
      expect(find.text('夜色海岸'), findsOneWidget);
    },
  );

  testWidgets('A late page from all media cannot enter filtered results', (
    t,
  ) async {
    final oldPage = Completer<AniListJson>();
    final api = AniListFixture()
      ..respond = (query, vars) {
        if (!query.contains('credits:')) return _profile(AniListKind.character);
        if (vars['type'] == 'MANGA') return _page([_book]);
        if (vars['page'] == 2) return oldPage.future;
        return _page([_anime(80, '夜色海岸')], more: true);
      };
    await _show(t, api);
    await _tapWhileLoading(t, '加载更多');
    expect(api.variables['page'], 2);
    await _tapWhileLoading(t, '全部类型');
    await t.tap(find.text('漫画与小说'));
    await t.pumpAndSettle();
    expect(api.variables['page'], 1);
    expect(api.variables['type'], 'MANGA');
    oldPage.complete(_page([_anime(83, '风起时')]));
    await t.pumpAndSettle();
    expect(find.text('风起时'), findsNothing);
    expect(find.text('夜色海岸'), findsNothing);
    expect(find.text('夏日列车'), findsOneWidget);
  });

  testWidgets('An old session cannot replace the selected medium after reset', (
    t,
  ) async {
    final previous = Completer<AniListJson>();
    var requests = 0;
    final api = AniListFixture()
      ..respond = (query, vars) {
        if (query.contains('Viewer {')) return _viewer;
        if (!query.contains('credits:')) return _profile(AniListKind.character);
        if (vars['type'] != 'MANGA') return _page([]);
        return ++requests == 1 ? previous.future : _page([_book]);
      };
    final app = await _show(t, api);
    await _tap(t, '全部类型');
    await _tapWhileLoading(t, '漫画与小说');
    expect(requests, 1);
    final login = app.connectAniListWithToken('fixture');
    await t.pumpAndSettle();
    await login;
    expect(requests, 2);
    previous.complete(
      _page([
        {
          ..._book,
          'title': {'native': '过期响应'},
        },
      ]),
    );
    await t.pumpAndSettle();
    expect(find.text('过期响应'), findsNothing);
    expect(find.text('夏日列车'), findsOneWidget);
  });

  testWidgets(
    'A delayed staff profile cannot undo a new session’s production filter',
    (t) async {
      const staff = AniListKind.staff;
      final previous = Completer<AniListJson>();
      var profiles = 0;
      final api = AniListFixture()
        ..respond = (query, vars) {
          if (query.contains('Viewer {')) return _viewer;
          if (query.contains('credits:')) return _page([_book]);
          return ++profiles == 1 ? previous.future : _profile(staff);
        };
      final app = await _show(t, api, kind: staff, pending: true);
      expect(profiles, 1);
      final login = app.connectAniListWithToken('fixture');
      await t.pumpAndSettle();
      await login;
      expect(profiles, 2);
      await _tap(t, '全部类型');
      await _tap(t, '漫画与小说');
      final old = _profile(staff);
      old['profile']['characterMedia'] = {
        'edges': [
          {'id': 5},
        ],
      };
      previous.complete(old);
      await t.pumpAndSettle();
      await _tap(t, '最新优先');
      await _tap(t, '人气优先');
      expect(api.query, contains('credits: staffMedia'));
      expect(api.variables['type'], 'MANGA');
    },
  );

  test(
    'Filtered credit pages ignore wrong-kind and adult entries and keep pagination',
    () async {
      const person = AniListRef(kind: AniListKind.staff, id: 62, name: '夏希');
      final api = AniListFixture()
        ..respond = (_, vars) => vars['page'] == 1
            ? _page([
                _anime(80, '夜色海岸'),
                {..._book, 'type': null},
                {..._book, 'isAdult': true},
              ], more: true)
            : _page([_book]);
      Future<AniListPage<AniListCredit>> page(int number) =>
          api.client.fetchCredits(
            person: person,
            type: AniListCreditType.production,
            mediaType: AniListKind.manga,
            page: number,
          );
      final first = await page(1);
      expect(first.items, isEmpty);
      expect(first.hasNext, isTrue);
      final next = await page(2);
      expect(next.items.single.media.key, (AniListKind.manga, 81));
      expect(next.hasNext, isFalse);
      expect(api.variables, containsPair('type', 'MANGA'));
      expect(api.variables, containsPair('page', 2));
      expect(api.query, contains('credits: staffMedia'));
      expect(api.query, contains(r'type:$type'));
      await expectLater(
        api.client.fetchCredits(
          person: person,
          type: AniListCreditType.voice,
          mediaType: AniListKind.manga,
        ),
        throwsArgumentError,
      );
      expect(api.calls, hasLength(2));
    },
  );
}
