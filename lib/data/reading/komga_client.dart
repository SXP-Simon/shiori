import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// Cooperative cancellation token for bounded Komga book downloads.
class KomgaCancelToken {
  bool _cancelled = false;
  final List<VoidCallback> _listeners = [];

  bool get isCancelled => _cancelled;

  void addListener(VoidCallback listener) {
    if (_cancelled) {
      listener();
      return;
    }
    _listeners.add(listener);
  }

  void removeListener(VoidCallback listener) {
    _listeners.remove(listener);
  }

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    final copy = List<VoidCallback>.of(_listeners);
    _listeners.clear();
    for (final listener in copy) {
      listener();
    }
  }
}

/// Validation failures for a user-supplied Komga server origin.
enum KomgaOriginError {
  empty,
  invalidUrl,
  invalidScheme,
  credentialsInUrl,
  queryOrFragmentNotAllowed,
  invalidPath,
  remoteHttpNotAllowed,
}

/// A validated, normalized Komga server origin (scheme, host, non-default port).
class KomgaOrigin {
  const KomgaOrigin._({
    required this.value,
    required this.uri,
    required this.isLocalHttp,
  });

  /// Canonical origin string without a trailing slash (e.g. `https://komga.example`).
  final String value;

  /// Parsed origin URI with empty path, query and fragment.
  final Uri uri;

  /// True only when using `http://` against localhost or a private LAN IP.
  final bool isLocalHttp;

  /// Validates and normalizes [raw], returning the parsed origin or an error.
  static ({KomgaOrigin? origin, KomgaOriginError? error}) validate(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      return (origin: null, error: KomgaOriginError.empty);
    }
    if (RegExp(r'[\x00-\x1f\x7f\s]').hasMatch(trimmed)) {
      return (origin: null, error: KomgaOriginError.invalidUrl);
    }
    if (trimmed.contains('?') || trimmed.contains('#')) {
      return (origin: null, error: KomgaOriginError.queryOrFragmentNotAllowed);
    }
    final parsed = Uri.tryParse(trimmed);
    if (parsed == null || !parsed.hasScheme || parsed.host.isEmpty) {
      return (origin: null, error: KomgaOriginError.invalidUrl);
    }
    final scheme = parsed.scheme.toLowerCase();
    if (scheme != 'https' && scheme != 'http') {
      return (origin: null, error: KomgaOriginError.invalidScheme);
    }
    if (parsed.userInfo.isNotEmpty || trimmed.contains('@')) {
      return (origin: null, error: KomgaOriginError.credentialsInUrl);
    }
    if (parsed.hasQuery || parsed.hasFragment) {
      return (origin: null, error: KomgaOriginError.queryOrFragmentNotAllowed);
    }
    if (parsed.path.isNotEmpty && parsed.path != '/') {
      return (origin: null, error: KomgaOriginError.invalidPath);
    }
    if (parsed.hasPort && (parsed.port <= 0 || parsed.port > 65535)) {
      return (origin: null, error: KomgaOriginError.invalidUrl);
    }

    final normalizedHost = _canonicalHost(parsed.host);
    if (normalizedHost == null) {
      return (origin: null, error: KomgaOriginError.invalidUrl);
    }
    final localHost = _isAllowedLocalHost(normalizedHost);
    if (scheme == 'http' && !localHost) {
      return (origin: null, error: KomgaOriginError.remoteHttpNotAllowed);
    }

    final defaultPort = scheme == 'https' ? 443 : 80;
    final port = parsed.hasPort && parsed.port != defaultPort
        ? parsed.port
        : null;
    final uri = Uri(scheme: scheme, host: normalizedHost, port: port);
    final hostDisplay = normalizedHost.contains(':')
        ? '[$normalizedHost]'
        : normalizedHost;
    final canonical = '$scheme://$hostDisplay${port == null ? '' : ':$port'}';
    return (
      origin: KomgaOrigin._(
        value: canonical,
        uri: uri,
        isLocalHttp: scheme == 'http' && localHost,
      ),
      error: null,
    );
  }

  /// Parses [raw] or throws [FormatException] if invalid.
  static KomgaOrigin parse(String raw) {
    final result = validate(raw);
    if (result.origin != null) return result.origin!;
    throw FormatException('Invalid Komga origin: ${result.error}');
  }

  static String? _canonicalHost(String host) {
    final lower = host.toLowerCase();
    final unwrapped = lower.startsWith('[') && lower.endsWith(']')
        ? lower.substring(1, lower.length - 1)
        : lower;
    if (unwrapped.isEmpty) return null;
    final ip = InternetAddress.tryParse(unwrapped);
    if (ip != null) {
      if (ip.type == InternetAddressType.IPv6) {
        final raw = ip.rawAddress;
        final isLoopback =
            raw.length == 16 &&
            raw.sublist(0, 15).every((b) => b == 0) &&
            raw[15] == 1;
        return isLoopback ? '::1' : ip.address.toLowerCase();
      }
      return ip.address;
    }
    if (unwrapped.contains(':')) return null;
    return unwrapped;
  }

  static bool _isAllowedLocalHost(String host) {
    if (host == 'localhost' || host == '::1') return true;
    final ipv4 = RegExp(
      r'^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$',
    ).firstMatch(host);
    if (ipv4 == null) return false;
    final octets = [for (var i = 1; i <= 4; i++) int.parse(ipv4.group(i)!)];
    if (octets.any((b) => b < 0 || b > 255)) return false;
    final b0 = octets[0];
    final b1 = octets[1];
    final b2 = octets[2];
    final b3 = octets[3];
    if (b0 == 127 && b1 == 0 && b2 == 0 && b3 == 1) return true;
    if (b0 == 10) return true;
    if (b0 == 172 && b1 >= 16 && b1 <= 31) return true;
    if (b0 == 192 && b1 == 168) return true;
    return false;
  }

  @override
  bool operator ==(Object other) =>
      other is KomgaOrigin && other.value == value;

  @override
  int get hashCode => value.hashCode;

  @override
  String toString() => value;
}

/// Checks whether [raw] can be sent safely as an `X-API-Key` HTTP header.
bool validKomgaApiKey(String raw) {
  final trimmed = raw.trim();
  return trimmed.isNotEmpty &&
      trimmed.length <= 512 &&
      !RegExp(r'[\x00-\x1f\x7f\s]').hasMatch(trimmed);
}

/// Validates a Komga path identifier before placing it into a request URL.
bool validKomgaId(String raw) {
  if (raw.isEmpty || raw.length > 128) return false;
  if (raw == '.' || raw == '..') return false;
  return RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(raw);
}

/// Categories of Komga API and transport errors. Never holds raw bodies or keys.
enum KomgaErrorKind {
  invalidInput,
  unauthorized,
  forbidden,
  notFound,
  rateLimited,
  redirectBlocked,
  responseTooLarge,
  cancelled,
  timeout,
  network,
  serverError,
  invalidResponse,
}

/// Structured exception that intentionally omits URLs, bodies, and credentials.
class KomgaException implements Exception {
  const KomgaException(this.kind, {this.statusCode, this.retryAfterSeconds});

  final KomgaErrorKind kind;
  final int? statusCode;
  final int? retryAfterSeconds;

  @override
  String toString() => statusCode == null
      ? 'KomgaException($kind)'
      : 'KomgaException($kind, status: $statusCode)';
}

/// Authenticated user capabilities returned by `/api/v2/users/me`.
class KomgaUser {
  const KomgaUser({required this.id, required this.roles});

  final String id;
  final Set<String> roles;

  /// Raw book downloads are only exposed when Komga grants `FILE_DOWNLOAD`.
  bool get canDownloadFiles => roles.contains('FILE_DOWNLOAD');

  static KomgaUser fromJson(Map<String, Object?> json) {
    final id = json['id'];
    if (id is! String || !validKomgaId(id)) {
      throw const KomgaException(KomgaErrorKind.invalidResponse);
    }
    final rawRoles = json['roles'];
    if (rawRoles is! List) {
      throw const KomgaException(KomgaErrorKind.invalidResponse);
    }
    final roles = <String>{
      for (final role in rawRoles)
        if (role is String && role.trim().isNotEmpty) role.trim(),
    };
    return KomgaUser(id: id, roles: Set.unmodifiable(roles));
  }
}

/// Summary of a Komga series returned by `/api/v1/series`.
class KomgaSeries {
  const KomgaSeries({
    required this.id,
    required this.name,
    required this.displayTitle,
    required this.booksCount,
    this.publisher = '',
  });

  final String id;
  final String name;
  final String displayTitle;
  final int booksCount;
  final String publisher;

  static KomgaSeries? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    if (id is! String || !validKomgaId(id)) return null;
    final name = raw['name'] is String ? (raw['name'] as String).trim() : '';
    final metadata = raw['metadata'] is Map ? raw['metadata'] as Map : const {};
    final metaTitle = metadata['title'] is String
        ? (metadata['title'] as String).trim()
        : '';
    final publisher = metadata['publisher'] is String
        ? (metadata['publisher'] as String).trim()
        : '';
    final countRaw = raw['booksCount'];
    final booksCount = countRaw is int && countRaw >= 0 ? countRaw : 0;
    final displayTitle = metaTitle.isNotEmpty ? metaTitle : name;
    if (displayTitle.isEmpty) return null;
    return KomgaSeries(
      id: id,
      name: name.isNotEmpty ? name : displayTitle,
      displayTitle: displayTitle,
      booksCount: booksCount,
      publisher: publisher,
    );
  }
}

/// Summary of a single Komga volume/book returned by `/api/v1/series/{id}/books`.
class KomgaBook {
  const KomgaBook({
    required this.id,
    required this.seriesId,
    required this.name,
    required this.displayTitle,
    this.number,
    this.numberLabel = '',
    this.mediaProfile = '',
    this.mediaType = '',
    this.pagesCount = 0,
    this.readPage,
    this.completed = false,
  });

  final String id;
  final String seriesId;
  final String name;
  final String displayTitle;
  final int? number;
  final String numberLabel;
  final String mediaProfile;
  final String mediaType;
  final int pagesCount;
  final int? readPage;
  final bool completed;

  bool get isEpub {
    final lowerType = mediaType.split(';').first.trim().toLowerCase();
    return mediaProfile == 'EPUB' ||
        lowerType == 'application/epub+zip' ||
        name.toLowerCase().endsWith('.epub');
  }

  bool get isCbz {
    final lowerType = mediaType.split(';').first.trim().toLowerCase();
    if (lowerType == 'application/vnd.comicbook+zip' ||
        lowerType == 'application/x-cbz' ||
        lowerType == 'application/zip') {
      return true;
    }
    if (lowerType == 'application/x-rar-compressed' ||
        lowerType == 'application/vnd.comicbook-rar' ||
        lowerType == 'application/pdf') {
      return false;
    }
    final lowerName = name.toLowerCase();
    if (lowerName.endsWith('.cbz') || lowerName.endsWith('.zip')) return true;
    if (lowerName.endsWith('.cbr') || lowerName.endsWith('.pdf')) return false;
    return mediaProfile == 'DIVINA' && lowerType.isEmpty;
  }

  bool get canReadInApp => isEpub || isCbz;

  double? get progressFraction {
    if (completed) return 1;
    if (pagesCount <= 0 || readPage == null || readPage! <= 0) return null;
    return (readPage! / pagesCount).clamp(0.0, 1.0);
  }

  static KomgaBook? fromJson(Object? raw, {required String fallbackSeriesId}) {
    if (raw is! Map) return null;
    final id = raw['id'];
    if (id is! String || !validKomgaId(id)) return null;
    final seriesIdRaw = raw['seriesId'];
    final seriesId = seriesIdRaw is String && validKomgaId(seriesIdRaw)
        ? seriesIdRaw
        : fallbackSeriesId;
    final name = raw['name'] is String ? (raw['name'] as String).trim() : '';
    final metadata = raw['metadata'] is Map ? raw['metadata'] as Map : const {};
    final metaTitle = metadata['title'] is String
        ? (metadata['title'] as String).trim()
        : '';
    final metaNumber = metadata['number'] is String
        ? (metadata['number'] as String).trim()
        : '';
    final numberRaw = raw['number'];
    final number = numberRaw is int ? numberRaw : null;
    final media = raw['media'] is Map ? raw['media'] as Map : const {};
    final profile = media['mediaProfile'] is String
        ? (media['mediaProfile'] as String).trim().toUpperCase()
        : '';
    final mediaType = media['mediaType'] is String
        ? (media['mediaType'] as String).trim()
        : '';
    final pagesRaw = media['pagesCount'];
    final pagesCount = pagesRaw is int && pagesRaw >= 0 ? pagesRaw : 0;
    final readProgress = raw['readProgress'] is Map
        ? raw['readProgress'] as Map
        : null;
    final pageRaw = readProgress?['page'];
    final readPage = pageRaw is int && pageRaw >= 0 ? pageRaw : null;
    final completed = readProgress?['completed'] == true;
    final displayTitle = metaTitle.isNotEmpty ? metaTitle : name;
    if (displayTitle.isEmpty) return null;
    return KomgaBook(
      id: id,
      seriesId: seriesId,
      name: name.isNotEmpty ? name : displayTitle,
      displayTitle: displayTitle,
      number: number,
      numberLabel: metaNumber.isNotEmpty
          ? metaNumber
          : (number?.toString() ?? ''),
      mediaProfile: profile,
      mediaType: mediaType,
      pagesCount: pagesCount,
      readPage: readPage,
      completed: completed,
    );
  }
}

/// Bounded, redirect-free REST client for a self-hosted Komga server.
class KomgaClient {
  KomgaClient({
    required this.origin,
    required String apiKey,
    http.Client? httpClient,
    this.timeout = defaultTimeout,
    this.maxResponseBytes = defaultMaxResponseBytes,
  }) : _apiKey = apiKey.trim(),
       _httpClient = httpClient ?? http.Client(),
       _ownsClient = httpClient == null {
    if (!validKomgaApiKey(_apiKey)) {
      throw const KomgaException(KomgaErrorKind.invalidInput);
    }
  }

  static const int defaultMaxResponseBytes = 1024 * 1024;
  static const Duration defaultTimeout = Duration(seconds: 20);

  final KomgaOrigin origin;
  final String _apiKey;
  final http.Client _httpClient;
  final bool _ownsClient;
  final Duration timeout;
  final int maxResponseBytes;

  void close() {
    if (_ownsClient) {
      _httpClient.close();
    }
  }

  /// Web reader URL containing no credentials or query strings.
  String webReaderUrl(String bookId) {
    if (!validKomgaId(bookId)) {
      throw const KomgaException(KomgaErrorKind.invalidInput);
    }
    return origin.uri
        .replace(pathSegments: ['book', bookId, 'read'])
        .toString();
  }

  /// Raw file download URL containing no credentials. Callers must gate
  /// visibility on [KomgaUser.canDownloadFiles].
  String fileDownloadUrl(String bookId) {
    if (!validKomgaId(bookId)) {
      throw const KomgaException(KomgaErrorKind.invalidInput);
    }
    return origin.uri
        .replace(pathSegments: ['api', 'v1', 'books', bookId, 'file'])
        .toString();
  }

  /// Verifies the API key and retrieves the user's authority roles.
  Future<KomgaUser> verifyAccount() async {
    final json = await _getJson(
      origin.uri.replace(pathSegments: ['api', 'v2', 'users', 'me']),
    );
    if (json is! Map<String, Object?>) {
      throw const KomgaException(KomgaErrorKind.invalidResponse);
    }
    return KomgaUser.fromJson(json);
  }

  /// Searches Komga series with a bounded page size (default 20).
  Future<List<KomgaSeries>> searchSeries(String query, {int size = 20}) async {
    final trimmed = query.trim();
    if (trimmed.length > 160 || RegExp(r'[\x00-\x1f\x7f]').hasMatch(trimmed)) {
      throw const KomgaException(KomgaErrorKind.invalidInput);
    }
    final pageSize = size.clamp(1, 50);
    final params = <String, String>{
      if (trimmed.isNotEmpty) 'search': trimmed,
      'size': '$pageSize',
    };
    final json = await _getJson(
      origin.uri.replace(
        pathSegments: ['api', 'v1', 'series'],
        queryParameters: params,
      ),
    );
    if (json is! Map<String, Object?> || json['content'] is! List) {
      throw const KomgaException(KomgaErrorKind.invalidResponse);
    }
    final list = json['content'] as List;
    return List.unmodifiable([
      for (final item in list) ?KomgaSeries.fromJson(item),
    ]);
  }

  /// Lists volumes inside [seriesId] sorted by `metadata.numberSort,asc`.
  Future<List<KomgaBook>> listBooks(String seriesId, {int size = 50}) async {
    if (!validKomgaId(seriesId)) {
      throw const KomgaException(KomgaErrorKind.invalidInput);
    }
    final pageSize = size.clamp(1, 50);
    final json = await _getJson(
      origin.uri.replace(
        pathSegments: ['api', 'v1', 'series', seriesId, 'books'],
        queryParameters: {
          'size': '$pageSize',
          'sort': 'metadata.numberSort,asc',
        },
      ),
    );
    if (json is! Map<String, Object?> || json['content'] is! List) {
      throw const KomgaException(KomgaErrorKind.invalidResponse);
    }
    final list = json['content'] as List;
    return List.unmodifiable([
      for (final item in list)
        ?KomgaBook.fromJson(item, fallbackSeriesId: seriesId),
    ]);
  }

  static const int defaultMaxBookBytes = 48 * 1024 * 1024;
  static const Duration defaultDownloadTimeout = Duration(seconds: 90);

  /// Downloads the raw archive for [bookId] from `/api/v1/books/{bookId}/file`.
  ///
  /// Callers must gate exposure on [KomgaUser.canDownloadFiles]. Redirects are
  /// strictly blocked so `X-API-Key` is never sent to another host.
  Future<({Uint8List bytes, String contentType})> downloadBookBytes(
    String bookId, {
    KomgaCancelToken? cancelToken,
    void Function(int receivedBytes, int? totalBytes)? onProgress,
    int maxBytes = defaultMaxBookBytes,
    Duration? requestTimeout,
  }) async {
    if (!validKomgaId(bookId)) {
      throw const KomgaException(KomgaErrorKind.invalidInput);
    }
    final uri = origin.uri.replace(
      pathSegments: ['api', 'v1', 'books', bookId, 'file'],
    );
    return _getBytes(
      uri,
      accept:
          'application/epub+zip, application/vnd.comicbook+zip, application/x-cbz, application/zip, application/octet-stream;q=0.5',
      maxBytes: maxBytes,
      requestTimeout: requestTimeout ?? defaultDownloadTimeout,
      cancelToken: cancelToken,
      onProgress: onProgress,
    );
  }

  Future<Object?> _getJson(Uri uri) async {
    final payload = await _getBytes(
      uri,
      accept: 'application/json',
      maxBytes: maxResponseBytes,
      requestTimeout: timeout,
    );
    try {
      final decoded = jsonDecode(utf8.decode(payload.bytes));
      if (decoded is Map) {
        return decoded.cast<String, Object?>();
      }
      return decoded;
    } on FormatException {
      throw const KomgaException(KomgaErrorKind.invalidResponse);
    }
  }

  Future<({Uint8List bytes, String contentType})> _getBytes(
    Uri uri, {
    required String accept,
    required int maxBytes,
    required Duration requestTimeout,
    KomgaCancelToken? cancelToken,
    void Function(int receivedBytes, int? totalBytes)? onProgress,
  }) async {
    if (cancelToken?.isCancelled == true) {
      throw const KomgaException(KomgaErrorKind.cancelled);
    }
    final request = http.Request('GET', uri)
      ..followRedirects = false
      ..headers['X-API-Key'] = _apiKey
      ..headers['Accept'] = accept;

    final http.StreamedResponse response;
    try {
      response = await _httpClient.send(request).timeout(requestTimeout);
    } on TimeoutException {
      throw const KomgaException(KomgaErrorKind.timeout);
    } on SocketException {
      throw const KomgaException(KomgaErrorKind.network);
    } on HandshakeException {
      throw const KomgaException(KomgaErrorKind.network);
    } on HttpException {
      throw const KomgaException(KomgaErrorKind.network);
    } on http.ClientException {
      throw const KomgaException(KomgaErrorKind.network);
    }

    final status = response.statusCode;
    final retryAfter = _parseRetryAfter(response.headers['retry-after']);
    if (status >= 300 && status < 400) {
      await _drainQuietly(response.stream);
      throw KomgaException(KomgaErrorKind.redirectBlocked, statusCode: status);
    }
    if (status == 401) {
      await _drainQuietly(response.stream);
      throw const KomgaException(KomgaErrorKind.unauthorized, statusCode: 401);
    }
    if (status == 403) {
      await _drainQuietly(response.stream);
      throw const KomgaException(KomgaErrorKind.forbidden, statusCode: 403);
    }
    if (status == 404) {
      await _drainQuietly(response.stream);
      throw const KomgaException(KomgaErrorKind.notFound, statusCode: 404);
    }
    if (status == 429) {
      await _drainQuietly(response.stream);
      throw KomgaException(
        KomgaErrorKind.rateLimited,
        statusCode: 429,
        retryAfterSeconds: retryAfter,
      );
    }
    if (status != 200) {
      await _drainQuietly(response.stream);
      throw KomgaException(KomgaErrorKind.serverError, statusCode: status);
    }
    final contentLength = response.contentLength;
    if (contentLength != null && contentLength > maxBytes) {
      await _drainQuietly(response.stream);
      throw const KomgaException(KomgaErrorKind.responseTooLarge);
    }

    final bytes = await _readBounded(
      response.stream,
      maxBytes: maxBytes,
      totalBytes: contentLength != null && contentLength > 0
          ? contentLength
          : null,
      requestTimeout: requestTimeout,
      cancelToken: cancelToken,
      onProgress: onProgress,
    );
    return (bytes: bytes, contentType: response.headers['content-type'] ?? '');
  }

  Future<Uint8List> _readBounded(
    Stream<List<int>> stream, {
    required int maxBytes,
    required int? totalBytes,
    required Duration requestTimeout,
    KomgaCancelToken? cancelToken,
    void Function(int receivedBytes, int? totalBytes)? onProgress,
  }) async {
    if (cancelToken?.isCancelled == true) {
      await _drainQuietly(stream);
      throw const KomgaException(KomgaErrorKind.cancelled);
    }
    final completer = Completer<Uint8List>();
    final builder = BytesBuilder(copy: false);
    StreamSubscription<List<int>>? sub;
    Timer? timer;
    late final VoidCallback onCancel;

    void cleanup() {
      timer?.cancel();
      cancelToken?.removeListener(onCancel);
    }

    void fail(Object error) {
      if (completer.isCompleted) return;
      cleanup();
      completer.completeError(error);
      final activeSub = sub;
      if (activeSub != null) unawaited(activeSub.cancel());
    }

    onCancel = () => fail(const KomgaException(KomgaErrorKind.cancelled));
    cancelToken?.addListener(onCancel);
    if (completer.isCompleted) {
      await _drainQuietly(stream);
      return completer.future;
    }

    timer = Timer(requestTimeout, () {
      fail(const KomgaException(KomgaErrorKind.timeout));
    });

    sub = stream.listen(
      (chunk) {
        if (builder.length + chunk.length > maxBytes) {
          fail(const KomgaException(KomgaErrorKind.responseTooLarge));
          return;
        }
        builder.add(chunk);
        onProgress?.call(builder.length, totalBytes);
      },
      onError: (_) => fail(const KomgaException(KomgaErrorKind.network)),
      onDone: () {
        if (completer.isCompleted) return;
        cleanup();
        completer.complete(builder.takeBytes());
      },
      cancelOnError: true,
    );

    return completer.future;
  }

  Future<void> _drainQuietly(Stream<List<int>> stream) async {
    try {
      final sub = stream.listen((_) {}, onError: (_) {});
      await sub.cancel();
    } catch (_) {
      // Ignore drain failures after rejecting a response.
    }
  }

  static int? _parseRetryAfter(String? raw) {
    if (raw == null) return null;
    final seconds = int.tryParse(raw.trim());
    if (seconds == null || seconds < 0) return null;
    return seconds.clamp(0, 86400);
  }
}
