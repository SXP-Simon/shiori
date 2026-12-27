import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shiori/services/player/playback_proxy.dart';

class _Native extends Fake implements NativePlayer {
  @override
  bool disposed = false;
  final writes = <String>[];
  String? answer;
  String protocols = '';
  @override
  Future<void> setProperty(
    String name,
    String value, {
    bool waitForInitialization = true,
  }) async {
    if (name == 'demuxer-lavf-o') {
      protocols = value.replaceAll(RegExp(r'[\[\]]'), '');
      return;
    }
    expect(name, 'http-proxy');
    writes.add(value);
  }

  @override
  Future<String> getProperty(
    String name, {
    bool waitForInitialization = true,
  }) async {
    if (name == 'demuxer-lavf-o') return protocols;
    expect(name, 'http-proxy');
    return answer ?? writes.last;
  }
}

void main() {
  const endpoint = 'http://127.0.0.1:7890';
  late PlaybackProxy proxy;
  late _Native native;

  setUp(() {
    proxy = PlaybackProxy();
    native = _Native();
  });
  Future<bool> apply({
    String? host = endpoint,
    bool nineAnime = true,
    bool current = true,
  }) => proxy.apply(
    native,
    configured: host,
    nineAnime: nineAnime,
    current: () => current,
  );

  test(
    'scopes proxy to opted-in 9anime and clears on source change or disable',
    () async {
      expect(await apply(nineAnime: false), isTrue);
      expect(await apply(host: null), isTrue);
      expect(native.writes, isEmpty);
      expect(await apply(), isTrue);
      expect(await apply(nineAnime: false), isTrue);
      expect(await apply(host: 'http://proxy.example.org:3128'), isTrue);
      expect(await apply(host: null), isTrue);
      expect(native.writes, [
        endpoint,
        '',
        'http://proxy.example.org:3128',
        '',
      ]);
    },
  );

  test(
    'readback is required, including on clear after a failed write',
    () async {
      native.answer = '';
      expect(await apply(), isFalse);
      native.answer = endpoint;
      expect(await apply(nineAnime: false), isFalse);
      native.answer = null;
      expect(await apply(nineAnime: false), isTrue);
      expect(native.writes, [endpoint, '', '']);
    },
  );

  test(
    'stale attempts, disposed players and unsafe configurations do not change playback',
    () async {
      for (final input in [
        'http://name:pass@proxy:123',
        'http://null',
        'http://proxy:3128/token',
        'https://proxy:8080',
        'http://host:99999',
      ]) {
        expect(await apply(host: input), isFalse);
      }
      expect(await apply(current: false), isFalse);
      native.disposed = true;
      expect(await apply(), isFalse);
      expect(native.writes, isEmpty);
    },
  );

  test(
    'imported playlists cannot use file or proxy, downloads restore file protocol',
    () async {
      expect(await apply(), isTrue);
      expect(native.protocols, contains('httpproxy'));
      expect(
        await proxy.apply(
          native,
          configured: endpoint,
          nineAnime: false,
          subscription: true,
          current: () => true,
        ),
        isTrue,
      );
      expect(native.protocols, endsWith('protocol_whitelist=tcp,http,crypto'));
      expect(native.writes.last, 'direct://');
      expect(await apply(nineAnime: false), isTrue);
      expect(native.writes.last, '');
      expect(native.protocols, contains('file'));
      expect(native.protocols, isNot(contains('httpproxy')));
    },
  );
}
