/// Small, opt-in integration check. Never run by Flutter's offline tests.
library;

import 'dart:io';

import 'package:dio/dio.dart';
import 'package:shiori/data/anilist/anilist_client.dart';
import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/l10n/localized_error.dart';
import 'package:shiori/models/schedule_period.dart';

Future<void> main() async {
  final dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 12),
      receiveTimeout: const Duration(seconds: 18),
      headers: {
        'User-Agent': 'Shiori public API check (github.com/umbrae-lab/shiori)',
      },
    ),
  );
  var requests = 0;
  dio.interceptors.add(
    InterceptorsWrapper(
      onRequest: (request, handler) {
        final query = (request.data as Map)['query'] as String;
        if (++requests > 6 ||
            request.uri.toString() != AniListClient.endpoint ||
            request.headers.keys.any(
              (k) => k.toLowerCase() == 'authorization',
            ) ||
            !query.trimLeft().startsWith('query ') ||
            query.contains('resetNotificationCount')) {
          handler.reject(DioException(requestOptions: request));
          return;
        }
        handler.next(request);
      },
    ),
  );
  final api = AniListClient(dio: dio);
  Future<void> check(String name, Future<bool> Function() verify) async {
    if (requests > 0) await Future<void>.delayed(const Duration(seconds: 2));
    try {
      if (!await verify()) throw StateError('Incomplete public response');
      stdout.writeln('PASS $name');
    } on LocalizedStateError catch (e) {
      stderr.writeln('FAIL $name — ${e.english}');
      exitCode = 1;
    } catch (e) {
      stderr.writeln('FAIL $name — ${e.runtimeType}');
      exitCode = 1;
    }
  }

  try {
    await check('catalog and credits', () async {
      final info = await api.fetchMedia(id: 1, includeRichDetails: true);
      return info != null && info.id == 1 && info.bestTitle.isNotEmpty;
    });
    await check('seasonal home as a guest', () async {
      final today = DateTime.now().toUtc().add(const Duration(hours: 9));
      final page = await api.homeMetadata(
        year: today.year,
        season: AnimeSeason.fromMonth(today.month).aniListName,
      );
      return page.recent.isEmpty &&
          page.season.isNotEmpty &&
          page.season.every(
            (m) => m.id > 0 && !m.isAdult && m.seasonYear == today.year,
          );
    });
    await check('public airing schedule', () async {
      final now = DateTime.now();
      final page = await api.fetchAiringCalendar(from: now);
      return page.items.every(
        (row) => row.media.id > 0 && row.localTime.isAfter(now),
      );
    });
    // Follow an existing public review instead of hard-coding a user's ID.
    // No authenticated viewer. Do not log or retain any user information.
    int? reviewer;
    await check('public reviews', () async {
      final reviews = await api.fetchReviews(mediaId: 1);
      reviewer = reviews.items
          .where((review) => !review.isPrivate && (review.author?.id ?? 0) > 0)
          .firstOrNull
          ?.author
          ?.id;
      return reviewer != null;
    });
    final userId = reviewer;
    if (userId == null) return;
    await check('public profile', () async {
      final profile = await api.fetchUserProfile(id: userId);
      return profile.user.id == userId && profile.user.name.isNotEmpty;
    });
    await check('aggregate statistics', () async {
      final stats = await api.fetchUserStatistics(userId: userId);
      return stats.containsKey(AniListKind.anime) &&
          stats.containsKey(AniListKind.manga);
    });
  } finally {
    dio.close(force: true);
  }
}
