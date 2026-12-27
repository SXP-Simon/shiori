import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shiori/data/scene_search.dart';

final _jpeg = Uint8List.fromList([0xff, 0xd8, 0xff, 0x00, 0xff, 0xd9]);

const _match = {
  'anilist': 42,
  'similarity': 0.96,
  'from': 42.25,
  'to': 44.75,
  'at': 42.5,
};

Matcher _fails(SceneSearchIssue issue) =>
    throwsA(isA<SceneSearchFailure>().having((e) => e.issue, 'issue', issue));

class _Trace implements HttpClientAdapter {
  _Trace() {
    final dio = Dio()..httpClientAdapter = this;
    client = SceneSearchClient(dio: dio);
    addTearDown(() {
      client.close();
      dio.close(force: true);
    });
  }

  late final SceneSearchClient client;
  final requests = <RequestOptions>[];
  final uploaded = <int>[];
  final started = Completer<void>();
  FutureOr<ResponseBody> Function()? respond;
  Object? payload = const {'result': []};
  int status = 200;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    await requestStream!.forEach(uploaded.addAll);
    if (!started.isCompleted) started.complete();
    return respond?.call() ??
        ResponseBody.fromString(jsonEncode(payload), status);
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  test(
    'a single explicit request posts bytes without filenames, keys or redirects',
    () async {
      final service = _Trace();
      expect(service.requests, isEmpty);
      expect(await service.client.search(_jpeg), isEmpty);
      final request = service.requests.single;
      expect(
        request.uri,
        Uri.parse('https://api.trace.moe/search?anilistInfo=1&cutBorders=1'),
      );
      expect(request.method, 'POST');
      expect(request.contentType, 'image/jpeg');
      expect(service.uploaded, _jpeg);
      expect(request.followRedirects, isFalse);
      expect(request.maxRedirects, 0);
      expect(
        request.headers.keys.map((s) => s.toLowerCase()),
        isNot(
          anyElement(
            isIn([
              'authorization',
              'cookie',
              'x-trace-key',
              'content-disposition',
            ]),
          ),
        ),
      );
      final png = Uint8List.fromList([137, 80, 78, 71, 13, 10, 26, 10, 0]);
      await service.client.search(png, cutBorders: false);
      expect(service.requests.last.uri.queryParameters, {'anilistInfo': '1'});
      expect(service.requests.last.contentType, 'image/png');
      await service.client.search(
        Uint8List.fromList(ascii.encode('RIFF1234WEBP')),
      );
      expect(service.requests.last.contentType, 'image/webp');
    },
  );

  test(
    'handles both anilist formats, title aliases and precise time ranges',
    () async {
      final service = _Trace()
        ..payload = {
          'error': '',
          'result': [
            {..._match, 'filename': 'legacy.mp4', 'episode': 12, 'at': null},
            {
              ..._match,
              'anilist': {
                'id': 24,
                'idMal': 23,
                'isAdult': true,
                'title': {
                  'native': '星',
                  'english': 'Star',
                  'chinese': '星星',
                  'romaji': 'Hoshi',
                },
                'synonyms': ['Star', 0, 'Another name', null],
                'synonyms_chinese': [' 星星 ', '小星星', '小星星'],
              },
              'similarity': 1,
              'episode': 13,
              'episode_start': 1,
              'episode_end': 1,
              'image': 'https://api.trace.moe/image/Ab123',
              'video': 'https://untrusted.example/video',
            },
          ],
        };
      final matches = await service.client.search(_jpeg);
      final highest = matches.first;
      expect(highest.anilistId, 24);
      expect(highest.malId, 23);
      expect(highest.isAdult, isTrue);
      expect(highest.similarity, 1.0);
      expect(highest.title, '星星');
      expect(highest.titles, [
        '星星',
        '星',
        'Hoshi',
        'Star',
        '小星星',
        'Another name',
      ]);
      expect(highest.episodeNumber, 1);
      expect(highest.episodeLabel, '1');
      expect(highest.from.inMilliseconds, 42250);
      expect(highest.at.inMilliseconds, 42500);
      expect(highest.to.inMilliseconds, 44750);
      expect(highest.imageUrl, 'https://api.trace.moe/image/Ab123');
      final legacy = matches.last;
      expect(legacy.anilistId, 42);
      expect(legacy.title, 'legacy.mp4');
      expect(legacy.episodeNumber, 12);
      expect(legacy.at.inMilliseconds, 43500);
    },
  );

  test(
    'ranges, decimals, null ordinals and specials do not navigate as regular episodes',
    () async {
      final service = _Trace()
        ..payload = {
          'result': [
            {..._match, 'episode': 13, 'episode_start': 1, 'episode_end': 2},
            {
              ..._match,
              'episode': 7,
              'episode_start': null,
              'episode_end': null,
            },
            for (final ep in [
              null,
              0,
              7.5,
              [11, 12],
              'OVA 2',
              '7|8',
            ])
              {..._match, 'episode': ep},
          ],
        };
      final items = await service.client.search(_jpeg);
      expect(
        items.map((m) => m.episodeLabel),
        unorderedEquals(['1–2', '7', '', '0', '7.5', '11–12', 'OVA 2', '7|8']),
      );
      expect(items.map((m) => m.episodeNumber), everyElement(isNull));
    },
  );

  test(
    'keeps useful metadata but drops malformed matches and unsafe thumbnails',
    () async {
      const invalid = [
        'http://api.trace.moe/image/id',
        'https://api.trace.moe.attacker.example/image/id',
        'https://api.trace.moe@attacker.example/image/id',
        'https://api.trace.moe:443/image/id',
        'https://api.trace.moe/video/id',
        'https://api.trace.moe/image/../video',
        'https://api.trace.moe/image/%2F',
        'https://api.trace.moe/image/id?q=1',
        'https://api.trace.moe/image/id#token',
      ];
      final service = _Trace()
        ..payload = {
          'result': [
            null,
            3,
            {'anilist': {}},
            {..._match, 'anilist': -4},
            {..._match, 'similarity': 2},
            {..._match, 'from': -1},
            {..._match, 'to': 1},
            for (final url in invalid) {..._match, 'image': url},
          ],
        };
      final items = await service.client.search(_jpeg);
      expect(items, hasLength(invalid.length));
      expect(items.map((m) => m.imageUrl), everyElement(isEmpty));
    },
  );

  test(
    'distinguishes quota, busy and HTTP errors without retrying or exposing diagnostics',
    () async {
      final service = _Trace();
      var calls = 0;
      for (final (status, error, issue) in [
        (402, 'Concurrency limit exceeded', SceneSearchIssue.busy),
        (402, 'Search quota depleted', SceneSearchIssue.quota),
        (429, 'rate limit', SceneSearchIssue.limited),
        (400, 'invalid', SceneSearchIssue.invalidImage),
        (413, 'size', SceneSearchIssue.tooLarge),
        (504, 'slow', SceneSearchIssue.timeout),
        (503, 'offline', SceneSearchIssue.unavailable),
        (307, 'redirect', SceneSearchIssue.unavailable),
        (200, 'service error', SceneSearchIssue.unavailable),
      ]) {
        service.status = status;
        service.payload = {'error': '$error private-detail'};
        await expectLater(service.client.search(_jpeg), _fails(issue));
        expect(service.requests, hasLength(++calls));
      }
      service.respond = () =>
          ResponseBody.fromString('<html>private-detail</html>', 200);
      await expectLater(
        service.client.search(_jpeg),
        _fails(SceneSearchIssue.invalidResponse),
      );
      service.respond = () =>
          ResponseBody.fromBytes(Uint8List(1024 * 1024 + 1), 200);
      await expectLater(
        service.client.search(_jpeg),
        _fails(SceneSearchIssue.invalidResponse),
      );
    },
  );

  test(
    'ignores invalid images and cancelled calls before sending bytes',
    () async {
      final service = _Trace();
      for (final bytes in [Uint8List(0), Uint8List(256)]) {
        await expectLater(
          service.client.search(bytes),
          _fails(SceneSearchIssue.invalidImage),
        );
      }
      final token = CancelToken()..cancel();
      await expectLater(
        service.client.search(_jpeg, cancelToken: token),
        _fails(SceneSearchIssue.cancelled),
      );
      expect(service.requests, isEmpty);
    },
  );

  test(
    'one active upload, caller cancellation releases it, disposal stops future requests',
    () async {
      final pending = Completer<ResponseBody>();
      final service = _Trace()..respond = () => pending.future;
      final token = CancelToken();
      final search = expectLater(
        service.client.search(_jpeg, cancelToken: token),
        _fails(SceneSearchIssue.cancelled),
      );
      await service.started.future;
      await expectLater(
        service.client.search(_jpeg),
        _fails(SceneSearchIssue.busy),
      );
      token.cancel();
      await search;
      expect(service.requests.single.cancelToken?.isCancelled, isTrue);
      pending.complete(ResponseBody.fromString('{"result":[]}', 200));
      service.respond = null;
      expect(await service.client.search(_jpeg), isEmpty);
      service.client.close();
      await expectLater(
        service.client.search(_jpeg),
        _fails(SceneSearchIssue.cancelled),
      );
      expect(service.requests, hasLength(2));
    },
  );

  testWidgets(
    'the total deadline includes body reads and never cancels the caller token',
    (tester) async {
      final stream = StreamController<Uint8List>();
      final service = _Trace()
        ..respond = () => ResponseBody(stream.stream, 200);
      final caller = CancelToken();
      final search = expectLater(
        service.client.search(_jpeg, cancelToken: caller),
        _fails(SceneSearchIssue.timeout),
      );
      await tester.pump(const Duration(seconds: 26));
      await search;
      expect(caller.isCancelled, isFalse);
      expect(service.requests.single.cancelToken?.isCancelled, isTrue);
      unawaited(stream.close());
      await tester.pump();
    },
  );
}
