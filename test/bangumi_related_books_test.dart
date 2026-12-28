import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/data/bangumi_catalog.dart';
import 'package:shiori/data/title_index.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/state/bangumi_session.dart';
import 'package:shiori/ui/bangumi/detail.dart';
import 'package:shiori/ui/reading/book_finder.dart';
import 'package:shiori_ui/shiori_ui.dart';

const _show = BangumiSubject(
  id: 12,
  type: 2,
  name: '星の観測手帳',
  nameCn: '星见手札',
  platform: 'TV',
  relation: '动画',
  date: '2025-02-09',
  summary: '在镇上的旧天文台，一群学生发现了几本记录星空的手札。',
);
const _book = BangumiSubject(
  id: 42,
  type: 1,
  name: '星の観測手帳',
  nameCn: '星见手札',
  platform: '漫画',
  relation: '书籍',
  date: '2020-04-11',
);
const _art = BangumiSubject(
  id: 33,
  type: 1,
  name: '星の観測手帳 公式ビジュアルガイド',
  nameCn: '星见手札 官方视觉指南',
  relation: '画集',
);
const _shorts = BangumiSubject(
  id: 51,
  type: 1,
  name: '星の観測手帳 夏の夜',
  nameCn: '星见手札 夏夜篇',
  relation: '番外篇',
);
const _music = BangumiSubject(
  id: 62,
  type: 3,
  name: 'Soundtrack',
  relation: '书籍',
);
const _rows = [
  _art,
  _music,
  _show,
  _shorts,
  _book,
  _book,
  BangumiSubject(id: 70, type: 1, name: 'Restricted', nsfw: true),
  BangumiSubject(id: 71, type: 1, name: 'Locked', locked: true),
  BangumiSubject(id: 0, type: 1, name: 'No id'),
];

class _Api extends BangumiClient {
  final requests = <int>[];
  final subjects = <int>[];
  List<BangumiSubject> rows = _rows;
  bool fail = false;
  Completer<void>? wait;
  @override
  Future<BangumiSubject> subject(int id) async {
    subjects.add(id);
    return _rows.firstWhere((v) => v.id == id);
  }

  @override
  Future<List<BangumiSubject>> relations(int id) async {
    requests.add(id);
    await wait?.future;
    if (fail) throw StateError('offline');
    return rows;
  }

  @override
  Future<List<BangumiEpisode>> episodes(int subjectId, {int? type}) async => [];
  @override
  Future<List<BangumiPerson>> characters(int subjectId) async => [];
  @override
  Future<List<BangumiPerson>> persons(int subjectId) async => [];
  @override
  Future<List<BangumiSubject>> recommendations(BangumiSubject subject) async =>
      [];
}

class _Cache extends PublicCatalogCache {
  @override
  Future<Map<String, dynamic>?> read(int id) async => null;
  @override
  Future<void> write(int id, Map<String, dynamic> value) async {}
}

class _Fixture {
  final api = _Api();
  late final app = AppController(
    bangumi: BangumiSession(client: api),
    catalogCache: _Cache(),
    titleIndex: TitleIndex(load: () async => ''),
  );

  Future<void> mount(
    WidgetTester t, {
    BangumiSubject subject = _show,
    AppLanguage lang = AppLanguage.en,
    Size size = const Size(390, 780),
    double scale = 1,
  }) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = size;
    addTearDown(t.view.reset);
    addTearDown(app.dispose);
    SharedPreferences.setMockInitialValues({});
    await t.runAsync(() async => app.bootstrap(fetchRemote: false));
    await t.pumpWidget(
      MaterialApp(
        theme: buildNouveauTheme(app.palette, Brightness.light),
        locale: lang.locale,
        supportedLocales: AppLanguage.supportedLocales,
        localizationsDelegates: AppLanguage.localizationsDelegates,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: BangumiDetailScreen(
          controller: app,
          id: subject.id,
          initial: subject,
        ),
      ),
    );
    await _frames(t);
  }
}

Future<void> _frames(WidgetTester t) async {
  await t.pump();
  await t.pump(const Duration(milliseconds: 480));
  await t.pump(const Duration(milliseconds: 150));
}

Future<void> _tap(WidgetTester t, Finder target) async {
  await t.ensureVisible(target);
  await _frames(t);
  await t.tap(target);
  await _frames(t);
}

void main() {
  setUpAll(
    () => PackageInfo.setMockInitialValues(
      appName: 'Shiori',
      packageName: 'io.shiori.nouveau.shiori',
      version: '0.0.9',
      buildNumber: '1',
      buildSignature: '',
    ),
  );

  testWidgets(
    'filter by media across relationship labels and open the chosen ID',
    (t) async {
      final f = _Fixture();
      await f.mount(t);
      expect(f.api.requests.length, lessThanOrEqualTo(1));
      await _tap(t, find.text('Related books'));
      expect(f.api.requests, [12]);
      expect(find.text(_book.title), findsOneWidget);
      expect(find.text(_art.title), findsOneWidget);
      expect(find.text(_shorts.title), findsOneWidget);
      for (final name in ['Restricted', 'Locked', 'No id', 'Soundtrack']) {
        expect(find.text(name), findsNothing);
      }
      expect(
        t.getTopLeft(find.text(_book.title)).dy,
        lessThan(t.getTopLeft(find.text(_art.title)).dy),
      );
      expect(f.api.subjects, [12]);
      await _tap(t, find.text(_book.title));
      expect(f.api.subjects, [12, 42]);
      expect(find.byType(BookFinderButton), findsOneWidget);
      expect(find.text('Related anime'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'a failed lookup is retryable, successful data is shared with the shelf',
    (t) async {
      final f = _Fixture();
      f.api.fail = true;
      await f.mount(t);
      await _tap(t, find.text('Related books'));
      expect(f.api.requests, [12]);
      f.api.fail = false;
      await _tap(t, find.byTooltip('Retry'));
      expect(f.api.requests, [12, 12]);
      expect(find.text(_book.title), findsOneWidget);
      await t.pageBack();
      await _frames(t);
      await _tap(t, find.text('Related books'));
      expect(f.api.requests, [12, 12]);
      await t.pageBack();
      await _frames(t);
      await t.scrollUntilVisible(
        find.text('Related titles'),
        260,
        scrollable: find.byType(Scrollable).first,
      );
      await _frames(t);
      expect(f.api.requests, [12, 12]);
      expect(find.text(_music.title), findsOneWidget);
    },
  );

  testWidgets('a book can open a confirmed anime even at large type', (
    t,
  ) async {
    final f = _Fixture();
    await f.mount(
      t,
      subject: _book,
      lang: AppLanguage.zh,
      size: const Size(280, 530),
      scale: 1.8,
    );
    await _tap(t, find.text('关联动画'));
    expect(f.api.requests, [42]);
    expect(find.text(_show.title), findsOneWidget);
    expect(find.text(_art.title), findsNothing);
    await _tap(t, find.text(_show.title));
    expect(f.api.subjects, [42, 12]);
    await _frames(t);
    expect(find.text('关联书籍'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets(
    'reopening the shortcut joins a pending read and ignores a popped page',
    (t) async {
      final f = _Fixture();
      f.api.wait = Completer<void>();
      await f.mount(t);
      await _tap(t, find.text('Related books'));
      expect(f.api.requests, [12]);
      await t.pageBack();
      await _frames(t);
      await _tap(t, find.text('Related books'));
      f.api.wait!.complete();
      await _frames(t);
      expect(find.text(_book.title), findsOneWidget);
      expect(f.api.requests, [12]);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'an empty catalog never invents an adaptation from a matching title',
    (t) async {
      final f = _Fixture();
      f.api.rows = [_show, _music];
      await f.mount(t);
      await _tap(t, find.text('Related books'));
      expect(find.text('No related books listed on Bangumi.'), findsOneWidget);
      expect(f.api.subjects, [12]);
      expect(t.takeException(), isNull);
    },
  );
}
