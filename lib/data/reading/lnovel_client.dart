import 'dart:async';
import 'dart:io' show HttpDate, HttpException;
import 'dart:typed_data' show BytesBuilder;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shiori/data/reading/lnovel_catalog.dart';

/// Reads lnovel's public, Simplified Chinese BiliNovel directory on demand.
/// https://github.com/yjl9903/lnovel/tree/main/apps/aidoku
/// Search terms, profile data and Bangumi/AniList IDs never leave the device.
class LNovelClient {
  LNovelClient({
    http.Client Function()? clientFactory,
    DateTime Function()? now,
  }) : _clientFactory = clientFactory ?? http.Client.new,
       _now = now ?? DateTime.now;

  final http.Client Function() _clientFactory;
  final DateTime Function() _now;
  DateTime? _retryAt;
  ({LNovelCatalog catalog, DateTime fetched})? _cache;
  Future<LNovelCatalog>? _pending;

  // The upstream directory currently advertises max-age=86400. Keep only the
  // parsed public fields in memory and let users request a fresh copy.
  Future<LNovelCatalog> catalog({bool refresh = false}) {
    if (_pending case final loading?) return loading;
    if (!refresh && _cache != null) {
      final age = _now().difference(_cache!.fetched);
      if (!age.isNegative && age < const Duration(days: 1)) {
        return Future.value(_cache!.catalog);
      }
    }
    return _pending = _load().whenComplete(() => _pending = null);
  }

  Future<LNovelCatalog> _load() async {
    final bytes = await _get('novels', 4 << 20);
    final catalog = await compute(
      LNovelCatalog.decode,
      bytes,
      debugLabel: 'Shiori.lnovelCatalog',
    );
    _cache = (catalog: catalog, fetched: _now());
    return catalog;
  }

  /// Recheck the chosen book, including deletion flags, before linking out.
  Future<LNovelDetails> details(LNovelBook book) async =>
      LNovelDetails.decode(await _get('novel/${book.id}', 512 << 10), book.id);

  Future<Uint8List> _get(String path, int limit) async {
    if (_retryAt?.isAfter(_now()) == true) throw LNovelFailure.limited;
    final client = _clientFactory();
    try {
      return await _read(
        client,
        path,
        limit,
      ).timeout(const Duration(seconds: 45));
    } on LNovelFailure {
      rethrow;
    } catch (_) {
      throw LNovelFailure.network;
    } finally {
      client.close();
    }
  }

  Future<Uint8List> _read(http.Client client, String path, int limit) async {
    final uri = Uri.https('lnovel.animes.garden', '/api/bili/$path');
    final request = http.Request('GET', uri)
      ..followRedirects = false
      ..headers.addAll(const {
        'Accept': 'application/json',
        'User-Agent': 'Shiori (https://github.com/SXP-Simon/shiori)',
      });
    final response = await client.send(request);
    final status = response.statusCode;
    final retry = response.headers['retry-after'];
    if (status == 429 || status == 503 && retry != null) {
      final until = _retryAfter(retry);
      if (_retryAt == null || until.isAfter(_retryAt!)) _retryAt = until;
      throw LNovelFailure.limited;
    }
    if (status == 404 || status == 410) throw LNovelFailure.unavailable;
    if (status != 200 || response.isRedirect) throw LNovelFailure.network;
    if ((response.contentLength ?? 0) > limit) {
      throw LNovelFailure.invalidResponse;
    }
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response.stream) {
      if (bytes.length + chunk.length > limit) {
        throw LNovelFailure.invalidResponse;
      }
      bytes.add(chunk);
    }
    return bytes.takeBytes();
  }

  ({DateTime until, Duration delay})? get retryWindow {
    final until = _retryAt;
    if (until == null) return null;
    final delay = until.difference(_now());
    return delay > Duration.zero ? (until: until, delay: delay) : null;
  }

  DateTime _retryAfter(String? value) {
    final now = _now();
    if (value != null) {
      final seconds = int.tryParse(value);
      if (seconds != null && seconds > 0 && seconds <= Duration.secondsPerDay) {
        return now.add(Duration(seconds: seconds));
      }
      try {
        final date = HttpDate.parse(value);
        if (date.isAfter(now) &&
            date.difference(now) <= const Duration(days: 1)) {
          return date;
        }
      } on HttpException {
        // Use the default cooldown for malformed headers.
      }
    }
    return now.add(const Duration(minutes: 1));
  }
}
