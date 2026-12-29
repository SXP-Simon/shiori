import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/screens/anilist_media_detail_screen.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'support/anilist_fixture.dart';
import 'support/credential_fixture.dart';

AniListJson _title(int id, String name, String format, {int? year}) => {
  'id': id,
  'type': format == 'NOVEL' || format == 'MANGA' ? 'MANGA' : 'ANIME',
  'title': {'native': name},
  'format': format,
  'isAdult': false,
  if (year != null) 'startDate': {'year': year},
};

AniListJson _edge(String type, AniListJson node) => {
  'relationType': type,
  'node': node,
};

final _source = _title(7, '夏日列车', 'NOVEL');
final _comic = _title(8, '夏日列车', 'MANGA');
final _series = [
  _edge('SIDE_STORY', _title(9, '番外篇', 'OVA')),
  _edge('SEQUEL', {..._title(4, '海边', 'TV'), 'seasonYear': 2024}),
  _edge('SOURCE', _source),
  _edge('ADAPTATION', _comic),
  _edge('PREQUEL', _title(3, '前夜', 'TV')),
  _edge('SEQUEL', _title(5, '海边', 'MOVIE', year: 2025)),
];

AniListFixture _fixture(List<AniListJson> edges) {
  final media = {
    ..._title(1, '夏日列车 第二季', 'TV'),
    'source': 'LIGHT_NOVEL',
    'description': '海边小镇的故事。',
    'relations': {'edges': edges},
  };
  return AniListFixture()
    ..respond = (_, vars) => {
      'Media': vars['id'] == 1
          ? media
          : edges.firstWhere((e) => e['node']['id'] == vars['id'])['node'],
    };
}

Future<AppController> _show(
  WidgetTester t,
  AniListFixture api, {
  bool compact = false,
}) async {
  SharedPreferences.setMockInitialValues({'shiori_app_language_v1': 'zh'});
  final app = AppController(anilist: api.client);
  addTearDown(app.dispose);
  await t.runAsync(() => app.bootstrap(fetchRemote: false));
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = compact ? const Size(320, 690) : const Size(520, 1200);
  addTearDown(t.view.reset);
  await t.pumpWidget(
    MaterialApp(
      locale: AppLanguage.zh.locale,
      supportedLocales: AppLanguage.supportedLocales,
      localizationsDelegates: AppLanguage.localizationsDelegates,
      theme: buildNouveauTheme(app.palette, Brightness.light),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(compact ? 1.35 : 1)),
        child: child!,
      ),
      home: AniListMediaDetailScreen(controller: app, mediaId: 1),
    ),
  );
  await t.pumpAndSettle();
  return app;
}

Future<void> _tap(WidgetTester t, String text) async {
  final target = find.text(text);
  await t.ensureVisible(target);
  await t.pumpAndSettle();
  await t.tap(target);
  await t.pumpAndSettle();
}

void main() {
  setUp(mockCredentials);

  test(
    'Rich media asks for directional relations and rejects unusable targets',
    () async {
      final api = _fixture([
        ..._series,
        _edge('SOURCE', _source),
        _edge('SOURCE', {..._source, 'id': 1}),
        _edge('SOURCE', {..._source, 'id': 11, 'type': null}),
        _edge('SOURCE', {..._source, 'id': 12, 'isAdult': true}),
      ]);
      final media = await api.client.fetchMedia(
        id: 1,
        includeRichDetails: true,
      );
      expect(api.query, contains('relationType(version:2)'));
      expect(media!.relations.map((r) => r.id), [9, 4, 7, 8, 3, 5]);
      expect(api.calls.single.headers.containsKey('Authorization'), isFalse);
      await api.client.fetchMedia(id: 1);
      expect(api.query, isNot(contains('relations {')));
    },
  );

  testWidgets(
    'Only anime receives direct season links, without losing other relations',
    (t) async {
      final api = _fixture(_series);
      await _show(t, api);
      expect(find.textContaining('原作 · 小说 ·'), findsNothing);
      expect(find.textContaining('改编 · 漫画 ·'), findsNothing);
      expect(find.text('番外篇'), findsOneWidget);
      expect(api.calls, hasLength(1));
      await _tap(t, '前作 · TV · 前夜');
      expect(api.variables, {'id': 3});
      expect(api.calls, hasLength(2));
    },
  );

  testWidgets('All relations distinguishes the original novel and manga', (
    t,
  ) async {
    final api = _fixture([
      ..._series,
      _edge('SOURCE', _source),
      _edge('SOURCE', {..._source, 'id': 41, 'isAdult': true}),
    ]);
    await _show(t, api);
    await _tap(t, '全部 · 6');
    expect(find.text('原作 · 小说 · #7'), findsOneWidget);
    expect(find.text('改编 · 漫画 · #8'), findsOneWidget);
    expect(find.text('续作 · TV · 2024 · #4'), findsOneWidget);
    expect(find.textContaining('#41'), findsNothing);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(api.calls, hasLength(1));
    await _tap(t, '全部 · 6');
    await _tap(t, '原作 · 小说 · #7');
    expect(api.variables, {'id': 7});
    expect(api.calls, hasLength(2));
  });

  testWidgets('A related book with no format stays a book across sign-out', (
    t,
  ) async {
    final api = _fixture([
      _edge('SOURCE', {..._source, 'format': null}),
      _edge('ADAPTATION', _comic),
    ]);
    final app = await _show(t, api, compact: true);
    await _tap(t, '全部 · 2');
    app.aniListSession.reset();
    await t.pumpAndSettle();
    await _tap(t, '原作 · 书籍 · #7');
    expect(
      api.calls.map((call) => call.data['variables']['id']),
      everyElement(1),
    );
  });

  testWidgets('A single relation keeps the existing poster only', (t) async {
    final api = _fixture([_edge('SOURCE', _source)]);
    await _show(t, api);
    expect(find.text('全部 · 1'), findsNothing);
    await _tap(t, '夏日列车');
    expect(api.variables, {'id': 7});
  });

  testWidgets(
    'Multiple sequels ask which release to open and respect cancellation',
    (t) async {
      final api = _fixture(_series);
      await _show(t, api, compact: true);
      await _tap(t, '续作 · 2');
      expect(find.text('海边'), findsNWidgets(2));
      expect(find.text('TV · 2024 · #4'), findsOneWidget);
      expect(find.text('剧场版 · 2025 · #5'), findsOneWidget);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(api.calls, hasLength(1));
      await _tap(t, '续作 · 2');
      await _tap(t, '剧场版 · 2025 · #5');
      expect(api.variables, {'id': 5});
      expect(api.calls, hasLength(2));
    },
  );

  testWidgets('A stale series choice cannot cross an account change', (
    t,
  ) async {
    final api = _fixture(_series);
    final app = await _show(t, api);
    await _tap(t, '续作 · 2');
    app.aniListSession.reset();
    await t.pumpAndSettle();
    await _tap(t, '剧场版 · 2025 · #5');
    expect(
      api.calls.map((call) => call.data['variables']['id']),
      everyElement(1),
    );
    expect(find.text('夏日列车 第二季'), findsWidgets);
  });

  testWidgets(
    'A source hint or matching title alone never creates a source action',
    (t) async {
      final api = _fixture([
        _edge('OTHER', _source),
        _edge('SEQUEL', _title(77, '异界篇', 'MANGA')),
      ]);
      await _show(t, api);
      expect(find.text('夏日列车'), findsOneWidget);
      expect(find.textContaining('原作 ·'), findsNothing);
      expect(find.text('异界篇'), findsOneWidget);
      expect(find.textContaining('续作 · 漫画 ·'), findsNothing);
      expect(api.calls, hasLength(1));
    },
  );
}
