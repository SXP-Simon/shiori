import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/data/reading/komga_client.dart';
import 'package:shiori/l10n/localized_error.dart';

/// A locally recorded last-opened book for one `(serverOrigin, seriesId)` pair.
class KomgaReadingRecord {
  const KomgaReadingRecord({
    required this.origin,
    required this.seriesId,
    required this.bookId,
    this.bookLabel = '',
    required this.openedAtMs,
  });

  final String origin;
  final String seriesId;
  final String bookId;
  final String bookLabel;
  final int openedAtMs;

  Map<String, Object?> toJson() => {
    'origin': origin,
    'seriesId': seriesId,
    'bookId': bookId,
    if (bookLabel.isNotEmpty) 'bookLabel': bookLabel,
    'openedAtMs': openedAtMs,
  };

  static KomgaReadingRecord? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final originRaw = raw['origin'];
    final seriesId = raw['seriesId'];
    final bookId = raw['bookId'];
    final openedAtMs = raw['openedAtMs'];
    if (originRaw is! String ||
        seriesId is! String ||
        bookId is! String ||
        openedAtMs is! int) {
      return null;
    }
    final parsed = KomgaOrigin.validate(originRaw).origin;
    if (parsed == null || !validKomgaId(seriesId) || !validKomgaId(bookId)) {
      return null;
    }
    final labelRaw = raw['bookLabel'];
    final label = labelRaw is String ? labelRaw.trim() : '';
    return KomgaReadingRecord(
      origin: parsed.value,
      seriesId: seriesId,
      bookId: bookId,
      bookLabel: label.length > 160 ? label.substring(0, 160) : label,
      openedAtMs: openedAtMs,
    );
  }
}

/// Encrypted credential metadata and per-origin reading history backed by
/// [SharedPreferences] and Shiori's platform credential protection channel.
class KomgaStore {
  KomgaStore({this.maxHistoryEntries = 32, this.maxSavedServers = 16});

  static const _activeOriginKey = 'reading.komga.active_origin.v1';
  static const _credentialsKey = 'reading.komga.credentials.v1';
  static const _historyKey = 'reading.komga.history.v1';
  static const _serviceEnvelope = 'shiori.komga.v1';
  static const _credentialChannel = MethodChannel(
    'io.shiori.nouveau.shiori/anilist_credentials',
  );

  final int maxHistoryEntries;
  final int maxSavedServers;

  static LocalizedStateError _secureStorageUnavailable() => LocalizedStateError(
    '无法访问安全存储。请先解锁设备，再重新连接 Komga。',
    'Unlock your device and reconnect to Komga to use secure storage.',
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

  Future<String> _sealCredential(KomgaOrigin origin, String apiKey) async {
    final trimmed = apiKey.trim();
    if (!validKomgaApiKey(trimmed)) {
      throw const KomgaException(KomgaErrorKind.invalidInput);
    }
    final payload = utf8.encode(
      jsonEncode({
        'service': _serviceEnvelope,
        'origin': origin.value,
        'apiKey': trimmed,
      }),
    );
    final sealed = base64Encode(await _protect('protect', payload));
    // Verify round-trip before overwriting a working key.
    final verified = await _unsealCredential(origin, sealed);
    if (verified != trimmed) throw _secureStorageUnavailable();
    return sealed;
  }

  Future<String> _unsealCredential(KomgaOrigin origin, String encoded) async {
    try {
      final bytes = await _protect('unprotect', base64Decode(encoded));
      final decoded = jsonDecode(utf8.decode(bytes));
      if (decoded is! Map) throw _secureStorageUnavailable();
      final service = decoded['service'];
      final savedOrigin = decoded['origin'];
      final apiKey = decoded['apiKey'];
      if (service != _serviceEnvelope ||
          savedOrigin != origin.value ||
          apiKey is! String ||
          !validKomgaApiKey(apiKey)) {
        throw _secureStorageUnavailable();
      }
      return apiKey.trim();
    } catch (_) {
      throw _secureStorageUnavailable();
    }
  }

  Future<Map<String, String>> _readCredentialMap(
    SharedPreferences prefs,
  ) async {
    final raw = prefs.getString(_credentialsKey);
    if (raw == null || raw.isEmpty) return {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return {};
      final result = <String, String>{};
      for (final entry in decoded.entries) {
        final key = entry.key;
        final value = entry.value;
        if (key is String && value is String && value.isNotEmpty) {
          final parsed = KomgaOrigin.validate(key).origin;
          if (parsed != null) {
            result[parsed.value] = value;
          }
        }
      }
      return result;
    } on FormatException {
      return {};
    }
  }

  /// Returns all normalized server origins that have a saved credential.
  Future<List<KomgaOrigin>> loadSavedOrigins() async {
    final prefs = await SharedPreferences.getInstance();
    final map = await _readCredentialMap(prefs);
    return List.unmodifiable([
      for (final key in map.keys) ?KomgaOrigin.validate(key).origin,
    ]);
  }

  /// Returns the last selected Komga server origin, if still saved.
  Future<KomgaOrigin?> loadActiveOrigin() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_activeOriginKey);
    if (raw == null || raw.isEmpty) return null;
    final parsed = KomgaOrigin.validate(raw).origin;
    if (parsed == null) return null;
    final map = await _readCredentialMap(prefs);
    return map.containsKey(parsed.value) ? parsed : null;
  }

  /// Selects an already-saved origin as active without touching credentials.
  Future<void> setActiveOrigin(KomgaOrigin origin) async {
    final prefs = await SharedPreferences.getInstance();
    final ok = await prefs.setString(_activeOriginKey, origin.value);
    if (!ok) throw _cannotSave();
  }

  /// Encrypts and persists [apiKey] strictly isolated under [origin].
  Future<void> saveCredential(KomgaOrigin origin, String apiKey) async {
    final sealed = await _sealCredential(origin, apiKey);
    final prefs = await SharedPreferences.getInstance();
    final map = await _readCredentialMap(prefs);
    map.remove(origin.value);
    map[origin.value] = sealed;
    while (map.length > maxSavedServers) {
      map.remove(map.keys.first);
    }
    final savedMap = await prefs.setString(_credentialsKey, jsonEncode(map));
    final savedActive = await prefs.setString(_activeOriginKey, origin.value);
    if (!savedMap || !savedActive) throw _cannotSave();
  }

  /// Restores the API key bound to [origin], or null when none is saved.
  Future<String?> loadCredential(KomgaOrigin origin) async {
    final prefs = await SharedPreferences.getInstance();
    final map = await _readCredentialMap(prefs);
    final sealed = map[origin.value];
    if (sealed == null) return null;
    return _unsealCredential(origin, sealed);
  }

  /// Removes credentials for [origin] only (never affecting other origins).
  /// When [includeHistory] is true, removes that origin's resume records too.
  Future<void> clearServer(
    KomgaOrigin origin, {
    bool includeHistory = true,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final map = await _readCredentialMap(prefs);
    map.remove(origin.value);
    final okMap = map.isEmpty
        ? await prefs.remove(_credentialsKey)
        : await prefs.setString(_credentialsKey, jsonEncode(map));
    if (!okMap) throw _cannotSave();

    final active = prefs.getString(_activeOriginKey);
    if (active == origin.value) {
      final next = map.keys.isEmpty ? null : map.keys.last;
      final okActive = next == null
          ? await prefs.remove(_activeOriginKey)
          : await prefs.setString(_activeOriginKey, next);
      if (!okActive) throw _cannotSave();
    }

    if (includeHistory) {
      await clearHistory(origin: origin);
    }
  }

  /// Records the last-opened Komga book for `(origin, seriesId)`.
  Future<void> recordLastOpened({
    required KomgaOrigin origin,
    required String seriesId,
    required String bookId,
    String bookLabel = '',
    DateTime? now,
  }) async {
    if (!validKomgaId(seriesId) || !validKomgaId(bookId)) {
      throw const KomgaException(KomgaErrorKind.invalidInput);
    }
    final prefs = await SharedPreferences.getInstance();
    final entries = _readHistoryList(prefs);
    entries.removeWhere(
      (item) => item.origin == origin.value && item.seriesId == seriesId,
    );
    final trimmedLabel = bookLabel.trim();
    entries.insert(
      0,
      KomgaReadingRecord(
        origin: origin.value,
        seriesId: seriesId,
        bookId: bookId,
        bookLabel: trimmedLabel.length > 160
            ? trimmedLabel.substring(0, 160)
            : trimmedLabel,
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

  /// Returns saved reading records, optionally filtered to [origin].
  Future<List<KomgaReadingRecord>> loadHistory({KomgaOrigin? origin}) async {
    final prefs = await SharedPreferences.getInstance();
    final entries = _readHistoryList(prefs);
    if (origin == null) return List.unmodifiable(entries);
    return List.unmodifiable([
      for (final item in entries)
        if (item.origin == origin.value) item,
    ]);
  }

  /// Returns the last-opened book ID for `(origin, seriesId)`, if any.
  Future<String?> lastOpenedBookId(KomgaOrigin origin, String seriesId) async {
    if (!validKomgaId(seriesId)) return null;
    final history = await loadHistory(origin: origin);
    for (final entry in history) {
      if (entry.seriesId == seriesId) return entry.bookId;
    }
    return null;
  }

  /// Clears saved reading history for [origin], or for all origins when null.
  /// If [seriesId] is also provided alongside [origin], clears only that series.
  Future<void> clearHistory({KomgaOrigin? origin, String? seriesId}) async {
    final prefs = await SharedPreferences.getInstance();
    if (origin == null) {
      final ok = await prefs.remove(_historyKey);
      if (!ok) throw _cannotSave();
      return;
    }
    final entries = _readHistoryList(prefs);
    entries.removeWhere(
      (item) =>
          item.origin == origin.value &&
          (seriesId == null || item.seriesId == seriesId),
    );
    final ok = entries.isEmpty
        ? await prefs.remove(_historyKey)
        : await prefs.setString(
            _historyKey,
            jsonEncode([for (final item in entries) item.toJson()]),
          );
    if (!ok) throw _cannotSave();
  }

  List<KomgaReadingRecord> _readHistoryList(SharedPreferences prefs) {
    final raw = prefs.getString(_historyKey);
    if (raw == null || raw.isEmpty) return [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return [];
      final seen = <String>{};
      final result = <KomgaReadingRecord>[];
      for (final item in decoded) {
        final record = KomgaReadingRecord.fromJson(item);
        if (record == null) continue;
        final pairKey = '${record.origin}\u0000${record.seriesId}';
        if (seen.add(pairKey)) {
          result.add(record);
        }
      }
      return result;
    } on FormatException {
      return [];
    }
  }
}
