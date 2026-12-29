import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

import 'local_book_picker.dart';
import 'reading_title.dart';

enum KomgaFailure implements Exception {
  address,
  key,
  unauthorized,
  permission,
  query,
  unavailable,
  invalid,
  changed,
  unsupported,
  tooLarge,
  cancelled,
}

enum KomgaSearch { series, books }

typedef KomgaPage = ({List<KomgaEntry> items, int? nextPage});

sealed class KomgaEntry {
  const KomgaEntry._(this._session, this.id, this.title);

  final Object _session;
  final String id, title;
}

final class KomgaSeries extends KomgaEntry {
  const KomgaSeries._(super.session, super.id, super.title, this.count)
    : super._();

  final int count;
}

final class KomgaBook extends KomgaEntry {
  const KomgaBook._(
    super.session,
    super.id,
    super.title,
    this.series,
    this.number,
    this.format,
    this.sizeBytes,
  ) : super._();

  final String series, number;
  final LocalBookFormat? format;
  final int sizeBytes;

  KomgaFailure? get blocked {
    final type = format;
    if (type == null) return KomgaFailure.unsupported;
    if (sizeBytes > type.maxBytes) return KomgaFailure.tooLarge;
    return null;
  }
}

/// A single, user-specified Komga session. Use only the REST API's read
/// operations. Do not use server-supplied URLs, even for covers or files.
/// https://komga.org/docs/openapi/komga-api/
class KomgaClient {
  KomgaClient({
    required String address,
    required String apiKey,
    http.Client? client,
  }) : _base = _address(address, apiKey),
       _key = _credential(apiKey),
       _client =
           client ??
           IOClient(
             HttpClient()
               ..connectionTimeout = const Duration(seconds: 12)
               ..autoUncompress = false
               ..findProxy = (_) => 'DIRECT',
           );

  final Uri _base;
  final http.Client _client;
  final _session = Object();
  String? _key;
  bool _verified = false;
  Completer<void>? _pending;

  String get host => _base.authority;

  // Allow private hosts and an optional reverse-proxy prefix. Check the
  // original path before Uri can normalize away dot segments.
  static Uri _address(String input, String key) {
    final text = input.trim();
    final syntax = RegExp(
      r'^https://(?:[a-z0-9.-]+|\[[a-f0-9:]+\])(?::[1-9][0-9]{0,4})?(?:/[a-z0-9._~-]+)*/?$',
      caseSensitive: false,
    );
    if (text.length > 1024 ||
        (key.length >= 8 && text.contains(key)) ||
        !syntax.hasMatch(text) ||
        text.split('/').any((part) => part == '.' || part == '..')) {
      throw KomgaFailure.address;
    }
    final uri = Uri.tryParse(text);
    if (uri == null || uri.host.length > 253 || uri.port > 65535) {
      throw KomgaFailure.address;
    }
    final label = RegExp(r'^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$');
    if (InternetAddress.tryParse(uri.host) == null &&
        (RegExp(r'^[0-9.]+$').hasMatch(uri.host) ||
            !uri.host.split('.').every(label.hasMatch))) {
      throw KomgaFailure.address;
    }
    return uri.replace(path: uri.path.replaceFirst(RegExp(r'/$'), ''));
  }

  static String _credential(String input) {
    if (!RegExp(r'^[A-Za-z0-9_-]{8,256}$').hasMatch(input)) {
      throw KomgaFailure.key;
    }
    return input;
  }

  void cancel() {
    _pending?.complete();
    _pending = null;
  }

  void close() {
    if (_key == null) return;
    _key = null;
    cancel();
    _client.close();
  }

  /// A streaming-only account is not allowed to open the complete file.
  /// Verify permissions before the first title can be sent.
  Future<void> verify() async {
    _verified = false;
    final profile = await _json('v2/users/me');
    final roles = profile['roles'];
    if (roles is! List) throw KomgaFailure.invalid;
    if (!roles.contains('FILE_DOWNLOAD')) throw KomgaFailure.permission;
    _verified = true;
  }

  Future<KomgaPage> search(
    String query, {
    required KomgaSearch scope,
    int page = 0,
  }) async {
    final text = query.trim();
    final key = _key;
    if (key == null) throw KomgaFailure.cancelled;
    if (!ReadingTitle.validQuery(text) || text.contains(key)) {
      throw KomgaFailure.query;
    }
    return _list(scope, page, text: text);
  }

  Future<KomgaPage> volumes(KomgaSeries series, {int page = 0}) async {
    if (!identical(series._session, _session)) throw KomgaFailure.invalid;
    return _list(KomgaSearch.books, page, series: series);
  }

  Future<KomgaPage> _list(
    KomgaSearch scope,
    int page, {
    String? text,
    KomgaSeries? series,
  }) async {
    const limit = 20;
    if (page < 0 || page > 0x7fffffff ~/ limit) throw KomgaFailure.invalid;
    const present = {
      'deleted': {'operator': 'isFalse'},
    };
    final data = await _json(
      'v1/${scope.name}/list',
      parameters: {
        'page': '$page',
        'size': '$limit',
        if (series != null) 'sort': 'metadata.numberSort,asc',
      },
      body: {
        'fullTextSearch': ?text,
        'condition': series == null
            ? present
            : {
                'allOf': [
                  present,
                  {
                    'seriesId': {'operator': 'is', 'value': series.id},
                  },
                ],
              },
      },
    );
    final rows = data['content'];
    final last = data['last'];
    if (rows is! List ||
        rows.length > limit ||
        data['number'] != page ||
        data['size'] != limit ||
        last is! bool ||
        data['numberOfElements'] != rows.length) {
      throw KomgaFailure.invalid;
    }
    return (
      items: [
        for (final row in rows.whereType<Map>()) ?_entry(row, scope, series),
      ],
      nextPage: last ? null : page + 1,
    );
  }

  static final _id = RegExp(r'^[a-zA-Z0-9_-]{1,96}$');
  static String _text(Object? value) => value is String && value.length <= 512
      ? value
            .replaceAll(
              RegExp(r'[\x00-\x1f\x7f\u202a-\u202e\u2066-\u2069]'),
              ' ',
            )
            .trim()
      : '';

  static LocalBookFormat? _format(Object? mime) => switch (mime) {
    'application/epub+zip' => LocalBookFormat.epub,
    'application/zip' ||
    'application/vnd.comicbook+zip' ||
    'application/x-cbz' => LocalBookFormat.cbz,
    _ => null,
  };

  // The DTO calls its opaque local filename or server path 'url'. Never
  // dereference it. Refuse links even when they claim to be same-origin.
  static bool _isLink(Object? value) {
    if (value is! String) return false;
    final path = value.trim();
    return !RegExp(r'^[a-zA-Z]:[/\\]').hasMatch(path) &&
        RegExp(r'^(?:[a-zA-Z][a-zA-Z0-9+.-]*:|[/\\]{2})').hasMatch(path);
  }

  KomgaEntry? _entry(Map row, KomgaSearch scope, KomgaSeries? series) {
    final id = row['id'];
    final meta = row['metadata'];
    if (id is! String ||
        !_id.hasMatch(id) ||
        row['deleted'] != false ||
        _isLink(row['url']) ||
        meta is! Map) {
      return null;
    }
    var title = _text(meta['title']);
    if (title.isEmpty) title = _text(row['name']);
    if (title.isEmpty) return null;
    if (scope == KomgaSearch.series) {
      final count = row['booksCount'];
      return count is int && count > 0
          ? KomgaSeries._(_session, id, title, count)
          : null;
    }
    final media = row['media'];
    final size = row['sizeBytes'];
    if (media is! Map ||
        size is! int ||
        size <= 0 ||
        (series != null && row['seriesId'] != series.id)) {
      return null;
    }
    final format = media['status'] == 'READY'
        ? _format(media['mediaType'])
        : null;
    return KomgaBook._(
      _session,
      id,
      title,
      _text(row['seriesTitle']),
      _text(meta['number']),
      format,
      size,
    );
  }

  Future<Uint8List> download(
    KomgaBook book, {
    void Function(double)? progress,
  }) async {
    if (!identical(book._session, _session)) throw KomgaFailure.invalid;
    if (book.blocked case final reason?) throw reason;
    return _request('v1/books/${book.id}/file', book: book, progress: progress);
  }

  Future<Map> _json(
    String path, {
    Map<String, String>? parameters,
    Map<String, Object>? body,
  }) async {
    final bytes = await _request(path, parameters: parameters, body: body);
    try {
      final decoded = jsonDecode(utf8.decode(bytes));
      if (decoded is Map) return decoded;
    } catch (_) {
      // Never echo the server response, connection details or query.
    }
    throw KomgaFailure.invalid;
  }

  Future<Uint8List> _request(
    String path, {
    Map<String, String>? parameters,
    Map<String, Object>? body,
    KomgaBook? book,
    void Function(double)? progress,
  }) async {
    final key = _key;
    if (key == null) throw KomgaFailure.cancelled;
    if (!_verified && path != 'v2/users/me') throw KomgaFailure.permission;
    final uri = _base.replace(
      path: '${_base.path}/api/$path',
      queryParameters: parameters,
    );
    cancel();
    final stop = _pending = Completer<void>();
    try {
      final request =
          http.AbortableRequest(
              body == null ? 'GET' : 'POST',
              uri,
              abortTrigger: stop.future,
            )
            ..followRedirects = false
            ..maxRedirects = 0
            ..headers.addAll({
              'X-API-Key': key,
              'Accept': book == null ? 'application/json' : '*/*',
              'Accept-Encoding': 'identity',
              'Cache-Control': 'no-store',
            });
      if (body != null) {
        request.headers['Content-Type'] = 'application/json';
        request.bodyBytes = utf8.encode(jsonEncode(body));
      }
      final bytes = await Future.any<Uint8List>([
        _fetch(request, stop, book, progress),
        stop.future.then<Uint8List>((_) => throw KomgaFailure.cancelled),
      ]).timeout(Duration(seconds: book == null ? 15 : 90));
      if (stop.isCompleted) throw KomgaFailure.cancelled;
      return bytes;
    } on KomgaFailure catch (error) {
      if (error == KomgaFailure.unauthorized ||
          error == KomgaFailure.permission) {
        _verified = false;
      }
      rethrow;
    } catch (_) {
      throw stop.isCompleted
          ? KomgaFailure.cancelled
          : KomgaFailure.unavailable;
    } finally {
      if (identical(_pending, stop)) cancel();
    }
  }

  Future<Uint8List> _fetch(
    http.Request request,
    Completer<void> stop,
    KomgaBook? book,
    void Function(double)? progress,
  ) async {
    final response = await _client.send(request);
    if (stop.isCompleted) throw KomgaFailure.cancelled;
    if (response.statusCode == 401) throw KomgaFailure.unauthorized;
    if (response.statusCode == 403) throw KomgaFailure.permission;
    if (response.statusCode == 404 && book != null) throw KomgaFailure.changed;
    if (response.statusCode != 200 || response.isRedirect) {
      throw KomgaFailure.unavailable;
    }
    final mime = response.headers['content-type']
        ?.split(';')
        .first
        .trim()
        .toLowerCase();
    final encoding = response.headers['content-encoding'];
    if (encoding != null && encoding != 'identity') throw KomgaFailure.invalid;
    if (book == null
        ? mime != 'application/json'
        : mime != 'application/octet-stream' && _format(mime) != book.format) {
      throw KomgaFailure.invalid;
    }
    final max = book?.format?.maxBytes ?? 1 << 20;
    final length = response.contentLength;
    if (length != null && length > max) throw KomgaFailure.tooLarge;
    if (length != null && book != null && length != book.sizeBytes) {
      throw KomgaFailure.changed;
    }
    // Allocate the announced size once. Enforce the cap even on a chunked
    // response and reject a file changed since the confirmation screen.
    final bytes = Uint8List(book?.sizeBytes ?? length ?? max);
    int received = 0;
    await for (final chunk in response.stream) {
      if (stop.isCompleted) throw KomgaFailure.cancelled;
      final next = received + chunk.length;
      if (next > max) throw KomgaFailure.tooLarge;
      if (next > bytes.length) throw KomgaFailure.changed;
      bytes.setRange(received, next, chunk);
      received = next;
      if (book != null) progress?.call(received / bytes.length);
    }
    if ((book != null || length != null) && received != bytes.length) {
      throw KomgaFailure.changed;
    }
    if (book != null &&
        (received < 4 ||
            bytes[0] != 80 ||
            bytes[1] != 75 ||
            bytes[2] != 3 ||
            bytes[3] != 4)) {
      throw KomgaFailure.invalid;
    }
    return Uint8List.sublistView(bytes, 0, received);
  }
}
