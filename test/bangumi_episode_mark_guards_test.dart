import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/state/bangumi_session.dart';
import 'package:shiori/ui/bangumi/episodes.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'support/credential_fixture.dart';
import 'support/shiori_fonts.dart';

const _viewer = BangumiUser(id: 9, username: 'minato', nickname: 'Minato');
const _show = BangumiSubject(
  id: 15,
  name: 'Harbor Signal',
  nameCn: '海港灯号',
  type: 2,
  eps: 3,
);
final _episodes = [
  for (var i = 1; i <= 3; i++)
    BangumiEpisode(
      id: 100 + i,
      subjectId: 15,
      sort: i.toDouble(),
      ep: i.toDouble(),
      name: 'Episode $i',
      nameCn: i == 1 ? '第一班渡轮' : '海风第 $i 话',
      airdate: '2025-07-0$i',
      duration: '24m',
    ),
];

class _SpySession extends BangumiSession {
  _SpySession(BangumiClient client) : super(client: client);

  int setEpisodesCalls = 0;
  Completer<void>? holdWrite;
  Completer<void> writeStarted = Completer<void>();

  @override
  Future<void> setEpisodes(
    BangumiSubject subject,
    List<BangumiEpisode> episodes,
    BangumiEpisodeState state,
  ) async {
    setEpisodesCalls++;
    if (holdWrite != null) {
      if (!writeStarted.isCompleted) writeStarted.complete();
      await holdWrite!.future;
    }
    await super.setEpisodes(subject, episodes, state);
  }
}

class _Harness {
  _Harness() {
    final dio = Dio();
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (request, handler) {
          final path = request.uri.path;
          final data = switch (path) {
            '/v0/me' => _viewer.toJson(),
            '/v0/subjects/15' => _show.toJson(),
            '/v0/users/minato/collections/15' => null,
            _ => {'data': [], 'total': 0},
          };
          handler.resolve(
            Response(
              requestOptions: request,
              statusCode: path == '/v0/users/minato/collections/15' ? 404 : 200,
              data: data,
            ),
          );
        },
      ),
    );
    session = _SpySession(BangumiClient(dio: dio));
    app = AppController(bangumi: session);
    addTearDown(() => dio.close(force: true));
    addTearDown(app.dispose);
  }

  late final _SpySession session;
  late final AppController app;

  Future<void> login() async {
    await session.bootstrap(fetchRemote: false);
    await session.setAutoSync(false);
    await session.login('fixture-token');
  }

  Future<void> open(
    WidgetTester t,
    Widget page, {
    Size size = const Size(390, 844),
    double textScale = 1.0,
    bool chinese = true,
    bool loggedIn = false,
  }) async {
    if (loggedIn) {
      await t.runAsync(login);
    } else {
      await t.runAsync(() async {
        await session.bootstrap(fetchRemote: false);
        await session.setAutoSync(false);
      });
    }
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        locale: (chinese ? AppLanguage.zh : AppLanguage.en).locale,
        supportedLocales: AppLanguage.supportedLocales,
        localizationsDelegates: AppLanguage.localizationsDelegates,
        theme: buildNouveauTheme(BotanicalPalette.coralRose, Brightness.light),
        builder: (ctx, child) => MediaQuery(
          data: MediaQuery.of(
            ctx,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: page,
      ),
    );
    await t.pumpAndSettle();
  }
}

void main() {
  setUpAll(() async {
    PackageInfo.setMockInitialValues(
      appName: 'Shiori',
      packageName: 'test',
      version: '1',
      buildNumber: '1',
      buildSignature: '',
    );
    await loadShioriFonts();
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    mockCredentials();
  });

  testWidgets(
    'Rapid double-taps on segmented status pill issue one write and disable pill while busy',
    (t) async {
      final h = _Harness();
      await h.open(
        t,
        BgmEpisodePage(
          controller: h.app,
          id: 101,
          initial: _episodes.first,
          record: (subject: _show, episodes: _episodes),
        ),
      );

      final pillFinder = find.byType(PrismSegmentedPill<BangumiEpisodeState>);
      expect(
        t.widget<PrismSegmentedPill<BangumiEpisodeState>>(pillFinder).enabled,
        isTrue,
      );

      h.session.holdWrite = Completer<void>();
      h.session.writeStarted = Completer<void>();
      final watched = find.text('看过');
      await t.tap(watched);
      await t.tap(watched, warnIfMissed: false);
      await t.pump();
      for (var i = 0; i < 40 && !h.session.writeStarted.isCompleted; i++) {
        await t.pump(const Duration(milliseconds: 16));
      }

      expect(h.session.writeStarted.isCompleted, isTrue);
      expect(h.session.setEpisodesCalls, 1);
      expect(
        t.widget<PrismSegmentedPill<BangumiEpisodeState>>(pillFinder).enabled,
        isFalse,
      );
      expect(find.byType(NouveauProgressBar), findsOneWidget);

      // Even invoking onChanged directly while busy must not double-write.
      t
          .widget<PrismSegmentedPill<BangumiEpisodeState>>(pillFinder)
          .onChanged(BangumiEpisodeState.wish);
      await t.pump();
      expect(h.session.setEpisodesCalls, 1);

      h.session.holdWrite!.complete();
      await t.pumpAndSettle();

      expect(
        t.widget<PrismSegmentedPill<BangumiEpisodeState>>(pillFinder).enabled,
        isTrue,
      );
      expect(h.session.episodeState(101), BangumiEpisodeState.watched);
      expect(find.byType(NouveauProgressBar), findsNothing);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'No-op mark skips redundant writes when episode state already matches and entry exists',
    (t) async {
      final h = _Harness();
      await h.open(
        t,
        BgmEpisodePage(
          controller: h.app,
          id: 101,
          initial: _episodes.first,
          record: (subject: _show, episodes: _episodes),
        ),
      );
      await t.runAsync(
        () => h.session.setEpisodes(_show, [
          _episodes.first,
        ], BangumiEpisodeState.watched),
      );
      await t.pumpAndSettle();
      h.session.setEpisodesCalls = 0;

      final pillFinder = find.byType(PrismSegmentedPill<BangumiEpisodeState>);
      t
          .widget<PrismSegmentedPill<BangumiEpisodeState>>(pillFinder)
          .onChanged(BangumiEpisodeState.watched);
      await t.pumpAndSettle();
      expect(h.session.setEpisodesCalls, 0);

      // Same no-op check via BgmEpisodeList row menu.
      await h.open(
        t,
        BgmEpisodeList(
          key: UniqueKey(),
          controller: h.app,
          subject: _show,
          episodes: _episodes,
        ),
      );
      final rowFinder = find.byType(NouveauEpisodeRow<int>).first;
      t
          .widget<NouveauEpisodeRow<int>>(rowFinder)
          .onSelected(BangumiEpisodeState.watched.index);
      await t.pumpAndSettle();
      expect(h.session.setEpisodesCalls, 0);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'Rapid batch mark taps open one confirmation dialog and cancel cleanly on account switch',
    (t) async {
      final h = _Harness();
      await h.open(
        t,
        BgmEpisodeList(controller: h.app, subject: _show, episodes: _episodes),
      );

      final lastRow = find.byType(NouveauEpisodeRow<int>).last;
      t.widget<NouveauEpisodeRow<int>>(lastRow).onSelected(-1);
      t.widget<NouveauEpisodeRow<int>>(lastRow).onSelected(-1);
      await t.pump();
      await t.pump(const Duration(milliseconds: 350));

      expect(find.text('标记为看过'), findsOneWidget);
      expect(find.text('确认'), findsOneWidget);
      expect(h.session.setEpisodesCalls, 0);

      // Switch account epoch while the confirmation dialog is open.
      await t.runAsync(() => h.session.logout());
      await t.tap(find.text('确认'));
      await t.pumpAndSettle();

      expect(h.session.setEpisodesCalls, 0);
      expect(find.byType(NouveauProgressBar), findsNothing);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'Mid-dialog account switch during tracking prompt skips episode write',
    (t) async {
      final h = _Harness();
      await h.open(
        t,
        BgmEpisodePage(
          controller: h.app,
          id: 101,
          initial: _episodes.first,
          record: (subject: _show, episodes: _episodes),
        ),
        loggedIn: true,
      );

      await t.tap(find.text('看过'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 350));
      expect(find.byType(NouveauGlassBottomSheet), findsOneWidget);

      await t.runAsync(() => h.session.logout());
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      expect(find.text('账号已变更，请重新打开'), findsOneWidget);

      await t.tap(find.text('关闭'));
      await t.pumpAndSettle();
      expect(h.session.setEpisodesCalls, 0);
      expect(
        t
            .widget<PrismSegmentedPill<BangumiEpisodeState>>(
              find.byType(PrismSegmentedPill<BangumiEpisodeState>),
            )
            .enabled,
        isTrue,
      );
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'Episode status pill wraps cleanly at 320px and 2.0x text scale',
    (t) async {
      final h = _Harness();
      await h.open(
        t,
        BgmEpisodePage(
          controller: h.app,
          id: 101,
          initial: _episodes.first,
          record: (subject: _show, episodes: _episodes),
        ),
        size: const Size(320, 640),
        textScale: 2.0,
      );

      for (final label in ['未标记', '想看', '看过', '抛弃']) {
        expect(find.text(label), findsOneWidget);
      }
      expect(t.takeException(), isNull);
    },
  );
}
