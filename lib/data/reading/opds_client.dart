import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shiori/data/reading/epub_archive.dart';

/// Validation failures for a user-supplied OPDS catalog URL.
enum OpdsUrlError {
  empty,
  invalidUrl,
  invalidScheme,
  credentialsInUrl,
  fragmentNotAllowed,
  remoteHttpNotAllowed,
  lanHttpNotEnabled,
}

/// A validated OPDS endpoint URL with canonical origin key for credential isolation.
class OpdsEndpoint {
  const OpdsEndpoint._({
    required this.value,
    required this.uri,
    required this.originKey,
    required this.isLocalHttp,
  });

  /// Canonical URL string (without fragment or default port).
  final String value;

  /// Parsed URI preserving path and query parameters.
  final Uri uri;

  /// Canonical origin (`scheme://host[:port]`) used to isolate credentials.
  final String originKey;

  /// True only when using `http://` against localhost or a private LAN IP.
  final bool isLocalHttp;

  /// Returns true when [raw] points to a local/private LAN `http://` host.
  static bool looksLikeLocalHttp(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return false;
    final parsed = Uri.tryParse(trimmed);
    if (parsed == null || parsed.scheme.toLowerCase() != 'http') return false;
    final host = _canonicalHost(parsed.host);
    return host != null && _isAllowedLocalHost(host);
  }

  /// Validates and normalizes [raw] as an OPDS catalog or resource URL.
  ///
  /// Remote `http://` URLs are always rejected. Local/LAN `http://` URLs
  /// (localhost, loopback, RFC1918 private IPv4) require [allowLanHttp] = true.
  static ({OpdsEndpoint? endpoint, OpdsUrlError? error}) validate(
    String raw, {
    bool allowLanHttp = false,
  }) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      return (endpoint: null, error: OpdsUrlError.empty);
    }
    if (RegExp(r'[\x00-\x1f\x7f\s]').hasMatch(trimmed)) {
      return (endpoint: null, error: OpdsUrlError.invalidUrl);
    }
    if (trimmed.contains('#')) {
      return (endpoint: null, error: OpdsUrlError.fragmentNotAllowed);
    }
    final parsed = Uri.tryParse(trimmed);
    if (parsed == null || !parsed.hasScheme || parsed.host.isEmpty) {
      return (endpoint: null, error: OpdsUrlError.invalidUrl);
    }
    final scheme = parsed.scheme.toLowerCase();
    if (scheme != 'https' && scheme != 'http') {
      return (endpoint: null, error: OpdsUrlError.invalidScheme);
    }
    if (parsed.userInfo.isNotEmpty || _hasAtBeforePath(trimmed)) {
      return (endpoint: null, error: OpdsUrlError.credentialsInUrl);
    }
    if (parsed.hasFragment) {
      return (endpoint: null, error: OpdsUrlError.fragmentNotAllowed);
    }
    if (parsed.hasPort && (parsed.port <= 0 || parsed.port > 65535)) {
      return (endpoint: null, error: OpdsUrlError.invalidUrl);
    }

    final normalizedHost = _canonicalHost(parsed.host);
    if (normalizedHost == null) {
      return (endpoint: null, error: OpdsUrlError.invalidUrl);
    }
    final localHost = _isAllowedLocalHost(normalizedHost);
    if (scheme == 'http') {
      if (!localHost) {
        return (endpoint: null, error: OpdsUrlError.remoteHttpNotAllowed);
      }
      if (!allowLanHttp) {
        return (endpoint: null, error: OpdsUrlError.lanHttpNotEnabled);
      }
    }

    final defaultPort = scheme == 'https' ? 443 : 80;
    final port = parsed.hasPort && parsed.port != defaultPort
        ? parsed.port
        : null;
    final hostDisplay = normalizedHost.contains(':')
        ? '[$normalizedHost]'
        : normalizedHost;
    final originKey = '$scheme://$hostDisplay${port == null ? '' : ':$port'}';
    final path = parsed.path.isEmpty ? '/' : parsed.path;
    final normalizedUri = Uri(
      scheme: scheme,
      host: normalizedHost,
      port: port,
      path: path,
      query: parsed.hasQuery ? parsed.query : null,
    );
    return (
      endpoint: OpdsEndpoint._(
        value: normalizedUri.toString(),
        uri: normalizedUri,
        originKey: originKey,
        isLocalHttp: scheme == 'http' && localHost,
      ),
      error: null,
    );
  }

  /// Parses [raw] or throws [FormatException].
  static OpdsEndpoint parse(String raw, {bool allowLanHttp = false}) {
    final result = validate(raw, allowLanHttp: allowLanHttp);
    if (result.endpoint != null) return result.endpoint!;
    throw FormatException('Invalid OPDS URL: ${result.error}');
  }

  /// Computes canonical origin key for an already-parsed [uri], or null if unsafe.
  static String? originKeyForUri(Uri uri) {
    final scheme = uri.scheme.toLowerCase();
    if (scheme != 'https' && scheme != 'http') return null;
    final host = _canonicalHost(uri.host);
    if (host == null) return null;
    final defaultPort = scheme == 'https' ? 443 : 80;
    final port = uri.hasPort && uri.port != defaultPort ? uri.port : null;
    final display = host.contains(':') ? '[$host]' : host;
    return '$scheme://$display${port == null ? '' : ':$port'}';
  }

  static bool _hasAtBeforePath(String raw) {
    final schemeEnd = raw.indexOf('://');
    if (schemeEnd < 0) return false;
    final authStart = schemeEnd + 3;
    final slash = raw.indexOf('/', authStart);
    final query = raw.indexOf('?', authStart);
    var end = raw.length;
    if (slash >= 0 && slash < end) end = slash;
    if (query >= 0 && query < end) end = query;
    return raw.substring(authStart, end).contains('@');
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
      other is OpdsEndpoint &&
      other.value == value &&
      other.isLocalHttp == isLocalHttp;

  @override
  int get hashCode => Object.hash(value, isLocalHttp);

  @override
  String toString() => value;
}

/// Supported authentication schemes for OPDS servers.
enum OpdsAuthKind { none, basic, bearer }

/// Immutable OPDS credentials. [toString] never prints secret material.
class OpdsAuth {
  const OpdsAuth._({required this.kind, this.username = '', this.secret = ''});

  const OpdsAuth.none() : this._(kind: OpdsAuthKind.none);

  const OpdsAuth.basic({required String username, required String password})
    : this._(kind: OpdsAuthKind.basic, username: username, secret: password);

  const OpdsAuth.bearer(String token)
    : this._(kind: OpdsAuthKind.bearer, secret: token);

  final OpdsAuthKind kind;
  final String username;
  final String secret;

  bool get hasHeader => kind != OpdsAuthKind.none;

  /// Validates username/password or bearer token before storing or sending.
  bool get isValid {
    final control = RegExp(r'[\x00-\x1f\x7f]');
    switch (kind) {
      case OpdsAuthKind.none:
        return true;
      case OpdsAuthKind.basic:
        final u = username.trim();
        final p = secret;
        return u.isNotEmpty &&
            u.length <= 256 &&
            p.length <= 1024 &&
            !u.contains(':') &&
            !control.hasMatch(u) &&
            !control.hasMatch(p);
      case OpdsAuthKind.bearer:
        final t = secret.trim();
        return t.isNotEmpty &&
            t.length <= 2048 &&
            !RegExp(r'[\x00-\x1f\x7f\s]').hasMatch(t);
    }
  }

  /// Returns the HTTP `Authorization` header value, or null for anonymous access.
  String? toHeaderValue() {
    switch (kind) {
      case OpdsAuthKind.none:
        return null;
      case OpdsAuthKind.basic:
        final encoded = base64Encode(utf8.encode('${username.trim()}:$secret'));
        return 'Basic $encoded';
      case OpdsAuthKind.bearer:
        return 'Bearer ${secret.trim()}';
    }
  }

  @override
  String toString() => 'OpdsAuth($kind)';
}

/// Cooperative cancellation token for bounded OPDS feed and book downloads.
class OpdsCancelToken {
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

/// Categories of OPDS transport, security, and parsing failures.
enum OpdsErrorKind {
  invalidInput,
  unauthorized,
  forbidden,
  notFound,
  rateLimited,
  redirectBlocked,
  responseTooLarge,
  unsafeXml,
  cancelled,
  timeout,
  network,
  serverError,
  invalidResponse,
}

/// Structured OPDS exception that omits URLs, bodies, and credentials.
class OpdsException implements Exception {
  const OpdsException(this.kind, {this.statusCode, this.retryAfterSeconds});

  final OpdsErrorKind kind;
  final int? statusCode;
  final int? retryAfterSeconds;

  @override
  String toString() => statusCode == null
      ? 'OpdsException($kind)'
      : 'OpdsException($kind, status: $statusCode)';
}

/// Detected catalog serialization format.
enum OpdsFeedFormat { opds1, opds2 }

/// Recognized book/archive acquisition media types.
enum OpdsMediaKind { epub, cbz, pdf, other }

/// Classifies an acquisition link MIME type or filename suffix.
OpdsMediaKind classifyOpdsMedia(String mimeType, String href) {
  final lowerMime = mimeType.split(';').first.trim().toLowerCase();
  if (lowerMime == 'application/epub+zip') return OpdsMediaKind.epub;
  if (lowerMime == 'application/vnd.comicbook+zip' ||
      lowerMime == 'application/x-cbz' ||
      lowerMime == 'application/cbz') {
    return OpdsMediaKind.cbz;
  }
  if (lowerMime == 'application/pdf') return OpdsMediaKind.pdf;
  final path = Uri.tryParse(href)?.path.toLowerCase() ?? href.toLowerCase();
  if (path.endsWith('.epub')) return OpdsMediaKind.epub;
  if (path.endsWith('.cbz')) return OpdsMediaKind.cbz;
  if (path.endsWith('.pdf')) return OpdsMediaKind.pdf;
  return OpdsMediaKind.other;
}

/// A download/acquisition link attached to an [OpdsEntry].
class OpdsAcquisition {
  const OpdsAcquisition({
    required this.href,
    required this.mimeType,
    required this.kind,
    this.title = '',
    this.rel = '',
    this.isOpenAccess = false,
  });

  final String href;
  final String mimeType;
  final OpdsMediaKind kind;
  final String title;
  final String rel;
  final bool isOpenAccess;
}

/// A navigation or publication entry parsed from OPDS 1.2 or OPDS 2.0.
class OpdsEntry {
  const OpdsEntry({
    required this.id,
    required this.title,
    this.authors = const [],
    this.summary = '',
    this.coverUrl,
    this.seriesName = '',
    this.seriesIndex,
    this.language = '',
    this.publisher = '',
    this.navigationUrl,
    this.acquisitions = const [],
  });

  final String id;
  final String title;
  final List<String> authors;
  final String summary;
  final String? coverUrl;
  final String seriesName;
  final double? seriesIndex;
  final String language;
  final String publisher;
  final String? navigationUrl;
  final List<OpdsAcquisition> acquisitions;

  bool get isNavigation => navigationUrl != null && acquisitions.isEmpty;

  OpdsAcquisition? get epubAcquisition =>
      acquisitions.where((item) => item.kind == OpdsMediaKind.epub).firstOrNull;

  OpdsAcquisition? get cbzAcquisition =>
      acquisitions.where((item) => item.kind == OpdsMediaKind.cbz).firstOrNull;

  OpdsAcquisition? get readableAcquisition => epubAcquisition ?? cbzAcquisition;

  String get seriesPositionLabel {
    final idx = seriesIndex;
    if (idx == null) return '';
    return idx == idx.roundToDouble() ? '${idx.toInt()}' : '$idx';
  }
}

/// Parsed OPDS 1.2 Atom or OPDS 2.0 JSON catalog feed.
class OpdsFeed {
  const OpdsFeed({
    required this.format,
    required this.title,
    required this.url,
    this.subtitle = '',
    this.entries = const [],
    this.nextPageUrl,
    this.prevPageUrl,
    this.searchTemplateUrl,
    this.openSearchDescriptionUrl,
  });

  final OpdsFeedFormat format;
  final String title;
  final String url;
  final String subtitle;
  final List<OpdsEntry> entries;
  final String? nextPageUrl;
  final String? prevPageUrl;
  final String? searchTemplateUrl;
  final String? openSearchDescriptionUrl;

  bool get hasRemoteSearch =>
      (searchTemplateUrl != null && searchTemplateUrl!.isNotEmpty) ||
      (openSearchDescriptionUrl != null &&
          openSearchDescriptionUrl!.isNotEmpty);

  /// Substitutes `{searchTerms}` into [searchTemplateUrl] and validates the URL.
  String? buildSearchUrl(String query, {bool allowLanHttp = false}) {
    final template = searchTemplateUrl;
    if (template == null || template.isEmpty) return null;
    final trimmed = query.trim();
    if (trimmed.isEmpty ||
        trimmed.length > 160 ||
        RegExp(r'[\x00-\x1f\x7f]').hasMatch(trimmed)) {
      return null;
    }
    return substituteOpenSearchTemplate(
      template,
      trimmed,
      allowLanHttp: allowLanHttp,
    );
  }
}

/// Substitutes `{searchTerms}` (and strips optional OpenSearch placeholders)
/// into [template], returning a validated URL string or null if unsafe.
String? substituteOpenSearchTemplate(
  String template,
  String query, {
  bool allowLanHttp = false,
}) {
  if (template.trim().isEmpty || !template.contains('{searchTerms}')) {
    return null;
  }
  final encoded = Uri.encodeQueryComponent(query.trim());
  var url = template.replaceAll('{searchTerms}', encoded);
  // Remove optional query parameters whose value is an unfilled `{token?}`.
  url = url.replaceAllMapped(
    RegExp(r'([?&])[^=&#]+=\{[^}]+\?\}'),
    (match) => match.group(1)!,
  );
  url = url.replaceAll(RegExp(r'\{[^}]+\?\}'), '');
  url = url.replaceAll(RegExp(r'&{2,}'), '&');
  url = url.replaceAll('?&', '?');
  if (url.endsWith('?') || url.endsWith('&')) {
    url = url.substring(0, url.length - 1);
  }
  if (url.contains('{') || url.contains('}')) return null;
  return OpdsEndpoint.validate(url, allowLanHttp: allowLanHttp).endpoint?.value;
}

/// Bounded pure-Dart OPDS 1.2 (Atom XML) & OPDS 2.0 (JSON) client.
class OpdsClient {
  OpdsClient({
    required this.endpoint,
    OpdsAuth auth = const OpdsAuth.none(),
    http.Client? httpClient,
    this.timeout = defaultTimeout,
    this.downloadTimeout = defaultDownloadTimeout,
    this.maxFeedBytes = defaultMaxFeedBytes,
    this.maxBookBytes = defaultMaxBookBytes,
  }) : _auth = auth,
       _httpClient = httpClient ?? http.Client(),
       _ownsClient = httpClient == null {
    if (!auth.isValid) {
      throw const OpdsException(OpdsErrorKind.invalidInput);
    }
  }

  static const int defaultMaxFeedBytes = 2 * 1024 * 1024;
  static const int defaultMaxBookBytes = 48 * 1024 * 1024;
  static const Duration defaultTimeout = Duration(seconds: 20);
  static const Duration defaultDownloadTimeout = Duration(seconds: 90);
  static const int _maxRedirectsWithoutAuth = 3;

  final OpdsEndpoint endpoint;
  final OpdsAuth _auth;
  final http.Client _httpClient;
  final bool _ownsClient;
  final Duration timeout;
  final Duration downloadTimeout;
  final int maxFeedBytes;
  final int maxBookBytes;

  bool get allowLanHttp => endpoint.isLocalHttp;

  void close() {
    if (_ownsClient) {
      _httpClient.close();
    }
  }

  /// Fetches and parses the root catalog or any sub-feed URL.
  Future<OpdsFeed> fetchFeed([
    String? url,
    OpdsCancelToken? cancelToken,
  ]) async {
    final target = _validatedTarget(url ?? endpoint.value);
    final payload = await _getBytes(
      target,
      accept:
          'application/opds+json, application/atom+xml;profile=opds-catalog, application/atom+xml, application/xml, text/xml;q=0.8',
      maxBytes: maxFeedBytes,
      requestTimeout: timeout,
      cancelToken: cancelToken,
    );
    final feed = parseFeedBytes(
      payload.bytes,
      baseUrl: payload.finalUri.toString(),
      contentType: payload.contentType,
      allowLanHttp: allowLanHttp,
    );
    // Automatically resolve OpenSearch description once if no direct template exists.
    if (feed.searchTemplateUrl == null &&
        feed.openSearchDescriptionUrl != null) {
      final descOrigin = OpdsEndpoint.originKeyForUri(
        Uri.parse(feed.openSearchDescriptionUrl!),
      );
      if (descOrigin == endpoint.originKey) {
        try {
          final template = await fetchOpenSearchTemplate(
            feed.openSearchDescriptionUrl!,
            cancelToken: cancelToken,
          );
          if (template != null) {
            return OpdsFeed(
              format: feed.format,
              title: feed.title,
              url: feed.url,
              subtitle: feed.subtitle,
              entries: feed.entries,
              nextPageUrl: feed.nextPageUrl,
              prevPageUrl: feed.prevPageUrl,
              searchTemplateUrl: template,
              openSearchDescriptionUrl: feed.openSearchDescriptionUrl,
            );
          }
        } on OpdsException catch (error) {
          if (error.kind == OpdsErrorKind.cancelled) rethrow;
          // Non-fatal: keep browsing feed if OpenSearch description is unreachable.
        }
      }
    }
    return feed;
  }

  /// Fetches an OpenSearch description XML and extracts the best `{searchTerms}` URL.
  Future<String?> fetchOpenSearchTemplate(
    String descriptionUrl, {
    OpdsCancelToken? cancelToken,
  }) async {
    final target = _validatedTarget(descriptionUrl);
    final payload = await _getBytes(
      target,
      accept:
          'application/opensearchdescription+xml, application/xml, text/xml;q=0.8',
      maxBytes: maxFeedBytes,
      requestTimeout: timeout,
      cancelToken: cancelToken,
    );
    return parseOpenSearchTemplate(
      payload.bytes,
      baseUrl: payload.finalUri.toString(),
      allowLanHttp: allowLanHttp,
    );
  }

  /// Executes an OpenSearch query derived from [feed].
  Future<OpdsFeed> search(
    OpdsFeed feed,
    String query, {
    OpdsCancelToken? cancelToken,
  }) async {
    String? searchUrl = feed.buildSearchUrl(query, allowLanHttp: allowLanHttp);
    if (searchUrl == null && feed.openSearchDescriptionUrl != null) {
      final template = await fetchOpenSearchTemplate(
        feed.openSearchDescriptionUrl!,
        cancelToken: cancelToken,
      );
      if (template != null) {
        searchUrl = substituteOpenSearchTemplate(
          template,
          query,
          allowLanHttp: allowLanHttp,
        );
      }
    }
    if (searchUrl == null) {
      throw const OpdsException(OpdsErrorKind.invalidInput);
    }
    return fetchFeed(searchUrl, cancelToken);
  }

  /// Downloads an EPUB or CBZ acquisition with cancellation and strict byte cap.
  Future<Uint8List> downloadBook(
    String url, {
    OpdsCancelToken? cancelToken,
    void Function(int receivedBytes, int? totalBytes)? onProgress,
    int? maxBytes,
  }) async {
    final target = _validatedTarget(url);
    final limit = maxBytes ?? maxBookBytes;
    final payload = await _getBytes(
      target,
      accept:
          'application/epub+zip, application/vnd.comicbook+zip, application/x-cbz, application/octet-stream;q=0.5',
      maxBytes: limit,
      requestTimeout: downloadTimeout,
      cancelToken: cancelToken,
      onProgress: onProgress,
    );
    return payload.bytes;
  }

  /// Parses raw OPDS 1.2 XML or OPDS 2.0 JSON bytes into an [OpdsFeed].
  static OpdsFeed parseFeedBytes(
    Uint8List rawBytes, {
    required String baseUrl,
    String contentType = '',
    bool allowLanHttp = false,
  }) {
    if (rawBytes.length > defaultMaxFeedBytes) {
      throw const OpdsException(OpdsErrorKind.responseTooLarge);
    }
    final bytes = _stripUtf8Bom(rawBytes);
    final lowerType = contentType.toLowerCase();
    final trimmedStart = _firstNonWhitespaceByte(bytes);
    final looksJson =
        lowerType.contains('opds+json') ||
        lowerType.contains('application/json') ||
        lowerType.contains('+json') ||
        trimmedStart == 0x7b; // '{'

    if (looksJson) {
      return _parseOpds2Json(
        bytes,
        baseUrl: baseUrl,
        allowLanHttp: allowLanHttp,
      );
    }
    return _parseOpds1Atom(bytes, baseUrl: baseUrl, allowLanHttp: allowLanHttp);
  }

  /// Parses an OpenSearch XML description and extracts the query URL template.
  static String? parseOpenSearchTemplate(
    Uint8List rawBytes, {
    required String baseUrl,
    bool allowLanHttp = false,
  }) {
    final root = _safeParseXml(rawBytes);
    final baseUri = Uri.tryParse(baseUrl);
    if (baseUri == null) return null;

    String? best;
    var bestScore = -1;
    for (final node in root.childrenNamed('Url')) {
      final rawTemplate = node.attr('template')?.trim() ?? '';
      if (!rawTemplate.contains('{searchTerms}')) continue;
      final resolved = _resolveTemplateUrl(
        baseUri,
        rawTemplate,
        allowLanHttp: allowLanHttp,
      );
      if (resolved == null) continue;
      final type = (node.attr('type') ?? '').toLowerCase();
      final score = type.contains('opds+json')
          ? 3
          : type.contains('opds-catalog')
          ? 2
          : type.contains('atom+xml')
          ? 1
          : 0;
      if (score > bestScore) {
        bestScore = score;
        best = resolved;
      }
    }
    return best;
  }

  Uri _validatedTarget(String raw) {
    final result = OpdsEndpoint.validate(raw, allowLanHttp: allowLanHttp);
    if (result.endpoint == null) {
      throw const OpdsException(OpdsErrorKind.invalidInput);
    }
    return result.endpoint!.uri;
  }

  String? _authHeaderFor(Uri target) {
    if (!_auth.hasHeader) return null;
    // Never send credentials to a different origin than the configured server.
    if (OpdsEndpoint.originKeyForUri(target) != endpoint.originKey) {
      return null;
    }
    return _auth.toHeaderValue();
  }

  Future<({Uint8List bytes, Uri finalUri, String contentType})> _getBytes(
    Uri initialUri, {
    required String accept,
    required int maxBytes,
    required Duration requestTimeout,
    OpdsCancelToken? cancelToken,
    void Function(int receivedBytes, int? totalBytes)? onProgress,
  }) async {
    var currentUri = initialUri;
    var redirects = 0;

    while (true) {
      if (cancelToken?.isCancelled == true) {
        throw const OpdsException(OpdsErrorKind.cancelled);
      }
      final authHeader = _authHeaderFor(currentUri);
      final request = http.Request('GET', currentUri)
        ..followRedirects = false
        ..headers['Accept'] = accept;
      if (authHeader != null) {
        request.headers['Authorization'] = authHeader;
      }

      final http.StreamedResponse response;
      try {
        response = await _httpClient.send(request).timeout(requestTimeout);
      } on TimeoutException {
        throw const OpdsException(OpdsErrorKind.timeout);
      } on SocketException {
        throw const OpdsException(OpdsErrorKind.network);
      } on HandshakeException {
        throw const OpdsException(OpdsErrorKind.network);
      } on HttpException {
        throw const OpdsException(OpdsErrorKind.network);
      } on http.ClientException {
        throw const OpdsException(OpdsErrorKind.network);
      }

      final status = response.statusCode;
      final retryAfter = _parseRetryAfter(response.headers['retry-after']);

      if (status >= 300 && status < 400) {
        await _drainQuietly(response.stream);
        // Strictly block redirects whenever an Authorization header was attached
        // so credentials can never leak to another host or scheme.
        if (authHeader != null || _auth.hasHeader) {
          throw OpdsException(
            OpdsErrorKind.redirectBlocked,
            statusCode: status,
          );
        }
        final location = response.headers['location']?.trim() ?? '';
        if (location.isEmpty || redirects >= _maxRedirectsWithoutAuth) {
          throw OpdsException(
            OpdsErrorKind.redirectBlocked,
            statusCode: status,
          );
        }
        final resolved = currentUri.resolve(location);
        final checked = OpdsEndpoint.validate(
          resolved.toString(),
          allowLanHttp: allowLanHttp,
        );
        if (checked.endpoint == null) {
          throw OpdsException(
            OpdsErrorKind.redirectBlocked,
            statusCode: status,
          );
        }
        currentUri = checked.endpoint!.uri;
        redirects++;
        continue;
      }
      if (status == 401) {
        await _drainQuietly(response.stream);
        throw const OpdsException(OpdsErrorKind.unauthorized, statusCode: 401);
      }
      if (status == 403) {
        await _drainQuietly(response.stream);
        throw const OpdsException(OpdsErrorKind.forbidden, statusCode: 403);
      }
      if (status == 404) {
        await _drainQuietly(response.stream);
        throw const OpdsException(OpdsErrorKind.notFound, statusCode: 404);
      }
      if (status == 429) {
        await _drainQuietly(response.stream);
        throw OpdsException(
          OpdsErrorKind.rateLimited,
          statusCode: 429,
          retryAfterSeconds: retryAfter,
        );
      }
      if (status != 200) {
        await _drainQuietly(response.stream);
        throw OpdsException(OpdsErrorKind.serverError, statusCode: status);
      }
      final contentLength = response.contentLength;
      if (contentLength != null && contentLength > maxBytes) {
        await _drainQuietly(response.stream);
        throw const OpdsException(OpdsErrorKind.responseTooLarge);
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
      return (
        bytes: bytes,
        finalUri: currentUri,
        contentType: response.headers['content-type'] ?? '',
      );
    }
  }

  Future<Uint8List> _readBounded(
    Stream<List<int>> stream, {
    required int maxBytes,
    required int? totalBytes,
    required Duration requestTimeout,
    OpdsCancelToken? cancelToken,
    void Function(int receivedBytes, int? totalBytes)? onProgress,
  }) async {
    if (cancelToken?.isCancelled == true) {
      await _drainQuietly(stream);
      throw const OpdsException(OpdsErrorKind.cancelled);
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

    onCancel = () {
      fail(const OpdsException(OpdsErrorKind.cancelled));
    };

    cancelToken?.addListener(onCancel);
    if (completer.isCompleted) {
      await _drainQuietly(stream);
      return completer.future;
    }

    timer = Timer(requestTimeout, () {
      fail(const OpdsException(OpdsErrorKind.timeout));
    });

    sub = stream.listen(
      (chunk) {
        if (builder.length + chunk.length > maxBytes) {
          fail(const OpdsException(OpdsErrorKind.responseTooLarge));
          return;
        }
        builder.add(chunk);
        onProgress?.call(builder.length, totalBytes);
      },
      onError: (_) => fail(const OpdsException(OpdsErrorKind.network)),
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
      // Ignore stream drain failures after rejecting a response.
    }
  }

  static int? _parseRetryAfter(String? raw) {
    if (raw == null) return null;
    final seconds = int.tryParse(raw.trim());
    if (seconds == null || seconds < 0) return null;
    return seconds.clamp(0, 86400);
  }
}

OpdsFeed _parseOpds1Atom(
  Uint8List bytes, {
  required String baseUrl,
  required bool allowLanHttp,
}) {
  final root = _safeParseXml(bytes);
  if (root.localName != 'feed') {
    throw const OpdsException(OpdsErrorKind.invalidResponse);
  }
  final baseUri = Uri.tryParse(baseUrl);
  if (baseUri == null) {
    throw const OpdsException(OpdsErrorKind.invalidResponse);
  }

  final title = _cleanText(root.childText('title'), maxLen: 240);
  final subtitle = _cleanText(root.childText('subtitle'), maxLen: 500);
  String? nextPageUrl;
  String? prevPageUrl;
  String? searchTemplateUrl;
  String? openSearchDescUrl;

  for (final link in root.childrenNamed('link')) {
    final rel = (link.attr('rel') ?? '').trim().toLowerCase();
    final type = (link.attr('type') ?? '').trim().toLowerCase();
    final href = link.attr('href')?.trim() ?? '';
    if (href.isEmpty) continue;
    if (rel == 'next' && nextPageUrl == null) {
      nextPageUrl = _resolveSafeUrl(baseUri, href, allowLanHttp: allowLanHttp);
    } else if ((rel == 'previous' || rel == 'prev') && prevPageUrl == null) {
      prevPageUrl = _resolveSafeUrl(baseUri, href, allowLanHttp: allowLanHttp);
    } else if (rel == 'search') {
      if (href.contains('{searchTerms}')) {
        searchTemplateUrl ??= _resolveTemplateUrl(
          baseUri,
          href,
          allowLanHttp: allowLanHttp,
        );
      } else if (type.contains('opensearchdescription+xml') ||
          href.toLowerCase().endsWith('.xml')) {
        openSearchDescUrl ??= _resolveSafeUrl(
          baseUri,
          href,
          allowLanHttp: allowLanHttp,
        );
      } else {
        openSearchDescUrl ??= _resolveSafeUrl(
          baseUri,
          href,
          allowLanHttp: allowLanHttp,
        );
      }
    }
  }

  final entries = <OpdsEntry>[];
  for (final node in root.childrenNamed('entry')) {
    final entry = _parseAtomEntry(
      node,
      baseUri: baseUri,
      allowLanHttp: allowLanHttp,
      fallbackId: 'entry-${entries.length}',
    );
    if (entry != null) entries.add(entry);
  }

  return OpdsFeed(
    format: OpdsFeedFormat.opds1,
    title: title.isNotEmpty ? title : baseUri.host,
    url: baseUrl,
    subtitle: subtitle,
    entries: List.unmodifiable(entries),
    nextPageUrl: nextPageUrl,
    prevPageUrl: prevPageUrl,
    searchTemplateUrl: searchTemplateUrl,
    openSearchDescriptionUrl: openSearchDescUrl,
  );
}

OpdsEntry? _parseAtomEntry(
  _XmlNode node, {
  required Uri baseUri,
  required bool allowLanHttp,
  required String fallbackId,
}) {
  final title = _cleanText(node.childText('title'), maxLen: 240);
  if (title.isEmpty) return null;
  final rawId = _cleanText(node.childText('id'), maxLen: 320);
  final id = rawId.isNotEmpty ? rawId : fallbackId;

  final authors = <String>[];
  for (final author in node.childrenNamed('author')) {
    final name = _cleanText(author.childText('name'), maxLen: 120);
    if (name.isNotEmpty) authors.add(name);
  }

  final summaryRaw = node.childText('summary').isNotEmpty
      ? node.childText('summary')
      : node.childText('content');
  final summary = _stripMarkup(summaryRaw, maxLen: 600);
  final publisher = _cleanText(node.childText('publisher'), maxLen: 120);
  final language = _cleanText(node.childText('language'), maxLen: 32);

  var seriesName = _cleanText(node.childText('series'), maxLen: 180);
  double? seriesIndex = _parseDouble(node.childText('series_index'));

  // Support `<meta name="calibre:series" content="..."/>` or `<schema:position>`.
  if (seriesName.isEmpty || seriesIndex == null) {
    for (final meta in node.childrenNamed('meta')) {
      final nameAttr = (meta.attr('name') ?? meta.attr('property') ?? '')
          .trim()
          .toLowerCase();
      final content = (meta.attr('content') ?? meta.text).trim();
      if (content.isEmpty) continue;
      if (seriesName.isEmpty &&
          (nameAttr == 'calibre:series' ||
              nameAttr == 'belongs-to-collection')) {
        seriesName = _cleanText(content, maxLen: 180);
      } else if (seriesIndex == null &&
          (nameAttr == 'calibre:series_index' ||
              nameAttr == 'group-position' ||
              nameAttr == 'position')) {
        seriesIndex = _parseDouble(content);
      }
    }
  }
  seriesIndex ??= _parseDouble(node.childText('position'));

  String? coverUrl;
  String? thumbnailUrl;
  String? navigationUrl;
  final acquisitions = <OpdsAcquisition>[];

  for (final link in node.childrenNamed('link')) {
    final rel = (link.attr('rel') ?? '').trim().toLowerCase();
    final type = (link.attr('type') ?? '').trim();
    final lowerType = type.toLowerCase();
    final href = link.attr('href')?.trim() ?? '';
    final linkTitle = _cleanText(link.attr('title') ?? '', maxLen: 120);
    if (href.isEmpty) continue;
    final resolved = _resolveSafeUrl(baseUri, href, allowLanHttp: allowLanHttp);
    if (resolved == null) continue;

    if (rel == 'http://opds-spec.org/image/thumbnail' || rel == 'thumbnail') {
      thumbnailUrl ??= resolved;
      continue;
    }
    if (rel == 'http://opds-spec.org/image' || rel == 'image') {
      coverUrl ??= resolved;
      continue;
    }
    if (rel == 'collection' && seriesName.isEmpty && linkTitle.isNotEmpty) {
      seriesName = linkTitle;
      continue;
    }

    final mediaKind = classifyOpdsMedia(lowerType, resolved);
    final isAcquisitionRel =
        rel.startsWith('http://opds-spec.org/acquisition') ||
        rel == 'acquisition';
    final isBookMime =
        mediaKind == OpdsMediaKind.epub ||
        mediaKind == OpdsMediaKind.cbz ||
        mediaKind == OpdsMediaKind.pdf;
    if (isAcquisitionRel || isBookMime) {
      if (isAcquisitionRel &&
          lowerType.contains('text/html') &&
          mediaKind == OpdsMediaKind.other) {
        continue;
      }
      acquisitions.add(
        OpdsAcquisition(
          href: resolved,
          mimeType: type,
          kind: mediaKind,
          title: linkTitle,
          rel: rel,
          isOpenAccess: rel.contains('open-access'),
        ),
      );
      continue;
    }

    if (rel == 'subsection' ||
        lowerType.contains('profile=opds-catalog') ||
        lowerType.contains('application/atom+xml') ||
        lowerType.contains('application/opds+json')) {
      navigationUrl ??= resolved;
    }
  }

  // Fallback category series metadata used by some Calibre-Web / Kavita feeds.
  if (seriesName.isEmpty) {
    for (final cat in node.childrenNamed('category')) {
      final scheme = (cat.attr('scheme') ?? '').toLowerCase();
      final term = _cleanText(
        cat.attr('label') ?? cat.attr('term') ?? '',
        maxLen: 180,
      );
      if (scheme.contains('series') && term.isNotEmpty) {
        seriesName = term;
        break;
      }
    }
  }

  return OpdsEntry(
    id: id,
    title: title,
    authors: List.unmodifiable(authors),
    summary: summary,
    coverUrl: thumbnailUrl ?? coverUrl,
    seriesName: seriesName,
    seriesIndex: seriesIndex,
    language: language,
    publisher: publisher,
    navigationUrl: navigationUrl,
    acquisitions: List.unmodifiable(acquisitions),
  );
}

OpdsFeed _parseOpds2Json(
  Uint8List bytes, {
  required String baseUrl,
  required bool allowLanHttp,
}) {
  final Object? decoded;
  try {
    decoded = jsonDecode(utf8.decode(bytes, allowMalformed: false));
  } on FormatException {
    throw const OpdsException(OpdsErrorKind.invalidResponse);
  }
  if (decoded is! Map) {
    throw const OpdsException(OpdsErrorKind.invalidResponse);
  }
  final baseUri = Uri.tryParse(baseUrl);
  if (baseUri == null) {
    throw const OpdsException(OpdsErrorKind.invalidResponse);
  }

  final metadata = decoded['metadata'] is Map
      ? decoded['metadata'] as Map
      : const {};
  final title = _cleanText(
    _readLocalizedString(metadata['title']),
    maxLen: 240,
  );
  final subtitle = _cleanText(
    _readLocalizedString(metadata['subtitle']),
    maxLen: 500,
  );

  String? nextPageUrl;
  String? prevPageUrl;
  String? searchTemplateUrl;
  String? openSearchDescUrl;

  final rawLinks = decoded['links'];
  if (rawLinks is List) {
    for (final item in rawLinks) {
      if (item is! Map) continue;
      final rel = _firstRel(item['rel']);
      final type = (item['type'] is String ? item['type'] as String : '')
          .toLowerCase();
      final href = item['href'] is String
          ? (item['href'] as String).trim()
          : '';
      final templated = item['templated'] == true;
      if (href.isEmpty) continue;
      if (rel == 'next' && nextPageUrl == null) {
        nextPageUrl = _resolveSafeUrl(
          baseUri,
          href,
          allowLanHttp: allowLanHttp,
        );
      } else if ((rel == 'previous' || rel == 'prev') && prevPageUrl == null) {
        prevPageUrl = _resolveSafeUrl(
          baseUri,
          href,
          allowLanHttp: allowLanHttp,
        );
      } else if (rel == 'search') {
        if (templated || href.contains('{searchTerms}')) {
          searchTemplateUrl ??= _resolveTemplateUrl(
            baseUri,
            href,
            allowLanHttp: allowLanHttp,
          );
        } else if (type.contains('opensearchdescription+xml')) {
          openSearchDescUrl ??= _resolveSafeUrl(
            baseUri,
            href,
            allowLanHttp: allowLanHttp,
          );
        }
      }
    }
  }

  final entries = <OpdsEntry>[];
  void addNavigation(Object? rawList) {
    if (rawList is! List) return;
    for (final item in rawList) {
      if (item is! Map) continue;
      final href = item['href'] is String
          ? (item['href'] as String).trim()
          : '';
      final navTitle = _cleanText(
        _readLocalizedString(item['title']),
        maxLen: 240,
      );
      if (href.isEmpty || navTitle.isEmpty) continue;
      final resolved = _resolveSafeUrl(
        baseUri,
        href,
        allowLanHttp: allowLanHttp,
      );
      if (resolved == null) continue;
      entries.add(
        OpdsEntry(id: resolved, title: navTitle, navigationUrl: resolved),
      );
    }
  }

  void addPublications(Object? rawList) {
    if (rawList is! List) return;
    for (final item in rawList) {
      final entry = _parseOpds2Publication(
        item,
        baseUri: baseUri,
        allowLanHttp: allowLanHttp,
        fallbackId: 'pub-${entries.length}',
      );
      if (entry != null) entries.add(entry);
    }
  }

  addNavigation(decoded['navigation']);
  addPublications(decoded['publications']);
  final groups = decoded['groups'];
  if (groups is List) {
    for (final group in groups) {
      if (group is! Map) continue;
      addNavigation(group['navigation']);
      addPublications(group['publications']);
    }
  }

  return OpdsFeed(
    format: OpdsFeedFormat.opds2,
    title: title.isNotEmpty ? title : baseUri.host,
    url: baseUrl,
    subtitle: subtitle,
    entries: List.unmodifiable(entries),
    nextPageUrl: nextPageUrl,
    prevPageUrl: prevPageUrl,
    searchTemplateUrl: searchTemplateUrl,
    openSearchDescriptionUrl: openSearchDescUrl,
  );
}

OpdsEntry? _parseOpds2Publication(
  Object? raw, {
  required Uri baseUri,
  required bool allowLanHttp,
  required String fallbackId,
}) {
  if (raw is! Map) return null;
  final meta = raw['metadata'] is Map ? raw['metadata'] as Map : const {};
  final title = _cleanText(_readLocalizedString(meta['title']), maxLen: 240);
  if (title.isEmpty) return null;
  final idRaw = meta['identifier'];
  final id = idRaw is String && idRaw.trim().isNotEmpty
      ? _cleanText(idRaw, maxLen: 320)
      : fallbackId;
  final authors = _readContributorList(meta['author']);
  final publisher = _readContributorList(meta['publisher']).join(', ');
  final langRaw = meta['language'];
  final language = langRaw is String
      ? _cleanText(langRaw, maxLen: 32)
      : langRaw is List && langRaw.isNotEmpty && langRaw.first is String
      ? _cleanText(langRaw.first as String, maxLen: 32)
      : '';
  final summary = _stripMarkup(
    _readLocalizedString(meta['description']),
    maxLen: 600,
  );

  var seriesName = '';
  double? seriesIndex;
  final belongsTo = meta['belongsTo'];
  if (belongsTo is Map) {
    final seriesRaw = belongsTo['series'];
    final seriesObj = seriesRaw is Map
        ? seriesRaw
        : seriesRaw is List && seriesRaw.isNotEmpty && seriesRaw.first is Map
        ? seriesRaw.first as Map
        : null;
    if (seriesObj != null) {
      seriesName = _cleanText(
        _readLocalizedString(seriesObj['name']),
        maxLen: 180,
      );
      final pos = seriesObj['position'];
      if (pos is num && pos.isFinite) {
        seriesIndex = pos.toDouble();
      } else if (pos is String) {
        seriesIndex = _parseDouble(pos);
      }
    }
  }

  String? coverUrl;
  final images = raw['images'];
  if (images is List) {
    for (final img in images) {
      if (img is! Map) continue;
      final href = img['href'] is String ? (img['href'] as String).trim() : '';
      if (href.isEmpty) continue;
      coverUrl = _resolveSafeUrl(baseUri, href, allowLanHttp: allowLanHttp);
      if (coverUrl != null) break;
    }
  }

  final acquisitions = <OpdsAcquisition>[];
  String? navigationUrl;
  final links = raw['links'];
  if (links is List) {
    for (final link in links) {
      if (link is! Map) continue;
      final href = link['href'] is String
          ? (link['href'] as String).trim()
          : '';
      if (href.isEmpty) continue;
      final resolved = _resolveSafeUrl(
        baseUri,
        href,
        allowLanHttp: allowLanHttp,
      );
      if (resolved == null) continue;
      final rel = _firstRel(link['rel']);
      final type = link['type'] is String
          ? (link['type'] as String).trim()
          : '';
      final lowerType = type.toLowerCase();
      final linkTitle = _cleanText(
        _readLocalizedString(link['title']),
        maxLen: 120,
      );
      final kind = classifyOpdsMedia(lowerType, resolved);
      final isAcq =
          rel.startsWith('http://opds-spec.org/acquisition') ||
          rel == 'acquisition';
      if (isAcq ||
          kind == OpdsMediaKind.epub ||
          kind == OpdsMediaKind.cbz ||
          kind == OpdsMediaKind.pdf) {
        acquisitions.add(
          OpdsAcquisition(
            href: resolved,
            mimeType: type,
            kind: kind,
            title: linkTitle,
            rel: rel,
            isOpenAccess: rel.contains('open-access'),
          ),
        );
      } else if (lowerType.contains('opds+json') ||
          lowerType.contains('profile=opds-catalog')) {
        navigationUrl ??= resolved;
      }
    }
  }

  return OpdsEntry(
    id: id,
    title: title,
    authors: List.unmodifiable(authors),
    summary: summary,
    coverUrl: coverUrl,
    seriesName: seriesName,
    seriesIndex: seriesIndex,
    language: language,
    publisher: publisher,
    navigationUrl: navigationUrl,
    acquisitions: List.unmodifiable(acquisitions),
  );
}

String _firstRel(Object? raw) {
  if (raw is String) return raw.trim().toLowerCase();
  if (raw is List && raw.isNotEmpty && raw.first is String) {
    return (raw.first as String).trim().toLowerCase();
  }
  return '';
}

String _readLocalizedString(Object? raw) {
  if (raw is String) return raw;
  if (raw is Map) {
    for (final key in const ['zh', 'zh-CN', 'ja', 'en']) {
      if (raw[key] is String) return raw[key] as String;
    }
    for (final value in raw.values) {
      if (value is String) return value;
    }
  }
  return '';
}

List<String> _readContributorList(Object? raw) {
  if (raw is String) {
    final cleaned = _cleanText(raw, maxLen: 120);
    return cleaned.isEmpty ? const [] : [cleaned];
  }
  if (raw is Map) {
    final cleaned = _cleanText(_readLocalizedString(raw['name']), maxLen: 120);
    return cleaned.isEmpty ? const [] : [cleaned];
  }
  if (raw is List) {
    final result = <String>[];
    for (final item in raw) {
      if (item is String) {
        final cleaned = _cleanText(item, maxLen: 120);
        if (cleaned.isNotEmpty) result.add(cleaned);
      } else if (item is Map) {
        final cleaned = _cleanText(
          _readLocalizedString(item['name']),
          maxLen: 120,
        );
        if (cleaned.isNotEmpty) result.add(cleaned);
      }
    }
    return result;
  }
  return const [];
}

String? _resolveSafeUrl(
  Uri baseUri,
  String rawHref, {
  required bool allowLanHttp,
}) {
  final trimmed = rawHref.trim();
  if (trimmed.isEmpty || RegExp(r'[\x00-\x1f\x7f]').hasMatch(trimmed)) {
    return null;
  }
  final resolved = baseUri.resolve(trimmed);
  return OpdsEndpoint.validate(
    resolved.toString(),
    allowLanHttp: allowLanHttp,
  ).endpoint?.value;
}

String? _resolveTemplateUrl(
  Uri baseUri,
  String rawTemplate, {
  required bool allowLanHttp,
}) {
  final trimmed = rawTemplate.trim();
  if (!trimmed.contains('{searchTerms}') ||
      RegExp(r'[\x00-\x1f\x7f]').hasMatch(trimmed)) {
    return null;
  }
  // Resolve relative template paths without percent-encoding `{searchTerms}`.
  String combined;
  if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
    combined = trimmed;
  } else if (trimmed.startsWith('//')) {
    combined = '${baseUri.scheme}:$trimmed';
  } else if (trimmed.startsWith('/')) {
    final origin = OpdsEndpoint.originKeyForUri(baseUri);
    if (origin == null) return null;
    combined = '$origin$trimmed';
  } else {
    final origin = OpdsEndpoint.originKeyForUri(baseUri);
    if (origin == null) return null;
    final dir = baseUri.path.contains('/')
        ? baseUri.path.substring(0, baseUri.path.lastIndexOf('/') + 1)
        : '/';
    combined = '$origin$dir$trimmed';
  }
  final probe = substituteOpenSearchTemplate(
    combined,
    'probe',
    allowLanHttp: allowLanHttp,
  );
  return probe == null ? null : combined;
}

double? _parseDouble(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;
  final value = double.tryParse(trimmed);
  if (value == null || !value.isFinite || value < 0) return null;
  return value;
}

String _cleanText(String raw, {required int maxLen}) {
  final collapsed = raw.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (collapsed.length <= maxLen) return collapsed;
  return collapsed.substring(0, maxLen).trimRight();
}

String _stripMarkup(String raw, {required int maxLen}) {
  final stripped = raw
      .replaceAll(RegExp(r'<[^>]*>'), ' ')
      .replaceAll('&nbsp;', ' ');
  return _cleanText(_decodeXmlEntities(stripped), maxLen: maxLen);
}

Uint8List _stripUtf8Bom(Uint8List bytes) {
  if (bytes.length >= 3 &&
      bytes[0] == 0xef &&
      bytes[1] == 0xbb &&
      bytes[2] == 0xbf) {
    return Uint8List.sublistView(bytes, 3);
  }
  return bytes;
}

int? _firstNonWhitespaceByte(Uint8List bytes) {
  for (final byte in bytes) {
    if (byte != 0x20 && byte != 0x09 && byte != 0x0a && byte != 0x0d) {
      return byte;
    }
  }
  return null;
}

// ---------------------------------------------------------------------------
// Minimal bounded pure-Dart XML parser (rejects DTD / entity declarations)
// ---------------------------------------------------------------------------

class _XmlNode {
  _XmlNode(this.name, this.attributes);

  final String name;
  final Map<String, String> attributes;
  final List<_XmlNode> children = [];
  final StringBuffer textBuf = StringBuffer();

  String get localName {
    final colon = name.indexOf(':');
    return (colon >= 0 ? name.substring(colon + 1) : name).toLowerCase();
  }

  String get text => textBuf.toString();

  String? attr(String key) {
    final lower = key.toLowerCase();
    for (final entry in attributes.entries) {
      if (entry.key.toLowerCase() == lower) return entry.value;
    }
    return null;
  }

  Iterable<_XmlNode> childrenNamed(String local) {
    final lower = local.toLowerCase();
    return children.where((c) => c.localName == lower);
  }

  String childText(String local) {
    final match = childrenNamed(local).firstOrNull;
    return match?.text ?? '';
  }
}

_XmlNode _safeParseXml(Uint8List rawBytes) {
  final bytes = _stripUtf8Bom(rawBytes);
  try {
    // Reuses epub_archive.dart's strict null-byte, <!DOCTYPE and <!ENTITY guard.
    assertSafeXmlBytes(bytes);
  } on EpubException {
    throw const OpdsException(OpdsErrorKind.unsafeXml);
  } on FormatException {
    throw const OpdsException(OpdsErrorKind.invalidResponse);
  }
  final source = utf8.decode(bytes, allowMalformed: false);
  return _XmlParser(source).parse();
}

String _decodeXmlEntities(String input) {
  if (!input.contains('&')) return input;
  return input.replaceAllMapped(
    RegExp(r'&(#x[0-9a-fA-F]+|#[0-9]+|[a-zA-Z]+);'),
    (match) {
      final entity = match.group(1)!;
      if (entity.startsWith('#x')) {
        final code = int.tryParse(entity.substring(2), radix: 16);
        if (code == null || code <= 0 || code > 0x10ffff) return '';
        return String.fromCharCode(code);
      }
      if (entity.startsWith('#')) {
        final code = int.tryParse(entity.substring(1));
        if (code == null || code <= 0 || code > 0x10ffff) return '';
        return String.fromCharCode(code);
      }
      return switch (entity) {
        'amp' => '&',
        'lt' => '<',
        'gt' => '>',
        'quot' => '"',
        'apos' => "'",
        _ => throw const OpdsException(OpdsErrorKind.unsafeXml),
      };
    },
  );
}

class _XmlParser {
  _XmlParser(this._src);

  static const int _maxNodes = 40000;
  static const int _maxDepth = 64;

  final String _src;
  int _pos = 0;
  int _nodeCount = 0;

  _XmlNode parse() {
    final stack = <_XmlNode>[];
    _XmlNode? root;

    while (_pos < _src.length) {
      final lt = _src.indexOf('<', _pos);
      if (lt < 0) {
        if (stack.isNotEmpty) {
          stack.last.textBuf.write(_decodeXmlEntities(_src.substring(_pos)));
        }
        break;
      }
      if (lt > _pos && stack.isNotEmpty) {
        stack.last.textBuf.write(_decodeXmlEntities(_src.substring(_pos, lt)));
      }
      _pos = lt;

      if (_startsWith('<!--')) {
        final end = _src.indexOf('-->', _pos + 4);
        if (end < 0) throw const OpdsException(OpdsErrorKind.invalidResponse);
        _pos = end + 3;
        continue;
      }
      if (_startsWith('<![CDATA[')) {
        final end = _src.indexOf(']]>', _pos + 9);
        if (end < 0) throw const OpdsException(OpdsErrorKind.invalidResponse);
        if (stack.isNotEmpty) {
          stack.last.textBuf.write(_src.substring(_pos + 9, end));
        }
        _pos = end + 3;
        continue;
      }
      if (_startsWith('<?')) {
        final end = _src.indexOf('?>', _pos + 2);
        if (end < 0) throw const OpdsException(OpdsErrorKind.invalidResponse);
        _pos = end + 2;
        continue;
      }
      if (_startsWith('<!')) {
        // Any remaining <! declaration (DOCTYPE, ENTITY, ATTLIST, etc.) is rejected.
        throw const OpdsException(OpdsErrorKind.unsafeXml);
      }
      if (_startsWith('</')) {
        _pos += 2;
        _skipWs();
        final name = _readName();
        _skipWs();
        if (!_consume('>')) {
          throw const OpdsException(OpdsErrorKind.invalidResponse);
        }
        if (stack.isEmpty || stack.last.name != name) {
          throw const OpdsException(OpdsErrorKind.invalidResponse);
        }
        stack.removeLast();
        continue;
      }

      // Opening or self-closing tag
      _pos += 1;
      final name = _readName();
      if (name.isEmpty) {
        throw const OpdsException(OpdsErrorKind.invalidResponse);
      }
      final attrs = _readAttributes();
      final selfClosing = _consume('/');
      if (!_consume('>')) {
        throw const OpdsException(OpdsErrorKind.invalidResponse);
      }
      if (++_nodeCount > _maxNodes || stack.length >= _maxDepth) {
        throw const OpdsException(OpdsErrorKind.unsafeXml);
      }
      final node = _XmlNode(name, attrs);
      if (stack.isNotEmpty) {
        stack.last.children.add(node);
      } else if (root == null) {
        root = node;
      } else {
        throw const OpdsException(OpdsErrorKind.invalidResponse);
      }
      if (!selfClosing) {
        stack.add(node);
      }
    }

    if (root == null || stack.isNotEmpty) {
      throw const OpdsException(OpdsErrorKind.invalidResponse);
    }
    return root;
  }

  bool _startsWith(String prefix) => _src.startsWith(prefix, _pos);

  bool _consume(String ch) {
    if (_pos < _src.length && _src[_pos] == ch) {
      _pos++;
      return true;
    }
    return false;
  }

  void _skipWs() {
    while (_pos < _src.length) {
      final c = _src.codeUnitAt(_pos);
      if (c == 0x20 || c == 0x09 || c == 0x0a || c == 0x0d) {
        _pos++;
      } else {
        break;
      }
    }
  }

  String _readName() {
    final start = _pos;
    while (_pos < _src.length) {
      final c = _src.codeUnitAt(_pos);
      final ok =
          (c >= 0x41 && c <= 0x5a) ||
          (c >= 0x61 && c <= 0x7a) ||
          (c >= 0x30 && c <= 0x39) ||
          c == 0x5f || // _
          c == 0x2d || // -
          c == 0x3a || // :
          c == 0x2e; // .
      if (!ok) break;
      _pos++;
    }
    return _src.substring(start, _pos);
  }

  Map<String, String> _readAttributes() {
    final attrs = <String, String>{};
    while (_pos < _src.length) {
      _skipWs();
      if (_pos >= _src.length) break;
      final c = _src[_pos];
      if (c == '>' || c == '/') break;
      final name = _readName();
      if (name.isEmpty) {
        throw const OpdsException(OpdsErrorKind.invalidResponse);
      }
      _skipWs();
      if (!_consume('=')) {
        throw const OpdsException(OpdsErrorKind.invalidResponse);
      }
      _skipWs();
      if (_pos >= _src.length) {
        throw const OpdsException(OpdsErrorKind.invalidResponse);
      }
      final quote = _src[_pos];
      if (quote != '"' && quote != "'") {
        throw const OpdsException(OpdsErrorKind.invalidResponse);
      }
      _pos++;
      final end = _src.indexOf(quote, _pos);
      if (end < 0) throw const OpdsException(OpdsErrorKind.invalidResponse);
      attrs[name] = _decodeXmlEntities(_src.substring(_pos, end));
      _pos = end + 1;
    }
    return attrs;
  }
}
