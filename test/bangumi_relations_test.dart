import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/data/bangumi_catalog.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/state/bangumi_session.dart';
import 'package:shiori/ui/bangumi/common.dart';
import 'package:shiori/ui/bangumi/detail.dart';
import 'package:shiori/ui/bangumi/people.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'support/credential_fixture.dart';
import 'support/shiori_fonts.dart';

const _anime = BangumiSubject(
  id: 100,
  type: 2,
  name: 'Salt Archive',
  nameCn: '海盐档案',
  date: '2024-04-01',
  platform: 'TV',
  eps: 12,
);
const _novel = BangumiSubject(
  id: 201,
  type: 1,
  name: 'Salt Archive',
  nameCn: '海盐档案',
  date: '2020-06-15',
  platform: '轻小说',
  volumes: 6,
  eps: 24,
  relation: '原作',
);
const _manga = BangumiSubject(
  id: 202,
  type: 1,
  name: 'Salt Archive',
  nameCn: '海盐档案',
  date: '2021-09-10',
  platform: '漫画',
  volumes: 4,
  relation: '原作',
);
const _sequel = BangumiSubject(
  id: 101,
  type: 2,
  name: 'Salt Archive II',
  nameCn: '海盐档案 第二季',
  date: '2025-10-01',
  platform: 'TV',
  eps: 12,
  relation: '续集',
);
const _nsfw = BangumiSubject(
  id: 299,
  type: 1,
  name: 'Hidden Bonus',
  nameCn: '隐藏番外',
  relation: '番外',
  nsfw: true,
);
const _locked = BangumiSubject(
  id: 298,
  type: 1,
  name: 'Locked Entry',
  nameCn: '已锁定',
  relation: '书籍',
  locked: true,
);
const _creator = BangumiPerson(
  id: 88,
  isCharacter: false,
  name: 'Aoi Mori',
  nameCn: '森葵',
  career: ['writer'],
);

class _CrossMediaClient extends BangumiClient {
  final subjectCalls = <int>[];
  final relationCalls = <int>[];

  @override
  Future<BangumiSubject> subject(int id) async {
    subjectCalls.add(id);
    return switch (id) {
      100 => _anime,
      201 => _novel,
      202 => _manga,
      101 => _sequel,
      _ => throw BangumiError('未找到', 'Not found', status: 404),
    };
  }

  @override
  Future<List<BangumiEpisode>> episodes(int subjectId, {int? type}) async =>
      const [];

  @override
  Future<List<BangumiPerson>> characters(int subjectId) async => const [];

  @override
  Future<List<BangumiPerson>> persons(int subjectId) async => const [];

  @override
  Future<List<BangumiSubject>> recommendations(BangumiSubject subject) async =>
      const [];

  @override
  Future<List<BangumiSubject>> relations(int id) async {
    relationCalls.add(id);
    if (id == 100) {
      return const [_nsfw, _locked, _novel, _manga, _sequel];
    }
    if (id == 201) {
      return [
        const BangumiSubject(
          id: 100,
          type: 2,
          name: 'Salt Archive',
          nameCn: '海盐档案',
          date: '2024-04-01',
          platform: 'TV',
          eps: 12,
          relation: '动画',
        ),
      ];
    }
    return const [];
  }

  @override
  Future<BangumiPerson> person(int id, {required bool isCharacter}) async =>
      _creator;

  @override
  Future<List<BangumiSubject>> personSubjects(
    int id, {
    required bool isCharacter,
  }) async => const [
    BangumiSubject(
      id: 100,
      type: 2,
      name: 'Salt Archive',
      nameCn: '海盐档案',
      relation: '系列构成',
    ),
    BangumiSubject(
      id: 201,
      type: 1,
      name: 'Salt Archive',
      nameCn: '海盐档案',
      relation: '原作',
    ),
    BangumiSubject(
      id: 305,
      type: 3,
      name: 'Salt Archive OST',
      nameCn: '海盐档案 原声',
      relation: '作词',
    ),
  ];
}

class _MemoryCache extends PublicCatalogCache {
  @override
  Future<void> write(int id, Map<String, dynamic> data) async {}
}

Finder _k(String key) => find.byKey(ValueKey(key));

Future<void> _tap(WidgetTester t, Finder finder) async {
  await t.ensureVisible(finder);
  await t.pumpAndSettle();
  await t.tap(finder);
  await t.pumpAndSettle();
}

void main() {
  setUpAll(loadShioriFonts);
  setUp(mockCredentials);

  testWidgets(
    'Detail relations filter NSFW/locked items, disambiguate duplicate works without extra fetches on cancel, and navigate anime <-> book bidirectionally',
    (t) async {
      SharedPreferences.setMockInitialValues({});
      final api = _CrossMediaClient();
      final app = AppController(
        bangumi: BangumiSession(client: api),
        catalogCache: _MemoryCache(),
      );
      addTearDown(app.dispose);
      t.view.physicalSize = const Size(390, 844);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);

      await t.pumpWidget(
        MaterialApp(
          locale: AppLanguage.zh.locale,
          supportedLocales: AppLanguage.supportedLocales,
          localizationsDelegates: AppLanguage.localizationsDelegates,
          theme: buildNouveauTheme(
            BotanicalPalette.coralRose,
            Brightness.light,
          ),
          home: BangumiDetailScreen(
            controller: app,
            id: _anime.id,
            initial: _anime,
          ),
        ),
      );
      await t.pumpAndSettle();

      // Scroll to relations section.
      await t.scrollUntilVisible(
        _k('bgm-relation-pill-原作'),
        220,
        scrollable: find.byType(Scrollable).first,
      );
      await t.pumpAndSettle();

      // NSFW and locked works are filtered out.
      expect(find.text('隐藏番外'), findsNothing);
      expect(find.text('已锁定'), findsNothing);
      expect(find.text('原作 · 2'), findsOneWidget);
      expect(find.text('续集 · TV · 海盐档案 第二季'), findsOneWidget);

      final subjectCallsBefore = api.subjectCalls.length;
      final relationCallsBefore = api.relationCalls.length;

      // Tap 原作 · 2 -> opens disambiguation sheet with platform, year, and #id.
      await _tap(t, _k('bgm-relation-pill-原作'));
      expect(find.text('轻小说 · 2020 · #201'), findsOneWidget);
      expect(find.text('漫画 · 2021 · #202'), findsOneWidget);

      // Cancel by tapping barrier -> zero extra network requests.
      await t.tapAt(const Offset(10, 10));
      await t.pumpAndSettle();
      expect(api.subjectCalls.length, subjectCallsBefore);
      expect(api.relationCalls.length, relationCallsBefore);

      // Reopen via pill and pick the Light Novel (#201).
      await _tap(t, _k('bgm-relation-pill-原作'));
      await _tap(t, find.text('轻小说 · 2020 · #201'));
      expect(find.text('6 卷'), findsOneWidget);
      expect(find.text('24 话'), findsOneWidget);

      // Scroll to the book's relation pill back to anime (#100) and navigate back.
      await t.scrollUntilVisible(
        _k('bgm-relation-pill-动画'),
        220,
        scrollable: find.byType(Scrollable).last,
      );
      await _tap(t, _k('bgm-relation-pill-动画'));
      expect(find.text('12 集'), findsWidgets);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'Person works distinguish All / Anime / Books with unmistakable media badges for same-name entries',
    (t) async {
      SharedPreferences.setMockInitialValues({});
      final api = _CrossMediaClient();
      final app = AppController(
        bangumi: BangumiSession(client: api),
        catalogCache: _MemoryCache(),
      );
      addTearDown(app.dispose);
      t.view.physicalSize = const Size(390, 844);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);

      await t.pumpWidget(
        MaterialApp(
          locale: AppLanguage.zh.locale,
          supportedLocales: AppLanguage.supportedLocales,
          localizationsDelegates: AppLanguage.localizationsDelegates,
          theme: buildNouveauTheme(
            BotanicalPalette.coralRose,
            Brightness.light,
          ),
          home: BgmPersonPage(controller: app, initial: _creator),
        ),
      );
      await t.pumpAndSettle();

      expect(find.text('全部 3'), findsOneWidget);
      expect(find.text('动画 1'), findsOneWidget);
      expect(find.text('书籍 1'), findsOneWidget);
      expect(find.text('海盐档案'), findsNWidgets(2));
      expect(
        t
            .widgetList<NouveauPosterCard>(find.byType(NouveauPosterCard))
            .map((w) => w.badgeFallback),
        containsAll(['动画 · 系列构成', '书籍 · 原作', '音乐 · 作词']),
      );

      await _tap(t, find.text('书籍 1'));
      final bookGrid = t.widget<BgmPosterGrid>(find.byType(BgmPosterGrid));
      expect(bookGrid.items.map((e) => e.id), [201]);
      expect(
        t
            .widget<NouveauPosterCard>(find.byType(NouveauPosterCard))
            .badgeFallback,
        '书籍 · 原作',
      );

      await _tap(t, find.text('动画 1'));
      final animeGrid = t.widget<BgmPosterGrid>(find.byType(BgmPosterGrid));
      expect(animeGrid.items.map((e) => e.id), [100]);
      expect(
        t
            .widget<NouveauPosterCard>(find.byType(NouveauPosterCard))
            .badgeFallback,
        '动画 · 系列构成',
      );
      expect(t.takeException(), isNull);
    },
  );
}
