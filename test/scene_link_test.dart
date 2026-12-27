import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter_test/flutter_test.dart';
import 'package:shiori/data/scene_link.dart';

const _url = 'https://cdn.example.org/path/to/scene.png?size=original';
const _png = [137, 80, 78, 71, 13, 10, 26, 10, 0];
const _limit = 12 * 1024 * 1024;
Matcher _fails(SceneLinkIssue issue) =>
    throwsA(isA<SceneLinkFailure>().having((e) => e.issue, 'issue', issue));

class _Headers extends Fake implements HttpHeaders {
  final values = <String, String>{};
  @override
  ContentType? contentType = ContentType('image', 'png');

  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) =>
      values[name] = value.toString();

  @override
  String? value(String name) => values[name];
}

class _Exchange extends Fake implements HttpClientRequest, HttpClientResponse {
  @override
  bool followRedirects = true;
  @override
  int maxRedirects = 5;
  @override
  final _Headers headers = _Headers();
  @override
  int statusCode = 200;
  @override
  int contentLength = -1;
  Stream<List<int>> body = Stream.value(_png);

  @override
  Future<HttpClientResponse> close() async => this;
  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int>)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => body.listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );
}

class _Client extends Fake implements HttpClient {
  final request = _Exchange();
  final requests = <Uri>[];
  bool closed = false;
  @override
  String? userAgent = 'default';
  @override
  bool autoUncompress = true;
  @override
  Duration idleTimeout = Duration.zero;
  @override
  set findProxy(String Function(Uri)? value) => expect(value, isNull);
  @override
  set connectionFactory(Object? factory) => expect(factory, isNotNull);
  @override
  void close({bool force = false}) => closed = force;
  @override
  Future<HttpClientRequest> getUrl(Uri url) async {
    requests.add(url);
    return request;
  }

  Future<Uint8List> read({CancelToken? token}) => HttpOverrides.runZoned(
    () => SceneImageLink.load(_url, cancelToken: token),
    createHttpClient: (_) => this,
    findProxyFromEnvironment: (_, _) => 'DIRECT',
  );
}

/// Exercise the real validating connection factory without creating a socket.
class _Network extends HttpOverrides {
  final connects = <Object>[];
  final lookups = <String>[];
  Future<List<InternetAddress>> Function()? answer;
  String route = 'DIRECT';

  @override
  String findProxyFromEnvironment(Uri url, Map<String, String>? environment) =>
      route;

  Future<Uint8List> read({String url = _url, CancelToken? token}) =>
      IOOverrides.runZoned(
        () => HttpOverrides.runWithHttpOverrides(
          () => SceneImageLink.load(
            url,
            cancelToken: token,
            lookup: (host) {
              lookups.add(host);
              return answer?.call() ?? Future.value([]);
            },
          ),
          this,
        ),
        socketConnect:
            (address, port, {sourceAddress, sourcePort = 0, timeout}) async {
              connects.add(address);
              throw const SocketException('No network in this test');
            },
      );
}

void main() {
  test(
    'public HTTPS only, no user info, secrets, odd authority or local names',
    () async {
      final network = _Network();
      for (final url in [
        'file:///home/user/local.png',
        'http://cdn.example.org/image.png',
        'https://127.0.0.1/',
        'https://[::1]/',
        'https://192.168.0.1/',
        'https://localhost/',
        'https://cdn.lan/',
        'https://cdn.internal/',
        'https://user:pass@cdn.example.org/',
        'https://@cdn.example.org/',
        'https://cdn.example.org:444/',
        'https://cdn.example.org:/',
        'https://%63dn.example.org/',
        'https://cdn.example.org\\@example.com/',
        '$_url#auth',
        '$_url&access_%74oken=private',
        '$_url&API-KEY=private',
        '$_url&accessToken=private',
        '$_url&x-amz-credential=private',
        '$_url&authorization=private',
      ]) {
        await expectLater(
          network.read(url: url),
          _fails(SceneLinkIssue.invalidUrl),
        );
      }
      network.route = 'PROXY localhost:8080';
      await expectLater(network.read(), _fails(SceneLinkIssue.blocked));
      expect(network.lookups, isEmpty);
      expect(network.connects, isEmpty);
    },
  );

  test(
    'checks all DNS answers and pins a public address without another lookup',
    () async {
      final network = _Network();
      final public = InternetAddress('8.8.8.8');
      for (final blocked in [
        '127.0.0.1',
        '192.168.5.2',
        '10.2.3.4',
        '169.254.169.254',
        '100.100.100.200',
        '::1',
        '::ffff:10.0.0.1',
        'fe80::1',
        'fc00::1',
      ]) {
        network.answer = () async => [public, InternetAddress(blocked)];
        await expectLater(network.read(), _fails(SceneLinkIssue.blocked));
      }
      expect(network.connects, isEmpty);
      network.lookups.clear();
      network.answer = () async => [public];
      await expectLater(network.read(), _fails(SceneLinkIssue.unavailable));
      expect(network.lookups, ['cdn.example.org']);
      expect(network.connects, [same(public)]);
    },
  );

  test(
    'cancelling during DNS prevents connections even when DNS completes later',
    () async {
      final network = _Network();
      final token = CancelToken();
      final pending = Completer<List<InternetAddress>>();
      network.answer = () => pending.future;
      final loading = expectLater(
        network.read(token: token),
        _fails(SceneLinkIssue.cancelled),
      );
      await Future<void>.delayed(Duration.zero);
      expect(network.lookups, hasLength(1));
      token.cancel();
      await loading;
      pending.complete([InternetAddress('8.8.8.8')]);
      await Future<void>.delayed(Duration.zero);
      expect(network.connects, isEmpty);
      await expectLater(
        network.read(token: token),
        _fails(SceneLinkIssue.cancelled),
      );
      expect(network.lookups, hasLength(1));
    },
  );

  test(
    'one anonymous GET, no default user agent, cookies, redirects or upload',
    () async {
      final client = _Client();
      expect(await client.read(), _png);
      expect(client.requests, [Uri.parse(_url)]);
      expect(client.autoUncompress, isFalse);
      expect(client.userAgent, isNull);
      expect(client.request.followRedirects, isFalse);
      expect(client.request.maxRedirects, 0);
      expect(client.request.headers.values, {
        'accept': 'image/jpeg, image/png, image/webp',
        'accept-encoding': 'identity',
      });
      expect(client.closed, isTrue);
    },
  );

  test(
    'does not follow redirects or accept partial, encoded or non-image data',
    () async {
      for (final (status, issue) in [
        (301, SceneLinkIssue.blocked),
        (307, SceneLinkIssue.blocked),
        (403, SceneLinkIssue.blocked),
        (206, SceneLinkIssue.unavailable),
        (504, SceneLinkIssue.timeout),
      ]) {
        final client = _Client()..request.statusCode = status;
        await expectLater(client.read(), _fails(issue));
        expect(client.requests, hasLength(1));
        expect(client.closed, isTrue);
      }
      for (final client in [
        _Client()..request.headers.contentType = ContentType.html,
        _Client()..request.headers.set('content-encoding', 'gzip'),
        _Client()..request.body = Stream.value([1, 2, 3]),
      ]) {
        await expectLater(client.read(), _fails(SceneLinkIssue.invalidImage));
      }
    },
  );

  test(
    'caps advertised and streamed images, even without Content-Length',
    () async {
      final large = _Client()..request.contentLength = _limit + 1;
      await expectLater(large.read(), _fails(SceneLinkIssue.tooLarge));
      final streaming = _Client()
        ..request.body = Stream.fromIterable([_png, Uint8List(_limit)]);
      await expectLater(streaming.read(), _fails(SceneLinkIssue.tooLarge));
      expect(streaming.closed, isTrue);
    },
  );

  testWidgets('the deadline covers stalled body reads and closes the socket', (
    tester,
  ) async {
    final body = StreamController<List<int>>();
    final client = _Client()..request.body = body.stream;
    final token = CancelToken();
    final result = expectLater(
      client.read(token: token),
      _fails(SceneLinkIssue.timeout),
    );
    await tester.pump(const Duration(seconds: 19));
    await result;
    expect(client.closed, isTrue);
    expect(token.isCancelled, isFalse);
    unawaited(body.close());
    await tester.pump();
  });
}
