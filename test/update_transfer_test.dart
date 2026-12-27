import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shiori/services/updates/update_controller.dart';
import 'package:shiori/services/updates/update_host.dart';
import 'package:shiori/services/updates/update_model.dart';
import 'package:shiori/services/updates/update_repository.dart';

const _tag = 'v0.0.5';
const _name = 'Shiori-$_tag-arm64-v8a.apk';
const _target = UpdateTarget('android', 'arm64-v8a');

ReleaseAsset _asset(String name, int size) => ReleaseAsset(
  name,
  Uri.https(
    'github.com',
    '/$shioriReleaseRepository/releases/download/$_tag/$name',
  ),
  size,
);

AppRelease _release(List<ReleaseAsset> assets) => AppRelease(
  version: '0.0.5',
  tagName: _tag,
  title: 'Shiori',
  notes: '',
  assets: assets,
);

// Exercise both production HTTP code paths with no sockets or device plugins.
class _Http implements HttpClient {
  final requests = <Uri>[];
  final responses = <_Response>[];
  final sent = <_Request>[];
  int closes = 0;

  @override
  void close({bool force = false}) {
    if (force) closes++;
  }

  @override
  bool autoUncompress = true;

  @override
  Future<HttpClientRequest> getUrl(Uri url) async {
    requests.add(url);
    final request = _Request(responses.removeAt(0));
    sent.add(request);
    return request;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _Headers implements HttpHeaders {
  final _values = <String, String>{};

  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {
    _values[name] = value.toString();
  }

  @override
  String? value(String name) => _values[name];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Request implements HttpClientRequest {
  _Request(this.response);
  final _Response response;

  @override
  final headers = _Headers();

  @override
  Future<HttpClientResponse> close() async => response;

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _Response extends Stream<List<int>> implements HttpClientResponse {
  _Response(
    this.chunks, {
    this.contentLength = -1,
    this.statusCode = 200,
    String? location,
  }) {
    if (location != null) headers.set(HttpHeaders.locationHeader, location);
  }

  final List<List<int>> chunks;
  @override
  final int contentLength;
  @override
  final int statusCode;
  @override
  final headers = _Headers();

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int>)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => Stream.fromIterable(chunks).listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Host extends NativeUpdateHost {
  _Host(_Http client, Directory cache)
    : super(clientFactory: () => client, cacheRoot: () async => cache);

  String? installedHash;

  @override
  Future<void> open(String path, {String? sha256}) async {
    installedHash = sha256;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // Large enough to require several bounded input blocks and output writes.
  final random = Random(12);
  final apk = Uint8List(512 * 1024);
  for (var i = 0; i < 76 * 1024; i++) {
    apk[i] = random.nextInt(256);
  }
  final compressed = gzip.encode(apk);
  final apkHash = sha256.convert(apk).toString();
  final gzipHash = sha256.convert(compressed).toString();
  final raw = _asset(_name, apk.length);
  final gz = _asset('$_name.gz', compressed.length);
  final checksums = '$apkHash  $_name\n$gzipHash  $_name.gz\n';
  final sums = _asset('SHA256SUMS.txt', checksums.length);
  final release = _release([raw, gz, sums]);
  final package = VerifiedPackage(
    raw,
    sha256: apkHash,
    gzipAsset: gz,
    gzipSha256: gzipHash,
  );
  final verification = throwsA(
    isA<UpdateException>().having(
      (e) => e.problem,
      'problem',
      UpdateProblem.verification,
    ),
  );
  late Directory cache;
  late _Http http;
  late _Host host;
  late UpdateRepository repository;

  setUp(() async {
    cache = await Directory.systemTemp.createTemp('shiori-update-test-');
    http = _Http();
    host = _Host(http, cache);
    repository = UpdateRepository(clientFactory: () => http);
  });

  tearDown(() => cache.delete(recursive: true));

  Future<String> download(VerifiedPackage candidate) =>
      host.download(candidate, DownloadCancellation(), (_, _) {});

  test(
    'Updater closes each redirect and keeps API headers on the first request',
    () async {
      const location = 'https://release-assets.githubusercontent.com/release';
      http.responses.addAll([
        _Response([], statusCode: 307, location: location),
        _Response([], statusCode: 429),
      ]);
      final before = <int>[];
      final updates = UpdateRepository(
        clientFactory: () {
          before.add(http.closes);
          return http;
        },
      );
      await expectLater(
        updates.latest(),
        throwsA(
          isA<UpdateException>().having(
            (e) => e.problem,
            'problem',
            UpdateProblem.rateLimited,
          ),
        ),
      );
      expect(before, [0, 1]);
      expect(http.closes, 2);
      expect(http.requests.last, Uri.parse(location));
      expect(http.sent.first.headers.value('X-GitHub-Api-Version'), isNotNull);
      expect(http.sent.last.headers.value('X-GitHub-Api-Version'), isNull);
      expect(http.sent.last.headers.value(HttpHeaders.acceptHeader), isNull);
    },
  );

  test(
    'Updater stops after five redirects and rejects a foreign destination',
    () async {
      http.responses.addAll([
        _Response([], statusCode: 302, location: 'https://example.org/files'),
        for (var i = 0; i < 6; i++)
          _Response([], statusCode: 302, location: '/again'),
      ]);
      final invalid = throwsA(
        isA<UpdateException>().having(
          (e) => e.problem,
          'problem',
          UpdateProblem.invalidResponse,
        ),
      );
      await expectLater(repository.latest(), invalid);
      expect(http.requests, hasLength(1));
      await expectLater(repository.latest(), invalid);
      expect(http.requests, hasLength(7));
      expect(http.closes, 7);
      expect(
        http.requests.every((uri) => uri.host == 'api.github.com'),
        isTrue,
      );
    },
  );

  test('desktop rejects an altered download before opening it', () async {
    final desktop = NativeUpdateHost(
      clientFactory: () => http,
      cacheRoot: () async => cache,
      operatingSystem: 'linux',
    );
    final deb = _asset('Shiori-$_tag-linux-x64.deb', apk.length);
    http.responses.add(_Response([apk]));
    final path = await desktop.download(
      VerifiedPackage(deb, sha256: apkHash),
      DownloadCancellation(),
      (_, _) {},
    );
    await File(path).writeAsBytes(Uint8List.fromList(apk)..[0] ^= 1);
    final controller = UpdateController(repository: repository, host: desktop)
      ..phase = UpdatePhase.ready
      ..downloadedPath = path;
    addTearDown(controller.dispose);

    await controller.open();

    expect(controller.problem, UpdateProblem.verification);
    expect(controller.downloadedPath, isNull);
    expect(controller.phase, UpdatePhase.failed);
  });

  test(
    'iOS only hands off a verified IPA and allows export retry after cancel',
    () async {
      final ios = NativeUpdateHost(operatingSystem: 'ios');
      final file = await File(
        '${cache.path}/Shiori-$_tag-ios-unsigned.ipa',
      ).writeAsBytes(apk);
      const channel = MethodChannel('io.shiori.nouveau.shiori/updates');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return switch (calls.length) {
          1 => false,
          2 => true,
          3 => null,
          _ => throw PlatformException(code: 'exportFailed'),
        };
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      final target = const UpdateTarget('ios', 'arm64');
      final ipa = _asset('Shiori-$_tag-ios-unsigned.ipa', apk.length);
      final manifest = '$apkHash  ${ipa.name}\n';
      final sums = _asset('SHA256SUMS.txt', manifest.length);
      final controller =
          UpdateController(
              repository: repository,
              host: NativeUpdateHost(
                operatingSystem: 'ios',
                clientFactory: () => http,
                cacheRoot: () async => cache,
              ),
            )
            ..installed = InstalledApp('0.0.4', target)
            ..release = _release([ipa, sums]);
      addTearDown(controller.dispose);

      await expectLater(ios.open(file.path), verification);
      await expectLater(ios.open(file.path, sha256: '0' * 64), verification);
      expect(calls, isEmpty);

      http.responses.addAll([
        _Response([utf8.encode(manifest)]),
        _Response([apk]),
      ]);
      await controller.downloadAndOpen();
      expect(controller.phase, UpdatePhase.ready);
      expect(controller.problem, isNull);
      expect(controller.opening, isFalse);
      final downloaded = controller.downloadedPath!;

      await controller.open();
      expect(controller.problem, isNull);
      expect(calls.map((call) => call.method), ['export', 'export']);
      expect(calls.last.arguments, {'path': downloaded});

      await controller.open();
      expect(controller.problem, UpdateProblem.openFailed);
      await controller.open();
      expect(controller.problem, UpdateProblem.openFailed);

      await File(downloaded).writeAsBytes(Uint8List.fromList(apk)..[0] ^= 1);
      await controller.open();
      expect(controller.problem, UpdateProblem.verification);
      expect(calls, hasLength(4));
    },
  );

  test('metadata binds each filename to the advertised tag', () {
    AppRelease? parse(String name, Uri url) => parseReleaseJson({
      'tag_name': _tag,
      'assets': [
        {
          'name': raw.name,
          'browser_download_url': raw.url.toString(),
          'size': raw.size,
        },
        {'name': name, 'browser_download_url': url.toString(), 'size': gz.size},
      ],
    }, allowPrerelease: false);
    expect(parse(gz.name, gz.url)!.asset(gz.name)?.url, gz.url);
    expect(parse(gz.name, raw.url)!.asset(gz.name), isNull);
    expect(
      parse(
        gz.name,
        gz.url.replace(path: gz.url.path.replaceFirst(_tag, 'v0.0.4')),
      )!.asset(gz.name),
      isNull,
    );
    expect(parse(sums.name, sums.url.replace(host: 'example.com')), isNull);
  });

  test(
    'gzip needs the exact single-ABI asset, both hashes and meaningful savings',
    () async {
      final old = await repository.verifiedPackage(
        _release([raw, gz]),
        _target,
      );
      expect(old.transferAsset, raw);
      expect(http.requests, isEmpty);
      for (final candidate in [
        _asset('$_name.gz', raw.size - 1024),
        _asset('$_name.gz', 0),
        _asset('$_name.gz.zip', gz.size),
        _asset('Shiori-v0.0.4-arm64-v8a.apk.gz', gz.size),
        ReleaseAsset(gz.name, gz.url.replace(host: 'example.com'), gz.size),
        ReleaseAsset(
          gz.name,
          gz.url.replace(path: gz.url.path.replaceFirst(_tag, 'v0.0.4')),
          gz.size,
        ),
      ]) {
        expect(_release([raw, candidate, sums]).gzipFor(_target, raw), isNull);
      }
      final large = _asset(_name, 10000000);
      expect(large.acceptsGzip(_asset(gz.name, 9500001)), isFalse);
      expect(large.acceptsGzip(_asset(gz.name, 9500000)), isTrue);
      expect(_release([raw, gz, gz, sums]).gzipFor(_target, raw), isNull);
      for (final suffix in ['universal.apk', 'windows-x64.zip']) {
        final asset = _asset('Shiori-$_tag-$suffix', apk.length);
        expect(asset.acceptsGzip(_asset('${asset.name}.gz', gz.size)), isFalse);
      }
      http.responses.add(
        _Response([utf8.encode('$apkHash  $_name\nbad  $_name.gz')]),
      );
      final plain = await repository.verifiedPackage(release, _target);
      expect(plain.transferAsset, raw);
      expect(plain.sha256, apkHash);
      http.responses.add(_Response([apk]));
      expect(await File(await download(plain)).readAsBytes(), apk);
      expect(http.requests, [sums.url, raw.url]);
    },
  );

  test('missing or ambiguous APK checksums prevent installation', () async {
    for (final text in [
      '$gzipHash  $_name.gz',
      '$checksums$apkHash  $_name\n',
    ]) {
      http.responses.add(_Response([utf8.encode(text)]));
      await expectLater(
        repository.verifiedPackage(release, _target),
        verification,
      );
    }
    await expectLater(
      download(VerifiedPackage(raw, gzipAsset: gz, gzipSha256: gzipHash)),
      verification,
    );
    await expectLater(
      download(VerifiedPackage(raw, sha256: apkHash, gzipAsset: gz)),
      verification,
    );
    expect(http.requests, [sums.url, sums.url]);
  });

  test(
    'one .part file, compressed progress, then the byte-identical signed APK',
    () async {
      const redirect =
          'https://release-assets.githubusercontent.com/example?token=1';
      http.responses.addAll([
        _Response([utf8.encode(checksums)]),
        _Response([], statusCode: 302, location: redirect),
        _Response([
          compressed.sublist(0, 1),
          compressed.sublist(1, compressed.length - 2),
          compressed.sublist(compressed.length - 2),
        ], contentLength: gz.size),
      ]);
      final verified = await repository.verifiedPackage(release, _target);
      final events = <(int, int)>[];
      final path = await host.download(verified, DownloadCancellation(), (
        done,
        total,
      ) {
        events.add((done, total));
        final files = cache.listSync(recursive: true).whereType<File>();
        expect(files.single.path, endsWith('$_name.part'));
      });
      expect(http.autoUncompress, isFalse);
      expect(http.requests, [sums.url, gz.url, Uri.parse(redirect)]);
      expect(events.last, (gz.size, gz.size));
      expect(events.length, greaterThan(3));
      expect(path, endsWith(_name));
      expect(
        cache.listSync(recursive: true).whereType<File>().single.path,
        path,
      );
      expect(await File(path).readAsBytes(), apk);
    },
  );

  test(
    'bad lengths, damaged gzip and untrusted redirects leave no file and never retry silently',
    () async {
      for (final response in [
        _Response([compressed], contentLength: gz.size + 1),
        _Response([compressed.sublist(1)]),
        _Response([
          compressed,
          [0],
        ]),
        _Response([List<int>.filled(gz.size, 0)]),
        _Response(
          [],
          statusCode: 307,
          location: 'https://github.com.example.org/asset',
        ),
        _Response([], statusCode: 302, location: 'http://github.com/asset'),
      ]) {
        final before = http.requests.length;
        http.responses.add(response);
        await expectLater(download(package), verification);
        expect(http.requests.length, before + 1);
        expect(cache.listSync(), isEmpty);
      }
    },
  );

  test(
    'an invalid gzip file is rejected even if published with its own checksum',
    () async {
      for (final input in [
        compressed.sublist(0, compressed.length - 4),
        Uint8List.fromList(compressed)..[compressed.length - 8] ^= 1,
        zlib.encode(apk),
      ]) {
        http.responses.add(_Response([input]));
        final candidate = VerifiedPackage(
          raw,
          sha256: apkHash,
          gzipAsset: _asset(gz.name, input.length),
          gzipSha256: sha256.convert(input).toString(),
        );
        await expectLater(
          download(candidate),
          verification,
          reason: 'length ${input.length}',
        );
        expect(cache.listSync(), isEmpty);
      }
    },
  );

  test('both digests and actual expanded size are mandatory', () async {
    for (final candidate in [
      VerifiedPackage(
        raw,
        sha256: apkHash,
        gzipAsset: gz,
        gzipSha256: '0' * 64,
      ),
      VerifiedPackage(
        raw,
        sha256: '0' * 64,
        gzipAsset: gz,
        gzipSha256: gzipHash,
      ),
      for (final delta in [-1, 1])
        VerifiedPackage(
          _asset(_name, apk.length + delta),
          sha256: apkHash,
          gzipAsset: gz,
          gzipSha256: gzipHash,
        ),
    ]) {
      http.responses.add(_Response([compressed]));
      await expectLater(download(candidate), verification);
      expect(cache.listSync(), isEmpty);
    }
  });

  test(
    'cancellation removes partial output and permits an explicit retry',
    () async {
      http.responses.add(_Response([compressed]));
      final cancel = DownloadCancellation();
      await expectLater(
        host.download(package, cancel, (_, _) => cancel.cancel()),
        throwsA(
          isA<UpdateException>().having(
            (e) => e.problem,
            'problem',
            UpdateProblem.cancelled,
          ),
        ),
      );
      expect(cache.listSync(), isEmpty);
      expect(cancel.abort, isNull);
      http.responses.add(_Response([compressed]));
      expect(await download(package), endsWith(_name));
    },
  );

  test(
    'controller reports wire size, retries only on request and hands the APK hash to Android',
    () async {
      final controller = UpdateController(repository: repository, host: host)
        ..installed = const InstalledApp('0.0.4', _target)
        ..release = release;
      addTearDown(controller.dispose);
      http.responses.addAll([
        _Response([utf8.encode(checksums)]),
        _Response([], statusCode: 503),
        _Response([utf8.encode(checksums)]),
        _Response([compressed]),
      ]);
      expect(controller.transferSize, gz.size);
      await controller.downloadAndOpen();
      expect(controller.problem, UpdateProblem.network);
      expect(controller.downloadedPath, isNull);
      expect(host.installedHash, isNull);
      expect(http.requests, [sums.url, gz.url]);
      await controller.downloadAndOpen();
      expect(controller.phase, UpdatePhase.ready);
      expect(controller.received, gz.size);
      expect(controller.total, gz.size);
      expect(controller.transferSize, gz.size);
      expect(controller.downloadedPath, endsWith(_name));
      expect(host.installedHash, apkHash);
    },
  );
}
