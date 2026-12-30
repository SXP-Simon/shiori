import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/state/bangumi_session.dart';
import 'package:shiori/ui/bangumi/browse.dart';
import 'package:shiori/ui/screens/shelf_screen.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'support/anilist_fixture.dart';
import 'support/home_fixture.dart';
import 'support/shiori_fonts.dart';

class _R18StubBangumiClient extends BangumiClient {
  bool? lastSearchNsfw;

  @override
  Future<BangumiPage<BangumiSubject>> trending({
    int offset = 0,
    int limit = 20,
  }) async => const BangumiPage(
    items: [BangumiSubject(id: 1, name: 'Safe Show', nameCn: '全年龄番剧')],
    total: 1,
    limit: 20,
  );

  @override
  Future<BangumiPage<BangumiSubject>> search(
    String keyword, {
    String sort = 'match',
    List<String> tags = const [],
    List<String> airDates = const [],
    List<String> metaTags = const [],
    List<String> rating = const [],
    List<String> ratingCount = const [],
    List<String> rank = const [],
    bool? nsfw,
    int type = 2,
    int offset = 0,
    int limit = 20,
  }) async {
    lastSearchNsfw = !allowNsfw ? false : nsfw;
    return BangumiPage(
      items: [
        if (allowNsfw)
          const BangumiSubject(
            id: 99,
            name: 'Adult Show',
            nameCn: 'R18 测试条目',
            nsfw: true,
          ),
      ],
      total: allowNsfw ? 1 : 0,
      limit: 20,
    );
  }
}

Widget _wrap(Widget child) => MaterialApp(
  debugShowCheckedModeBanner: false,
  locale: AppLanguage.zh.locale,
  supportedLocales: AppLanguage.supportedLocales,
  localizationsDelegates: AppLanguage.localizationsDelegates,
  theme: buildNouveauTheme(BotanicalPalette.coralRose, Brightness.light),
  home: NouveauPage(body: child),
);

void main() {
  setUpAll(loadShioriFonts);

  test('NsfwMode defaults to hide and enforces Animeko precedence rule', () {
    expect(NsfwMode.parse(null), NsfwMode.hide);
    expect(NsfwMode.parse('unknown'), NsfwMode.hide);
    expect(NsfwMode.parse('blur'), NsfwMode.blur);
    expect(NsfwMode.parse('show'), NsfwMode.show);

    // HIDE always overrides r18Only (Animeko PR #3540)
    expect(
      resolveAdultQueryFilter(mode: NsfwMode.hide, r18Only: false),
      isFalse,
    );
    expect(
      resolveAdultQueryFilter(mode: NsfwMode.hide, r18Only: true),
      isFalse,
    );

    // BLUR & SHOW: null when unconstrained, true when R18 pill selected
    expect(
      resolveAdultQueryFilter(mode: NsfwMode.blur, r18Only: false),
      isNull,
    );
    expect(resolveAdultQueryFilter(mode: NsfwMode.blur, r18Only: true), isTrue);
    expect(
      resolveAdultQueryFilter(mode: NsfwMode.show, r18Only: false),
      isNull,
    );
    expect(resolveAdultQueryFilter(mode: NsfwMode.show, r18Only: true), isTrue);
  });

  testWidgets(
    'BgmBrowse hides R18 pill under default hide mode and blurs NSFW covers under blur mode',
    (t) async {
      SharedPreferences.setMockInitialValues({
        'shiori_viewing_mode_v1': ['mainland', 'bangumi'],
        'shiori_app_language_v1': 'zh',
      });
      final client = _R18StubBangumiClient();
      final app = AppController(
        anilist: AniListFixture().client,
        catalogCache: HomeCache(),
        bangumi: BangumiSession(client: client),
      );
      addTearDown(app.dispose);
      await t.runAsync(() => app.bootstrap(fetchRemote: false));

      // Default is hide
      expect(app.nsfwMode, NsfwMode.hide);
      expect(app.bangumi.client.allowNsfw, isFalse);
      expect(app.anilist.allowAdult, isFalse);

      await t.pumpWidget(_wrap(BgmBrowse(controller: app)));
      await t.pumpAndSettle();

      // R18 pill is NOT shown under hide mode
      expect(find.byKey(const ValueKey('bgm-preset-r18')), findsNothing);

      // Switch to blur mode -> R18 pill appears and applies NouveauSensitiveMask
      await t.runAsync(() => app.setNsfwMode(NsfwMode.blur));
      await t.pumpWidget(_wrap(BgmBrowse(controller: app)));
      await t.pumpAndSettle();

      final r18Pill = find.byKey(const ValueKey('bgm-preset-r18'));
      expect(r18Pill, findsOneWidget);

      await t.tap(r18Pill);
      await t.pumpAndSettle();

      expect(client.lastSearchNsfw, isTrue);
      expect(find.byType(NouveauSensitiveMask), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'Settings R18 filter requires 18+ confirmation before relaxing from default hide mode',
    (t) async {
      SharedPreferences.setMockInitialValues({
        'shiori_viewing_mode_v1': ['mainland', 'bangumi'],
        'shiori_app_language_v1': 'zh',
      });
      final app = AppController(
        anilist: AniListFixture().client,
        catalogCache: HomeCache(),
        bangumi: BangumiSession(client: _R18StubBangumiClient()),
      );
      addTearDown(app.dispose);
      await t.runAsync(() => app.bootstrap(fetchRemote: false));

      await t.pumpWidget(
        _wrap(ShelfScreen(controller: app, settingsOnly: true)),
      );
      await t.pumpAndSettle();

      final r18Row = find.byKey(const ValueKey('settings-r18-row'));
      await t.scrollUntilVisible(r18Row, 200);
      expect(r18Row, findsOneWidget);
      expect(find.textContaining('隐藏（默认）'), findsOneWidget);

      await t.tap(r18Row);
      await t.pumpAndSettle();

      // Pick '模糊封面' -> prompts 18+ confirmation
      await t.tap(find.text('模糊封面'));
      await t.pumpAndSettle();
      expect(find.text('年满 18 周岁确认'), findsOneWidget);

      // Cancel keeps hide active
      await t.tap(find.text('保持隐藏'));
      await t.pumpAndSettle();
      expect(app.nsfwMode, NsfwMode.hide);

      // Confirm switches to blur and syncs clients
      await t.tap(r18Row);
      await t.pumpAndSettle();
      await t.tap(find.text('模糊封面'));
      await t.pumpAndSettle();
      await t.tap(find.text('我已年满 18 周岁'));
      await t.pumpAndSettle();

      expect(app.nsfwMode, NsfwMode.blur);
      expect(app.bangumi.client.allowNsfw, isTrue);
      expect(app.anilist.allowAdult, isTrue);
      expect(t.takeException(), isNull);
    },
  );
}
