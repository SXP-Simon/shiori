import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'reading_title.dart';

part 'mangadex_models.dart';

enum MangaDexIssue { query, unavailable, limited, invalid, cancelled }

class MangaDexFailure implements Exception {
  const MangaDexFailure(this.issue);

  final MangaDexIssue issue;
}

/// Anonymous catalogue and chapter metadata only. Title IDs from trackers
/// are used locally for disambiguation, never sent to the provider.
/// https://api.mangadex.org/docs/2-limitations/
class MangaDexClient {
  MangaDexClient({http.Client? client})
    : _client = client ?? http.Client(),
      _quota = client == null ? _sharedQuota : _Quota();

  static final _sharedQuota = _Quota();
  final _Quota _quota;
  final http.Client _client;
  Completer<void>? _active;
  bool _closed = false;

  void cancel() {
    _active?.complete();
    _active = null;
  }

  void close() {
    if (_closed) return;
    _closed = true;
    cancel();
    _client.close();
  }

  Future<MangaDexPage<MangaDexTitle>> search(
    String query, {
    int? aniListId,
    int? malId,
    int offset = 0,
  }) async {
    final name = query.trim();
    if (!ReadingTitle.validQuery(name)) {
      throw const MangaDexFailure(MangaDexIssue.query);
    }
    final page = await _page(
      '/manga',
      {'title': name, 'includes[]': 'author'},
      offset: offset,
      limit: 20,
      parse: (row) => MangaDexTitle._parse(row, aniListId, malId),
    );
    // Preserve the provider's order inside each group. Multiple editions
    // can share a tracker ID. Always let the reader pick one.
    return MangaDexPage([
      for (final match in MangaDexMatch.values)
        ...page.items.where((title) => title.match == match),
    ], page.nextOffset);
  }

  Future<MangaDexPage<MangaDexChapter>> chapters(
    String mangaId, {
    required MangaDexLanguage language,
    String? chapter,
    bool newestFirst = false,
    int offset = 0,
  }) async {
    if (!_uuid.hasMatch(mangaId)) throw _invalid;
    final number = chapter == null
        ? null
        : MangaDexChapter.parseNumber(chapter);
    if (chapter != null && number == null) {
      throw const MangaDexFailure(MangaDexIssue.query);
    }
    final order = newestFirst ? 'desc' : 'asc';
    // Only /chapter accepts an exact number. Scope it to this edition and
    // check both the manga relationship and the number on the way back.
    return _page(
      number == null ? '/manga/$mangaId/feed' : '/chapter',
      {
        if (number != null) ...{'manga': mangaId, 'chapter': number},
        'translatedLanguage[]': language.codes,
        'includes[]': 'scanlation_group',
        'order[volume]': order,
        'order[chapter]': order,
      },
      offset: offset,
      limit: 50,
      parse: (row) {
        final item = MangaDexChapter._parse(row, mangaId, language);
        if (number != null && item?.number != number) return null;
        return item;
      },
    );
  }

  Future<MangaDexPage<T>> _page<T>(
    String path,
    Map<String, Object> parameters, {
    required int offset,
    required int limit,
    required T? Function(Map row) parse,
  }) async {
    if (offset < 0 || offset + limit > 10000) throw _invalid;
    if (_closed) throw _cancelled;
    final uri = Uri.https('api.mangadex.org', path, {
      ...parameters,
      'contentRating[]': 'safe',
      'limit': '$limit',
      'offset': '$offset',
    });
    cancel();
    final stop = _active = Completer<void>();
    try {
      final response = await Future.any<Map>([
        _fetch(uri, stop),
        stop.future.then<Map>((_) => throw _cancelled),
      ]).timeout(const Duration(seconds: 15));
      if (stop.isCompleted) throw _cancelled;
      final data = response['data'];
      final total = response['total'];
      if (response['result'] != 'ok' ||
          response['response'] != 'collection' ||
          data is! List ||
          data.length > limit ||
          response['offset'] != offset ||
          response['limit'] != limit ||
          total is! int ||
          total < 0) {
        throw _invalid;
      }
      // Pagination precedes availability and safety filtering.
      final next = offset + limit;
      return MangaDexPage(
        data.whereType<Map>().map(parse).whereType<T>().toList(),
        next < total && next + limit <= 10000 ? next : null,
      );
    } on MangaDexFailure {
      rethrow;
    } on FormatException {
      throw _invalid;
    } catch (_) {
      // Do not surface raw transport errors, request URLs or search text.
      throw stop.isCompleted ? _cancelled : _unavailable;
    } finally {
      if (identical(stop, _active)) cancel();
    }
  }

  Future<Map> _fetch(Uri uri, Completer<void> stop) async {
    await _quota.wait(stop);
    if (stop.isCompleted) throw _cancelled;
    final request = http.AbortableRequest('GET', uri, abortTrigger: stop.future)
      ..followRedirects = false
      ..maxRedirects = 0
      ..headers.addAll({
        'Accept': 'application/json',
        'User-Agent': 'Shiori (https://github.com/SXP-Simon/shiori)',
      });
    final response = await _client.send(request);
    if (response.statusCode == 429) {
      _quota.pause(response.headers);
      throw _limited;
    }
    if (response.statusCode != 200 || response.isRedirect) throw _unavailable;
    const maxBytes = 2 * 1024 * 1024;
    if ((response.contentLength ?? 0) > maxBytes) throw _invalid;
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response.stream) {
      if (bytes.length + chunk.length > maxBytes) throw _invalid;
      bytes.add(chunk);
    }
    final value = jsonDecode(utf8.decode(bytes.takeBytes()));
    if (value is! Map) throw _invalid;
    return value;
  }
}

const _cancelled = MangaDexFailure(MangaDexIssue.cancelled);
const _invalid = MangaDexFailure(MangaDexIssue.invalid);
const _unavailable = MangaDexFailure(MangaDexIssue.unavailable);
const _limited = MangaDexFailure(MangaDexIssue.limited);

/// Share the allowance across screens. Do not retry a rate-limited request.
class _Quota {
  DateTime? _next, _retryAt;

  Future<void> _turn = Future.value();

  Future<void> wait(Completer<void> stop) async {
    final before = _turn;
    final done = Completer<void>();
    _turn = done.future;
    try {
      await before;
      if (stop.isCompleted) throw _cancelled;
      final now = DateTime.now();
      if (_retryAt?.isAfter(now) == true) throw _limited;
      final wait = _next?.difference(now) ?? Duration.zero;
      if (wait > Duration.zero) {
        // Superseded searches should neither spend nor queue another slot.
        final ready = Completer<void>();
        final timer = Timer(wait, ready.complete);
        await Future.any([ready.future, stop.future]);
        timer.cancel();
        if (stop.isCompleted) throw _cancelled;
        if (_retryAt?.isAfter(DateTime.now()) == true) throw _limited;
      }
      _next = DateTime.now().add(const Duration(milliseconds: 250));
    } finally {
      done.complete();
    }
  }

  void pause(Map<String, String> headers) {
    int seconds(String key) => int.tryParse(headers[key] ?? '') ?? 0;
    final now = DateTime.now();
    final reset =
        seconds('x-ratelimit-retry-after') - now.millisecondsSinceEpoch ~/ 1000;
    final delay = seconds('retry-after');
    final wait = reset > delay ? reset : delay;
    final until = now.add(
      Duration(seconds: wait > 0 && wait <= 86400 ? wait : 60),
    );
    if (_retryAt == null || until.isAfter(_retryAt!)) _retryAt = until;
  }
}
