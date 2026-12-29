import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/anilist/profile.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'support/anilist_fixture.dart';
import 'support/credential_fixture.dart';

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
      if (!query.contains('credits:')) return _profile(kind);
      return _page([
        _book,
        _anime(80, '夏日列车 TV'),
        {..._anime(83, '不可用'), 'isAdult': true},
      ]);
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

  for (final kind in [AniListKind.character, AniListKind.staff]) {
    testWidgets(
      'Anime filter on $kind keeps related animation and rejects other media',
      (t) async {
        final api = _fixture(kind: kind);
        await _show(t, api, kind: kind, compact: true);
        expect(api.query, isNot(contains('type:ANIME')));
        expect(find.text('夏日列车'), findsOneWidget);
        await _tap(t, 'Anime only');
        expect(api.query, contains('type:ANIME'));
        expect(api.variables['page'], 1);
        expect(find.text('夏日列车'), findsNothing);
        expect(find.text('不可用'), findsNothing);
        expect(find.text('夏日列车 TV'), findsOneWidget);
        if (kind == AniListKind.character) {
          expect(api.variables['language'], 'JAPANESE');
          expect(api.query, contains('voiceActors'));
        } else {
          await _tap(t, 'Voice roles');
          expect(api.query, contains('credits: characterMedia'));
          expect(api.query, isNot(contains('type:ANIME')));
          expect(find.text('Anime only'), findsNothing);
          await _tap(t, 'Staff credits');
          expect(api.query, contains('type:ANIME'));
        }
        await _tap(t, 'Anime only');
        expect(api.query, isNot(contains('type:ANIME')));
        expect(find.text('夏日列车'), findsOneWidget);
      },
    );
  }
  testWidgets('Studio productions omit unsupported media filtering', (t) async {
    const kind = AniListKind.studio;
    final api = _fixture(kind: kind);
    await _show(t, api, kind: kind);
    expect(api.calls, hasLength(2));
    expect(api.query, contains('credits: media'));
    expect(api.query, isNot(contains('type:ANIME')));
    expect(find.text('仅动画'), findsNothing);
  });
  testWidgets('Old credits cannot replace the filtered animation list', (
    t,
  ) async {
    final old = Completer<AniListJson>();
    final api = AniListFixture()
      ..respond = (query, vars) {
        if (!query.contains('credits:')) return _profile(AniListKind.character);
        if (query.contains('type:ANIME')) return _page([_anime(80, '新动画')]);
        return old.future;
      };
    await _show(t, api, pending: true);
    await _tapWhileLoading(t, '仅动画');
    expect(find.text('新动画'), findsOneWidget);
    old.complete(_page([_book]));
    await t.pumpAndSettle();
    expect(find.text('新动画'), findsOneWidget);
    expect(find.text('夏日列车'), findsNothing);
  });
}
