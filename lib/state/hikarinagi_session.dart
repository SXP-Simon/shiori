import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shiori/data/hikarinagi/hikarinagi_client.dart';
import 'package:shiori/data/hikarinagi/hikarinagi_models.dart';
import 'package:shiori/data/hikarinagi/hikarinagi_pkce.dart';
import 'package:shiori/data/hikarinagi/hikarinagi_store.dart';
import 'package:shiori/l10n/localized_error.dart';

export 'package:shiori/data/hikarinagi/hikarinagi_client.dart';
export 'package:shiori/data/hikarinagi/hikarinagi_models.dart';
export 'package:shiori/data/hikarinagi/hikarinagi_pkce.dart';
export 'package:shiori/data/hikarinagi/hikarinagi_store.dart';

/// Account & token lifecycle controller for Hikarinagi OpenAPI v4.
///
/// Uses a monotonic [epoch] to drop stale async responses across sign-out or
/// account switches, and serializes token refreshes into a single flight.
class HikarinagiSession extends ChangeNotifier {
  HikarinagiSession({
    HikarinagiClient? client,
    HikarinagiOAuthClient? oauth,
    HikarinagiStore? store,
    DateTime Function()? clock,
  }) : client = client ?? HikarinagiClient(),
       oauth = oauth ?? HikarinagiOAuthClient(),
       _store = store ?? HikarinagiStore(),
       _clock = clock ?? DateTime.now {
    this.client.tokenProvider = _resolveAccessToken;
    this.client.onRefreshToken = (failedToken) =>
        refreshAccessToken(failedToken: failedToken);
    this.client.onAuthInvalid = _markExpired;
  }

  final HikarinagiClient client;
  final HikarinagiOAuthClient oauth;
  final HikarinagiStore _store;
  final DateTime Function() _clock;

  HikarinagiAccount? _account;
  HikarinagiPkceSession? _pendingPkce;
  Future<String?>? _refreshing;
  int _epoch = 0;
  bool _expired = false;
  bool _unavailable = false;
  bool _disposed = false;
  LocalizedStateError? _error;

  int get epoch => _epoch;
  HikarinagiAccount? get account => _account;
  CatalogUserDto? get viewer => _account?.user;
  bool get authenticated => _account != null && !_expired;
  bool get authorizationExpired => _expired;
  bool get storageUnavailable => _unavailable;
  HikarinagiAuthMode? get mode => _account?.mode;
  LocalizedStateError? get lastError => _error;
  HikarinagiPkceSession? get pendingPkce => _pendingPkce;

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  /// Restores credentials from encrypted storage without making network calls.
  Future<void> bootstrap() async {
    final startEpoch = _epoch;
    try {
      final restored = await _store.restore();
      if (_disposed || _epoch != startEpoch) return;
      _account = restored;
      _expired = false;
      _unavailable = false;
      _error = null;
      _notify();
    } on LocalizedStateError catch (e) {
      if (_disposed || _epoch != startEpoch) return;
      _unavailable = true;
      _error = e;
      _notify();
    }
  }

  /// Begins a PKCE `S256` authorization session and returns the browser URL.
  Uri startPkceAuthorization({
    required String clientId,
    String redirectUri = HikarinagiOAuthEndpoints.defaultRedirectUri,
  }) {
    final pkce = HikarinagiPkceSession.generate(
      clientId: clientId,
      redirectUri: redirectUri,
    );
    _pendingPkce = pkce;
    _error = null;
    _notify();
    return pkce.buildAuthorizationUri();
  }

  /// Completes PKCE authorization after validating `state` on [callbackUrl].
  Future<bool> completePkceAuthorization({
    required HikarinagiPkceSession pkce,
    required String callbackUrl,
    bool Function()? active,
  }) async {
    final startEpoch = _epoch;
    bool isStillActive() =>
        !_disposed && _epoch == startEpoch && active?.call() != false;

    final code = pkce.parseCallbackCode(callbackUrl);
    final tokens = await oauth.exchangeCode(session: pkce, code: code);
    if (!isStillActive()) return false;

    final nextAccount = HikarinagiAccount(
      mode: HikarinagiAuthMode.pkce,
      accessToken: tokens.accessToken,
      refreshToken: tokens.refreshToken,
      clientId: pkce.clientId,
      redirectUri: pkce.redirectUri.toString(),
      expiresAt: tokens.expiresAt,
      scopes: tokens.scopes.isNotEmpty ? tokens.scopes : pkce.scopes,
    );
    final saved = await _store.setAccount(nextAccount, active: isStillActive);
    if (!saved || !isStillActive()) return false;

    _account = nextAccount;
    _pendingPkce = null;
    _expired = false;
    _unavailable = false;
    _error = null;
    _epoch++;
    _notify();
    return true;
  }

  /// Saves a direct personal/bearer access token into encrypted storage.
  Future<bool> connectWithDirectToken(
    String rawToken, {
    bool Function()? active,
  }) async {
    final token = rawToken.trim();
    if (!validHikarinagiToken(token)) {
      throw LocalizedStateError(
        '令牌格式无效，请粘贴不含空格的 Hikarinagi 访问令牌',
        'Invalid token format. Paste a Hikarinagi access token with no spaces.',
      );
    }
    final startEpoch = _epoch;
    bool isStillActive() =>
        !_disposed && _epoch == startEpoch && active?.call() != false;

    final nextAccount = HikarinagiAccount(
      mode: HikarinagiAuthMode.directToken,
      accessToken: token,
      scopes: HikarinagiOAuthEndpoints.defaultScopes,
    );
    final saved = await _store.setAccount(nextAccount, active: isStillActive);
    if (!saved || !isStillActive()) return false;

    _account = nextAccount;
    _pendingPkce = null;
    _expired = false;
    _unavailable = false;
    _error = null;
    _epoch++;
    _notify();
    return true;
  }

  /// Updates cached viewer profile without rotating credentials.
  Future<void> cacheViewer(
    CatalogUserDto user, {
    required int expectedEpoch,
  }) async {
    if (_disposed || _epoch != expectedEpoch) return;
    final current = _account;
    if (current == null) return;
    final updated = current.copyWith(user: user);
    final saved = await _store.setAccount(
      updated,
      active: () => !_disposed && _epoch == expectedEpoch,
    );
    if (!saved || _disposed || _epoch != expectedEpoch) return;
    _account = updated;
    _notify();
  }

  /// Fetches `/v4/me` and caches the viewer profile if the session epoch matches.
  Future<CatalogUserDto?> refreshViewer() async {
    if (!authenticated || _disposed) return null;
    final startEpoch = _epoch;
    final user = await client.fetchMe();
    if (_disposed || _epoch != startEpoch) return null;
    await cacheViewer(user, expectedEpoch: startEpoch);
    return user;
  }

  /// Clears credentials locally and revokes the remote token best-effort.
  Future<void> disconnect() async {
    final old = _account;
    _epoch++;
    _account = null;
    _pendingPkce = null;
    _expired = false;
    _error = null;
    _notify();

    try {
      await _store.setAccount(null);
    } on LocalizedStateError catch (e) {
      _unavailable = true;
      _error = e;
      _notify();
    }

    if (old != null && old.mode == HikarinagiAuthMode.pkce) {
      final token = old.refreshToken ?? old.accessToken;
      final hint = old.refreshToken != null ? 'refresh_token' : 'access_token';
      try {
        await oauth.revokeToken(
          token: token,
          clientId: old.clientId,
          tokenTypeHint: hint,
        );
      } catch (_) {
        // Best-effort revocation; local disconnect already completed.
      }
    }
  }

  /// Single-flight rotating refresh. Always replaces the stored `refresh_token`
  /// when the OIDC server rotates it.
  Future<String?> refreshAccessToken({String? failedToken}) {
    final active = _refreshing;
    if (active != null) return active;

    final startEpoch = _epoch;
    final snapshot = _account;
    if (snapshot == null ||
        snapshot.mode != HikarinagiAuthMode.pkce ||
        snapshot.refreshToken == null ||
        snapshot.clientId == null) {
      return Future.value(null);
    }
    if (failedToken != null && snapshot.accessToken != failedToken) {
      // Another call already refreshed the token.
      return Future.value(snapshot.accessToken);
    }

    late final Future<String?> future;
    future = _performRefresh(snapshot, startEpoch).whenComplete(() {
      if (identical(_refreshing, future)) _refreshing = null;
    });
    _refreshing = future;
    return future;
  }

  Future<String?> _performRefresh(
    HikarinagiAccount snapshot,
    int startEpoch,
  ) async {
    try {
      final tokens = await oauth.refreshTokens(
        clientId: snapshot.clientId!,
        refreshToken: snapshot.refreshToken!,
      );
      if (_disposed || _epoch != startEpoch) return null;

      // Always overwrite the old refresh token when a rotated one is returned.
      final updated = snapshot.copyWith(
        accessToken: tokens.accessToken,
        refreshToken: tokens.refreshToken ?? snapshot.refreshToken,
        expiresAt: tokens.expiresAt,
        clearExpiresAt: tokens.expiresAt == null,
        scopes: tokens.scopes.isNotEmpty ? tokens.scopes : snapshot.scopes,
      );
      final saved = await _store.setAccount(
        updated,
        active: () => !_disposed && _epoch == startEpoch,
      );
      if (!saved || _disposed || _epoch != startEpoch) return null;
      _account = updated;
      _expired = false;
      _error = null;
      _notify();
      return updated.accessToken;
    } on HikarinagiOAuthError catch (e) {
      if (_disposed || _epoch != startEpoch) return null;
      if (e.isInvalidGrant) {
        _expired = true;
        _error = LocalizedStateError(
          'Hikarinagi 授权已失效，请重新连接',
          'Hikarinagi authorization expired. Please reconnect.',
        );
        _notify();
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  Future<String?> _resolveAccessToken() async {
    final current = _account;
    if (current == null || _expired) return null;
    if (current.mode == HikarinagiAuthMode.pkce &&
        current.isExpiredOrNearExpiry(now: _clock()) &&
        current.refreshToken != null) {
      return refreshAccessToken(failedToken: current.accessToken);
    }
    return current.accessToken;
  }

  void _markExpired() {
    if (_disposed || _account == null || _expired) return;
    _expired = true;
    _error = LocalizedStateError(
      'Hikarinagi 令牌无效或已撤销，请重新授权',
      'Hikarinagi token is invalid or revoked. Please reconnect.',
    );
    _notify();
  }

  @override
  void dispose() {
    _disposed = true;
    if (client.onAuthInvalid == _markExpired) {
      client.onAuthInvalid = null;
    }
    client.tokenProvider = null;
    client.onRefreshToken = null;
    client.dispose();
    oauth.dispose();
    super.dispose();
  }
}
