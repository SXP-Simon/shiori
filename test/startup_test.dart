import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/data/nine_anime/nine_anime_client.dart';
import 'package:shiori/data/storage/local_shelf_store.dart';
import 'package:shiori/data/title_index.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/main.dart';
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/services/updates/update_controller.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/anilist/profile.dart';
import 'package:shiori/ui/screens/root_shell.dart';
import 'package:shiori/ui/widgets/startup_screen.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'support/anilist_fixture.dart';

const _empty = HomeFeed(featured: [], fresh: [], topWeek: [], topAll: []);
const _cached = HomeFeed(
  featured: [],
  fresh: [
    AnimeCardItem(
      slug: 'cached',
      infoUrl: '',
      enTitle: 'On the shelf',
      jpTitle: '',
      posterUrl: '',
    ),
  ],
  topWeek: [],
  topAll: [],
);

class _DeferredStore extends LocalShelfStore {
  var opening = Completer<void>();
  int attempts = 0;

  @override
  Future<void> init() async {
    attempts++;
    await opening.future;
    await super.init();
  }
}

class _Home extends NineAnimeClient {
  @override
  Future<List<AnimeCardItem>> browse(BrowseFilter filter) async => const [];

  final response = Completer<HomeFeed>();
  int attempts = 0;

  @override
  Future<HomeFeed> fetchHome() {
    attempts++;
    return response.future;
  }
}

class _Updates extends UpdateController {
  int checks = 0;

  @override
  Future<void> initialize({bool runAutoCheck = true}) async {
    checks++;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _DeferredStore store;
  late _Home home;
  late _Updates updates;
  late AniListFixture api;
  late AppController app;

  setUp(() => SharedPreferences.setMockInitialValues({}));

  void prepare() {
    rootBundle.evict('assets/rules/9anime_ms.json');
    store = _DeferredStore();
    home = _Home();
    updates = _Updates();
    api = AniListFixture();
    app = AppController(
      store: store,
      // Keep catalog decompression out of the fake widget-test clock.
      titleIndex: TitleIndex(load: () async => ''),
      client: home,
      updates: updates,
      anilist: api.client,
    );
    addTearDown(app.dispose);
  }

  Future<void> launch(
    WidgetTester t, {
    String? link,
    Future<void>? ruleReady,
  }) async {
    // Only gate the rule. Pass the asset manifest and ecosystem icons to
    // Flutter's real test bundle, as on an ordinary launch.
    final messenger = t.binding.defaultBinaryMessenger;
    messenger.setMockMessageHandler('flutter/assets', (bytes) async {
      if (bytes == null ||
          utf8.decode(Uint8List.sublistView(bytes)) !=
              'assets/rules/9anime_ms.json') {
        return messenger.delegate.send('flutter/assets', bytes);
      }
      if (ruleReady != null) await ruleReady;
      return ByteData.sublistView(utf8.encode('{"name":"startup rule"}'));
    });
    await t.pumpWidget(
      ShioriApp(controller: app, initialize: true, initialLink: link),
    );
  }

  test(
    'Native launch colors match the Flutter bookmark before storage opens',
    () {
      String read(String path) => File(path).readAsStringSync();
      String hex(Color color) =>
          '#${color.toARGB32().toRadixString(16).substring(2).toUpperCase()}';
      const android = 'android/app/src/main/res';
      const apple = 'ios/Runner/Assets.xcassets';
      final imageSet = jsonDecode(
        read('$apple/LaunchImage.imageset/Contents.json'),
      );
      final colors = jsonDecode(
        read('$apple/LaunchPaper.colorset/Contents.json'),
      );
      for (final brightness in Brightness.values) {
        final dark = brightness == Brightness.dark;
        final palette = NouveauPalette.of(
          BotanicalPalette.defaultPalette,
          brightness,
        );
        final background = hex(palette.scheme.surface);
        final ink = hex(palette.scheme.primary);
        final style = read('$android/values${dark ? '-night' : ''}/styles.xml');
        expect(style, contains('name="shiori_background">$background<'));
        expect(style, contains('name="shiori_launch_ink">$ink<'));
        bool variant(dynamic entry) =>
            dark == (entry['appearances']?.first['value'] == 'dark');
        final file = imageSet['images'].singleWhere(variant)['filename'];
        final rgb = colors['colors'].singleWhere(
          variant,
        )['color']['components'];
        final paper = [
          'red',
          'green',
          'blue',
        ].map((key) => (rgb[key] as String).substring(2)).join();
        expect('#$paper', background);
        expect(
          read('$apple/LaunchImage.imageset/$file'),
          contains('stroke="$ink"'),
        );
      }
      expect(
        read('$android/values-v31/styles.xml'),
        contains('@color/shiori_background'),
      );
      expect(
        read('$android/drawable/launch_bookmark.xml'),
        contains('@color/shiori_launch_ink'),
      );
      for (final screen in ['Main', 'LaunchScreen']) {
        expect(
          read('ios/Runner/Base.lproj/$screen.storyboard'),
          contains('key="backgroundColor" name="LaunchPaper"'),
        );
      }
    },
  );

  for (final brightness in Brightness.values) {
    testWidgets('saved $brightness applies while local files are opening', (
      tester,
    ) async {
      final light = brightness == Brightness.light;
      final other = light ? Brightness.dark : Brightness.light;
      final dispatcher = tester.platformDispatcher;
      dispatcher.platformBrightnessTestValue = other;
      addTearDown(dispatcher.clearPlatformBrightnessTestValue);
      SharedPreferences.setMockInitialValues({
        'shiori_theme_mode_index_v1':
            (light ? ThemeMode.light : ThemeMode.dark).index,
        'shiori_palette_index_v1': BotanicalPalette.iris.index,
      });
      final gate = Completer<void>();
      prepare();
      await launch(tester, ruleReady: gate.future);
      store.opening.complete();
      await tester.pump();
      await tester.pump();
      expect(home.attempts, 0);
      final splash = find.byType(StartupScreen);
      final paper = find.descendant(
        of: splash,
        matching: find.byType(ColoredBox),
      );
      final expected = NouveauPalette.of(
        BotanicalPalette.iris,
        brightness,
      ).scheme;
      expect(tester.widget<ColoredBox>(paper.first).color, expected.surface);
      expect(
        tester
            .widget<LinearProgressIndicator>(
              find.byType(LinearProgressIndicator),
            )
            .color,
        expected.primary,
      );
      expect(SystemChrome.latestStyle!.statusBarIconBrightness, other);
      expect(
        SystemChrome.latestStyle!.systemNavigationBarIconBrightness,
        other,
      );
      gate.complete();
      home.response.complete(_empty);
      await tester.pumpAndSettle();
      expect(splash, findsNothing);
      expect(
        Theme.of(tester.element(find.byType(RootShell))).brightness,
        brightness,
      );
    });

    testWidgets(
      'Launch bookmark and first home use Coral Rose in $brightness',
      (tester) async {
        final dispatcher = tester.binding.platformDispatcher;
        dispatcher.platformBrightnessTestValue = brightness;
        addTearDown(dispatcher.clearPlatformBrightnessTestValue);
        final expected = NouveauPalette.of(
          BotanicalPalette.coralRose,
          brightness,
        ).scheme;
        prepare();
        await launch(tester);
        final splash = find.byType(StartupScreen);
        final paper = find.descendant(
          of: splash,
          matching: find.byType(ColoredBox),
        );
        expect(tester.widget<ColoredBox>(paper.first).color, expected.surface);
        expect(
          tester
              .widget<LinearProgressIndicator>(
                find.byType(LinearProgressIndicator),
              )
              .color,
          expected.primary,
        );
        store.opening.complete();
        await tester.pump();
        await tester.pump();
        final skeleton = find.byType(NouveauSpotlightSkeleton);
        expect(skeleton, findsOneWidget);
        final current = tester.element(skeleton).nouveau.scheme;
        expect(current.surface, expected.surface);
        expect(current.primary, expected.primary);
        expect(store.loadPaletteIndex(), isNull);
        home.response.complete(_empty);
        await tester.pumpAndSettle();
      },
    );
  }

  for (final index in [0, 1, 2, 3, -1, 99]) {
    testWidgets('Restore stored palette index $index on first home frame', (
      t,
    ) async {
      SharedPreferences.setMockInitialValues({
        'shiori_palette_index_v1': index,
      });
      prepare();
      await launch(t);
      store.opening.complete();
      await t.pump();
      await t.pump();
      final expected = switch (index) {
        0 => BotanicalPalette.celadon,
        1 => BotanicalPalette.iris,
        3 => BotanicalPalette.azure,
        _ => BotanicalPalette.coralRose,
      };
      expect(app.palette, expected);
      expect(t.element(find.byType(RootShell)).nouveauKind, expected);
      home.response.complete(_empty);
      await t.pumpAndSettle();
    });
  }

  testWidgets(
    'First frame is usable without storage, then cache is visible before HTTP completes',
    (t) async {
      SharedPreferences.setMockInitialValues({
        'shiori_cached_home_v1': jsonEncode(_cached),
        'shiori_app_language_v1': 'zh',
      });
      prepare();
      await launch(t);
      expect(find.byType(StartupScreen), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      expect(find.byType(RootShell), findsNothing);
      expect(home.attempts, 0);
      expect(updates.checks, 0);
      await t.pump(const Duration(seconds: 2));
      expect(store.attempts, 1);
      store.opening.complete();
      await t.pumpAndSettle();
      expect(find.byType(StartupScreen), findsNothing);
      expect(find.text('On the shelf'), findsOneWidget);
      expect(find.text('首页'), findsOneWidget);
      expect(home.attempts, 1);
      expect(updates.checks, 1);
      expect(app.homeLoading, isTrue);

      home.response.complete(_empty);
      await t.pumpAndSettle();
      expect(app.homeLoading, isFalse);
      expect(find.text('On the shelf'), findsOneWidget);
      expect(store.loadCachedHome()!.fresh.single.slug, 'cached');
      await app.setAppLanguage(AppLanguage.en);
      await t.pumpAndSettle();
      expect(store.attempts, 1);
      expect(home.attempts, 1);
      expect(updates.checks, 1);
    },
  );

  testWidgets(
    'a slow or failed feed keeps history one tap away without duplicate rows',
    (t) async {
      const saved = WatchProgress(
        slug: 'saved',
        infoUrl: 'https://example.invalid/info/saved',
        enTitle: 'Local episode',
        jpTitle: '',
        posterUrl: '',
        episodeNumber: 2,
        episodeWatchUrl: 'https://example.invalid/saved/2',
        positionSeconds: 100,
        durationSeconds: 1200,
        audio: AudioTrack.sub,
        updatedAtMs: 1,
      );
      SharedPreferences.setMockInitialValues({
        'shiori_progress_v1': WatchProgress.encodeMap({'saved': saved}),
      });
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(390, 844);
      addTearDown(t.view.reset);
      prepare();
      store.opening.complete();
      await launch(t);
      await t.pump();
      await t.pump();
      expect(find.byType(NouveauSpotlightSkeleton), findsOneWidget);
      expect(find.byType(ResumeBackdropCard), findsNothing);
      expect(find.byTooltip('Watch history').hitTestable(), findsOneWidget);
      expect(find.text('Latest updates'), findsOneWidget);
      // The filter can wrap below the heading, keeping the lazy grid just
      // below the viewport. Check its loading state, then restore the scroll
      // position before measuring how far down the retry action appears.
      final heading = t.element(find.text('Latest updates'));
      final scroll = Scrollable.of(heading).position;
      await Scrollable.ensureVisible(heading, alignment: .65);
      await t.pump();
      expect(find.byType(NouveauPosterSkeleton), findsWidgets);
      scroll.jumpTo(0);
      await t.pump();
      home.response.complete(_empty);
      await t.pumpAndSettle();
      expect(find.byType(NouveauSpotlightSkeleton), findsNothing);
      expect(find.byType(NouveauPosterSkeleton), findsNothing);
      expect(find.byType(ResumeBackdropCard), findsNothing);
      // The empty feed should not push the only retry action under the dock.
      t.view.physicalSize = const Size(384, 640);
      await t.pumpAndSettle();
      expect(t.getBottomRight(find.text('Retry')).dy, lessThan(540));
      expect(find.text('Could not load the home feed'), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
      await t.tap(find.byTooltip('Watch history'));
      await t.pumpAndSettle();
      expect(find.byType(ResumeBackdropCard), findsOneWidget);
      expect(find.text('Local episode'), findsOneWidget);
    },
  );

  testWidgets('An old empty cache still shows the skeleton until HTTP ends', (
    t,
  ) async {
    SharedPreferences.setMockInitialValues({
      'shiori_cached_home_v1': jsonEncode(_empty),
    });
    prepare();
    store.opening.complete();
    await launch(t);
    await t.pump();
    await t.pump();
    expect(find.byType(NouveauHomeSkeleton), findsOneWidget);
    expect(find.text('Could not load the home feed'), findsNothing);
    home.response.complete(_empty);
    await t.pumpAndSettle();
    expect(find.text('Could not load the home feed'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
    expect(home.attempts, 1);
  });

  testWidgets('A failed open is retryable without dispatching requests twice', (
    t,
  ) async {
    prepare();
    await launch(t);
    store.opening.completeError(StateError('sensitive local details'));
    await t.pumpAndSettle();
    expect(find.textContaining('sensitive'), findsNothing);
    expect(find.text('Retry'), findsOneWidget);
    expect(home.attempts, 0);
    store.opening = Completer<void>();
    await t.tap(find.text('Retry'));
    await t.pump();
    expect(find.byType(StartupScreen), findsOneWidget);
    expect(store.attempts, 2);
    store.opening.complete();
    await t.pump();
    await t.pump();
    expect(find.byType(NouveauHomeSkeleton), findsOneWidget);
    expect(find.text('Could not load the home feed'), findsNothing);
    expect(home.attempts, 1);
    expect(updates.checks, 1);
    home.response.complete(_cached);
    await t.pumpAndSettle();
    expect(find.text('On the shelf'), findsOneWidget);
  });

  testWidgets(
    'a custom URL from a different host cannot open an AniList route',
    (t) async {
      prepare();
      await launch(t);
      store.opening.complete();
      home.response.complete(_cached);
      await t.pumpAndSettle();
      for (final location in [
        'shiori://elsewhere/character/45',
        'shiori://guest@anilist/staff/45',
        'shiori://anilist:8080/character/45',
      ]) {
        await t.binding.defaultBinaryMessenger.handlePlatformMessage(
          SystemChannels.navigation.name,
          const JSONMethodCodec().encodeMethodCall(
            MethodCall('pushRouteInformation', {'location': location}),
          ),
          null,
        );
        await t.pumpAndSettle();
        expect(find.text('On the shelf'), findsOneWidget);
        expect(api.calls, isEmpty);
      }
    },
  );

  testWidgets(
    'Cold link and a second Android intent both wait for the same store',
    (t) async {
      prepare();
      api.respond = (query, variables) => {
        'profile': {
          'id': variables['id'],
          'name': {'full': 'Profile ${variables['id']}'},
          'credits': {'edges': []},
        },
      };
      await launch(t, link: 'shiori://anilist/character/281250');
      await t.binding.defaultBinaryMessenger.handlePlatformMessage(
        SystemChannels.navigation.name,
        const JSONMethodCodec().encodeMethodCall(
          const MethodCall('pushRouteInformation', {
            'location': 'https://anilist.co/staff/126963',
          }),
        ),
        null,
      );
      await t.pump();
      await t.pump(const Duration(milliseconds: 450));
      await t.pump();
      expect(api.calls, isEmpty);
      expect(store.attempts, 1);
      final activeSplash = find
          .byType(StartupScreen)
          .evaluate()
          .where((element) => ModalRoute.of(element)?.isCurrent == true);
      expect(activeSplash, hasLength(1));
      expect(
        find.byType(AniListProfileScreen, skipOffstage: false),
        findsNothing,
      );
      store.opening.complete();
      home.response.complete(_cached);
      await t.pumpAndSettle();
      int profileId() => t
          .widget<AniListProfileScreen>(find.byType(AniListProfileScreen))
          .initial
          .id;
      expect(profileId(), 126963);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(profileId(), 281250);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(find.byType(RootShell), findsOneWidget);
      expect(home.attempts, 1);
      expect(updates.checks, 1);
    },
  );

  testWidgets(
    'Reduced motion, small screens, and closing before storage is ready',
    (t) async {
      prepare();
      t.view.physicalSize = const Size(240, 160);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final dispatcher = t.binding.platformDispatcher;
      dispatcher.platformBrightnessTestValue = Brightness.dark;
      dispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(dispatcher.clearPlatformBrightnessTestValue);
      addTearDown(dispatcher.clearAccessibilityFeaturesTestValue);
      await launch(t);
      await t.pumpAndSettle();
      expect(find.byType(StartupScreen), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(t.binding.hasScheduledFrame, isFalse);
      await t.pumpWidget(const SizedBox.shrink());
      store.opening.complete();
      await t.pumpAndSettle();
      expect(home.attempts, 0);
      expect(updates.checks, 0);
      expect(t.takeException(), isNull);
    },
  );

  test(
    'Wrongly typed preferences do not prevent loading other fields',
    () async {
      SharedPreferences.setMockInitialValues({
        'shiori_palette_index_v1': 'bad',
        'shiori_theme_mode_index_v1': false,
        'shiori_anilist_auto_sync_v1': 3,
        'shiori_bookmarks_v1': false,
        'shiori_downloads_v1': 13,
        'shiori_cached_home_v1': jsonEncode(_cached),
        'shiori_app_language_v1': 'zh',
      });
      prepare();
      store.opening.complete();
      await app.bootstrap(fetchRemote: false);
      expect(app.appLanguage, AppLanguage.zh);
      expect(app.palette, BotanicalPalette.coralRose);
      expect(app.homeFeed!.fresh.single.slug, 'cached');
      expect(app.bookmarks, isEmpty);
      expect(app.downloads.allTasks, isEmpty);
    },
  );

  testWidgets(
    'Fresh install prompts for viewing mode once and persists the chosen mode',
    (t) async {
      prepare();
      await launch(t);
      store.opening.complete();
      home.response.complete(_empty);
      await t.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('first-launch-mode-dialog')),
        findsOneWidget,
      );
      expect(app.needsViewingModeSelection, isTrue);

      // Switch dialog UI to Chinese and pick Mainland mode.
      await t.tap(find.text('中文'));
      await t.pumpAndSettle();
      expect(find.text('选择追番模式'), findsOneWidget);

      await t.tap(find.text('大陆追番'));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('first-launch-mode-confirm')));
      await t.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('first-launch-mode-dialog')),
        findsNothing,
      );
      expect(app.viewingMode, ViewingMode.mainland);
      expect(app.needsViewingModeSelection, isFalse);
      expect(store.hasSavedMode(), isTrue);
      expect(store.loadMode().$1, ViewingMode.mainland);
    },
  );

  testWidgets(
    'Existing installations skip the first-launch viewing mode dialog',
    (t) async {
      SharedPreferences.setMockInitialValues({
        'shiori_cached_home_v1': jsonEncode(_cached),
      });
      prepare();
      await launch(t);
      store.opening.complete();
      home.response.complete(_cached);
      await t.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('first-launch-mode-dialog')),
        findsNothing,
      );
      expect(app.needsViewingModeSelection, isFalse);
    },
  );
}
