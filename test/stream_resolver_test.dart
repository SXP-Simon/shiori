import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shiori/data/nine_anime/stream_resolver.dart';
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/services/watch_network.dart';

WatchNetwork _network() =>
    WatchNetwork()..configure('127.0.0.1:8888', {NetworkService.nineAnime});

const _watch = 'https://9anime.ms/one';
const _caption = 'https://captions.example.org/en.vtt';
const _cues = 'WEBVTT\n\n00:00.000 --> 00:01.000\nTest\n';
const _watchBody =
    '''<article data-ix-watch='{"ep":1,"al":7,"token":"xyz","wf":{"p":"/r/","s":{"main":"m","backup":"b","second":"s"},"l":{"dub":"d"}},"mr":{"k":"s","i":"1"}}'></article>''';
const _spare = 'https://megaplay.buzz/spare';

class _Servers {
  final network = _network();
  final requests = <Uri>[];
  final responses = <String, Future<String>>{};
  final tokens = <String, CancelToken?>{};
  final dio = Dio();
  Completer<String>? captions;
  int? rejectCaptions;
  final captionStarted = Completer<bool>();

  _Servers() {
    addTearDown(() => dio.close(force: true));
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (request, handler) async {
          requests.add(request.uri);
          tokens[request.uri.path] = request.cancelToken;
          if (request.uri.path == '/en.vtt' && rejectCaptions != null) {
            handler.reject(
              DioException.badResponse(
                statusCode: rejectCaptions!,
                requestOptions: request,
                response: Response<String>(
                  statusCode: rejectCaptions,
                  requestOptions: request,
                ),
              ),
            );
            return;
          }
          final result =
              await responses[request.uri.path] ??
              switch (request.uri.path) {
                '/one' => _watchBody,
                '/r/mds1.1' => 'f.src = "https://anisrc.com/episode";',
                '/r/bdxyz' => 'f.src = "$_spare";',
                '/r/sd7.1' => '',
                '/episode' =>
                  '''<article data-cfg='${jsonEncode({
                    'sources': [
                      for (final id in ['first', 'second']) {
                          'id': id,
                          'url': 'https://edge.example.org/$id.m3u8',
                          'subtitles': [
                            {'url': _caption, 'lang': 'en', 'label': 'English'},
                          ],
                        },
                    ],
                  })}'></article>''',
                '/en.vtt' => await _subtitle(request.uri),
                _ => throw StateError(
                  'Unexpected test request to ${request.uri}',
                ),
              };
          handler.resolve(
            Response<String>(
              requestOptions: request,
              statusCode: 200,
              data: result,
            ),
          );
        },
      ),
    );
  }

  Future<String> _subtitle(Uri uri) async {
    if (!captionStarted.isCompleted) {
      captionStarted.complete(network.routed(uri));
    }
    return captions?.future ?? Future.value(_cues);
  }

  late final resolver = StreamResolver(
    dio: dio,
    onStreamHosts: network.registerNineAnimeHosts,
  );
  Future<WatchSession> open() =>
      resolver.resolveWatch(_watch, lang: AudioTrack.dub);
}

void main() {
  test('only known HTTPS player sites can host an embed', () {
    final network = _network()..registerNineAnimeHosts(['cdn.example.org']);
    expect(network.routed(Uri.parse('https://cdn.example.org/foo')), isTrue);
    for (final url in [
      'https://embed.anisrc.com/watch',
      'https://9anime.ms:443/one',
      'https://MEGAPLAY.BUZZ/watch',
    ]) {
      expect(WatchNetwork.allowsPlayerPage(url), isTrue, reason: url);
    }
    for (final url in [
      'https://cdn.example.org/watch',
      'http://anisrc.com/watch',
      'https://anisrc.com:8888/embed',
      'https://user@anisrc.com/embed',
      'https://anisrc.com.other.example/watch',
      'https://fakeanisrc.com/watch',
      'data:text/html,hello',
      'about:blank',
    ]) {
      expect(WatchNetwork.allowsPlayerPage(url), isFalse, reason: url);
    }
  });

  test('embedded media keeps signed URLs and ignores incidental matches', () {
    const host = 'https://cdn.example.org';
    for (final path in [
      '/x/stream.m3u8?sig=a%2Bb&sig=c%2Fd',
      '/file.MP4',
      '/m3u8',
      '/video/m3u8/abc_123',
      '/play?token=x&format=m3u8',
    ]) {
      final url = '$host$path';
      expect(StreamResolver.webMediaUrl('$url#fragment'), url);
    }
    for (final url in [
      '$host/track?target=video.m3u8',
      '$host/m3u8-parser.js',
      '$host/list.m3u8.ts',
      '$host/a.m3u8.js',
      '$host/m3u8/seg-001.ts',
      '$host/media/init.mp4?token=first',
      '$host/video.mpd?format=m3u8',
      'http://cdn.example.org/watch.mp4',
      'https://127.0.0.1/list.m3u8',
      'https://user@cdn.example.org/stream.mp4',
      'data:text/plain,stream.mp4',
    ]) {
      expect(StreamResolver.webMediaUrl(url), isNull, reason: url);
    }
  });

  test('Web keeps a known master through caption and fragment requests', () {
    const cdn = 'https://media.example.org';
    const alt = 'https://mirror.example.org';
    const sources = [
      HlsStreamSource(
        id: 's15',
        name: 'Server 15',
        m3u8Url: '$cdn/m.m3u8',
        altOrigins: [alt],
      ),
      HlsStreamSource(id: 's16', name: 'Server 16', m3u8Url: '$cdn/other.m3u8'),
    ];
    for (final host in [cdn, alt]) {
      String? observed(String url) => StreamResolver.webMediaUrl(
        url,
        previous: '$host/m.m3u8',
        sources: sources,
      );
      expect(observed('$host/s/en.m3u8'), isNull);
      expect(observed('$host/video/0003.mp4'), isNull);
      expect(observed('$cdn/other.m3u8'), sources.last.m3u8Url);
    }
    final mirror = sources.first.withPlaylist('$alt/m.m3u8');
    expect(mirror.alternateUrl(0), sources.first.m3u8Url);
    expect(mirror.alternateUrl(1), isNull);
    expect(mirror.hasPlaylist('$alt/m.m3u8?different'), isFalse);
  });

  test('a refused caption is not automatically requested again', () async {
    final servers = _Servers()..rejectCaptions = 429;
    final session = await servers.open();
    for (final line in session.nativeSources) {
      expect(
        await line.subtitles.single.loadVtt(servers.resolver.fetchSubtitleVtt),
        isNull,
      );
    }
    expect(
      servers.requests.where((url) => url.path == '/en.vtt'),
      hasLength(1),
    );
  });

  test(
    'login pages and JSON errors are not saved as subtitle tracks',
    () async {
      for (final body in [
        '<!DOCTYPE html><body>Login</body>',
        '{"error":"denied"}',
      ]) {
        final servers = _Servers()
          ..captions = (Completer<String>()..complete(body));
        expect(await servers.resolver.fetchSubtitleVtt(_caption), isNull);
      }
    },
  );

  test('new stream hosts are scoped to one network and one exact hostname', () {
    final first = _network();
    final second = _network();
    first.registerNineAnimeHosts([
      'media.example.com',
      '127.0.0.1',
      'http://clear.example.com',
      'https://u@secret.example.com',
      'https://port.example.com:8888',
    ]);
    final play = Uri.parse('https://media.example.com/playlist.m3u8');
    expect(first.routed(play), isTrue);
    expect(second.routed(play), isFalse);
    for (final host in [
      'more.media.example.com',
      '127.0.0.1',
      'clear.example.com',
      'secret.example.com',
      'port.example.com',
    ]) {
      expect(first.routed(Uri.https(host, '/')), isFalse, reason: host);
    }
  });

  test('fresh hosts still work after the 32-entry budget is reached', () {
    final network = _network();
    network.registerNineAnimeHosts([
      for (var i = 0; i < 36; i++) 'cdn$i.example.com',
    ]);
    expect(network.routed(Uri.https('cdn35.example.com', '/video')), isTrue);
    expect(network.routed(Uri.https('cdn0.example.com', '/video')), isFalse);
  });

  test('the first subtitle request uses the same proxy as its video', () async {
    final servers = _Servers();
    final session = await servers.open();
    expect(session.nativeSources, hasLength(2));
    expect(await servers.captionStarted.future, isTrue);
    expect(
      servers.requests.where((u) => u.toString() == _caption),
      hasLength(1),
    );
  });

  test('a slow backup cannot block ready native video', () async {
    final backup = Completer<String>();
    final servers = _Servers()..responses['/r/bdxyz'] = backup.future;
    final result = servers.open();
    try {
      final session = await result.timeout(const Duration(seconds: 1));
      expect(session.nativeSources, hasLength(2));
    } finally {
      backup.complete('f.src = "$_spare";');
      final initial = await result;
      final lateEmbeds = await initial.pendingEmbeds;
      expect(initial.embedUrls, {'main': 'https://anisrc.com/episode'});
      expect(lateEmbeds, {...initial.embedUrls, 'backup': _spare});
    }
  });

  for (final download in [false, true]) {
    testWidgets('slow native sources retain all tracks (download: $download)', (
      tester,
    ) async {
      final main = Completer<String>();
      final servers = _Servers()..responses['/r/mds1.1'] = main.future;
      final resolver = download
          ? servers.resolver.forDownloads()
          : servers.resolver;
      final result = resolver.resolveWatch(_watch, lang: AudioTrack.dub);
      await tester.pump(const Duration(seconds: 23));
      if (download) await tester.pump(const Duration(seconds: 12));
      main.complete('f.src = "https://anisrc.com/episode";');
      await tester.pump(const Duration(milliseconds: 50));
      final session = await result;
      expect(session.nativeSources, hasLength(2));
      for (final source in session.nativeSources) {
        expect(
          await source.subtitles.single.loadVtt(resolver.fetchSubtitleVtt),
          _cues,
        );
      }
      expect(await servers.captionStarted.future, isTrue);
      expect(servers.tokens.containsKey('/r/bdxyz'), !download);
      expect(servers.tokens.containsKey('/r/sd7.1'), !download);
    });
  }

  testWidgets(
    'a stalled watch page expires as a timeout, not a user cancellation',
    (tester) async {
      final watch = Completer<String>();
      final servers = _Servers()..responses['/one'] = watch.future;
      final outcome = expectLater(
        servers.open(),
        throwsA(isA<TimeoutException>()),
      );
      await tester.pump(const Duration(seconds: 25));
      expect(servers.tokens['/one']?.isCancelled, isTrue);
      watch.complete('');
      await tester.pump();
      await outcome;
    },
  );

  for (final blocked in ['/r/mds1.1', '/episode']) {
    testWidgets('a stalled $blocked keeps the ready Dub mirror in budget', (
      tester,
    ) async {
      final slow = Completer<String>();
      final servers = _Servers()
        ..responses['/one'] = Future.delayed(
          const Duration(seconds: 7),
          () => _watchBody,
        )
        ..responses[blocked] = slow.future;
      WatchSession? session;
      final result = servers.open().then((value) => session = value);
      await tester.pump(const Duration(seconds: 22));
      expect(
        session,
        isNull,
        reason: 'Give native video its normal head start',
      );
      await tester.pump(const Duration(seconds: 3));
      final ready = session;
      slow.complete('');
      await tester.pump();
      await result;
      expect(ready?.embedUrls['backup'], _spare);
      expect(ready?.lang, AudioTrack.dub);
      expect(servers.tokens[blocked]?.isCancelled, isTrue);
    });
  }

  testWidgets('a ready backup opens while a second mirror is still pending', (
    tester,
  ) async {
    final second = Completer<String>();
    final servers = _Servers()
      ..responses['/r/mds1.1'] = Future.value('')
      ..responses['/r/sd7.1'] = second.future;
    WatchSession? session;
    final result = servers.open().then((value) => session = value);
    await tester.pump(const Duration(seconds: 1));
    final ready = session;
    // The first backup is visible, so the remaining one can take its time.
    await tester.pump(const Duration(seconds: 8));
    second.complete('f.src = "https://tryembed.site/video";');
    await tester.pump();
    await result;
    expect(ready?.embedUrls, {'backup': _spare});
    expect(await ready?.pendingEmbeds, {
      'backup': _spare,
      'second': 'https://tryembed.site/video',
    });
  });

  testWidgets('a late mirror reaches the picker even if its peer stalls', (
    tester,
  ) async {
    final second = Completer<String>();
    final servers = _Servers()
      ..responses['/r/bdxyz'] = Future.delayed(
        const Duration(seconds: 2),
        () => 'f.src = "$_spare";',
      )
      ..responses['/r/sd7.1'] = second.future;
    WatchSession? initial;
    Map<String, String>? mirrors;
    final result = servers.open().then((session) async {
      initial = session;
      mirrors = await session.pendingEmbeds;
    });
    await tester.pump();
    await tester.pump(const Duration(seconds: 8));
    final ready = mirrors;
    second.complete('');
    await tester.pump();
    await result;
    expect(initial?.nativeSources, hasLength(2));
    expect(ready?['backup'], _spare);
    expect(servers.tokens['/r/sd7.1']?.isCancelled, isTrue);
  });

  test(
    'origin retries exclude the active host and preserve signed paths',
    () async {
      final servers = _Servers();
      final config = {
        'alt': [
          'https://edge.example.org/',
          'https://BACKUP.example.org:443/path',
          'https://backup.example.org/other?x=1',
          'https://spare.example.org',
        ],
        'sources': [
          {
            'proxyUrl': 'https://edge.example.org/x.m3u8?k=a%2Bb&k=c%2Fd',
            'url': 'https://backup.example.org/other.m3u8',
          },
          {
            'proxyUrl': 'http://invalid.example.org/y',
            'url': 'https://backup.example.org/y.m3u8',
          },
          {
            'paths': [
              {},
              {'url': '', 'proxyUrl': 'https://spare.example.org/z.m3u8'},
            ],
          },
        ],
      };
      servers.responses['/episode'] = Future.value(
        '''<article data-cfg='${jsonEncode(config)}'></article>''',
      );
      final sources = (await servers.open()).nativeSources;
      expect(
        sources.first.alternateUrl(0),
        'https://backup.example.org/x.m3u8?k=a%2Bb&k=c%2Fd',
      );
      expect(
        sources.first.alternateUrl(1),
        'https://spare.example.org/x.m3u8?k=a%2Bb&k=c%2Fd',
      );
      expect(sources.first.alternateUrl(2), isNull);
      expect(sources[1].m3u8Url, 'https://backup.example.org/y.m3u8');
      expect(sources[1].alternateUrl(0), 'https://edge.example.org/y.m3u8');
      expect(sources[1].alternateUrl(1), 'https://spare.example.org/y.m3u8');
      expect(sources[2].m3u8Url, 'https://spare.example.org/z.m3u8');
    },
  );

  test('a slow caption cannot block the first frame', () async {
    final servers = _Servers()..captions = Completer<String>();
    final result = servers.open();
    try {
      final session = await result.timeout(const Duration(seconds: 1));
      expect(session.nativeSources, hasLength(2));
    } finally {
      servers.captions!.complete(_cues);
      final session = await result;
      for (final mirror in session.nativeSources) {
        expect(
          await mirror.subtitles.single.loadVtt(
            servers.resolver.fetchSubtitleVtt,
          ),
          _cues,
        );
      }
      expect(
        servers.requests.where((u) => u.toString() == _caption),
        hasLength(1),
      );
    }
  });
}
