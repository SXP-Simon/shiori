import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:html/parser.dart' as html;
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/models/playback_sections.dart';
import 'package:shiori/services/player/episode_sections.dart';

import 'source_http.dart';
import 'source_models.dart';
import 'source_search.dart';
import 'source_spec.dart';

typedef _Media = ({
  Uri uri,
  bool hls,
  List<SubtitleItem> tracks,
  List<PlaybackSection> sections,
});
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
  // Some pages wrap a ready-to-use URL, others percent-encode the
  // entire URL. Decoding an already clear URL would change its signature.
  String unwrap(String text) {
    final clear = text.startsWith('https://') || text.startsWith('//');
    return (clear ? text : Uri.decodeComponent(text)).replaceAll(' ', '%20');
  }

  try {
    if (encrypt == 1 || encrypt == '1') {
      if (!value.contains('%') && !value.startsWith('https://')) return null;
      return unwrap(value);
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
      return unwrap(decoded);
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
    List<PlaybackSection> sections = const [],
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
      sections: sections,
    ));
  }

  void declarations(Object? data, {int depth = 0}) {
    if (depth > 2) return;
    if (data is List) {
      for (final item in data.take(12)) {
        if (item is JsonMap && item['@type'] == 'VideoObject') {
          declarations(item, depth: depth + 1);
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
          sections: sourceSections(data),
        );
      }
      return;
    }
    if (data.containsKey('@type')) return;
    for (final key in ['file', 'src', 'url', 'm3u8']) {
      if (data[key] is String) {
        final decoded = _decodeMacCmsUrl(data[key] as String, encrypt);
        if (decoded != null) {
          add(
            decoded,
            requireFormat: true,
            mime: data['type'],
            sections: sourceSections(data),
          );
        }
      }
    }
    for (final nestedKey in const ['video', 'data']) {
      final nested = data[nestedKey];
      if (nested is JsonMap) {
        declarations(nested, depth: depth + 1);
      }
    }
    final sources = data['sources'];
    if (sources is List) {
      for (final item in sources.take(12)) {
        if (item is JsonMap) {
          final src = item['src'] ?? item['file'] ?? item['url'];
          if (src is String) {
            add(
              src,
              requireFormat: true,
              mime: item['type'],
              sections: sourceSections(item),
            );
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
        r'^(?:(?:var|let|const)\s+|window\.)(?:player_\w+|MacPlayerConfig|videoConfig|vid_data|__PLAYER_DATA__)\s*=\s*',
      ).firstMatch(raw);
      if (!typed && declaration == null) continue;
      final literal = declaration == null
          ? raw
          : raw.substring(declaration.end).replaceFirst(RegExp(r';\s*$'), '');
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

Future<HlsStreamSource> resolveJsonApiMedia(
  SourceReader reader,
  SourceEntry entry,
  SourceRoad road,
  String epId,
  CancelToken token, {
  required bool hlsOnly,
}) async {
  if (!isJsonEpisodeId(epId)) throw badRule;
  final playCfg = asMap(entry.data['play']);
  final request = jsonApiRequest(entry, 'play', {'id': epId});
  final SourceDocument doc;
  try {
    doc = await reader.read(request, token);
  } on SourceFailure catch (error) {
    if (error.issue == SourceIssue.limited ||
        error.issue == SourceIssue.verification) {
      throw EpisodeLookupRefused(error.issue);
    }
    rethrow;
  }
  if (token.isCancelled) throw const SourceFailure(SourceIssue.cancelled);
  final decoded = jsonDecode(doc.text);
  final listPath = field(playCfg['selectCandidates']);
  final candidates = listPath.isEmpty ? [decoded] : valuesAt(decoded, listPath);
  final channelPath = listPath.isEmpty
      ? ''
      : field(playCfg['selectCandidateChannel']);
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

  // Carry the declaration with its own URL. A sibling channel can use
  // a different cut even when the episode number matches.
  (Uri, Object?)? chosen, fallback;
  final expected = road.name.toLowerCase();
  for (final item in candidates.take(24)) {
    final uri = parseMedia(valueAt(item, videoPath));
    if (uri == null) continue;
    final name = channelPath.isEmpty ? '' : valueAt(item, channelPath);
    if (channelPath.isEmpty || name == road.name) {
      chosen = (uri, item);
      break;
    }
    // Prefer an exact channel even when an earlier label differs only by case.
    if (name.toLowerCase() == expected) chosen ??= (uri, item);
    if (playCfg['fallbackToFirstCandidate'] == true) fallback ??= (uri, item);
  }
  chosen ??= fallback;
  if (chosen == null && channelPath.isEmpty && candidates.isEmpty) {
    final uri = parseMedia(valueAt(decoded, videoPath));
    if (uri != null) chosen = (uri, decoded);
  }
  // A line can be absent for one episode. Never attribute another line's
  // stream to it when the site explicitly forbids a first-choice fallback.
  if (chosen == null) throw const SourceFailure(SourceIssue.missing);
  final (url, declaration) = chosen;
  await reader.checkMedia(url, token);
  final referer = field(playCfg['referer']);
  return HlsStreamSource(
    id: road.id,
    name: '${entry.name} · ${road.name}',
    m3u8Url: url.toString(),
    sections: declaration is Map ? sourceSections(declaration) : const [],
    headers: {
      'User-Agent': entry.agent,
      'Referer': referer.isNotEmpty ? referer : '${entry.base.origin}/',
    },
  );
}

_Media? _embeddedMediaParam(Uri uri, {required bool hlsOnly}) {
  for (final param in const ['url', 'v', 'src', 'm3u8', 'play']) {
    final rawParam = uri.queryParameters[param]?.trim() ?? '';
    if (!rawParam.startsWith('https://')) continue;
    final embedded = _publicLink(rawParam.replaceAll(' ', '%20'), uri);
    if (embedded != null &&
        !_dash(embedded, null) &&
        isMediaUri(embedded) &&
        (!hlsOnly || _hls(embedded))) {
      return (
        uri: embedded,
        hls: _hls(embedded),
        tracks: const <SubtitleItem>[],
        sections: const <PlaybackSection>[],
      );
    }
  }
  return null;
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
  var url = initial;
  _Media? selected;
  var referer = entry.referer.isEmpty ? '${entry.base.origin}/' : entry.referer;
  final seen = <Uri>{};
  for (int depth = 0; depth < 3 && seen.add(url); depth++) {
    if (token.isCancelled) throw const SourceFailure(SourceIssue.cancelled);
    if (_dash(url, null)) throw unsupportedRule;
    if (isMediaUri(url)) {
      selected = (
        uri: url,
        hls: _hls(url),
        tracks: const <SubtitleItem>[],
        sections: const <PlaybackSection>[],
      );
      break;
    }
    selected = _embeddedMediaParam(url, hlsOnly: hlsOnly);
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
        sections: const <PlaybackSection>[],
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
    selected = _embeddedMediaParam(result.frame!, hlsOnly: hlsOnly);
    if (selected != null) break;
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
    sections: selected.sections,
  );
}
