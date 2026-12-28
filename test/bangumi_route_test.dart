import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:ech_http/ech_http.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shiori/services/bangumi_transport.dart';

final _api = Uri.https('api.bgm.tv', '/calendar');
final _web = Uri.https('next.bgm.tv', '/p1/trending/subjects');
final _cover = Uri.https('lain.bgm.tv', '/pic/cover/l/a/1.jpg');
final _me = Uri.https('api.bgm.tv', '/v0/me');
const _delay = Duration(milliseconds: 100);

typedef _Reply =
    FutureOr<http.StreamedResponse> Function(http.AbortableRequest);

class _Client extends http.BaseClient {
  _Client(this.reply);
  _Reply reply;
  final requests = <http.AbortableRequest>[];
  int aborted = 0;
  bool closed = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final req = request as http.AbortableRequest;
    requests.add(req);
    unawaited(req.abortTrigger!.then((_) => aborted++));
    return reply(req);
  }

  @override
  void close() => closed = true;
}

http.StreamedResponse _ok(http.AbortableRequest req) =>
    http.StreamedResponse(Stream.value([1]), 200, request: req);

http.StreamedResponse _secure(http.AbortableRequest req) => EchResponse(
  Stream.value([2]),
  200,
  echAccepted: true,
  echRetries: 0,
  request: req,
);

Future<http.StreamedResponse> _stall(http.AbortableRequest req) async {
  await req.abortTrigger;
  throw http.RequestAbortedException(req.url);
}

void main() {
  late _Client direct, ech;

  BangumiTransport route({
    BangumiConnection mode = BangumiConnection.auto,
    String proxy = 'DIRECT',
  }) {
    final transport = BangumiTransport(
      mode: mode,
      proxyFor: (_) => proxy,
      fallbackDelay: _delay,
      direct: direct = _Client(_ok),
      encrypted: ech = _Client(_secure),
    );
    addTearDown(transport.close);
    return transport;
  }

  testWidgets('both metadata hosts have one deadline across both routes', (
    t,
  ) async {
    final transport = route();
    direct.reply = ech.reply = _stall;
    const budget = Duration(seconds: 1);
    final waits = [
      for (final uri in [_api, _web])
        expectLater(
          transport.request(uri, timeout: budget),
          throwsA(isA<TimeoutException>()),
        ),
    ];
    await t.pump(_delay);
    for (final client in [direct, ech]) {
      expect(client.requests.map((r) => r.url), [_api, _web]);
      expect(client.aborted, 0);
    }
    await t.pump(budget - _delay);
    await Future.wait(waits);
    await t.pump();
    expect((direct.aborted, ech.aborted), (2, 2));
  });

  testWidgets('an explicit proxy never races or uses the native route', (
    t,
  ) async {
    for (final mode in BangumiConnection.values) {
      final transport = route(mode: mode, proxy: 'PROXY localhost:1099');
      direct.reply = (_) => throw const SocketException('unavailable');
      await expectLater(
        transport.request(_api),
        throwsA(isA<SocketException>()),
      );
      await t.pump(_delay);
      expect(ech.requests, isEmpty);
      direct.reply = _ok;
      expect((await transport.request(_cover)).route, isNull);
    }
  });

  test('a cancelled write cannot reach either transport', () async {
    final transport = route();
    final cancel = Completer<void>.sync()..complete();
    await expectLater(
      transport.request(
        _api.resolve('/v0/users/-/collections/1'),
        method: 'PATCH',
        cancel: cancel.future,
        headers: const {'authorization': 'Bearer old-session'},
      ),
      throwsA(isA<http.RequestAbortedException>()),
    );
    expect(direct.requests, isEmpty);
    expect(ech.requests, isEmpty);
  });

  testWidgets(
    'a deferred retry cannot acquire credentials added after validation',
    (t) async {
      final transport = route();
      direct.reply = _stall;
      final headers = {'Accept': 'application/json'};
      final pending = transport.request(_web, headers: headers);
      await t.pump();
      headers['Authorization'] = 'Bearer other-session';
      await t.pump(_delay);
      expect((await pending).route, BangumiConnection.ech);
      expect(ech.requests.single.headers.containsKey('authorization'), isFalse);
    },
  );

  testWidgets('an in-flight race cannot discard an earlier rate limit', (
    t,
  ) async {
    final transport = route();
    final first = Completer<http.StreamedResponse>();
    final second = Completer<http.StreamedResponse>();
    final body = Completer<List<int>>();
    direct.reply = (_) => first.future;
    ech.reply = (_) => second.future;
    final pending = transport.request(_api);
    await t.pump(_delay);
    first.complete(
      http.StreamedResponse(
        Stream.fromFuture(body.future),
        429,
        headers: {'retry-after': '90'},
      ),
    );
    await t.pump();
    second.complete(_secure(ech.requests.single));
    await t.pump();
    body.complete([]);
    final result = await pending;
    expect((result.status, result.retryAfter), (429, '90'));
  });

  test('auth headers are confined to the exact REST origin', () async {
    final transport = route();
    const auth = {'aUtHoRiZaTiOn': 'Bearer guest'};
    for (final uri in [
      _web,
      _cover,
      _api.replace(scheme: 'http'),
      _api.replace(port: 8443),
      _api.replace(userInfo: 'viewer'),
      _api.replace(host: 'api.bgm.tv.invalid'),
    ]) {
      await expectLater(
        transport.request(uri, headers: auth),
        throwsStateError,
      );
    }
    expect(direct.requests, isEmpty);
    expect(ech.requests, isEmpty);
    await transport.request(_me, headers: auth);
    expect(direct.requests.single.headers['authorization'], 'Bearer guest');
  });

  testWidgets('a read-only search keeps the original bytes and origin', (
    t,
  ) async {
    final transport = route();
    direct.reply = (_) => throw const SocketException('offline');
    final uri = _web.resolve('/p1/search/subjects?limit=10');
    final body = Uint8List.fromList([123, 125]);
    final pending = transport.request(
      uri,
      method: 'POST',
      body: body,
      headers: const {'content-type': 'application/json'},
    );
    body[0] = 0;
    final response = await pending;
    expect(response.route, BangumiConnection.ech);
    await t.pump(_delay);
    for (final client in [direct, ech]) {
      final req = client.requests.single;
      expect((req.method, req.url, req.followRedirects), ('POST', uri, false));
      expect(req.bodyBytes, [123, 125]);
      expect(req.headers['content-type'], 'application/json');
    }
  });

  testWidgets(
    'a stalled image body can lose to ECH, direct can recover later',
    (t) async {
      final transport = route();
      final body = Completer<List<int>>();
      direct.reply = (_) =>
          http.StreamedResponse(Stream.fromFuture(body.future), 200);
      final loading = transport.request(_cover);
      await t.pump();
      expect(ech.requests, isEmpty);
      await t.pump(_delay);
      final image = await loading;
      expect((image.route, image.bytes.single), (BangumiConnection.ech, 2));
      body.complete([1]);
      await t.pump();

      direct.reply = _ok;
      expect((await transport.request(_web)).route, BangumiConnection.ech);
      expect(direct.requests, hasLength(1));
      ech.reply = (_) => throw EchException('connect failed', nativeCode: 7);
      expect((await transport.request(_api)).route, BangumiConnection.direct);
      expect((await transport.request(_web)).route, BangumiConnection.direct);
      expect(ech.requests.map((r) => r.url), [_cover, _web, _api]);
    },
  );

  testWidgets(
    'a partial body retries from byte zero without sending a third request',
    (t) async {
      final transport = route();
      Stream<List<int>> broken() async* {
        yield [100];
        throw http.ClientException('Connection closed while receiving data');
      }

      direct.reply = (_) => http.StreamedResponse(broken(), 200);
      final response = await transport.request(_api);
      expect(response.bytes, [2]);
      await t.pump(_delay);
      expect((direct.requests.length, ech.requests.length), (1, 1));
    },
  );

  testWidgets('a slow direct response survives a failed speculative route', (
    t,
  ) async {
    final transport = route();
    final slow = Completer<http.StreamedResponse>();
    direct.reply = (_) => slow.future;
    ech.reply = (_) => throw EchException('DNS unavailable');
    final pending = transport.request(_api);
    await t.pump(_delay);
    expect(ech.requests, hasLength(1));
    slow.complete(_ok(direct.requests.single));
    expect((await pending).route, BangumiConnection.direct);
  });

  testWidgets('server responses are final, including redirects and denials', (
    t,
  ) async {
    final transport = route();
    for (final code in [200, 301, 302, 307, 308, 401, 403, 404, 429, 503]) {
      direct.reply = (_) => http.StreamedResponse(
        const Stream.empty(),
        code,
        headers: const {'location': 'https://other.example/'},
      );
      final result = await transport.request(
        _me,
        headers: const {'Authorization': 'Bearer fixture'},
      );
      expect(result.status, code);
      expect(direct.requests.last.followRedirects, isFalse);
      await t.pump(_delay);
    }
    expect(ech.requests, isEmpty);
  });

  testWidgets('account writes never race or retry after delivery failures', (
    t,
  ) async {
    final transport = route();
    direct.reply = (_) => throw const SocketException('lost response');
    for (final method in ['POST', 'PATCH', 'DELETE', 'PUT']) {
      await expectLater(
        transport.request(
          _api.resolve('/v0/indices/1/subjects'),
          method: method,
          headers: const {'Authorization': 'Bearer fixture'},
        ),
        throwsA(isA<SocketException>()),
      );
    }
    final response = Completer<http.StreamedResponse>();
    direct.reply = (_) => response.future;
    final pending = transport.request(
      _api.resolve('/v0/indices'),
      method: 'POST',
    );
    await t.pump(_delay);
    response.complete(_ok(direct.requests.last));
    await pending;
    expect(direct.requests, hasLength(5));
    expect(ech.requests, isEmpty);
  });

  testWidgets('writes keep using ECH after ECH wins for a session', (t) async {
    final transport = route();
    direct.reply = (_) => throw const SocketException('SNI blocked');
    expect((await transport.request(_api)).route, BangumiConnection.ech);
    // Even if direct looks healthy later, an unretryable PATCH keeps using ECH
    // until a read confirms direct has recovered.
    direct.reply = _ok;
    final patch = await transport.request(
      _api.resolve('/v0/users/-/collections/1/episodes'),
      method: 'PATCH',
      headers: const {'Authorization': 'Bearer fixture'},
    );
    expect(patch.route, BangumiConnection.ech);
    expect(direct.requests, hasLength(1));
    expect(ech.requests.map((r) => r.method), ['GET', 'PATCH']);
  });

  testWidgets(
    'sign-out aborts both pending reads without affecting the next login',
    (t) async {
      final transport = route();
      direct.reply = ech.reply = _stall;
      final cancel = Completer<void>();
      final old = expectLater(
        transport.request(
          _me,
          headers: const {'authorization': 'Bearer old'},
          cancel: cancel.future,
        ),
        throwsA(isA<http.RequestAbortedException>()),
      );
      await t.pump(_delay);
      cancel.complete();
      await old;
      await t.pump();
      expect((direct.aborted, ech.aborted), (1, 1));
      direct.reply = _ok;
      await transport.request(
        _me,
        headers: const {'authorization': 'Bearer new'},
      );
      expect(direct.requests.last.headers['authorization'], 'Bearer new');
      expect(ech.requests.single.headers['authorization'], 'Bearer old');
    },
  );

  test('certificates, unaccepted ECH and oversized data fail closed', () async {
    final transport = route();
    direct.reply = (_) =>
        throw const HandshakeException('certificate rejected');
    await expectLater(
      transport.request(_api),
      throwsA(isA<HandshakeException>()),
    );
    direct.reply = _ok;
    await expectLater(
      transport.request(_cover, maxBytes: 0),
      throwsFormatException,
    );
    expect(ech.requests, isEmpty);

    direct.reply = (_) => throw const SocketException('offline');
    await transport.request(_api);
    direct.reply = _ok;
    ech.reply = (_) =>
        throw EchException('certificate rejected', nativeCode: 60);
    await expectLater(transport.request(_web), throwsA(isA<EchException>()));
    ech.reply = (_) => EchResponse(
      const Stream.empty(),
      200,
      echAccepted: false,
      echRetries: 0,
    );
    await expectLater(
      transport.request(_cover),
      throwsA(isA<HandshakeException>()),
    );
    expect(direct.requests, hasLength(3));
  });

  testWidgets(
    'closing a transport drains active work and disables further attempts',
    (t) async {
      final transport = route();
      final slow = Completer<http.StreamedResponse>();
      direct.reply = (_) => slow.future;
      final pending = transport.request(_api);
      transport.close();
      await expectLater(transport.request(_web), throwsStateError);
      await t.pump(_delay);
      expect(ech.requests, isEmpty);
      slow.complete(_ok(direct.requests.single));
      await pending;
      expect(direct.closed && ech.closed, isTrue);
    },
  );

  test('fixed routes do not switch on a transport error', () async {
    for (final mode in [BangumiConnection.direct, BangumiConnection.ech]) {
      final transport = route(mode: mode);
      direct.reply = ech.reply = (_) => throw const SocketException('timeout');
      await expectLater(
        transport.request(_api),
        throwsA(isA<SocketException>()),
      );
      expect((
        direct.requests.length,
        ech.requests.length,
      ), mode == BangumiConnection.direct ? (1, 0) : (0, 1));
    }
  });

  test(
    'a lost error body must not turn a rate limit into a retryable outage',
    () async {
      final transport = route();
      direct.reply = (_) => http.StreamedResponse(
        Stream.error(const SocketException('body interrupted')),
        429,
        headers: const {'retry-after': '45'},
      );
      final result = await transport.request(_api);
      expect((result.status, result.retryAfter), (429, '45'));
      expect(ech.requests, isEmpty);
    },
  );

  testWidgets(
    'a fallback gateway error must not discard an ongoing successful download',
    (t) async {
      final transport = route();
      final body = Completer<List<int>>();
      direct.reply = (_) =>
          http.StreamedResponse(Stream.fromFuture(body.future), 200);
      ech.reply = (_) => EchResponse(
        const Stream.empty(),
        503,
        echAccepted: true,
        echRetries: 0,
      );
      final pending = transport.request(_cover);
      await t.pump();
      await t.pump(_delay);
      body.complete([9]);
      final result = await pending;
      expect(result.status, 200);
      expect(result.bytes, [9]);
    },
  );

  testWidgets('scope and collection error bodies are useful but optional', (
    t,
  ) async {
    final transport = route();
    for (final code in [403, 404]) {
      direct.reply = (_) => http.StreamedResponse(Stream.value([1, 2]), code);
      expect((await transport.request(_me)).bytes, [1, 2]);

      final body = Completer<List<int>>();
      direct.reply = (_) =>
          http.StreamedResponse(Stream.fromFuture(body.future), code);
      final pending = transport.request(_me, timeout: _delay * 2);
      await t.pump();
      await t.pump(_delay * 2);
      final response = await pending;
      expect(response.status, code);
      expect(response.bytes, isEmpty);
      body.complete([1, 2]);
      await t.pump();
    }
    expect(ech.requests, isEmpty);
  });

  testWidgets('steady chunks avoid duplicate downloads until progress stops', (
    t,
  ) async {
    for (final stall in [false, true]) {
      final transport = route();
      final body = StreamController<List<int>>();
      direct.reply = (_) => http.StreamedResponse(body.stream, 200);
      final pending = transport.request(_cover);
      await t.pump();
      for (final byte in [3, 4, 5]) {
        body.add([byte]);
        await t.pump();
        await t.pump(_delay);
        expect(ech.requests, isEmpty);
      }
      if (stall) {
        body.add([]);
        await t.pump(_delay * 2);
        expect(ech.requests, hasLength(1));
      }
      await body.close();
      final result = await pending;
      expect(result.bytes, stall ? [2] : [3, 4, 5]);
    }
  });

  test('custom Bangumi endpoints validate, rewrite, and bypass ECH', () async {
    expect(BangumiEndpoints.parse(''), '');
    expect(
      BangumiEndpoints.parse('https://api.bgm.tv/', defaultHost: 'api.bgm.tv'),
      '',
    );
    expect(
      BangumiEndpoints.parse('bgm-api.example.com/'),
      'https://bgm-api.example.com',
    );
    expect(
      BangumiEndpoints.parse('https://mirror.example.com/bgm-api/'),
      'https://mirror.example.com/bgm-api',
    );
    for (final bad in [
      'http://bgm-api.example.com',
      'https://127.0.0.1/bgm',
      'https://localhost/bgm',
      'https://user:pass@bgm-api.example.com',
      'https://bgm-api.example.com:8443',
      'https://bgm-api.example.com?token=1',
      'https://bgm-api.example.com#frag',
      'https://bgm-api.example.com/../secret',
    ]) {
      expect(BangumiEndpoints.parse(bad), isNull, reason: bad);
    }

    final customDirect = _Client(_ok);
    final customEch = _Client(_secure);
    final endpoints = BangumiEndpoints.tryParse(
      api: 'https://mirror.example.com/bgm-api/',
      image: 'bgm-img.example.com',
    )!;
    final transport = BangumiTransport(
      mode: BangumiConnection.ech,
      endpoints: endpoints,
      proxyFor: (_) => 'DIRECT',
      direct: customDirect,
      encrypted: customEch,
    );
    addTearDown(transport.close);

    // Custom API endpoint rewrites path/query and stays on standard HTTPS.
    final apiRes = await transport.request(
      Uri.parse('https://api.bgm.tv/v0/users/a%20b?limit=5'),
      headers: const {'Authorization': 'Bearer fixture'},
    );
    expect(apiRes.route, isNull);
    expect(
      customDirect.requests.single.url.toString(),
      'https://mirror.example.com/bgm-api/v0/users/a%20b?limit=5',
    );
    expect(
      customDirect.requests.single.headers['authorization'],
      'Bearer fixture',
    );

    // Custom image host rewrites lain.bgm.tv and still rejects Authorization.
    await expectLater(
      transport.request(_cover, headers: const {'Authorization': 'Bearer x'}),
      throwsStateError,
    );
    final imgRes = await transport.request(_cover);
    expect(imgRes.route, isNull);
    expect(
      customDirect.requests.last.url.toString(),
      'https://bgm-img.example.com/pic/cover/l/a/1.jpg',
    );

    // Unconfigured next.bgm.tv still follows the BangumiConnection.ech policy.
    final webRes = await transport.request(_web);
    expect(webRes.route, BangumiConnection.ech);
    expect(customEch.requests.single.url, _web);
  });
}
