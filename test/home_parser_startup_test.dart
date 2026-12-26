import 'dart:isolate';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shiori/data/nine_anime/nine_anime_client.dart';
import 'package:shiori/data/nine_anime/nine_anime_parser.dart';
import 'package:shiori/models/anime_models.dart';

String _homeHtml(int count) {
  final cards = List.generate(
    count,
    (i) =>
        '''
    <article class="ix-card" data-deck-ref="card-$i">
      <img data-src="/images/$i.jpg">
      <h3><a href="/info/series-$i" data-ix-jp="作品 $i">Series $i</a></h3>
      <span class="ep">EP $i</span>
      <span class="tg"><i class="s">$i</i><i class="d">1</i></span>
      <small>TV · 2026</small>
    </article>
  ''',
  ).join();
  return '''
    <section class="ix-bento">
      <article class="ix-bento__tile" data-deck-ref="hero">
        <img src="//img.example/banner.jpg" data-ix-alt="/poster.jpg">
        <h2><a href="/info/featured" data-ix-jp="月の光">Moon &amp; Stars</a></h2>
        <a class="ix-btn pri" href="/watch-featured">Play</a>
      </article>
    </section>
    <section data-ix-fresh>$cards</section>
    <section data-ix-board="week">
      <div class="ix-p1"><a href="/info/one">First</a></div>
      <ol class="ix-prs"><li class="ix-pr"><a href="/info/two">Second</a></li></ol>
    </section>
    <section data-ix-board="all">
      <div class="ix-p1"><a href="/info/classic">Classic</a></div>
    </section>
  ''';
}

class _LocalHome extends Fake implements Dio {
  _LocalHome(this.html, {this.timeout = false}) {
    addTearDown(port.close);
  }

  // Neither the client nor its original response may cross isolate boundaries.
  final port = ReceivePort();
  final String html;
  final bool timeout;
  int requests = 0;

  @override
  Future<Response<T>> get<T>(
    String path, {
    Object? data,
    Map<String, dynamic>? queryParameters,
    Options? options,
    CancelToken? cancelToken,
    ProgressCallback? onReceiveProgress,
  }) async {
    requests++;
    expect(path, '${NineAnimeClient.baseUrl}/home');
    expect(options?.responseType, ResponseType.plain);
    final request = RequestOptions(path: path);
    if (timeout) {
      throw DioException(
        requestOptions: request,
        type: DioExceptionType.receiveTimeout,
      );
    }
    return Response<T>(
      requestOptions: request,
      extra: {'port': port},
      data: html as T,
    );
  }
}

class _RecordingParser extends NineAnimeParser {
  final calls = <String>[];
  final failure = const FormatException('custom parser failed');

  @override
  HomeFeed parseHomeHtml(String html) {
    calls.add(html);
    throw failure;
  }
}

void main() {
  test(
    'A small local page retains titles, URLs, counts and rankings',
    () async {
      final dio = _LocalHome(_homeHtml(2));
      final feed = await NineAnimeClient(dio: dio).fetchHome();
      final hero = feed.featured.single;
      expect(hero.enTitle, 'Moon & Stars');
      expect(hero.jpTitle, '月の光');
      expect(hero.backdropUrl, 'https://img.example/banner.jpg');
      expect(hero.posterUrl, '${NineAnimeClient.baseUrl}/poster.jpg');
      expect(hero.directWatchUrl, '${NineAnimeClient.baseUrl}/watch-featured');
      expect(feed.fresh.last.subCount, 1);
      expect(feed.fresh.last.dubCount, 1);
      expect(feed.topWeek.last.rank, 2);
      expect(feed.topAll.single.slug, 'classic');
      expect(dio.requests, 1);
    },
  );

  test(
    'A large local page matches the direct parser across all sections',
    () async {
      final html = _homeHtml(240);
      expect(html.length, greaterThan(64 * 1024));
      final dio = _LocalHome(html);
      final feed = await NineAnimeClient(dio: dio).fetchHome();
      expect(feed.fresh, hasLength(240));
      expect(feed.fresh.last.jpTitle, '作品 239');
      expect(feed.fresh.last.ref, 'card-239');
      expect(
        feed.toJson(),
        const NineAnimeParser().parseHomeHtml(html).toJson(),
      );
      expect(dio.requests, 1);
    },
  );

  test(
    'A malformed large page propagates the parse error without retry',
    () async {
      final html = _homeHtml(
        240,
      ).replaceFirst('/info/featured', 'bad scheme:demo');
      final dio = _LocalHome(html);
      await expectLater(
        NineAnimeClient(dio: dio).fetchHome(),
        throwsFormatException,
      );
      expect(dio.requests, 1);
    },
  );

  test('Injected parsers retain caller state and exact exceptions', () async {
    final html = _homeHtml(240);
    final parser = _RecordingParser();
    final client = NineAnimeClient(dio: _LocalHome(html), parser: parser);
    await expectLater(client.fetchHome(), throwsA(same(parser.failure)));
    expect(parser.calls, [html]);
  });

  test('A receive timeout retries once and never invokes the parser', () async {
    final dio = _LocalHome('', timeout: true);
    final parser = _RecordingParser();
    final client = NineAnimeClient(dio: dio, parser: parser);
    await expectLater(
      client.fetchHome(),
      throwsA(
        isA<DioException>().having(
          (e) => e.type,
          'type',
          DioExceptionType.receiveTimeout,
        ),
      ),
    );
    expect(dio.requests, 2);
    expect(parser.calls, isEmpty);
  });
}
