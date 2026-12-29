import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart' show CancelToken;
import 'package:shiori/models/playback_sections.dart';
import 'package:shiori/services/player/episode_sections.dart';

typedef SkipLookup =
    Future<List<PlaybackSection>> Function(
      int malId,
      int episode,
      Duration duration,
      CancelToken cancel,
    );

/// Optional, read-only timings. Never pass playback addresses, account
/// headers, history or titles to the community service.
Future<List<PlaybackSection>> lookupAniSkip(
  int malId,
  int episode,
  Duration duration,
  CancelToken cancel,
) async {
  if (malId <= 0 ||
      episode <= 0 ||
      episode > 9999 ||
      duration < const Duration(minutes: 5) ||
      cancel.isCancelled) {
    return const [];
  }
  final client = HttpClient();
  unawaited(cancel.whenCancel.then((_) => client.close(force: true)));
  try {
    final uri = Uri.https('api.aniskip.com', '/v2/skip-times/$malId/$episode', {
      'types': ['op', 'ed'],
      'episodeLength': (duration.inMilliseconds / 1000).round().toString(),
    });
    Future<List<PlaybackSection>> request() async {
      final req = await client.getUrl(uri);
      req.followRedirects = false;
      req.headers.set(HttpHeaders.acceptHeader, 'application/json');
      final response = await req.close();
      const limit = 32768;
      if (response.statusCode != 200 || response.contentLength > limit) {
        return const [];
      }
      final bytes = <int>[];
      await for (final chunk in response) {
        if (bytes.length + chunk.length > limit) return const [];
        bytes.addAll(chunk);
      }
      return parseAniSkip(jsonDecode(utf8.decode(bytes)), duration);
    }

    return await request().timeout(const Duration(seconds: 4));
  } catch (_) {
    // A failed or blocked lookup never delays playback or affects failover.
    return const [];
  } finally {
    client.close(force: true);
  }
}

List<PlaybackSection> parseAniSkip(Object? data, Duration duration) {
  if (data is! Map || data['found'] != true) return const [];
  final rows = data['results'];
  if (rows is! List || rows.length > 16) return const [];
  final sections = <PlaybackSection>{};
  for (final row in rows) {
    if (row is! Map) continue;
    final kind = switch (row['skipType']) {
      'op' => SectionKind.opening,
      'ed' => SectionKind.ending,
      _ => null,
    };
    final length = row['episodeLength'];
    final times = row['interval'];
    if (kind == null || length is! num || times is! Map) continue;
    final recorded = mediaTime(length);
    // An episode can have a broadcast cut and a longer streaming cut.
    // Even entries in a single response may refer to different versions.
    if (recorded == null ||
        (recorded - duration).abs() > const Duration(seconds: 2)) {
      continue;
    }
    final a = times['startTime'];
    final b = times['endTime'];
    if (a is! num || b is! num) continue;
    final start = mediaTime(a);
    var end = mediaTime(b);
    if (start == null || end == null) continue;
    if (kind == SectionKind.ending &&
        end > duration &&
        end - duration <= const Duration(seconds: 2)) {
      end = duration;
    }
    final section = (
      kind: kind,
      start: start,
      end: end,
      source: SectionSource.community,
    );
    if (usableSection(section, duration)) sections.add(section);
  }
  return sections.toList();
}
