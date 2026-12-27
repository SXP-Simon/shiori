import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart' show CancelToken;

import 'scene_search.dart' show sceneImageType;
import 'sources/source_http.dart';
import 'sources/source_models.dart' show SourceFailure, SourceIssue;

enum SceneLinkIssue {
  invalidUrl,
  blocked,
  tooLarge,
  timeout,
  cancelled,
  unavailable,
  invalidImage,
}

class SceneLinkFailure implements Exception {
  const SceneLinkFailure(this.issue);
  final SceneLinkIssue issue;
}

/// Fetches only the selected public image. A separate user action sends the
/// prepared pixels to the search service, which never receives the source URL.
abstract final class SceneImageLink {
  static const _limit = 12 * 1024 * 1024;
  static const _blocked = SceneLinkFailure(SceneLinkIssue.blocked);
  static const _cancelled = SceneLinkFailure(SceneLinkIssue.cancelled);
  static const _invalid = SceneLinkFailure(SceneLinkIssue.invalidImage);
  static const _tooLarge = SceneLinkFailure(SceneLinkIssue.tooLarge);
  static const _timeout = SceneLinkFailure(SceneLinkIssue.timeout);
  static const _unavailable = SceneLinkFailure(SceneLinkIssue.unavailable);

  static final _authority = RegExp(
    r'^https://[a-z0-9.-]+(?::443)?(?:[/?]|$)',
    caseSensitive: false,
  );
  static final _credential = RegExp(
    r'(?:token|auth(?:orization)?|cookie|pass(?:word)?|session(?:id)?|'
    r'credential|secret|signature|(?:api|access|private)[-_]?key)$',
    caseSensitive: false,
  );

  static Future<Uint8List> load(
    String url, {
    CancelToken? cancelToken,
    Future<List<InternetAddress>> Function(String) lookup =
        InternetAddress.lookup,
  }) async {
    if (cancelToken?.isCancelled == true) throw _cancelled;
    final Uri uri;
    try {
      uri = publicSourceUri(url);
      if (!_authority.hasMatch(url) ||
          url.contains('#') ||
          uri.queryParameters.keys.any(_credential.hasMatch)) {
        throw _blocked;
      }
    } catch (_) {
      throw const SceneLinkFailure(SceneLinkIssue.invalidUrl);
    }

    var stopped = false;
    final reader = PublicSourceReader(
      lookup: (host) async {
        final addresses = await lookup(host);
        if (stopped || cancelToken?.isCancelled == true) throw _cancelled;
        return addresses;
      },
      publicDnsLookup: identical(lookup, InternetAddress.lookup)
          ? PublicSourceReader.resolvePublicDns
          : null,
    );
    HttpClient? client;
    try {
      // A CONNECT proxy could resolve the hostname again. Use only the
      // reader's checked IP sockets, preserving the original TLS hostname.
      if (HttpClient.findProxyFromEnvironment(uri) != 'DIRECT') throw _blocked;
      client = reader.createHttpClient()
        ..findProxy = null
        ..userAgent = null
        ..autoUncompress = false;
      final data = await Future.any<Uint8List?>([
        _read(client, uri),
        if (cancelToken != null) cancelToken.whenCancel.then((_) => null),
      ]).timeout(const Duration(seconds: 18));
      if (data == null || cancelToken?.isCancelled == true) throw _cancelled;
      return data;
    } on SceneLinkFailure {
      rethrow;
    } on SourceFailure catch (e) {
      throw e.issue == SourceIssue.blocked ? _blocked : _unavailable;
    } on TimeoutException {
      throw _timeout;
    } catch (_) {
      throw _unavailable;
    } finally {
      stopped = true;
      client?.close(force: true);
      reader.close();
    }
  }

  static Future<Uint8List> _read(HttpClient client, Uri uri) async {
    final request = await client.getUrl(uri);
    request
      ..followRedirects = false
      ..maxRedirects = 0
      ..headers.set(HttpHeaders.acceptEncodingHeader, 'identity')
      ..headers.set(
        HttpHeaders.acceptHeader,
        'image/jpeg, image/png, image/webp',
      );
    final response = await request.close();
    final status = response.statusCode;
    if (status >= 300 && status < 400 ||
        status == 401 ||
        status == 403 ||
        status == 407) {
      throw _blocked;
    }
    if (status == 408 || status == 504) throw _timeout;
    if (status != 200) throw _unavailable;
    if (response.contentLength > _limit) throw _tooLarge;
    final encoding = response.headers.value(HttpHeaders.contentEncodingHeader);
    if (encoding != null && encoding.toLowerCase() != 'identity') {
      throw _invalid;
    }
    final mime = response.headers.contentType?.mimeType;
    if (mime != null &&
        mime != 'application/octet-stream' &&
        !mime.startsWith('image/')) {
      throw _invalid;
    }
    final bytes = BytesBuilder();
    await for (final chunk in response) {
      if (bytes.length + chunk.length > _limit) throw _tooLarge;
      bytes.add(chunk);
    }
    final data = bytes.takeBytes();
    if (sceneImageType(data) == null) throw _invalid;
    return data;
  }
}
