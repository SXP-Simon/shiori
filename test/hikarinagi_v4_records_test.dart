import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/services/clipboard_link_service.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/state/hikarinagi_session.dart';
import 'package:shiori/ui/hikarinagi/hikarinagi_record_sheet.dart';
import 'package:shiori/ui/widgets/clipboard_link_sheet.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'support/shiori_fonts.dart';

const _credChannel = MethodChannel(
  'io.shiori.nouveau.shiori/anilist_credentials',
);

http.Response _json(Object body, {int status = 200}) => http.Response(
  jsonEncode(body),
  status,
  headers: const {'content-type': 'application/json; charset=utf-8'},
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadShioriFonts);

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    ClipboardLinkDetector.clearIgnoredCopies();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_credChannel, (call) async {
          final bytes = call.arguments as Uint8List;
          return Uint8List.fromList([for (final b in bytes) b ^ 0x5A]);
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_credChannel, null);
  });

  group('HikarinagiClient records & collections', () {
    test('fetchMe, getRecord, saveRecord PATCH, deleteRecord DELETE', () async {
      final methods = <String>[];
      Map<String, Object?>? lastPatchBody;
      final client = HikarinagiClient(
        httpClient: MockClient((req) async {
          methods.add('${req.method} ${req.url.path}');
          if (req.url.path == '/v4/me') {
            return _json({
              'success': true,
              'data': {
                'id': 42,
                'name': 'sakura',
                'url': 'https://www.hikarinagi.org/users/42',
                'nickname': '小樱',
                'avatar': null,
                'header_image': null,
                'bio': null,
                'signature': null,
                'following_count': 3,
                'follower_count': 8,
              },
            });
          }
          if (req.url.path == '/v4/me/records/light-novels/101') {
            if (req.method == 'GET') {
              return _json({'success': true, 'data': null});
            }
            if (req.method == 'PATCH') {
              lastPatchBody = jsonDecode(req.body) as Map<String, Object?>;
              return _json({
                'success': true,
                'data': {
                  'status': 'GOING',
                  'status_private': true,
                  'status_changed_at': '2026-01-01T00:00:00Z',
                  'score': 9,
                  'review': {
                    'text': '氛围感极佳',
                    'spoiler': false,
                    'like_count': 0,
                    'dislike_count': 0,
                  },
                  'scored_at': '2026-01-01T00:00:00Z',
                  'created_at': '2026-01-01T00:00:00Z',
                  'scores': {},
                  'time_to_finish_minutes': null,
                },
              });
            }
            if (req.method == 'DELETE') {
              return http.Response('', 204);
            }
          }
          return _json({'success': false}, status: 404);
        }),
        tokenProvider: () async => 'tok',
      );
      addTearDown(client.dispose);

      final me = await client.fetchMe();
      expect(me.displayName, '小樱');

      final missing = await client.getRecord(
        HikarinagiEntryType.lightNovel,
        101,
      );
      expect(missing, isNull);

      expect(
        () => client.saveRecord(
          HikarinagiEntryType.lightNovel,
          101,
          status: HikarinagiRecordStatus.plan,
          score: 8,
        ),
        throwsA(isA<ArgumentError>()),
      );

      final saved = await client.saveRecord(
        HikarinagiEntryType.lightNovel,
        101,
        status: HikarinagiRecordStatus.going,
        statusPrivate: true,
        score: 9,
        reviewText: '氛围感极佳',
        reviewSpoiler: false,
      );
      expect(saved.status, HikarinagiRecordStatus.going);
      expect(saved.score, 9);
      expect(saved.statusPrivate, isTrue);
      expect(lastPatchBody?['status'], 'GOING');
      expect(lastPatchBody?['status_private'], isTrue);
      expect(lastPatchBody?['score'], 9);

      await client.deleteRecord(HikarinagiEntryType.lightNovel, 101);
      expect(methods, [
        'GET /v4/me',
        'GET /v4/me/records/light-novels/101',
        'PATCH /v4/me/records/light-novels/101',
        'DELETE /v4/me/records/light-novels/101',
      ]);
    });

    test('collection list, membership PUT and DELETE', () async {
      final calls = <String>[];
      final client = HikarinagiClient(
        httpClient: MockClient((req) async {
          calls.add('${req.method} ${req.url.path}');
          if (req.url.path == '/v4/me/collections') {
            return _json({
              'success': true,
              'data': {
                'items': [
                  {
                    'id': 7,
                    'name': '年度轻小说',
                    'description': null,
                    'is_private': false,
                    'is_default': true,
                    'item_counts': {'GALGAME': 0, 'LIGHT_NOVEL': 1, 'MANGA': 0},
                  },
                ],
              },
            });
          }
          if (req.url.path == '/v4/me/collections/7/items') {
            return _json({
              'success': true,
              'data': {
                'items': [
                  {
                    'work': {
                      'type': 'LIGHT_NOVEL',
                      'id': 101,
                      'title': {'original': '星屑', 'chinese': '星屑图书馆'},
                      'url': 'https://www.hikarinagi.org/light-novels/101',
                      'cover': null,
                      'date': {'date': null, 'precision': null},
                      'makers': [],
                      'nsfw': false,
                      'otome': false,
                    },
                    'note': null,
                    'added_at': '2026-01-01T00:00:00Z',
                  },
                ],
                'meta': {
                  'page': 1,
                  'page_size': 100,
                  'total_items': 1,
                  'item_count': 1,
                  'total_pages': 1,
                },
              },
            });
          }
          if (req.url.path == '/v4/me/collections/7/light-novels/101') {
            return http.Response('', 204);
          }
          return _json({'success': false}, status: 404);
        }),
        tokenProvider: () async => 'tok',
      );
      addTearDown(client.dispose);

      final cols = await client.listCollections();
      expect(cols.single.name, '年度轻小说');

      final ids = await client.listCollectionWorkIds(
        7,
        type: HikarinagiEntryType.lightNovel,
      );
      expect(ids, {101});

      await client.addCollectionItem(7, HikarinagiEntryType.lightNovel, 101);
      await client.removeCollectionItem(7, HikarinagiEntryType.lightNovel, 101);
      expect(calls, [
        'GET /v4/me/collections',
        'GET /v4/me/collections/7/items',
        'PUT /v4/me/collections/7/light-novels/101',
        'DELETE /v4/me/collections/7/light-novels/101',
      ]);
    });
  });

  group('HikarinagiRecordSheet behaviors', () {
    testWidgets(
      'Bangumi draft prefill never auto-submits and decimal score is rejected losslessly',
      (tester) async {
        var patchCalls = 0;
        final client = HikarinagiClient(
          httpClient: MockClient((req) async {
            if (req.method == 'PATCH') patchCalls++;
            if (req.url.path == '/v4/me/collections') {
              return _json({
                'success': true,
                'data': {'items': []},
              });
            }
            return _json({'success': true, 'data': {}});
          }),
        );
        final session = HikarinagiSession(client: client);
        await session.connectWithDirectToken('tok');
        addTearDown(session.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: buildNouveauTheme(
              BotanicalPalette.celadon,
              Brightness.light,
            ),
            locale: const Locale('zh', 'CN'),
            supportedLocales: AppLanguage.supportedLocales,
            localizationsDelegates: AppLanguage.localizationsDelegates,
            home: NouveauPage(
              body: Builder(
                builder: (context) => Center(
                  child: NouveauVineButton(
                    label: 'Open',
                    onPressed: () => showHikarinagiRecordSheet(
                      context,
                      session: session,
                      workType: HikarinagiEntryType.lightNovel,
                      workId: 101,
                      title: '星屑图书馆',
                      bangumiDraft: const HikarinagiBangumiDraft(
                        status: HikarinagiRecordStatus.completed,
                        score: 9,
                        comment: '文笔温柔',
                        isPrivate: true,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const ValueKey('hikarinagi-prefill-bangumi')),
        );
        await tester.pumpAndSettle();
        expect(patchCalls, 0);
        expect(find.text('9'), findsOneWidget);
        expect(find.text('文笔温柔'), findsOneWidget);

        // Decimal input must be rejected without mutating pasted text.
        await tester.enterText(
          find.byKey(const ValueKey('hikarinagi-score')),
          '8.5',
        );
        await tester.tap(find.text('保存记录'));
        await tester.pumpAndSettle();
        expect(patchCalls, 0);
        expect(find.text('8.5'), findsOneWidget);
        expect(find.textContaining('1–10'), findsWidgets);
      },
    );

    testWidgets('shows 403 AUTH_FORBIDDEN missing-scope notice clearly', (
      tester,
    ) async {
      final client = HikarinagiClient(
        httpClient: MockClient((req) async {
          return _json({
            'success': false,
            'error': {
              'code': 'AUTH_FORBIDDEN',
              'message': 'Missing scope collection:read',
            },
          }, status: 403);
        }),
      );
      final session = HikarinagiSession(client: client);
      await session.connectWithDirectToken('tok');
      addTearDown(session.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildNouveauTheme(BotanicalPalette.celadon, Brightness.light),
          locale: const Locale('zh', 'CN'),
          supportedLocales: AppLanguage.supportedLocales,
          localizationsDelegates: AppLanguage.localizationsDelegates,
          home: NouveauPage(
            body: Builder(
              builder: (context) => Center(
                child: NouveauVineButton(
                  label: 'Open',
                  onPressed: () => showHikarinagiRecordSheet(
                    context,
                    session: session,
                    workType: HikarinagiEntryType.galgame,
                    workId: 55,
                    title: '星轨之诗',
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(find.textContaining('403 AUTH_FORBIDDEN'), findsOneWidget);
    });

    testWidgets('account switch cancels in-flight save and shows guard', (
      tester,
    ) async {
      final completer = Completer<http.Response>();
      final client = HikarinagiClient(
        httpClient: MockClient((req) async {
          if (req.url.path == '/v4/me/collections') {
            return _json({
              'success': true,
              'data': {'items': []},
            });
          }
          if (req.method == 'PATCH') {
            return completer.future;
          }
          return _json({'success': true, 'data': null});
        }),
      );
      final session = HikarinagiSession(client: client);
      await session.connectWithDirectToken('tok-a');
      addTearDown(session.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildNouveauTheme(BotanicalPalette.celadon, Brightness.light),
          locale: const Locale('zh', 'CN'),
          supportedLocales: AppLanguage.supportedLocales,
          localizationsDelegates: AppLanguage.localizationsDelegates,
          home: NouveauPage(
            body: Builder(
              builder: (context) => Center(
                child: NouveauVineButton(
                  label: 'Open',
                  onPressed: () => showHikarinagiRecordSheet(
                    context,
                    session: session,
                    workType: HikarinagiEntryType.manga,
                    workId: 12,
                    title: '暮光书店',
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('保存记录'));
      await tester.pump();
      await session.disconnect();
      await tester.pumpAndSettle();

      expect(find.text('账号已变更，请重新打开'), findsOneWidget);
      completer.complete(
        _json({
          'success': true,
          'data': {'status': 'GOING'},
        }),
      );
      await tester.pumpAndSettle();
    });
  });

  group('Clipboard Hikarinagi link detection', () {
    test('extracts canonical links, deduplicates mirrors, rejects secrets', () {
      const text = '''
推荐清单：
1. https://www.hikarinagi.org/light-novels/101
2. https://hikarinagi.org/light-novels/101
3. https://hikarinagi.org/light-novel-volumes/501
4. https://www.hikarinagi.org/mangas/202
5. https://www.hikarinagi.org/manga-volumes/601
6. https://www.hikarinagi.org/galgames/77
''';
      final links = ClipboardLinkDetector.extractLinks(text);
      expect(links, hasLength(5));
      expect(links.every((l) => l.isHikarinagi), isTrue);
      expect(links.map((l) => l.canonicalRoute).toList(), [
        'https://www.hikarinagi.org/light-novels/101',
        'https://www.hikarinagi.org/light-novel-volumes/501',
        'https://www.hikarinagi.org/mangas/202',
        'https://www.hikarinagi.org/manga-volumes/601',
        'https://www.hikarinagi.org/galgames/77',
      ]);

      expect(
        ClipboardLinkDetector.extractLinks(
          'https://www.hikarinagi.org/light-novels/101?access_token=abc',
        ),
        isEmpty,
      );
      expect(
        ClipboardLinkDetector.extractLinks(
          'https://user:pass@www.hikarinagi.org/mangas/202',
        ),
        isEmpty,
      );
    });

    testWidgets('showClipboardLinksSheet renders Hikarinagi links cleanly', (
      tester,
    ) async {
      final links = ClipboardLinkDetector.extractLinks(
        'https://www.hikarinagi.org/light-novels/101 https://www.hikarinagi.org/galgames/77',
      );
      final controller = AppController();
      addTearDown(controller.dispose);
      ResolvedClipboardLink? picked;

      await tester.pumpWidget(
        MaterialApp(
          theme: buildNouveauTheme(BotanicalPalette.celadon, Brightness.light),
          locale: const Locale('zh', 'CN'),
          supportedLocales: AppLanguage.supportedLocales,
          localizationsDelegates: AppLanguage.localizationsDelegates,
          home: NouveauPage(
            body: Builder(
              builder: (context) => Center(
                child: NouveauVineButton(
                  label: 'Show',
                  onPressed: () => showClipboardLinksSheet(
                    context,
                    controller: controller,
                    links: links,
                    onSelect: (link) => picked = link,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Show'));
      await tester.pumpAndSettle();
      expect(find.textContaining('#101 · 轻小说'), findsOneWidget);
      expect(find.textContaining('#77 · Galgame'), findsOneWidget);

      await tester.tap(find.textContaining('#77 · Galgame'));
      await tester.pumpAndSettle();
      expect(picked?.hikarinagi?.id, 77);
    });
  });
}
