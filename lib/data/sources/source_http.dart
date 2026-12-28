import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:shiori/core/rules/xpath_rule_engine.dart';

import 'source_directories.dart';
import 'source_models.dart';

const _unsafe = SourceFailure(SourceIssue.blocked);
const _badData = SourceFailure(SourceIssue.invalid);
const _cancelled = SourceFailure(SourceIssue.cancelled);

/// Only ordinary HTTPS endpoints. Source subscriptions are never a way to
/// send authenticated requests to the LAN, file system or a platform handler.
Uri publicSourceUri(String value, {Uri? base}) {
  if (value.isEmpty ||
      value.length > 4096 ||
      RegExp(r'^(?:[a-zA-Z]+:)?//[^/?#]*@').hasMatch(value) ||
      value.contains(RegExp(r'[\x00-\x20\x7F\\]'))) {
    throw _unsafe;
  }
  final parsed = Uri.tryParse(value);
  if (parsed == null) throw _unsafe;
  final uri = base?.resolveUri(parsed) ?? parsed;
  final host = uri.host;
  if (uri.scheme != 'https' ||
      !uri.hasAuthority ||
      uri.userInfo.isNotEmpty ||
      uri.authority.contains('@') ||
      uri.port != 443 ||
      host.length > 253 ||
      !host.contains('.') ||
      host
          .split('.')
          .any(
            (label) => !RegExp(
              r'^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$',
            ).hasMatch(label),
          ) ||
      !RegExp(r'\.[a-z][a-z0-9-]+$').hasMatch(host) ||
      RegExp(
        r'\.(?:local|internal|localhost|lan|home|arpa|onion)$',
      ).hasMatch(host)) {
    throw _unsafe;
  }
  return uri.removeFragment();
}

const sourceHeaderNames = {
  'referer',
  'accept',
  'accept-language',
  'user-agent',
  'content-type',
  'origin',
};

/// Supabase public publishable client keys (`sb_publishable_...`) identify an
/// anonymous public app endpoint and are not private user credentials.
bool isPublicPublishableKey(String value) =>
    RegExp(r'^sb_publishable_[A-Za-z0-9_-]{16,96}$').hasMatch(value);

bool validSourceHeader(String value) =>
    value.length <= 512 && !value.contains(RegExp(r'[^\x20-\x7e]'));

/// Reject local, carrier, transition, multicast and reserved address space.
/// Test all DNS answers, not only the first IPv4 record.
bool isPublicSourceAddress(InternetAddress address) {
  final bytes = address.rawAddress;
  final a = bytes[0], b = bytes[1], c = bytes[2];
  if (bytes.length == 16) {
    return a >= 0x20 &&
        a < 0x40 &&
        !(a == 0x20 &&
            (b == 2 || b == 1 && (c == 0 || (c == 0xd && bytes[3] == 0xb8))));
  }
  return a > 0 &&
      a < 224 &&
      a != 10 &&
      a != 127 &&
      !(a == 100 && (b >= 64 && b <= 127)) &&
      !(a == 169 && b == 254) &&
      !(a == 172 && b >= 16 && b <= 31) &&
      !(a == 192 &&
          (b == 168 || b == 0 && (c == 0 || c == 2) || b == 88 && c == 99)) &&
      !(a == 198 && (b == 18 || b == 19 || b == 51 && c == 100)) &&
      !(a == 203 && b == 0 && c == 113);
}

/// Standard TUN Fake-IP virtual address pools used by Clash, Mihomo, Sing-box,
/// Surge and Shadowrocket. These remain rejected by [isPublicSourceAddress] and
/// are only permitted after authoritative public DNS verifies the hostname.
bool _isVirtualTunnelAddress(InternetAddress address) {
  final bytes = address.rawAddress;
  if (bytes.length == 4) {
    return bytes[0] == 198 && (bytes[1] == 18 || bytes[1] == 19);
  }
  return bytes.length == 16 && (bytes[0] & 0xfe) == 0xfc;
}

class SourceRequest {
  const SourceRequest(
    this.uri, {
    this.headers = const {},
    this.postData,
    this.episodePage = false,
    this.byteLimit = PublicSourceReader.maxBytes,
  }) : catalog = false;

  const SourceRequest.catalog(this.uri, {required this.byteLimit})
    : catalog = true,
      headers = const {},
      postData = null,
      episodePage = false;

  final bool catalog;
  final Uri uri;
  final Map<String, String> headers;
  final String? postData;
  final bool episodePage;
  final int byteLimit;
}

class SourceDocument {
  const SourceDocument(this.uri, this.text, {this.mime = ''});
  final Uri uri;
  final String text;
  final String mime;
}

abstract interface class SourceReader {
  Future<SourceDocument> read(SourceRequest request, CancelToken cancel);
  Future<void> checkMedia(Uri uri, CancelToken cancel);
  void close();
}

SourceFailure sourceFailure(Object error) {
  if (error is SourceFailure) return error;
  if (error is DioException) {
    if (error.type == DioExceptionType.cancel) return _cancelled;
    if (error.type == DioExceptionType.badCertificate) {
      return const SourceFailure(SourceIssue.tls);
    }
    if (error.type == DioExceptionType.connectionTimeout ||
        error.type == DioExceptionType.sendTimeout ||
        error.type == DioExceptionType.receiveTimeout) {
      return const SourceFailure(SourceIssue.timeout);
    }
    if (error.error != null) return sourceFailure(error.error!);
    return const SourceFailure(SourceIssue.network);
  }
  if (error is TimeoutException) {
    return const SourceFailure(SourceIssue.timeout);
  }
  if (error is TlsException) return const SourceFailure(SourceIssue.tls);
  if (error is SocketException) {
    // Only classify an OS-reported local connectivity failure as device-wide.
    // DNS, TLS and remote connection errors can affect just one site.
    return const {
          50,
          51,
          100,
          101,
          10050,
          10051,
        }.contains(error.osError?.errorCode)
        ? const SourceFailure(SourceIssue.offline)
        : const SourceFailure(SourceIssue.network);
  }
  if (error is IOException) return const SourceFailure(SourceIssue.network);
  return _badData;
}

/// A separate, credential-free client. No cookies, app tokens or Referer
/// inherited from the catalog, Bangumi, AniList or the 9anime resolver.
class PublicSourceReader implements SourceReader {
  PublicSourceReader({
    Dio? client,
    Future<List<InternetAddress>> Function(String)? lookup,
    Future<List<InternetAddress>> Function(String)? publicDnsLookup,
  }) : _lookup = lookup ?? InternetAddress.lookup,
       _publicDnsLookup =
           publicDnsLookup ?? (lookup == null ? resolvePublicDns : null),
       _catalog = client,
       _dio = client ?? Dio() {
    if (client == null) {
      _dio.httpClientAdapter = IOHttpClientAdapter(
        createHttpClient: createHttpClient,
      );
    }
  }

  /// Isolated, credential-free DoH query used only to verify that a hostname
  /// mapped to a TUN Fake-IP address resolves to public IPs globally. Tries
  /// AliDNS first for Mainland direct connectivity and falls back once to
  /// Cloudflare DoH for overseas-routed VPNs.
  static Future<List<InternetAddress>> resolvePublicDns(String host) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 3)
      ..idleTimeout = const Duration(seconds: 4);
    Future<List<InternetAddress>> query(
      Uri uri, {
      Map<String, String> headers = const {},
    }) async {
      final req = await client.getUrl(uri);
      req.followRedirects = false;
      headers.forEach(req.headers.set);
      final res = await req.close();
      if (res.statusCode != 200) return const [];
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in res) {
        if (bytes.length + chunk.length > 65536) {
          throw const FormatException('Invalid DNS response');
        }
        bytes.add(chunk);
      }
      final body = jsonDecode(utf8.decode(bytes.takeBytes()));
      if (body is! Map || body['Status'] != 0) return const [];
      final answers = body['Answer'];
      if (answers is! List) return const [];
      final parsed = <InternetAddress>[];
      for (final item in answers) {
        if (item is! Map) continue;
        final recordType = item['type'];
        final data = item['data'];
        if ((recordType == 1 || recordType == 28) && data is String) {
          final addr = InternetAddress.tryParse(data.trim());
          if (addr != null) parsed.add(addr);
        }
      }
      return parsed;
    }

    Future<List<InternetAddress>> resolveVia(
      String authority,
      String path, {
      Map<String, String> headers = const {},
    }) async {
      final results = await Future.wait([
        query(
          Uri.https(authority, path, {'name': host, 'type': '1'}),
          headers: headers,
        ),
        query(
          Uri.https(authority, path, {'name': host, 'type': '28'}),
          headers: headers,
        ),
      ]).timeout(const Duration(seconds: 3));
      return [...results[0], ...results[1]];
    }

    try {
      try {
        final primary = await resolveVia('dns.alidns.com', '/resolve');
        if (primary.isNotEmpty) return primary;
      } catch (_) {
        // Fall through to Cloudflare DoH below.
      }
      return await resolveVia(
        'cloudflare-dns.com',
        '/dns-query',
        headers: const {'accept': 'application/dns-json'},
      );
    } finally {
      client.close(force: true);
    }
  }

  final Dio _dio;
  // Stock HTTPS, as in the connectivity check. Some VPNs return virtual
  // addresses to local DNS queries and resolve the real host in the tunnel.
  // This isolated client only makes fixed, anonymous directory GETs.
  Dio? _catalog;
  final Future<List<InternetAddress>> Function(String) _lookup;
  final Future<List<InternetAddress>> Function(String)? _publicDnsLookup;
  final _recent = <String, (DateTime, Future<List<InternetAddress>>)>{};
  static const maxBytes = 2 * 1024 * 1024;

  Future<List<InternetAddress>> _addresses(Uri uri) {
    publicSourceUri(uri.toString());
    final now = DateTime.now();
    final current = _recent[uri.host];
    if (current != null && current.$1.isAfter(now)) return current.$2;
    if (_recent.length >= 128) _recent.remove(_recent.keys.first);
    late final Future<List<InternetAddress>> request;
    request = _publicLookup(uri.host).onError((Object error, StackTrace stack) {
      // A user may immediately retry after switching networks or DNS modes.
      if (identical(_recent[uri.host]?.$2, request)) _recent.remove(uri.host);
      Error.throwWithStackTrace(error, stack);
    });
    _recent[uri.host] = (now.add(const Duration(seconds: 20)), request);
    return request;
  }

  Future<List<InternetAddress>> _publicLookup(String host) async {
    final addresses = await _lookup(host).timeout(const Duration(seconds: 7));
    if (addresses.isEmpty) throw const SourceFailure(SourceIssue.network);
    if (addresses.every(isPublicSourceAddress)) return addresses;
    final publicDns = _publicDnsLookup;
    if (publicDns != null &&
        addresses.every(
          (a) => isPublicSourceAddress(a) || _isVirtualTunnelAddress(a),
        )) {
      List<InternetAddress> verified;
      try {
        verified = await publicDns(host).timeout(const Duration(seconds: 4));
      } catch (_) {
        throw const NonPublicSourceAddress();
      }
      if (verified.isNotEmpty && verified.every(isPublicSourceAddress)) {
        return addresses;
      }
    }
    throw const NonPublicSourceAddress();
  }

  HttpClient createHttpClient() {
    final client = HttpClient()..idleTimeout = const Duration(seconds: 12);
    // When there is an explicit HTTPS proxy, Dart maintains the CONNECT tunnel
    // and TLS verification. For direct traffic, connect to a validated IP and
    // preserve the original hostname for SNI and certificate verification.
    client.connectionFactory = (uri, proxyHost, proxyPort) async {
      publicSourceUri(uri.toString());
      if (proxyHost != null && proxyPort != null) {
        return Socket.startConnect(proxyHost, proxyPort);
      }
      final addresses = await _addresses(uri);
      final first = addresses.first;
      final alternate = addresses
          .where((a) => a.type != first.type)
          .firstOrNull;
      final attempts = [
        first,
        if (alternate != null)
          alternate
        else if (addresses.length > 1)
          addresses[1],
      ];
      Socket? socket;
      bool cancelled = false;
      Future<Socket> connect() async {
        bool offline = true;
        for (final address in attempts) {
          try {
            socket = await Socket.connect(
              address,
              uri.port,
              timeout: const Duration(seconds: 2),
            );
            if (cancelled) throw _cancelled;
            return await SecureSocket.secure(
              socket!,
              host: uri.host,
            ).timeout(const Duration(seconds: 4));
          } on SocketException catch (error) {
            socket?.destroy();
            if (cancelled) throw _cancelled;
            if (sourceFailure(error).issue != SourceIssue.offline) {
              offline = false;
            }
          } catch (_) {
            socket?.destroy();
            rethrow;
          }
        }
        throw SourceFailure(
          offline ? SourceIssue.offline : SourceIssue.network,
        );
      }

      return ConnectionTask.fromSocket(connect(), () {
        cancelled = true;
        socket?.destroy();
      });
    };
    return client;
  }

  @override
  Future<void> checkMedia(Uri uri, CancelToken cancel) async {
    if (cancel.isCancelled) throw _cancelled;
    await _addresses(uri);
    if (cancel.isCancelled) throw _cancelled;
  }

  @override
  Future<SourceDocument> read(SourceRequest request, CancelToken cancel) async {
    var uri = publicSourceUri(request.uri.toString());
    final limit = request.byteLimit.clamp(1, maxBytes);
    final headers = {
      'user-agent': XPathRuleEngine.defaultUserAgent,
      'accept': 'text/html,application/json,*/*;q=0.5',
      'accept-language': 'zh-CN,zh;q=0.9,en;q=0.7',
    };
    for (final e in request.headers.entries) {
      final name = e.key.toLowerCase();
      final allowedPublishableKey =
          name == 'apikey' && isPublicPublishableKey(e.value);
      if ((!sourceHeaderNames.contains(name) && !allowedPublishableKey) ||
          !validSourceHeader(e.value)) {
        throw _unsafe;
      }
      if (name == 'referer' || name == 'origin') publicSourceUri(e.value);
      headers[name] = e.value;
    }
    final builtIn = request.catalog && isBuiltInSourceFile(uri);
    final client = builtIn ? (_catalog ??= Dio()) : _dio;
    for (var redirects = 0; redirects <= 3; redirects++) {
      if (cancel.isCancelled) throw _cancelled;
      if (!builtIn) await checkMedia(uri, cancel);
      // Bound the underlying stream as well as the result consumed below.
      final hop = CancelToken();
      unawaited(cancel.whenCancel.then((_) => hop.cancel()));
      final response = await client.requestUri<ResponseBody>(
        uri,
        cancelToken: hop,
        data: request.postData,
        options: Options(
          method: request.postData == null ? 'GET' : 'POST',
          responseType: ResponseType.stream,
          followRedirects: false,
          validateStatus: (_) => true,
          connectTimeout: const Duration(seconds: 8),
          sendTimeout: const Duration(seconds: 5),
          receiveTimeout: const Duration(seconds: 6),
          headers: headers,
        ),
      );
      final code = response.statusCode ?? 0;
      final body = response.data;
      if (body == null) throw _badData;
      var readStarted = false;
      try {
        if ([301, 302, 303, 307, 308].contains(code)) {
          if (builtIn) throw const SourceFailure(SourceIssue.redirect);
          final location = response.headers.value('location');
          if (request.postData != null || location == null) throw _unsafe;
          final next = publicSourceUri(location, base: uri);
          if (next.origin != uri.origin) {
            if (next.host != uri.host) throw SourceHostMigrated(next.host);
            throw _unsafe;
          }
          uri = next;
          continue;
        }
        if (code == 429) throw const SourceFailure(SourceIssue.limited);
        if (code == 401 || code == 403 || code == 407) {
          throw const SourceFailure(SourceIssue.verification);
        }
        if (code == 451) throw _unsafe;
        // A removed episode is not evidence that the site's other releases
        // are broken. Keep catalogue and rule failures distinct.
        if (request.episodePage && (code == 404 || code == 410)) {
          throw const SourceFailure(SourceIssue.missing);
        }
        if (code < 200 || code > 299) {
          throw const SourceFailure(SourceIssue.unavailable);
        }
        final mime =
            response.headers
                .value('content-type')
                ?.split(';')
                .first
                .toLowerCase()
                .trim() ??
            '';
        if (mime.startsWith('video/') || mime.contains('mpegurl')) {
          return SourceDocument(uri, '', mime: mime);
        }
        if ((int.tryParse(response.headers.value('content-length') ?? '') ??
                0) >
            limit) {
          throw _badData;
        }
        final bytes = BytesBuilder(copy: false);
        readStarted = true;
        await for (final chunk in body.stream) {
          if (cancel.isCancelled) throw _cancelled;
          if (bytes.length + chunk.length > limit) throw _badData;
          bytes.add(chunk);
        }
        final text = utf8.decode(bytes.takeBytes(), allowMalformed: true);
        if (RegExp(
          r'''<title[^>]*>\s*(?:验证码|人机验证|安全验证|Just a moment|Access denied|需要登录)|(?:class|id)=["'](?:g-recaptcha|cf-challenge|cf-turnstile)["']''',
          caseSensitive: false,
        ).hasMatch(text)) {
          throw const SourceFailure(SourceIssue.verification);
        }
        return SourceDocument(uri, text, mime: mime);
      } finally {
        if (!readStarted) await body.stream.listen(null).cancel();
        hop.cancel();
      }
    }
    throw const SourceFailure(SourceIssue.network);
  }

  @override
  void close() {
    _dio.close(force: true);
    if (!identical(_dio, _catalog)) _catalog?.close(force: true);
  }
}
