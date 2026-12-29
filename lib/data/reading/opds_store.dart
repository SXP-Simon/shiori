import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/data/reading/opds_client.dart';
import 'package:shiori/l10n/localized_error.dart';

/// Common self-hosted and public OPDS server presets.
enum OpdsServerPreset {
  general,
  kavita,
  calibreWeb,
  suwayomi,
  komga,
  lanraragi,
  publicCatalog,
}

/// Non-secret metadata for a saved OPDS catalog server.
class OpdsServerProfile {
  const OpdsServerProfile({
    required this.url,
    required this.originKey,
    this.name = '',
    this.allowLanHttp = false,
    this.authKind = OpdsAuthKind.none,
    this.preset = OpdsServerPreset.general,
  });

  final String url;
  final String originKey;
  final String name;
  final bool allowLanHttp;
  final OpdsAuthKind authKind;
  final OpdsServerPreset preset;

  String get displayName => name.isNotEmpty ? name : url;

  OpdsEndpoint? get endpoint =>
      OpdsEndpoint.validate(url, allowLanHttp: allowLanHttp).endpoint;

  Map<String, Object?> toJson() => {
    'url': url,
    'originKey': originKey,
    if (name.isNotEmpty) 'name': name,
    'allowLanHttp': allowLanHttp,
    'authKind': authKind.name,
    'preset': preset.name,
  };

  static OpdsServerProfile? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final urlRaw = raw['url'];
    if (urlRaw is! String) return null;
    final allowLan = raw['allowLanHttp'] == true;
    final endpoint = OpdsEndpoint.validate(
      urlRaw,
      allowLanHttp: allowLan,
    ).endpoint;
    if (endpoint == null) return null;
    final nameRaw = raw['name'];
    final name = nameRaw is String ? nameRaw.trim() : '';
    final authRaw = raw['authKind'];
    final authKind = OpdsAuthKind.values.firstWhere(
      (value) => value.name == authRaw,
      orElse: () => OpdsAuthKind.none,
    );
    final presetRaw = raw['preset'];
    final preset = OpdsServerPreset.values.firstWhere(
      (value) => value.name == presetRaw,
      orElse: () => OpdsServerPreset.general,
    );
    return OpdsServerProfile(
      url: endpoint.value,
      originKey: endpoint.originKey,
      name: name.length > 80 ? name.substring(0, 80) : name,
      allowLanHttp: allowLan && endpoint.isLocalHttp,
      authKind: authKind,
      preset: preset,
    );
  }
}

/// Locally recorded recently opened publication from an OPDS server.
class OpdsHistoryRecord {
  const OpdsHistoryRecord({
    required this.serverUrl,
    required this.entryId,
    required this.title,
    required this.acquisitionUrl,
    required this.mediaKind,
    required this.openedAtMs,
    this.seriesName = '',
    this.seriesIndex,
  });

  final String serverUrl;
  final String entryId;
  final String title;
  final String acquisitionUrl;
  final OpdsMediaKind mediaKind;
  final int openedAtMs;
  final String seriesName;
  final double? seriesIndex;

  Map<String, Object?> toJson() => {
    'serverUrl': serverUrl,
    'entryId': entryId,
    'title': title,
    'acquisitionUrl': acquisitionUrl,
    'mediaKind': mediaKind.name,
    'openedAtMs': openedAtMs,
    if (seriesName.isNotEmpty) 'seriesName': seriesName,
    if (seriesIndex != null) 'seriesIndex': seriesIndex,
  };

  static OpdsHistoryRecord? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final serverUrl = raw['serverUrl'];
    final entryId = raw['entryId'];
    final title = raw['title'];
    final acquisitionUrl = raw['acquisitionUrl'];
    final openedAtMs = raw['openedAtMs'];
    if (serverUrl is! String ||
        entryId is! String ||
        title is! String ||
        acquisitionUrl is! String ||
        openedAtMs is! int) {
      return null;
    }
    if (entryId.trim().isEmpty || title.trim().isEmpty) return null;
    final kindRaw = raw['mediaKind'];
    final mediaKind = OpdsMediaKind.values.firstWhere(
      (value) => value.name == kindRaw,
      orElse: () => OpdsMediaKind.other,
    );
    final seriesRaw = raw['seriesName'];
    final seriesName = seriesRaw is String ? seriesRaw.trim() : '';
    final idxRaw = raw['seriesIndex'];
    final seriesIndex = idxRaw is num && idxRaw.isFinite
        ? idxRaw.toDouble()
        : null;
    return OpdsHistoryRecord(
      serverUrl: serverUrl,
      entryId: entryId.length > 320 ? entryId.substring(0, 320) : entryId,
      title: title.length > 240 ? title.substring(0, 240) : title,
      acquisitionUrl: acquisitionUrl,
      mediaKind: mediaKind,
      openedAtMs: openedAtMs,
      seriesName: seriesName.length > 180
          ? seriesName.substring(0, 180)
          : seriesName,
      seriesIndex: seriesIndex,
    );
  }
}

/// Encrypted OPDS credential store (envelope `shiori.opds.v1`) and recent
/// history store backed by [SharedPreferences] and the platform credential channel.
class OpdsStore {
  OpdsStore({this.maxSavedServers = 16, this.maxHistoryEntries = 32});

  static const _activeServerKey = 'reading.opds.active_server.v1';
  static const _serversKey = 'reading.opds.servers.v1';
  static const _credentialsKey = 'reading.opds.credentials.v1';
  static const _historyKey = 'reading.opds.history.v1';
  static const _serviceEnvelope = 'shiori.opds.v1';
  static const _credentialChannel = MethodChannel(
    'io.shiori.nouveau.shiori/anilist_credentials',
  );

  final int maxSavedServers;
  final int maxHistoryEntries;

  static LocalizedStateError _secureStorageUnavailable() => LocalizedStateError(
    '无法访问安全存储。请先解锁设备，再重新连接 OPDS 书库。',
    'Unlock your device and reconnect to your OPDS catalog to use secure storage.',
  );

  static LocalizedStateError _cannotSave() => LocalizedStateError(
    '无法保存到本机，请检查可用空间后重试。',
    'Could not save on this device. Check available space and retry.',
  );

  static Future<Uint8List> _protect(String method, Uint8List bytes) async {
    try {
      final result = await _credentialChannel.invokeMethod<Uint8List>(
        method,
        bytes,
      );
      if (result != null && result.isNotEmpty) return result;
    } on PlatformException {
      throw _secureStorageUnavailable();
    } on MissingPluginException {
      throw _secureStorageUnavailable();
    }
    throw _secureStorageUnavailable();
  }

  Future<String> _sealAuth(OpdsServerProfile profile, OpdsAuth auth) async {
    if (!auth.isValid || !auth.hasHeader) {
      throw const OpdsException(OpdsErrorKind.invalidInput);
    }
    final payload = utf8.encode(
      jsonEncode({
        'service': _serviceEnvelope,
        'originKey': profile.originKey,
        'serverUrl': profile.url,
        'kind': auth.kind.name,
        if (auth.kind == OpdsAuthKind.basic) 'username': auth.username.trim(),
        'secret': auth.secret,
      }),
    );
    final sealed = base64Encode(await _protect('protect', payload));
    final verified = await _unsealAuth(profile, sealed);
    if (verified.kind != auth.kind ||
        verified.username !=
            (auth.kind == OpdsAuthKind.basic ? auth.username.trim() : '') ||
        verified.secret != auth.secret) {
      throw _secureStorageUnavailable();
    }
    return sealed;
  }

  Future<OpdsAuth> _unsealAuth(
    OpdsServerProfile profile,
    String encoded,
  ) async {
    try {
      final bytes = await _protect('unprotect', base64Decode(encoded));
      final decoded = jsonDecode(utf8.decode(bytes));
      if (decoded is! Map) throw _secureStorageUnavailable();
      if (decoded['service'] != _serviceEnvelope ||
          decoded['originKey'] != profile.originKey ||
          decoded['serverUrl'] != profile.url) {
        throw _secureStorageUnavailable();
      }
      final kindRaw = decoded['kind'];
      final secret = decoded['secret'];
      if (secret is! String) throw _secureStorageUnavailable();
      final auth = switch (kindRaw) {
        'basic' => OpdsAuth.basic(
          username: decoded['username'] is String
              ? decoded['username'] as String
              : '',
          password: secret,
        ),
        'bearer' => OpdsAuth.bearer(secret),
        _ => throw _secureStorageUnavailable(),
      };
      if (!auth.isValid) throw _secureStorageUnavailable();
      return auth;
    } catch (_) {
      throw _secureStorageUnavailable();
    }
  }

  List<OpdsServerProfile> _readServerList(SharedPreferences prefs) {
    final raw = prefs.getString(_serversKey);
    if (raw == null || raw.isEmpty) return [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return [];
      final seen = <String>{};
      final result = <OpdsServerProfile>[];
      for (final item in decoded) {
        final profile = OpdsServerProfile.fromJson(item);
        if (profile == null) continue;
        if (seen.add(profile.url)) result.add(profile);
      }
      return result;
    } on FormatException {
      return [];
    }
  }

  Map<String, String> _readCredentialMap(SharedPreferences prefs) {
    final raw = prefs.getString(_credentialsKey);
    if (raw == null || raw.isEmpty) return {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return {};
      return {
        for (final entry in decoded.entries)
          if (entry.key is String &&
              entry.value is String &&
              (entry.value as String).isNotEmpty)
            entry.key as String: entry.value as String,
      };
    } on FormatException {
      return {};
    }
  }

  /// Returns all saved OPDS servers (up to [maxSavedServers]).
  Future<List<OpdsServerProfile>> loadServers() async {
    final prefs = await SharedPreferences.getInstance();
    return List.unmodifiable(_readServerList(prefs));
  }

  /// Returns the currently active saved server, or null if none is selected.
  Future<OpdsServerProfile?> loadActiveServer() async {
    final prefs = await SharedPreferences.getInstance();
    final activeUrl = prefs.getString(_activeServerKey);
    if (activeUrl == null || activeUrl.isEmpty) return null;
    return _readServerList(
      prefs,
    ).where((item) => item.url == activeUrl).firstOrNull;
  }

  /// Selects an already-saved server as active without modifying credentials.
  Future<void> setActiveServer(OpdsServerProfile profile) async {
    final prefs = await SharedPreferences.getInstance();
    final ok = await prefs.setString(_activeServerKey, profile.url);
    if (!ok) throw _cannotSave();
  }

  /// Saves server metadata and encrypts [auth] when Basic or Bearer is used.
  Future<void> saveServer(OpdsServerProfile profile, OpdsAuth auth) async {
    if (!auth.isValid) {
      throw const OpdsException(OpdsErrorKind.invalidInput);
    }
    String? sealed;
    if (auth.hasHeader) {
      sealed = await _sealAuth(profile, auth);
    }
    final prefs = await SharedPreferences.getInstance();
    final servers = _readServerList(prefs);
    final creds = _readCredentialMap(prefs);

    servers.removeWhere((item) => item.url == profile.url);
    servers.add(profile);
    while (servers.length > maxSavedServers) {
      final evicted = servers.removeAt(0);
      creds.remove(evicted.url);
    }

    if (sealed != null) {
      creds[profile.url] = sealed;
    } else {
      creds.remove(profile.url);
    }

    final okServers = await prefs.setString(
      _serversKey,
      jsonEncode([for (final s in servers) s.toJson()]),
    );
    final okCreds = creds.isEmpty
        ? await prefs.remove(_credentialsKey)
        : await prefs.setString(_credentialsKey, jsonEncode(creds));
    final okActive = await prefs.setString(_activeServerKey, profile.url);
    if (!okServers || !okCreds || !okActive) throw _cannotSave();
  }

  /// Restores decrypted credentials bound to [profile], or [OpdsAuth.none].
  Future<OpdsAuth> loadAuth(OpdsServerProfile profile) async {
    if (profile.authKind == OpdsAuthKind.none) {
      return const OpdsAuth.none();
    }
    final prefs = await SharedPreferences.getInstance();
    final sealed = _readCredentialMap(prefs)[profile.url];
    if (sealed == null) return const OpdsAuth.none();
    return _unsealAuth(profile, sealed);
  }

  /// Deletes [serverUrl] and its credential, optionally clearing its history.
  Future<void> removeServer(
    String serverUrl, {
    bool includeHistory = true,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final servers = _readServerList(prefs)
      ..removeWhere((item) => item.url == serverUrl);
    final creds = _readCredentialMap(prefs)..remove(serverUrl);

    final okServers = servers.isEmpty
        ? await prefs.remove(_serversKey)
        : await prefs.setString(
            _serversKey,
            jsonEncode([for (final s in servers) s.toJson()]),
          );
    final okCreds = creds.isEmpty
        ? await prefs.remove(_credentialsKey)
        : await prefs.setString(_credentialsKey, jsonEncode(creds));
    if (!okServers || !okCreds) throw _cannotSave();

    final active = prefs.getString(_activeServerKey);
    if (active == serverUrl) {
      final next = servers.isEmpty ? null : servers.last.url;
      final okActive = next == null
          ? await prefs.remove(_activeServerKey)
          : await prefs.setString(_activeServerKey, next);
      if (!okActive) throw _cannotSave();
    }
    if (includeHistory) {
      await clearHistory(serverUrl: serverUrl);
    }
  }

  /// Records a recently opened publication (deduplicated by `(serverUrl, entryId)`).
  Future<void> recordOpened({
    required String serverUrl,
    required OpdsEntry entry,
    required OpdsAcquisition acquisition,
    DateTime? now,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final entries = _readHistoryList(prefs);
    entries.removeWhere(
      (item) => item.serverUrl == serverUrl && item.entryId == entry.id,
    );
    entries.insert(
      0,
      OpdsHistoryRecord(
        serverUrl: serverUrl,
        entryId: entry.id,
        title: entry.title,
        acquisitionUrl: acquisition.href,
        mediaKind: acquisition.kind,
        seriesName: entry.seriesName,
        seriesIndex: entry.seriesIndex,
        openedAtMs: (now ?? DateTime.now()).millisecondsSinceEpoch,
      ),
    );
    if (entries.length > maxHistoryEntries) {
      entries.removeRange(maxHistoryEntries, entries.length);
    }
    final ok = await prefs.setString(
      _historyKey,
      jsonEncode([for (final item in entries) item.toJson()]),
    );
    if (!ok) throw _cannotSave();
  }

  /// Returns saved recent records, optionally filtered by [serverUrl].
  Future<List<OpdsHistoryRecord>> loadHistory({String? serverUrl}) async {
    final prefs = await SharedPreferences.getInstance();
    final entries = _readHistoryList(prefs);
    if (serverUrl == null) return List.unmodifiable(entries);
    return List.unmodifiable([
      for (final item in entries)
        if (item.serverUrl == serverUrl) item,
    ]);
  }

  /// Clears saved reading history for [serverUrl], or all servers when null.
  Future<void> clearHistory({String? serverUrl}) async {
    final prefs = await SharedPreferences.getInstance();
    if (serverUrl == null) {
      final ok = await prefs.remove(_historyKey);
      if (!ok) throw _cannotSave();
      return;
    }
    final entries = _readHistoryList(prefs)
      ..removeWhere((item) => item.serverUrl == serverUrl);
    final ok = entries.isEmpty
        ? await prefs.remove(_historyKey)
        : await prefs.setString(
            _historyKey,
            jsonEncode([for (final item in entries) item.toJson()]),
          );
    if (!ok) throw _cannotSave();
  }

  List<OpdsHistoryRecord> _readHistoryList(SharedPreferences prefs) {
    final raw = prefs.getString(_historyKey);
    if (raw == null || raw.isEmpty) return [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return [];
      final seen = <String>{};
      final result = <OpdsHistoryRecord>[];
      for (final item in decoded) {
        final record = OpdsHistoryRecord.fromJson(item);
        if (record == null) continue;
        final key = '${record.serverUrl}\u0000${record.entryId}';
        if (seen.add(key)) result.add(record);
      }
      return result;
    } on FormatException {
      return [];
    }
  }
}
