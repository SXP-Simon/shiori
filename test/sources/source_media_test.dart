import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/data/sources/source_http.dart';
import 'package:shiori/data/sources/source_library.dart';

import 'fixtures.dart';

Matcher rejects(SourceIssue issue) =>
    throwsA(isA<SourceFailure>().having((e) => e.issue, 'issue', issue));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));
  Future<(SourceLibrary, SourceRoad, SourceFixture)> session({
    Map<String, dynamic>? rule,
  }) async {
    final reader = SourceFixture();
    final library = await installed(reader, rule ?? xpathRule());
    addTearDown(library.dispose);
    final row = (await library.search([testName]).single).roads.single;
    reader.requests.clear();
    return (library, row, reader);
  }

  test(
    'subtitle retrieval never falls back to a third-party or app endpoint',
    () async {
      final (library, road, reader) = await session();
      const uri = 'https://a.example/show.vtt';
      reader.reply = (_, _) =>
          '\ufeffWEBVTT\n\n00:00:00.000 --> 00:00:01.000\n字幕';
      expect(await library.subtitle(road.sourceId, uri), startsWith('WEBVTT'));
      expect(reader.requests.single.headers['Referer'], 'https://a.example/');
      for (final url in [
        'https://cdn.example/show.vtt',
        'https://a.example/test.html',
        'https://127.0.0.1/test.vtt',
      ]) {
        expect(await library.subtitle(road.sourceId, url), isNull);
      }
      expect(
        await library.subtitle(
          road.sourceId,
          uri,
          cancelToken: CancelToken()..cancel(),
        ),
        isNull,
      );
      expect(reader.requests, hasLength(1));
      reader.reply = (_, _) => '<html>check</html>';
      expect(await library.subtitle(road.sourceId, uri), isNull);
      reader.reply = (_, _) => SourceDocument(
        Uri.parse('https://other.example/file.vtt'),
        'WEBVTT\n',
      );
      expect(await library.subtitle(road.sourceId, uri), isNull);
      await library.setEnabled(road.sourceId, false);
      expect(await library.subtitle(road.sourceId, uri), isNull);
      expect(reader.requests, hasLength(3));
    },
  );

  test(
    'select HLS when available; preserve safe declared headers and same-site VTT tracks',
    () async {
      final (library, road, reader) = await session(
        rule: xpathRule()
          ..['userAgent'] = 'Fixture UA'
          ..['referer'] = 'https://a.example/watch/',
      );
      reader.reply = (_, _) => '''
      <video src="/movie.mp4">
        <source src="https://cdn.example/video?session=ab" type="application/vnd.apple.mpegurl">
        <track srclang="zh" label="中文" src="../captions.zh.vtt">
        <track srclang="en" src="https://other.example/track.vtt">
        <track srclang="ja" src="/subtitle.js">
      </video>''';
      final media = await library.resolve(road, 1, hlsOnly: true);
      expect(media.m3u8Url, 'https://cdn.example/video?session=ab');
      expect(media.headers, {
        'User-Agent': 'Fixture UA',
        'Referer': 'https://a.example/watch/',
      });
      expect(reader.requests.single.headers, media.headers);
      expect(media.subtitles.single.url, 'https://a.example/captions.zh.vtt');
      expect(media.subtitles.single.label, '中文');
      expect(reader.played.single.toString(), media.m3u8Url);
    },
  );

  test(
    'selected video excludes preview, chapter and metadata tracks',
    () async {
      final (library, road, reader) = await session();
      reader.reply = (_, _) => '''
      <video src="/preview.mp4"><track srclang="zh" src="/preview.vtt"></video>
      <video>
        <source src="/show.m3u8">
        <track kind="metadata" srclang="zh" src="/thumbnails.vtt">
        <track kind="chapters" srclang="zh" src="/chapters.vtt">
        <track kind="Captions" srclang="en" src="/show.en.vtt">
        <track kind="subtitles" srclang="zh" src="/show.zh.vtt">
      </video>''';
      for (final offline in [true, false]) {
        final media = await library.resolve(road, 1, hlsOnly: offline);
        expect(media.m3u8Url, 'https://a.example/show.m3u8');
        expect(media.subtitles.map((s) => s.url), [
          'https://a.example/show.en.vtt',
          'https://a.example/show.zh.vtt',
        ]);
      }
    },
  );

  test(
    'a single player can declare the stream separately from its tracks',
    () async {
      final (library, road, reader) = await session();
      reader.reply = (_, _) => '''
      <video><track srclang="zh" src="/show.vtt"></video>
      <script>var player_info={"url":"/show.m3u8"};</script>''';
      final media = await library.resolve(road, 1);
      expect(media.subtitles.single.url, 'https://a.example/show.vtt');
    },
  );

  test(
    'skips XML DASH before selecting a playable file on the same page',
    () async {
      final (library, road, reader) = await session();
      for (final page in [
        '<video src="/entry.MPD?ticket=1"><source src="/movie.mp4"></video>',
        '<video><source src="/stream" type="Application/Dash+XML; charset=utf-8"><source src="/movie.mp4"></video>',
        '<script type="application/json" id="player">{"sources":[{"src":"/dash.mp4","type":"application/dash+xml"},{"src":"/movie.mp4"}]}</script>',
      ]) {
        reader.reply = (_, _) => page;
        expect(
          (await library.resolve(road, 1)).m3u8Url,
          'https://a.example/movie.mp4',
        );
      }
      reader.reply = (_, _) => '<video src="/only.mpd"></video>';
      await expectLater(
        library.resolve(road, 1),
        rejects(SourceIssue.unsupported),
      );
      reader.reply = (_, _) => SourceDocument(
        Uri.parse('https://a.example/media'),
        '<MPD/>',
        mime: 'application/dash+xml',
      );
      await expectLater(
        library.resolve(road, 1),
        rejects(SourceIssue.unsupported),
      );
      expect(
        reader.played.map((item) => item.path),
        everyElement('/movie.mp4'),
      );
    },
  );

  test(
    'player declarations keep OP/ED times on the chosen video only',
    () async {
      final (library, road, reader) = await session();
      reader.reply = (_, _) => '''
        <script type="application/json" id="player">{"sources":[
          {"file":"/teaser.mp4","intro":{"start":0,"end":60}},
          {"file":"/show.m3u8","outro":{"start":1375,"end":1438}}
        ]}</script>''';
      final media = await library.resolve(road, 1);
      expect(media.m3u8Url, endsWith('/show.m3u8'));
      expect(media.sections.single.start, const Duration(seconds: 1375));
      expect(media.sections.single.end, const Duration(seconds: 1438));
    },
  );

  test(
    'explicit HTML, JSON and VideoObject declarations support direct public media',
    () async {
      final (library, road, reader) = await session();
      for (final sample in [
        '<video data-src="/show.m3u8"></video>',
        '<meta property="og:video:url" content="/show.m3u8">',
        '<script type="application/ld+json">{"@type":"VideoObject","contentUrl":"/show.m3u8"}</script>',
        '<script type="application/ld+json">{"@graph":[{"@type":"VideoObject","contentUrl":"/show.m3u8"}]}</script>',
        '<script type="application/json" id="player">{"sources":[{"src":"/show.m3u8"}]}</script>',
        '<script>var player_info={"url":"/show.m3u8","encrypt":0};</script>',
        '<script>window.player_aaaa={"url":"/show.m3u8","encrypt":0};</script>',
        '<iframe src="https://player.example.com/dp.php?url=https%3A%2F%2Fa.example%2Fshow.m3u8"></iframe>',
        SourceDocument(
          Uri.parse('https://a.example/show.json'),
          '{"file":"/show.m3u8"}',
          mime: 'application/json',
        ),
        '<div>${'文' * 9000}</div><video><source src="/show.m3u8"></video>',
      ]) {
        reader.requests.clear();
        reader.reply = (_, _) => sample;
        final media = await library.resolve(road, 1);
        expect(media.m3u8Url, 'https://a.example/show.m3u8');
        expect(reader.requests, hasLength(1));
      }
      reader.reply = (_, _) => '<video src="/show.mp4"></video>';
      expect(
        (await library.resolve(road, 1)).m3u8Url,
        'https://a.example/show.mp4',
      );
      await expectLater(
        library.resolve(road, 1, hlsOnly: true),
        rejects(SourceIssue.unsupported),
      );
      reader.reply = (request, _) => SourceDocument(
        request.uri,
        '',
        mime: 'application/vnd.apple.mpegurl',
      );
      expect(
        (await library.resolve(road, 1, hlsOnly: true)).m3u8Url,
        'https://a.example/ep/1',
      );
    },
  );

  test('MacCMS URL decoding keeps the original signed query bytes', () async {
    final (library, road, reader) = await session();
    const signed =
        'https://cdn.example/show.m3u8?sig=a%2Bb%2Fc%3D&key=foo%26bar';
    for (final address in [signed, Uri.encodeComponent(signed)]) {
      for (final encoding in [1, 2]) {
        final payload = jsonEncode({
          'encrypt': encoding,
          'url': encoding == 1 ? address : base64Encode(utf8.encode(address)),
        });
        reader.reply = (_, _) => '<script>var player_info=$payload;</script>';
        final media = await library.resolve(road, 1);
        expect(media.m3u8Url, signed, reason: 'encoding $encoding');
      }
    }
  });

  test(
    'no arbitrary JSON, scripts, untrusted frames, encrypted or challenge data',
    () async {
      final (library, road, reader) = await session();
      for (final sample in [
        '<script>fetch("/example.m3u8")</script>',
        '<script>var player_info={"url":"/private.m3u8","encrypt":2};</script>',
        '<script>var player_info={"url":"/private.m3u8"};document.write("unsafe");</script>',
        '<script src="/remote.js">var player_info={"url":"/private.m3u8"};</script>',
        '<script type="application/ld+json">{"@type":"NewsArticle","url":"/wrong.m3u8"}</script>',
        '<script type="application/json">{"url":"/wrong.m3u8"}</script>',
        '<iframe src="https://unreviewed.example/player"></iframe>',
        '<video src="file:///tmp/movie.mp4"></video>',
        '<video src="http://localhost:9000/video"></video>',
        '<video src="https://127.0.0.1/video.mp4"></video>',
        '<video src="javascript:alert(0)"></video>',
        '<iframe src="/ep/1"></iframe>',
      ]) {
        reader.requests.clear();
        reader.reply = (_, _) => sample;
        await expectLater(
          library.resolve(road, 1),
          rejects(SourceIssue.unsupported),
          reason: sample,
        );
        expect(reader.requests, hasLength(1));
        expect(reader.played, isEmpty);
        expect(library.pageFor(road, 1)?.host, 'a.example');
      }
    },
  );

  test('reviewed nested pages are bounded by host and hop count', () async {
    final (library, road, reader) = await session();
    reader.reply = (req, _) => req.uri.path == '/frame'
        ? '<video src="/show.m3u8"></video>'
        : '<iframe class="player" src="/frame"></iframe>';
    final media = await library.resolve(road, 1);
    expect(media.m3u8Url, 'https://a.example/show.m3u8');
    expect(reader.requests.map((r) => r.uri.path), ['/ep/1', '/frame']);
    reader.requests.clear();
    reader.reply = (req, _) =>
        '<iframe src="/frame/${reader.requests.length}"></iframe>';
    await expectLater(
      library.resolve(road, 1),
      rejects(SourceIssue.unsupported),
    );
    expect(reader.requests, hasLength(3));
  });

  test('respect a rule that explicitly disables native playback', () async {
    final (library, road, reader) = await session(
      rule: xpathRule()..['useNativePlayer'] = false,
    );
    await expectLater(
      library.resolve(road, 1),
      rejects(SourceIssue.unsupported),
    );
    expect(reader.requests, isEmpty);
    expect(library.pageFor(road, 1)?.toString(), 'https://a.example/ep/1');
  });

  test(
    'disable, external cancellation and removal interrupt active lookups',
    () async {
      final (library, road, reader) = await session();
      reader.reply = (req, token) async {
        await token.whenCancel;
        return '<video src="/show.m3u8"></video>';
      };
      final cancel = CancelToken();
      final first = library.resolve(road, 1, cancelToken: cancel);
      cancel.cancel();
      await expectLater(first, rejects(SourceIssue.cancelled));
      final second = library.resolve(road, 1);
      final check = expectLater(second, rejects(SourceIssue.cancelled));
      await library.setEnabled(road.sourceId, false);
      await check;
      expect(reader.played, isEmpty);
      await library.remove(road.sourceId);
      expect(library.pageFor(road, 1), isNull);
      await expectLater(
        library.resolve(road, 1),
        rejects(SourceIssue.cancelled),
      );
    },
  );

  test(
    'supports nested JSON player configs, MacPlayerConfig/videoConfig, and iframe src/m3u8 params',
    () async {
      final (library, road, reader) = await session();
      for (final sample in [
        '<script>var MacPlayerConfig={"video":{"url":"/show.m3u8"}};  </script>',
        '<script>const videoConfig={"data":{"src":"/show.m3u8"}};</script>',
        '<script>window.__PLAYER_DATA__={"url":"/show.m3u8"};</script>',
        '<iframe src="https://player.example.com/embed?src=https%3A%2F%2Fa.example%2Fshow.m3u8"></iframe>',
        '<iframe src="https://player.example.com/embed?m3u8=https%3A%2F%2Fa.example%2Fshow.m3u8"></iframe>',
      ]) {
        reader.requests.clear();
        reader.reply = (_, _) => sample;
        final media = await library.resolve(road, 1);
        expect(media.m3u8Url, 'https://a.example/show.m3u8', reason: sample);
      }
      // Trailing script statements remain rejected.
      reader.reply = (_, _) =>
          '<script>var videoConfig={"url":"/show.m3u8"};eval("x");</script>';
      await expectLater(
        library.resolve(road, 1),
        rejects(SourceIssue.unsupported),
      );
    },
  );
}
