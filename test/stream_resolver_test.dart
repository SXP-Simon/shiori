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

class _Servers {
  final network = _network();
  final requests = <Uri>[];
  final dio = Dio();
  Completer<String>? backup;
  Completer<String>? captions;
  int? rejectCaptions;
  final captionStarted = Completer<bool>();

  _Servers() {
    addTearDown(() => dio.close(force: true));
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (request, handler) async {
          requests.add(request.uri);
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
          final result = switch (request.uri.path) {
            '/one' =>
              '''<article data-ix-watch='{"ep":1,"token":"xyz","wf":{"p":"/r/","s":{"main":"m","backup":"b"},"l":{"dub":"d"}},"mr":{"k":"s","i":"1"}}'></article>''',
            '/r/mds1.1' => 'f.src = "https://anisrc.com/episode";',
            '/r/bdxyz' =>
              await (backup?.future ??
                  Future.value('f.src = "https://megaplay.buzz/spare";')),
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
            _ => throw StateError('Unexpected test request to ${request.uri}'),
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
      '$host/video.mpd?format=m3u8',
      'http://cdn.example.org/watch.mp4',
      'https://127.0.0.1/list.m3u8',
      'https://user@cdn.example.org/stream.mp4',
      'data:text/plain,stream.mp4',
    ]) {
      expect(StreamResolver.webMediaUrl(url), isNull, reason: url);
    }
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
    final servers = _Servers()..backup = Completer<String>();
    final result = servers.open();
    try {
      final session = await result.timeout(const Duration(seconds: 1));
      expect(session.nativeSources, hasLength(2));
    } finally {
      servers.backup!.complete('f.src = "https://megaplay.buzz/spare";');
      final initial = await result;
      final lateEmbeds = await initial.pendingEmbeds;
      expect(initial.embedUrls, {'main': 'https://anisrc.com/episode'});
      expect(lateEmbeds, {
        ...initial.embedUrls,
        'backup': 'https://megaplay.buzz/spare',
      });
    }
  });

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
