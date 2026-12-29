import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/data/title_index.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/state/bangumi_session.dart';
import 'package:shiori/ui/bangumi/hub.dart';
import 'package:shiori/ui/bangumi/shelf_pane.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'support/credential_fixture.dart';

const _book = BangumiEntry(
  subject: BangumiSubject(
    id: 17,
    type: 1,
    name: 'Star Notes',
    nameCn: '星见手札',
    eps: 48,
    volumes: 6,
  ),
  status: BangumiStatus.watching,
  progress: 24,
  volumeProgress: 2,
  rate: 8,
);
const _wish = BangumiEntry(
  subject: BangumiSubject(
    id: 18,
    type: 1,
    name: 'The Tide Post',
    nameCn: '海风邮局',
    volumes: 4,
  ),
  status: BangumiStatus.wish,
);
const _anime = BangumiEntry(
  subject: BangumiSubject(
    id: 19,
    type: 2,
    name: 'Star Notes TV',
    nameCn: '星见手札 动画',
    eps: 12,
  ),
  status: BangumiStatus.watching,
  progress: 3,
);

class _Api extends BangumiClient {
  final loads = <(int, int)>[];
  Completer<void>? pendingAnime;

  @override
  Future<BangumiUser> me({String? verifying}) async =>
      const BangumiUser(id: 21, username: 'example', nickname: 'Reader');

  @override
  Future<BangumiPage<BangumiEntry>> collections(
    String username, {
    BangumiStatus? status,
    int type = 2,
    int offset = 0,
    int limit = 24,
  }) async {
    loads.add((type, offset));
    if (type == 2 && pendingAnime != null) await pendingAnime!.future;
    final rows = switch (type) {
      1 => [_book, _wish],
      3 => [
        const BangumiEntry(
          subject: BangumiSubject(
            id: 109,
            type: 3,
            name: 'Original Soundtrack',
          ),
          status: BangumiStatus.watching,
        ),
      ],
      _ => [_anime],
    };
    return BangumiPage(
      items: rows.skip(offset).take(1).toList(),
      offset: offset,
      limit: 1,
      total: rows.length,
    );
  }
}

class _Fixture {
  final api = _Api();
  late final app = AppController(
    bangumi: BangumiSession(client: api),
    titleIndex: TitleIndex(load: () async => ''),
  );
  BangumiSession get session => app.bangumi;

  Future<void> mount(
    WidgetTester t, {
    Size size = const Size(390, 780),
    AppLanguage language = AppLanguage.en,
    double scale = 1,
    bool signedIn = false,
    bool hub = false,
  }) async {
    SharedPreferences.setMockInitialValues({});
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = size;
    addTearDown(t.view.reset);
    addTearDown(app.dispose);
    await t.runAsync(() async {
      await session.bootstrap(fetchRemote: false);
      await session.setAutoSync(false);
      if (signedIn) {
        await session.login('test-only-credential');
      } else {
        for (final item in [_anime, _wish, _book]) {
          await session.save(item);
        }
      }
    });
    await t.pumpWidget(
      MaterialApp(
        theme: buildNouveauTheme(BotanicalPalette.coralRose, Brightness.light),
        locale: language.locale,
        supportedLocales: AppLanguage.supportedLocales,
        localizationsDelegates: AppLanguage.localizationsDelegates,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: Scaffold(
          body: SafeArea(
            child: hub
                ? BangumiHub(controller: app, embedded: true)
                : BangumiShelfPane(controller: app),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
  }
}

Future<void> _tap(WidgetTester t, Finder target) async {
  await t.ensureVisible(target);
  await t.pumpAndSettle();
  await t.tap(target);
  await t.pumpAndSettle();
}

// Avoid pumpAndSettle while the anime request keeps a spinner mounted.
Future<void> _selectDuringSync(WidgetTester t, String type) async {
  await t.tap(find.byKey(const ValueKey('bgm-library-type-picker')));
  await t.pump();
  await t.pump(const Duration(milliseconds: 360));
  await t.tap(
    find.descendant(
      of: find.byType(PopupMenuItem<int>),
      matching: find.text(type),
    ),
  );
  await t.pump();
  await t.pump(const Duration(milliseconds: 360));
  await t.pump();
}

void main() {
  setUp(mockCredentials);
  const entry = ValueKey('bgm-bookshelf');

  testWidgets('Completed anime show totals without inventing episode marks', (
    t,
  ) async {
    final f = _Fixture();
    await f.mount(t, hub: true);
    final bars = find.byType(LinearProgressIndicator);
    final done = _anime.copyWith(status: BangumiStatus.completed, rate: 8);
    Future<void> save(BangumiEntry row) async {
      await f.session.save(row);
      await t.pumpAndSettle();
    }

    await save(done);
    expect(find.text('Completed · 3 / 12 · ★ 8'), findsOneWidget);
    expect(t.widget<LinearProgressIndicator>(bars).value, 3 / 12);

    await f.session.removeLocal(done.subjectId);
    final unmarked = done.copyWith(progress: 0);
    await save(unmarked);
    expect(find.text('Completed · 12 eps · ★ 8'), findsOneWidget);
    expect(bars, findsNothing);
    expect(f.session.entry(done.subjectId)!.progress, 0);

    await save(unmarked.copyWith(status: BangumiStatus.watching));
    expect(find.text('Watching · 0 / 12 · ★ 8'), findsOneWidget);
    expect(t.widget<LinearProgressIndicator>(bars).value, 0);

    for (final (eps, total, label) in [
      (1, 3, 'Completed · 1 ep · ★ 8'),
      (0, 17, 'Completed · ★ 8'),
      (0, 0, 'Completed · ★ 8'),
    ]) {
      final subject = BangumiSubject(
        id: done.subjectId,
        name: 'Other show',
        eps: eps,
        totalEpisodes: total,
      );
      await save(unmarked.copyWith(subject: subject));
      expect(find.text(label), findsOneWidget);
      expect(bars, findsNothing);
    }
    expect(f.api.loads, isEmpty);
  });

  testWidgets('a book progress bar always uses a matching unit and total', (
    t,
  ) async {
    final f = _Fixture();
    await f.mount(t);
    await _tap(t, find.byKey(entry));
    final bars = find.byType(LinearProgressIndicator);
    // The other book has no chapter total or recorded volume progress.
    expect(t.widget<LinearProgressIndicator>(bars).value, 24 / 48);
    for (final (chapters, eps, volumes, total, fraction) in [
      (0, 48, 2, 6, 2 / 6),
      (0, 0, 3, 4, 3 / 4),
      (8, 48, 0, 6, 8 / 48),
      (8, 48, 3, 4, 8 / 48),
      (8, 0, 3, 4, 3 / 4),
      (0, 48, 7, 6, 1.0),
      (0, 48, 3, 0, null),
      (8, 0, 0, 6, null),
      (8, 0, 3, 0, null),
    ]) {
      await f.session.save(
        _book.copyWith(
          subject: BangumiSubject(
            id: _book.subjectId,
            type: 1,
            name: _book.subject.name,
            eps: eps,
            volumes: total,
            totalEpisodes: 120,
          ),
        ),
        chaptersRead: chapters,
        volumesRead: volumes,
      );
      await t.pumpAndSettle();
      if (fraction == null) {
        expect(bars, findsNothing);
      } else {
        expect(t.widget<LinearProgressIndicator>(bars).value, fraction);
      }
      expect(find.textContaining('Vol. $volumes'), findsOneWidget);
    }
    expect(f.api.loads, isEmpty);
  });

  testWidgets(
    'a book saved locally is reachable without changing the watching tab',
    (t) async {
      final f = _Fixture();
      await f.mount(t);
      expect(find.text(_anime.subject.title), findsOneWidget);
      expect(find.text(_book.subject.title), findsNothing);
      await _tap(t, find.byKey(entry));
      expect(find.text(_book.subject.title), findsOneWidget);
      expect(find.text(_wish.subject.title), findsOneWidget);
      expect(find.text(_anime.subject.title), findsNothing);
      expect(
        find.byKey(const ValueKey('bgm-library-type-picker')),
        findsNothing,
      );
      await _tap(t, find.text('Reading'));
      expect(find.text(_wish.subject.title), findsNothing);
      expect(find.textContaining('Ch. 24 / 48'), findsOneWidget);
      expect(find.textContaining('Vol. 2 / 6'), findsOneWidget);
      await _tap(t, find.byTooltip('Edit collection'));
      await _tap(t, find.byKey(const ValueKey('bangumi-edit-reading')));
      await _tap(t, find.byKey(const ValueKey('bangumi-chapters-plus')));
      await _tap(t, find.byKey(const ValueKey('bangumi-save')));
      expect(find.textContaining('Ch. 25 / 48'), findsOneWidget);
      expect(f.session.entry(17)?.volumeProgress, 2);
      await t.pageBack();
      await t.pumpAndSettle();
      expect(find.text(_anime.subject.title), findsOneWidget);
      expect(find.text('Watching 1'), findsOneWidget);
      expect(f.api.loads, isEmpty);
    },
  );

  testWidgets(
    'manual sync fetches only books and clears a private filter on logout',
    (t) async {
      final f = _Fixture();
      await f.mount(t, signedIn: true);
      await _tap(t, find.byKey(entry));
      expect(f.api.loads, isEmpty);
      await _tap(t, find.text('Load from Bangumi'));
      expect(f.api.loads, [(1, 0)]);
      await _tap(t, find.text('Load more'));
      expect(f.api.loads, [(1, 0), (1, 1)]);
      expect(find.text(_wish.subject.title), findsOneWidget);
      await t.enterText(find.byType(TextField), 'Tide');
      await t.pumpAndSettle();
      expect(find.text(_book.subject.title), findsNothing);
      await f.session.logout();
      await t.pumpAndSettle();
      expect(find.text('Tide'), findsNothing);
      expect(find.text(_wish.subject.title), findsNothing);
      expect(find.text('Find titles'), findsOneWidget);
      expect(f.api.loads, [(1, 0), (1, 1)]);
    },
  );

  testWidgets(
    'compact bookshelf can be opened at large text and returned to a show',
    (t) async {
      final f = _Fixture();
      await f.mount(
        t,
        size: const Size(300, 500),
        scale: 1.6,
        language: AppLanguage.zh,
      );
      expect(find.byTooltip('书架'), findsOneWidget);
      await _tap(t, find.byKey(entry));
      expect(find.text('书架'), findsOneWidget);
      expect(find.textContaining('24 / 48 话'), findsOneWidget);
      await _tap(t, find.text('想读'));
      expect(find.textContaining('24 / 48 话'), findsNothing);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(find.byKey(entry), findsOneWidget);
      expect(t.takeException(), isNull);
      expect(f.api.loads, isEmpty);
    },
  );

  testWidgets(
    'opening books during an anime refresh still fetches the book collection once',
    (t) async {
      final f = _Fixture();
      await f.mount(t, signedIn: true);
      final first = f.api.pendingAnime = Completer<void>();
      await f.session.setAutoSync(true);
      await t.pump();
      expect(f.api.loads, [(2, 0)]);
      await t.tap(find.byKey(entry));
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      expect(
        find.descendant(
          of: find.byType(AppBar),
          matching: find.text('Bookshelf'),
        ),
        findsOneWidget,
      );
      expect(f.api.loads, [(2, 0)]);
      first.complete();
      await t.pumpAndSettle();
      expect(f.api.loads, [(2, 0), (1, 0)]);
      expect(find.text(_book.subject.title), findsOneWidget);
      expect(find.text(_anime.subject.title), findsNothing);
      expect(t.takeException(), isNull);
    },
  );

  for (final last in ['Books', 'Anime', 'Music']) {
    testWidgets(
      'during an anime refresh, only the last requested type ($last) loads',
      (t) async {
        final f = _Fixture();
        await f.mount(t, signedIn: true, hub: true);
        final first = f.api.pendingAnime = Completer<void>();
        await f.session.setAutoSync(true);
        await t.pump();
        await _selectDuringSync(t, 'Books');
        if (last != 'Books') await _selectDuringSync(t, last);
        expect(f.api.loads, [(2, 0)]);
        first.complete();
        await t.pumpAndSettle();
        expect(f.api.loads, [
          (2, 0),
          if (last == 'Books') (1, 0),
          if (last == 'Music') (3, 0),
        ]);
        final title = switch (last) {
          'Books' => _book.subject.title,
          'Music' => 'Original Soundtrack',
          _ => _anime.subject.title,
        };
        expect(find.text(title), findsOneWidget);
        expect(t.takeException(), isNull);
      },
    );
  }

  for (final stop in ['exit', 'pause', 'logout']) {
    testWidgets('a bookshelf waiting for anime to sync honors $stop', (
      t,
    ) async {
      final f = _Fixture();
      await f.mount(t, signedIn: true);
      final first = f.api.pendingAnime = Completer<void>();
      await f.session.setAutoSync(true);
      await t.pump();
      await t.tap(find.byKey(entry));
      await t.pump();
      await t.pump(const Duration(milliseconds: 420));
      expect(
        find.descendant(
          of: find.byType(AppBar),
          matching: find.text('Bookshelf'),
        ),
        findsOneWidget,
      );
      expect(f.api.loads, [(2, 0)]);
      if (stop == 'exit') await t.pageBack();
      if (stop == 'pause') await f.session.setAutoSync(false);
      if (stop == 'logout') await f.session.logout();
      await t.pump();
      await t.pump(const Duration(milliseconds: 440));
      first.complete();
      await t.pumpAndSettle();
      expect(f.api.loads, [(2, 0)]);
      if (stop == 'pause') {
        await _tap(t, find.text('Load from Bangumi'));
        expect(f.api.loads, [(2, 0), (1, 0)]);
      }
      expect(t.takeException(), isNull);
    });
  }
}
