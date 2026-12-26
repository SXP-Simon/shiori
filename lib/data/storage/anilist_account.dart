import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/l10n/localized_error.dart';

/// The public profile and the protected credential move together in one
/// preference. Bind the credential to the numeric viewer, never to a name.
class AniListAccount {
  const AniListAccount.reader(this.user) : token = '', _protected = null;
  const AniListAccount._(this.user, this.token, this._protected);

  static const _channel = MethodChannel(
    'io.shiori.nouveau.shiori/anilist_credentials',
  );
  static LocalizedStateError _storageError() => LocalizedStateError(
    '无法使用系统凭据存储，请解锁设备后重试',
    'Unlock your device and try again to access saved credentials.',
  );
  final AniListUser? user;
  final String token;
  final String? _protected;

  static Future<Uint8List> _platform(String method, Uint8List input) async {
    try {
      final result = await _channel.invokeMethod<Uint8List>(method, input);
      if (result != null && result.isNotEmpty) return result;
    } on PlatformException {
      throw _storageError();
    } on MissingPluginException {
      throw _storageError();
    }
    throw _storageError();
  }

  static Future<AniListAccount> authorized(
    AniListUser viewer,
    String token,
  ) async {
    if (viewer.id <= 0 || !isAniListAccessToken(token)) {
      throw LocalizedStateError(
        '授权信息不完整，请重新连接 AniList',
        'Authorization is incomplete. Reconnect to AniList.',
      );
    }
    final data = utf8.encode(jsonEncode({'viewer': viewer.id, 'token': token}));
    final protected = await _platform('protect', data);
    return AniListAccount._(viewer, token, base64Encode(protected));
  }

  String encode() => jsonEncode({
    if (user != null) 'profile': user!.toJson(),
    if (_protected != null) 'protected': _protected,
  });

  static Future<AniListAccount> restore(String encoded) async {
    final record = jsonDecode(encoded) as Map<String, dynamic>;
    final profile = record['profile'];
    final viewer = profile == null
        ? null
        : AniListUser.fromJson(profile as Map<String, dynamic>);
    final protected = record['protected'] as String?;
    if (protected == null) return AniListAccount.reader(viewer);
    final raw = await _platform('unprotect', base64Decode(protected));
    final decoded = jsonDecode(utf8.decode(raw)) as Map<String, dynamic>;
    final token = decoded['token'] as String;
    if (viewer == null ||
        viewer.id <= 0 ||
        decoded['viewer'] != viewer.id ||
        !isAniListAccessToken(token)) {
      throw LocalizedStateError(
        '本机授权与账号不匹配，请重新连接 AniList',
        'Saved credentials do not match the account. Reconnect to AniList.',
      );
    }
    return AniListAccount._(viewer, token, protected);
  }

  AniListAccount withProfile(AniListUser profile) {
    if (profile.id != user?.id) {
      throw LocalizedStateError(
        '账号已变更，请重新连接 AniList',
        'Your account changed. Reconnect to AniList.',
      );
    }
    return AniListAccount._(profile, token, _protected);
  }
}
