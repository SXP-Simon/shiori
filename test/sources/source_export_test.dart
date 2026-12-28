import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/data/sources/source_library.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/ui/sources/source_settings.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'fixtures.dart';

Map<String, dynamic> _animekoSample({
  required String id,
  required String name,
  required String host,
  int? tier,
  Map<String, int>? channelTiers,
}) => {
  'factoryId': 'web-selector',
  'id': id,
  'version': '2',
  'arguments': {
    'name': name,
    'tier': ?tier,
    'channelTiers': ?channelTiers,
    'searchConfig': {
      'searchUrl': 'https://$host/s?wd={keyword}',
      'rawBaseUrl': 'https://$host',
      'subjectFormatId': 'a',
      'channelFormatId': 'no-channel',
      'selectorSubjectFormatA': {'selectLists': 'div.item > a'},
      'selectorChannelFormatNoChannel': {'selectEpisodes': 'ul > li > a'},
    },
  },
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test(
    'exportSources produces re-importable Animeko v2 and Kazumi JSON sorted by tier',
    () async {
      final reader = SourceFixture();
      final library = await installed(reader, [
        _animekoSample(
          id: 'senzhiwu-dongman',
          name: '森之屋动漫',
          host: 'senzhiwu.example',
          tier: 3,
          channelTiers: const {'HD': 5},
        ),
        _animekoSample(
          id: 'girigiri-ai-dongman',
          name: 'girigiri愛動漫',
          host: 'bg.girigirilove.com',
          tier: 0,
          channelTiers: const {'简中': 0, '杜比': 6},
        ),
        xpathRule(name: 'lzizy')
          ..['baseURL'] = 'https://lzizy.example/'
          ..['searchURL'] = 'https://lzizy.example/s?q=@keyword',
        xpathRule(name: 'giriGiriLove')
          ..['baseURL'] = 'https://anime.girigirilove.com/'
          ..['searchURL'] = 'https://anime.girigirilove.com/s?q=@keyword',
      ]);
      addTearDown(library.dispose);

      // Disable lzizy to verify enabledOnly filtering.
      await library.setEnabled(library.entries[2].id, false);

      final animeko = exportSources(
        library.entries,
        format: SourceExportFormat.animeko,
        enabledOnly: true,
      );
      expect(animeko.exportedCount, 2);
      expect(animeko.skippedCount, 1); // giriGiriLove (Kazumi, enabled)
      expect(animeko.filename, 'shiori-animeko-enabled.json');
      final decodedAk = jsonDecode(animeko.json) as Map<String, dynamic>;
      expect(decodedAk['schemaVersion'], 2);
      final sources = decodedAk['mediaSources'] as List;
      expect(sources, hasLength(2));
      expect(
        (sources.first as Map)['id'],
        'girigiri-ai-dongman',
      ); // T0 before T3
      expect(((sources.first as Map)['arguments'] as Map)['channelTiers'], {
        '简中': 0,
        '杜比': 6,
      });
      expect(
        ((decodedAk['exportedMediaSourceDataList'] as Map)['mediaSources']
                as List)
            .length,
        2,
      );

      // Re-import Animeko export back into Shiori without loss.
      final reimportedAk = await library.preview(animeko.json);
      expect(reimportedAk.skipped, isEmpty);
      expect(reimportedAk.entries.map((e) => e.name), ['girigiri愛動漫', '森之屋动漫']);

      final kazumiAll = exportSources(
        library.entries,
        format: SourceExportFormat.kazumi,
        enabledOnly: false,
      );
      expect(kazumiAll.exportedCount, 2);
      expect(kazumiAll.skippedCount, 2);
      expect(kazumiAll.filename, 'shiori-kazumi-all.json');
      final decodedKz = jsonDecode(kazumiAll.json) as List;
      expect((decodedKz.first as Map)['name'], 'giriGiriLove'); // T0 before T3
      expect((decodedKz.last as Map)['name'], 'lzizy');

      // Re-import Kazumi export back into Shiori without loss.
      final reimportedKz = await library.preview(kazumiAll.json);
      expect(reimportedKz.skipped, isEmpty);
      expect(reimportedKz.entries.map((e) => e.name), [
        'giriGiriLove',
        'lzizy',
      ]);
    },
  );

  testWidgets(
    'SourceSettingsScreen exposes sort-by-tier, per-source UA switch, and export sheet',
    (tester) async {
      final library = await installed(SourceFixture(), [
        xpathRule(name: 'lzizy')
          ..['baseURL'] = 'https://lzizy.example/'
          ..['searchURL'] = 'https://lzizy.example/s?q=@keyword',
        xpathRule(name: 'giriGiriLove')
          ..['baseURL'] = 'https://anime.girigirilove.com/'
          ..['searchURL'] = 'https://anime.girigirilove.com/s?q=@keyword',
      ]);
      addTearDown(library.dispose);

      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(420, 900);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: buildNouveauTheme(
            BotanicalPalette.defaultPalette,
            Brightness.light,
          ),
          locale: AppLanguage.en.locale,
          localizationsDelegates: AppLanguage.localizationsDelegates,
          supportedLocales: AppLanguage.supportedLocales,
          home: SourceSettingsScreen(library: library),
        ),
      );
      await tester.pumpAndSettle();

      // Tier badges visible on known sources.
      expect(
        find.textContaining('T0  ·  anime.girigirilove.com'),
        findsOneWidget,
      );
      expect(find.textContaining('T3  ·  lzizy.example'), findsOneWidget);

      // Sort by tier moves giriGiriLove (T0) above lzizy (T3).
      await tester.tap(find.text('Sort by tier'));
      await tester.pumpAndSettle();
      expect(library.entries.first.name, 'giriGiriLove');

      // Open source options and cycle UA mode.
      await tester.tap(find.text('1. giriGiriLove'));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('User-Agent:'));
      await tester.pumpAndSettle();
      expect(library.entries.first.userAgentMode, SourceUserAgentMode.desktop);

      // Open Export sheet and verify Kazumi export option is ready.
      final exportFinder = find.text('Export configs');
      await tester.ensureVisible(exportFinder);
      await tester.pumpAndSettle();
      await tester.tap(exportFinder);
      await tester.pumpAndSettle();
      expect(find.text('Animeko JSON'), findsOneWidget);
      expect(find.text('Kazumi JSON'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'SourceSettingsScreen caps preview at 5 inline rows and opens searchable all-sources page',
    (tester) async {
      final library = await installed(SourceFixture(), [
        for (var i = 1; i <= 8; i++)
          xpathRule(name: i == 1 ? 'giriGiriLove' : 'Source $i')
            ..['baseURL'] = i == 1
                ? 'https://anime.girigirilove.com/'
                : 'https://s$i.example/'
            ..['searchURL'] = i == 1
                ? 'https://anime.girigirilove.com/s?q=@keyword'
                : 'https://s$i.example/s?q=@keyword',
      ]);
      addTearDown(library.dispose);
      await library.setEnabled(library.entries[6].id, false);

      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 780);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: buildNouveauTheme(
            BotanicalPalette.defaultPalette,
            Brightness.light,
          ),
          locale: AppLanguage.zh.locale,
          localizationsDelegates: AppLanguage.localizationsDelegates,
          supportedLocales: AppLanguage.supportedLocales,
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(360, 780),
              textScaler: TextScaler.linear(1.3),
            ),
            child: SourceSettingsScreen(library: library),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Main page only previews the top 5 rows with inline switches.
      expect(find.text('1. giriGiriLove'), findsOneWidget);
      expect(find.text('5. Source 5'), findsOneWidget);
      expect(find.text('6. Source 6'), findsNothing);
      expect(find.byType(Switch), findsNWidgets(5));
      expect(find.text('管理全部 8 个播放源'), findsOneWidget);

      // Verify Switch stays inline horizontally to the right of title at 1.3x scale.
      final titleRight = tester.getTopRight(find.text('1. giriGiriLove')).dx;
      final switchLeft = tester.getTopLeft(find.byType(Switch).first).dx;
      expect(switchLeft, greaterThanOrEqualTo(titleRight - 4));

      // Navigate to full all-sources page.
      await tester.ensureVisible(
        find.byKey(const ValueKey('sources-manage-all')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('sources-manage-all')));
      await tester.pumpAndSettle();

      expect(find.text('全部播放源 (7/8)'), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('all-sources-search')),
        'T0',
      );
      await tester.pumpAndSettle();
      expect(find.text('1. giriGiriLove'), findsOneWidget);
      expect(find.text('2. Source 2'), findsNothing);

      // Clear search and filter to Disabled.
      await tester.tap(find.byTooltip('清空'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('已停用'));
      await tester.pumpAndSettle();
      expect(find.text('7. Source 7'), findsOneWidget);
      expect(find.text('1. giriGiriLove'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
