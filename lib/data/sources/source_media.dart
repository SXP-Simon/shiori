import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:html/parser.dart' as html;
import 'package:shiori/models/anime_models.dart';

import 'source_http.dart';
import 'source_models.dart';
import 'source_search.dart';
import 'source_spec.dart';

typedef _Media = ({Uri uri, bool hls, List<SubtitleItem> tracks});
typedef _Page = ({List<_Media> videos, Uri? frame});

bool _hls(Uri uri) => uri.path.toLowerCase().endsWith('.m3u8');

// An MPD can introduce arbitrary nested URLs. Skip it before ranking the
// remaining candidates, so an ordinary MP4 on the same page is still usable.
bool _dash(Uri uri, String? mime) =>
    uri.path.toLowerCase().endsWith('.mpd') ||
    mime?.split(';').first.trim().toLowerCase() == 'application/dash+xml';

Uri? _publicLink(String? raw, Uri base) {
  if (raw == null || raw.trim().isEmpty || raw.startsWith('#')) return null;
  try {
    return publicSourceUri(raw.trim(), base: base);
  } on SourceFailure {
    return null;
  }
}

String? _decodeMacCmsUrl(String raw, Object? encrypt) {
  final value = raw.trim();
  if (value.isEmpty) return null;
  if (encrypt == null || encrypt == 0 || encrypt == '0' || encrypt == false) {
    return value;
  }
  try {
    if (encrypt == 1 || encrypt == '1') {
      if (!value.contains('%') && !value.startsWith('https://')) return null;
      return Uri.decodeComponent(value).replaceAll(' ', '%20');
    }
    if (encrypt == 2 || encrypt == '2') {
      // Strict Base64 check prevents arbitrary paths like "/private.m3u8" from
      // being accepted or mis-decoded.
      if (value.length < 16 ||
          value.length % 4 != 0 ||
          !RegExp(r'^[A-Za-z0-9+/]+={0,2}$').hasMatch(value)) {
        return null;
      }
      final decoded = utf8.decode(base64Decode(value));
      return Uri.decodeComponent(decoded).replaceAll(' ', '%20');
    }
  } on FormatException {
    return null;
  } on ArgumentError {
    return null;
  }
  return null;
}

/// Read only declarations present in the returned document. Do not run a
/// remote script, install cookies, or interact with a challenge.
_Page _parsePage(SourceDocument page) {
  final videos = <_Media>[];
  List<SubtitleItem> standaloneTracks = const [];
  Uri? frame;
  void add(
    String? value, {
    bool requireFormat = false,
    Object? mime,
    List<SubtitleItem>? tracks,
  }) {
    final contentType = mime is String ? mime : null;
    final url = _publicLink(value, page.uri);
    if (url == null ||
        _dash(url, contentType) ||
        requireFormat && !isMediaUri(url) ||
        videos.length >= 24) {
      return;
    }
    videos.add((
      uri: url,
      hls: _hls(url) || contentType?.toLowerCase().contains('mpegurl') == true,
      tracks: tracks ?? standaloneTracks,
    ));
  }

  void declarations(Object? data) {
    if (data is List) {
      for (final item in data.take(12)) {
        if (item is JsonMap && item['@type'] == 'VideoObject') {
          declarations(item);
        }
      }
      return;
    }
    if (data is! JsonMap) return;
    final encrypt = data['encrypt'];
    if (data.containsKey('encrypt') &&
        ![0, '0', false, 1, '1', 2, '2'].contains(encrypt)) {
      return;
    }
    if (data['@type'] == 'VideoObject') {
      if (data['contentUrl'] is String) {
        add(
          data['contentUrl'],
          requireFormat: true,
          mime: data['encodingFormat'],
        );
      }
      return;
    }
    if (data.containsKey('@type')) return;
    for (final key in ['file', 'src', 'url', 'm3u8']) {
      if (data[key] is String) {
        final decoded = _decodeMacCmsUrl(data[key] as String, encrypt);
        if (decoded != null) {
          add(decoded, requireFormat: true, mime: data['type']);
        }
      }
    }
    final sources = data['sources'];
    if (sources is List) {
      for (final item in sources.take(12)) {
        if (item is JsonMap) {
          final src = item['src'] ?? item['file'] ?? item['url'];
          if (src is String) {
            add(src, requireFormat: true, mime: item['type']);
          }
        }
      }
    }
  }

  if (page.mime == 'application/json') {
    declarations(jsonDecode(page.text));
  } else {
    if ('<'.allMatches(page.text).take(40001).length > 40000) throw badRule;
    final doc = html.parse(page.text);
    final players = doc.querySelectorAll('video');
    for (final video in players.take(3)) {
      // A page can include trailers or previews in addition to the episode.
      // Bind each sidecar to the video that declares it before ranking URLs.
      final tracks = <SubtitleItem>[];
      for (final track in video.querySelectorAll('track').take(8)) {
        final kind = (track.attributes['kind'] ?? '').trim().toLowerCase();
        if (!const {'', 'subtitles', 'captions'}.contains(kind)) continue;
        final src = _publicLink(track.attributes['src'], page.uri);
        if (src == null ||
            src.origin != page.uri.origin ||
            !src.path.toLowerCase().endsWith('.vtt')) {
          continue;
        }
        final language = cleanSourceLabel(track.attributes['srclang'] ?? '');
        tracks.add(
          SubtitleItem(
            label: cleanSourceLabel(track.attributes['label'] ?? language),
            lang: language,
            url: src.toString(),
          ),
        );
      }
      add(
        video.attributes['src'] ?? video.attributes['data-src'],
        mime: video.attributes['type'],
        tracks: tracks,
      );
      for (final source in video.querySelectorAll('source').take(12)) {
        add(
          source.attributes['src'],
          mime: source.attributes['type'],
          tracks: tracks,
        );
      }
      // A single player can declare its URL in metadata or inline JSON.
      if (players.length == 1 && videos.isEmpty) standaloneTracks = tracks;
    }
    for (final meta
        in doc
            .querySelectorAll(
              'meta[property="og:video"],meta[property="og:video:url"]',
            )
            .take(3)) {
      add(meta.attributes['content'], requireFormat: true);
    }
    for (final script in doc.querySelectorAll('script:not([src])').take(24)) {
      final raw = script.text.trim();
      if (raw.isEmpty || raw.length > 65536) continue;
      final typed = [
        'application/ld+json',
        'application/json',
      ].contains(script.attributes['type']);
      final declaration = RegExp(
        r'^(?:var|let|const)\s+player_\w+\s*=\s*',
      ).firstMatch(raw);
      if (!typed && declaration == null) continue;
      final literal = declaration == null
          ? raw
          : raw.substring(declaration.end).replaceFirst(RegExp(r';$'), '');
      try {
        final data = jsonDecode(literal);
        if (script.attributes['type'] == 'application/json' &&
            !(script.id.toLowerCase().contains('player'))) {
          continue;
        }
        if (script.attributes['type'] == 'application/ld+json') {
          if (data is JsonMap && data['@graph'] is List) {
            declarations(data['@graph']);
          } else if (data is List ||
              data is JsonMap && data['@type'] == 'VideoObject') {
            declarations(data);
          }
        } else {
          declarations(data);
        }
      } on FormatException {
        continue;
      }
    }
    final frames = doc.querySelectorAll('iframe[src]');
    final player = frames.length == 1
        ? frames.single
        : doc.querySelector(
            'iframe#player,iframe.player,.player iframe,#player iframe',
          );
    frame = _publicLink(player?.attributes['src'], page.uri);
  }
  return (videos: videos, frame: frame);
}

String? _extractJsonApiEpisodeId(SourceEntry entry, Uri url) {
  final raw = url.toString();
  final template = field(
    asMap(asMap(entry.data['subject'])['episodes'])['episodeUrlTemplate'],
  );
  if (template.isNotEmpty && template.contains('{id}')) {
    final buffer = StringBuffer('^');
    final parts = RegExp(r'\{([A-Za-z][A-Za-z0-9_]*)\}');
    var cursor = 0;
    for (final match in parts.allMatches(template)) {
      buffer.write(RegExp.escape(template.substring(cursor, match.start)));
      if (match[1] == 'id') {
        buffer.write(r'(?<id>[A-Za-z0-9_.-]{1,120})');
      } else {
        buffer.write(r'[^/?#]+');
      }
      cursor = match.end;
    }
    buffer.write(RegExp.escape(template.substring(cursor)));
    buffer.write(r'$');
    final matched = RegExp(buffer.toString()).firstMatch(raw);
    if (matched != null) return matched.namedGroup('id');
  }
  final fallback = RegExp(
    r'/__shiori_ep__/([A-Za-z0-9_.-]{1,120})$',
  ).firstMatch(url.path);
  return fallback?[1];
}

Future<HlsStreamSource> _resolveJsonApiMedia(
  SourceReader reader,
  SourceEntry entry,
  SourceRoad road,
  Uri initial,
  CancelToken token, {
  required bool hlsOnly,
}) async {
  final epId = _extractJsonApiEpisodeId(entry, initial);
  if (epId == null || epId.isEmpty) throw unsupportedRule;
  final playCfg = asMap(entry.data['play']);
  final request = jsonApiRequest(entry, 'play', {'id': epId});
  final doc = await reader.read(request, token);
  if (token.isCancelled) throw const SourceFailure(SourceIssue.cancelled);
  final decoded = jsonDecode(doc.text);
  final candidates = valuesAt(decoded, playCfg['selectCandidates']);
  final channelPath = field(playCfg['selectCandidateChannel']);
  final videoPath = field(playCfg['selectVideoUrl'], r'$.url');

  Uri? parseMedia(String raw) {
    final cleaned = raw.trim().replaceAll(' ', '%20');
    if (cleaned.isEmpty) return null;
    try {
      final uri = publicSourceUri(cleaned);
      if (_dash(uri, null)) return null;
      if (hlsOnly && !_hls(uri)) return null;
      return uri;
    } on SourceFailure {
      return null;
    }
  }

  Uri? exactMatch;
  Uri? fallbackMatch;
  for (final item in candidates.take(24)) {
    final uri = parseMedia(valueAt(item, videoPath));
    if (uri == null) continue;
    final channelName = channelPath.isEmpty
        ? ''
        : valueAt(item, channelPath).trim();
    if (channelName.isNotEmpty && channelName == road.name) {
      exactMatch ??= uri;
      break;
    }
    fallbackMatch ??= uri;
  }
  final chosen =
      exactMatch ??
      fallbackMatch ??
      (decoded is JsonMap && decoded['url'] is String
          ? parseMedia(decoded['url'] as String)
          : null);
  if (chosen == null) throw unsupportedRule;
  await reader.checkMedia(chosen, token);
  final referer = field(playCfg['referer']).isNotEmpty
      ? field(playCfg['referer'])
      : entry.referer.isNotEmpty
      ? entry.referer
      : '${entry.base.origin}/';
  return HlsStreamSource(
    id: road.id,
    name: '${entry.name} · ${road.name}',
    m3u8Url: chosen.toString(),
    headers: {'User-Agent': entry.agent, 'Referer': referer},
  );
}

Future<HlsStreamSource> resolveSourceMedia(
  SourceReader reader,
  SourceEntry entry,
  SourceRoad road,
  Uri initial,
  CancelToken token, {
  required bool hlsOnly,
}) async {
  if (entry.data['useNativePlayer'] == false) throw unsupportedRule;
  if (entry.format == SourceFormat.jsonApi) {
    return _resolveJsonApiMedia(
      reader,
      entry,
      road,
      initial,
      token,
      hlsOnly: hlsOnly,
    );
  }
  var url = initial;
  _Media? selected;
  var referer = entry.referer.isEmpty ? '${entry.base.origin}/' : entry.referer;
  final seen = <Uri>{};
  for (int depth = 0; depth < 3 && seen.add(url); depth++) {
    if (token.isCancelled) throw const SourceFailure(SourceIssue.cancelled);
    if (_dash(url, null)) throw unsupportedRule;
    if (isMediaUri(url)) {
      selected = (uri: url, hls: _hls(url), tracks: const <SubtitleItem>[]);
      break;
    }
    for (final param in const ['url', 'v']) {
      final rawParam = url.queryParameters[param]?.trim() ?? '';
      if (!rawParam.startsWith('https://')) continue;
      final embedded = _publicLink(rawParam.replaceAll(' ', '%20'), url);
      if (embedded != null &&
          !_dash(embedded, null) &&
          isMediaUri(embedded) &&
          (!hlsOnly || _hls(embedded))) {
        selected = (
          uri: embedded,
          hls: _hls(embedded),
          tracks: const <SubtitleItem>[],
        );
        break;
      }
    }
    if (selected != null) break;
    if (!entry.domains.contains(url.host) && entry.isWebPage) {
      throw const SourceFailure(SourceIssue.blocked);
    }
    final page = await reader.read(
      SourceRequest(
        url,
        episodePage: true,
        headers: {'User-Agent': entry.agent, 'Referer': referer},
      ),
      token,
    );
    if (token.isCancelled) throw const SourceFailure(SourceIssue.cancelled);
    if (_dash(page.uri, page.mime)) throw unsupportedRule;
    final isPlaylist =
        page.mime.contains('mpegurl') ||
        page.text.trimLeft().startsWith('#EXTM3U');
    if (isPlaylist || page.mime.startsWith('video/')) {
      selected = (
        uri: page.uri,
        hls: isPlaylist,
        tracks: const <SubtitleItem>[],
      );
      break;
    }
    if (entry.referer.isEmpty) referer = '${page.uri.origin}/';
    final result = page.text.length > 8000
        ? await compute(_parsePage, page)
        : _parsePage(page);
    selected =
        result.videos.where((item) => item.hls).firstOrNull ??
        (hlsOnly ? null : result.videos.firstOrNull);
    if (selected != null || result.frame == null) break;
    // An embedded HTML page is allowed only at a reviewed rule endpoint.
    if (!entry.domains.contains(result.frame!.host) &&
        !isMediaUri(result.frame!)) {
      throw unsupportedRule;
    }
    url = result.frame!;
  }
  if (selected == null || (hlsOnly && !selected.hls)) throw unsupportedRule;
  await reader.checkMedia(selected.uri, token);
  return HlsStreamSource(
    id: road.id,
    name: '${entry.name} · ${road.name}',
    m3u8Url: selected.uri.toString(),
    headers: {'User-Agent': entry.agent, 'Referer': referer},
    subtitles: selected.tracks,
  );
}
