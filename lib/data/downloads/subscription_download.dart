import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';

import 'package:shiori/data/bangumi_bridge.dart';
import 'package:shiori/data/downloads/download_models.dart';
import 'package:shiori/data/sources/source_http.dart';
import 'package:shiori/data/sources/source_library.dart';
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/services/player/subscribed_playlist.dart';
import 'package:shiori/services/watch_network.dart';

/// Independent of the viewing session. Retry searches for this episode again
/// instead of storing expiring media URLs or consulting playback failures.
class SubscriptionDownload {
  SubscriptionDownload(this.library, this.network, {PublicSourceReader? reader})
    : _reader = reader ?? PublicSourceReader();

  final SourceLibrary library;
  final WatchNetwork network;
  final PublicSourceReader _reader;

  /// The legacy resolver follows redirects to CDNs outside 9anime.ms.
  Dio legacyMediaClient(BaseOptions options) {
    return Dio(options)
      ..httpClientAdapter = IOHttpClientAdapter(
        createHttpClient: () {
          return HttpClient()
            ..findProxy = (url) {
              if (network.playbackProxy != null && url.isScheme('https')) {
                return 'PROXY ${network.address}';
              }
              return network.findProxyFromEnvironment(url, null);
            };
        },
      );
  }

  bool supports(DownloadTaskRecord task) {
    if (task.audio != AudioTrack.sub || library.enabledCount == 0) return false;
    if (!isMainlandTask(task)) return true;
    final parsed = bangumiWatch(task.watchUrl);
    return parsed != null &&
        bangumiIdFromSlug(task.animeSlug) == parsed.subject &&
        parsed.number == task.episodeNumber;
  }

  /// Keep malformed internal links away from both network resolvers.
  static bool isMainlandTask(DownloadTaskRecord task) =>
      task.animeSlug.startsWith('bgm:') ||
      Uri.tryParse(task.watchUrl)?.isScheme('shiori') == true;

  Stream<(HlsStreamSource, String)> candidates(
    DownloadTaskRecord task,
    CancelToken token,
  ) async* {
    if (!supports(task)) return;
    final revision = library.revision;
    // An alias may be the only season marker. Dropping it on retry can turn a
    // rejected first-season search result into an automatic match.
    final titles = task.sourceAliases.isNotEmpty
        ? task.sourceAliases
        : [task.enTitle, task.jpTitle];
    final attempted = <(String, String?, String?)>{};
    final clock = Stopwatch()..start();
    await for (final batch
        in library
            .search(titles, subjectKey: task.animeSlug, cancelToken: token)
            .timeout(
              const Duration(seconds: 24),
              onTimeout: (sink) => sink.close(),
            )) {
      if (token.isCancelled ||
          revision != library.revision ||
          batch.failure?.issue == SourceIssue.offline) {
        return;
      }
      // One batch belongs to one site. An ID on another site is unrelated.
      final refused = <String>{};
      for (final road in batch.roads) {
        if (token.isCancelled ||
            clock.elapsed.inSeconds >= 45 ||
            revision != library.revision) {
          return;
        }
        final lookup = road.episodes[task.episodeNumber];
        if (lookup == null ||
            refused.contains(lookup) ||
            !library.isEnabled(road.sourceId)) {
          continue;
        }
        try {
          final media = await library.resolve(
            road,
            task.episodeNumber,
            cancelToken: token,
            hlsOnly: true,
          );
          if (!token.isCancelled &&
              revision == library.revision &&
              attempted.add((
                media.m3u8Url,
                media.headers['Referer'],
                media.headers['User-Agent'],
              ))) {
            yield (media, road.sourceId);
          }
        } on EpisodeLookupRefused {
          refused.add(lookup);
        } on SourceFailure catch (e) {
          if (e.issue == SourceIssue.offline ||
              e.issue == SourceIssue.cancelled) {
            return;
          }
        }
      }
    }
  }

  /// Reject a bad playlist before creating files or starting workers, so
  /// other approved sites can still provide this episode.
  Future<void> checkFiles(Iterable<String> urls, CancelToken token) async {
    final origins = <String, Uri>{};
    for (final raw in urls) {
      final uri = publicSourceUri(raw);
      origins[uri.host] = uri;
      if (origins.length > 32) throw const SourceFailure(SourceIssue.blocked);
    }
    for (int i = 0; i < origins.length; i += 4) {
      if (token.isCancelled) throw const SourceFailure(SourceIssue.cancelled);
      await Future.wait(
        origins.values
            .skip(i)
            .take(4)
            .map((uri) => _reader.checkMedia(uri, token)),
      );
    }
  }

  /// Each transfer has its own credential-free connection pool. Redirects
  /// cannot turn a user-supplied playlist into LAN requests.
  Dio mediaClient(CancelToken token) {
    final checked = <String, Future<void>>{};
    final dio =
        Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 10),
              receiveTimeout: const Duration(seconds: 20),
              followRedirects: false,
              maxRedirects: 0,
              receiveDataWhenStatusError: false,
              validateStatus: (code) => code == 200,
            ),
          )
          ..httpClientAdapter = IOHttpClientAdapter(
            createHttpClient: _reader.createHttpClient,
          );
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (o, h) async {
          try {
            final uri = publicSourceUri(o.uri.toString());
            final headers = <String, String>{};
            for (final MapEntry(:key, :value) in o.headers.entries) {
              final name = key.toLowerCase();
              if (!sourceHeaderNames.contains(name) ||
                  value is! String ||
                  !validSourceHeader(value)) {
                continue;
              }
              if (name == 'origin' || name == 'referer') publicSourceUri(value);
              headers[key] = value;
            }
            // Don't remove keys in place from Dio's custom map on Dart 3.13.
            if (headers.length != o.headers.length) o.headers = headers;
            o.followRedirects = false;
            o.maxRedirects = 0;
            if (checked.length >= 32 && !checked.containsKey(uri.host)) {
              throw const SourceFailure(SourceIssue.blocked);
            }
            await (checked[uri.host] ??= _reader.checkMedia(uri, token));
            if (token.isCancelled) {
              throw const SourceFailure(SourceIssue.cancelled);
            }
            h.next(o);
          } catch (error) {
            h.reject(
              DioException(requestOptions: o, error: sourceFailure(error)),
            );
          }
        },
      ),
    );
    return dio;
  }

  /// Re-check the destination on each hop. Pass the reduced header set
  /// to child playlists and segments too, even if redirects switch back.
  static Future<({Uri uri, ResponseBody body, Map<String, String> headers})>
  _open(
    Dio client,
    String url,
    Map<String, String> headers,
    CancelToken token, {
    bool allowCrossOrigin = true,
  }) async {
    var uri = publicSourceUri(url);
    final visited = <Uri>{};
    while (visited.length < 4 && visited.add(uri)) {
      try {
        final response = await client.get<ResponseBody>(
          uri.toString(),
          cancelToken: token,
          options: Options(headers: headers, responseType: ResponseType.stream),
        );
        final body = response.data!;
        final type =
            response.headers.value('content-type')?.toLowerCase() ?? '';
        if (type.contains('text/html') || type.contains('application/json')) {
          await body.stream.listen(null).cancel();
          throw const SourceFailure(SourceIssue.invalid);
        }
        return (uri: uri, body: body, headers: headers);
      } on DioException catch (error) {
        final status = error.response?.statusCode;
        if (!const {301, 302, 303, 307, 308}.contains(status)) rethrow;
        final location = error.response?.headers.value('location');
        if (location == null) break;
        final next = publicSourceUri(location, base: uri);
        if (next.origin != uri.origin) {
          if (!allowCrossOrigin) break;
          headers = {
            for (final e in headers.entries)
              if (e.key.toLowerCase() == 'user-agent') e.key: e.value,
          };
        }
        uri = next;
      }
    }
    throw const SourceFailure(SourceIssue.blocked);
  }

  /// A mislabeled playlist or key must not buffer a whole movie.
  static Future<Uint8List> _readBounded(
    ResponseBody body,
    CancelToken token,
    int limit,
  ) async {
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in body.stream) {
      if (token.isCancelled) throw const SourceFailure(SourceIssue.cancelled);
      if (bytes.length + chunk.length > limit) {
        throw const SourceFailure(SourceIssue.invalid);
      }
      bytes.add(chunk);
    }
    return bytes.takeBytes();
  }

  /// Stream each approved segment once. A .ts may contain an entire movie.
  /// Never load it back into memory or rewrite ciphertext.
  static Future<int> mediaFile(
    Dio client,
    String url,
    String savePath,
    Map<String, String> headers,
    CancelToken token, {
    required bool inspectTs,
  }) async {
    final response = await _open(client, url, headers, token);
    final cursor = StreamIterator<List<int>>(response.body.stream);
    try {
      final probe = await readMediaPrefix(cursor, inspectTs: inspectTs);
      if (probe.bytes.isEmpty) throw const SourceFailure(SourceIssue.invalid);
      final file = await File(savePath).open(mode: FileMode.write);
      try {
        int size = 0;
        List<int> chunk = probe.bytes;
        while (true) {
          if (token.isCancelled) {
            throw const SourceFailure(SourceIssue.cancelled);
          }
          await file.writeFrom(chunk);
          size += chunk.length;
          if (!await cursor.moveNext()) break;
          chunk = cursor.current;
        }
        return size;
      } finally {
        await file.close();
      }
    } finally {
      await cursor.cancel();
    }
  }

  static Future<Uint8List> mediaKey(
    Dio client,
    String url,
    Map<String, String> headers,
    CancelToken token,
  ) async {
    final response = await _open(
      client,
      url,
      headers,
      token,
      allowCrossOrigin: false,
    );
    final data = await _readBounded(response.body, token, 16);
    if (data.length != 16) throw const SourceFailure(SourceIssue.invalid);
    return data;
  }

  static Future<({Uri uri, String body, Map<String, String> headers})> playlist(
    Dio client,
    String url,
    Map<String, String> headers,
    CancelToken token,
  ) async {
    final res = await _open(client, url, headers, token);
    final data = await _readBounded(
      res.body,
      token,
      PublicSourceReader.maxBytes,
    );
    // Apply exactly the player's HLS grammar (including key formats) before
    // the offline-only checks. No unknown remote directives survive on disk.
    final parsed = rewriteSubscribedPlaylist(
      data,
      res.uri,
      (remote, _, {required encrypted}) => remote.toString(),
    );
    if (parsed.live) throw const SourceFailure(SourceIssue.unsupported);
    final body = utf8.decode(parsed.bytes);
    // A video-only rendition must not silently lose its separate audio or
    // subtitle playlist. Try another approved site instead.
    int lines = 0;
    for (final line in const LineSplitter().convert(body)) {
      if (++lines > 36000 || line.length > 8192) {
        throw const SourceFailure(SourceIssue.invalid);
      }
      if (line.startsWith('#EXT-X-MEDIA:') && line.contains('URI=')) {
        throw const SourceFailure(SourceIssue.unsupported);
      }
    }
    return (uri: res.uri, body: body, headers: res.headers);
  }

  /// Offline playback must never require the network. Reject incomplete live
  /// windows, remote references and tags the cache cannot rewrite faithfully.
  static void checkOffline(String playlist) {
    final uriAttribute = RegExp(r'URI\s*=', caseSensitive: false);
    final segment = RegExp(r'^seg_\d+\.(ts|mp4|m4s)$');
    const unsupported = SourceFailure(SourceIssue.unsupported);
    const invalid = SourceFailure(SourceIssue.invalid);
    bool expectSegment = false, endList = false;
    int count = 0;
    for (final raw in const LineSplitter().convert(playlist)) {
      final line = raw.trim();
      if (line.isEmpty) continue;
      if (line.contains('://') || line.contains(r'{$')) throw unsupported;
      if (line.startsWith('#')) {
        if (line.startsWith('#EXTINF:')) {
          if (expectSegment || endList) throw invalid;
          expectSegment = true;
        }
        if (line == '#EXT-X-ENDLIST') endList = true;
        final hasUri = uriAttribute.hasMatch(line);
        if ((line.startsWith('#EXT-X-MAP:') ||
                line.startsWith('#EXT-X-KEY:') &&
                    !line.contains('METHOD=NONE')) &&
            !hasUri) {
          throw invalid;
        }
        if (hasUri) {
          if (!line.startsWith('#EXT-X-KEY:') &&
              !line.startsWith('#EXT-X-MAP:')) {
            throw unsupported;
          }
          final safe = line.replaceFirst(
            RegExp(r'URI="(?:key_\d+\.bin|map_\d+\.mp4)"'),
            '',
          );
          if (uriAttribute.hasMatch(safe)) throw unsupported;
        }
        if (line.startsWith('#EXT-X-BYTERANGE') ||
            line.contains('BYTERANGE=') ||
            line.startsWith('#EXT-X-STREAM-INF:') ||
            line.startsWith('#EXT-X-I-FRAMES-ONLY') ||
            line.startsWith('#EXT-X-KEY:') &&
                !RegExp(
                  r'(^|[,:])METHOD=(?:NONE|AES-128)(?:,|$)',
                ).hasMatch(line)) {
          throw unsupported;
        }
      } else if (!segment.hasMatch(line) || !expectSegment || endList) {
        throw invalid;
      } else {
        count++;
        expectSegment = false;
      }
    }
    if (!endList || expectSegment || count == 0) throw invalid;
  }

  void dispose() => _reader.close();
}
