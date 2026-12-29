import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter_test/flutter_test.dart';
import 'package:shiori/data/sources/source_http.dart';
import 'package:shiori/data/sources/source_models.dart';
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/models/playback_sections.dart';
import 'package:shiori/services/player/playback_gateway.dart';
import 'package:shiori/services/player/hls_sections.dart';

/// Keep real DNS screening and gateway HTTP behavior. Only the final socket
/// points to an owned, local fixture instead of the addressed CDN.
class _Reader extends PublicSourceReader {
  _Reader(this.port)
    : super(
        lookup: (name) async => [
          InternetAddress('93.184.216.34'),
          if (name == 'private.example') InternetAddress('192.168.0.8'),
        ],
      );

  final int port;

  @override
  HttpClient createHttpClient() => _FixtureClient(port);
}

class _FixtureClient extends Fake implements HttpClient {
  _FixtureClient(this.port);
  final int port;
  final client = HttpClient();

  @override
  set connectionTimeout(Duration? duration) =>
      client.connectionTimeout = duration;
  @override
  set maxConnectionsPerHost(int? max) => client.maxConnectionsPerHost = max;
  @override
  set findProxy(String Function(Uri)? proxy) => client.findProxy = proxy;

  @override
  Future<HttpClientRequest> openUrl(String method, Uri uri) => client.openUrl(
    method,
    uri.replace(
      scheme: 'http',
      host: '127.0.0.1',
      port: port,
      path: '/${uri.host}${uri.path}',
    ),
  );

  @override
  void close({bool force = false}) => client.close(force: force);
}

// Do not capture a server or a test harness when spawning an isolate.
PublicSourceReader Function() _factory(int port) =>
    () => _Reader(port);

typedef _Reply = ({int status, HttpHeaders headers, List<int> data});

final _mp4 = Uint8List(1024)
  ..setAll(0, [0, 0, 0, 32, ...ascii.encode('ftypisom')]);
final _ts = Uint8List(188 * 3)
  ..[0] = 0x47
  ..[188] = 0x47
  ..[376] = 0x47;

List<Uri> _links(_Reply reply) => RegExp(
  r'http://127\.0\.0\.1:[0-9]+/[A-Za-z0-9_-]{22}\.[a-z0-9]+',
).allMatches(utf8.decode(reply.data)).map((m) => Uri.parse(m[0]!)).toList();

Future<void> _until(bool Function() predicate) async {
  final watch = Stopwatch()..start();
  while (!predicate() && watch.elapsedMilliseconds < 3000) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  expect(predicate(), isTrue);
}

void main() {
  late HttpServer server;
  late HttpClient client;
  late CancelToken token;
  late FutureOr<void> Function(HttpRequest) handle;
  final issues = <SourceIssue>[];
  final startupErrors = <SourceIssue>[];
  final hits = <HttpRequest>[];

  setUp(() async {
    hits.clear();
    issues.clear();
    startupErrors.clear();
    handle = (request) => request.response.statusCode = 404;
    token = CancelToken();
    client = HttpClient()..findProxy = (_) => 'DIRECT';
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      hits.add(request);
      try {
        await handle(request);
        await request.response.close();
      } on IOException {
        // Expected if the actor is cancelled during a transfer.
      }
    });
  });

  tearDown(() async {
    token.cancel();
    client.close(force: true);
    await server.close(force: true);
  });

  Future<Uri> open(
    String path, {
    Map<String, String> headers = const {},
    bool filterAds = true,
    bool sidecars = false,
    void Function(HlsTimeline)? onTimeline,
  }) => PlaybackGateway.openForTesting(
    HlsStreamSource(
      id: 'a',
      name: 'media',
      m3u8Url: 'https://entry.example/$path',
      headers: headers,
      subtitles: [
        if (sidecars)
          const SubtitleItem(label: 'EN', lang: 'en', url: 'captions.vtt'),
      ],
    ),
    token,
    (issue, {required startup}) {
      if (startup) startupErrors.add(issue);
      issues.add(issue);
    },
    _factory(server.port),
    filterAds: filterAds,
    onTimeline: onTimeline,
  );

  Future<_Reply> fetch(
    Uri uri, {
    String method = 'GET',
    String? range,
    Map<String, String> headers = const {},
  }) async {
    final request = await client.openUrl(method, uri);
    if (range != null) request.headers.set('range', range);
    headers.forEach(request.headers.set);
    final response = await request.close();
    final data = await response.fold<List<int>>(
      [],
      (all, item) => all..addAll(item),
    );
    return (status: response.statusCode, headers: response.headers, data: data);
  }

  test(
    'validates redirects and rewrites audio, video, keys, map and byte ranges',
    () async {
      handle = (request) {
        final out = request.response;
        out.headers.set('set-cookie', 'tracking=never-forward-this');
        switch (request.uri.path) {
          case '/entry.example/select':
            out.statusCode = 302;
            out.headers.set(
              'location',
              'https://cdn.example/b/main.m3u8?signature=hidden',
            );
          case '/cdn.example/b/main.m3u8':
            out.write('''#EXTM3U
#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="a",NAME="Japanese",URI="../audio.m3u8"
#EXT-X-STREAM-INF:BANDWIDTH=123456,AUDIO="a"
video.m3u8?access=hidden
''');
          case '/cdn.example/audio.m3u8':
            out.write('#EXTM3U\n#EXTINF:1,\npart.ts\n#EXT-X-ENDLIST\n');
          case '/cdn.example/part.ts':
            out.add(_ts);
          case '/cdn.example/b/video.m3u8':
            out.write('''#EXTM3U
#EXT-X-MAP:URI="source.mp4"
#EXT-X-KEY:METHOD=AES-128,URI="https://key.example/abc"
#EXTINF:2,
#EXT-X-BYTERANGE:16@64
source.mp4
#EXT-X-ENDLIST
''');
          case '/key.example/abc':
            out.add(List.filled(16, 42));
          case '/cdn.example/b/source.mp4':
            if (request.headers.value('range') == 'bytes=64-79') {
              out.statusCode = 206;
              out.headers.set('content-range', 'bytes 64-79/1024');
              out.add(_mp4.sublist(64, 80));
            } else {
              out.add(_mp4);
            }
          default:
            out.statusCode = 404;
        }
      };
      final uri = await open(
        'select?token=private',
        headers: {
          'Referer': 'https://host.example/profile/13?access=private',
          'Origin': 'https://host.example',
          'User-Agent': 'Shiori',
        },
      );
      expect(uri.host, '127.0.0.1');
      expect(uri.hasQuery, isFalse);
      final master = await fetch(uri, range: 'bytes=0-');
      expect(master.status, 200);
      expect(master.headers.value('set-cookie'), isNull);
      expect(
        master.headers.contentType?.mimeType,
        'application/vnd.apple.mpegurl',
      );
      expect(utf8.decode(master.data), isNot(contains('hidden')));
      expect(utf8.decode(master.data), isNot(contains('.example')));
      expect(hits.first.headers.value('referer'), 'https://host.example/');
      expect(hits[1].headers.value('referer'), isNull);
      expect(hits[1].headers.value('origin'), isNull);
      expect(hits[1].headers.value('user-agent'), 'Shiori');
      expect((await fetch(uri)).data, master.data);
      expect(hits.length, 2);
      final [audio, video] = _links(master);
      final audioList = await fetch(audio);
      expect((await fetch(_links(audioList).single)).data, _ts);
      final media = await fetch(video);
      final [init, key, segment] = _links(media);
      expect((await fetch(init)).data, _mp4);
      expect((await fetch(key)).data, List.filled(16, 42));
      final reply = await fetch(segment, range: 'bytes=64-79');
      expect(reply.status, 206);
      expect(reply.headers.value('content-range'), 'bytes 64-79/1024');
      expect(reply.data, _mp4.sublist(64, 80));
      expect(hits.any((req) => req.headers.value('cookie') != null), isFalse);
      for (final request in hits.skip(1)) {
        expect(request.headers.value('referer'), isNull);
        expect(request.headers.value('origin'), isNull);
        expect(request.headers.value('user-agent'), 'Shiori');
      }
      expect(issues, isEmpty);
    },
  );

  test(
    'forwards direct media with HEAD, initial zero offset, seek and suffix ranges',
    () async {
      handle = (request) {
        final range = request.headers.value('range');
        final out = request.response;
        final (first, last) = switch (range) {
          'bytes=32-47' => (32, 47),
          'bytes=-12' => (1012, 1023),
          _ => (0, 1023),
        };
        if (range != null) {
          out.statusCode = 206;
          out.headers.set('content-range', 'bytes $first-$last/1024');
        }
        out.contentLength = last - first + 1;
        if (request.method != 'HEAD') out.add(_mp4.sublist(first, last + 1));
      };
      final uri = await open('movie.mp4');
      final head = await fetch(uri, method: 'HEAD');
      expect(head.status, 200);
      expect(head.headers.contentLength, 1024);
      expect(head.data, isEmpty);
      expect((await fetch(uri, range: 'bytes=0-')).data, _mp4);
      expect(
        (await fetch(uri, range: 'bytes=32-47')).data,
        _mp4.sublist(32, 48),
      );
      expect((await fetch(uri, range: 'bytes=-12')).data, _mp4.sublist(1012));
      expect((await fetch(uri, range: 'bytes=19-20')).status, 502);
      await _until(() => issues.isNotEmpty);
      expect(issues.single, SourceIssue.invalid);
      expect(startupErrors, isEmpty);
    },
  );

  test(
    'refreshes live lists and reuses capabilities only for identical resources',
    () async {
      var sequence = 10;
      handle = (request) {
        request.response.write('''#EXTM3U
#EXT-X-TARGETDURATION:1
#EXT-X-MEDIA-SEQUENCE:$sequence
#EXTINF:1,
$sequence.ts
#EXTINF:1,
${++sequence}.ts
''');
      };
      final uri = await open('live.m3u8');
      final before = _links(await fetch(uri));
      final after = _links(await fetch(uri));
      expect(after.first, before.last);
      expect(after.last, isNot(before.first));
      expect(hits, hasLength(2));
    },
  );

  test(
    'rejects arbitrary paths, requests from pages, malformed ranges and stale sessions',
    () async {
      handle = (request) => request.response.add(_mp4);
      final uri = await open('movie.mp4');
      for (final other in [
        uri.replace(path: '/movie.mp4'),
        uri.replace(query: 'url=https://entry.example/movie.mp4'),
        uri.replace(path: '/${uri.pathSegments.single}/x'),
      ]) {
        expect((await fetch(other)).status, 404);
      }
      for (final headers in [
        {'Origin': 'https://app.example'},
        {'Authorization': 'Bearer token'},
        {'Cookie': 'user=t'},
        {'Host': 'host.example:${uri.port}'},
      ]) {
        expect((await fetch(uri, headers: headers)).status, 404);
      }
      expect((await fetch(uri, method: 'DELETE')).status, 405);
      for (final range in [
        'bytes=-0',
        'bytes=3-1',
        'bytes=0-1,4-5',
        'bytes=0-10000000000000000000',
      ]) {
        expect((await fetch(uri, range: range)).status, 416);
      }
      final second = await open('movie.mp4');
      expect(second.path, isNot(uri.path));
      expect((await fetch(second.replace(path: uri.path))).status, 404);
      expect(hits, isEmpty);
      expect(issues, isEmpty);
    },
  );

  test(
    'rejects user credentials and cancellation before starting a listener',
    () async {
      final blocked = throwsA(
        isA<SourceFailure>().having(
          (e) => e.issue,
          'issue',
          SourceIssue.blocked,
        ),
      );
      await expectLater(open('movie', headers: {'Cookie': 'x=y'}), blocked);
      await expectLater(
        open('movie', headers: {'Authorization': 'secret'}),
        blocked,
      );
      await expectLater(
        open('movie', headers: {'Origin': 'http://entry.example'}),
        blocked,
      );
      await expectLater(
        open('movie', headers: {'User-Agent': 'x\r\nx-header: malicious'}),
        blocked,
      );
      token.cancel();
      await expectLater(
        open('movie'),
        throwsA(
          isA<SourceFailure>().having(
            (e) => e.issue,
            'issue',
            SourceIssue.cancelled,
          ),
        ),
      );
      expect(hits, isEmpty);
    },
  );

  test(
    'every redirect and nested media host must pass the HTTPS and DNS boundary',
    () async {
      var destination = '';
      handle = (request) {
        final out = request.response;
        if (request.uri.path.endsWith('live.m3u8')) {
          out.write('#EXTM3U\n#EXTINF:1,\n$destination\n');
        } else {
          out.statusCode = 307;
          out.headers.set('location', destination);
        }
      };
      final uri = await open('video');
      final nested = await open('live.m3u8');
      for (final url in [
        'http://site.example/file',
        'https://10.0.0.1/file',
        'file:///local',
        'https://private.example/file',
        '/video',
      ]) {
        destination = url;
        expect((await fetch(uri)).status, 502, reason: url);
      }
      expect(hits, hasLength(5));
      destination = 'https://private.example/seg.ts';
      final segment = _links(await fetch(nested)).single;
      expect((await fetch(segment)).status, 502);
      expect(hits, hasLength(6));
      await _until(() => issues.length >= 6);
      expect(issues, everyElement(SourceIssue.blocked));
      expect(startupErrors, hasLength(5));
    },
  );

  test(
    'rejects content masquerading as media and malformed encryption keys',
    () async {
      List<int> bytes = [];
      handle = (request) => request.response.add(bytes);
      final uri = await open('video.mp4');
      for (final value in [
        '<!doctype html><title>html</title>',
        '<MPD><BaseURL>https://entry.example/</BaseURL></MPD>',
        'xxxxftyp\nfile:/local',
        '#EXTM3U\nfile:///embedded\n',
        '[playlist]\nFile1=https://entry.example/file',
        '#EXTM3U\n#EXTINF:1,\nhttps://127.0.0.1/internal\n',
      ]) {
        bytes = utf8.encode(value);
        expect((await fetch(uri)).status, 502, reason: value);
      }
      bytes = utf8.encode(
        '#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI="key"\n#EXTINF:1,\npart.ts\n',
      );
      final [key, encrypted] = _links(await fetch(uri));
      expect((await fetch(encrypted)).status, 502);
      for (final size in [0, 15, 17, 6000]) {
        bytes = Uint8List(size);
        expect((await fetch(key)).status, 502);
      }
      bytes = Uint8List(PublicSourceReader.maxBytes + 1);
      expect((await fetch(await open('big.m3u8'))).status, 502);
    },
  );

  test(
    'maps per-origin availability, authorization and rate limit failures',
    () async {
      var code = 404;
      handle = (request) => request.response.statusCode = code;
      final uri = await open('movie.mp4');
      for (final item in const {
        404: (404, SourceIssue.missing),
        429: (429, SourceIssue.limited),
        401: (403, SourceIssue.verification),
        504: (504, SourceIssue.timeout),
        500: (502, SourceIssue.unavailable),
      }.entries) {
        code = item.key;
        expect((await fetch(uri)).status, item.value.$1);
        await _until(() => issues.isNotEmpty);
        expect(issues.removeAt(0), item.value.$2);
      }
    },
  );

  test(
    'bounds concurrent transfers and closes every socket on cancellation',
    () async {
      final unblock = Completer<void>();
      handle = (request) async {
        final response = request.response;
        response.contentLength = 1024 * 128;
        response.add(_mp4);
        await response.flush();
        await unblock.future;
      };
      final uri = await open('movie.mp4');
      Future<bool> interrupted() async {
        try {
          await fetch(uri);
        } on IOException {
          return true;
        }
        return false;
      }

      final held = List.generate(8, (_) => interrupted());
      try {
        await _until(() => hits.length == 8);
        expect((await fetch(uri)).status, 503);
        expect(hits.length, 8);
        token.cancel();
        expect(
          await Future.wait(held).timeout(const Duration(seconds: 3)),
          everyElement(isTrue),
        );
        expect(issues, isEmpty);
        await expectLater(fetch(uri), throwsA(isA<IOException>()));
      } finally {
        unblock.complete();
      }
    },
  );

  test(
    'strips disguised PNG header from MPEG-TS segments and serves video/mp2t',
    () async {
      final disguised = BytesBuilder()
        ..add(const [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        ..add(Uint8List(605))
        ..add(_ts);
      handle = (request) {
        final out = request.response;
        switch (request.uri.path) {
          case '/entry.example/disguised.m3u8':
            out.headers.contentType = ContentType(
              'application',
              'vnd.apple.mpegurl',
            );
            out.write(
              '#EXTM3U\n#EXT-X-TARGETDURATION:4\n#EXTINF:4,\nseg1.png\n#EXT-X-ENDLIST\n',
            );
          case '/entry.example/seg1.png':
            out.headers.contentType = ContentType('image', 'png');
            out.add(disguised.toBytes());
          default:
            out.statusCode = 404;
        }
      };

      final playlist = await open('disguised.m3u8');
      final m3u8 = await fetch(playlist);
      expect(m3u8.status, 200);
      final links = _links(m3u8);
      expect(links, hasLength(1));
      expect(links.single.path, endsWith('.ts'));

      final segment = await fetch(links.single);
      expect(segment.status, 200);
      expect(segment.headers.contentType?.mimeType, 'video/mp2t');
      expect(segment.data.length, 188 * 3);
      expect(segment.data[0], 0x47);
      expect(segment.data[188], 0x47);
      expect(segment.data[376], 0x47);
    },
  );

  test(
    'split image prefixes produce consistent segment bytes and length',
    () async {
      final padding = Uint8List(4096)
        ..setAll(0, const [0x89, 0x50, 0x4e, 0x47, 13, 10, 26, 10]);
      final packet = Uint8List.fromList([...padding, ..._ts]);
      handle = (request) async {
        final out = request.response;
        if (request.uri.path.endsWith('.m3u8')) {
          out.write('#EXTM3U\n#EXTINF:1,\nframe.png\n#EXT-X-ENDLIST\n');
          return;
        }
        final range = request.headers.value('range');
        if (range == 'bytes=188-375') {
          out.statusCode = 206;
          out.headers.set('content-range', 'bytes 188-375/${packet.length}');
          out.add(packet.sublist(188, 376));
          return;
        }
        out.bufferOutput = false;
        out.contentLength = packet.length;
        if (request.method == 'HEAD') return;
        out.add(padding);
        await out.flush();
        await Future<void>.delayed(const Duration(milliseconds: 20));
        out.add(_ts);
      };
      final segment = _links(await fetch(await open('video.m3u8'))).single;
      final reply = await fetch(segment);
      expect(reply.status, 200);
      expect(reply.headers.contentLength, _ts.length);
      expect(reply.data, _ts);
      final head = await fetch(segment, method: 'HEAD');
      expect(head.headers.contentLength, anyOf(-1, _ts.length));
      final next = await fetch(segment, range: 'bytes=188-375');
      if (next.status == 206) {
        expect(next.headers.value('content-range'), 'bytes 188-375/564');
        expect(next.data, _ts.sublist(188, 376));
      } else {
        // An endpoint may send the complete resource instead of a byte range.
        expect(next.status, 200);
        expect(next.data, _ts);
      }
    },
  );

  test(
    'never misclassifies a GIF header with a stray sync byte as plain TS',
    () async {
      final padding = Uint8List(500)
        ..setAll(0, ascii.encode('GIF89a'))
        ..[188] = 0x47;
      handle = (request) {
        final out = request.response;
        if (request.uri.path.endsWith('.m3u8')) {
          out.write('#EXTM3U\n#EXTINF:1,\npart.gif\n#EXT-X-ENDLIST\n');
        } else {
          out
            ..add(padding)
            ..add(_ts);
        }
      };
      final segment = _links(await fetch(await open('video.m3u8'))).single;
      final reply = await fetch(segment);
      expect(reply.data, _ts);
      expect(reply.headers.contentType?.mimeType, 'video/mp2t');
    },
  );

  test(
    'a malformed image cannot pass as a segment on three isolated bytes',
    () async {
      final poster = Uint8List(390)
        ..setAll(0, const [0x89, 0x50, 0x4e, 0x47, 13, 10, 26, 10])
        ..[8] = 0x47
        ..[196] = 0x47
        ..[384] = 0x47;
      handle = (request) {
        final out = request.response;
        if (request.uri.path.endsWith('.m3u8')) {
          out.write('#EXTM3U\n#EXTINF:1,\npart.png\n#EXT-X-ENDLIST\n');
        } else {
          out.add(poster);
        }
      };
      final segment = _links(await fetch(await open('video.m3u8'))).single;
      expect((await fetch(segment)).status, 502);
    },
  );

  test('ordinary segments start streaming before receiving 4 KiB', () async {
    final resume = Completer<void>();
    handle = (request) async {
      final out = request.response;
      if (request.uri.path.endsWith('.m3u8')) {
        out.write('#EXTM3U\n#EXTINF:1,\npart.ts\n#EXT-X-ENDLIST\n');
        return;
      }
      out.bufferOutput = false;
      out.contentLength = 2 * _ts.length;
      out.add(_ts);
      await out.flush();
      await resume.future;
      out.add(_ts);
    };
    final segment = _links(await fetch(await open('video.m3u8'))).single;
    final request = await client.getUrl(segment);
    try {
      final response = await request.close().timeout(
        const Duration(seconds: 4),
      );
      expect(response.statusCode, 200);
      expect(response.contentLength, 2 * _ts.length);
      final bytes = <int>[];
      await for (final chunk in response.timeout(const Duration(seconds: 4))) {
        bytes.addAll(chunk);
        if (!resume.isCompleted) resume.complete();
      }
      expect(bytes, [..._ts, ..._ts]);
    } finally {
      if (!resume.isCompleted) resume.complete();
    }
  });

  test(
    'clear byte-range playlists still request the exact upstream bytes',
    () async {
      handle = (request) {
        final out = request.response;
        if (request.uri.path.endsWith('.m3u8')) {
          out.write(
            '#EXTM3U\n#EXTINF:1,\n#EXT-X-BYTERANGE:188@188\n'
            'part.ts\n#EXT-X-ENDLIST\n',
          );
        } else if (request.headers.value('range') == 'bytes=188-375') {
          out.statusCode = 206;
          out.headers.set('content-range', 'bytes 188-375/564');
          out.add(_ts.sublist(188, 376));
        } else {
          out.statusCode = 400;
        }
      };
      final segment = _links(await fetch(await open('video.m3u8'))).single;
      final reply = await fetch(segment, range: 'bytes=188-375');
      expect(reply.status, 206);
      expect(reply.headers.value('content-range'), 'bytes 188-375/564');
      expect(reply.data, _ts.sublist(188, 376));
    },
  );
  const spliced = '''#EXTM3U
#EXT-X-VERSION:3
#EXT-X-TARGETDURATION:30
#EXTINF:30,
a.ts
#EXT-X-DISCONTINUITY
#EXT-X-CUE-OUT:8
#EXTINF:8,
mid.ts
#EXT-X-CUE-IN
#EXT-X-DISCONTINUITY
#EXTINF:30,
b.ts
#EXT-X-ENDLIST
''';

  test(
    'the gateway sends one clock and keeps its VOD splice on a second open',
    () async {
      handle = (r) => r.response.write(spliced);
      final timelines = <HlsTimeline>[];
      final uri = await open('movie.m3u8', onTimeline: timelines.add);
      final reply = await fetch(uri);
      await _until(() => timelines.isNotEmpty);
      expect(_links(reply), hasLength(2));
      expect(timelines.single.cuts, [const Duration(seconds: 30)]);
      expect(timelines.single.duration, const Duration(seconds: 60));
      expect(utf8.decode(reply.data), isNot(contains('CUE-OUT')));
      expect((await fetch(uri)).data, reply.data);
      expect(hits, hasLength(1));
      expect(issues, isEmpty);
    },
  );

  test(
    'unaltered VODs refresh expiring segment URLs after the probe cache',
    () async {
      handle = (r) => r.response.write(
        '#EXTM3U\n#EXT-X-TARGETDURATION:30\n#EXTINF:30,\n'
        'story.ts?token=${hits.length}\n#EXT-X-ENDLIST\n',
      );
      final uri = await open('movie.m3u8');
      final first = _links(await fetch(uri)).single;
      await Future<void>.delayed(const Duration(milliseconds: 1600));
      expect(_links(await fetch(uri)).single, isNot(first));
      expect(hits, hasLength(2));
    },
  );

  test(
    'sidecars stay on the original timebase and receive a manual cue',
    () async {
      handle = (r) => r.response.write(spliced);
      final timelines = <HlsTimeline>[];
      final uri = await open(
        'movie.m3u8',
        onTimeline: timelines.add,
        sidecars: true,
      );
      final reply = await fetch(uri);
      await _until(() => timelines.isNotEmpty);
      expect(_links(reply), hasLength(3));
      expect(timelines.single.cuts, isEmpty);
      expect(timelines.single.sections.single.end, const Duration(seconds: 38));
      expect(timelines.single.duration, const Duration(seconds: 68));
    },
  );

  test(
    'multiple variant clocks and optional filters never delete segments',
    () async {
      handle = (r) {
        if (r.uri.path.endsWith('master.m3u8')) {
          r.response.write(
            '#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=300\nhigh.m3u8\n'
            '#EXT-X-STREAM-INF:BANDWIDTH=120\nlow.m3u8\n',
          );
        } else {
          r.response.write(spliced);
        }
      };
      final timelines = <HlsTimeline>[];
      final master = await open('master.m3u8', onTimeline: timelines.add);
      for (final path in _links(await fetch(master))) {
        expect(_links(await fetch(path)), hasLength(3));
      }
      expect(timelines, isEmpty);
      final disabled = await open(
        'disabled.m3u8',
        onTimeline: timelines.add,
        filterAds: false,
      );
      expect(_links(await fetch(disabled)), hasLength(3));
      expect(timelines, isEmpty);
      expect(issues, isEmpty);
    },
  );

  test(
    'probe failures never count as playback failures and reuse DNS screening',
    () async {
      handle = (r) {
        if (r.uri.path.endsWith('.m3u8')) {
          r.response.write(
            spliced
                .replaceAll(RegExp(r'#EXT-X-CUE-[^\n]+\n'), '')
                .replaceFirst('mid.ts', 'https://private.example/ad.ts'),
          );
        } else {
          r.response.statusCode = 403;
        }
      };
      final uri = await open('movie.m3u8');
      final reply = await fetch(uri);
      expect(reply.status, 200);
      expect(_links(reply), hasLength(3));
      expect(hits.any((r) => r.uri.path.contains('private.example')), isFalse);
      expect(issues, isEmpty);
      expect(startupErrors, isEmpty);
      expect(
        hits
            .where((r) => r.uri.path.endsWith('.ts'))
            .map((r) => r.headers.value('range')),
        everyElement('bytes=0-4095'),
      );
    },
  );

  if (const bool.fromEnvironment('SHIORI_HLS_FFMPEG')) {
    group('FFmpeg through the gateway', () {
      late Directory dir;
      setUp(() async {
        dir = await Directory.systemTemp.createTemp('shiori-hls-');
        addTearDown(() => dir.delete(recursive: true));
      });
      Future<void> generate(String name, String input) async {
        final result = await Process.run('ffmpeg', [
          '-v',
          'error',
          '-nostdin',
          '-f',
          'lavfi',
          '-i',
          input,
          '-an',
          '-c:v',
          'libx264',
          '-threads',
          '1',
          '-preset',
          'ultrafast',
          '-g',
          '16',
          '-sc_threshold',
          '0',
          '-pix_fmt',
          'yuv420p',
          '-f',
          'hls',
          '-hls_time',
          '2',
          '-hls_playlist_type',
          'vod',
          '$name.m3u8',
        ], workingDirectory: dir.path);
        expect(result.exitCode, 0, reason: result.stderr.toString());
      }

      Future<List<String>> frames(String url) async {
        final result = await Process.run('ffmpeg', [
          '-v',
          'error',
          '-nostdin',
          '-threads',
          '1',
          '-protocol_whitelist',
          'file,http,tcp',
          '-i',
          url,
          '-map',
          '0:v:0',
          '-f',
          'framecrc',
          '-',
        ], workingDirectory: dir.path);
        expect(result.exitCode, 0, reason: result.stderr.toString());
        return const LineSplitter()
            .convert(result.stdout.toString())
            .where((line) => line.startsWith('0,'))
            .toList();
      }

      test('decodes exactly the unspliced video frames', () async {
        await generate('movie', 'testsrc2=size=160x90:rate=8:duration=18');
        await generate('insert', 'color=c=red:size=160x90:rate=8:duration=2');
        final movie = await File.fromUri(
          dir.uri.resolve('movie.m3u8'),
        ).readAsString();
        final normal = await frames('movie.m3u8');
        expect(normal, hasLength(144));
        final patched = movie.replaceFirst(
          'movie3.ts\n',
          'movie3.ts\n'
              '#EXT-X-DISCONTINUITY\n#EXTINF:2,\ninsert0.ts\n#EXT-X-DISCONTINUITY\n',
        );
        expect(patched, isNot(movie));
        handle = (r) async {
          final name = r.uri.pathSegments.last;
          if (name == 'movie.m3u8') {
            r.response.write(patched);
            return;
          }
          final data = await File.fromUri(dir.uri.resolve(name)).readAsBytes();
          if (r.headers.value('range') == 'bytes=0-4095' &&
              data.length > 4096) {
            r.response.statusCode = 206;
            r.response.headers.set(
              'content-range',
              'bytes 0-4095/${data.length}',
            );
            r.response.add(Uint8List.sublistView(data, 0, 4096));
          } else {
            r.response.add(data);
          }
        };
        final timelines = <HlsTimeline>[];
        final uri = await open('movie.m3u8', onTimeline: timelines.add);
        final output = await frames(uri.toString());
        expect(issues, isEmpty);
        expect(timelines.single.cuts, [const Duration(seconds: 8)]);
        expect(output, normal);
        expect(
          hits.where((h) => h.uri.path.endsWith('insert0.ts')),
          hasLength(1),
        );
        expect(
          hits.where((h) => h.headers.value('range') == 'bytes=0-4095'),
          hasLength(3),
        );
      });

      test(
        'rebases OP and ED while preserving the cold open and teaser',
        () async {
          // One frame per second. The fixed GOP produces 22 segments of 16 s.
          await generate('episode', 'testsrc2=size=96x54:rate=1:duration=352');
          final raw = await File.fromUri(
            dir.uri.resolve('episode.m3u8'),
          ).readAsString();
          final normal = await frames('episode.m3u8');
          expect(normal, hasLength(352));
          final marked = raw
              .replaceAllMapped(
                RegExp(r'#EXTINF:([\d.]+),\r?\nepisode(\d+)\.ts'),
                (match) {
                  final index = int.parse(match[2]!);
                  final label = switch (index) {
                    >= 1 && <= 5 => 'OP',
                    >= 16 && <= 20 => 'ED',
                    _ => '',
                  };
                  return '#EXTINF:${match[1]},$label\nepisode$index.ts';
                },
              )
              .replaceFirst(
                'episode0.ts\n',
                'episode0.ts\n#EXT-X-CUE-OUT:DURATION=12\n'
                    '#EXT-X-DISCONTINUITY\n#EXTINF:12,\ninsert.ts\n'
                    '#EXT-X-CUE-IN\n#EXT-X-DISCONTINUITY\n',
              );
          handle = (request) async {
            final name = request.uri.pathSegments.last;
            if (name == 'episode.m3u8') {
              request.response.write(marked);
            } else if (name == 'insert.ts') {
              request.response.statusCode = 410;
            } else {
              request.response.add(
                await File.fromUri(dir.uri.resolve(name)).readAsBytes(),
              );
            }
          };
          final timelines = <HlsTimeline>[];
          final uri = await open('episode.m3u8', onTimeline: timelines.add);
          expect(await frames(uri.toString()), normal);
          expect(hits.any((r) => r.uri.path.endsWith('insert.ts')), isFalse);
          expect(issues, isEmpty);
          final result = timelines.single;
          expect(result.duration, const Duration(seconds: 352));
          expect(result.cuts, [const Duration(seconds: 16)]);
          expect(
            result.sections.map(
              (s) => (s.kind, s.start.inSeconds, s.end.inSeconds),
            ),
            [(SectionKind.opening, 16, 96), (SectionKind.ending, 256, 336)],
          );
        },
      );
    });
  }
}
