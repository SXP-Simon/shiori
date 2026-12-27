import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shiori/data/nine_anime/stream_resolver.dart';
import 'package:shiori/models/anime_models.dart';

const _origin = 'https://video.example.org';
const _mirror = 'https://mirror.example.org';
const _video =
    '#EXT-X-STREAM-INF:BANDWIDTH=7245000,AVERAGE-BANDWIDTH=1609000,'
    'RESOLUTION=1920x1080,CODECS="avc1.640032,mp4a.40.2",SUBTITLES="subs"';
const _languages =
    'en ar ca zh-Hans zh-Hant hr cs da nl fi fr de el he hu id it '
    'ja ko ms pl pt-BR pt-PT ro ru es-419 es-ES sv th tr uk vi und';
final _master = [
  '#EXTM3U',
  '#EXT-X-VERSION:7',
  '#EXT-X-INDEPENDENT-SEGMENTS',
  for (final code in _languages.split(' '))
    '#EXT-X-MEDIA:TYPE=SUBTITLES,GROUP-ID="subs",NAME="${code == 'en' ? 'English' : code}",'
        'LANGUAGE="$code",DEFAULT=${code == 'en' ? 'YES' : 'NO'},AUTOSELECT=YES,URI="s/$code.m3u8"',
  _video,
  '1080/main.m3u8?value=a%2Bb&value=c%2Fd',
].join('\n');
const _rendition = '''#EXTM3U
#EXT-X-VERSION:3
#EXT-X-TARGETDURATION:1483
#EXT-X-MEDIA-SEQUENCE:0
#EXT-X-PLAYLIST-TYPE:VOD
#EXTINF:1482.176,
en.vtt
#EXT-X-ENDLIST
''';
const _vtt = 'WEBVTT\n\n00:00.000 --> 00:01.000\nExample\n';

class _Site {
  final dio = Dio();
  late final resolver = StreamResolver(dio: dio);
  final requests = <RequestOptions>[];
  FutureOr<ResponseBody> Function(Uri)? respond;

  _Site() {
    addTearDown(() => dio.close(force: true));
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (request, handler) async {
          final path = request.uri.path;
          final page = switch (path) {
            '/one' =>
              '''<article data-ix-watch='{"ep":1,"wf":{"p":"/r/","s":{"main":"m"},"l":{"sub":"s"}},"mr":{"k":"s","i":"1"}}'></article>''',
            '/r/mss1.1' => 'f.src = "https://watch.example.org/episode";',
            '/episode' =>
              '''<article data-cfg='{"alt":["$_mirror"],"sources":[{"id":"first","name":"Example","url":"$_origin/a/master.m3u8","duration":1482.176}]}'></article>''',
            _ => null,
          };
          if (page != null) {
            handler.resolve(
              Response<String>(
                requestOptions: request,
                data: page,
                statusCode: 200,
              ),
            );
            return;
          }
          requests.add(request);
          final body =
              await respond?.call(request.uri) ??
              ResponseBody.fromString(switch (path) {
                '/a/master.m3u8' => _master,
                '/a/s/en.m3u8' => _rendition,
                '/a/s/en.vtt' => _vtt,
                _ => throw StateError('Unexpected media request'),
              }, 200);
          handler.resolve(
            Response<ResponseBody>(
              requestOptions: request,
              data: body,
              statusCode: body.statusCode,
            ),
          );
        },
      ),
    );
  }

  Future<HlsStreamSource> source() async => (await resolver.resolveWatch(
    'https://watch.example.org/one',
  )).nativeSources.single;
}

void main() {
  for (final mirror in [false, true]) {
    test(
      'one master opens the original variant and all 33 labels (mirror: $mirror)',
      () async {
        final site = _Site();
        final original = await site.source();
        final host = mirror ? _mirror : _origin;
        final prepared = await site.resolver.prepareNative(
          original,
          overrideUrl: mirror ? original.alternateUrl(0) : null,
        );
        expect(site.requests.map((r) => r.uri.toString()), [
          '$host/a/master.m3u8',
        ]);
        expect(
          prepared.m3u8Url,
          '$host/a/1080/main.m3u8?value=a%2Bb&value=c%2Fd',
        );
        expect(prepared.durationSeconds, original.durationSeconds);
        expect(prepared.headers, same(original.headers));
        expect(prepared.subtitles.map((s) => s.lang), _languages.split(' '));
        expect(original.subtitles, isEmpty);
        final english = prepared.subtitles.first;
        expect(english.label, 'English');
        expect(await english.loadVtt(site.resolver.fetchSubtitleVtt), _vtt);
        expect(site.requests.skip(1).map((r) => r.uri.toString()), [
          '$host/a/s/en.m3u8',
          '$host/a/s/en.vtt',
        ]);
        for (final request in site.requests) {
          expect(request.followRedirects, isFalse);
          expect(request.maxRedirects, 0);
          expect(request.responseType, ResponseType.stream);
          expect(
            request.headers,
            containsPair('Referer', original.headers['Referer']),
          );
        }
      },
    );
  }

  test(
    'downloads, custom sources, sidecars and cancelled probes make no requests',
    () async {
      final site = _Site();
      final source = await site.source();
      for (final item in [
        HlsStreamSource(id: 'native', name: 'Fake', m3u8Url: source.m3u8Url),
        HlsStreamSource(
          id: 'external',
          name: 'Sidecar',
          m3u8Url: source.m3u8Url,
          headers: source.headers,
          subtitles: const [
            SubtitleItem(label: 'English', lang: 'en', url: '$_origin/en.vtt'),
          ],
        ),
      ]) {
        expect(await site.resolver.prepareNative(item), same(item));
      }
      expect(
        await site.resolver.forDownloads().prepareNative(source),
        same(source),
      );
      expect(
        await site.resolver.prepareNative(
          source,
          cancelToken: CancelToken()..cancel(),
        ),
        same(source),
      );
      expect(
        await site.resolver.prepareNative(
          source,
          overrideUrl: 'https://other.example.org/a/master.m3u8',
        ),
        same(source),
      );
      expect(site.requests, isEmpty);
    },
  );

  test(
    'multiple variants, external audio, restrictions or ambiguous tracks keep the master',
    () async {
      final site = _Site();
      final source = await site.source();
      for (final text in [
        '$_master\n$_video\n720/alt.m3u8',
        _master.replaceFirst(_video, '$_video,AUDIO="dubs"'),
        _master.replaceFirst('TYPE=SUBTITLES', 'TYPE=AUDIO'),
        _master.replaceFirst('DEFAULT=YES', 'FORCED=YES,DEFAULT=YES'),
        _master.replaceFirst(
          _video,
          '#EXT-X-SESSION-KEY:METHOD=AES-128,URI="key"\n$_video',
        ),
        _master.replaceFirst('s/en.m3u8', '$_mirror/s/en.m3u8'),
        _master.replaceFirst('1080/main', '//other.example.org/main'),
        _master.replaceFirst('s/en.m3u8', 's/ja.m3u8'),
        _master.replaceFirst('s/en.m3u8', 'http://127.0.0.1/private.m3u8'),
        '#EXTM3U\n#EXTINF:2,\nsegment.ts',
        '$_master\n${'\n' * 65536}',
      ]) {
        site.respond = (_) => ResponseBody.fromString(text, 200);
        expect(await site.resolver.prepareNative(source), same(source));
      }
      for (final rejected in [
        ResponseBody.fromString(_master, 200, isRedirect: true),
        ResponseBody.fromString(
          _master,
          200,
          headers: {
            Headers.contentLengthHeader: ['70000'],
          },
        ),
      ]) {
        site.respond = (_) => rejected;
        expect(await site.resolver.prepareNative(source), same(source));
      }
      site.respond = (_) => ResponseBody.fromString(_master, 302);
      final backup = source.alternateUrl(0);
      expect(
        (await site.resolver.prepareNative(
          source,
          overrideUrl: backup,
        )).m3u8Url,
        backup,
      );
      expect(
        site.requests.every((r) => r.uri.path == '/a/master.m3u8'),
        isTrue,
      );
    },
  );

  test(
    'a subtitle playlist must be one complete, same-origin VOD WebVTT file',
    () async {
      final site = _Site();
      const url = '$_origin/a/s/en.m3u8';
      for (final text in [
        _rendition.replaceFirst('en.vtt', '$_mirror/sub.vtt'),
        _rendition.replaceFirst('en.vtt', 'next.m3u8'),
        _rendition.replaceFirst('en.vtt', 'en.vtt\n#EXTINF:10,\ntwo.vtt'),
        _rendition.replaceFirst('#EXT-X-ENDLIST', ''),
        _rendition.replaceFirst('en.vtt', '#EXT-X-BYTERANGE:8\nen.vtt'),
        _rendition.replaceFirst(
          'en.vtt',
          '#EXT-X-KEY:METHOD=AES-128,URI="key"\nen.vtt',
        ),
      ]) {
        site.respond = (_) => ResponseBody.fromString(text, 200);
        expect(await site.resolver.fetchSubtitleVtt(url), isNull);
      }
      expect(site.requests.every((r) => r.uri.toString() == url), isTrue);
      site.respond = (uri) => ResponseBody.fromString(
        uri.path.endsWith('.vtt') ? '<html>denied</html>' : _rendition,
        200,
      );
      expect(await site.resolver.fetchSubtitleVtt(url), isNull);
    },
  );

  testWidgets('one deadline covers both playlist and caption body', (
    tester,
  ) async {
    final site = _Site();
    site.respond = (uri) => Future.delayed(
      const Duration(seconds: 4),
      () => ResponseBody.fromString(
        uri.path.endsWith('.vtt') ? _vtt : _rendition,
        200,
      ),
    );
    final result = site.resolver.fetchSubtitleVtt('$_origin/a/s/en.m3u8');
    await tester.pump(const Duration(seconds: 9));
    expect(await result, isNull);
    expect(site.requests, hasLength(2));
    expect(site.requests.last.cancelToken?.isCancelled, isTrue);
  });

  for (final cancel in [false, true]) {
    testWidgets('a blocked probe releases playback (cancel: $cancel)', (
      tester,
    ) async {
      final site = _Site();
      final pending = site.source();
      await tester.pump(const Duration(milliseconds: 10));
      final source = await pending;
      final gate = Completer<ResponseBody>();
      site.respond = (_) => gate.future;
      final token = CancelToken();
      final result = site.resolver.prepareNative(source, cancelToken: token);
      await tester.pump(const Duration(milliseconds: 10));
      if (cancel) token.cancel();
      await tester.pump(cancel ? Duration.zero : const Duration(seconds: 3));
      expect(await result, same(source));
      expect(token.isCancelled, cancel);
      expect(site.requests.single.cancelToken?.isCancelled, isTrue);
      gate.complete(ResponseBody.fromString(_master, 200));
      await tester.pump();
    });
  }
}
