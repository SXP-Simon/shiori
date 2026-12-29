import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/data/nine_anime/nine_anime_client.dart';
import 'package:shiori/data/storage/local_shelf_store.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/main.dart';
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'support/shiori_fonts.dart';

class _Catalog extends NineAnimeClient {
  static const _show = AnimeCardItem(
    slug: 'demo',
    infoUrl: 'https://example.invalid/demo',
    enTitle: 'Demo',
    jpTitle: 'Demos',
    posterUrl: '',
    subCount: 1,
  );

  final filters = <BrowseFilter>[];
  final scheduleDays = <DateTime>[];

  @override
  Future<HomeFeed> fetchHome() async => const HomeFeed(
    featured: [_show],
    fresh: [_show],
    topWeek: [_show],
    topAll: [_show],
  );

  @override
  Future<List<AnimeCardItem>> browse(BrowseFilter filter) async {
    filters.add(filter);
    return const [_show];
  }

  @override
  Future<List<ScheduleEntry>> fetchSchedule(DateTime jstDate) async {
    scheduleDays.add(jstDate);
    return const [];
  }
}

Future<AppController> _start(
  WidgetTester tester, {
  _Catalog? catalog,
  Map<String, Object> preferences = const {},
  Size size = const Size(320, 740),
}) async {
  SharedPreferences.setMockInitialValues(preferences);
  PackageInfo.setMockInitialValues(
    appName: 'Shiori',
    packageName: 'io.shiori.nouveau.shiori',
    version: '1.0.0',
    buildNumber: '1',
    buildSignature: '',
  );
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final controller = AppController(client: catalog);
  addTearDown(controller.dispose);
  await tester.runAsync(
    () => controller.bootstrap(fetchRemote: catalog != null),
  );
  await tester.pumpWidget(ShioriApp(controller: controller));
  await tester.pumpAndSettle();
  return controller;
}

Future<void> _dock(WidgetTester tester, String label) async {
  await tester.tap(
    find.descendant(
      of: find.byType(PrismGlassDock),
      matching: find.text(label),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, String label) async {
  final target = find.text(label);
  if (target.evaluate().isEmpty) {
    await tester.scrollUntilVisible(
      target,
      180,
      scrollable: find.byType(Scrollable).last,
    );
  }
  await Scrollable.ensureVisible(tester.element(target), alignment: .5);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadShioriFonts);

  test('Missing or unrecognized app language falls back to English', () async {
    for (final value in [null, '', 'other', 1]) {
      SharedPreferences.setMockInitialValues({
        'shiori_app_language_v1': ?value,
        'shiori_title_language_v1': 'jp',
      });
      final store = LocalShelfStore();
      await store.init();
      expect(store.loadAppLanguage(), AppLanguage.en);
      expect(store.loadTitleLanguage(), TitleLanguage.jp);
    }
  });

  testWidgets(
    'English starts on a Chinese device and the language switch persists without changing titles or audio',
    (tester) async {
      final dispatcher = tester.binding.platformDispatcher;
      dispatcher.localesTestValue = const [Locale('zh', 'CN')];
      addTearDown(dispatcher.clearLocalesTestValue);
      final app = await _start(tester);
      BuildContext context() => tester.element(find.byType(PrismGlassDock));
      expect(app.appLanguage, AppLanguage.en);
      expect(context().appLanguage, AppLanguage.en);
      expect(MaterialLocalizations.of(context()).backButtonTooltip, 'Back');
      await _dock(tester, 'Settings');
      await tester.scrollUntilVisible(
        find.text('Appearance'),
        180,
        scrollable: find.byType(Scrollable).last,
      );
      expect(find.text('Appearance'), findsOneWidget);
      expect(find.text('Language'), findsOneWidget);
      await _tap(tester, 'Playback & downloads');
      await _tap(tester, 'DUB');
      await _tap(tester, 'Romaji');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await _tap(tester, '简体中文');
      expect(find.text('界面语言'), findsOneWidget);
      expect(find.text('青瓷森林'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('偏好设置'),
        -180,
        scrollable: find.byType(Scrollable).last,
      );
      expect(find.text('偏好设置'), findsOneWidget);
      expect(app.appLanguage, AppLanguage.zh);
      expect(context().isChinese, isTrue);
      expect(MaterialLocalizations.of(context()).backButtonTooltip, '返回');
      expect(app.titleLanguage, TitleLanguage.jp);
      expect(app.preferredAudio, AudioTrack.dub);

      final restored = AppController();
      addTearDown(restored.dispose);
      await tester.runAsync(() => restored.bootstrap(fetchRemote: false));
      expect(restored.appLanguage, AppLanguage.zh);
      expect(restored.titleLanguage, TitleLanguage.jp);
      expect(restored.preferredAudio, AudioTrack.dub);

      await _tap(tester, 'English');
      expect(find.text('Celadon'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Preferences'),
        -180,
        scrollable: find.byType(Scrollable).last,
      );
      expect(find.text('Preferences'), findsOneWidget);
      expect(app.store.loadAppLanguage(), AppLanguage.en);
      expect(app.titleLanguage, TitleLanguage.jp);
      expect(app.preferredAudio, AudioTrack.dub);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'A locale change rebuilds a nested settings route and keeps its editor contents',
    (tester) async {
      final app = await _start(
        tester,
        size: const Size(1280, 860),
        preferences: const {'shiori_app_language_v1': 'zh'},
      );
      await _dock(tester, '设置');
      await _tap(tester, '英配动漫源');
      await _tap(tester, '+ 导入规则');
      expect(find.text('导入 KazumiRules 规则'), findsOneWidget);
      await tester.enterText(find.byType(TextField).first, 'in progress');
      await app.setAppLanguage(AppLanguage.en);
      await tester.pumpAndSettle();
      expect(find.text('Import a KazumiRules source'), findsOneWidget);
      expect(find.text('Save rule'), findsOneWidget);
      expect(find.text('in progress'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Available rules'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'At 320px, Home, search and schedule retain selections across languages',
    (tester) async {
      final catalog = _Catalog();
      final app = await _start(tester, catalog: catalog);
      final updates = find.text('Latest');
      expect(updates.hitTestable(), findsOneWidget);
      expect(tester.getSemantics(updates).label, 'Latest updates');
      expect(find.text('Watch now'), findsOneWidget);
      expect(find.text('Details'), findsOneWidget);
      await tester.tap(find.text('Dub'));
      await tester.pumpAndSettle();
      expect(find.text('No updates for this filter'), findsOneWidget);

      await tester.tap(find.byTooltip('Search anime'));
      await tester.pumpAndSettle();
      expect(find.text('Discover anime'), findsOneWidget);
      await tester.tap(find.byTooltip('Filters'));
      await tester.pumpAndSettle();
      await _tap(tester, 'Movie');
      await _tap(tester, 'Action');
      expect(catalog.filters.last.type, 'movie');
      expect(catalog.filters.last.genres, {'Action'});
      final requests = catalog.filters.length;

      await app.setAppLanguage(AppLanguage.zh);
      await tester.pumpAndSettle();
      expect(find.text('探索番剧'), findsOneWidget);
      expect(find.text('剧场版'), findsOneWidget);
      expect(find.text('动作'), findsOneWidget);
      expect(catalog.filters.length, requests);
      await _tap(tester, '连载中');
      expect(catalog.filters.last.status, 'airing');
      expect(catalog.filters.last.genres, {'Action'});
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('最新更新'), findsOneWidget);
      expect(find.text('当前筛选暂无更新'), findsOneWidget);

      await _dock(tester, '放送表');
      await _tap(tester, '昨日');
      expect(catalog.scheduleDays, hasLength(2));
      await app.setAppLanguage(AppLanguage.en);
      await tester.pumpAndSettle();
      expect(find.text('Airing schedule'), findsOneWidget);
      expect(find.text('No shows scheduled for this day'), findsOneWidget);
      expect(
        tester
            .widget<NouveauDayPillStrip>(find.byType(NouveauDayPillStrip))
            .selectedIndex,
        0,
      );
      expect(catalog.scheduleDays, hasLength(2));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Compact screens retain their Library tab and localize older download errors',
    (tester) async {
      final dispatcher = tester.binding.platformDispatcher;
      dispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(dispatcher.clearTextScaleFactorTestValue);
      final app = await _start(
        tester,
        preferences: {
          'shiori_downloads_v1': jsonEncode([
            {
              'id': 'sample|1|sub',
              'animeSlug': 'sample',
              'enTitle': 'Example',
              'episodeNumber': 1,
              'status': 'failed',
              'errorMessage': '应用退出导致中断，可点击重试',
            },
            {
              'id': 'sample|2|sub',
              'animeSlug': 'sample',
              'enTitle': 'Example',
              'episodeNumber': 2,
              'status': 'failed',
              'errorMessage':
                  'Download failed: https://example.invalid/video?token=private',
            },
          ]),
        },
      );
      await _dock(tester, 'Library');
      await _tap(tester, 'Offline');
      expect(
        find.textContaining('Interrupted when Shiori closed'),
        findsOneWidget,
      );
      expect(find.byTooltip('Retry download'), findsNWidgets(2));
      expect(
        find.textContaining('Could not download from this source'),
        findsOneWidget,
      );
      expect(find.textContaining('token=private'), findsNothing);
      await _dock(tester, 'Settings');
      await _tap(tester, '简体中文');
      await _dock(tester, '书签匣');
      expect(find.byTooltip('重试下载'), findsNWidgets(2));
      expect(find.textContaining('无法从播放源下载'), findsOneWidget);
      expect(find.textContaining('token=private'), findsNothing);
      expect(find.textContaining('应用退出导致中断，可点击重试'), findsOneWidget);
      expect(app.downloads.allTasks.first.enTitle, 'Example');
      expect(tester.takeException(), isNull);
    },
  );
}
