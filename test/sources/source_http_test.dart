import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shiori/data/sources/source_http.dart';
import 'package:shiori/data/sources/source_library.dart';
import 'package:shiori/data/sources/source_media.dart';
import 'package:shiori/services/player/playback_session.dart';
import 'package:shiori/services/watch_network.dart';

import 'fixtures.dart';

class _FixtureAdapter implements HttpClientAdapter {
  _FixtureAdapter(this.reply);
  final ResponseBody Function(RequestOptions) reply;
  final requests = <RequestOptions>[];
  bool closed = false;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return reply(options);
  }

  @override
  void close({bool force = false}) => closed = true;
}

PublicSourceReader _readerFor(
  _FixtureAdapter adapter, {
  List<String> answers = const ['93.184.216.34'],
}) {
  final reader = PublicSourceReader(
    client: Dio()..httpClientAdapter = adapter,
    lookup: (_) async => answers.map(InternetAddress.new).toList(),
  );
  addTearDown(reader.close);
  return reader;
}

Matcher rejects(SourceIssue issue) =>
    throwsA(isA<SourceFailure>().having((e) => e.issue, 'issue', issue));

void main() {
  final site = Uri.parse('https://shows.example/index.json');
  final request = SourceRequest(site);
  test('VPN DNS does not block built-in indexes or their JSON files', () async {
    for (final url in [
      kazumiDirectory,
      kazumiCdnDirectory,
      animekoSubsDirectory,
    ]) {
      final adapter = _FixtureAdapter(
        (options) => ResponseBody.fromString(
          jsonEncode(
            options.uri.path.endsWith('index.json')
                ? [
                    {'name': 'A', 'version': '1.0'},
                  ]
                : xpathRule(),
          ),
          200,
        ),
      );
      final reader = _readerFor(
        adapter,
        answers: ['198.18.0.23', 'fdfe:dcba:9876::10'],
      );
      final library = SourceLibrary(reader: reader);
      addTearDown(library.dispose);
      final preview = await library.preview(url);
      expect(preview.entries.single.name, 'A');
      expect(library.entries, isEmpty);
      expect(adapter.requests.map((r) => r.uri), [
        Uri.parse(url),
        if (url != animekoSubsDirectory) Uri.parse(url).resolve('A.json'),
      ]);
      for (final request in adapter.requests) {
        expect(request.method, 'GET');
        expect(request.followRedirects, isFalse);
        expect(
          request.headers.keys.map((h) => h.toLowerCase()),
          isNot(contains('authorization')),
        );
        expect(
          request.headers.keys.map((h) => h.toLowerCase()),
          isNot(contains('cookie')),
        );
      }
      // Same URL, but requested by a rule or as media, still uses strict DNS.
      await expectLater(
        reader.checkMedia(Uri.parse(url), CancelToken()),
        rejects(SourceIssue.blocked),
      );
      await expectLater(
        reader.read(SourceRequest(Uri.parse(url)), CancelToken()),
        rejects(SourceIssue.blocked),
      );
      expect(adapter.requests, hasLength(url == animekoSubsDirectory ? 1 : 2));
    }
  });
  test(
    'catalog proxy stays scoped to the exact repository and safe filenames',
    () async {
      final network = WatchNetwork()
        ..configure('127.0.0.1:7890', {NetworkService.sourceCatalogs});
      final index = Uri.parse(kazumiDirectory);
      for (final url in [
        index,
        index.resolve('星路-1.0.json'),
        Uri.parse(kazumiCdnDirectory).resolve('A.json'),
        Uri.parse(kazumiFastlyDirectory).resolve('A.json'),
        Uri.parse(animekoSubsDirectory),
      ]) {
        expect(
          network.findProxyFromEnvironment(url, const {}),
          'PROXY 127.0.0.1:7890',
        );
      }
      expect(
        network.service(Uri.parse('https://api.trace.moe/search')),
        NetworkService.imageSearch,
      );
      expect(
        network.service(Uri.parse('https://api.github.com/repos/a/b/releases')),
        NetworkService.appUpdates,
      );
      final adapter = _FixtureAdapter(
        (_) => throw StateError('unsafe request'),
      );
      final reader = _readerFor(adapter, answers: ['198.19.0.2']);
      for (final other in [
        site,
        index.resolve('/different/repo/main/index.json'),
        index.resolve('folder/foo.json'),
        index.resolve('A%2FB.json'),
        index.resolve('A.js'),
        index.resolve('.hidden.json'),
        index.resolve('%FF.json'),
        index.resolve('index.json?file=.json'),
        index.replace(host: 'raw.githubusercontent.com.test'),
        Uri.parse(kazumiCdnDirectory).resolve('../index.json'),
        Uri.parse(animekoSubsDirectory).resolve('another.json'),
      ]) {
        expect(network.routed(other), isFalse, reason: other.toString());
        await expectLater(
          reader.read(
            SourceRequest.catalog(other, byteLimit: 128),
            CancelToken(),
          ),
          rejects(SourceIssue.blocked),
        );
      }
      expect(adapter.requests, isEmpty);
    },
  );
  test(
    'built-in catalogs reject redirects, cancellation and oversized bodies',
    () async {
      final entry = SourceRequest.catalog(
        Uri.parse(kazumiDirectory),
        byteLimit: 5,
      );
      final adapter = _FixtureAdapter(
        (_) => ResponseBody.fromString(
          '',
          302,
          headers: {
            'location': ['/other.json'],
          },
        ),
      );
      final reader = _readerFor(adapter);
      await expectLater(
        reader.read(entry, CancelToken()..cancel()),
        rejects(SourceIssue.cancelled),
      );
      await expectLater(
        reader.read(entry, CancelToken()),
        rejects(SourceIssue.redirect),
      );
      expect(adapter.requests, hasLength(1));
      final oversized = _readerFor(
        _FixtureAdapter((_) => ResponseBody.fromString('123456', 200)),
      );
      await expectLater(
        oversized.read(entry, CancelToken()),
        rejects(SourceIssue.invalid),
      );
    },
  );
  test('an unsafe or empty result never poisons the next DNS lookup', () async {
    var calls = 0;
    final reader = PublicSourceReader(
      lookup: (_) async => switch (++calls) {
        1 => [InternetAddress('198.18.0.1')],
        2 => [],
        _ => [InternetAddress('1.1.1.1')],
      },
    );
    addTearDown(reader.close);
    await expectLater(
      reader.checkMedia(site, CancelToken()),
      throwsA(isA<NonPublicSourceAddress>()),
    );
    await expectLater(
      reader.checkMedia(site, CancelToken()),
      rejects(SourceIssue.network),
    );
    await reader.checkMedia(site, CancelToken());
    await reader.checkMedia(site, CancelToken());
    expect(calls, 3);
  });
  test(
    'Fake-IP virtual addresses require verified public DoH answers',
    () async {
      var dohCalls = 0;
      Future<void> check(
        List<String> local,
        Future<List<InternetAddress>> Function(String) doh, {
        required bool allow,
      }) async {
        dohCalls = 0;
        final reader = PublicSourceReader(
          lookup: (_) async => local.map(InternetAddress.new).toList(),
          publicDnsLookup: (host) {
            dohCalls++;
            return doh(host);
          },
        );
        addTearDown(reader.close);
        final call = reader.checkMedia(site, CancelToken());
        if (allow) {
          await call;
        } else {
          await expectLater(call, throwsA(isA<NonPublicSourceAddress>()));
        }
      }

      await check(
        ['198.18.0.25', 'fdfe:dcba:9876::10'],
        (_) async => [InternetAddress('104.21.12.34')],
        allow: true,
      );
      expect(dohCalls, 1);

      for (final badDoh in [
        <InternetAddress>[],
        [InternetAddress('192.168.1.1')],
        [InternetAddress('127.0.0.1')],
        [InternetAddress('198.18.0.1')],
      ]) {
        await check(['198.18.0.25'], (_) async => badDoh, allow: false);
        expect(dohCalls, 1);
      }
      await check(
        ['198.18.0.25'],
        (_) async => throw const SocketException('DoH unreachable'),
        allow: false,
      );
      expect(dohCalls, 1);

      for (final local in [
        ['192.168.1.5'],
        ['198.18.0.25', '127.0.0.1'],
      ]) {
        await check(
          local,
          (_) async => [InternetAddress('104.21.12.34')],
          allow: false,
        );
        expect(dohCalls, 0);
      }
    },
  );
  test('TLS failures are distinct from address policy or proxy DNS', () {
    for (final error in [
      const HandshakeException('private'),
      DioException(
        requestOptions: RequestOptions(path: '/'),
        error: const HandshakeException('private'),
      ),
      DioException(
        requestOptions: RequestOptions(path: '/'),
        type: DioExceptionType.badCertificate,
      ),
    ]) {
      expect(sourceFailure(error).issue, SourceIssue.tls);
      expect(sourceFailure(error).toString(), isNot(contains('private')));
    }
  });
  test(
    'validated HTTPS links only, including after relative URL resolution',
    () {
      expect(
        publicSourceUri('/abc/../d?q=A%26B#link', base: site).toString(),
        'https://shows.example/d?q=A%26B',
      );
      expect(
        publicSourceUri('//media.example/a', base: site).host,
        'media.example',
      );
      for (final url in [
        'http://site.example/test',
        'data:text/html,private',
        'javascript:void(0)',
        'file:///media.m3u8',
        'https://u:p@shows.example/video',
        'https://@shows.example/test',
        '//user@host.example/video',
        'https://local/',
        'https://127.0.0.1',
        'https://[::1]/',
        'https://0x7f.0.0.0x1',
        'https://home.local',
        'https://net.internal',
        'https://example.lan',
        'https://net.onion',
        'https://127.1',
        'https://host.example:80/',
        'https://host.example:8080/video',
        'https://site.example/line\r\nCookie: private',
        'https://site.example\\@foreign.example',
        'https://.example/',
        'https://host.example./',
        'https://host.example/${'a' * 4096}',
      ]) {
        expect(
          () => publicSourceUri(url, base: site),
          rejects(SourceIssue.blocked),
          reason: url,
        );
      }
    },
  );
  test(
    'public routing checks reject local, mapped, carrier and documentation addresses',
    () {
      for (final addr in [
        '0.0.0.0',
        '127.0.0.1',
        '169.254.169.254',
        '10.0.0.8',
        '172.16.0.1',
        '172.31.255.255',
        '192.168.1.1',
        '100.64.0.0',
        '100.127.255.1',
        '192.0.0.3',
        '192.0.2.1',
        '203.0.113.2',
        '198.18.0.1',
        '198.51.100.1',
        '224.0.0.1',
        '255.255.255.255',
        '::',
        '::1',
        'fe80::1',
        'fc12::dead',
        'ff02::1',
        '::ffff:127.0.0.1',
        '64:ff9b::1',
        '2001:db8::1',
        '2002::1',
        '2001::1',
      ]) {
        expect(
          isPublicSourceAddress(InternetAddress(addr)),
          isFalse,
          reason: addr,
        );
      }
      for (final addr in [
        '1.1.1.1',
        '172.32.0.1',
        '8.8.4.4',
        '2606:4700:4700::1111',
        '2400:cb00::1',
      ]) {
        expect(
          isPublicSourceAddress(InternetAddress(addr)),
          isTrue,
          reason: addr,
        );
      }
    },
  );
  test(
    'mixed DNS answers and cancelled requests stop before the adapter',
    () async {
      final adapter = _FixtureAdapter(
        (_) => ResponseBody.fromString('forbidden', 200),
      );
      final reader = _readerFor(
        adapter,
        answers: ['93.184.216.34', '127.0.0.1'],
      );
      await expectLater(
        reader.read(request, CancelToken()),
        rejects(SourceIssue.blocked),
      );
      await expectLater(
        reader.checkMedia(site, CancelToken()),
        rejects(SourceIssue.blocked),
      );
      await expectLater(
        reader.read(request, CancelToken()..cancel()),
        rejects(SourceIssue.cancelled),
      );
      expect(adapter.requests, isEmpty);
    },
  );
  test(
    'same-origin redirects preserve safe headers, never ambient cookies or credentials',
    () async {
      final adapter = _FixtureAdapter(
        (o) => o.uri.path == '/index.json'
            ? ResponseBody.fromString(
                '',
                302,
                headers: {
                  'location': ['/next'],
                  'set-cookie': ['session=example'],
                },
              )
            : ResponseBody.fromString('{"title":"星路"}', 200),
      );
      final reader = _readerFor(adapter);
      final response = await reader.read(
        SourceRequest(
          site,
          headers: {
            'User-Agent': 'Public reader',
            'Referer': 'https://shows.example/',
          },
        ),
        CancelToken(),
      );
      expect(response.uri.path, '/next');
      expect(response.text, contains('星路'));
      expect(adapter.requests, hasLength(2));
      for (final req in adapter.requests) {
        expect(req.followRedirects, isFalse);
        expect(req.headers['user-agent'], 'Public reader');
        expect(req.headers.containsKey('cookie'), isFalse);
        expect(req.headers.containsKey('authorization'), isFalse);
      }
      for (final header in [
        {'Cookie': 'private'},
        {'Authorization': 'Bearer private'},
        {'X-Api-Key': 'private'},
        {'User-Agent': 'public\r\nCookie: private'},
        {'Referer': 'file:///tmp'},
      ]) {
        await expectLater(
          reader.read(SourceRequest(site, headers: header), CancelToken()),
          rejects(SourceIssue.blocked),
        );
      }
      expect(adapter.requests, hasLength(2));
    },
  );
  test(
    'reject cross-host or POST redirects, including scheme downgrades',
    () async {
      for (final location in [
        'https://foreign.example/test',
        '//127.0.0.1/',
        'http://shows.example/',
        '/after-post',
      ]) {
        final adapter = _FixtureAdapter(
          (_) => ResponseBody.fromString(
            '',
            307,
            headers: {
              'location': [location],
            },
          ),
        );
        final reader = _readerFor(adapter);
        await expectLater(
          reader.read(
            SourceRequest(
              site,
              postData: location == '/after-post' ? 'title=show' : null,
            ),
            CancelToken(),
          ),
          location == 'https://foreign.example/test'
              ? throwsA(
                  isA<SourceHostMigrated>()
                      .having((e) => e.issue, 'issue', SourceIssue.blocked)
                      .having(
                        (e) => e.targetHost,
                        'targetHost',
                        'foreign.example',
                      ),
                )
              : rejects(SourceIssue.blocked),
        );
        expect(adapter.requests, hasLength(1));
      }
    },
  );
  test(
    'classify server and challenge failures without leaking private URLs',
    () async {
      for (final e in {
        401: SourceIssue.verification,
        403: SourceIssue.verification,
        407: SourceIssue.verification,
        429: SourceIssue.limited,
        404: SourceIssue.unavailable,
        503: SourceIssue.unavailable,
        451: SourceIssue.blocked,
        200: SourceIssue.verification,
      }.entries) {
        final adapter = _FixtureAdapter(
          (_) =>
              ResponseBody.fromString('<title>Just a moment…</title>', e.key),
        );
        await expectLater(
          _readerFor(adapter).read(request, CancelToken()),
          rejects(e.value),
        );
      }
      expect(
        sourceFailure(
          const SocketException('private', osError: OSError('private', 100)),
        ).issue,
        SourceIssue.offline,
      );
      expect(
        sourceFailure(const SocketException('private')).issue,
        SourceIssue.network,
      );
      expect(
        sourceFailure(TimeoutException('private')).issue,
        SourceIssue.timeout,
      );
      expect(
        sourceFailure(FormatException('private')).toString(),
        isNot(contains('private')),
      );
    },
  );
  for (final code in [404, 410]) {
    test(
      'episode page HTTP $code leaves the line eligible for the next episode',
      () async {
        final adapter = _FixtureAdapter(
          (request) => request.uri.path == '/ep/1'
              ? ResponseBody.fromString('', code)
              : ResponseBody.fromString(
                  '<video src="/second.m3u8"></video>',
                  200,
                ),
        );
        final reader = _readerFor(adapter);
        final entry = SourceEntry.parse(xpathRule());
        final road = SourceRoad(
          id: 'main',
          sourceId: entry.id,
          sourceName: entry.name,
          title: testName,
          detailUrl: 'https://a.example/detail/1',
          name: 'Main',
          priority: 0,
          episodes: const {
            1: 'https://a.example/ep/1',
            2: 'https://a.example/ep/2',
          },
        );
        final session = PlaybackSession()..beginEpisode();
        final first = session.start(
          const PlaybackRoute(resource: 'ep1', line: 'main'),
        )!;
        try {
          await resolveSourceMedia(
            reader,
            entry,
            road,
            Uri.parse(road.episodes[1]!),
            CancelToken(),
            hlsOnly: false,
          );
          fail('Missing episode was accepted');
        } on SourceFailure catch (error) {
          expect(error.issue, SourceIssue.missing);
          session.fail(first, error.issue);
        }
        session.beginEpisode();
        expect(
          session.start(const PlaybackRoute(resource: 'ep2', line: 'main')),
          isNotNull,
        );
        final media = await resolveSourceMedia(
          reader,
          entry,
          road,
          Uri.parse(road.episodes[2]!),
          CancelToken(),
          hlsOnly: false,
        );
        expect(media.m3u8Url, 'https://a.example/second.m3u8');
      },
    );
  }

  test('stop large bodies and never buffer a video as metadata', () async {
    final oversizedRule = _FixtureAdapter(
      (_) => ResponseBody.fromBytes(Uint8List(32769), 200),
    );
    await expectLater(
      _readerFor(
        oversizedRule,
      ).read(SourceRequest(site, byteLimit: 32768), CancelToken()),
      rejects(SourceIssue.invalid),
    );
    final large = Uint8List(PublicSourceReader.maxBytes + 1);
    for (final isDeclared in [false, true]) {
      final adapter = _FixtureAdapter(
        (_) => ResponseBody.fromBytes(
          large,
          200,
          headers: {
            if (isDeclared) 'content-length': ['${large.length}'],
          },
        ),
      );
      await expectLater(
        _readerFor(adapter).read(request, CancelToken()),
        rejects(SourceIssue.invalid),
      );
    }
    final adapter = _FixtureAdapter(
      (_) => ResponseBody.fromBytes(
        large,
        200,
        headers: {
          'content-type': ['video/mp4'],
        },
      ),
    );
    final result = await _readerFor(adapter).read(request, CancelToken());
    expect(result.text, isEmpty);
    expect(result.mime, 'video/mp4');
  });
}
