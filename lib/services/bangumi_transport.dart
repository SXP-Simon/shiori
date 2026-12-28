import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:ech_http/ech_http.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:shiori/data/sources/source_http.dart' show publicSourceUri;
import 'package:shiori/data/sources/source_models.dart' show SourceFailure;

import 'bangumi_transport_error.dart';

enum BangumiConnection { auto, direct, ech }

/// Optional user-configured HTTPS mirrors/reverse proxies for Bangumi's three
/// origins (`api.bgm.tv`, `next.bgm.tv`, `lain.bgm.tv`). Empty fields keep the
/// official hosts and continue using the selected [BangumiConnection] policy.
class BangumiEndpoints {
  const BangumiEndpoints({this.api = '', this.next = '', this.image = ''});

  final String api;
  final String next;
  final String image;

  bool get isEmpty => api.isEmpty && next.isEmpty && image.isEmpty;
  bool get hasCustom => !isEmpty;

  /// Accepts empty (official default), a bare public hostname, or an explicit
  /// `https://` base URL with an optional path prefix. Rejects plain HTTP,
  /// credentials, query strings, fragments, IP literals and local hostnames.
  static String? parse(String raw, {String? defaultHost}) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    if (trimmed.contains('#') || trimmed.contains('..')) return null;
    final candidate = trimmed.contains('://') ? trimmed : 'https://$trimmed';
    final Uri uri;
    try {
      uri = publicSourceUri(candidate);
    } on SourceFailure {
      return null;
    }
    if (uri.hasQuery || uri.hasFragment) return null;
    final basePath = uri.path.replaceFirst(RegExp(r'/+$'), '');
    if (basePath.length > 128) return null;
    if (defaultHost != null && uri.host == defaultHost && basePath.isEmpty) {
      return '';
    }
    return 'https://${uri.host}$basePath';
  }

  static BangumiEndpoints? tryParse({
    String api = '',
    String next = '',
    String image = '',
  }) {
    final a = parse(api, defaultHost: 'api.bgm.tv');
    final n = parse(next, defaultHost: 'next.bgm.tv');
    final i = parse(image, defaultHost: 'lain.bgm.tv');
    if (a == null || n == null || i == null) return null;
    return BangumiEndpoints(api: a, next: n, image: i);
  }

  BangumiEndpoints normalized() => BangumiEndpoints(
    api: parse(api, defaultHost: 'api.bgm.tv') ?? '',
    next: parse(next, defaultHost: 'next.bgm.tv') ?? '',
    image: parse(image, defaultHost: 'lain.bgm.tv') ?? '',
  );

  String customForHost(String host) => switch (host) {
    'api.bgm.tv' => api,
    'next.bgm.tv' => next,
    'lain.bgm.tv' => image,
    _ => '',
  };

  Uri resolve(Uri uri) {
    final base = customForHost(uri.host);
    if (base.isEmpty) return uri;
    final raw = uri.toString();
    final suffix = raw.substring(uri.origin.length);
    return Uri.parse('$base$suffix');
  }

  bool matches(Uri url) {
    final full = url.toString();
    for (final base in [api, next, image]) {
      if (base.isEmpty) continue;
      if (full == base ||
          full.startsWith('$base/') ||
          full.startsWith('$base?')) {
        return true;
      }
    }
    return false;
  }

  @override
  bool operator ==(Object other) =>
      other is BangumiEndpoints &&
      other.api == api &&
      other.next == next &&
      other.image == image;

  @override
  int get hashCode => Object.hash(api, next, image);
}

typedef BangumiResponse = ({
  int status,
  String? retryAfter,
  Uint8List bytes,
  BangumiConnection? route,
});

/// One policy for the REST API, public web views and original artwork.
/// No requests are made until the app actually needs Bangumi.
class BangumiTransport {
  BangumiTransport({
    required this.mode,
    required this.proxyFor,
    this.endpoints = const BangumiEndpoints(),
    http.Client? direct,
    http.Client? encrypted,
    this.fallbackDelay = const Duration(milliseconds: 1800),
  }) : _direct = direct,
       _encrypted = encrypted;

  final BangumiConnection mode;
  final String Function(Uri) proxyFor;
  final BangumiEndpoints endpoints;
  final Duration fallbackDelay;
  http.Client? _direct;
  http.Client? _encrypted;
  _Bootstrap? _dns;
  int _active = 0;
  bool _closed = false;
  bool _echConfirmed = false;
  DateTime? _preferEchUntil;

  static const _hosts = {'api.bgm.tv', 'next.bgm.tv', 'lain.bgm.tv'};
  static bool supports(Uri uri) =>
      uri.isScheme('https') &&
      uri.port == 443 &&
      uri.userInfo.isEmpty &&
      _hosts.contains(uri.host);

  http.Client _client(BangumiConnection route) {
    if (route == BangumiConnection.direct) {
      return _direct ??= IOClient(
        HttpClient()
          ..connectionTimeout = const Duration(seconds: 6)
          ..maxConnectionsPerHost = 8
          ..findProxy = proxyFor,
      );
    }
    // The three origins currently advertise the same Cloudflare edge set.
    // These are connection hints only. TLS, Host and certificate verification
    // always use the requested Bangumi origin, never the IP or DNS provider.
    const edges = ['104.26.8.23', '104.26.9.23', '172.67.73.67'];
    return _encrypted ??= EchClient(
      connectTimeout: const Duration(milliseconds: 2200),
      timeout: const Duration(seconds: 16),
      maxConcurrentRequests: 12,
      resolver: DohEchResolver(
        client: _dns ??= _Bootstrap(),
        endpoint: Uri.https('dns.alidns.com', '/resolve'),
        hosts: _hosts,
        configDomains: {for (final h in _hosts) h: 'crypto.cloudflare.com'},
        addressOverrides: {for (final h in _hosts) h: edges},
      ),
    );
  }

  // POST is used for read-only searches, too. A write may have reached
  // the server even if we never received its response. Never send it twice.
  static bool _read(String method, Uri uri) =>
      method == 'GET' ||
      method == 'POST' &&
          const {
            '/v0/search/subjects',
            '/v0/search/persons',
            '/v0/search/characters',
            '/p1/search/subjects',
          }.contains(uri.path);

  Future<BangumiResponse> request(
    Uri uri, {
    String method = 'GET',
    Map<String, String> headers = const {},
    Uint8List? body,
    Future<void>? cancel,
    Duration timeout = const Duration(seconds: 14),
    int maxBytes = 16 << 20,
  }) async {
    if (_closed || !supports(uri)) throw StateError('Invalid Bangumi route');
    final requestHeaders = Map<String, String>.unmodifiable(headers);
    final requestBody = body == null ? null : Uint8List.fromList(body);
    final account = requestHeaders.keys.any(
      (h) => h.toLowerCase() == 'authorization',
    );
    if (account && uri.host != 'api.bgm.tv') {
      throw StateError('Invalid Bangumi account origin');
    }
    final target = endpoints.resolve(uri);
    final custom = target != uri;
    final proxy = proxyFor(target) != 'DIRECT';
    final auto = !custom && mode == BangumiConnection.auto && !proxy;
    final read = _read(method, uri);
    final preferEch =
        auto &&
        ((_preferEchUntil?.isAfter(DateTime.now()) ?? false) ||
            (!read && _echConfirmed));
    final primary =
        !custom && !proxy && (mode == BangumiConnection.ech || preferEch)
        ? BangumiConnection.ech
        : BangumiConnection.direct;
    final secondary = preferEch
        ? BangumiConnection.direct
        : BangumiConnection.ech;
    final retry = auto && read;
    final stop = Completer<void>();
    final result = Completer<BangumiResponse>();
    Timer? delayed;
    // Streaming responses with steady progress should not be downloaded twice.
    var progressing = false;
    // A status such as 429 or 401 is authoritative even if a second
    // connection has already been opened and the first body is still slow.
    BangumiConnection? rejected;
    BangumiResponse? rejection;
    bool ignore(BangumiConnection route) =>
        result.isCompleted || rejected != null && rejected != route;
    var started = 0;
    var failed = 0;
    _active++;

    // A slow ordinary connection can still win when ECH is unavailable.
    // Share a single deadline across both attempts, including body transfer.
    Future<void> run(BangumiConnection route) async {
      if (ignore(route) || _closed && started > 0) return;
      started++;
      int? status;
      try {
        final req =
            http.AbortableRequest(method, target, abortTrigger: stop.future)
              ..followRedirects = false
              ..headers.addAll(requestHeaders);
        if (requestBody != null) req.bodyBytes = requestBody;
        final response = await _client(route).send(req);
        if (ignore(route)) {
          await response.stream.listen(null, onError: (_) {}).cancel();
          return;
        }
        status = response.statusCode;
        if (route == BangumiConnection.ech &&
            (response is! EchResponse || !response.echAccepted)) {
          await response.stream.listen(null, onError: (_) {}).cancel();
          throw const HandshakeException('ECH not accepted');
        }
        if (status >= 500 && started > failed + 1) {
          // A transient gateway error must not replace a healthy but slow
          // response already arriving on the other connection.
          failed++;
          await response.stream.listen(null, onError: (_) {}).cancel();
          return;
        }
        if (status < 200 || status >= 300) {
          rejected = route;
          delayed?.cancel();
          rejection = (
            status: status,
            retryAfter: response.headers['retry-after'],
            bytes: Uint8List(0),
            route: proxy || custom ? null : route,
          );
          // A 403 or 404 may explain scope or collection state. All other
          // error bodies are unused, including 401 and 429.
          if (status != 403 && status != 404) {
            result.complete(rejection!);
            await response.stream.listen(null, onError: (_) {}).cancel();
            return;
          }
        }
        final bytes = BytesBuilder(copy: false);
        await for (final chunk in response.stream) {
          if (ignore(route)) return;
          if (bytes.length + chunk.length > maxBytes) {
            throw const FormatException('Response too large');
          }
          bytes.add(chunk);
          if (chunk.isNotEmpty) progressing = true;
        }
        if (ignore(route)) return;
        if (auto && status >= 200 && status < 300) {
          if (route == BangumiConnection.ech) {
            _echConfirmed = true;
            _preferEchUntil = DateTime.now().add(const Duration(minutes: 30));
          } else if (route == BangumiConnection.direct) {
            _echConfirmed = false;
            _preferEchUntil = null;
          }
        }
        result.complete((
          status: status,
          retryAfter: response.headers['retry-after'],
          bytes: bytes.takeBytes(),
          route: proxy || custom ? null : route,
        ));
      } catch (error, stack) {
        if (ignore(route)) return;
        if (rejection != null) {
          result.complete(rejection!);
          return;
        }
        failed++;
        final recoverable =
            retry &&
            (status == null || status >= 200 && status < 300) &&
            _transient(error);
        if (recoverable && started == 1 && !_closed) {
          delayed?.cancel();
          unawaited(run(secondary));
        } else if (failed == started || !recoverable && route == primary) {
          result.completeError(error, stack);
        }
      }
    }

    try {
      unawaited(
        cancel?.then((_) {
          if (!result.isCompleted) {
            result.completeError(http.RequestAbortedException(uri));
          }
        }),
      );
      if (retry) {
        void onIdle() {
          if (progressing) {
            progressing = false;
            delayed = Timer(fallbackDelay, onIdle);
          } else {
            unawaited(run(secondary));
          }
        }

        delayed = Timer(fallbackDelay, onIdle);
      }
      // Observe a previously completed cancellation before dispatching even
      // a single byte (e.g. sign-out between composing and sending a write).
      if (cancel == null) {
        unawaited(run(primary));
      } else {
        scheduleMicrotask(() => unawaited(run(primary)));
      }
      return await result.future.timeout(
        timeout,
        onTimeout: () {
          if (rejection != null) {
            result.complete(rejection!);
            return rejection!;
          }
          final error = TimeoutException('Bangumi response timed out', timeout);
          result.completeError(error);
          throw error;
        },
      );
    } finally {
      delayed?.cancel();
      stop.complete();
      _active--;
      if (_closed && _active == 0) close();
    }
  }

  void close() {
    _closed = true;
    if (_active != 0) return;
    _direct?.close();
    _encrypted?.close();
    _dns?.close();
  }
}

bool _transient(Object error) {
  if (error is TimeoutException ||
      error is SocketException ||
      bangumiConnectionInterrupted(error)) {
    return true;
  }
  if (error is EchException) {
    // DNS configuration missing, connect failures, partial body or timeout.
    // Do not reclassify a rejected certificate as a transport outage.
    return const {
      null,
      5,
      6,
      7,
      18,
      28,
      52,
      55,
      56,
      92,
      101,
    }.contains(error.nativeCode);
  }
  return error is http.ClientException &&
      bangumiConnectionInterrupted(HttpException(error.message));
}

/// The bootstrap client only sees the CDN's public HTTPS record. It shares
/// neither cookies, headers nor connections with the API client.
class _Bootstrap extends http.BaseClient {
  final _client = IOClient(
    HttpClient()..connectionTimeout = const Duration(seconds: 3),
  );

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    final abort = Completer<void>();
    final timer = Timer(const Duration(seconds: 4), abort.complete);
    final req =
        http.AbortableRequest('GET', request.url, abortTrigger: abort.future)
          ..followRedirects = false
          ..headers.addAll(request.headers);
    return _client
        .send(req)
        .then((response) async {
          // DoH returns a small JSON document. Bound it before the resolver.
          final data = BytesBuilder(copy: false);
          await for (final chunk in response.stream) {
            if (data.length + chunk.length > 65536) {
              throw const FormatException('Invalid DNS response');
            }
            data.add(chunk);
          }
          return http.StreamedResponse(
            Stream.value(data.takeBytes()),
            response.statusCode,
          );
        })
        .whenComplete(timer.cancel);
  }

  @override
  void close() => _client.close();
}

/// Keep Dio's existing JSON encoding, per-request cancellation and status
/// handling. Read the current policy on each request after a settings change.
class BangumiAdapter implements HttpClientAdapter {
  BangumiAdapter(this.transport);
  final BangumiTransport Function() transport;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final data = BytesBuilder(copy: false);
    if (requestStream != null) {
      await for (final bytes in requestStream) {
        data.add(bytes);
      }
    }
    if (options.cancelToken?.isCancelled == true) {
      throw options.cancelToken!.cancelError!;
    }
    try {
      final response = await transport().request(
        options.uri,
        method: options.method,
        headers: {
          for (final item in options.headers.entries)
            if (item.key.toLowerCase() != 'content-length')
              item.key: item.value.toString(),
        },
        body: requestStream == null ? null : data.takeBytes(),
        cancel: cancelFuture,
        timeout: options.receiveTimeout ?? const Duration(seconds: 14),
      );
      return ResponseBody.fromBytes(
        response.bytes,
        response.status,
        headers: {
          if (response.retryAfter case final after?) 'retry-after': [after],
        },
      );
    } catch (error) {
      if (_transient(error)) {
        throw DioException.connectionError(
          requestOptions: options,
          reason: 'Bangumi connection interrupted',
          error: const SocketException('Bangumi connection interrupted'),
        );
      }
      rethrow;
    }
  }

  @override
  void close({bool force = false}) {} // The app owns the shared transport.
}
