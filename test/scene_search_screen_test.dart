import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shiori/data/scene_image.dart';
import 'package:shiori/data/scene_search.dart';
import 'package:shiori/data/title_index.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/bangumi/browse.dart';
import 'package:shiori/ui/bangumi/common.dart';
import 'package:shiori/ui/bangumi/detail.dart';
import 'package:shiori/ui/screens/anilist_media_detail_screen.dart';
import 'package:shiori/ui/screens/discover_screen.dart';
import 'package:shiori/ui/screens/scene_search_screen.dart';
import 'package:shiori/ui/widgets/scene_matches.dart';
import 'package:shiori_ui/shiori_ui.dart';

const _sample = SceneMatch(
  anilistId: 31,
  malId: 42,
  titleEnglish: 'Train at dusk',
  titleNative: '夕暮れの列車',
  titleChinese: '黄昏列车',
  episodeNumber: 7,
  episodeLabel: '7',
  similarity: .973,
  from: Duration(seconds: 80),
  at: Duration(seconds: 82),
  to: Duration(seconds: 85),
);

class _Service extends Fake implements SceneSearchClient {
  final requests = <({Uint8List bytes, CancelToken? token, bool trim})>[];
  final replies = <Completer<List<SceneMatch>>>[];

  @override
  Future<List<SceneMatch>> search(
    Uint8List image, {
    CancelToken? cancelToken,
    bool cutBorders = true,
  }) {
    requests.add((bytes: image, token: cancelToken, trim: cutBorders));
    final pending = Completer<List<SceneMatch>>();
    replies.add(pending);
    return pending.future;
  }
}

class _Navigation extends NavigatorObserver {
  MaterialPageRoute? destination;
  @override
  void didPush(Route route, Route? previousRoute) {
    if (route is MaterialPageRoute && previousRoute != null) {
      destination = route;
    }
  }
}

class _App extends AppController {
  _App(this.isMainland, String index)
    : super(titleIndex: TitleIndex(load: () async => index));

  @override
  final bool isMainland;
}

void main() {
  late Uint8List png;
  late _Navigation navigation;
  late _Service service;
  setUpAll(() async {
    final recorder = ui.PictureRecorder();
    Canvas(recorder).drawColor(Colors.teal, BlendMode.src);
    final picture = recorder.endRecording();
    final image = await picture.toImage(32, 18);
    png = (await image.toByteData(
      format: ui.ImageByteFormat.png,
    ))!.buffer.asUint8List();
    image.dispose();
    picture.dispose();
  });

  Future<void> mount(
    WidgetTester tester, {
    Future<Uint8List?> Function()? pick,
    bool mainland = false,
    bool compact = false,
    String index = '',
  }) async {
    final app = _App(mainland, index);
    service = _Service();
    navigation = _Navigation();
    addTearDown(app.dispose);
    if (compact) {
      await tester.binding.setSurfaceSize(const Size(320, 682));
      addTearDown(() => tester.binding.setSurfaceSize(null));
    }
    await tester.pumpWidget(
      MaterialApp(
        navigatorObservers: [navigation],
        theme: buildNouveauTheme(
          BotanicalPalette.coralRose,
          compact ? Brightness.dark : Brightness.light,
        ),
        locale: mainland ? AppLanguage.zh.locale : AppLanguage.en.locale,
        localizationsDelegates: AppLanguage.localizationsDelegates,
        supportedLocales: AppLanguage.supportedLocales,
        home: Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(compact ? 1.8 : 1)),
            child: SceneSearchScreen(
              controller: app,
              client: service,
              pick: pick ?? () async => png,
            ),
          ),
        ),
      ),
    );
  }

  Future<void> tap(WidgetTester tester, String text) async {
    final target = find.text(text).first;
    await tester.ensureVisible(target);
    await tester.pump();
    await tester.tap(target);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 360));
  }

  testWidgets(
    'preview requires an explicit search, cancels, ignores a late reply and filters adult frames',
    (tester) async {
      await mount(tester);
      expect(service.requests, isEmpty);
      await tap(tester, 'Choose an anime screenshot');
      expect(service.requests, isEmpty);
      expect(find.bySemanticsLabel('Screenshot preview'), findsOneWidget);
      await tap(tester, 'Trim black borders');
      await tap(tester, 'Find matches');
      expect(service.requests.single.bytes, same(png));
      expect(service.requests.single.trim, isFalse);
      expect(find.byType(SceneMatchSkeleton), findsWidgets);
      await tap(tester, 'Cancel');
      expect(service.requests.single.token!.isCancelled, isTrue);
      await tap(tester, 'Find matches');
      service.replies[0].complete([]);
      await tester.pump();
      expect(find.byType(SceneMatchSkeleton), findsWidgets);
      service.replies.last.complete(const [
        SceneMatch(
          anilistId: 44,
          titleEnglish: 'Excluded',
          similarity: .995,
          from: Duration.zero,
          at: Duration.zero,
          to: Duration.zero,
          isAdult: true,
        ),
        _sample,
      ]);
      await tester.pumpAndSettle();
      expect(find.text('Excluded'), findsNothing);
      expect(find.text('Train at dusk'), findsOneWidget);
      expect(find.text('Episode 7 · 01:22'), findsOneWidget);
      expect(find.text('97.3% similarity'), findsOneWidget);
      await tap(tester, 'Back to preview');
      expect(service.requests, hasLength(2));
      expect(find.text('Trim black borders'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('cancelled pick, invalid image and unsafe link stay local', (
    tester,
  ) async {
    var count = 0;
    await mount(
      tester,
      pick: () async {
        if (++count == 1) return null;
        throw const SceneImageException(SceneImageIssue.tooLarge);
      },
    );
    await tap(tester, 'Choose an anime screenshot');
    expect(find.text('Find matches'), findsNothing);
    await tap(tester, 'Choose an anime screenshot');
    expect(find.textContaining('megapixels'), findsOneWidget);
    await tap(tester, 'Use an image link');
    await tester.enterText(find.byType(TextField), 'http://127.0.0.1/private');
    await tap(tester, 'Load preview');
    expect(find.textContaining('public HTTPS link'), findsOneWidget);
    expect(find.textContaining('private'), findsNothing);
    expect(service.requests, isEmpty);
  });

  testWidgets('quota failure offers manual retry and disposal cancels it', (
    tester,
  ) async {
    await mount(tester);
    await tap(tester, 'Choose an anime screenshot');
    await tap(tester, 'Find matches');
    service.replies.single.completeError(
      const SceneSearchFailure(SceneSearchIssue.quota),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('quota'), findsOneWidget);
    expect(service.requests, hasLength(1));
    await tap(tester, 'Find matches');
    await tester.pumpWidget(const SizedBox.shrink());
    expect(service.requests.last.token!.isCancelled, isTrue);
    service.replies.last.complete([_sample]);
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  for (final (action, mainland, known) in [
    ('Bangumi', true, true),
    ('Bangumi', true, false),
    ('AniList', false, false),
    ('Find streams', false, false),
  ]) {
    testWidgets(
      '$action forwards a matching frame to the correct catalog (indexed=$known)',
      (tester) async {
        await mount(
          tester,
          mainland: mainland,
          compact: true,
          index: known ? '19\t31\t42\t20250708\ttv\t\t\t\t黄昏列车' : '',
        );
        await tap(tester, mainland ? '选择动画截图' : 'Choose an anime screenshot');
        await tap(tester, mainland ? '开始识别' : 'Find matches');
        service.replies.single.complete([_sample]);
        await tester.pumpAndSettle();
        expect(find.text(mainland ? '黄昏列车' : 'Train at dusk'), findsOneWidget);
        if (mainland) expect(find.text('搜片源'), findsNothing);
        final target = find.text(action).first;
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.tap(target);
        // Inspect the selected route before building any external catalog.
        await tester.idle();
        final destination = navigation.destination!.builder(
          tester.element(target),
        );
        if (mainland && known) {
          expect((destination as BangumiDetailScreen).id, 19);
        } else if (mainland) {
          final browse = (destination as BgmScaffold).child as BgmBrowse;
          expect(browse.initialQuery, '夕暮れの列車');
        } else if (action == 'AniList') {
          expect((destination as AniListMediaDetailScreen).mediaId, 31);
        } else {
          final safe = (destination as NouveauPage).body as SafeArea;
          final browse = safe.child as DiscoverScreen;
          expect(browse.initialQuery, 'Train at dusk');
          expect(browse.aniListOrigin, (id: 31, malId: 42));
        }
        expect(tester.takeException(), isNull);
      },
    );
  }
}
