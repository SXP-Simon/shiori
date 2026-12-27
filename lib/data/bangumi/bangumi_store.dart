import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/data/bangumi/bangumi_client.dart';
import 'package:shiori/l10n/localized_error.dart';

LocalizedStateError _unavailable() => LocalizedStateError(
  '无法访问安全存储。请先解锁设备，再重新连接 Bangumi。',
  'Unlock your device and reconnect to Bangumi to use secure storage.',
);
LocalizedStateError _cannotSave() => LocalizedStateError(
  '无法保存到本机，请检查可用空间后重试',
  'Could not save on this device. Check available space and retry.',
);

class BangumiAccount {
  const BangumiAccount(this.user, this.token);
  final BangumiUser user;
  final String token;

  // This channel encrypts/decrypts byte arrays on each supported platform.
  // Use a distinct envelope and field names, so neither tracker can accept
  // the other's ciphertext, even after preferences are copied or restored.
  static const _channel = MethodChannel(
    'io.shiori.nouveau.shiori/anilist_credentials',
  );
  static const _service = 'https://api.bgm.tv/v0/me';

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
    final payload = utf8.encode(
      jsonEncode({
        'service': _service,
        'profile': user.toJson(),
        'personal': token,
      }),
    );
    final encoded = base64Encode(await _protect('protect', payload));
    // Never replace working credentials if a new key cannot unlock them.
    final verified = await restore(encoded);
    if (verified.user.id != user.id || verified.token != token) {
      throw _unavailable();
    }
    return encoded;
  }

  static Future<BangumiAccount> restore(String value) async {
    try {
      final bytes = await _protect('unprotect', base64Decode(value));
      final data = jsonDecode(utf8.decode(bytes)) as BangumiJson;
      final user = BangumiUser.fromJson(data['profile'] as BangumiJson);
      final token = data['personal'] as String;
      if (data['service'] != _service ||
          user.id <= 0 ||
          user.username.isEmpty ||
          !validBangumiToken(token)) {
        throw _unavailable();
      }
      return BangumiAccount(user, token);
    } catch (_) {
      throw _unavailable();
    }
  }
}

/// Each user's compact offline shelf and its outbox share one preference.
/// A crash between a local edit and a later sync cannot orphan the edit.
class BangumiStore {
  static const _key = 'shiori_bangumi_v1';
  static const _account = '${_key}_credential';
  static const _automatic = '${_key}_automatic';

  Future<BangumiAccount?> restore() async {
    final raw = (await SharedPreferences.getInstance()).get(_account);
    if (raw == null) return null;
    if (raw is! String) throw _unavailable();
    return BangumiAccount.restore(raw);
  }

  Future<bool> setAccount(
    BangumiAccount? account, {
    bool Function()? active,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final prior = prefs.get(_account);
    final encoded = await account?.seal();
    if (active?.call() == false) return false;
    Future<void> write(String? value) async {
      final ok = value == null
          ? await prefs.remove(_account)
          : await prefs.setString(_account, value);
      if (!ok) throw _cannotSave();
    }

    await write(encoded);
    if (active?.call() == false) {
      // Navigation can dismiss the login sheet during platform I/O.
      // Restore the previous envelope while the account lock is still held.
      await write(prior is String ? prior : null);
      return false;
    }
    return true;
  }

  Future<bool> automatic() async =>
      (await SharedPreferences.getInstance()).get(_automatic) != false;

  Future<void> setAutomatic(bool value) async {
    if (!await (await SharedPreferences.getInstance()).setBool(
      _automatic,
      value,
    )) {
      throw _cannotSave();
    }
  }

  String _shelf(int? accountId) => '${_key}_shelf_${accountId ?? 'guest'}';

  Future<BangumiJson?> read(int? accountId) async {
    final raw = (await SharedPreferences.getInstance()).get(_shelf(accountId));
    if (raw == null) return null;
    final data = jsonDecode(raw as String) as BangumiJson;
    if (data['owner'] != accountId || !data.containsKey('owner')) {
      throw _unavailable();
    }
    return data;
  }

  Future<void> save(int? accountId, BangumiJson data) async {
    final prefs = await SharedPreferences.getInstance();
    final key = _shelf(accountId);
    final value = jsonEncode({...data, 'owner': accountId});
    if (!await prefs.setString(key, value)) throw _cannotSave();
  }

  String _indexKey(int id) => '${_key}_index_${id}_';

  Future<bool> unconfirmed(int id, String operation) async =>
      (await SharedPreferences.getInstance()).get(
        '${_indexKey(id)}$operation',
      ) ==
      true;

  Future<void> markIndex(int id, String operation, bool pending) async {
    final prefs = await SharedPreferences.getInstance();
    final key = '${_indexKey(id)}$operation';
    final ok = pending
        ? await prefs.setBool(key, true)
        : await prefs.remove(key);
    if (!ok) throw _cannotSave();
  }

  Future<void> clear(int accountId) async {
    final prefs = await SharedPreferences.getInstance();
    final prefix = _indexKey(accountId);
    for (final key in prefs.getKeys().where((k) => k.startsWith(prefix))) {
      if (!await prefs.remove(key)) throw _cannotSave();
    }
    if (!await (await SharedPreferences.getInstance()).remove(
      _shelf(accountId),
    )) {
      throw _cannotSave();
    }
  }
}
