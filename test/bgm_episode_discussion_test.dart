import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shiori/data/bangumi_bridge.dart';
import 'package:shiori/data/bangumi_catalog.dart';
import 'package:shiori/data/title_index.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/state/bangumi_session.dart';
import 'package:shiori/ui/bangumi/common.dart';
import 'package:shiori/ui/bangumi/community.dart';
import 'package:shiori/ui/bangumi/episodes.dart';
import 'package:shiori/ui/bangumi/source_panel.dart';
import 'package:shiori_ui/shiori_ui.dart';

const _show = BangumiSubject(id: 15, name: 'Second season');
const _one = BangumiEpisode(
  id: 101,
  subjectId: 15,
  ep: 1,
  sort: 13,
  name: 'Start',
);
const _two = BangumiEpisode(
  id: 102,
  subjectId: 15,
  ep: 2,
  sort: 14,
  name: 'Journey',
);
const _three = BangumiEpisode(
  id: 103,
  subjectId: 15,
  ep: 3,
  sort: 15,
  name: 'Future title',
);
const _sp = BangumiEpisode(
  id: 201,
  subjectId: 15,
  type: 1,
  sort: 1,
  name: 'Bonus',
);
const _other = BangumiEpisode(id: 202, subjectId: 15, type: 1, sort: 2);
const _episodes = [_sp, _three, _two, _other, _one];
const _season = (subject: _show, episodes: _episodes);

class _FilterSubject extends BangumiSubject {
  _FilterSubject() : super(id: 15, name: 'Original title');
  int aliasReads = 0;

  @override
  List<String> get aliases {
    aliasReads++;
    return const [];
  }
}

class _Cache extends PublicCatalogCache {
  int reads = 0;
  @override
  Future<BangumiJson?> read(int id) async {
    reads++;
    return {
      'subject': _show.toJson(),
      'episodes': [for (final e in _episodes) e.toJson()],
    };
  }

  @override
  Future<void> write(int id, BangumiJson data) async {}
}

class _Api extends BangumiClient {
  final calls = <int>[];
  final cache = _Cache();
  late final app = AppController(
    bangumi: BangumiSession(client: this),
    catalogCache: cache,
  );
  Completer<void>? pending, metadata;
  int subjectRequests = 0;
  bool offline = false;

  @override
  Future<BangumiEpisode> episode(int id) async => _two;
  @override
  Future<BangumiSubject> subject(int id) async {
    subjectRequests++;
    await metadata?.future;
    throw StateError('Not connected');
  }

  @override
  Future<List<BangumiSubject>> recommendations(BangumiSubject subject) async =>
      [];

  @override
  Future<List<BangumiPost>> episodeComments(int episodeId) async {
    calls.add(episodeId);
    if (episodeId == 102) await pending?.future;
    if (offline) throw StateError('Not connected');
    return [
      BangumiPost.fromJson({
        'id': 1,
        'content': 'Notes $episodeId [spoiler]Twist[/spoiler]',
        'user': {'id': 1, 'username': 'reader'},
      }, siteUrl: 'https://bgm.tv/ep/$episodeId#post_1'),
    ];
  }

  Widget page({BangumiEpisode start = _one, BangumiRecord? record = _season}) =>
      BgmEpisodeDiscussion(controller: app, episode: start, record: record);

  Future<void> open(
    WidgetTester t,
    Widget child, {
    bool zh = false,
    double scale = 1,
  }) async {
    t.view.physicalSize = const Size(320, 568);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    addTearDown(app.dispose);
    await t.pumpWidget(
      MaterialApp(
        locale: (zh ? AppLanguage.zh : AppLanguage.en).locale,
        supportedLocales: AppLanguage.supportedLocales,
        localizationsDelegates: AppLanguage.localizationsDelegates,
        theme: buildNouveauTheme(
          BotanicalPalette.coralRose,
          zh ? Brightness.dark : Brightness.light,
        ),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: child,
      ),
    );
    if (metadata == null) {
      await t.pumpAndSettle();
    } else {
      await t.pump();
    }
  }

  void unchanged() {
    expect(app.bangumi.entry(15), isNull);
    expect(app.bangumi.pendingCount, 0);
    expect(app.progressFor(_show.slug), isNull);
    for (final e in _episodes) {
      expect(app.bangumi.episodeState(e.id), BangumiEpisodeState.none);
    }
  }
}

Future<void> _tap(WidgetTester t, Finder finder) async {
  await t.ensureVisible(finder);
  await t.pumpAndSettle();
  await t.tap(finder);
  await t.pumpAndSettle();
}

void _links(WidgetTester t, BangumiEpisode e) {
  expect(t.widget<BgmScaffold>(find.byType(BgmScaffold)).url, e.siteUrl);
  expect(t.widget<BgmWebAction>(find.byType(BgmWebAction)).url, e.siteUrl);
  expect(t.widget<BgmComments>(find.byType(BgmComments)).episode?.id, e.id);
}

void main() {
  testWidgets(
    'Numbered episode queries honor display numbers and duplicate editions',
    (t) async {
      final a = _Api();
      final episodes = [
        _one,
        _two,
        _three,
        _sp,
        for (final (i, n) in <double>[10, 11, 12, 12.5, 100, 112, 120].indexed)
          BangumiEpisode(id: 300 + i, subjectId: 15, ep: n, sort: n + 24),
        const BangumiEpisode(
          id: 400,
          subjectId: 15,
          ep: 12,
          sort: 37,
          nameCn: '另一版本',
        ),
        const BangumiEpisode(
          id: 401,
          subjectId: 15,
          ep: 5,
          sort: 29,
          name: 'EP12 revisited',
        ),
        const BangumiEpisode(id: 402, subjectId: 15, type: 2, sort: 1),
      ];
      await a.open(
        t,
        BgmEpisodeList(controller: a.app, subject: _show, episodes: episodes),
      );
      Future<void> search(String text, int count) async {
        await t.enterText(find.byType(TextField), text);
        await t.pumpAndSettle();
        expect(
          t.widget<BgmLabel>(find.byType(BgmLabel)).count,
          count,
          reason: text,
        );
      }

      await search('1', 10);
      await search('10', 2);
      await search('12', 6);
      await search('12.5', 1);
      await search('EP 12.5', 1);
      await search('EP 120', 1);
      for (final q in [
        '第十二话',
        '第１２話',
        '12集',
        '第 12 话',
        'Episode 012',
        '＃１２',
        'ＥＰ１２',
        'EP.12',
        'EP 12',
      ]) {
        await search(q, 2);
        expect(find.text('另一版本'), findsOneWidget);
      }
      await search('EP12', 3);
      expect(find.text('EP12 revisited'), findsOneWidget);
      await search('版本', 1);
      await search('第12话 桥', 0);
      await search('第36集', 0);
      await search('第1话', 1);
      expect(find.text('Start'), findsOneWidget);
      await _tap(t, find.text('Specials'));
      await search('第1话', 0);
      await search('SP 1', 1);
      await _tap(t, find.text('OP'));
      await search('EP 1', 0);
      await search('OP 1', 1);
      expect(find.byType(BgmEpisodePage), findsNothing);
      expect(a.calls, isEmpty);
      expect(a.subjectRequests, 0);
      a.unchanged();
    },
  );

  testWidgets(
    'Typing reuses playback details and picks up late title aliases',
    (t) async {
      final index = TitleIndex(
        load: () async => '15\t\t\t20250101\ttv\t\t\t\t列车\t\tEnglish title\t',
      );
      final app = AppController(titleIndex: index);
      addTearDown(app.dispose);
      final subject = _FilterSubject();
      await t.pumpWidget(
        MaterialApp(
          home: BgmEpisodeList(
            controller: app,
            subject: subject,
            episodes: [
              for (var i = 1; i <= 14; i++)
                BangumiEpisode(id: 100 + i, subjectId: 15, sort: i.toDouble()),
            ],
          ),
        ),
      );
      await t.pumpAndSettle();
      Future<void> search(String query) async {
        await t.enterText(find.byType(TextField), query);
        await t.pumpAndSettle();
      }

      final initial = subject.aliasReads;
      expect(initial, greaterThan(0));
      expect(find.text('Original title'), findsOneWidget);
      await search('1');
      await search('10');
      expect(subject.aliasReads, initial);
      await index.prepare();
      await search('EP12');
      expect(find.text('English title'), findsOneWidget);
      expect(find.text('EP 12'), findsOneWidget);
      expect(subject.aliasReads, initial + 1);
      await search('EP1');
      await _tap(t, find.byTooltip('Clear'));
      expect(subject.aliasReads, initial + 1);
      expect(t.widget<BgmLabel>(find.byType(BgmLabel)).count, 14);
    },
  );

  testWidgets(
    'Late replies cannot replace a new episode, its share URL or spoiler settings',
    (t) async {
      final a = _Api()..pending = Completer<void>();
      await a.open(t, a.page());
      _links(t, _one);
      expect(find.byTooltip('Share'), findsOneWidget);
      await _tap(t, find.text('Show spoilers'));
      expect(find.textContaining('Twist'), findsOneWidget);
      await t.tap(find.byTooltip('Next discussion · EP 2'));
      await t.pump();
      _links(t, _two);
      expect(find.textContaining('Notes 101'), findsNothing);
      expect(find.text('Future title'), findsNothing);
      await t.tap(find.byTooltip('Next discussion · EP 3'));
      await t.pumpAndSettle();
      _links(t, _three);
      a.pending!.complete();
      await t.pumpAndSettle();
      expect(find.textContaining('Notes 103'), findsOneWidget);
      expect(find.textContaining('Notes 102'), findsNothing);
      expect(find.textContaining('Twist'), findsNothing);
      expect(find.byTooltip('Next discussion'), findsOneWidget);
      expect(a.calls, [101, 102, 103]);
      a.unchanged();
    },
  );

  testWidgets(
    'Player stays on its chapter while discussion switches by exact ID, including SP',
    (t) async {
      final a = _Api();
      a.app.catalog.remember(_show, _episodes);
      var pauses = 0;
      await a.open(
        t,
        Scaffold(
          body: ListView(
            children: [
              BangumiSourcePanel(
                controller: a.app,
                detail: _show.playback(_episodes),
                slug: _show.slug,
                currentEpisode: 2,
                watchUrl: bangumiWatchUrl(15, 102, 2),
                beforeOpen: () async {
                  pauses++;
                },
              ),
            ],
          ),
        ),
        zh: true,
        scale: 1.5,
      );
      await _tap(t, find.text('第 2 话讨论'));
      _links(t, _two);
      expect(find.byTooltip('分享'), findsOneWidget);
      await _tap(t, find.byTooltip('选择分集讨论'));
      expect(find.text('Future title'), findsNothing);
      expect(find.text('Bonus'), findsNothing);
      await _tap(t, find.text('SP 1–2'));
      await _tap(t, find.widgetWithText(ChoiceChip, 'SP 1'));
      _links(t, _sp);
      expect(find.byTooltip('上一集讨论'), findsOneWidget);
      await _tap(t, find.byTooltip('下一集讨论 · SP 2'));
      _links(t, _other);
      await _tap(t, find.byTooltip('选择分集讨论'));
      await _tap(t, find.text('播放器 · EP 2'));
      _links(t, _two);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(find.text('第 2 话讨论'), findsOneWidget);
      expect(a.calls, [102, 201, 202, 102]);
      expect(pauses, 1);
      expect(a.subjectRequests, 0);
      expect(t.takeException(), isNull);
      a.unchanged();
    },
  );

  testWidgets('A pending player pause cannot open a previous episode', (
    t,
  ) async {
    final a = _Api();
    final pause = Completer<void>();
    final chapter = ValueNotifier(_one);
    addTearDown(chapter.dispose);
    a.app.catalog.remember(_show, _episodes);
    await a.open(
      t,
      Scaffold(
        body: SingleChildScrollView(
          child: ValueListenableBuilder<BangumiEpisode>(
            valueListenable: chapter,
            builder: (_, episode, _) {
              final n = episode.number.toInt();
              return BangumiSourcePanel(
                controller: a.app,
                detail: _show.playback(_episodes),
                slug: _show.slug,
                currentEpisode: n,
                watchUrl: bangumiWatchUrl(15, episode.id, n),
                beforeOpen: () => pause.future,
              );
            },
          ),
        ),
      ),
    );
    await _tap(t, find.text('EP 1 discussion'));
    chapter.value = _two;
    await t.pumpAndSettle();
    pause.complete();
    await t.pumpAndSettle();
    expect(a.calls, isEmpty);
    await _tap(t, find.text('EP 2 discussion'));
    _links(t, _two);
    expect(a.calls, [102]);
    a.unchanged();
  });

  testWidgets(
    'A slow season adds navigation without reloading or resetting an open discussion',
    (t) async {
      final a = _Api()..metadata = Completer<void>();
      await a.open(t, BgmEpisodePage(controller: a.app, id: 102));
      await t.tap(find.text('Episode discussion'));
      await t.pumpAndSettle();
      _links(t, _two);
      expect(find.byTooltip('Choose a discussion'), findsNothing);
      await _tap(t, find.text('Show spoilers'));
      a.metadata!.complete();
      await t.pumpAndSettle();
      expect(find.byTooltip('Choose a discussion'), findsOneWidget);
      expect(find.textContaining('Twist'), findsOneWidget);
      expect(a.calls, [102]);
      await _tap(t, find.byTooltip('Next discussion · EP 3'));
      _links(t, _three);
      expect(a.calls, [102, 103]);
      expect(a.cache.reads, 1);
      expect(a.subjectRequests, 1);
      a.unchanged();
    },
  );

  testWidgets(
    'A deep link keeps its cached season available during an outage',
    (t) async {
      final a = _Api()..offline = true;
      await a.open(t, BgmEpisodePage(controller: a.app, id: 102));
      await _tap(t, find.text('Episode discussion'));
      _links(t, _two);
      expect(find.byType(BgmMessage), findsOneWidget);
      a.offline = false;
      await _tap(t, find.byTooltip('Previous discussion · EP 1'));
      _links(t, _one);
      expect(find.textContaining('Notes 101'), findsOneWidget);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(find.text('Journey'), findsOneWidget);
      expect(a.cache.reads, 1);
      expect(a.subjectRequests, 1);
      expect(a.calls, [102, 101]);
      a.unchanged();
    },
  );

  testWidgets(
    'Missing, mixed, stale or ambiguous metadata leaves a single discussion',
    (t) async {
      final a = _Api();
      const invalid = <BangumiRecord?>[
        null,
        (subject: _show, episodes: [_one]),
        (subject: _show, episodes: [_two, _three]),
        (subject: _show, episodes: [_one, _one, _two]),
        (subject: BangumiSubject(id: 16), episodes: _episodes),
        (
          subject: _show,
          episodes: [
            _one,
            _two,
            BangumiEpisode(id: 10, subjectId: 16, sort: 3),
          ],
        ),
        (
          subject: _show,
          episodes: [
            _one,
            _two,
            BangumiEpisode(id: 114, subjectId: 15, sort: 1),
          ],
        ),
        (
          subject: _show,
          episodes: [_two, BangumiEpisode(id: 101, subjectId: 15, sort: 3)],
        ),
      ];
      final index = ValueNotifier(0);
      addTearDown(index.dispose);
      await a.open(
        t,
        ValueListenableBuilder<int>(
          valueListenable: index,
          builder: (_, i, _) => a.page(record: invalid[i]),
        ),
      );
      for (int i = 0; i < invalid.length; i++) {
        index.value = i;
        await t.pumpAndSettle();
        _links(t, _one);
        expect(find.byTooltip('Choose a discussion'), findsNothing);
        expect(find.byIcon(Icons.chevron_right_rounded), findsNothing);
      }
      expect(a.calls, [101]);
      a.unchanged();
    },
  );

  testWidgets(
    'Numbering gaps require deliberate selection and arrows stop at the ends',
    (t) async {
      final a = _Api();
      await a.open(
        t,
        a.page(record: (subject: _show, episodes: const [_three, _one])),
      );
      for (final direction in ['Previous', 'Next']) {
        final finder = find.ancestor(
          of: find.byTooltip('$direction discussion'),
          matching: find.byType(IconButton),
          matchRoot: true,
        );
        expect(t.widget<IconButton>(finder.first).onPressed, isNull);
      }
      await _tap(t, find.byTooltip('Choose a discussion'));
      await _tap(t, find.widgetWithText(ChoiceChip, 'EP 3'));
      _links(t, _three);
      expect(a.calls, [101, 103]);
      a.unchanged();
    },
  );

  testWidgets(
    'Compact large-text picker opens the selected range in a long season',
    (t) async {
      final a = _Api();
      final episodes = [
        for (int i = 1; i <= 85; i++)
          BangumiEpisode(id: 1000 + i, subjectId: 15, sort: i.toDouble()),
      ];
      await a.open(
        t,
        a.page(
          start: episodes[68],
          record: (subject: _show, episodes: episodes),
        ),
        scale: 1.8,
      );
      await _tap(t, find.byTooltip('Choose a discussion'));
      final chip = find.widgetWithText(ChoiceChip, 'EP 69');
      expect(t.widget<ChoiceChip>(chip).selected, isTrue);
      await _tap(t, find.widgetWithText(ChoiceChip, 'EP 61'));
      _links(t, episodes[60]);
      expect(a.calls, [1069, 1061]);
      expect(t.takeException(), isNull);
      a.unchanged();
    },
  );
}
