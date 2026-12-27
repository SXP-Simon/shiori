import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/data/bangumi_bridge.dart';
import 'package:shiori/data/downloads/download_models.dart';
import 'package:shiori/data/downloads/hls_download_manager.dart';
import 'package:shiori/data/downloads/subscription_download.dart';
import 'package:shiori/data/nine_anime/stream_resolver.dart';
import 'package:shiori/data/sources/source_http.dart';
import 'package:shiori/data/sources/source_library.dart';
import 'package:shiori/data/storage/local_shelf_store.dart';
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/services/watch_network.dart';

import 'sources/fixtures.dart';

const _master = '''#EXTM3U
#EXT-X-STREAM-INF:BANDWIDTH=250000
low/index.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=2400000
high/index.m3u8?sig=fake-secret
''';
const _media = '''#EXTM3U
#EXT-X-TARGETDURATION:5
#EXT-X-MAP:URI="../init.mp4?sig=fake-secret"
#EXTINF:4,
../segments/01.m4s?sig=fake-secret
#EXTINF:3,
02.m4s
#EXT-X-ENDLIST
''';
const _vtt = 'WEBVTT\n\n00:00:00.000 --> 00:00:01.000\n星路\n';
String _single(String segment) =>
    '#EXTM3U\n#EXTINF:4,\n$segment\n#EXT-X-ENDLIST';

class _Legacy extends StreamResolver {
  int lookups = 0, tracks = 0;
  int episode = 1;
  bool serve = false;

  @override
  Future<WatchSession> resolveWatch(
    String watchUrl, {
    AudioTrack lang = AudioTrack.sub,
    String animeSlug = '',
  }) async {
    lookups++;
    if (!serve) throw StateError('No source available');
    return WatchSession(
      animeSlug: animeSlug,
      watchUrl: watchUrl,
      enTitle: testName,
      jpTitle: '',
      episodeNumber: episode,
      episodeTitle: 'EP $episode',
      lang: lang,
      nativeSources: const [
        HlsStreamSource(
          id: 'legacy',
          name: 'English',
          m3u8Url: 'https://legacy.example/show.m3u8',
        ),
      ],
    );
  }

  @override
  Future<String?> fetchSubtitleVtt(String vttUrl) async {
    tracks++;
    return null;
  }
}

typedef _Response =
    FutureOr<ResponseBody> Function(Uri uri, Future<void>? cancel);

/// A final-hop adapter only. Real Dio interceptors, streams, file writes and
/// cache restoration run without making requests to external hosts.
class _Adapter implements HttpClientAdapter {
  _Adapter(this.reply);
  final _Response reply;
  final requests = <RequestOptions>[];
  bool closed = false;
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return reply(options.uri, cancelFuture);
  }

  @override
  void close({bool force = false}) => closed = true;
}

class _Subscriptions extends SubscriptionDownload {
  _Subscriptions(
    super.library,
    super.network,
    this.reply, {
    required super.reader,
  });
  final _Response reply;
  final clients = <_Adapter>[];
  List<RequestOptions> get requests =>
      clients.expand((e) => e.requests).toList();

  @override
  Dio mediaClient(CancelToken token) {
    final client = super.mediaClient(token);
    final adapter = _Adapter(reply);
    clients.add(adapter);
    client.httpClientAdapter.close();
    client.httpClientAdapter = adapter;
    return client;
  }
}

Object _siteReply(
  SourceRequest request,
  CancelToken _,
) => switch (request.uri.path) {
  '/search' => searchHtml(),
  '/detail/10' => roadHtml(),
  '/ep/1' =>
    '<video src="https://edge.example/hls/master.m3u8?sig=fake-secret"><track label="中文" srclang="zh" src="/captions/zh.vtt"></video>',
  '/captions/zh.vtt' => _vtt,
  _ => throw StateError('Unknown fixture page'),
};
ResponseBody _reply(Uri uri, Future<void>? _) => switch (uri.path) {
  '/hls/master.m3u8' => ResponseBody.fromString(_master, 200),
  '/hls/high/index.m3u8' => ResponseBody.fromString(_media, 200),
  '/hls/init.mp4' => ResponseBody.fromString('init', 200),
  '/hls/segments/01.m4s' => ResponseBody.fromString('one', 200),
  '/hls/high/02.m4s' => ResponseBody.fromString('two', 200),
  _ => ResponseBody.fromString('', 404),
};

class _Lab {
  final store = LocalShelfStore();
  final root = Directory.systemTemp.createTempSync('shiori-sub-download-');
  final site = SourceFixture(_siteReply);
  final legacy = _Legacy();
  late final SourceLibrary sources;
  late final _Subscriptions subscriptions;
  late final HlsDownloadManager manager;
  final legacyAdapter = _Adapter(
    (uri, _) => uri.path.endsWith('.m3u8')
        ? ResponseBody.fromString(_single('legacy.ts'), 200)
        : ResponseBody.fromString('english', 200),
  );

  Future<void> open({_Response reply = _reply}) async {
    await store.init();
    sources = await installed(
      site,
      xpathRule()..['userAgent'] = 'Shiori fixture',
    );
    final network = WatchNetwork()
      ..configure('proxy.example:8181', {NetworkService.nineAnime});
    subscriptions = _Subscriptions(
      sources,
      network,
      reply,
      reader: PublicSourceReader(
        lookup: (host) async => [
          InternetAddress('93.184.216.34'),
          if (host == 'internal.example') InternetAddress('192.168.1.1'),
        ],
      ),
    );
    manager = HlsDownloadManager(
      resolver: legacy,
      store: store,
      subscriptions: subscriptions,
      rootDirProvider: () async => root,
      dio: Dio()..httpClientAdapter = legacyAdapter,
    );
    addTearDown(() async {
      manager.dispose();
      sources.dispose();
      if (await root.exists()) await root.delete(recursive: true);
    });
  }

  Future<DownloadTaskRecord> enqueue({
    String slug = 'bgm:12',
    String? url,
    AudioTrack audio = AudioTrack.sub,
  }) => manager.enqueueEpisode(
    animeSlug: slug,
    infoUrl: 'https://bgm.tv/subject/12',
    enTitle: testName,
    jpTitle: '',
    posterUrl: '',
    episode: EpisodeItem(
      number: 1,
      title: 'EP 1',
      watchUrl: url ?? bangumiWatchUrl(12, 100, 1),
      hasDub: true,
    ),
    audio: audio,
  );

  Future<DownloadTaskRecord> finish(DownloadTaskRecord task) async {
    for (int i = 0; i < 500; i++) {
      final row = store
          .loadDownloads()
          .where((r) => r.id == task.id)
          .firstOrNull;
      if (row != null && !row.isActive) return row;
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    throw TimeoutException('Task did not finish');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test(
    'Media headers stay readable after dropping unrelated credentials',
    () async {
      final lab = _Lab();
      await lab.open(reply: (_, _) => ResponseBody.fromString('ok', 200));
      final client = lab.subscriptions.mediaClient(CancelToken());
      addTearDown(() => client.close(force: true));
      await client.get<String>(
        'https://edge.example/hls/segment.ts',
        options: Options(
          headers: {
            'Authorization': 'other credential',
            'Cookie': 'other cookie',
            'User-Agent': 'Shiori fixture',
            'Referer': 'https://a.example/',
            'Accept-Language': 'invalid\nvalue',
            'Accept': ['invalid type'],
          },
        ),
      );
      final headers = lab.subscriptions.requests.single.headers;
      expect(headers['authorization'], isNull);
      expect(headers['cookie'], isNull);
      expect(headers['accept-language'], isNull);
      expect(headers['accept'], isNull);
      expect(headers['user-agent'], 'Shiori fixture');
      expect(headers['referer'], 'https://a.example/');
    },
  );

  // Opt-in decoder integration. All fixtures are generated locally and
  // network protocols are disabled during verification.
  if (const bool.fromEnvironment('SHIORI_HLS_FFMPEG')) {
    for (final format in ['mpegts', 'fmp4', 'encrypted-mpegts', 'png-mpegts']) {
      test(
        'offline H.264 $format decodes every generated frame unchanged',
        () async {
          final lab = _Lab();
          final origin = await Directory.fromUri(
            lab.root.uri.resolve('generated/'),
          ).create();
          const name = 'master.m3u8';
          final encrypted = format == 'encrypted-mpegts';
          if (encrypted) {
            await File.fromUri(
              origin.uri.resolve('fixture.key'),
            ).writeAsBytes(List.generate(16, (index) => index));
            await File.fromUri(
              origin.uri.resolve('keyinfo'),
            ).writeAsString('fixture.key\nfixture.key\n');
          }
          final made = await Process.run('ffmpeg', [
            '-loglevel',
            'error',
            '-f',
            'lavfi',
            '-i',
            'testsrc2=size=320x180:rate=24',
            '-t',
            '3',
            '-an',
            '-c:v',
            'libx264',
            '-threads',
            '1',
            '-preset',
            'ultrafast',
            '-g',
            '24',
            '-sc_threshold',
            '0',
            '-pix_fmt',
            'yuv420p',
            '-f',
            'hls',
            '-hls_time',
            '1',
            '-hls_playlist_type',
            'vod',
            '-hls_segment_type',
            format == 'fmp4' ? 'fmp4' : 'mpegts',
            if (encrypted) ...['-hls_key_info_file', 'keyinfo'],
            name,
          ], workingDirectory: origin.path);
          expect(made.exitCode, 0, reason: made.stderr.toString());
          Future<String> decode(String path) async {
            final result = await Process.run('ffmpeg', [
              '-loglevel',
              'error',
              '-protocol_whitelist',
              encrypted ? 'file,crypto' : 'file',
              if (encrypted) ...['-allowed_extensions', 'key,bin,ts,m3u8'],
              '-threads',
              '1',
              '-i',
              path,
              '-map',
              '0:v:0',
              '-f',
              'framecrc',
              '-',
            ]);
            expect(result.exitCode, 0, reason: result.stderr.toString());
            final frames = result.stdout
                .toString()
                .split('\n')
                .where((l) => l.startsWith('0,'))
                .toList();
            expect(frames, hasLength(72));
            return frames.join('\n');
          }

          await lab.open(
            reply: (uri, _) async {
              final part = File.fromUri(
                origin.uri.resolve(uri.pathSegments.last),
              );
              if (format == 'png-mpegts' && part.path.endsWith('.ts')) {
                final prefix = Uint8List(4096)
                  ..setAll(0, const [0x89, 0x50, 0x4e, 0x47, 13, 10, 26, 10]);
                return ResponseBody(
                  Stream.fromIterable([prefix, await part.readAsBytes()]),
                  200,
                );
              }
              return ResponseBody.fromBytes(await part.readAsBytes(), 200);
            },
          );
          final expected = await decode(
            File.fromUri(origin.uri.resolve(name)).path,
          );
          final done = await lab.finish(await lab.enqueue());
          expect(done.status, DownloadStatus.completed);
          expect(done.totalSegments, 3);
          await lab.sources.remove(lab.sources.entries.single.id);
          await origin.delete(recursive: true);
          expect(await decode(done.localPlaylistPath), expected);
        },
      );
    }
  }

  test(
    'resolve a real source rule, stream nested relative HLS files and reopen with all sites disabled',
    () async {
      final lab = _Lab();
      await lab.open();
      final done = await lab.finish(await lab.enqueue());
      expect(done.status, DownloadStatus.completed);
      expect(done.totalSegments, 2);
      expect(done.downloadedSegments, 2);
      expect(lab.legacy.lookups, 0);
      expect(lab.legacy.tracks, 0);
      expect(lab.legacyAdapter.requests, isEmpty);
      expect(lab.site.requests.map((r) => r.uri.path), [
        '/search',
        '/detail/10',
        '/ep/1',
        '/captions/zh.vtt',
      ]);
      expect(
        lab.subscriptions.requests.map((r) => r.uri.path),
        unorderedEquals([
          '/hls/master.m3u8',
          '/hls/high/index.m3u8',
          '/hls/init.mp4',
          '/hls/segments/01.m4s',
          '/hls/high/02.m4s',
        ]),
      );
      for (final req in lab.subscriptions.requests) {
        expect(req.uri.host, 'edge.example');
        expect(req.headers['user-agent'], 'Shiori fixture');
        expect(req.headers['referer'], 'https://a.example/');
        expect(req.headers.containsKey('authorization'), isFalse);
        expect(req.followRedirects, isFalse);
      }
      final index = File(done.localPlaylistPath);
      final actualBytes = index.parent.listSync().whereType<File>().fold<int>(
        0,
        (sum, f) => sum + f.lengthSync(),
      );
      expect(done.bytesDownloaded, actualBytes);
      expect(lab.manager.totalCachedBytes, actualBytes);
      final body = await index.readAsString();
      expect(body, contains('URI="map_0.mp4"'));
      expect(body, contains('seg_00000.m4s'));
      expect(body, contains('seg_00001.m4s'));
      expect(body, isNot(contains('fake-secret')));
      expect(body, isNot(contains('https://')));
      expect(
        DownloadTaskRecord.encodeList([done]),
        isNot(contains('fake-secret')),
      );
      expect(await File(done.subtitles.single.localPath).readAsString(), _vtt);
      for (final e in {
        'map_0.mp4': 'init',
        'seg_00000.m4s': 'one',
        'seg_00001.m4s': 'two',
      }.entries) {
        expect(
          await File.fromUri(index.uri.resolve(e.key)).readAsString(),
          e.value,
        );
      }

      await lab.sources.remove(lab.sources.entries.single.id);
      final offline = HlsDownloadManager(
        resolver: lab.legacy,
        store: lab.store,
        rootDirProvider: () async => lab.root,
      );
      addTearDown(offline.dispose);
      await offline.loadPersisted();
      final restored = offline.completedTaskFor(
        slug: 'bgm:12',
        episodeNumber: 1,
        audio: AudioTrack.sub,
      );
      expect(restored?.localPlaylistPath, index.path);
      expect(restored?.fromSubscription, isTrue);
      expect(offline.cachedEpisodesFor('bgm:12', AudioTrack.sub), {1});
      expect(lab.legacy.lookups, 0);
      await offline.deleteTask(done.id);
      expect(index.existsSync(), isFalse);
    },
  );

  test(
    'a new Bangumi chapter ID cannot borrow the previous chapter’s files',
    () async {
      final lab = _Lab();
      await lab.open();
      final old = await lab.finish(await lab.enqueue());
      expect(old.isCompleted, isTrue);
      const slug = 'bgm:12', audio = AudioTrack.sub;
      final different = bangumiWatchUrl(12, 200, 1);
      expect(lab.manager.taskFor(slug, 1, audio, watchUrl: different), isNull);
      expect(
        lab.manager.isEpisodeCached(slug, 1, audio, watchUrl: different),
        isFalse,
      );
      expect(
        lab.manager.completedTaskFor(
          slug: slug,
          episodeNumber: 1,
          audio: audio,
          watchUrl: different,
        ),
        isNull,
      );
      expect(
        lab.manager.completedTaskFor(
          slug: 'bgm:99',
          episodeNumber: 0,
          audio: audio,
          watchUrl: old.watchUrl,
        ),
        isNull,
      );
      expect(
        lab.manager.isEpisodeCached(
          slug,
          1,
          audio,
          watchUrl: bangumiWatchUrl(12, 0, 1),
        ),
        isTrue,
      );
      final fresh = await lab.finish(await lab.enqueue(url: different));
      expect(fresh.watchUrl, different);
      expect(fresh.isCompleted, isTrue);
      expect(
        lab.manager.isEpisodeCached(slug, 1, audio, watchUrl: old.watchUrl),
        isFalse,
      );
    },
  );

  test(
    'replacing an active chapter cancels only the obsolete request',
    () async {
      final lab = _Lab();
      await lab.open();
      final started = Completer<CancelToken>();
      lab.site.reply = (req, token) async {
        started.complete(token);
        await token.whenCancel;
        throw const SourceFailure(SourceIssue.cancelled);
      };
      await lab.enqueue();
      final obsolete = await started.future.timeout(const Duration(seconds: 5));
      await lab.enqueue();
      expect(obsolete.isCancelled, isFalse);
      lab.site.reply = _siteReply;
      final updated = bangumiWatchUrl(12, 200, 1);
      final current = await lab.enqueue(url: updated);
      expect(current.watchUrl, updated);
      final done = await lab.finish(current);
      expect(obsolete.isCancelled, isTrue);
      expect(done.isCompleted, isTrue);
      expect(done.watchUrl, updated);
      expect(lab.manager.completedCount, 1);
    },
  );

  test(
    'wrong legacy episode cannot become a Dub cache or displace a matching Sub fallback',
    () async {
      final lab = _Lab();
      await lab.open();
      lab.legacy
        ..serve = true
        ..episode = 2;
      const url = 'https://legacy.example/watch/1';
      final dub = await lab.finish(
        await lab.enqueue(slug: 'english', url: url, audio: AudioTrack.dub),
      );
      expect(dub.status, DownloadStatus.failed);
      expect(lab.site.requests, isEmpty);
      final sub = await lab.finish(
        await lab.enqueue(slug: 'english', url: url),
      );
      expect(sub.isCompleted, isTrue);
      expect(sub.fromSubscription, isTrue);
      expect(lab.legacyAdapter.requests, isEmpty);
    },
  );

  test(
    'download and restored retry use the same season aliases as playback',
    () async {
      final lab = _Lab();
      await lab.open();
      var listed = '星路';
      lab.site.reply = (request, cancel) => request.uri.path == '/search'
          ? searchHtml(title: listed)
          : _siteReply(request, cancel);
      const detail = AnimeDetail(
        slug: 'bgm:12',
        infoUrl: 'https://bgm.tv/subject/12',
        enTitle: '星路',
        jpTitle: '星の路',
        altTitle: 'Star Road Season 2',
        posterUrl: '',
      );
      final first = await lab.manager.enqueueEpisode(
        animeSlug: detail.slug,
        infoUrl: detail.infoUrl,
        enTitle: detail.enTitle,
        jpTitle: detail.jpTitle,
        sourceAliases: sourceTitles(detail),
        posterUrl: detail.posterUrl,
        episode: EpisodeItem(
          number: 1,
          title: 'EP 1',
          watchUrl: bangumiWatchUrl(12, 100, 1),
        ),
        audio: AudioTrack.sub,
      );
      final failed = await lab.finish(first);
      expect(failed.status, DownloadStatus.failed);
      expect(failed.sourceAliases, sourceTitles(detail));
      expect(lab.subscriptions.requests, isEmpty);
      expect(lab.site.requests.map((r) => r.uri.path), everyElement('/search'));

      listed = detail.altTitle;
      await lab.manager.loadPersisted();
      await lab.manager.retryTask(first.id);
      final done = await lab.finish(first);
      expect(done.status, DownloadStatus.completed);
      expect(done.sourceAliases, sourceTitles(detail));
      expect(done.fromSubscription, isTrue);
    },
  );

  for (final length in [15, 16, 17]) {
    test(
      'offline HLS validates a $length byte media key before starting segments',
      () async {
        final lab = _Lab();
        const playlist =
            '#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI="media.key"\n'
            '#EXTINF:4,\npart.ts\n#EXT-X-ENDLIST\n';
        await lab.open(
          reply: (uri, _) => switch (uri.path) {
            '/hls/master.m3u8' => ResponseBody.fromString(playlist, 200),
            '/hls/media.key' => ResponseBody.fromBytes(Uint8List(length), 200),
            '/hls/part.ts' => ResponseBody.fromBytes(Uint8List(32), 200),
            _ => ResponseBody.fromString('', 404),
          },
        );
        final row = await lab.finish(await lab.enqueue());
        expect(row.isCompleted, length == 16);
        expect(lab.subscriptions.requests.map((r) => r.uri.path), [
          '/hls/master.m3u8',
          '/hls/media.key',
          if (length == 16) '/hls/part.ts',
        ]);
        if (length == 16) {
          final index = File(row.localPlaylistPath);
          expect(await index.readAsString(), contains('URI="key_0.bin"'));
          expect(
            await File.fromUri(index.uri.resolve('key_0.bin')).length(),
            16,
          );
        }
      },
    );
  }

  test(
    'private URLs, mixed DNS, unsupported tags, redirects and live media fail before writing segments',
    () async {
      for (final sample in [
        _single('https://127.0.0.1/secret.ts'),
        _single('https://internal.example/secret.ts'),
        _single('file:///local/home.ts'),
        _single('http://edge.example/unsafe.ts'),
        _single('ok.ts').replaceFirst('#EXT-X-ENDLIST', ''),
        _single('ok.ts').replaceFirst('#EXTINF:4,', '#EXTINF:bad,'),
        _single('ok.ts').replaceFirst(
          '#EXTINF:4,',
          '#EXT-X-KEY:METHOD=AES-128,KEYFORMAT="vendor",URI="drm.key"\n#EXTINF:4,',
        ),
        _single(
          'ok.ts',
        ).replaceFirst('#EXTINF:4,', '#EXTINF:4,\n#EXT-X-BYTERANGE:128'),
        _single(
          'ok.ts',
        ).replaceFirst('#EXTINF:4,', '#EXT-X-PART:URI="evil.ts"\n#EXTINF:4,'),
        _single('ok.ts').replaceFirst(
          '#EXTINF:4,',
          '#EXT-X-MAP:URI="https://internal.example/m.mp4"\n#EXTINF:4,',
        ),
        '#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1\nhttps://internal.example/variant',
        '#EXTM3U\n#EXT-X-MEDIA:TYPE=AUDIO,URI="audio.m3u8"\n#EXT-X-STREAM-INF:BANDWIDTH=1\nvideo.m3u8',
        '<html>challenge</html>',
        'redirect',
        'large',
      ]) {
        SharedPreferences.setMockInitialValues({});
        final lab = _Lab();
        await lab.open(
          reply: (_, _) => switch (sample) {
            'redirect' => ResponseBody.fromString(
              '',
              302,
              headers: {
                'location': ['https://internal.example/vod'],
              },
            ),
            'large' => ResponseBody.fromBytes(
              Uint8List(PublicSourceReader.maxBytes + 1),
              200,
            ),
            _ => ResponseBody.fromString(sample, 200),
          },
        );
        final done = await lab.finish(await lab.enqueue());
        expect(done.status, DownloadStatus.failed, reason: sample);
        expect(done.errorMessage, isNot(contains('fake-secret')));
        expect(lab.subscriptions.requests, hasLength(1), reason: sample);
        expect(lab.root.listSync(), isEmpty, reason: sample);
        expect(lab.legacyAdapter.requests, isEmpty);
      }
    },
  );

  test(
    'same-site redirects are rechecked and relative links use the final directory',
    () async {
      final lab = _Lab();
      ResponseBody hop(String location) => ResponseBody.fromString(
        '',
        302,
        headers: {
          'location': [location],
        },
      );
      await lab.open(
        reply: (uri, _) => switch (uri.path) {
          '/hls/master.m3u8' => hop('../library/index.m3u8'),
          '/library/index.m3u8' => ResponseBody.fromString(
            _single('part.ts'),
            200,
          ),
          '/library/part.ts' => hop('/actual/file.ts?sig=fake-secret'),
          '/actual/file.ts' => ResponseBody.fromString('media', 200),
          _ => ResponseBody.fromString('', 404),
        },
      );
      final done = await lab.finish(await lab.enqueue());
      expect(done.status, DownloadStatus.completed);
      expect(lab.subscriptions.requests.map((r) => r.uri.path), [
        '/hls/master.m3u8',
        '/library/index.m3u8',
        '/library/part.ts',
        '/actual/file.ts',
      ]);
      final file = File.fromUri(
        File(done.localPlaylistPath).uri.resolve('seg_00000.ts'),
      );
      expect(await file.readAsString(), 'media');
    },
  );

  test(
    'unavailable first segment tries another channel and never stores that URL',
    () async {
      final lab = _Lab();
      await lab.open(
        reply: (uri, cancel) {
          if (uri.path == '/bad.m3u8') {
            return ResponseBody.fromString(_single('/bad.ts'), 200);
          }
          if (uri.path == '/bad.ts') {
            return ResponseBody.fromString('<html>Denied</html>', 403);
          }
          return _reply(uri, cancel);
        },
      );
      lab.site.reply = (req, token) => switch (req.uri.path) {
        '/detail/10' =>
          roadHtml(
                id: 'x',
                name: 'Unavailable',
                contents: '<a href="/bad">1</a>',
              ) +
              roadHtml(),
        '/bad' => '<video src="https://edge.example/bad.m3u8"></video>',
        _ => _siteReply(req, token),
      };
      final done = await lab.finish(await lab.enqueue());
      expect(done.status, DownloadStatus.completed);
      expect(lab.subscriptions.clients, hasLength(2));
      expect(
        lab.subscriptions.requests.where((r) => r.uri.path == '/bad.ts'),
        hasLength(1),
      );
      expect(
        await File(done.localPlaylistPath).readAsString(),
        isNot(contains('bad')),
      );
    },
  );

  test(
    'cancel a pending source search without blocking the next download',
    () async {
      final lab = _Lab();
      await lab.open();
      final pending = Completer<void>();
      lab.site.reply = (req, token) async {
        pending.complete();
        await token.whenCancel;
        throw const SourceFailure(SourceIssue.cancelled);
      };
      final row = await lab.enqueue();
      await pending.future;
      await lab.manager.cancelTask(row.id);
      expect((await lab.finish(row)).status, DownloadStatus.canceled);
      lab.legacy.serve = true;
      final next = await lab.enqueue(
        slug: 'english',
        url: 'https://legacy.example/watch',
      );
      expect((await lab.finish(next)).status, DownloadStatus.completed);
      expect(lab.site.tokens.single.isCancelled, isTrue);
      expect(lab.subscriptions.requests, isEmpty);
    },
  );

  for (final revoke in [true, false]) {
    test(
      revoke
          ? 'revoking a source interrupts its transfer'
          : 'cancelling an active segment prevents late writes',
      () async {
        final lab = _Lab();
        final started = Completer<void>(), aborted = Completer<void>();
        await lab.open(
          reply: (uri, cancel) async {
            if (uri.path.endsWith('m3u8')) {
              return ResponseBody.fromString(_single('segment.ts'), 200);
            }
            started.complete();
            await cancel!;
            aborted.complete();
            throw const SourceFailure(SourceIssue.cancelled);
          },
        );
        final row = await lab.enqueue();
        await started.future.timeout(const Duration(seconds: 5));
        if (revoke) {
          await lab.sources.setEnabled(lab.sources.entries.single.id, false);
        } else {
          await lab.manager.cancelTask(row.id);
        }
        await aborted.future.timeout(const Duration(seconds: 5));
        final done = await lab.finish(row);
        expect(
          done.status,
          revoke ? DownloadStatus.failed : DownloadStatus.canceled,
        );
        expect(lab.manager.completedCount, 0);
        await lab.manager.deleteTask(row.id);
        expect(lab.root.listSync(), isEmpty);
      },
    );
  }

  test(
    'invalid Bangumi IDs or mismatched episode links never reach a site or the English resolver',
    () async {
      final lab = _Lab();
      await lab.open();
      for (final link in [
        bangumiWatchUrl(10, 123, 1),
        bangumiWatchUrl(12, 123, 2),
        'shiori://bangumi/invalid',
        'https://legacy.example/foreign',
      ]) {
        final task = await lab.finish(await lab.enqueue(url: link));
        expect(task.status, DownloadStatus.failed);
      }
      expect(
        (await lab.finish(await lab.enqueue(slug: 'english'))).status,
        DownloadStatus.failed,
      );
      expect(
        (await lab.finish(await lab.enqueue(audio: AudioTrack.dub))).status,
        DownloadStatus.failed,
      );
      expect(lab.site.requests, isEmpty);
      expect(lab.legacy.lookups, 0);
      expect(lab.subscriptions.requests, isEmpty);
    },
  );

  test(
    'English dubbed content stays on the legacy path, and colliding slugs do not share files',
    () async {
      final lab = _Lab();
      await lab.open();
      const url = 'https://legacy.example/watch';
      expect(
        (await lab.finish(
          await lab.enqueue(slug: 'dub', url: url, audio: AudioTrack.dub),
        )).status,
        DownloadStatus.failed,
      );
      expect(lab.site.requests, isEmpty);
      lab.legacy.serve = true;
      final english = await lab.finish(
        await lab.enqueue(slug: 'bgm_12', url: url),
      );
      expect(english.status, DownloadStatus.completed);
      expect(english.fromSubscription, isFalse);
      expect(lab.site.requests, isEmpty);
      final mainland = await lab.finish(await lab.enqueue());
      expect(mainland.status, DownloadStatus.completed);
      expect(english.localDirPath, isNot(mainland.localDirPath));
      expect(
        await File.fromUri(
          File(english.localPlaylistPath).uri.resolve('seg_00000.ts'),
        ).readAsString(),
        'english',
      );
      await lab.manager.deleteTask(mainland.id);
      expect(File(english.localPlaylistPath).existsSync(), isTrue);
      lab.legacy.serve = false;
      final fallback = await lab.finish(
        await lab.enqueue(slug: 'another', url: '$url?ep=1'),
      );
      expect(fallback.status, DownloadStatus.completed);
      expect(fallback.fromSubscription, isTrue);
    },
  );

  test(
    'cache strips a fragmented image prefix exactly once on clear segments',
    () async {
      final lab = _Lab();
      final padding = Uint8List(4096)
        ..setAll(0, const [0x89, 0x50, 0x4e, 0x47, 13, 10, 26, 10]);
      final payload = Uint8List(188 * 4096);
      for (var i = 0; i < payload.length; i += 188) {
        payload[i] = 0x47;
      }
      await lab.open(
        reply: (uri, _) {
          if (uri.path.endsWith('.m3u8')) {
            return ResponseBody.fromString(_single('part.png'), 200);
          }
          return ResponseBody(
            Stream.fromIterable([
              padding.sublist(0, 5),
              padding.sublist(5),
              payload.sublist(0, 189),
              payload.sublist(189, 6212),
              payload.sublist(6212),
            ]),
            200,
            headers: {
              'content-type': ['image/png'],
            },
          );
        },
      );
      final done = await lab.finish(await lab.enqueue());
      expect(done.status, DownloadStatus.completed);
      final index = File(done.localPlaylistPath);
      final segment = File.fromUri(index.uri.resolve('seg_00000.ts'));
      expect(await segment.length(), payload.length);
      expect(await segment.readAsBytes(), payload);
      expect(
        done.bytesDownloaded,
        index.parent.listSync().whereType<File>().fold<int>(
          0,
          (sum, f) => sum + f.lengthSync(),
        ),
      );
    },
  );

  test(
    'AES segments are opaque, METHOD=NONE restores clear segment checks',
    () async {
      final lab = _Lab();
      final data = Uint8List(1024)
        ..setAll(0, const [0x89, 0x50, 0x4e, 0x47, 13, 10, 26, 10])
        ..[16] = 0x47
        ..[204] = 0x47
        ..[392] = 0x47;
      const playlist =
          '#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI="media.key"\n'
          '#EXTINF:4,\nopaque.ts\n#EXT-X-KEY:METHOD=NONE\n'
          '#EXTINF:4,\nplain.ts\n#EXT-X-ENDLIST\n';
      await lab.open(
        reply: (uri, _) => switch (uri.path) {
          '/hls/master.m3u8' => ResponseBody.fromString(playlist, 200),
          '/hls/media.key' => ResponseBody.fromBytes(Uint8List(16), 200),
          _ => ResponseBody.fromBytes(data, 200),
        },
      );
      final row = await lab.finish(await lab.enqueue());
      expect(row.status, DownloadStatus.completed);
      final index = File(row.localPlaylistPath);
      expect(
        await File.fromUri(index.uri.resolve('seg_00000.ts')).readAsBytes(),
        data,
      );
      expect(
        await File.fromUri(index.uri.resolve('seg_00001.ts')).readAsBytes(),
        data.sublist(16),
      );
    },
  );

  test(
    'a CDN fallback image does not become a completed offline episode',
    () async {
      final lab = _Lab();
      await lab.open(
        reply: (uri, _) => uri.path.endsWith('.m3u8')
            ? ResponseBody.fromString(_single('gone.ts'), 200)
            : ResponseBody.fromBytes(
                Uint8List(700)
                  ..setAll(0, const [0x89, 0x50, 0x4e, 0x47, 13, 10, 26, 10]),
                200,
              ),
      );
      final done = await lab.finish(await lab.enqueue());
      expect(done.status, DownloadStatus.failed);
      expect(lab.manager.completedCount, 0);
      expect(
        lab.root
            .listSync(recursive: true)
            .where((f) => f.path.endsWith('index.m3u8')),
        isEmpty,
      );
    },
  );

  test(
    'cancelling the split prefix releases the writer before retry',
    () async {
      final lab = _Lab();
      final started = Completer<void>(), stopped = Completer<void>();
      final stream = StreamController<Uint8List>(
        onListen: () => started.complete(),
        onCancel: () => stopped.complete(),
      );
      addTearDown(stream.close);
      var attempts = 0;
      await lab.open(
        reply: (uri, _) {
          if (uri.path.endsWith('.m3u8')) {
            return ResponseBody.fromString(_single('part.ts'), 200);
          }
          if (attempts++ > 0) return ResponseBody.fromString('retry', 200);
          stream.add(
            Uint8List(512)
              ..setAll(0, const [0x89, 0x50, 0x4e, 0x47, 13, 10, 26, 10]),
          );
          return ResponseBody(stream.stream, 200);
        },
      );
      final row = await lab.enqueue();
      await started.future.timeout(const Duration(seconds: 5));
      await lab.manager.cancelTask(row.id);
      await stopped.future.timeout(const Duration(seconds: 5));
      expect((await lab.finish(row)).status, DownloadStatus.canceled);
      await lab.manager.retryTask(row.id);
      final retry = await lab.finish(row);
      expect(retry.status, DownloadStatus.completed);
      final index = File(retry.localPlaylistPath);
      expect(
        await File.fromUri(index.uri.resolve('seg_00000.ts')).readAsString(),
        'retry',
      );
    },
  );

  test(
    'a cross-site media redirect drops headers but preserves the final URL',
    () async {
      final lab = _Lab();
      ResponseBody redirect(String location) => ResponseBody.fromString(
        '',
        302,
        headers: {
          'location': [location],
        },
      );
      await lab.open(
        reply: (uri, _) => switch (uri.path) {
          '/hls/master.m3u8' => redirect(
            'https://mirror.example/latest/movie.m3u8',
          ),
          '/latest/movie.m3u8' => ResponseBody.fromString(
            _single('media.ts'),
            200,
          ),
          '/latest/media.ts' => redirect('https://media.example/last.ts'),
          '/last.ts' => ResponseBody.fromString('media', 200),
          _ => ResponseBody.fromString('', 404),
        },
      );
      final done = await lab.finish(await lab.enqueue());
      expect(done.status, DownloadStatus.completed);
      final requests = lab.subscriptions.requests;
      expect(requests.map((req) => req.uri.path), [
        '/hls/master.m3u8',
        '/latest/movie.m3u8',
        '/latest/media.ts',
        '/last.ts',
      ]);
      expect(requests.first.headers['referer'], 'https://a.example/');
      for (final r in requests.skip(1)) {
        expect(r.headers.containsKey('referer'), isFalse, reason: r.uri.path);
        expect(r.headers.containsKey('origin'), isFalse, reason: r.uri.path);
        expect(r.headers['user-agent'], 'Shiori fixture');
      }
    },
  );
}
