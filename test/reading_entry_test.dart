import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/data/reading/reading_title.dart';
import 'package:shiori/data/title_index.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/state/bangumi_session.dart';
import 'package:shiori/ui/anilist/discover.dart';
import 'package:shiori/ui/bangumi/browse.dart';
import 'package:shiori/ui/bangumi/detail.dart';
import 'package:shiori/ui/reading/novel_source_screen.dart';
import 'package:shiori/ui/reading/book_finder.dart';
import 'package:shiori/ui/reading/mangadex.dart';
import 'package:shiori/ui/screens/anilist_media_detail_screen.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'support/anilist_fixture.dart';

const _book = BangumiSubject(
  id: 42,
  type: 1,
  platform: '小说',
  name: '夜の駅',
  nameCn: '夜间车站',
  aliases: ['Night Station', 'night station', ' '],
);

const _manga = {
  'id': 42,
  'idMal': 123,
  'type': 'MANGA',
  'format': 'ONE_SHOT',
  'title': {
    'english': 'Night Station',
    'native': '夜の駅',
    'romaji': 'Yoru no Eki',
  },
  'synonyms': ['夜间车站', 'Night Station'],
};

class _Fixture {
  final api = AniListFixture();
  final bgm = <RequestOptions>[];
  late AppController app;

  Future<void> start(WidgetTester t) async {
    final dio = Dio()
      ..interceptors.add(
        InterceptorsWrapper(
          onRequest: (request, handler) {
            bgm.add(request);
            handler.resolve(
              Response<dynamic>(
                requestOptions: request,
                statusCode: 200,
                data: request.uri.path.endsWith('/search/subjects')
                    ? {'data': [], 'total': 0, 'limit': 20, 'offset': 0}
                    : [],
              ),
            );
          },
        ),
      );
    addTearDown(() => dio.close(force: true));
    SharedPreferences.setMockInitialValues({});
    app = AppController(
      anilist: api.client,
      bangumi: BangumiSession(client: BangumiClient(dio: dio)),
      titleIndex: TitleIndex(load: () async => ''),
    );
    addTearDown(app.dispose);
    await t.runAsync(() => app.bootstrap(fetchRemote: false));
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(360, 780);
    addTearDown(t.view.reset);
  }

  Widget host(
    Widget page, {
    AppLanguage language = AppLanguage.en,
    double scale = 1.3,
  }) => MaterialApp(
    locale: language.locale,
    localizationsDelegates: AppLanguage.localizationsDelegates,
    supportedLocales: AppLanguage.supportedLocales,
    theme: buildNouveauTheme(app.palette, Brightness.light),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(
        context,
      ).copyWith(textScaler: TextScaler.linear(scale)),
      child: child!,
    ),
    home: page,
  );
}

Future<void> _tap(WidgetTester t, Finder finder) async {
  await t.ensureVisible(finder);
  await t.pumpAndSettle();
  await t.tap(finder);
  await t.pumpAndSettle();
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

  testWidgets('An offline bookmark alone cannot establish book availability', (
    t,
  ) async {
    final f = _Fixture();
    await f.start(t);
    // A slim bookmark has a book type and a name but no restriction flags.
    await t.pumpWidget(
      f.host(BangumiDetailScreen(controller: f.app, id: 42, initial: _book)),
    );
    await t.pump(const Duration(milliseconds: 100));
    expect(find.text('Add to collection'), findsOneWidget);
    expect(find.byType(BangumiDetailScreen), findsOneWidget);
    expect(find.byType(BookFinderButton), findsNothing);
    expect(f.api.calls, isEmpty);
    expect(t.takeException(), isNull);
  });

  test('Book metadata keeps original titles and separates catalog IDs', () {
    final jp = ReadingTitle.fromBangumi(_book, _book.title)!;
    expect(jp.names, ['夜の駅', '夜间车站', 'Night Station']);
    expect(jp.name, '夜间车站');
    expect(jp.format, ReadingFormat.novel);
    final alias = jp.withName('Night Station');
    expect(alias.name, 'Night Station');
    expect(alias.names, jp.names);
    expect(alias.bangumiId, 42);
    expect(alias.withName('Other work'), same(alias));
    expect((jp.bangumiId, jp.aniListId, jp.malId), (42, null, null));
    for (final format in ['MANGA', 'ONE_SHOT', 'NOVEL', '']) {
      final media = AniListMediaInfo.fromGraphQl({..._manga, 'format': format});
      final title = ReadingTitle.fromAniList(media, media.bestTitle)!;
      expect(title.names, ['夜の駅', 'Night Station', 'Yoru no Eki', '夜间车站']);
      expect((title.bangumiId, title.aniListId, title.malId), (null, 42, 123));
      expect(title.format, switch (format) {
        'NOVEL' => ReadingFormat.novel,
        '' => ReadingFormat.book,
        _ => ReadingFormat.manga,
      });
    }
  });

  test(
    'Unsupported media, restricted titles, credentials and links stay out of search',
    () {
      for (final subject in [
        const BangumiSubject(id: 1, name: 'Anime'),
        const BangumiSubject(id: 2, type: 1, name: 'Book', nsfw: true),
        const BangumiSubject(id: 3, type: 1, name: 'Book', locked: true),
        const BangumiSubject(id: 4, type: 1, name: 'https://example.org/book'),
      ]) {
        expect(ReadingTitle.fromBangumi(subject, subject.title), isNull);
      }
      for (final row in [
        {..._manga, 'type': 'ANIME'},
        {..._manga, 'isAdult': true},
      ]) {
        expect(
          ReadingTitle.fromAniList(AniListMediaInfo.fromGraphQl(row), ''),
          isNull,
        );
      }
      for (final value in [
        ' ',
        'x' * 161,
        'a\nb',
        'bgm.tv/subject/1',
        'https://anilist.co/manga/1',
        'access_token%3Dprivate',
        'shiori://bangumi/subject/1',
      ]) {
        expect(ReadingTitle.validQuery(value), isFalse, reason: value);
      }
      expect(ReadingTitle.validQuery('Re:ゼロ + 青 & 海'), isTrue);
    },
  );

  testWidgets(
    'MangaDex receives the chosen alias and only matching catalog IDs',
    (t) async {
      final f = _Fixture();
      await f.start(t);
      f.api.respond = (_, _) => {'Media': _manga};
      await t.pumpWidget(
        f.host(
          AniListMediaDetailScreen(
            controller: f.app,
            mediaId: 42,
            initialKind: AniListKind.manga,
          ),
        ),
      );
      await t.pumpAndSettle();
      await _tap(t, find.byType(BookFinderButton));
      await _tap(t, find.text('Choose another title'));
      await _tap(t, find.text('夜间车站').last);
      await _tap(t, find.text('MangaDex'));
      final title = t
          .widget<MangaDexSearchPage>(find.byType(MangaDexSearchPage))
          .title;
      expect(title.name, '夜间车站');
      expect(title.names, contains('夜の駅'));
      expect((title.aniListId, title.malId, title.bangumiId), (42, 123, null));
      expect(f.api.calls, hasLength(1));
      expect(f.bgm, isEmpty);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'AniList books can switch aliases before looking in Bangumi Books',
    (t) async {
      final f = _Fixture();
      await f.start(t);
      f.api.respond = (_, _) => {'Media': _manga};
      await t.pumpWidget(
        f.host(
          AniListMediaDetailScreen(
            controller: f.app,
            mediaId: 42,
            initialKind: AniListKind.manga,
          ),
          language: AppLanguage.zh,
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('连接 AniList'), findsWidgets);
      expect(find.text('在 Shiori 搜源观看'), findsNothing);
      await _tap(t, find.byType(BookFinderButton));
      expect(find.text('lnovel'), findsNothing);
      await _tap(t, find.text('切换书名或别名'));
      await _tap(t, find.text('夜间车站').last);
      expect(f.bgm, isEmpty);
      expect(f.api.calls, hasLength(1));
      await _tap(t, find.text('Bangumi'));
      expect(find.byType(BgmBrowse), findsOneWidget);
      final body = f.bgm.single.data as Map;
      expect(body['keyword'], '夜间车站');
      expect(body['filter'], containsPair('type', [1]));
      expect(body['filter'], containsPair('nsfw', false));
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'Bangumi novels search AniList as MANGA with NOVEL format only on request',
    (t) async {
      final f = _Fixture();
      await f.start(t);
      f.app.catalog.remember(_book, []);
      f.api.respond = (_, _) => {
        'Page': {
          'media': [],
          'pageInfo': {'hasNextPage': false},
        },
      };
      await t.pumpWidget(
        f.host(BangumiDetailScreen(controller: f.app, id: 42)),
      );
      await t.pumpAndSettle();
      expect(find.text('Add sources'), findsNothing);
      await _tap(t, find.byType(BookFinderButton));
      expect(find.text('BOOK☆WALKER'), findsOneWidget);
      expect(find.text('MangaDex'), findsNothing);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(f.api.calls, isEmpty);
      await _tap(t, find.byType(BookFinderButton));
      await _tap(t, find.text('AniList'));
      expect(find.byType(AniListDiscover), findsOneWidget);
      expect(f.api.calls, hasLength(1));
      expect(f.api.variables, containsPair('search', '夜の駅'));
      expect(f.api.variables, containsPair('type', 'MANGA'));
      expect(f.api.variables, containsPair('format', 'NOVEL'));
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('Opening a novel directory keeps the selected title private', (
    t,
  ) async {
    final f = _Fixture();
    await f.start(t);
    f.app.catalog.remember(_book, []);
    final requests = <Uri>[];
    await http.runWithClient(
      () async {
        await t.pumpWidget(
          f.host(BangumiDetailScreen(controller: f.app, id: 42)),
        );
        await t.pumpAndSettle();
        await _tap(t, find.byType(BookFinderButton));
        await _tap(t, find.text('Choose another title'));
        await _tap(t, find.text('夜间车站').last);
        expect(requests, isEmpty);
        await _tap(t, find.text('lnovel'));
        final screen = t.widget<NovelSourceScreen>(
          find.byType(NovelSourceScreen),
        );
        expect(screen.titleIndex, same(f.app.catalog.index));
        final title = screen.title;
        expect(title.name, '夜间车站');
        expect(title.names, contains('夜の駅'));
        expect((title.bangumiId, title.aniListId), (42, null));
        expect(
          requests.single.toString(),
          'https://lnovel.animes.garden/api/bili/novels',
        );
        expect(f.api.calls, isEmpty);
        expect(t.takeException(), isNull);
      },
      () => MockClient((req) async {
        requests.add(req.url);
        return http.Response('', 503);
      }),
    );
  });

  testWidgets(
    'Bookstore opens only on tap, preserving the selected title as one parameter at large text',
    (t) async {
      final f = _Fixture();
      await f.start(t);
      t.view.physicalSize = const Size(320, 420);
      final launches = <Uri>[];
      const channel = MethodChannel('plugins.flutter.io/url_launcher');
      final messenger = t.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method != 'launch') return false;
        launches.add(Uri.parse(call.arguments['url'] as String));
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      const selected = 'Re:ゼロ + 青 & 海#1?';
      final names = [
        for (int i = 0; i < 15; i++) 'A long title with several words · $i',
        selected,
      ];
      await t.pumpWidget(
        f.host(
          Scaffold(
            body: BookFinderButton(
              controller: f.app,
              title: ReadingTitle(
                name: names.first,
                names: names,
                bangumiId: 42,
              ),
            ),
          ),
          scale: 1.8,
        ),
      );
      await t.pumpAndSettle();
      await _tap(t, find.byType(BookFinderButton));
      await _tap(t, find.text('Choose another title'));
      await _tap(t, find.text(selected));
      expect(launches, isEmpty);
      await _tap(t, find.text('BOOK☆WALKER'));
      expect(launches.single.origin, 'https://bookwalker.jp');
      expect(launches.single.path, '/search/');
      expect(launches.single.queryParametersAll, {
        'word': [selected],
      });
      expect(launches.single.fragment, isEmpty);
      expect(f.api.calls, isEmpty);
      expect(f.bgm, isEmpty);
      expect(t.takeException(), isNull);
    },
  );
}
