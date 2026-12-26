import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:html/parser.dart' as html_parser;

import 'package:shiori/core/rules/kazumi_rule.dart';
import 'package:shiori/core/rules/xpath_rule_engine.dart';
import 'package:shiori/core/xpath/tiny_xpath.dart';
import 'package:shiori/data/nine_anime/nine_anime_client.dart';
import 'package:shiori/data/nine_anime/stream_resolver.dart';
import 'package:shiori/models/anime_models.dart';

void main() {
  group('TinyXPath unit tests', () {
    const sampleHtml = '''
      <html>
        <body>
          <div class="wrapper">
            <article class="ix-card">
              <h3><a href="/info/frieren">Frieren</a></h3>
              <span class="badge s-tag">SUB 28</span>
              <img data-src="https://cdn.example.com/frieren.jpg" />
            </article>
            <article class="ix-card">
              <h3><a href="/info/apothecary">Apothecary Diaries</a></h3>
              <span class="badge d-tag">DUB 24</span>
            </article>
          </div>
          <div class="lists">
            <ul>
              <li><a href="/first">First Link</a></li>
              <li><a href="/second">Second Link</a></li>
            </ul>
          </div>
          <div data-ix-eplist>
            <a class="ix-ep" href="/watch-1">EP 1</a>
            <a class="ix-ep" href="/watch-2">EP 2</a>
          </div>
        </body>
      </html>
    ''';

    test('matches //article[@class=\'ix-card\'] and relative .//h3/a', () {
      final doc = html_parser.parse(sampleHtml);
      final cards = TinyXPath.queryElements(doc, "//article[@class='ix-card']");
      expect(cards.length, 2);

      final firstTitle = TinyXPath.queryText(cards.first, './/h3/a');
      final firstHref = TinyXPath.queryAttr(cards.first, './/h3/a', 'href');
      expect(firstTitle, 'Frieren');
      expect(firstHref, '/info/frieren');
    });

    test('matches positional steps //div[2]/ul/li[1]/a', () {
      final doc = html_parser.parse(sampleHtml);
      final links = TinyXPath.queryElements(doc, '//div[2]/ul/li[1]/a');
      expect(links.length, 1);
      expect(links.first.text.trim(), 'First Link');
      expect(links.first.attributes['href'], '/first');
    });

    test('matches [contains(@class,\'s\')] and attribute existence', () {
      final doc = html_parser.parse(sampleHtml);
      final subSpans = TinyXPath.queryElements(
        doc,
        "//span[contains(@class,'s')]",
      );
      expect(subSpans.length, 1);
      expect(subSpans.first.text.trim(), 'SUB 28');

      final epLists = TinyXPath.queryElements(doc, '//div[@data-ix-eplist]');
      expect(epLists.length, 1);
      final eps = TinyXPath.queryElements(
        epLists.first,
        ".//a[@class='ix-ep']",
      );
      expect(eps.length, 2);
      expect(eps[1].attributes['href'], '/watch-2');
    });
  });

  group('9anime.ms live engine integration tests', () {
    final client = NineAnimeClient();
    final resolver = StreamResolver();
    final ruleEngine = XPathRuleEngine();

    test(
      'fetchHome returns non-empty featured, fresh, and topWeek',
      () async {
        final home = await client.fetchHome();
        expect(home.featured, isNotEmpty);
        expect(home.fresh, isNotEmpty);
        expect(home.topWeek, isNotEmpty);
        expect(home.featured.first.enTitle, isNotEmpty);
        expect(home.fresh.first.infoUrl, contains('https://9anime.ms/'));
      },
      timeout: const Timeout(Duration(seconds: 30)),
    );

    test(
      'fetchSchedule returns valid schedule list',
      () async {
        final jstNow = DateTime.now().toUtc().add(const Duration(hours: 9));
        final schedule = await client.fetchSchedule(jstNow);
        expect(schedule, isA<List<ScheduleEntry>>());
        if (schedule.isNotEmpty) {
          expect(schedule.first.enTitle, isNotEmpty);
          expect(schedule.first.infoUrl, contains('https://9anime.ms/'));
        }
      },
      timeout: const Timeout(Duration(seconds: 30)),
    );

    test(
      'search(\'frieren\') returns Frieren with poster and infoUrl',
      () async {
        final results = await client.search('frieren');
        expect(results, isNotEmpty);
        final hasFrieren = results.any(
          (item) =>
              item.enTitle.toLowerCase().contains('frieren') ||
              item.jpTitle.toLowerCase().contains('frieren'),
        );
        expect(hasFrieren, isTrue);
        expect(results.first.posterUrl, startsWith('http'));
        expect(results.first.infoUrl, contains('/info/'));
      },
      timeout: const Timeout(Duration(seconds: 30)),
    );

    test(
      'fetchDetail for Frieren returns 28 episodes, synopsis, poster, watchOrder, similar',
      () async {
        const url =
            'https://9anime.ms/info/64d30-frieren-beyond-journeys-end-online';
        final detail = await client.fetchDetail(url);
        expect(detail.enTitle.toLowerCase(), contains('frieren'));
        expect(detail.episodes.length, 28);
        expect(detail.synopsis, isNotEmpty);
        expect(detail.posterUrl, startsWith('http'));
        expect(detail.watchOrder, isNotEmpty);
        expect(detail.similar, isNotEmpty);
      },
      timeout: const Timeout(Duration(seconds: 30)),
    );

    test(
      'resolveWatch for Frieren EP 1 returns playable #EXTM3U HLS stream',
      () async {
        const watchUrl =
            'https://9anime.ms/64d30-watch-frieren-beyond-journeys-end-episode-1-online';
        final session = await resolver.resolveWatch(
          watchUrl,
          lang: AudioTrack.sub,
          animeSlug: '64d30-frieren-beyond-journeys-end-online',
        );
        expect(session.nativeSources, isNotEmpty);

        final firstSource = session.nativeSources.first;
        expect(firstSource.m3u8Url, startsWith('http'));

        final dio = Dio(
          BaseOptions(
            connectTimeout: const Duration(seconds: 15),
            receiveTimeout: const Duration(seconds: 15),
            responseType: ResponseType.plain,
          ),
        );
        final m3u8Response = await dio.get<String>(
          firstSource.m3u8Url,
          options: Options(headers: firstSource.headers),
        );
        expect(m3u8Response.statusCode, 200);
        expect(m3u8Response.data ?? '', contains('#EXTM3U'));
      },
      timeout: const Timeout(Duration(seconds: 45)),
    );

    test(
      'XPathRuleEngine.search with assets/rules/9anime_ms.json finds Frieren',
      () async {
        final raw = await File('assets/rules/9anime_ms.json').readAsString();
        final rule = KazumiRule.fromJson(
          Map<String, dynamic>.from(jsonDecode(raw) as Map),
          builtIn: true,
        );

        final results = await ruleEngine.search(rule, 'frieren');
        expect(results, isNotEmpty);
        expect(
          results.any((r) => r.title.toLowerCase().contains('frieren')),
          isTrue,
        );
        expect(results.first.url, startsWith('https://9anime.ms/'));
      },
      timeout: const Timeout(Duration(seconds: 30)),
    );
  });
}
