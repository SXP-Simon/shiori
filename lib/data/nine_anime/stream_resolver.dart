import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:html/parser.dart' as html_parser;

import 'package:shiori/data/nine_anime/nine_anime_parser.dart';
import 'package:shiori/models/anime_models.dart';

/// 3-tier video stream resolver for 9anime.ms:
/// 1. Parses `data-ix-watch` on the watch page & builds `/embed/reel/...` URLs
///    for `main`, `backup`, and `second` servers (ported from `theater.js`).
/// 2. Resolves `/embed/reel/...` -> `/embed/stage/...` and extracts iframe `f.src`.
/// 3. For `main` (`anisrc.com`), extracts `data-cfg` JSON to obtain direct HLS
///    `.m3u8` sources, fallback `alt` proxy origins, required headers, and VTT subtitles.
class StreamResolver {
  StreamResolver({Dio? dio, this.onStreamHosts})
    : _dio = dio ?? _createDefaultDio();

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
    bool followRedirects = true,
    int maxRedirects = 5,
  }) async {
    Object? lastError;
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        return await _dio.get<String>(
          url,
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

  void _reportHosts(
    Map<String, String> embedUrls,
    List<HlsStreamSource> sources,
  ) {
    final cb = onStreamHosts;
    if (cb == null) return;
    final hosts = <String>{};
    void addUrl(String raw) {
      final host = Uri.tryParse(raw)?.host.toLowerCase() ?? '';
      if (host.isNotEmpty) hosts.add(host);
    }

    for (final url in embedUrls.values) {
      addUrl(url);
    }
    for (final src in sources) {
      addUrl(src.m3u8Url);
      for (final alt in src.altOrigins) {
        addUrl(alt);
      }
      for (final sub in src.subtitles) {
        addUrl(sub.url);
      }
    }
    if (hosts.isNotEmpty) cb(hosts);
  }

  Future<WatchSession> resolveWatch(
    String watchUrl, {
    AudioTrack lang = AudioTrack.sub,
    String animeSlug = '',
  }) async {
    final resolvedWatchUrl = NineAnimeParser.resolveUrl(watchUrl);
    final watchResponse = await _getWithRetry(
      resolvedWatchUrl,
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

    // Resolve embed URLs in parallel, isolating per-mirror errors
    final embedUrls = <String, String>{};
    final mirrorEntries = reelUrls.entries.toList();
    final resolvedEmbeds = await Future.wait<MapEntry<String, String>?>(
      mirrorEntries.map((entry) async {
        try {
          final embedUrl = await _resolveReelToEmbed(
            entry.value,
            referer: resolvedWatchUrl,
          );
          if (embedUrl != null && embedUrl.isNotEmpty) {
            return MapEntry(entry.key, embedUrl);
          }
        } catch (_) {
          // Ignore individual mirror failures so playback isn't blocked.
        }
        return null;
      }),
    );

    for (final entry in resolvedEmbeds) {
      if (entry != null) {
        embedUrls[entry.key] = entry.value;
      }
    }

    // Extract native HLS streams from `main` (anisrc.com)
    List<HlsStreamSource> nativeSources = const [];
    final mainEmbedUrl = embedUrls['main'];
    if (mainEmbedUrl != null && mainEmbedUrl.isNotEmpty) {
      try {
        nativeSources = await _extractAnisrcSources(mainEmbedUrl);
      } catch (_) {
        // Keep embedUrls intact for WebView fallback.
      }
    }
    _reportHosts(embedUrls, nativeSources);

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
      embedUrls: embedUrls,
    );
  }

  /// Fetches WebVTT subtitle text on demand with the required anisrc headers.
  Future<String?> fetchSubtitleVtt(String vttUrl) async {
    final trimmed = vttUrl.trim();
    if (trimmed.isEmpty) return null;
    try {
      final response = await _getWithRetry(trimmed, headers: _anisrcHeaders);
      final data = response.data;
      if (data == null || data.trim().isEmpty) return null;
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
  }) async {
    final response = await _getWithRetry(
      reelUrl,
      headers: {'User-Agent': mobileUserAgent, 'Referer': referer},
    );
    final body = response.data ?? '';
    final match =
        RegExp(r'''f\.src\s*=\s*"([^"]+)"''').firstMatch(body) ??
        RegExp(r"""f\.src\s*=\s*'([^']+)'""").firstMatch(body);
    if (match == null) return null;
    final raw = match.group(1)!.replaceAll(r'\/', '/');
    return _unescapeHtml(raw);
  }

  Future<List<HlsStreamSource>> _extractAnisrcSources(
    String anisrcEmbedUrl,
  ) async {
    final response = await _getWithRetry(
      anisrcEmbedUrl,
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

    // Top-level alt[] fallback origins
    final altOrigins = <String>[];
    if (cfg['alt'] is List) {
      for (final a in cfg['alt'] as List) {
        final s = a.toString().trim();
        if (s.isNotEmpty) altOrigins.add(s);
      }
    }

    final rawSources = cfg['sources'];
    if (rawSources is! List) return const [];

    // Share in-flight subtitle requests across mirrors so identical tracks are
    // fetched once in parallel rather than sequentially per server.
    final vttCache = <String, Future<String?>>{};
    Future<String?> fetchCachedVtt(String url) =>
        vttCache.putIfAbsent(url, () => fetchSubtitleVtt(url));

    final pending = <Future<HlsStreamSource?>>[];
    for (var idx = 0; idx < rawSources.length; idx++) {
      final raw = rawSources[idx];
      if (raw is! Map) continue;
      final map = Map<String, dynamic>.from(raw);

      final m3u8Url = _extractSourceUrl(map);
      if (m3u8Url.isEmpty) continue;

      final id = (map['id'] ?? 'src_$idx').toString();
      final name = (map['name'] ?? 'Server ${idx + 1}').toString();
      final duration = _asDouble(map['duration']);

      final subtitles = <SubtitleItem>[];
      if (map['subtitles'] is List) {
        for (final subRaw in map['subtitles'] as List) {
          if (subRaw is! Map) continue;
          final subMap = Map<String, dynamic>.from(subRaw);
          final subUrl = (subMap['url'] ?? subMap['file'] ?? '')
              .toString()
              .trim();
          if (subUrl.isEmpty) continue;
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

      pending.add(() async {
        final prefetchedSubtitles = await _prefetchPrimarySubtitle(
          subtitles,
          fetchCachedVtt,
        );
        return HlsStreamSource(
          id: id,
          name: name,
          m3u8Url: m3u8Url,
          altOrigins: altOrigins,
          headers: _anisrcHeaders,
          subtitles: prefetchedSubtitles,
          durationSeconds: duration,
        );
      }());
    }

    final resolved = await Future.wait(pending);
    return resolved.whereType<HlsStreamSource>().toList(growable: false);
  }

  Future<List<SubtitleItem>> _prefetchPrimarySubtitle(
    List<SubtitleItem> subtitles,
    Future<String?> Function(String url) loader,
  ) async {
    if (subtitles.isEmpty) return subtitles;

    var targetIdx = subtitles.indexWhere((s) {
      final l = '${s.label} ${s.lang}'.toLowerCase();
      return l.contains('english') ||
          l == 'en' ||
          l.startsWith('en-') ||
          l.startsWith('en ');
    });
    if (targetIdx < 0) targetIdx = 0;

    final vttData = await loader(subtitles[targetIdx].url);
    if (vttData == null) return subtitles;

    final updated = List<SubtitleItem>.of(subtitles);
    updated[targetIdx] = updated[targetIdx].copyWith(vttData: vttData);
    return updated;
  }

  static String _extractSourceUrl(Map<String, dynamic> map) {
    final proxyUrl = (map['proxyUrl'] ?? '').toString().trim();
    if (proxyUrl.isNotEmpty) return proxyUrl;

    final directUrl = (map['url'] ?? '').toString().trim();
    if (directUrl.isNotEmpty) return directUrl;

    final paths = map['paths'];
    if (paths is List && paths.isNotEmpty) {
      final first = paths.first;
      if (first is Map) {
        final pUrl = (first['url'] ?? first['proxyUrl'] ?? '')
            .toString()
            .trim();
        if (pUrl.isNotEmpty) return pUrl;
      } else if (first is String && first.trim().isNotEmpty) {
        return first.trim();
      }
    }
    return '';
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
