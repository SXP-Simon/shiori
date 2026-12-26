import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/core/rules/kazumi_rule.dart';
import 'package:shiori/core/rules/xpath_rule_engine.dart';
import 'package:shiori/core/share/shiori_share.dart';
import 'package:shiori/data/anilist/anilist_link.dart';
import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/data/nine_anime/nine_anime_client.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/anilist/discover.dart';
import 'package:shiori/ui/screens/anilist_media_detail_screen.dart';
import 'package:shiori/ui/screens/discover_screen.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'support/anilist_fixture.dart';

const _auth =
    'https://anilist.co/api/v2/oauth/pin#access_token=fixture-secret&token_type=Bearer';
const _unknown = 'anilist.co/settings/apps';
final _share = ShioriShare.formatAnimeShareText(
  title: 'Polar Opposites',
  score: '8.4',
  season: 'Winter 2026',
  url: 'https://anilist.co/anime/42',
);

class _Source extends NineAnimeClient {
  final queries = <String>[];
  @override
  Future<List<AnimeCardItem>> search(String query, {int page = 1}) async {
    queries.add(query);
    return [];
  }

  @override
  Future<List<AnimeCardItem>> browse(BrowseFilter filter) =>
      search(filter.query);
}

class _Engine extends XPathRuleEngine {
  final queries = <String>[];
  @override
  Future<List<RuleSearchResult>> search(KazumiRule rule, String keyword) async {
    queries.add(keyword);
    return [];
  }
}

class _App {
  final api = AniListFixture();
  final source = _Source();
  final engine = _Engine();
  late final controller = AppController(
    client: source,
    ruleEngine: engine,
    anilist: api.client,
  );

  Future<void> open(
    WidgetTester t, {
    required bool root,
    required String initial,
    bool custom = false,
    ValueChanged<AniListMediaInfo>? select,
  }) async {
    SharedPreferences.setMockInitialValues({'shiori_app_language_v1': 'zh'});
    await t.runAsync(() async {
      await controller.bootstrap(fetchRemote: false);
      if (custom) {
        await controller.addCustomRule(
          KazumiRule.fromJson({'name': 'Test rule'}),
        );
        controller.selectRule(controller.rules.length - 1);
      }
    });
    api.respond = (_, vars) => {
      if (vars['id'] != null)
        'Media': {
          'id': vars['id'],
          'type': vars['id'] == 4 ? 'MANGA' : 'ANIME',
          'title': {'english': 'Linked work'},
          'isAdult': vars['id'] == 2,
          'isRecommendationBlocked': vars['id'] == 3,
        }
      else
        'Page': {'media': <Object>[]},
    };
    await t.pumpWidget(
      MaterialApp(
        locale: AppLanguage.zh.locale,
        supportedLocales: AppLanguage.supportedLocales,
        localizationsDelegates: AppLanguage.localizationsDelegates,
        theme: buildNouveauTheme(BotanicalPalette.celadon, Brightness.light),
        home: Scaffold(
          body: root
              ? DiscoverScreen(controller: controller, initialQuery: initial)
              : AniListDiscover(
                  controller: controller,
                  initialQuery: {'search': initial},
                  onSelectMedia: select,
                ),
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  void expectNoRequests() {
    expect(source.queries, isEmpty);
    expect(engine.queries, isEmpty);
    expect(api.calls, isEmpty);
  }
}

Future<void> _submit(WidgetTester t) async {
  await t.showKeyboard(find.byType(TextField));
  await t.testTextInput.receiveAction(TextInputAction.search);
  await t.pump(const Duration(milliseconds: 600));
  await t.pumpAndSettle();
}

void main() {
  test('Supported content can be extracted from a share or a pasted URL', () {
    for (final raw in [
      _share,
      _share.replaceAll('\n', ''),
      '动画（https://www.anilist.co/anime/42）',
      '[Title](https://anilist.co/anime/42)',
      '分享链接：ANILIST.CO/anime/42。',
      'www.anilist.co/anime/42',
      '//anilist.co/anime/42',
      'shiori://anilist/anime/42/Title/characters',
    ]) {
      final input = AniListSearchInput.parse(raw);
      expect(input.keyword, isNull);
      expect(input.link?.page, 'anime', reason: raw);
      expect(input.link?.id, 42, reason: raw);
    }
    final route = AniListSearchInput.parse(
      '发现 https://anilist.co/search/characters?search=Suzuki%20Miyu',
    );
    expect(route.link?.query['search'], 'Suzuki Miyu');
  });

  test('English keywords and literal percent signs stay searchable', () {
    for (final term in [
      'AniList',
      'My Anime List',
      'Shiori',
      'Code Geass',
      'The Login',
      'Access Token',
      'K-ON!!',
      '100% Love',
      'Mob Psycho 100%',
      'The Social Network',
      'Anime and Manga',
      'Shiori: Finale',
    ]) {
      expect(AniListSearchInput.parse(term).keyword, term);
    }
  });

  test('Authorization data is never used as a search or navigation target', () {
    for (final raw in [
      _auth,
      'anilist.co/login',
      'https://anilist.co/api/v2/oauth/authorize?client_id=12',
      'https://anilist.co/anime/42#access_token=fixture-secret',
      'https://example.org/callback?code=fixture-secret',
      'shiori://anilist/auth/callback#fixture-secret',
      '#ACCESS_TOKEN=fixture-secret',
      '分享 100% https://anilist.co/anime/42?search=%23access_token%3Dfixture-secret',
      'https://anilist.co/anime/42\n#access_token=fixture-secret',
    ]) {
      final input = AniListSearchInput.parse(raw);
      expect(input.sensitive, isTrue);
      expect(input.keyword, isNull);
      expect(input.link, isNull);
      expect(AniListLink.parse(raw), isNull);
    }
  });

  test('Unsupported, ambiguous and deceptive URLs stay local', () {
    for (final raw in [
      _unknown,
      'shiori://anilist/',
      'https://anilist.co/anime/-4',
      'Title https://anilist.co/user/%ff',
      'https://anilist.co',
      'https://anilist.co/anime/${'0' * 2200}',
    ]) {
      final input = AniListSearchInput.parse(raw);
      expect(input.issue, AniListSearchIssue.unsupported);
      expect(input.keyword, isNull);
      expect(input.link, isNull);
    }
    for (final raw in [
      'https://anilist.co.evil.example/anime/42',
      'anilist.co.evil.example/anime/42',
      'another-anilist.co/anime/42',
      'https://evil.example/?next=https://anilist.co/anime/42',
      'https://reader@anilist.co/anime/42',
      'https://anilist.co@evil.example/anime/42',
      'shiori://anilist.invalid/anime/42',
      'https://anilist.co:1234/anime/42',
    ]) {
      final input = AniListSearchInput.parse(raw);
      expect(input.issue, AniListSearchIssue.external);
      expect(input.keyword, isNull);
      expect(input.link, isNull);
    }
    final two = AniListSearchInput.parse(
      'https://anilist.co/activity/1 https://anilist.co/anime/2',
    );
    expect(two.issue, AniListSearchIssue.multiple);
    final joined = AniListSearchInput.parse(
      'https://anilist.co/anime/42/Titlehttps://anilist.co/manga/3',
    );
    expect(joined.issue, AniListSearchIssue.multiple);
  });

  for (final root in [true, false]) {
    final page = root ? 'Source' : 'AniList';
    testWidgets(
      '$page search handles initial secrets, canceled debounce, submission and normal recovery',
      (t) async {
        final app = _App();
        await app.open(t, root: root, initial: _auth);
        final field = find.byType(TextField);
        expect(t.widget<TextField>(field).controller!.text, isEmpty);
        expect(find.text('已移除授权信息'), findsOneWidget);
        await _submit(t);
        app.expectNoRequests();

        await t.enterText(field, 'Earlier query');
        await t.pump(const Duration(milliseconds: 90));
        await t.enterText(field, _unknown);
        await t.pump(const Duration(milliseconds: 600));
        expect(find.text('暂不支持此 AniList 链接'), findsOneWidget);
        await _submit(t);
        app.expectNoRequests();

        await t.enterText(field, 'shiori://anilist/');
        await _submit(t);
        app.expectNoRequests();
        await t.enterText(field, _auth);
        await t.pump();
        expect(t.widget<TextField>(field).controller!.text, isEmpty);
        await _submit(t);
        app.expectNoRequests();

        await t.enterText(field, 'Code Geass');
        await t.pump(const Duration(milliseconds: 120));
        app.expectNoRequests();
        await t.pump(const Duration(milliseconds: 600));
        await t.pumpAndSettle();
        if (root) {
          expect(app.source.queries, ['Code Geass']);
        } else {
          expect(app.api.calls, hasLength(1));
          expect(app.api.variables['search'], 'Code Geass');
        }
      },
    );

    testWidgets(
      '$page search opens a shared title natively without sending it as a keyword',
      (t) async {
        final app = _App();
        await app.open(t, root: root, initial: _unknown);
        app.expectNoRequests();
        await t.enterText(find.byType(TextField), _share);
        await t.pump(const Duration(milliseconds: 500));
        app.expectNoRequests();
        expect(find.text('已识别 AniList 链接'), findsOneWidget);
        await _submit(t);
        expect(find.byType(AniListMediaDetailScreen), findsOneWidget);
        expect(app.api.calls, hasLength(1));
        expect(app.api.variables, {'id': 42});
        expect(app.source.queries, isEmpty);
      },
    );
  }

  testWidgets('A custom source also sees only ordinary search terms', (
    t,
  ) async {
    final app = _App();
    await app.open(t, root: true, initial: _share, custom: true);
    app.expectNoRequests();
    final field = find.byType(TextField);
    await t.enterText(field, 'https://anilist.co.evil.example/anime/42');
    await _submit(t);
    expect(find.text('无法打开这个链接'), findsOneWidget);
    await t.enterText(field, _auth);
    await _submit(t);
    app.expectNoRequests();
    await t.enterText(field, 'Shiori');
    await _submit(t);
    expect(app.engine.queries, ['Shiori']);
    expect(app.source.queries, isEmpty);
    expect(app.api.calls, isEmpty);
  });

  testWidgets(
    'The recommendation picker accepts only available media with the matching kind',
    (t) async {
      final app = _App();
      final selected = <AniListMediaInfo>[];
      await app.open(t, root: false, initial: _auth, select: selected.add);
      final field = find.byType(TextField);
      await t.enterText(field, 'https://anilist.co/user/Miyu');
      await _submit(t);
      expect(find.text('请选择动画或漫画'), findsOneWidget);
      app.expectNoRequests();
      for (final id in [2, 3, 4]) {
        await t.enterText(field, 'https://anilist.co/anime/$id');
        await _submit(t);
        expect(app.api.variables, {'id': id});
        expect(selected, isEmpty);
      }
      await t.enterText(field, 'https://anilist.co/manga/4');
      await _submit(t);
      expect(selected.single.id, 4);
      expect(selected.single.isManga, isTrue);
      expect(app.api.calls, hasLength(4));
    },
  );

  testWidgets('Editing the search cancels a pending selection', (t) async {
    final app = _App();
    final selected = <AniListMediaInfo>[];
    await app.open(t, root: false, initial: _share, select: selected.add);
    final media = Completer<AniListJson>();
    app.api.respond = (_, _) => media.future;
    await t.tap(find.text('选择此作品'));
    await t.pump();
    await t.enterText(find.byType(TextField), _auth);
    media.complete({
      'Media': {'id': 42, 'type': 'ANIME'},
    });
    await t.pumpAndSettle();
    expect(selected, isEmpty);
    expect(app.api.calls, hasLength(1));
    expect(find.text('已移除授权信息'), findsOneWidget);
  });
}
