import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:dio/dio.dart';
import 'package:html/parser.dart' as html_parser;

import 'package:shiori/data/nine_anime/anisrc_hls.dart';
import 'package:shiori/data/nine_anime/nine_anime_parser.dart';
import 'package:shiori/data/sources/source_http.dart' show publicSourceUri;
import 'package:shiori/data/sources/source_models.dart' show SourceFailure;
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/services/player/episode_sections.dart';
import 'package:shiori/services/player/media_tracks.dart' show primaryCaption;
import 'package:shiori/services/watch_network.dart' show WatchNetwork;

/// 3-tier video stream resolver for 9anime.ms:
/// 1. Parses `data-ix-watch` on the watch page & builds `/embed/reel/...` URLs
///    for `main`, `backup`, and `second` servers (ported from `theater.js`).
/// 2. Resolves `/embed/reel/...` -> `/embed/stage/...` and extracts iframe `f.src`.
/// 3. For `main` (`anisrc.com`), extracts `data-cfg` JSON to obtain direct HLS
///    `.m3u8` sources, fallback `alt` proxy origins, required headers, and VTT subtitles.
class StreamResolver {
  /// Single-result clients always wait for direct video.
  StreamResolver({Dio? dio, void Function(Iterable<String>)? onStreamHosts})
    : this.forPlayback(
        dio: dio,
        onStreamHosts: onStreamHosts,
        webPlayback: false,
      );

  /// Only the theater consumes early WebView mirrors and late native updates.
  StreamResolver.forPlayback({Dio? dio, this.onStreamHosts, bool? webPlayback})
    : _dio = dio ?? _createDefaultDio(),
      _webPlayback =
          webPlayback ??
          (Platform.isAndroid || Platform.isIOS || Platform.isMacOS),
      _download = false;

  StreamResolver._downloads(this._dio, this.onStreamHosts)
    : _webPlayback = false,
      _download = true;

  /// Downloads can wait through retries and cannot use a WebView. Keep their
  /// network pool, routing and caption handling identical to playback.
  StreamResolver forDownloads() =>
      StreamResolver._downloads(_dio, onStreamHosts);

  static const String mobileUserAgent =
      'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/124.0.0.0 Mobile Safari/537.36';

  static const Map<String, String> _anisrcHeaders = {
    'Origin': 'https://anisrc.com',
    'Referer': 'https://anisrc.com/',
    'User-Agent': mobileUserAgent,
  };

  final Dio _dio;
  final void Function(Iterable<String> hosts)? onStreamHosts;
  final bool _download;
  final bool _webPlayback;

  static Dio _createDefaultDio() {
    return Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 15),
        receiveTimeout: const Duration(seconds: 15),
        responseType: ResponseType.plain,
        followRedirects: true,
        maxRedirects: 5,
        headers: const {
          'User-Agent': mobileUserAgent,
          'Accept-Language': 'en-US,en;q=0.9',
        },
      ),
    );
  }

  Future<Response<String>> _getWithRetry(
    String url, {
    required Map<String, String> headers,
    CancelToken? cancelToken,
    bool followRedirects = true,
    int maxRedirects = 5,
  }) async {
    Object? lastError;
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        return await _dio.get<String>(
          url,
          cancelToken: cancelToken,
          options: Options(
            responseType: ResponseType.plain,
            followRedirects: followRedirects,
            maxRedirects: maxRedirects,
            headers: headers,
          ),
        );
      } on DioException catch (e) {
        lastError = e;
        final isTransient =
            e.type == DioExceptionType.connectionTimeout ||
            e.type == DioExceptionType.receiveTimeout ||
            e.type == DioExceptionType.sendTimeout ||
            e.type == DioExceptionType.connectionError ||
            (e.response?.statusCode != null && e.response!.statusCode! >= 500);
        if (!isTransient || attempt == 1) rethrow;
        await Future<void>.delayed(const Duration(milliseconds: 400));
      }
    }
    throw lastError ?? StateError('Request failed for $url');
  }

  /// Recheck page messages in Dart. An analytics URL mentioning a playlist
  /// in a parameter, or an individual transport packet, is not a stream.
  static String? webMediaUrl(
    String raw, {
    String? previous,
    List<HlsStreamSource> sources = const [],
  }) {
    try {
      final uri = publicSourceUri(raw.trim());
      if (RegExp(
        r'/init(?:-\d+)?\.mp4$',
        caseSensitive: false,
      ).hasMatch(uri.path)) {
        return null;
      }
      final url = uri.toString();
      // Resource timing also reports the rendition playlists, initialization
      // files and individual fragments. A recognized master stays selected
      // until the site loads another known server for the episode.
      if (previous != null &&
          sources.any((s) => s.hasPlaylist(previous)) &&
          !sources.any((s) => s.hasPlaylist(url))) {
        return null;
      }
      final direct = RegExp(
        r'(?:\.m3u8|\.mp4|/m3u8(?:/[^./]*)?)$',
        caseSensitive: false,
      ).hasMatch(uri.path);
      final playlist =
          !RegExp(r'\.[^/]*$').hasMatch(uri.path) &&
          RegExp(
            r'(?:^|&)(?:format|type)=m3u8(?:&|$)',
            caseSensitive: false,
          ).hasMatch(uri.query);
      return direct || playlist ? url : null;
    } on SourceFailure {
      return null;
    }
  }

  // Validate before registering hosts. Passing just the host first would lose
  // scheme, port and credentials. Register before the first subtitle request.
  String? _streamUrl(String raw, Uri base) {
    try {
      final url = publicSourceUri(raw, base: base);
      onStreamHosts?.call([url.host]);
      return url.toString();
    } on SourceFailure {
      return null;
    }
  }

  Future<WatchSession> resolveWatch(
    String watchUrl, {
    AudioTrack lang = AudioTrack.sub,
    String animeSlug = '',
  }) async {
    // Keep the entire discovery (including retries and late mirrors) inside
    // the theater's 26s timeout. A slow direct source gets the full budget.
    final token = _download ? null : CancelToken();
    final deadline = token == null
        ? null
        : Timer(const Duration(seconds: 24), token.cancel);
    try {
      return await _resolveWatch(watchUrl, lang, animeSlug, token, deadline);
    } catch (error) {
      deadline?.cancel();
      if (error is DioException && token?.isCancelled == true) {
        throw TimeoutException('Watch resolution timed out');
      }
      rethrow;
    }
  }

  Future<WatchSession> _resolveWatch(
    String watchUrl,
    AudioTrack lang,
    String animeSlug,
    CancelToken? cancelToken,
    Timer? deadline,
  ) async {
    final resolvedWatchUrl = NineAnimeParser.resolveUrl(watchUrl);
    final watchResponse = await _getWithRetry(
      resolvedWatchUrl,
      cancelToken: cancelToken,
      headers: const {
        'User-Agent': mobileUserAgent,
        'Referer': '${NineAnimeParser.baseUrl}/',
      },
    );
    final html = watchResponse.data ?? '';
    final doc = html_parser.parse(html);

    // Extract data-ix-watch JSON
    final article =
        doc.querySelector('article.ix-wp[data-ix-watch]') ??
        doc.querySelector('[data-ix-watch]');
    Map<String, dynamic> watchOpts = const {};
    final rawWatchAttr = article?.attributes['data-ix-watch'];
    if (rawWatchAttr != null && rawWatchAttr.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawWatchAttr);
        if (decoded is Map) {
          watchOpts = Map<String, dynamic>.from(decoded);
        }
      } catch (_) {
        // Fallback below.
      }
    }
    if (watchOpts.isEmpty) {
      final rx = RegExp(r'data-ix-watch="([^"]+)"').firstMatch(html);
      if (rx != null) {
        try {
          final decoded = jsonDecode(_unescapeHtml(rx.group(1)!));
          if (decoded is Map) {
            watchOpts = Map<String, dynamic>.from(decoded);
          }
        } catch (_) {}
      }
    }

    // Titles, episode title, prev/next
    final flip =
        doc.querySelector('h1.ix-wbar__h .ix-flip') ??
        doc.querySelector('h1 .ix-flip') ??
        doc.querySelector('h1.ix-wbar__h');
    final enTitle = (flip?.attributes['data-ix-en']?.trim().isNotEmpty == true)
        ? flip!.attributes['data-ix-en']!.trim()
        : (flip?.text.trim() ?? '').replaceAll(RegExp(r'\s+'), ' ');
    final jpTitle = (flip?.attributes['data-ix-jp']?.trim().isNotEmpty == true)
        ? flip!.attributes['data-ix-jp']!.trim()
        : enTitle;

    final epNum = _asInt(watchOpts['ep']) ?? 1;
    final episodeTitle =
        (doc.querySelector('[data-ix-now-title]')?.text.trim() ?? '')
            .replaceAll(RegExp(r'\s+'), ' ');

    final prevHref =
        doc
            .querySelector('a.ix-wbar__go[data-ix-hop="-1"]')
            ?.attributes['href'] ??
        '';
    final nextHref =
        doc
            .querySelector('a.ix-wbar__go[data-ix-hop="1"]')
            ?.attributes['href'] ??
        '';
    final prevWatchUrl = prevHref.isNotEmpty
        ? NineAnimeParser.resolveUrl(prevHref)
        : '';
    final nextWatchUrl = nextHref.isNotEmpty
        ? NineAnimeParser.resolveUrl(nextHref)
        : '';

    final anilistId = _asInt(watchOpts['al']);
    final effectiveSlug = animeSlug.isNotEmpty
        ? animeSlug
        : NineAnimeParser.slugFromUrl(resolvedWatchUrl);

    // Build /embed/reel/... URLs for main, backup, second (theater.js port)
    final langKey = lang == AudioTrack.dub ? 'dub' : 'sub';
    final reelUrls = _buildReelUrls(watchOpts, langKey: langKey, ep: epNum);

    // Keep a single request per reel and one stable key per embed, even
    // when the second server answers before an identical backup.
    final reels = <String, Future<String?>>{};
    final embedUrls = <String, String>{};
    final firstBackup = Completer<void>();
    List<HlsStreamSource> nativeSources = const [];
    String? mainEmbed;
    Future<void> loadMirror(String key) async {
      final reel = reelUrls[key];
      if (reel == null) return;
      try {
        final embed = await reels.putIfAbsent(
          reel,
          () => _resolveReelToEmbed(
            reel,
            referer: resolvedWatchUrl,
            cancelToken: cancelToken,
          ),
        );
        if (embed == null) return;
        if (key == 'main') {
          // Do not offer a stalled primary page ahead of a working backup.
          mainEmbed = embed;
          try {
            nativeSources = await _extractAnisrcSources(embed, cancelToken);
          } catch (_) {
            // Keep the embed available for web playback.
          }
        } else if (embed == mainEmbed) {
          return;
        }
        if (_webPlayback && !WatchNetwork.allowsPlayerPage(embed)) return;
        if (embedUrls.containsValue(embed)) return;
        embedUrls[key] = embed;
        if (key != 'main' && !firstBackup.isCompleted) firstBackup.complete();
      } catch (_) {
        // A missing mirror must not remove other playback choices.
      }
    }

    var mainReady = false;
    final main = loadMirror('main').then<void>((_) => mainReady = true);
    var backupsReady = false;
    final backups =
        Future.wait([
          if (!_download)
            for (final key in reelUrls.keys)
              if (key != 'main') loadMirror(key),
        ]).then<void>((_) {
          backupsReady = true;
          if (!firstBackup.isCompleted) firstBackup.complete();
        });
    if (deadline != null) {
      // The timer belongs to the requests, independent of when a caller
      // consumes a snapshot or leaves the player.
      unawaited(Future.wait([main, backups]).whenComplete(deadline.cancel));
    }

    Future<Map<String, String>> remainingMirrors() async {
      if (firstBackup.isCompleted) {
        // The first mirror is already in the initial snapshot. Its peer can
        // still use the rest of the shared discovery budget.
        await backups;
      } else {
        // Only one update is available to the picker. Don't withhold a newly
        // discovered mirror for a whole second request timeout.
        await firstBackup.future;
        await backups.timeout(
          const Duration(seconds: 4),
          onTimeout: () => cancelToken?.cancel(),
        );
      }
      return Map.unmodifiable(embedUrls);
    }

    Future<WatchSession> snapshot([int published = 0]) async {
      // There are only two optional mirrors. Publish the first usable one,
      // then its peer if ready, without ever restarting the native request.
      if (_webPlayback && !mainReady && !backupsReady) {
        await Future.any([main, published == 0 ? firstBackup.future : backups]);
      }
      if (!mainReady && (!_webPlayback || embedUrls.length <= published)) {
        await main;
      }
      if (embedUrls.isEmpty && nativeSources.isEmpty) {
        await firstBackup.future;
        if (embedUrls.isEmpty && cancelToken?.isCancelled == true) {
          throw TimeoutException('Watch resolution timed out');
        }
      }

      return WatchSession(
        animeSlug: effectiveSlug,
        watchUrl: resolvedWatchUrl,
        enTitle: enTitle,
        jpTitle: jpTitle,
        episodeNumber: epNum,
        episodeTitle: episodeTitle.isNotEmpty ? episodeTitle : 'Episode $epNum',
        lang: lang,
        anilistId: anilistId != null && anilistId > 0 ? anilistId : null,
        prevWatchUrl: prevWatchUrl,
        nextWatchUrl: nextWatchUrl,
        nativeSources: nativeSources,
        embedUrls: Map.unmodifiable(embedUrls),
        pendingUpdate: mainReady ? null : snapshot(embedUrls.length),
        pendingEmbeds: mainReady && !backupsReady ? remainingMirrors() : null,
      );
    }

    return snapshot();
  }

  /// Some single-variant AniSrc masters cause FFmpeg to eagerly open every
  /// subtitle playlist. Probe only the selected native source, never a
  /// download, a sniffed URL, or a source already supplying sidecars.
  Future<HlsStreamSource> prepareNative(
    HlsStreamSource source, {
    String? overrideUrl,
    CancelToken? cancelToken,
  }) async {
    final url = overrideUrl ?? source.m3u8Url;
    if (!source.hasPlaylist(url)) return source;
    if (!_download &&
        source.subtitles.isEmpty &&
        identical(source.headers, _anisrcHeaders) &&
        Uri.tryParse(url)?.path.endsWith('.m3u8') == true) {
      final variant = await AniSrcHls(
        _dio,
        _anisrcHeaders,
      ).variant(url, cancelToken);
      if (variant != null) {
        return source.withPlaylist(variant.video, captions: variant.subtitles);
      }
    }
    return url == source.m3u8Url ? source : source.withPlaylist(url);
  }

  /// Fetches WebVTT subtitle text on demand with the required anisrc headers.
  Future<String?> fetchSubtitleVtt(String vttUrl) async {
    final trimmed = vttUrl.trim();
    if (trimmed.isEmpty) return null;
    if (!_download && Uri.tryParse(trimmed)?.path.endsWith('.m3u8') == true) {
      return AniSrcHls(_dio, _anisrcHeaders).caption(trimmed);
    }
    try {
      final response = await _getWithRetry(trimmed, headers: _anisrcHeaders);
      final data = response.data;
      final body = data?.trimLeft() ?? '';
      // Some mirrors return HTTP 200 with their website or an API error.
      // Keep WebVTT, SRT and ASS data intact, including timing and styling.
      if (body.isEmpty ||
          RegExp(
            r'^(?:<(?:!doctype|html|head|body|script)\b|\{\s*"|\[\s*\{)',
            caseSensitive: false,
          ).hasMatch(body)) {
        return null;
      }
      return data;
    } catch (_) {
      return null;
    }
  }

  /// Port of `theater.js` (`mainUs`, `viaUs`, `sideUs`).
  Map<String, String> _buildReelUrls(
    Map<String, dynamic> opts, {
    required String langKey,
    required int ep,
  }) {
    final out = <String, String>{};
    final wf = opts['wf'] is Map
        ? Map<String, dynamic>.from(opts['wf'] as Map)
        : null;
    final wfServers = wf?['s'] is Map
        ? Map<String, dynamic>.from(wf!['s'] as Map)
        : const <String, dynamic>{};
    final wfLangs = wf?['l'] is Map
        ? Map<String, dynamic>.from(wf!['l'] as Map)
        : const <String, dynamic>{};
    final prefix = (wf?['p'] ?? '').toString();
    final langCode = (wfLangs[langKey] ?? '').toString();

    final token = (opts['token'] ?? '').toString();
    final al = _asInt(opts['al']);
    final mr = opts['mr'] is Map
        ? Map<String, dynamic>.from(opts['mr'] as Map)
        : null;

    // 1. mainUs(lang, ep, tok)
    final mainCode = (wfServers['main'] ?? '').toString();
    if (wf != null &&
        mr != null &&
        prefix.isNotEmpty &&
        mainCode.isNotEmpty &&
        langCode.isNotEmpty &&
        (langKey == 'sub' || langKey == 'dub')) {
      final k = (mr['k'] ?? '').toString();
      final iVal = (mr['i'] ?? '').toString();
      if (k == 'e') {
        final decodedId = _decodeTokenFirstId(token);
        if (decodedId != null) {
          out['main'] = NineAnimeParser.resolveUrl(
            '$prefix$mainCode${langCode}e${decodedId.toRadixString(36)}',
          );
        }
      } else if (k.isNotEmpty && iVal.isNotEmpty) {
        out['main'] = NineAnimeParser.resolveUrl(
          '$prefix$mainCode$langCode$k$iVal.${ep.toRadixString(36)}',
        );
      }
    }

    // 2. viaUs(tok, lang) -> backup
    final backupCode = (wfServers['backup'] ?? '').toString();
    if (token.isNotEmpty) {
      if (wf != null &&
          prefix.isNotEmpty &&
          backupCode.isNotEmpty &&
          langCode.isNotEmpty) {
        out['backup'] = NineAnimeParser.resolveUrl(
          '$prefix$backupCode$langCode$token',
        );
      } else {
        out['backup'] = NineAnimeParser.resolveUrl('/stream/$token/$langKey');
      }
    }

    // 3. sideUs('second', lang, ep) -> second
    final secondCode = (wfServers['second'] ?? '').toString();
    if (wf != null &&
        prefix.isNotEmpty &&
        secondCode.isNotEmpty &&
        langCode.isNotEmpty &&
        al != null &&
        al > 0) {
      out['second'] = NineAnimeParser.resolveUrl(
        '$prefix$secondCode$langCode${al.toRadixString(36)}.${ep.toRadixString(36)}',
      );
    }

    return out;
  }

  Future<String?> _resolveReelToEmbed(
    String reelUrl, {
    required String referer,
    required CancelToken? cancelToken,
  }) async {
    final response = await _getWithRetry(
      reelUrl,
      cancelToken: cancelToken,
      headers: {'User-Agent': mobileUserAgent, 'Referer': referer},
    );
    final body = response.data ?? '';
    final match =
        RegExp(r'''f\.src\s*=\s*"([^"]+)"''').firstMatch(body) ??
        RegExp(r"""f\.src\s*=\s*'([^']+)'""").firstMatch(body);
    if (match == null) return null;
    final raw = match.group(1)!.replaceAll(r'\/', '/');
    return _streamUrl(_unescapeHtml(raw), response.realUri);
  }

  Future<List<HlsStreamSource>> _extractAnisrcSources(
    String anisrcEmbedUrl,
    CancelToken? cancelToken,
  ) async {
    final response = await _getWithRetry(
      anisrcEmbedUrl,
      cancelToken: cancelToken,
      headers: const {
        'User-Agent': mobileUserAgent,
        'Referer': '${NineAnimeParser.baseUrl}/',
      },
    );
    final html = response.data ?? '';
    final match =
        RegExp(r'data-cfg="([^"]+)"').firstMatch(html) ??
        RegExp(r"data-cfg='([^']+)'").firstMatch(html);
    if (match == null) return const [];

    final decodedJson = jsonDecode(_unescapeHtml(match.group(1)!));
    if (decodedJson is! Map) return const [];
    final cfg = Map<String, dynamic>.from(decodedJson);

    final base = response.realUri;
    // Top-level alt[] fallback origins
    final altOrigins = <String>{};
    if (cfg['alt'] is List) {
      for (final a in cfg['alt'] as List) {
        if (a is! String) continue;
        final origin = _streamUrl(a.trim(), base);
        if (origin != null) altOrigins.add(Uri.parse(origin).origin);
      }
    }

    final rawSources = cfg['sources'];
    if (rawSources is! List) return const [];

    // Share in-flight subtitle requests across mirrors so identical tracks are
    // fetched once in parallel rather than sequentially per server.
    final vttCache = <String, Future<String?>>{};
    Future<String?> fetchCachedVtt(String url) =>
        vttCache.putIfAbsent(url, () => fetchSubtitleVtt(url));

    final sources = <HlsStreamSource>[];
    for (var idx = 0; idx < rawSources.length; idx++) {
      final raw = rawSources[idx];
      if (raw is! Map) continue;
      final map = Map<String, dynamic>.from(raw);

      final m3u8Url = _extractSourceUrl(map, base);
      if (m3u8Url == null) continue;
      final activeOrigin = Uri.parse(m3u8Url).origin;

      final id = (map['id'] ?? 'src_$idx').toString();
      final name = (map['name'] ?? 'Server ${idx + 1}').toString();
      final duration = _asDouble(map['duration']);

      final subtitles = <SubtitleItem>[];
      if (map['subtitles'] is List) {
        for (final subRaw in map['subtitles'] as List) {
          if (subRaw is! Map) continue;
          final subMap = Map<String, dynamic>.from(subRaw);
          final rawUrl = subMap['url'] ?? subMap['file'];
          if (rawUrl is! String) continue;
          final subUrl = _streamUrl(rawUrl.trim(), base);
          if (subUrl == null) continue;
          final label = (subMap['label'] ?? subMap['lang'] ?? 'Subtitles')
              .toString()
              .trim();
          final langCode = (subMap['lang'] ?? subMap['code'] ?? label)
              .toString()
              .trim();
          subtitles.add(
            SubtitleItem(label: label, lang: langCode, url: subUrl),
          );
        }
      }

      // Share a single non-blocking prefetch per URL for this episode.
      // Limit eager work from large configurations. Other tracks stay on demand.
      if (subtitles.isNotEmpty) {
        final index = primaryCaption(subtitles, chinese: false);
        final item = subtitles[index];
        if (vttCache.length < 3 || vttCache.containsKey(item.url)) {
          subtitles[index] = SubtitleItem(
            label: item.label,
            lang: item.lang,
            url: item.url,
            prefetched: fetchCachedVtt(item.url),
          );
        }
      }
      sources.add(
        HlsStreamSource(
          id: id,
          name: name,
          m3u8Url: m3u8Url,
          altOrigins: [
            for (final origin in altOrigins)
              if (origin != activeOrigin) origin,
          ],
          headers: _anisrcHeaders,
          subtitles: subtitles,
          durationSeconds: duration,
          sections: [...sourceSections(map), ...sourceSections(cfg)],
        ),
      );
    }
    return sources;
  }

  String? _extractSourceUrl(Map<String, dynamic> map, Uri base) {
    String? candidate(Object? value) =>
        value is String ? _streamUrl(value.trim(), base) : null;
    final primary = candidate(map['proxyUrl']) ?? candidate(map['url']);
    if (primary != null) return primary;
    final paths = map['paths'];
    if (paths is List) {
      for (final path in paths) {
        final url = path is Map
            ? candidate(path['url']) ?? candidate(path['proxyUrl'])
            : candidate(path);
        if (url != null) return url;
      }
    }
    return null;
  }

  static int? _decodeTokenFirstId(String token) {
    if (token.isEmpty) return null;
    try {
      var normalized = token.replaceAll('-', '+').replaceAll('_', '/');
      final pad = normalized.length % 4;
      if (pad > 0) {
        normalized += '=' * (4 - pad);
      }
      final decoded = utf8.decode(base64Decode(normalized));
      final first = decoded.split(':').first.trim();
      return int.tryParse(first);
    } catch (_) {
      return null;
    }
  }

  static int? _asInt(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value.trim());
    return null;
  }

  static double? _asDouble(Object? value) {
    if (value is double) return value;
    if (value is num) return value.toDouble();
    if (value is String) return double.tryParse(value.trim());
    return null;
  }

  static String _unescapeHtml(String input) {
    return input
        .replaceAll('&quot;', '"')
        .replaceAll('&#34;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll('&apos;', "'")
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&amp;', '&');
  }
}
