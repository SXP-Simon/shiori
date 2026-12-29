import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:shiori/data/sources/source_http.dart';
import 'package:shiori/data/sources/source_models.dart';
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/services/player/subscribed_playlist.dart';
import 'package:shiori/services/player/hls_sections.dart';

typedef GatewayFailure =
    void Function(SourceIssue issue, {required bool startup});
typedef PlaybackLink =
    Future<Uri> Function(
      HlsStreamSource source,
      CancelToken cancel,
      GatewayFailure failure, {
      required bool filterAds,
      required void Function(HlsTimeline) onTimeline,
    });

typedef _Reader = PublicSourceReader Function();
typedef _Start = (String, Map<String, String>, SendPort, _Reader?, bool, bool);
typedef _Target = ({
  Uri uri,
  MediaPart part,
  bool encrypted,
  int depth,
  bool offSite,
});

bool _inspectSegment(_Target target) =>
    target.part == MediaPart.segment && !target.encrypted;

const _blocked = SourceFailure(SourceIssue.blocked);
const _invalid = SourceFailure(SourceIssue.invalid);
const _cancelled = SourceFailure(SourceIssue.cancelled);
const _timeout = SourceFailure(SourceIssue.timeout);
const _unavailable = SourceFailure(SourceIssue.unavailable);

/// libmpv fetches nested manifests, keys and segments on its own. Do not give
/// it a subscription URL or a site's headers. A short-lived worker owns every
/// socket, validates each hop and serves only capabilities it minted itself.
class PlaybackGateway {
  static Future<Uri> open(
    HlsStreamSource source,
    CancelToken cancel,
    GatewayFailure failure, {
    bool filterAds = true,
    void Function(HlsTimeline)? onTimeline,
  }) => _open(source, cancel, failure, null, filterAds, onTimeline);

  /// A fixture can map the approved hosts to a loopback TLS test server.
  @visibleForTesting
  static Future<Uri> openForTesting(
    HlsStreamSource source,
    CancelToken cancel,
    GatewayFailure failure,
    PublicSourceReader Function() reader, {
    bool filterAds = true,
    void Function(HlsTimeline)? onTimeline,
  }) => _open(source, cancel, failure, reader, filterAds, onTimeline);

  static Future<Uri> _open(
    HlsStreamSource source,
    CancelToken cancel,
    GatewayFailure failure,
    _Reader? reader,
    bool filterAds,
    void Function(HlsTimeline)? onTimeline,
  ) async {
    if (cancel.isCancelled) throw _cancelled;
    final events = ReceivePort();
    final ready = Completer<Uri>();
    Isolate? worker;
    SendPort? control;
    bool finished = false;
    void finish() {
      if (finished) return;
      finished = true;
      events.close();
      if (!ready.isCompleted) {
        ready.completeError(cancel.isCancelled ? _cancelled : _unavailable);
      }
      if (control == null) {
        worker?.kill(priority: Isolate.immediate);
      } else {
        control!.send(null);
      }
    }

    events.listen((dynamic event) {
      if (finished) return;
      if (event is (Uri, SendPort)) {
        control = event.$2;
        if (cancel.isCancelled) {
          finish();
          return;
        }
        if (!ready.isCompleted) ready.complete(event.$1);
      } else if (event is HlsTimeline) {
        if (ready.isCompleted && !cancel.isCancelled) onTimeline?.call(event);
      } else if (event is SourceIssue) {
        if (!ready.isCompleted) {
          ready.completeError(SourceFailure(event));
          finish();
        }
      } else if (event is (SourceIssue, bool)) {
        if (ready.isCompleted && !cancel.isCancelled) {
          failure(event.$1, startup: event.$2);
        }
      } else {
        // Includes worker exit/errors. Never expose exceptions or signed URLs.
        if (!cancel.isCancelled && ready.isCompleted) {
          failure(SourceIssue.unavailable, startup: true);
        }
        finish();
      }
    });
    unawaited(cancel.whenCancel.then((_) => finish()));
    unawaited(
      Isolate.spawn<_Start>(
        _run,
        (
          source.m3u8Url,
          source.headers,
          events.sendPort,
          reader,
          filterAds,
          source.subtitles.isNotEmpty,
        ),
        debugName: 'Shiori media',
        onExit: events.sendPort,
        onError: events.sendPort,
      ).then((value) {
        worker = value;
        if (finished) value.kill(priority: Isolate.immediate);
      }, onError: (Object _) => finish()),
    );
    return ready.future.timeout(
      const Duration(seconds: 5),
      onTimeout: () {
        finish();
        throw _timeout;
      },
    );
  }

  static void _run(_Start start) async {
    final (url, headers, out, reader, filterAds, sidecars) = start;
    final control = ReceivePort();
    try {
      final gateway = _Gateway(
        reader?.call() ?? PublicSourceReader(),
        headers,
        out,
        filterAds,
        sidecars,
      );
      final link = await gateway.bind(url);
      out.send((link, control.sendPort));
      await control.first;
      await gateway.close();
    } catch (error) {
      out.send(sourceFailure(error).issue);
    } finally {
      control.close();
      Isolate.exit();
    }
  }
}

class _Gateway {
  _Gateway(
    this.reader,
    Map<String, String> fields,
    this.report,
    this.filterAds,
    this.sidecars,
  ) {
    for (final field in fields.entries) {
      final name = field.key.toLowerCase();
      if (!const {'user-agent', 'referer', 'origin'}.contains(name) ||
          !validSourceHeader(field.value)) {
        throw _blocked;
      }
      if (name == 'user-agent') {
        headers[name] = field.value;
      } else {
        final uri = publicSourceUri(field.value);
        // A referer is for the site, never a signed path, query or user ID.
        headers[name] = name == 'referer' ? '${uri.origin}/' : uri.origin;
      }
    }
  }

  final PublicSourceReader reader;
  final SendPort report;
  final bool filterAds, sidecars;
  bool _multipleRenditions = false;
  // A splice must stay stable across probes and seeks. Plain VODs keep
  // the short cache so signed URLs can still rotate on reconnect.
  bool _reviewComplete = false;
  (_Target, Future<Uint8List>)? _reviewed;
  final headers = <String, String>{};
  final _cancel = CancelToken();
  final _random = Random.secure();
  final _hosts = <String>{};
  final _watch = Stopwatch()..start();
  final _paths = <_Target, String>{};
  final _routes = <String, _Target>{};
  final _cache = <_Target, (int, Uint8List)>{};
  late final HttpServer _server;
  late final String _base;
  late final HttpClient _client = reader.createHttpClient()
    ..maxConnectionsPerHost = _maxActive
    ..connectionTimeout = const Duration(seconds: 8)
    // Resolve, connect and verify the same public address. A separately
    // configured app proxy must never resolve a subscription hostname again.
    ..findProxy = (_) => 'DIRECT';
  static const _maxActive = 8;
  static const _idle = Duration(seconds: 12);
  static const _maxRoutes = 16000;
  static const _maxRouteChars = 4 * 1024 * 1024;
  int _routeChars = 0;
  int _cached = 0;
  int _active = 0;
  bool _rootIsFile = false;
  bool _opened = false;
  bool _closed = false;

  Future<Uri> bind(String url) async {
    final target = publicSourceUri(url);
    _server = await HttpServer.bind(
      InternetAddress.loopbackIPv4,
      0,
      backlog: 16,
      shared: false,
    );
    _base = 'http://127.0.0.1:${_server.port}';
    _server.idleTimeout = _idle;
    _server.listen((r) => unawaited(_serve(r)), onError: (Object _) {});
    return Uri.parse(
      _register((
        uri: target,
        part: MediaPart.root,
        encrypted: false,
        depth: 0,
        offSite: false,
      )),
    );
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _cancel.cancel();
    _client.close(force: true);
    reader.close();
    await _server
        .close(force: true)
        .timeout(const Duration(seconds: 1), onTimeout: () => _server);
  }

  String _register(_Target key) {
    if (key.depth > 5) throw _invalid;
    final value = _paths.remove(key);
    if (value != null) {
      _paths[key] = value;
      return '$_base$value';
    }
    final length = key.uri.toString().length;
    // Keep live streams bounded. A master stays addressable across refreshes.
    while (_paths.length >= _maxRoutes ||
        _routeChars + length > _maxRouteChars) {
      final first = _paths.keys.first;
      if (first.part == MediaPart.root) {
        _paths[first] = _paths.remove(first)!;
        continue;
      }
      _routes.remove(_paths.remove(first));
      _routeChars -= first.uri.toString().length;
      _cached -= _cache.remove(first)?.$2.length ?? 0;
    }
    final rawSuffix = _suffix(key.uri);
    final suffix = switch (key.part) {
      MediaPart.key => 'key',
      MediaPart.playlist => 'm3u8',
      MediaPart.init => 'mp4',
      MediaPart.segment || MediaPart.byteRange when rawSuffix == 'bin' => 'ts',
      _ => rawSuffix,
    };
    final token = Uint32List(4);
    for (var i = 0; i < token.length; i++) {
      token[i] = _random.nextInt(1 << 32);
    }
    final path =
        '/${base64Url.encode(token.buffer.asUint8List()).replaceAll("=", "")}.$suffix';
    _paths[key] = path;
    _routes[path] = key;
    _routeChars += length;
    return '$_base$path';
  }

  String _suffix(Uri uri) {
    final ext = uri.path.split('.').last.toLowerCase();
    return const {
          'm3u8',
          'mp4',
          'm4s',
          'm4v',
          'm4a',
          'mov',
          'mkv',
          'webm',
          'ts',
          'aac',
          'ac3',
          'vtt',
          'mp3',
        }.contains(ext)
        ? ext
        : 'bin';
  }

  Future<void> _serve(HttpRequest request) async {
    final response = request.response;
    unawaited(response.done.catchError((Object _) {}));
    var counted = false;
    final target = _routes[request.uri.path];
    try {
      final h = request.headers;
      if (_closed ||
          target == null ||
          request.uri.hasAuthority ||
          request.uri.hasScheme ||
          request.uri.hasQuery ||
          request.uri.hasFragment ||
          request.connectionInfo?.remoteAddress.isLoopback != true ||
          h.host != '127.0.0.1' ||
          h.port != _server.port ||
          h['origin'] != null ||
          h['authorization'] != null ||
          h['cookie'] != null ||
          h['transfer-encoding'] != null ||
          request.contentLength > 0) {
        response.statusCode = 404;
        return;
      }
      if (request.method != 'GET' && request.method != 'HEAD') {
        response.statusCode = 405;
        return;
      }
      if (_active >= _maxActive) {
        response.statusCode = 503;
        return;
      }
      final ranges = h['range'];
      final range = ranges?.firstOrNull;
      if (ranges != null &&
          (ranges.length != 1 || range == null || !_validRange(range))) {
        response.statusCode = 416;
        return;
      }
      _active++;
      counted = true;
      response.headers
        ..set('cache-control', 'no-store')
        ..set('x-content-type-options', 'nosniff')
        ..set('cross-origin-resource-policy', 'same-origin');
      final reviewed = _reviewed;
      if (reviewed != null && reviewed.$1 == target) {
        _manifest(response, await reviewed.$2, request.method);
        return;
      }
      final cached = _cache[target];
      if (cached != null && cached.$1 > _watch.elapsedMilliseconds) {
        _manifest(response, cached.$2, request.method);
        return;
      }
      // Bound the entire chain, including a peer trickling playlist bytes
      // just below the idle timeout. Never cap the duration of a movie.
      final deadline = _watch.elapsed + const Duration(seconds: 20);
      final (uri, remote, offSite) = await _fetch(
        target,
        request.method,
        range,
        deadline,
      );
      await _forward(
        target,
        response,
        remote,
        uri,
        offSite,
        request.method,
        range,
        deadline,
      );
    } catch (error) {
      if (_closed) return;
      final issue = sourceFailure(error).issue;
      try {
        response.statusCode = switch (issue) {
          SourceIssue.missing => 404,
          SourceIssue.limited => 429,
          SourceIssue.verification => 403,
          SourceIssue.timeout => 504,
          _ => 502,
        };
        // A seek can close a socket after headers have been sent. Only a
        // failure before playback bytes were sent is diagnostic evidence.
        if (issue != SourceIssue.cancelled && request.method == 'GET') {
          // A broken optional rendition is not a fatal source error. A
          // rejected initial resource cannot reach the decoder at all.
          report.send((issue, !_opened && target?.part == MediaPart.root));
        }
      } catch (_) {}
    } finally {
      try {
        await response.close().timeout(_idle);
      } catch (_) {}
      if (counted) _active--;
    }
  }

  static bool _validRange(String value) {
    final match = RegExp(r'^bytes=(\d{0,17})-(\d{0,17})$').firstMatch(value);
    if (match == null) return false;
    final start = int.tryParse(match[1]!);
    final end = int.tryParse(match[2]!);
    if (start == null) return end != null && end > 0;
    return end == null || start <= end;
  }

  Duration _remaining(Duration deadline) {
    final time = deadline - _watch.elapsed;
    if (time.isNegative) return Duration.zero;
    return time < _idle ? time : _idle;
  }

  Future<(Uri, HttpClientResponse, bool)> _fetch(
    _Target target,
    String method,
    String? range,
    Duration deadline, {
    bool prefix = false,
  }) async {
    var uri = target.uri;
    final seen = <Uri>{};
    var offSite = target.offSite;
    for (var hops = 0; hops <= 3; hops++) {
      if (!seen.add(uri) ||
          (!_hosts.contains(uri.host) && _hosts.length >= 32)) {
        throw _blocked;
      }
      _hosts.add(uri.host);
      await reader.checkMedia(uri, _cancel).timeout(_remaining(deadline));
      if (_closed) throw _cancelled;
      if (_watch.elapsed >= deadline) throw _timeout;
      final request = await _client.openUrl(method, uri).timeout(_idle);
      request.followRedirects = false;
      request.maxRedirects = 0;
      request.headers.set('accept-encoding', 'identity');
      for (final e in headers.entries) {
        if (!offSite || e.key == 'user-agent') {
          request.headers.set(e.key, e.value);
        }
      }
      // A complete clear segment may lose a prefix. Offsets supplied by
      // the player then no longer match the upstream resource. Serve these
      // segments whole (200). Explicit HLS byte ranges must stay unchanged.
      if (range != null &&
          (prefix || !_inspectSegment(target)) &&
          target.part != MediaPart.playlist &&
          target.part != MediaPart.key &&
          (target.part != MediaPart.root ||
              _rootIsFile ||
              range == 'bytes=0-')) {
        request.headers.set('range', range);
      }
      final response = await request.close().timeout(
        _remaining(deadline),
        onTimeout: () {
          request.abort(_timeout);
          throw _timeout;
        },
      );
      final code = response.statusCode;
      if (code == 200 || code == 206) return (uri, response, offSite);
      await response.listen(null).cancel();
      if (const {301, 302, 303, 307, 308}.contains(code)) {
        final location = response.headers.value('location');
        if (location == null) throw _blocked;
        final next = publicSourceUri(location, base: uri);
        offSite = offSite || uri.origin != next.origin;
        uri = next;
        continue;
      }
      throw SourceFailure(switch (code) {
        401 || 403 => SourceIssue.verification,
        404 || 410 => SourceIssue.missing,
        429 => SourceIssue.limited,
        408 || 504 => SourceIssue.timeout,
        _ => SourceIssue.unavailable,
      });
    }
    throw _blocked;
  }

  Future<Duration?> _timestamp(String url) async {
    if (_closed || !url.startsWith('$_base/')) return null;
    final target = _routes[url.substring(_base.length)];
    if (target == null || !_inspectSegment(target)) return null;
    final deadline = _watch.elapsed + const Duration(seconds: 1);
    final (_, response, _) = await _fetch(
      target,
      'GET',
      'bytes=0-4095',
      deadline,
      prefix: true,
    );
    final cursor = StreamIterator<List<int>>(response);
    try {
      if (response.statusCode == 206 &&
          response.headers.value('content-range')?.startsWith('bytes 0-') !=
              true) {
        return null;
      }
      final bytes = BytesBuilder(copy: false);
      while (bytes.length < 4096 &&
          await cursor.moveNext().timeout(_remaining(deadline))) {
        bytes.add(cursor.current.take(4096 - bytes.length).toList());
      }
      return firstVideoTimestamp(bytes.takeBytes());
    } finally {
      await cursor.cancel();
    }
  }

  Future<Uint8List> _review(Uint8List original, String text) async {
    try {
      final result = await reviewHls(
        text,
        filterAds: filterAds,
        allowEdits: !sidecars,
        probe: _timestamp,
      );
      if (!_closed && result.timeline != null) report.send(result.timeline);
      if (result.replacement case final edited?) return utf8.encode(edited);
    } catch (_) {
      // All resources were already screened. Keep that complete playlist
      // if an optional inspection fails.
    }
    return original;
  }

  Future<void> _forward(
    _Target target,
    HttpResponse out,
    HttpClientResponse upstream,
    Uri uri,
    bool offSite,
    String method,
    String? range,
    Duration deadline,
  ) async {
    // A direct media response is forwarded with backpressure. Only bounded
    // playlists and 16-byte AES keys are collected into memory.
    final cursor = StreamIterator<List<int>>(upstream.timeout(_idle));
    Future<bool> nextForProbe() {
      if (_watch.elapsed >= deadline) throw _timeout;
      return cursor.moveNext().timeout(_remaining(deadline));
    }

    try {
      final inspect = _inspectSegment(target);
      final probe = await readMediaPrefix(
        cursor,
        inspectTs: inspect,
        next: nextForProbe,
      );
      final prefix = probe.bytes;
      final raw =
          upstream.compressionState !=
          HttpClientResponseCompressionState.decompressed;
      final size = raw ? upstream.contentLength : -1;
      final contentRange = upstream.headers.value('content-range');
      final partial = upstream.statusCode == 206;
      final offset = partial
          ? _rangeStart(contentRange, inspect ? null : range, size)
          : 0;
      final playlist =
          target.part == MediaPart.playlist ||
          target.part == MediaPart.root &&
              !_rootIsFile &&
              (_suffix(uri) == 'm3u8' ||
                  upstream.headers.contentType?.mimeType.contains('mpegurl') ==
                      true ||
                  _isManifest(prefix));
      if (method == 'HEAD') {
        if (!playlist) {
          // HEAD has no body to inspect, so it cannot predict a stripped length.
          _binaryHeaders(
            out,
            uri,
            upstream.statusCode,
            contentRange,
            inspect ? -1 : size,
          );
        }
        return;
      }
      if (prefix.isEmpty) throw _invalid;
      if (playlist || target.part == MediaPart.key) {
        if (offset != 0) throw _invalid;
        final limit = playlist ? PublicSourceReader.maxBytes : 16;
        if (prefix.length > limit || size > limit) throw _invalid;
        final bytes = BytesBuilder(copy: false)..add(prefix);
        while (await nextForProbe()) {
          if (bytes.length + cursor.current.length > limit) throw _invalid;
          bytes.add(cursor.current);
        }
        final data = bytes.takeBytes();
        if (!playlist) {
          if (data.length != 16) throw _invalid;
          out.headers.contentType = ContentType.binary;
          out.contentLength = data.length;
          out.add(data);
          return;
        }

        var count = 0, characters = 0;
        final result = rewriteSubscribedPlaylist(data, uri, (
          remote,
          part, {
          required encrypted,
        }) {
          characters += remote.toString().length;
          if (++count >= _maxRoutes || characters > _maxRouteChars) {
            throw _invalid;
          }
          final depth = target.depth + (part == MediaPart.playlist ? 1 : 0);
          return _register((
            uri: remote,
            part: part,
            encrypted: encrypted,
            depth: depth,
            offSite: offSite,
          ));
        });
        var bytesToServe = result.bytes;
        if (!result.live && !_multipleRenditions && !_reviewComplete) {
          final text = utf8.decode(result.bytes);
          if (text.contains('#EXT-X-STREAM-INF:') ||
              text.contains('#EXT-X-MEDIA:')) {
            _multipleRenditions = count != 1 || text.contains('#EXT-X-MEDIA:');
          } else if (text.contains('#EXT-X-ENDLIST')) {
            final reviewed = _reviewed ??= (
              target,
              _review(result.bytes, text),
            );
            if (target == reviewed.$1) {
              bytesToServe = await reviewed.$2;
              _reviewComplete = true;
              if (identical(bytesToServe, result.bytes)) _reviewed = null;
            }
          }
        } else if (_reviewed case final reviewed? when target == reviewed.$1) {
          bytesToServe = await reviewed.$2;
        }
        if (!result.live && _reviewed?.$1 != target) {
          // mpv probes a VOD playlist twice on open. Never cache live reloads.
          _cached -= _cache.remove(target)?.$2.length ?? 0;
          if (_cached + result.bytes.length <= PublicSourceReader.maxBytes &&
              _cache.length < 16) {
            _cache[target] = (_watch.elapsedMilliseconds + 1500, result.bytes);
            _cached += result.bytes.length;
          }
        }
        if (target.part == MediaPart.root) _opened = true;
        _manifest(out, bytesToServe, method);
        return;
      }
      // Do not let a server disguise a playlist, HTML or a DASH manifest as
      // media. Nonzero byte ranges may begin inside a frame or fragment.
      if (_isManifest(prefix) ||
          (offset == 0 &&
              !target.encrypted &&
              !_isMedia(prefix, root: target.part == MediaPart.root))) {
        throw const SourceFailure(SourceIssue.unsupported);
      }
      if (target.part == MediaPart.root) {
        _opened = true;
        _rootIsFile = true;
      }
      _binaryHeaders(
        out,
        uri,
        upstream.statusCode,
        contentRange,
        size < 0 ? -1 : size - probe.removed,
        contentTypeOverride: probe.removed > 0 ? 'video/mp2t' : null,
      );
      out.bufferOutput = false;
      out.add(prefix);
      var pending = prefix.length;
      while (await cursor.moveNext()) {
        if (_closed) return;
        out.add(cursor.current);
        pending += cursor.current.length;
        if (pending >= 128 * 1024) {
          await out.flush().timeout(_idle);
          pending = 0;
        }
      }
    } finally {
      await cursor.cancel();
    }
  }

  int _rangeStart(String? header, String? range, int size) {
    final m = RegExp(
      r'^bytes (\d{1,17})-(\d{1,17})/(\d{1,17}|\*)$',
    ).firstMatch(header ?? '');
    if (range == null || m == null) throw _invalid;
    final start = int.parse(m[1]!), end = int.parse(m[2]!);
    final total = int.tryParse(m[3]!);
    final request = range.substring(6).split('-');
    final from = int.tryParse(request.first);
    final to = int.tryParse(request.last);
    if (start > end ||
        (size >= 0 && size != end - start + 1) ||
        total != null && end >= total ||
        from != null && (start != from || to != null && to < end) ||
        from == null &&
            (total == null ||
                to == null ||
                end != total - 1 ||
                start != max(0, total - to))) {
      throw _invalid;
    }
    return start;
  }

  bool _isManifest(Uint8List data) {
    final prefix = latin1.decode(data.take(32).toList());
    return prefix.startsWith('#EXTM3U') ||
        prefix.startsWith('\xef\xbb\xbf#EXTM3U');
  }

  bool _isMedia(Uint8List data, {required bool root}) {
    if (data.length < 8) return false;
    final signature = latin1.decode(data.sublist(0, 8));
    final boxSize = ByteData.sublistView(data).getUint32(0);
    final box = boxSize == 1 || (boxSize >= 8 && boxSize <= 0xffffff);
    if ((box && signature.substring(4) == 'ftyp') ||
        signature.startsWith('\x1a\x45\xdf\xa3')) {
      return true;
    }
    if (data.length >= 376 && data[0] == 0x47 && data[188] == 0x47) return true;
    if (root) return false;
    return box &&
            const {
              'styp',
              'moof',
              'sidx',
              'mdat',
              'moov',
              'emsg',
              'free',
              'prft',
            }.contains(signature.substring(4)) ||
        signature.startsWith('ID3') ||
        signature.startsWith('WEBVTT') ||
        signature.startsWith('\xef\xbb\xbfWEBVT') ||
        data[0] == 0xff && (data[1] & 0xe0) == 0xe0 ||
        data[0] == 0x0b && data[1] == 0x77;
  }

  void _binaryHeaders(
    HttpResponse out,
    Uri uri,
    int code,
    String? range,
    int length, {
    String? contentTypeOverride,
  }) {
    out.statusCode = code;
    if (length >= 0) out.contentLength = length;
    if (code == 206 && range != null) {
      out.headers.set('content-range', range);
      out.headers.set('accept-ranges', 'bytes');
    }
    out.headers.set(
      'content-type',
      contentTypeOverride ??
          switch (_suffix(uri)) {
            'mp4' || 'm4v' || 'mov' || 'm4s' => 'video/mp4',
            'webm' => 'video/webm',
            'mkv' => 'video/x-matroska',
            'ts' => 'video/mp2t',
            'aac' => 'audio/aac',
            'mp3' => 'audio/mpeg',
            'vtt' => 'text/vtt',
            _ => 'application/octet-stream',
          },
    );
  }

  void _manifest(HttpResponse out, Uint8List bytes, String method) {
    out.headers.set('content-type', 'application/vnd.apple.mpegurl');
    out.contentLength = bytes.length;
    if (method != 'HEAD') out.add(bytes);
  }
}
