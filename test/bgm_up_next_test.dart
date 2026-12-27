import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shiori/data/bangumi_airing.dart';
import 'package:shiori/data/bangumi_bridge.dart';
import 'package:shiori/data/bangumi_catalog.dart';
import 'package:shiori/data/title_index.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/state/bangumi_session.dart';
import 'package:shiori/ui/bangumi/episodes.dart';
import 'package:shiori/ui/bangumi/front.dart' show BangumiFront;
import 'package:shiori/ui/bangumi/up_next.dart';
import 'package:shiori/ui/sources/source_settings.dart';
import 'package:shiori_ui/shiori_ui.dart';

BangumiEntry _show(
  int id, {
  bool hidden = false,
  BangumiStatus status = BangumiStatus.watching,
}) => BangumiEntry(
  subject: BangumiSubject(id: id, name: 'Show $id'),
  isPrivate: hidden,
  status: status,
);

BangumiEpisode _ep(
  int n, {
  int? id,
  int subject = 1,
  int type = 0,
  String date = '2026-12-30',
}) => BangumiEpisode(
  id: id ?? subject * 100 + n,
  subjectId: subject,
  type: type,
  ep: n.toDouble(),
  airdate: date,
);

class _Api extends BangumiClient {
  @override
  Future<List<BangumiSubject>> relations(int id) async => [];
  @override
  Future<List<BangumiPerson>> characters(int subjectId) async => [];
  @override
  Future<List<BangumiPerson>> persons(int subjectId) async => [];
  @override
  Future<List<BangumiSubject>> recommendations(BangumiSubject subject) async =>
      [];

  final titles = <int>[], chapters = <int>[];
  final failures = <int>{};
  int active = 0, maxActive = 0;
  Completer<void>? gate;
  Completer<List<BangumiEpisode>>? firstLoad;

  @override
  Future<BangumiSubject> subject(int id) async {
    titles.add(id);
    active++;
    if (active > maxActive) maxActive = active;
    await gate?.future;
    active--;
    return _show(id).subject;
  }

  @override
  Future<List<BangumiEpisode>> episodes(int subjectId, {int? type}) async {
    chapters.add(subjectId);
    if (chapters.length == 1 && firstLoad != null) return firstLoad!.future;
    if (failures.contains(subjectId)) throw StateError('offline');
    return [_ep(1, subject: subjectId), _ep(2, subject: subjectId)];
  }
}

class _Session extends BangumiSession {
  _Session(this.rows, {this.signed = false}) : super(client: _Api());
  _Api get api => client as _Api;
  List<BangumiEntry> rows;
  final bool signed;
  final edits = <int>{}, stale = <int>{};
  final marks = <int, BangumiEpisodeState>{};
  final checked = <int>[];
  int _account = 1;
  @override
  int get epoch => _account;
  @override
  BangumiUser? get viewer => signed ? BangumiUser(id: epoch) : null;
  @override
  bool get authenticated => signed;
  @override
  List<BangumiEntry> entriesFor(int type) =>
      rows.where((e) => e.subject.type == type).toList();
  @override
  BangumiEntry? entry(int id) =>
      rows.where((e) => e.subjectId == id).firstOrNull;
  @override
  bool hasEpisodeHistory(int id) => !stale.contains(id);
  @override
  BangumiEpisodeState episodeState(int id) =>
      marks[id] ?? BangumiEpisodeState.none;
  @override
  bool pending(int id) => edits.contains(id);
  @override
  Future<void> refreshSubject(int subjectId, {bool manual = false}) async {
    if (!manual && (!signed || pending(subjectId))) return;
    expect(manual, isTrue);
    checked.add(subjectId);
    stale.remove(subjectId);
    notifyListeners();
  }

  void changeAccount() {
    _account++;
    rows = [_show(30), _show(31, hidden: true)];
    notifyListeners();
  }
}

class _Cache extends PublicCatalogCache {
  _Cache(this.episodes);
  final Map<int, List<BangumiEpisode>> episodes;
  @override
  Future<Map<String, dynamic>?> read(int id) async => !episodes.containsKey(id)
      ? null
      : {
          'subject': _show(id).subject.toJson(),
          'episodes': [for (final e in episodes[id]!) e.toJson()],
        };
  @override
  Future<void> write(int id, Map<String, dynamic> data) async {}
}

Future<void> _open(
  WidgetTester t,
  _Session session, {
  Map<int, List<BangumiEpisode>> saved = const {},
  DateTime Function()? now,
  bool front = false,
  Size size = const Size(390, 844),
  double scale = 1,
  AppLanguage language = AppLanguage.en,
}) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final app = AppController(
    bangumi: session,
    catalogCache: _Cache(saved),
    titleIndex: TitleIndex(load: () async => ''),
  );
  addTearDown(app.dispose);
  await t.pumpWidget(
    MaterialApp(
      locale: language.locale,
      supportedLocales: AppLanguage.supportedLocales,
      localizationsDelegates: AppLanguage.localizationsDelegates,
      theme: buildNouveauTheme(app.palette, Brightness.light),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: front
          ? Scaffold(
              body: BangumiFront(
                controller: app,
                onHistory: () {},
                onSearch: () {},
              ),
            )
          : BgmUpNextPage(
              app: app,
              now: now ?? () => DateTime.utc(2026, 12, 31, 15),
            ),
    ),
  );
  await t.pumpAndSettle();
}

void main() {
  testWidgets('Up next uses chapters saved while visiting guest details', (
    t,
  ) async {
    final session = _Session([_show(1)]);
    await _open(t, session);
    final page = t.widget<BgmUpNextPage>(find.byType(BgmUpNextPage));
    var homeChanges = 0;
    page.app.catalog.addListener(() => homeChanges++);
    expect(find.text('No episodes saved. Check for dates.'), findsOneWidget);
    await t.tap(find.text('Show 1'));
    await t.pumpAndSettle();
    expect(session.api.chapters, [1]);
    await t.pageBack();
    await t.pumpAndSettle();
    expect(find.text('2 to catch up on · EP 1, 2'), findsOneWidget);
    expect(session.api.chapters, [1]);
    expect(session.checked, isEmpty);
    expect(homeChanges, 0);
  });

  for (final (manual, failed) in [
    (false, false),
    (true, false),
    (true, true),
  ]) {
    testWidgets(
      'Late details preserve local edits (manual $manual, failed $failed)',
      (t) async {
        final session = _Session([
          _show(1).copyWith(progress: 1),
        ], signed: true);
        session.edits.add(1);
        session.marks[101] = BangumiEpisodeState.watched;
        final old = session.api.firstLoad = Completer<List<BangumiEpisode>>();
        await _open(t, session);
        await t.tap(find.text('Show 1'));
        await t.pump();
        await t.pump(const Duration(milliseconds: 450));
        expect(session.api.chapters, [1]);
        await t.pageBack();
        await t.pumpAndSettle();
        if (manual) {
          await t.tap(find.text('Check this page (1)'));
          await t.pumpAndSettle();
          expect(find.text('Play EP 2'), findsOneWidget);
        }
        if (failed) {
          old.completeError(StateError('offline'));
        } else {
          old.complete([_ep(1), _ep(7)]);
        }
        await t.pumpAndSettle();
        final app = t.widget<BgmUpNextPage>(find.byType(BgmUpNextPage)).app;
        final target = manual ? 2 : 7;
        expect(app.catalog.memory(1)?.episodes.last.number, target);
        // A late failure must not expire a successful manual check.
        expect((await app.catalog.fetch(1)).episodes.last.number, target);
        expect(find.text('Play EP $target'), findsOneWidget);
        expect(find.text('Local edits waiting to sync'), findsOneWidget);
        expect(session.api.chapters, manual ? [1, 1] : [1]);
        expect(session.checked, isEmpty);
      },
    );
  }

  test(
    'Unmarked main episodes use valid Japanese dates and explicit marks',
    () {
      final marks = {
        101: BangumiEpisodeState.watched,
        103: BangumiEpisodeState.watched,
        106: BangumiEpisodeState.wish,
        107: BangumiEpisodeState.dropped,
      };
      final page = BangumiAiring(
        entry: _show(1).copyWith(progress: 2),
        episodes: [
          _ep(3),
          _ep(2),
          _ep(1),
          _ep(4, date: '2027-01-01'),
          _ep(5, date: '2027-01-08'),
          _ep(6),
          _ep(7),
          _ep(8, date: ''),
          _ep(9, date: '2026-02-31'),
          _ep(10, type: 1),
          _ep(11, subject: 2),
          _ep(12),
          _ep(12, id: 1212),
          _ep(13, id: 132),
          _ep(14, id: 132),
          const BangumiEpisode(id: 115, ep: 8.5, airdate: '2026-11-12'),
          _ep(15, date: '2027-01-06'),
        ],
        today: bangumiDay(DateTime.parse('2026-12-31T23:00:00+08:00')).date,
        hasHistory: true,
        stateOf: (id) => marks[id] ?? BangumiEpisodeState.none,
      );
      expect(page.past, [2]);
      expect(page.play, 2);
      expect(page.scheduled, [4]);
      expect(page.next, (date: DateTime.utc(2027, 1, 6), number: 15));
    },
  );

  test('Server counts may include planned, dropped and special episodes', () {
    final page = BangumiAiring(
      entry: _show(1).copyWith(progress: 4),
      episodes: [_ep(1), _ep(2), _ep(3), _ep(4, type: 1), _ep(5)],
      today: DateTime.utc(2027),
      hasHistory: true,
      stateOf: (id) => switch (id) {
        101 || 104 => BangumiEpisodeState.watched,
        102 => BangumiEpisodeState.wish,
        103 => BangumiEpisodeState.dropped,
        _ => BangumiEpisodeState.none,
      },
    );
    expect(page.past, [5]);
    expect(page.play, 5);
  });

  test('Missing marks and ambiguous progress never infer a viewing gap', () {
    BangumiAiring evaluate({
      bool known = true,
      int progress = 0,
      int id = 102,
      int seconds = 30,
      String date = '2026-12-30',
      BangumiEpisodeState state = BangumiEpisodeState.none,
    }) => BangumiAiring(
      entry: _show(1).copyWith(progress: progress),
      episodes: [
        _ep(1),
        _ep(2, date: date),
        _ep(3, date: '2027-01-01'),
      ],
      today: DateTime.utc(2027),
      hasHistory: known,
      stateOf: (ep) => ep == 102 ? state : BangumiEpisodeState.none,
      progress: WatchProgress(
        slug: 'bgm:1',
        infoUrl: '',
        enTitle: '',
        jpTitle: '',
        posterUrl: '',
        episodeNumber: 2,
        episodeWatchUrl: bangumiWatchUrl(1, id, 2),
        positionSeconds: seconds,
        durationSeconds: 100,
        audio: AudioTrack.sub,
        updatedAtMs: 0,
        watchedEpisodes: const {1, 2},
      ),
    );
    for (final v in [evaluate(known: false), evaluate(progress: 1)]) {
      expect(v.historyKnown, isFalse);
      expect(v.past, isEmpty);
      expect(v.play, isNull);
      expect(v.scheduled, [3]);
    }
    expect(evaluate().play, 2);
    expect(evaluate().past, [1, 2]);
    expect(evaluate(id: 0).play, 1);
    expect(evaluate(id: 999).play, 1);
    expect(evaluate(seconds: 95).resume, isNull);
    final marked = evaluate(state: BangumiEpisodeState.watched, seconds: 85);
    expect(marked.past, [1]);
    expect(marked.resume, 2);
    expect(evaluate(state: BangumiEpisodeState.dropped).resume, isNull);
    expect(evaluate(date: '2027-01-01').resume, 2);
    expect(evaluate(date: '2027-01-02').resume, isNull);
    expect(evaluate(date: '').resume, isNull);
  });

  testWidgets(
    'Cached guest titles, episode actions and midnight need no request',
    (t) async {
      final session = _Session([
        _show(1, hidden: true),
        for (final status in BangumiStatus.values)
          if (status != BangumiStatus.watching)
            _show(10 + status.code, status: status),
      ]);
      var now = DateTime.utc(2026, 12, 31, 14, 59, 59);
      await _open(
        t,
        session,
        now: () => now,
        saved: {
          1: [_ep(1), _ep(2, date: '2026-12-31'), _ep(3, date: '2027-01-01')],
        },
      );
      await t.tap(find.byTooltip('About updates'));
      await t.pumpAndSettle();
      expect(find.textContaining('never shares your list'), findsOneWidget);
      await t.tap(find.text('Got it'));
      await t.pumpAndSettle();
      expect(find.text('Check this page (1)'), findsOneWidget);
      expect(find.text('Scheduled today · EP 2'), findsOneWidget);
      expect(find.text('Next date · Jan 1, 2027 · EP 3'), findsOneWidget);
      now = now.add(const Duration(seconds: 1));
      await t.pump(const Duration(seconds: 1));
      expect(find.text('2 to catch up on · EP 1, 2'), findsOneWidget);
      expect(find.text('Scheduled today · EP 3'), findsOneWidget);
      expect(find.text('Play EP 1'), findsOneWidget);
      await t.tap(find.text('Play EP 1'));
      await t.pumpAndSettle();
      expect(find.byType(SourceSettingsScreen), findsOneWidget);
      await t.pageBack();
      await t.pumpAndSettle();
      await t.tap(find.text('Episodes'));
      await t.pumpAndSettle();
      expect(find.byType(BgmEpisodeList), findsOneWidget);
      expect(session.api.titles, isEmpty);
      expect(session.checked, isEmpty);
    },
  );

  testWidgets(
    'Opt in to private shows, keep pending edits and retry offline rows',
    (t) async {
      final session = _Session([
        _show(1),
        _show(2, hidden: true),
        _show(3),
      ], signed: true);
      session.edits.add(1);
      session.stale.add(3);
      session.api.failures.add(1);
      await _open(
        t,
        session,
        saved: {
          1: [_ep(5)],
          3: [_ep(1, subject: 3)],
        },
      );
      expect(session.api.titles, isEmpty);
      expect(find.text('Episode marks need review'), findsOneWidget);
      expect(find.text('Show 2'), findsNothing);
      await t.tap(find.text('Check this page (2)'));
      await t.pumpAndSettle();
      expect(session.checked, [3]);
      expect(session.api.titles, unorderedEquals([1, 3]));
      expect(find.text('Check incomplete. Using saved data.'), findsOneWidget);
      expect(find.text('Play EP 5'), findsOneWidget);
      expect(find.text('Play EP 1'), findsOneWidget);
      await t.tap(find.byType(SwitchListTile));
      await t.pumpAndSettle();
      expect(session.checked, [3]);
      expect(session.api.titles, hasLength(2));
      await t.tap(find.text('Check this page (3)'));
      await t.pumpAndSettle();
      expect(session.checked, contains(2));
      expect(session.checked, isNot(contains(1)));
      expect(session.api.chapters, contains(2));
      session.changeAccount();
      await t.pumpAndSettle();
      expect(find.text('Show 30'), findsOneWidget);
      expect(find.text('Show 31'), findsNothing);
      expect(find.text('Play EP 5'), findsNothing);
      expect(find.text('Check this page (1)'), findsOneWidget);
    },
  );

  testWidgets(
    'Limit and page explicit checks, two in flight, stop scheduling',
    (t) async {
      final session = _Session([for (var i = 1; i <= 12; i++) _show(i)]);
      session.api.gate = Completer<void>();
      await _open(t, session);
      await t.tap(find.text('Check this page (10)'));
      await t.pumpAndSettle();
      expect(session.api.titles, [1, 2]);
      await t.tap(find.text('Stop 0/10'));
      session.api.gate!.complete();
      await t.pumpAndSettle();
      expect(session.api.titles, [1, 2]);
      expect(session.api.chapters, isEmpty);
      await t.tap(find.text('Check this page (10)'));
      await t.pumpAndSettle();
      expect(
        session.api.chapters,
        unorderedEquals([for (var i = 1; i <= 10; i++) i]),
      );
      expect(session.api.maxActive, 2);
      await t.tap(find.byTooltip('Next page'));
      await t.pumpAndSettle();
      expect(find.text('Show 11'), findsOneWidget);
      expect(session.api.titles, hasLength(12));
      await t.tap(find.text('Check this page (2)'));
      await t.pumpAndSettle();
      expect(session.api.chapters.skip(10), unorderedEquals([11, 12]));
    },
  );

  testWidgets('Account change invalidates an in-flight batch', (t) async {
    final session = _Session([_show(1), _show(2), _show(3)], signed: true);
    session.api.gate = Completer<void>();
    await _open(t, session);
    await t.tap(find.text('Check this page (3)'));
    await t.pumpAndSettle();
    session.changeAccount();
    session.api.gate!.complete();
    await t.pumpAndSettle();
    expect(session.api.titles, [1, 2]);
    expect(session.api.chapters, isEmpty);
    expect(find.text('Show 30'), findsOneWidget);
  });

  testWidgets('Home link and back during transition stop a check', (t) async {
    final session = _Session([_show(1), _show(2), _show(3)]);
    session.api.gate = Completer<void>();
    await _open(t, session, front: true);
    await t.tap(find.text('Up next'));
    await t.pumpAndSettle();
    await t.tap(find.text('Check this page (3)'));
    await t.pumpAndSettle();
    Navigator.of(t.element(find.byType(BgmUpNextPage))).pop();
    session.api.gate!.complete();
    await t.pumpAndSettle();
    expect(session.api.titles, [1, 2]);
    expect(session.api.chapters, isEmpty);
    expect(find.byType(BgmUpNextPage), findsNothing);
  });

  for (final size in [const Size(280, 600), const Size(1440, 900)]) {
    testWidgets('Chinese, large text at $size', (t) async {
      final session = _Session([
        _show(1),
        _show(2, hidden: true),
      ], signed: true);
      await _open(
        t,
        session,
        size: size,
        scale: 1.9,
        language: AppLanguage.zh,
        saved: {
          1: [_ep(1), _ep(2, date: '2027-01-01'), _ep(3, date: '2027-01-08')],
        },
      );
      expect(find.text('追番更新'), findsOneWidget);
      await t.scrollUntilVisible(
        find.text('看第 1 集'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('今天排期 · 第 2 集'), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  }
}
