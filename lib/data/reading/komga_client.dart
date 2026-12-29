import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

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
  final int pagesCount;
  final int? readPage;
  final bool completed;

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

  Future<Object?> _getJson(Uri uri) async {
    final request = http.Request('GET', uri)
      ..followRedirects = false
      ..headers['X-API-Key'] = _apiKey
      ..headers['Accept'] = 'application/json';

    final http.StreamedResponse response;
    try {
      response = await _httpClient.send(request).timeout(timeout);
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
    if ((response.contentLength ?? 0) > maxResponseBytes) {
      await _drainQuietly(response.stream);
      throw const KomgaException(KomgaErrorKind.responseTooLarge);
    }

    final bytes = await _readBounded(response.stream);
    try {
      final decoded = jsonDecode(utf8.decode(bytes));
      if (decoded is Map) {
        return decoded.cast<String, Object?>();
      }
      return decoded;
    } on FormatException {
      throw const KomgaException(KomgaErrorKind.invalidResponse);
    }
  }

  Future<List<int>> _readBounded(Stream<List<int>> stream) async {
    final completer = Completer<List<int>>();
    final builder = BytesBuilder(copy: false);
    late final StreamSubscription<List<int>> sub;
    Timer? timer;

    void fail(Object error) {
      if (completer.isCompleted) return;
      timer?.cancel();
      completer.completeError(error);
      unawaited(sub.cancel());
    }

    timer = Timer(timeout, () {
      fail(const KomgaException(KomgaErrorKind.timeout));
    });

    sub = stream.listen(
      (chunk) {
        if (builder.length + chunk.length > maxResponseBytes) {
          fail(const KomgaException(KomgaErrorKind.responseTooLarge));
          return;
        }
        builder.add(chunk);
      },
      onError: (_) => fail(const KomgaException(KomgaErrorKind.network)),
      onDone: () {
        if (completer.isCompleted) return;
        timer?.cancel();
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
