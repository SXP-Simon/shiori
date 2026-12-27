import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:shiori/data/sources/source_http.dart' show publicSourceUri;
import 'package:shiori/models/anime_models.dart';

/// Recognize only the single-video AniSrc layout. In particular, a different
/// attribute (e.g. AUDIO or FORCED), another stream or an unknown EXT tag must
/// leave the entire master with the native HLS demuxer.
class AniSrcHls {
  const AniSrcHls(this._dio, this._headers);

  final Dio _dio;
  final Map<String, String> _headers;

  static final _video = RegExp(
    r'^#EXT-X-STREAM-INF:BANDWIDTH=[1-9]\d*,(?:AVERAGE-BANDWIDTH=[1-9]\d*,)?'
    r'RESOLUTION=[1-9]\d*x[1-9]\d*,CODECS="avc1\.[0-9a-fA-F]{6},mp4a\.40\.\d+",'
    r'SUBTITLES="subs"$',
  );
  static final _track = RegExp(
    r'^#EXT-X-MEDIA:TYPE=SUBTITLES,GROUP-ID="subs",NAME="([^"\x00-\x1f\x7f\\]{1,80})",'
    r'LANGUAGE="([a-z]{2,3}(?:-[a-zA-Z0-9]{2,8})*)",'
    r'DEFAULT=(YES|NO),AUTOSELECT=YES,URI="([^"]+)"$',
  );
  static final _singleCueFile = RegExp(
    r'^#EXTM3U\n#EXT-X-VERSION:3\n#EXT-X-TARGETDURATION:[1-9]\d*\n'
    r'#EXT-X-MEDIA-SEQUENCE:0\n#EXT-X-PLAYLIST-TYPE:VOD\n'
    r'#EXTINF:\d+(?:\.\d+)?,\n([^#\n]+)\n#EXT-X-ENDLIST$',
  );

  Future<({String video, List<SubtitleItem> subtitles})?> variant(
    String url,
    CancelToken? cancelToken,
  ) => _bounded(const Duration(seconds: 2), cancelToken, (token) async {
    final master = publicSourceUri(url);
    final body = await _read(master, token, 64 * 1024);
    // Three headers, up to 64 renditions, then one stream and its URI.
    const maxLines = 3 + 64 + 2;
    final lines = LineSplitter.split(
      body,
    ).where((line) => line.isNotEmpty).take(maxLines + 1).toList();
    if (lines.length < 6 ||
        lines.length > maxLines ||
        lines.first != '#EXTM3U' ||
        lines[1] != '#EXT-X-VERSION:7' ||
        lines[2] != '#EXT-X-INDEPENDENT-SEGMENTS' ||
        !_video.hasMatch(lines[lines.length - 2])) {
      throw const FormatException();
    }
    final video = _child(master, lines.last, '.m3u8');
    final urls = {video};
    final subtitles = <SubtitleItem>[];
    var defaults = 0;
    for (var i = 3; i < lines.length - 2; i++) {
      final match = _track.firstMatch(lines[i]);
      if (match == null || match[1]!.contains('://')) {
        throw const FormatException();
      }
      final uri = _child(master, match[4]!, '.m3u8');
      if (!urls.add(uri)) throw const FormatException();
      if (match[3] == 'YES') defaults++;
      subtitles.add(
        SubtitleItem(label: match[1]!, lang: match[2]!, url: uri.toString()),
      );
    }
    if (defaults != 1) throw const FormatException();
    return (video: video.toString(), subtitles: subtitles);
  });

  /// Only a complete, single-file VOD track can be attached as a sidecar
  /// without rewriting timestamps, decrypting data or joining segments.
  Future<String?> caption(String url) =>
      _bounded(const Duration(seconds: 6), null, (token) async {
        final playlist = publicSourceUri(url);
        final body = await _read(playlist, token, 16 * 1024);
        final match = _singleCueFile.firstMatch(
          body.replaceAll('\r\n', '\n').trimRight(),
        );
        if (match == null) throw const FormatException();
        final file = _child(playlist, match[1]!, '.vtt');
        final text = await _read(file, token, 2 * 1024 * 1024);
        if (!RegExp(r'^WEBVTT(?:[ \t]|\r?\n)').hasMatch(text)) {
          throw const FormatException();
        }
        return text;
      });

  static Uri _child(Uri parent, String value, String suffix) {
    final uri = publicSourceUri(value, base: parent);
    if (uri.origin != parent.origin ||
        uri == parent ||
        uri.toString().length > 4096 ||
        value.contains('#') ||
        value.contains(r'{$') ||
        !uri.path.endsWith(suffix)) {
      throw const FormatException();
    }
    return uri;
  }

  Future<String> _read(Uri uri, CancelToken token, int limit) async {
    final response = await _dio.getUri<ResponseBody>(
      uri,
      cancelToken: token,
      options: Options(
        headers: _headers,
        followRedirects: false,
        maxRedirects: 0,
        receiveDataWhenStatusError: false,
        responseType: ResponseType.stream,
      ),
    );
    final body = response.data;
    if (body == null ||
        response.statusCode != 200 ||
        response.isRedirect ||
        response.realUri != uri ||
        body.statusCode != 200 ||
        body.isRedirect ||
        body.redirects?.isNotEmpty == true ||
        body.contentLength > limit) {
      throw const FormatException();
    }
    final bytes = BytesBuilder();
    await for (final chunk in body.stream) {
      if (token.isCancelled || bytes.length + chunk.length > limit) {
        throw const FormatException();
      }
      bytes.add(chunk);
    }
    return utf8.decode(bytes.takeBytes());
  }

  // One deadline across response headers and every chunk. Never cancel the
  // calling playback attempt when this optional optimization isn't available.
  Future<T?> _bounded<T>(
    Duration timeout,
    CancelToken? parent,
    Future<T> Function(CancelToken) load,
  ) async {
    if (parent?.isCancelled == true) return null;
    final token = CancelToken();
    try {
      final result = await Future.any<T?>([
        load(token),
        if (parent != null) parent.whenCancel.then<T?>((_) => null),
      ]).timeout(timeout);
      if (result != null && parent?.isCancelled != true) return result;
    } catch (_) {
      // Keep the original source available on malformed or slow responses.
    }
    token.cancel();
    return null;
  }
}
