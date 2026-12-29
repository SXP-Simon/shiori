import 'dart:async';
import 'dart:convert';
import 'dart:io' show HttpDate;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/data/reading/narou_client.dart';
import 'package:shiori/data/reading/narou_history.dart';
import 'package:shiori/data/reading/reading_title.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/ui/reading/narou_screen.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'support/shiori_fonts.dart';

Uint8List _json(Object data) => utf8.encode(jsonEncode(data));

Map<String, Object?> _workJson({
  String ncode = 'N9669BK',
  String title = '星空の旅人',
  String writer = '千帆',
  String story = '第一行简介。\n第二行包含 https://evil.example/phish 不应被点击。',
  String firstUp = '2020-04-01 12:00:00',
  String lastUp = '2026-12-10 18:30:00',
  int novelType = 1,
  int end = 1,
  int total = 120,
  int isStop = 0,
  int isR15 = 0,
}) => {
  'ncode': ncode,
  'title': title,
  'writer': writer,
  'story': story,
  'general_firstup': firstUp,
  'general_lastup': lastUp,
  'novel_type': novelType,
  'end': end,
  'general_all_no': total,
  'isstop': isStop,
  'isr15': isR15,
};

class _FakeNarouClient extends Fake implements NarouClient {
  @override
  ({DateTime until, Duration delay})? retryWindow;

  final queries = <String>[];
  final refreshes = <bool>[];
  final requests = <Completer<NarouSearchResult>>[];

  @override
  Future<NarouSearchResult> search(String input, {bool refresh = false}) {
    queries.add(input);
    refreshes.add(refresh);
    final c = Completer<NarouSearchResult>();
    requests.add(c);
    return c.future;
  }
}

void main() {
  group('NarouClient validation and parsing', () {
    test('validates N-codes strictly and reconstructs lowercase URLs', () {
      expect(NarouClient.normalizeNcode('N9669BK'), 'n9669bk');
      expect(NarouClient.normalizeNcode(' n1234a '), 'n1234a');
      for (final bad in [
        null,
        '',
        'n123a',
        'n12345a',
        'n1234abc',
        'x1234a',
        'n1234a/1',
        '../n1234a',
      ]) {
        expect(NarouClient.normalizeNcode(bad), isNull, reason: '$bad');
      }
      expect(
        NarouClient.extractNcodeFromUrl('http://ncode.syosetu.com/N2267BE/'),
        'n2267be',
      );
      expect(
        NarouClient.extractNcodeFromUrl('https://ncode.syosetu.com/n2267be'),
        'n2267be',
      );
      for (final badUrl in [
        'https://novel18.syosetu.com/n2267be/',
        'https://ncode.syosetu.com/n2267be/1/',
        'https://ncode.syosetu.com/n2267be/?x=1',
        'https://ncode.syosetu.com.evil.org/n2267be/',
      ]) {
        expect(NarouClient.extractNcodeFromUrl(badUrl), isNull, reason: badUrl);
      }
    });

    test(
      'parses metadata, flags, filters invalid/duplicate rows and enforces episode bounds',
      () {
        final decoded = NarouSearchResult.decode(
          _json([
            {'allcount': 4},
            _workJson(ncode: 'N9669BK', end: 1, isR15: 1, total: 120),
            _workJson(ncode: 'n9669bk', title: '重复作品'),
            _workJson(ncode: 'BAD', title: '无效 N 码'),
            _workJson(ncode: 'n1111aa', novelType: 3),
            _workJson(ncode: 'n1111ab', total: -1),
            _workJson(
              ncode: 'n2222ab',
              title: '完结\u0007作',
              end: 0,
              isStop: 0,
              total: 42,
            ),
            _workJson(ncode: 'n3333cc', novelType: 2, end: 0, total: 1),
            _workJson(ncode: 'n4444dd', end: 1, isStop: 1, total: 15),
          ]),
        );
        expect(decoded.allCount, 4);
        expect(decoded.works.map((w) => w.ncode), [
          'n9669bk',
          'n2222ab',
          'n3333cc',
          'n4444dd',
        ]);
        final ongoing = decoded.works[0];
        expect(ongoing.isOngoing, isTrue);
        expect(ongoing.isR15, isTrue);
        expect(ongoing.firstUp, '2020-04-01');
        expect(ongoing.lastUp, '2026-12-10');
        expect(ongoing.story, contains('\n'));
        expect(
          ongoing.workUrl.toString(),
          'https://ncode.syosetu.com/n9669bk/',
        );
        expect(
          ongoing.episodeUrl(12).toString(),
          'https://ncode.syosetu.com/n9669bk/12/',
        );
        expect(() => ongoing.episodeUrl(0), throwsRangeError);
        expect(() => ongoing.episodeUrl(121), throwsRangeError);

        final completed = decoded.works[1];
        expect(completed.title, '完结 作');
        expect(completed.isCompleted, isTrue);

        final shortStory = decoded.works[2];
        expect(shortStory.isShortStory, isTrue);
        expect(
          shortStory.episodeUrl(99).toString(),
          'https://ncode.syosetu.com/n3333cc/',
        );

        final stopped = decoded.works[3];
        expect(stopped.isLongStop, isTrue);
        expect(stopped.isOngoing, isFalse);
      },
    );

    test(
      'queries all-ages endpoint only, caches for 15 minutes and coalesces in-flight calls',
      () async {
        var now = DateTime.utc(2026, 12, 29, 8);
        final requests = <http.Request>[];
        final client = NarouClient(
          now: () => now,
          clientFactory: () => MockClient((req) async {
            requests.add(req);
            return http.Response.bytes(
              _json([
                {'allcount': 1},
                _workJson(),
              ]),
              200,
            );
          }),
        );
        final first = client.search('星空');
        final second = client.search('星空');
        expect(second, same(first));
        expect((await first).works.single.ncode, 'n9669bk');
        expect(requests, hasLength(1));
        expect(requests.single.url.origin, 'https://api.syosetu.com');
        expect(requests.single.url.path, '/novelapi/api/');
        expect(requests.single.url.toString(), isNot(contains('novel18api')));
        expect(requests.single.url.queryParameters, {
          'out': 'json',
          'lim': '10',
          'word': '星空',
        });
        expect(requests.single.followRedirects, isFalse);

        // Cached within 15 minutes.
        now = now.add(const Duration(minutes: 14));
        await client.search('星空');
        expect(requests, hasLength(1));

        // Expires after 15 minutes.
        now = now.add(const Duration(minutes: 1));
        await client.search('星空');
        expect(requests, hasLength(2));

        // Direct N-code lookup uses &ncode=<lowercased>.
        await client.search('N9669BK');
        expect(requests.last.url.queryParameters, {
          'out': 'json',
          'ncode': 'n9669bk',
        });
      },
    );

    test('enforces 429 retry window without retrying automatically', () async {
      final start = DateTime.utc(2026, 12, 29, 8);
      for (final (header, seconds) in [
        ('19', 19),
        (HttpDate.format(start.add(const Duration(seconds: 31))), 31),
        ('invalid', 60),
      ]) {
        var now = start;
        var hits = 0;
        final client = NarouClient(
          now: () => now,
          clientFactory: () => MockClient((_) async {
            if (++hits == 1) {
              return http.Response('', 429, headers: {'retry-after': header});
            }
            return http.Response.bytes(
              _json([
                {'allcount': 0},
              ]),
              200,
            );
          }),
        );
        await expectLater(client.search('test'), throwsA(NarouFailure.limited));
        now = now.add(Duration(seconds: seconds - 1));
        expect(client.retryWindow?.delay, const Duration(seconds: 1));
        await expectLater(
          client.lookupNcode('n9669bk'),
          throwsA(NarouFailure.limited),
        );
        expect(hits, 1);
        now = now.add(const Duration(seconds: 1));
        expect(client.retryWindow, isNull);
        await client.search('test');
        expect(hits, 2);
      }
    });

    test('rejects redirects, oversize payloads and malformed JSON', () async {
      for (final (response, failure) in [
        (
          http.StreamedResponse(
            const Stream.empty(),
            302,
            headers: {'location': 'https://novel18.syosetu.com/'},
          ),
          NarouFailure.network,
        ),
        (
          http.StreamedResponse(
            const Stream.empty(),
            200,
            contentLength: NarouClient.maxResponseBytes + 1,
          ),
          NarouFailure.invalidResponse,
        ),
        (
          http.StreamedResponse(
            Stream.fromIterable([
              Uint8List(NarouClient.maxResponseBytes),
              Uint8List.fromList([1]),
            ]),
            200,
          ),
          NarouFailure.invalidResponse,
        ),
        (
          http.StreamedResponse(
            Stream.value(utf8.encode('[{"wrong":1}]')),
            200,
          ),
          NarouFailure.invalidResponse,
        ),
      ]) {
        final client = NarouClient(
          clientFactory: () => MockClient.streaming((_, _) async => response),
        );
        await expectLater(client.search('abc'), throwsA(failure));
      }
    });
  });

  group('NarouHistory persistence', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('saves only after launch succeeds and caps at 32 entries', () async {
      final history = NarouHistory();
      expect(
        await history.remember('n0001aa', 5, Future.value(false)),
        NarouRecordResult.ignored,
      );
      expect(await history.lastFor('n0001aa'), isNull);

      expect(
        await history.remember('N0001AA', 5, Future.value(true)),
        NarouRecordResult.saved,
      );
      expect(await NarouHistory().lastFor('n0001aa'), 5);
      // Out-of-range episode clears stale entry.
      expect(await NarouHistory().lastFor('n0001aa', maxEpisodes: 4), isNull);

      for (var i = 1; i <= 34; i++) {
        final code = 'n${i.toString().padLeft(4, '0')}aa';
        await history.remember(code, i, Future.value(true));
      }
      final reloaded = NarouHistory();
      expect(await reloaded.lastFor('n0001aa'), isNull);
      expect(await reloaded.lastFor('n0002aa'), isNull);
      expect(await reloaded.lastFor('n0003aa'), 3);
      expect(await reloaded.lastFor('n0034aa'), 34);

      expect(await reloaded.clear(ncode: 'n0034aa'), isTrue);
      expect(await NarouHistory().lastFor('n0034aa'), isNull);
      expect(await reloaded.clear(), isTrue);
      expect(await NarouHistory().lastFor('n0003aa'), isNull);
    });

    test('stale pending launch cannot overwrite a clear', () async {
      final history = NarouHistory();
      final pending = Completer<bool>();
      final task = history.remember('n9669bk', 12, pending.future);
      expect(await history.clear(), isTrue);
      pending.complete(true);
      expect(await task, NarouRecordResult.ignored);
      expect(await history.lastFor('n9669bk'), isNull);
    });
  });

  group('NarouScreen widget tests', () {
    setUpAll(loadShioriFonts);

    Future<void> mount(
      WidgetTester tester, {
      required _FakeNarouClient client,
      required NarouHistory history,
      required List<String> opened,
      ReadingTitle title = const ReadingTitle(
        name: '星空の旅人',
        names: ['星空の旅人', 'Star Traveler'],
        format: ReadingFormat.novel,
        edition: (name: '小説家になろう', url: 'https://ncode.syosetu.com/n9669bk/'),
      ),
      Size size = const Size(320, 680),
      double scale = 2.0,
      Brightness brightness = Brightness.dark,
    }) async {
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          theme: buildNouveauTheme(BotanicalPalette.coralRose, brightness),
          locale: AppLanguage.zh.locale,
          localizationsDelegates: AppLanguage.localizationsDelegates,
          supportedLocales: AppLanguage.supportedLocales,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: NarouScreen(
            title: title,
            client: client,
            history: history,
            open: (_, url) async {
              opened.add(url);
              return true;
            },
          ),
        ),
      );
      await tester.pump();
    }

    Future<void> tapVisible(WidgetTester tester, Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.pumpAndSettle();
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    testWidgets(
      'prefills verified N-code, shows status/R15/synopsis, jumps episodes and resumes at 320px/2x',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final client = _FakeNarouClient();
        final history = NarouHistory();
        final opened = <String>[];
        await mount(tester, client: client, history: history, opened: opened);

        expect(client.queries, ['n9669bk']);
        client.requests.single.complete(
          NarouSearchResult.decode(
            _json([
              {'allcount': 2},
              _workJson(ncode: 'n9669bk', isR15: 1, total: 120),
              _workJson(
                ncode: 'n3333cc',
                title: '短篇雪夜',
                novelType: 2,
                end: 0,
                total: 1,
              ),
            ]),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('星空の旅人'), findsOneWidget);
        expect(find.text('连载中'), findsOneWidget);
        expect(find.text('R15'), findsOneWidget);
        expect(find.byType(NouveauExpandableText), findsOneWidget);

        // Open episode jumper screen.
        await tapVisible(tester, find.text('星空の旅人'));

        // Reject out-of-range input with inline error.
        await tester.enterText(find.byType(NouveauTextField), '999');
        await tester.pumpAndSettle();
        expect(find.text('请输入 1 到 120 之间的整数。'), findsOneWidget);
        expect(find.text('打开指定话数'), findsOneWidget);

        // Use shortcut chip to jump to latest episode.
        await tapVisible(tester, find.text('最新话 (120)'));
        expect(find.text('打开第 120 话'), findsOneWidget);

        await tapVisible(tester, find.text('打开第 120 话'));
        expect(opened, ['https://ncode.syosetu.com/n9669bk/120/']);
        expect(await NarouHistory().lastFor('n9669bk'), 120);
        await tester.scrollUntilVisible(
          find.text('继续打开第 120 话'),
          -200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        expect(find.text('继续打开第 120 话'), findsOneWidget);

        // Forget single work history.
        await tapVisible(tester, find.byTooltip('清除此书记录'));
        expect(find.text('继续打开第 120 话'), findsNothing);
        expect(await NarouHistory().lastFor('n9669bk'), isNull);

        // Return and check short story opens root page directly.
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        await tapVisible(tester, find.text('短篇雪夜'));
        await tapVisible(tester, find.text('打开作品页面'));
        expect(opened.last, 'https://ncode.syosetu.com/n3333cc/');
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('displays 429 cooldown and clears history via confirmation', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      final client = _FakeNarouClient();
      final history = NarouHistory();
      await history.remember('n9669bk', 10, Future.value(true));
      final opened = <String>[];
      await mount(
        tester,
        client: client,
        history: history,
        opened: opened,
        size: const Size(390, 844),
        scale: 1.0,
        brightness: Brightness.light,
      );

      client.retryWindow = (
        until: DateTime(2026, 12, 29, 10, 0, 15),
        delay: const Duration(seconds: 5),
      );
      client.requests.single.completeError(NarouFailure.limited);
      await tester.pumpAndSettle();
      expect(find.textContaining('10:00:15'), findsOneWidget);
      expect(find.text('重试'), findsNothing);

      client.retryWindow = null;
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(find.text('重试'), findsOneWidget);

      await tester.tap(find.byTooltip('清空跳转记录'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(await history.lastFor('n9669bk'), 10);

      await tester.tap(find.byTooltip('清空跳转记录'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('清空'));
      await tester.pumpAndSettle();
      expect(await history.lastFor('n9669bk'), isNull);
      expect(tester.takeException(), isNull);
    });
  });
}
