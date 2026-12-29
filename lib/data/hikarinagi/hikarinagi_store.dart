import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/data/hikarinagi/hikarinagi_models.dart';
import 'package:shiori/data/hikarinagi/hikarinagi_pkce.dart';
import 'package:shiori/l10n/localized_error.dart';

LocalizedStateError _unavailable() => LocalizedStateError(
  '无法访问安全存储。请先解锁设备，再重新连接 Hikarinagi。',
  'Unlock your device and reconnect to Hikarinagi to use secure storage.',
);

LocalizedStateError _cannotSave() => LocalizedStateError(
  '无法保存到本机，请检查可用空间后重试',
  'Could not save on this device. Check available space and retry.',
);

bool validHikarinagiToken(String token) {
  final trimmed = token.trim();
  if (trimmed.isEmpty || trimmed.length > 8192) return false;
  if (RegExp(r'\s').hasMatch(trimmed)) return false;
  for (var i = 0; i < trimmed.length; i++) {
    final code = trimmed.codeUnitAt(i);
    if (code < 0x21 || code == 0x7f) return false;
  }
  return true;
}

enum HikarinagiAuthMode { pkce, directToken }

/// Sealed Hikarinagi credential record stored through the platform credential
/// channel under a service envelope distinct from Bangumi and AniList.
@immutable
class HikarinagiAccount {
  const HikarinagiAccount({
    required this.mode,
    required this.accessToken,
    this.refreshToken,
    this.clientId,
    this.redirectUri,
    this.expiresAt,
    this.scopes = const [],
    this.user,
  });

  final HikarinagiAuthMode mode;
  final String accessToken;
  final String? refreshToken;
  final String? clientId;
  final String? redirectUri;
  final DateTime? expiresAt;
  final List<String> scopes;
  final CatalogUserDto? user;

  // Uses the platform byte-encryption channel with a distinct service envelope
  // and key names so ciphertexts cannot be swapped across trackers.
  static const _channel = MethodChannel(
    'io.shiori.nouveau.shiori/anilist_credentials',
  );
  static const _service = 'https://api.hikarinagi.org/v4/me';

  bool isExpiredOrNearExpiry({
    DateTime? now,
    Duration skew = const Duration(seconds: 60),
  }) {
    final exp = expiresAt;
    if (exp == null) return false;
    return !(now ?? DateTime.now()).toUtc().add(skew).isBefore(exp.toUtc());
  }

  HikarinagiAccount copyWith({
    HikarinagiAuthMode? mode,
    String? accessToken,
    String? refreshToken,
    bool clearRefreshToken = false,
    String? clientId,
    String? redirectUri,
    DateTime? expiresAt,
    bool clearExpiresAt = false,
    List<String>? scopes,
    CatalogUserDto? user,
    bool clearUser = false,
  }) => HikarinagiAccount(
    mode: mode ?? this.mode,
    accessToken: accessToken ?? this.accessToken,
    refreshToken: clearRefreshToken
        ? null
        : (refreshToken ?? this.refreshToken),
    clientId: clientId ?? this.clientId,
    redirectUri: redirectUri ?? this.redirectUri,
    expiresAt: clearExpiresAt ? null : (expiresAt ?? this.expiresAt),
    scopes: scopes ?? this.scopes,
    user: clearUser ? null : (user ?? this.user),
  );

  static Future<Uint8List> _protect(String method, Uint8List bytes) async {
    try {
      final result = await _channel.invokeMethod<Uint8List>(method, bytes);
      if (result != null && result.isNotEmpty) return result;
    } on PlatformException {
      throw _unavailable();
    } on MissingPluginException {
      throw _unavailable();
    }
    throw _unavailable();
  }

  Future<String> seal() async {
    final safeScopes = HikarinagiOAuthEndpoints.sanitizeScopes(scopes);
    final payload = utf8.encode(
      jsonEncode({
        'service': _service,
        'hikari_mode': mode.name,
        'hikari_access': accessToken,
        'hikari_refresh': refreshToken,
        'hikari_client': clientId,
        'hikari_redirect': redirectUri,
        'hikari_expires_ms': expiresAt?.toUtc().millisecondsSinceEpoch,
        'hikari_scopes': safeScopes,
        if (user != null) 'hikari_user': user!.toJson(),
      }),
    );
    final encoded = base64Encode(await _protect('protect', payload));
    // Verify decryption round-trip before overwriting working credentials.
    final verified = await restore(encoded);
    if (verified.accessToken != accessToken ||
        verified.refreshToken != refreshToken ||
        verified.mode != mode) {
      throw _unavailable();
    }
    return encoded;
  }

  static Future<HikarinagiAccount> restore(String value) async {
    try {
      final bytes = await _protect('unprotect', base64Decode(value));
      final raw = jsonDecode(utf8.decode(bytes));
      if (raw is! Map) throw _unavailable();
      final data = raw.map((k, v) => MapEntry('$k', v));
      if (data['service'] != _service) throw _unavailable();

      final modeName = data['hikari_mode'];
      final mode = switch (modeName) {
        'pkce' => HikarinagiAuthMode.pkce,
        'directToken' => HikarinagiAuthMode.directToken,
        _ => throw _unavailable(),
      };
      final accessToken = data['hikari_access'];
      if (accessToken is! String || !validHikarinagiToken(accessToken)) {
        throw _unavailable();
      }
      final refreshRaw = data['hikari_refresh'];
      final refreshToken = refreshRaw is String && refreshRaw.isNotEmpty
          ? (validHikarinagiToken(refreshRaw)
                ? refreshRaw
                : throw _unavailable())
          : null;
      final clientRaw = data['hikari_client'];
      final clientId = clientRaw is String && clientRaw.trim().isNotEmpty
          ? clientRaw.trim()
          : null;
      final redirectRaw = data['hikari_redirect'];
      final redirectUri = redirectRaw is String && redirectRaw.trim().isNotEmpty
          ? redirectRaw.trim()
          : null;
      final expiresMs = data['hikari_expires_ms'];
      final expiresAt = expiresMs is int && expiresMs > 0
          ? DateTime.fromMillisecondsSinceEpoch(expiresMs, isUtc: true)
          : null;
      final rawScopes = data['hikari_scopes'];
      final scopes = rawScopes is List
          ? HikarinagiOAuthEndpoints.sanitizeScopes(
              rawScopes.whereType<String>(),
            )
          : const <String>[];
      final userRaw = data['hikari_user'];
      final user = userRaw is Map ? CatalogUserDto.fromJson(userRaw) : null;
      return HikarinagiAccount(
        mode: mode,
        accessToken: accessToken,
        refreshToken: refreshToken,
        clientId: clientId,
        redirectUri: redirectUri,
        expiresAt: expiresAt,
        scopes: List.unmodifiable(scopes),
        user: user,
      );
    } catch (_) {
      throw _unavailable();
    }
  }

  @override
  String toString() =>
      'HikarinagiAccount(mode: ${mode.name}, hasRefresh: ${refreshToken != null}, user: ${user?.name})';
}

/// Encrypted credential persistence for Hikarinagi with atomic rollback when
/// a save races with sheet dismissal or account switch.
class HikarinagiStore {
  static const _accountKey = 'shiori_hikarinagi_v1_credential';

  Future<HikarinagiAccount?> restore() async {
    final raw = (await SharedPreferences.getInstance()).get(_accountKey);
    if (raw == null) return null;
    if (raw is! String) throw _unavailable();
    return HikarinagiAccount.restore(raw);
  }

  Future<bool> setAccount(
    HikarinagiAccount? account, {
    bool Function()? active,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final prior = prefs.get(_accountKey);
    final encoded = await account?.seal();
    if (active?.call() == false) return false;

    Future<void> write(String? value) async {
      final ok = value == null
          ? await prefs.remove(_accountKey)
          : await prefs.setString(_accountKey, value);
      if (!ok) throw _cannotSave();
    }

    await write(encoded);
    if (active?.call() == false) {
      // Navigation or account switch happened mid-save: restore prior envelope.
      await write(prior is String ? prior : null);
      return false;
    }
    return true;
  }
}
