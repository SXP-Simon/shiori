import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shiori/l10n/localized_error.dart';

/// Live Hikarinagi OIDC endpoints confirmed via
/// `https://id.hikarinagi.org/oidc/.well-known/openid-configuration`.
abstract final class HikarinagiOAuthEndpoints {
  static const issuer = 'https://id.hikarinagi.org/oidc';
  static const authorization = 'https://id.hikarinagi.org/oidc/auth';
  static const token = 'https://id.hikarinagi.org/oidc/token';
  static const revocation = 'https://id.hikarinagi.org/oidc/token/revocation';
  static const defaultRedirectUri = 'shiori://oauth/hikarinagi';

  /// Default scopes requested by Shiori.
  /// `catalog:full` is intentionally excluded so adult/NSFW content stays hidden.
  static const defaultScopes = <String>[
    'openid',
    'profile',
    'offline_access',
    'catalog:read',
    'user:read',
    'status:read',
    'status:write',
    'collection:read',
    'collection:write',
  ];

  /// Removes `catalog:full` defensively so it can never be requested.
  static List<String> sanitizeScopes(Iterable<String> scopes) => [
    for (final raw in scopes)
      if (raw.trim().isNotEmpty && raw.trim() != 'catalog:full') raw.trim(),
  ];
}

String _base64UrlNoPadding(List<int> bytes) =>
    base64Url.encode(bytes).replaceAll('=', '');

String _randomToken(int byteLength, Random random) {
  final bytes = List<int>.generate(byteLength, (_) => random.nextInt(256));
  return _base64UrlNoPadding(bytes);
}

bool _constantTimeEquals(String a, String b) {
  final ab = utf8.encode(a);
  final bb = utf8.encode(b);
  if (ab.length != bb.length) return false;
  var diff = 0;
  for (var i = 0; i < ab.length; i++) {
    diff |= ab[i] ^ bb[i];
  }
  return diff == 0;
}

/// Pure-Dart RFC 7636 PKCE (`S256`) session parameters for Hikarinagi OIDC.
@immutable
class HikarinagiPkceSession {
  const HikarinagiPkceSession._({
    required this.clientId,
    required this.redirectUri,
    required this.codeVerifier,
    required this.codeChallenge,
    required this.state,
    required this.scopes,
  });

  final String clientId;
  final Uri redirectUri;
  final String codeVerifier;
  final String codeChallenge;
  final String state;
  final List<String> scopes;

  /// Generates a fresh PKCE `S256` challenge and CSRF `state`.
  ///
  /// [scopes] defaults to [HikarinagiOAuthEndpoints.defaultScopes] and always
  /// excludes `catalog:full`.
  factory HikarinagiPkceSession.generate({
    required String clientId,
    String redirectUri = HikarinagiOAuthEndpoints.defaultRedirectUri,
    Iterable<String>? scopes,
    Random? random,
  }) {
    final cleanClient = clientId.trim();
    if (cleanClient.isEmpty) {
      throw LocalizedStateError(
        '请先填写 Hikarinagi OAuth Client ID',
        'Enter your Hikarinagi OAuth Client ID first.',
      );
    }
    final parsedRedirect = Uri.tryParse(redirectUri.trim());
    if (parsedRedirect == null ||
        !parsedRedirect.hasScheme ||
        parsedRedirect.userInfo.isNotEmpty) {
      throw LocalizedStateError('回调地址格式无效', 'Invalid redirect URI.');
    }
    final requested = scopes == null
        ? HikarinagiOAuthEndpoints.defaultScopes
        : HikarinagiOAuthEndpoints.sanitizeScopes(scopes);
    if (requested.isEmpty) {
      throw LocalizedStateError('授权范围不能为空', 'OAuth scopes cannot be empty.');
    }
    final rng = random ?? Random.secure();
    // 64 bytes -> 86 base64url chars (RFC 7636 requires 43..128 chars).
    final verifier = _randomToken(64, rng);
    final challenge = computeS256Challenge(verifier);
    final state = _randomToken(32, rng);
    return HikarinagiPkceSession._(
      clientId: cleanClient,
      redirectUri: parsedRedirect,
      codeVerifier: verifier,
      codeChallenge: challenge,
      state: state,
      scopes: List.unmodifiable(requested),
    );
  }

  /// Computes RFC 7636 `BASE64URL(SHA256(ASCII(verifier)))` without padding.
  static String computeS256Challenge(String verifier) =>
      _base64UrlNoPadding(sha256.convert(ascii.encode(verifier)).bytes);

  Uri buildAuthorizationUri({Uri? endpoint}) {
    final base = endpoint ?? Uri.parse(HikarinagiOAuthEndpoints.authorization);
    final safeScopes = HikarinagiOAuthEndpoints.sanitizeScopes(scopes);
    return base.replace(
      queryParameters: {
        'response_type': 'code',
        'client_id': clientId,
        'redirect_uri': redirectUri.toString(),
        'scope': safeScopes.join(' '),
        'state': state,
        'code_challenge': codeChallenge,
        'code_challenge_method': 'S256',
      },
    );
  }

  /// Parses an OAuth callback URL and strictly validates `state` and origin.
  /// Never includes raw callback URLs or codes in error messages.
  String parseCallbackCode(String rawInput) {
    final trimmed = rawInput.trim();
    if (trimmed.isEmpty) {
      throw LocalizedStateError(
        '请粘贴完整的授权回调链接',
        'Paste the full authorization callback URL.',
      );
    }
    final Uri uri;
    if (trimmed.startsWith('?')) {
      uri = redirectUri.replace(query: trimmed.substring(1));
    } else {
      final parsed = Uri.tryParse(trimmed);
      if (parsed == null || !parsed.hasScheme) {
        throw LocalizedStateError(
          '无法校验 state，请粘贴包含 code 与 state 的完整回调链接',
          'Cannot verify state. Paste the full callback URL containing code and state.',
        );
      }
      if (!_matchesRedirect(parsed, redirectUri)) {
        throw LocalizedStateError(
          '回调地址与本次授权配置不匹配',
          'The callback URL does not match the configured redirect URI.',
        );
      }
      uri = parsed;
    }

    final error = uri.queryParameters['error'];
    if (error != null && error.isNotEmpty) {
      throw LocalizedStateError(
        '授权未完成（$error）',
        'Authorization was not completed ($error).',
      );
    }

    final returnedState = uri.queryParameters['state'] ?? '';
    if (returnedState.isEmpty || !_constantTimeEquals(returnedState, state)) {
      throw LocalizedStateError(
        'state 校验失败，已拒绝本次授权回调',
        'State verification failed. The callback was rejected.',
      );
    }

    final code = uri.queryParameters['code']?.trim() ?? '';
    if (code.isEmpty) {
      throw LocalizedStateError(
        '回调链接中缺少授权码 code',
        'The callback URL is missing the authorization code.',
      );
    }
    return code;
  }

  static bool _matchesRedirect(Uri actual, Uri expected) =>
      actual.scheme.toLowerCase() == expected.scheme.toLowerCase() &&
      actual.host.toLowerCase() == expected.host.toLowerCase() &&
      actual.port == expected.port &&
      actual.path == expected.path &&
      actual.userInfo.isEmpty;

  @override
  String toString() => 'HikarinagiPkceSession(clientId: $clientId)';
}

/// Token exchange / refresh response from `https://id.hikarinagi.org/oidc/token`.
@immutable
class HikarinagiTokenResponse {
  const HikarinagiTokenResponse({
    required this.accessToken,
    this.refreshToken,
    this.expiresIn,
    this.scopes = const [],
    this.tokenType = 'Bearer',
    required this.receivedAt,
  });

  final String accessToken;
  final String? refreshToken;
  final int? expiresIn;
  final List<String> scopes;
  final String tokenType;
  final DateTime receivedAt;

  DateTime? get expiresAt => expiresIn != null && expiresIn! > 0
      ? receivedAt.toUtc().add(Duration(seconds: expiresIn!))
      : null;

  factory HikarinagiTokenResponse.fromJson(
    Map<String, Object?> json, {
    DateTime? now,
  }) {
    final access = (json['access_token'] as String?)?.trim() ?? '';
    if (access.isEmpty) {
      throw LocalizedStateError(
        '授权响应缺少访问令牌',
        'The token response is missing an access token.',
      );
    }
    final refreshRaw = (json['refresh_token'] as String?)?.trim();
    final expiresRaw = json['expires_in'];
    final expiresIn = expiresRaw is num
        ? expiresRaw.toInt()
        : (expiresRaw is String ? int.tryParse(expiresRaw.trim()) : null);
    final scopeRaw = (json['scope'] as String?)?.trim() ?? '';
    final scopes = scopeRaw.isEmpty
        ? const <String>[]
        : HikarinagiOAuthEndpoints.sanitizeScopes(
            scopeRaw.split(RegExp(r'\s+')),
          );
    return HikarinagiTokenResponse(
      accessToken: access,
      refreshToken: (refreshRaw != null && refreshRaw.isNotEmpty)
          ? refreshRaw
          : null,
      expiresIn: expiresIn,
      scopes: scopes,
      tokenType: (json['token_type'] as String?)?.trim() ?? 'Bearer',
      receivedAt: (now ?? DateTime.now()).toUtc(),
    );
  }

  @override
  String toString() => 'HikarinagiTokenResponse(expiresIn: $expiresIn)';
}

/// Exception thrown when token refresh/exchange fails permanently (e.g. revoked).
class HikarinagiOAuthError implements Exception {
  const HikarinagiOAuthError({
    required this.statusCode,
    required this.errorCode,
  });

  final int statusCode;
  final String errorCode;

  bool get isInvalidGrant =>
      errorCode == 'invalid_grant' ||
      errorCode == 'invalid_token' ||
      errorCode == 'revoked_token' ||
      statusCode == 400 ||
      statusCode == 401;

  @override
  String toString() => 'HikarinagiOAuthError($statusCode, $errorCode)';
}

/// Minimal OIDC token & revocation client with `followRedirects = false`.
class HikarinagiOAuthClient {
  HikarinagiOAuthClient({
    http.Client? httpClient,
    Uri? tokenUri,
    Uri? revocationUri,
    DateTime Function()? clock,
  }) : _http = httpClient ?? http.Client(),
       _ownsClient = httpClient == null,
       _tokenUri = tokenUri ?? Uri.parse(HikarinagiOAuthEndpoints.token),
       _revocationUri =
           revocationUri ?? Uri.parse(HikarinagiOAuthEndpoints.revocation),
       _clock = clock ?? DateTime.now;

  final http.Client _http;
  final bool _ownsClient;
  final Uri _tokenUri;
  final Uri _revocationUri;
  final DateTime Function() _clock;

  Future<HikarinagiTokenResponse> exchangeCode({
    required HikarinagiPkceSession session,
    required String code,
  }) => _postToken({
    'grant_type': 'authorization_code',
    'client_id': session.clientId,
    'code': code,
    'redirect_uri': session.redirectUri.toString(),
    'code_verifier': session.codeVerifier,
  });

  Future<HikarinagiTokenResponse> refreshTokens({
    required String clientId,
    required String refreshToken,
  }) => _postToken({
    'grant_type': 'refresh_token',
    'client_id': clientId,
    'refresh_token': refreshToken,
  });

  Future<void> revokeToken({
    required String token,
    String? clientId,
    String tokenTypeHint = 'refresh_token',
  }) async {
    final request = http.Request('POST', _revocationUri)
      ..followRedirects = false
      ..headers['Content-Type'] = 'application/x-www-form-urlencoded'
      ..headers['Accept'] = 'application/json'
      ..bodyFields = {
        'token': token,
        'token_type_hint': tokenTypeHint,
        if (clientId != null && clientId.trim().isNotEmpty)
          'client_id': clientId.trim(),
      };
    final streamed = await _http.send(request);
    await streamed.stream.drain<void>();
  }

  Future<HikarinagiTokenResponse> _postToken(Map<String, String> fields) async {
    final request = http.Request('POST', _tokenUri)
      ..followRedirects = false
      ..headers['Content-Type'] = 'application/x-www-form-urlencoded'
      ..headers['Accept'] = 'application/json'
      ..bodyFields = fields;
    final streamed = await _http.send(request);
    final response = await http.Response.fromStream(streamed);
    Map<String, Object?>? decoded;
    try {
      final raw = jsonDecode(response.body);
      if (raw is Map) {
        decoded = raw.map((k, v) => MapEntry('$k', v));
      }
    } catch (_) {
      decoded = null;
    }
    if (response.statusCode >= 200 &&
        response.statusCode < 300 &&
        decoded != null) {
      return HikarinagiTokenResponse.fromJson(decoded, now: _clock());
    }
    final code =
        (decoded?['error'] as String?)?.trim() ?? 'HTTP_${response.statusCode}';
    throw HikarinagiOAuthError(
      statusCode: response.statusCode,
      errorCode: code,
    );
  }

  void dispose() {
    if (_ownsClient) _http.close();
  }
}
