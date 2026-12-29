import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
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
import 'package:shiori/ui/reading/book_finder.dart';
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

  test('Chinese comic links must identify one series on a known catalog', () {
    const kk = 'https://www.kuaikanmanhua.com/web/topic/27952';
    const bili = 'https://manga.bilibili.com/m/detail/mc26769';
    ReadingTitle? book(String link, {String platform = '漫画', String? site}) {
      final subject = BangumiSubject.fromJson({
        'id': 42,
        'type': 1,
        'platform': platform,
        'name': '夜の駅',
        'name_cn': '夜间车站',
        'infobox': [
          {
            'key': '链接',
            'value': [
              {'k': '来源', 'v': link},
            ],
          },
          if (site != null) {'key': '官方网站', 'value': site},
        ],
      });
      return ReadingTitle.fromBangumi(subject, subject.name);
    }

    expect(book('', site: kk)?.edition?.url, '$kk/');
    expect(book(kk, site: '$kk/')?.edition, (name: '快看漫画', url: '$kk/'));
    expect(
      book(
        'https://manga.bilibili.com/detail/mc26769',
      )?.withName('夜间车站').edition,
      (name: '哔哩哔哩漫画', url: bili),
    );
    expect(book(kk, site: bili)?.edition, isNull);
    expect(book('$kk、$bili')?.edition, isNull);
    for (final platform in ['小说', '画集', '']) {
      expect(book(kk, platform: platform)?.edition, isNull);
    }
    for (final link in [
      'https://ac.qq.com/Comic/comicInfo/id/636817',
      '$kk?from=x',
      '$kk/#info',
      '$kk%2f../1',
      '$bili/1',
      'https://www.kuaikanmanhua.com.example.org/web/topic/27952',
      'https://www.kuaikanmanhua.com/web/topic/01',
      'https://www.kuaikanmanhua.com@other.example/web/topic/27952',
      'https://manga.bilibili.com/detail/mc1234567890',
      'https://manga.bilibili.com/mc26769/1',
      'https://manga.bilibili.com/m/detail/mc0',
      'https://ncode.syosetu.com/n2267be/',
    ]) {
      expect(book(link)?.edition, isNull, reason: link);
    }
  });

  test('Only an unambiguous Japanese web novel work page is offered', () {
    const n = 'https://ncode.syosetu.com/n2267be/';
    const k = 'https://kakuyomu.jp/works/16817330649887412046';
    ReadingTitle? book(
      String link, {
      String platform = '轻小说',
      String? second,
    }) => ReadingTitle.fromBangumi(
      BangumiSubject(
        id: 42,
        type: 1,
        platform: platform,
        name: '夜の駅',
        nameCn: '夜间车站',
        info: {'连载网站': link, '链接': ?second, '官方网站': k},
      ),
      '夜の駅',
    );
    expect(book(n, second: n)?.withName('夜间车站').edition?.url, n);
    expect(book('$k/')?.edition?.url, k);
    expect(book(n, second: k)?.edition?.url, isNull);
    expect(book('$k、$n')?.edition?.url, isNull);
    for (final platform in ['漫画', '画集', '']) {
      expect(book(k, platform: platform)?.edition?.url, isNull);
    }
    for (final link in [
      '${n}1/',
      '$n?x=1',
      '$n#chapter',
      '$n../',
      '$n%2f',
      'https://ncode.syosetu.com.example.org/n2267be/',
      'https://ncode.syosetu.com:443/n2267be/',
      'https://ncode.syosetu.com/n2267be/\n',
      'https://ncode.syosetu.com/n2267bea/',
      '$k/episodes/16817330649887412047',
      '$k?ref=0',
      'https://member@kakuyomu.jp/works/16817330649887412046',
      'http://kakuyomu.jp/works/16817330649887412046',
      'https://kakuyomu.jp/works/00',
      'https://kakuyomu.jp/works/1234',
      'https://kakuyomu.jp/works/1%2f68',
      'https://example.org/',
    ]) {
      expect(book(link)?.edition?.url, isNull, reason: link);
    }
  });

  test(
    'Publishers need a consistent ISBN and never override a web edition',
    () {
      String? page(Map<String, String> fields, {String platform = '小说'}) {
        final subject = BangumiSubject(
          id: 338011,
          type: 1,
          platform: platform,
          name: '負けヒロインが多すぎる!',
          info: {'出版社': '小学館', 'ISBN': '9784094530179', ...fields},
        );
        return ReadingTitle.fromBangumi(subject, subject.name)?.edition?.url;
      }

      const books = 'https://www.shogakukan.co.jp/books/';
      expect(page({'ISBN-10': '4094530177'}), '${books}09453017');
      expect(page({'ISBN': '9784094532760'}), '${books}09453276');
      expect(
        page({'ISBN': '9784091573490'}, platform: '漫画'),
        '${books}09157349',
      );
      const sb = 'SBクリエイティブ';
      const old = 'ソフトバンククリエイティブ';
      expect(
        page({'出版社': old, 'ISBN': '9784797372809', 'ISBN-10': '479737280X'}),
        'https://www.sbcr.jp/product/4797372809/',
      );
      expect(
        page({'出版社': sb, 'ISBN': '9784797385007'}),
        'https://www.sbcr.jp/product/4797385007/',
      );
      expect(page({}, platform: '画集'), isNull);
      for (final bad in [
        {'出版社': '小学館、其他'},
        {'ISBN': '9784048664875'},
        {'ISBN': '9784094530178'},
        {'ISBN': '9784094530179、9784094532760'},
        {'ISBN': '9784094530179?x'},
        {'ISBN-13': '9784094532760'},
        {'ISBN-10': '4094532765'},
        {'出版社': sb, 'ISBN': '9784815621765'},
        {'出版社': old, 'ISBN': '9784815621766'},
        {'出版社': sb, 'ISBN': '9784094530179'},
        {'出版社': '小学館', 'ISBN': '9784815621766'},
      ]) {
        expect(page(bad), isNull, reason: bad.toString());
      }
      const novel = 'https://ncode.syosetu.com/n2267be/';
      const manga = 'https://manga.bilibili.com/m/detail/mc26769';
      expect(page({'连载地址': novel}), novel);
      expect(page({'链接': manga}, platform: '漫画'), manga);
      expect(
        page({'连载网站': '${novel}、https://ncode.syosetu.com/n1234a/'}),
        isNull,
      );
    },
  );

  testWidgets('Linked editions survive alias changes', (t) async {
    const comic = 'https://manga.bilibili.com/m/detail/mc26769';
    const narou = 'http://ncode.syosetu.com/n2267be/';
    const kakuyomu = 'https://kakuyomu.jp/works/16817330649887412046';
    const channel = MethodChannel('plugins.flutter.io/url_launcher');
    final opened = <String>[];
    final messenger = t.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      opened.add(call.arguments['url'] as String);
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final f = _Fixture();
    await f.start(t);
    for (final (platform, key, value, site, url) in [
      ('漫画', '链接', comic, '哔哩哔哩漫画', comic),
      (
        '小说',
        '链接',
        [
          {'v': narou},
        ],
        'Shōsetsuka ni Narō',
        'https://ncode.syosetu.com/n2267be/',
      ),
      ('小说', '连载地址', kakuyomu, 'Kakuyomu', kakuyomu),
      (
        '小说',
        'ISBN',
        '9784094530179',
        'Shogakukan',
        'https://www.shogakukan.co.jp/books/09453017',
      ),
      (
        '小说',
        'ISBN',
        '9784815621766',
        'SB Creative',
        'https://www.sbcr.jp/product/4815621766/',
      ),
    ]) {
      final subject = BangumiSubject.fromJson({
        'id': 42,
        'type': 1,
        'platform': platform,
        'name': '夜の駅',
        'name_cn': '夜间车站',
        'infobox': [
          if (site == 'Shogakukan') {'key': '出版社', 'value': '小学館'},
          if (site == 'SB Creative') {'key': '出版社', 'value': 'SBクリエイティブ'},
          {'key': key, 'value': value},
        ],
      });
      await t.pumpWidget(
        f.host(
          Scaffold(
            body: BookFinderButton(
              controller: f.app,
              title: ReadingTitle.fromBangumi(subject, subject.name)!,
            ),
          ),
        ),
      );
      await _tap(t, find.byType(BookFinderButton));
      await _tap(t, find.text('Choose another title'));
      await _tap(t, find.text('夜间车站').last);
      expect(opened, isEmpty);
      await _tap(t, find.text(site));
      expect(opened, [url]);
      opened.clear();
      expect(f.bgm, isEmpty);
      expect(f.api.calls, isEmpty);
    }
  });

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
      expect(find.text('BOOK☆\u200bWALKER'), findsOneWidget);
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
          scale: 2,
        ),
      );
      await t.pumpAndSettle();
      await _tap(t, find.byType(BookFinderButton));
      await _tap(t, find.text('Choose another title'));
      await _tap(t, find.text(selected));
      for (final label in [
        selected,
        'BOOK☆\u200bWALKER',
        'Find editions and previews in the Japanese store',
      ]) {
        final text = t.renderObject<RenderParagraph>(find.text(label));
        expect(text.didExceedMaxLines, isFalse, reason: label);
      }
      expect(launches, isEmpty);
      await _tap(t, find.text('BOOK☆\u200bWALKER'));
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
