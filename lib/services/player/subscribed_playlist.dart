import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:shiori/data/sources/source_http.dart';
import 'package:shiori/data/sources/source_models.dart';
import 'package:shiori/models/playback_sections.dart';
import 'package:shiori/services/player/episode_sections.dart';

/// A playlist can refer only to resources explicitly accepted by this parser.
/// There is no way to put a remote URL in a request to the loopback server.
enum MediaPart { root, playlist, segment, byteRange, init, key }

typedef PlaylistLink =
    String Function(Uri remote, MediaPart part, {required bool encrypted});
typedef PlaylistData = ({Uint8List bytes, bool live});

const _bad = SourceFailure(SourceIssue.invalid);
const _unsafe = SourceFailure(SourceIssue.blocked);
const _unsupported = SourceFailure(SourceIssue.unsupported);

// No URL-bearing attributes in these tags. Unrecognized EXT-X extensions
// are not passed through to a player that may know how to follow their URLs.
const _flags = {
  '#EXT-X-DISCONTINUITY',
  '#EXT-X-ENDLIST',
  '#EXT-X-INDEPENDENT-SEGMENTS',
  '#EXT-X-I-FRAMES-ONLY',
  '#EXT-X-GAP',
};
const _scalar = {
  '#EXT-X-VERSION',
  '#EXT-X-TARGETDURATION',
  '#EXT-X-MEDIA-SEQUENCE',
  '#EXT-X-DISCONTINUITY-SEQUENCE',
  '#EXT-X-PLAYLIST-TYPE',
  '#EXT-X-ALLOW-CACHE',
  '#EXT-X-PROGRAM-DATE-TIME',
  '#EXT-X-BITRATE',
  '#EXT-X-BYTERANGE',
};
const _attributeTags = {
  '#EXT-X-START',
  '#EXT-X-MEDIA',
  '#EXT-X-STREAM-INF',
  '#EXT-X-I-FRAME-STREAM-INF',
  '#EXT-X-KEY',
  '#EXT-X-SESSION-KEY',
  '#EXT-X-MAP',
  '#EXT-X-PART',
  '#EXT-X-PART-INF',
  '#EXT-X-PRELOAD-HINT',
  '#EXT-X-RENDITION-REPORT',
  '#EXT-X-SERVER-CONTROL',
  '#EXT-X-SKIP',
  '#EXT-X-DATERANGE',
};

final _controls = RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F\x7F]');
final _plainValue = RegExp(r'^[A-Za-z0-9_@.+\-]+$');
final _scalarValue = RegExp(r'^[A-Za-z0-9_@.:+\-]+$');
final _name = RegExp(r'[A-Z0-9\-]+=');
final _duration = RegExp(r'^[0-9]{1,9}(?:\.[0-9]{1,12})?$');

/// Parse the complete attribute list, including quoted CODECS with commas.
/// Reject duplicate keys and escapes rather than rely on two parsers agreeing.
Map<String, String> _attributes(String value) {
  final fields = <String, String>{};
  var position = 0;
  while (position < value.length) {
    while (position < value.length && value[position] == ' ') {
      position++;
    }
    final match = _name.matchAsPrefix(value, position);
    if (match == null) throw _bad;
    final key = value.substring(position, match.end - 1);
    if (fields.containsKey(key) || fields.length >= 64 || key.length > 80) {
      throw _bad;
    }
    position = match.end;
    if (position >= value.length) throw _bad;
    if (value[position] == '"') {
      final end = value.indexOf('"', position + 1);
      if (end < 0) throw _bad;
      fields[key] = value.substring(position, end + 1);
      position = end + 1;
    } else {
      final comma = value.indexOf(',', position);
      final end = comma < 0 ? value.length : comma;
      final data = value.substring(position, end).trimRight();
      if (!_plainValue.hasMatch(data)) throw _bad;
      fields[key] = data;
      position = end;
    }
    while (position < value.length && value[position] == ' ') {
      position++;
    }
    if (position >= value.length) break;
    if (value[position] != ',' || ++position == value.length) throw _bad;
  }
  if (fields.isEmpty) throw _bad;
  return fields;
}

/// Read back a sanitized date range, including quotes around commas.
Map<String, String> dateRangeFields(String text) {
  try {
    return _attributes(text).map(
      (key, value) => MapEntry(
        key,
        value.startsWith('"') ? value.substring(1, value.length - 1) : value,
      ),
    );
  } on SourceFailure {
    return const {};
  }
}

/// Convert an HLS master or media playlist into a closed set of local URLs.
/// No raw directives, filenames or stream addresses are sent on to libmpv.
PlaylistData rewriteSubscribedPlaylist(
  Uint8List data,
  Uri base,
  PlaylistLink link,
) {
  if (data.length > PublicSourceReader.maxBytes) throw _bad;
  final input = utf8.decode(data);
  if (_controls.hasMatch(input) ||
      input.contains(r'\') ||
      input.contains(r'{$')) {
    throw _unsafe;
  }
  final lines = LineSplitter.split(input).iterator;
  if (!lines.moveNext() || lines.current.trim() != '#EXTM3U') throw _bad;
  final output = StringBuffer('#EXTM3U\n');
  var master = false, media = false, ended = false, encrypted = false;
  var count = 0;
  MediaPart? next;
  bool byteRange = false;
  String route(String value, MediaPart part) {
    if (value.isEmpty ||
        value.startsWith('#') ||
        value.contains('"') ||
        value.contains("'")) {
      throw _unsafe;
    }
    final remote = publicSourceUri(value, base: base);
    if (remote == base && part == MediaPart.playlist) throw _bad;
    return link(
      remote,
      part,
      encrypted:
          encrypted &&
          (part == MediaPart.segment ||
              part == MediaPart.byteRange ||
              part == MediaPart.init),
    );
  }

  var lineCount = 0;
  while (lines.moveNext()) {
    if (++lineCount > 64000) throw _bad;
    final line = lines.current.trim();
    if (line.isEmpty) continue;
    if (line.length > 8192 || output.length > PublicSourceReader.maxBytes * 2) {
      throw _bad;
    }
    if (!line.startsWith('#')) {
      final type = next;
      if (type == null) throw _unsafe;
      output.writeln(
        route(
          line,
          byteRange && type == MediaPart.segment ? MediaPart.byteRange : type,
        ),
      );
      byteRange = false;
      next = null;
      count++;
      continue;
    }
    final colon = line.indexOf(':');
    final tag = colon < 0 ? line : line.substring(0, colon);
    final value = colon < 0 ? '' : line.substring(colon + 1);
    if (tag == '#EXTINF') {
      if (next != null || master) throw _bad;
      final comma = value.indexOf(',');
      final duration = (comma < 0 ? value : value.substring(0, comma)).trim();
      if (!_duration.hasMatch(duration)) throw _bad;
      media = true;
      next = MediaPart.segment;
      // Keep only a recognized, canonical label. Titles may contain URLs.
      final title = comma < 0 ? '' : value.substring(comma + 1);
      final label = switch (sectionLabel(title)) {
        SectionKind.opening => 'OP',
        SectionKind.ending => 'ED',
        _ => '',
      };
      output.writeln('#EXTINF:$duration,$label');
      continue;
    }
    // Never forward arbitrary SCTE payloads or attributes to the player.
    // Retain only a paired marker's numeric duration for VOD inspection.
    if (tag == '#EXT-X-CUE-OUT' ||
        tag == '#EXT-X-CUE-IN' ||
        tag == '#EXT-X-CUE-OUT-CONT' ||
        tag == '#EXT-OATCLS-SCTE35' ||
        tag == '#EXT-X-SCTE35') {
      if (value.contains('://') ||
          value.contains('URI=') ||
          value.contains('URL=')) {
        throw _unsafe;
      }
      if (tag == '#EXT-X-CUE-OUT') {
        final length = value.startsWith('DURATION=')
            ? value.substring(9)
            : value;
        output.writeln(_duration.hasMatch(length) ? '$tag:$length' : tag);
      } else if (tag == '#EXT-X-CUE-IN') {
        output.writeln(tag);
      }
      continue;
    }
    if (_flags.contains(tag)) {
      if (colon >= 0) throw _bad;
      if (tag == '#EXT-X-ENDLIST') ended = true;
      output.writeln(tag);
      continue;
    }
    if (_scalar.contains(tag)) {
      if (tag == '#EXT-X-BYTERANGE') byteRange = true;
      if (!_scalarValue.hasMatch(value)) throw _bad;
      output.writeln('$tag:$value');
      continue;
    }
    if (!_attributeTags.contains(tag)) {
      if (tag.startsWith('#EXT')) throw _unsupported;
      continue; // Ordinary comments are not needed by the decoder.
    }

    final attrs = _attributes(value);
    for (final entry in attrs.entries) {
      if (entry.key != 'URI' &&
          (entry.key.contains('URI') ||
              entry.key.contains('URL') ||
              entry.value.contains('://'))) {
        throw _unsafe;
      }
    }
    MediaPart? part;
    switch (tag) {
      case '#EXT-X-STREAM-INF':
        if (next != null || media) throw _bad;
        master = true;
        next = MediaPart.playlist;
      case '#EXT-X-MEDIA':
      case '#EXT-X-I-FRAME-STREAM-INF':
        if (media) throw _bad;
        master = true;
        if (tag == '#EXT-X-I-FRAME-STREAM-INF' || attrs.containsKey('URI')) {
          part = MediaPart.playlist;
        }
      case '#EXT-X-KEY':
      case '#EXT-X-SESSION-KEY':
        final method = attrs['METHOD'];
        if (tag == '#EXT-X-KEY') encrypted = method != 'NONE';
        if (method == 'AES-128') {
          if (attrs['KEYFORMAT'] != null &&
              attrs['KEYFORMAT'] != '"identity"') {
            throw _unsupported;
          }
          part = MediaPart.key;
        } else if (method != 'NONE' || tag == '#EXT-X-SESSION-KEY') {
          // Never follow license/key-system URLs or try to handle DRM.
          throw _unsupported;
        }
      case '#EXT-X-MAP':
        part = MediaPart.init;
      case '#EXT-X-PART':
        if (master) throw _bad;
        media = true;
        count++;
        part = MediaPart.segment;
      case '#EXT-X-PRELOAD-HINT':
        part = switch (attrs['TYPE']) {
          'MAP' => MediaPart.init,
          'PART' => MediaPart.segment,
          _ => throw _unsupported,
        };
      case '#EXT-X-RENDITION-REPORT':
        part = MediaPart.playlist;
    }
    if (part == MediaPart.segment &&
        (attrs.containsKey('BYTERANGE') ||
            attrs.containsKey('BYTERANGE-START'))) {
      part = MediaPart.byteRange;
    }
    final uri = attrs['URI'];
    if (part != null) {
      if (uri == null ||
          uri.length < 3 ||
          !uri.startsWith('"') ||
          !uri.endsWith('"')) {
        throw _bad;
      }
      attrs['URI'] = '"${route(uri.substring(1, uri.length - 1), part)}"';
    } else if (uri != null) {
      throw _unsafe;
    }
    output.writeln(
      '$tag:${attrs.entries.map((e) => "${e.key}=${e.value}").join(",")}',
    );
  }
  if (count == 0 || next != null || master == media) throw _bad;
  return (bytes: utf8.encode(output.toString()), live: media && !ended);
}

bool _startsWithBytes(Uint8List data, List<int> prefix, [int offset = 0]) {
  if (data.length < offset + prefix.length) return false;
  for (var i = 0; i < prefix.length; i++) {
    if (data[offset + i] != prefix[i]) return false;
  }
  return true;
}

bool _hasImageHeader(Uint8List data) =>
    _startsWithBytes(data, const [
      0x89,
      0x50,
      0x4e,
      0x47,
      0x0d,
      0x0a,
      0x1a,
      0x0a,
    ]) || // PNG
    _startsWithBytes(data, const [0xff, 0xd8, 0xff]) || // JPEG
    _startsWithBytes(data, const [
      0x47,
      0x49,
      0x46,
      0x38,
      0x37,
      0x61,
    ]) || // GIF87a
    _startsWithBytes(data, const [
      0x47,
      0x49,
      0x46,
      0x38,
      0x39,
      0x61,
    ]) || // GIF89a
    _startsWithBytes(data, const [0x42, 0x4d]) || // BMP
    (_startsWithBytes(data, const [0x52, 0x49, 0x46, 0x46]) &&
        _startsWithBytes(data, const [0x57, 0x45, 0x42, 0x50], 8)) || // WEBP
    // A 256-byte ISO media box also starts with 00 00 01 00. An ICO's
    // 16-bit image count cannot be a four-character ISO box type.
    (_startsWithBytes(data, const [0x00, 0x00, 0x01, 0x00]) &&
        data.length >= 6 &&
        data[5] < 32); // ICO

const _packet = 188;
const _maxHeader = 16 * 1024;

bool _hasPackets(Uint8List bytes, int at) =>
    at + 3 * _packet <= bytes.length &&
    bytes[at] == 0x47 &&
    bytes[at + _packet] == 0x47 &&
    bytes[at + 2 * _packet] == 0x47;

/// Returns the byte offset of an MPEG-TS stream (0 for normal TS, >0 when
/// preceded by a fake PNG/JPG/GIF/BMP/WEBP/ICO header). Returns null when the
/// buffer is neither plain MPEG-TS nor a known image-disguised TS segment.
int? findDisguisedMpegTsOffset(Uint8List data) {
  // GIF also starts with G (0x47). Do not let bytes within the image
  // masquerade as a plain TS header.
  if (!_hasImageHeader(data)) return _hasPackets(data, 0) ? 0 : null;
  final limit = (data.length - 3 * _packet).clamp(0, _maxHeader);
  for (var i = 1; i <= limit; i++) {
    if (_hasPackets(data, i)) return i;
  }
  return null;
}

/// Inspect the same bounded prefix for playback and offline storage. Only
/// image-prefixed clear segments need extra bytes. Keep the rest of the last
/// socket chunk and let the caller stream the remainder with backpressure.
Future<({Uint8List bytes, int removed})> readMediaPrefix(
  StreamIterator<List<int>> cursor, {
  required bool inspectTs,
  Future<bool> Function()? next,
}) async {
  final advance = next ?? cursor.moveNext;
  final head = BytesBuilder(copy: false);
  Future<Uint8List> read(int limit) async {
    while (head.length < limit && await advance()) {
      head.add(cursor.current);
    }
    return head.takeBytes();
  }

  var data = await read(384);
  if (!inspectTs || !_hasImageHeader(data)) return (bytes: data, removed: 0);
  for (final cap in const [4096 + 3 * _packet, _maxHeader + 3 * _packet]) {
    if (data.length < cap) {
      head.add(data);
      data = await read(cap);
    }
    final offset = findDisguisedMpegTsOffset(data);
    if (offset != null) {
      return (bytes: Uint8List.sublistView(data, offset), removed: offset);
    }
    if (data.length < cap) break;
  }
  throw _unsupported;
}
