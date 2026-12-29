import 'dart:async';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/data/reading/narou_client.dart';

enum NarouRecordResult { ignored, saved, failed }

/// Stores up to 32 last-opened `(ncode, episode)` pairs locally on this device.
/// An external launch is a navigation hint, never verified reading progress.
class NarouHistory {
  NarouHistory({Future<SharedPreferences> Function()? preferences})
    : _preferences = preferences ?? SharedPreferences.getInstance;

  static final instance = NarouHistory();
  static const _key = 'shiori_narou_opened_v1';
  static const _limit = 32;

  final Future<SharedPreferences> Function() _preferences;
  final _pending = <String, ({int episode, Object token})>{};
  Map<String, int>? _confirmed;
  Future<void>? _tail;

  Future<T> _ordered<T>(Future<T> Function() task) async {
    final previous = _tail;
    final done = Completer<void>();
    _tail = done.future;
    try {
      if (previous != null) await previous;
      return await task();
    } finally {
      if (_tail == done.future) _tail = null;
      done.complete();
    }
  }

  /// Returns the saved episode for [rawNcode] (`0` for short-story root page,
  /// `>= 1` for serialized episode), or `null` if absent/invalid.
  Future<int?> lastFor(String rawNcode, {int? maxEpisodes}) {
    final ncode = NarouClient.normalizeNcode(rawNcode);
    if (ncode == null) return Future.value(null);
    return _ordered(() async {
      final current = await _read();
      if (current == null) return null;
      final episode = current[ncode];
      if (episode == null) return null;
      if (maxEpisodes != null && episode > maxEpisodes) {
        await _write({...current}..remove(ncode));
        return null;
      }
      return episode;
    });
  }

  /// Saves `(ncode, episode)` only after [opened] completes with `true`.
  Future<NarouRecordResult> remember(
    String rawNcode,
    int episode,
    Future<bool> opened,
  ) async {
    final ncode = NarouClient.normalizeNcode(rawNcode);
    if (ncode == null || !_validEpisode(episode)) {
      await opened;
      return NarouRecordResult.ignored;
    }
    final attempt = (episode: episode, token: Object());
    _pending.remove(ncode);
    _pending[ncode] = attempt;
    if (_pending.length > _limit) _pending.remove(_pending.keys.first);
    try {
      if (!await opened) return NarouRecordResult.ignored;
      return await _ordered(() async {
        final current = await _read();
        if (_pending[ncode] != attempt) return NarouRecordResult.ignored;
        if (current == null) return NarouRecordResult.failed;
        final next = {...current}..remove(ncode);
        next[ncode] = episode;
        if (next.length > _limit) next.remove(next.keys.first);
        return await _write(next)
            ? NarouRecordResult.saved
            : NarouRecordResult.failed;
      });
    } finally {
      if (_pending[ncode] == attempt) _pending.remove(ncode);
    }
  }

  Future<bool> clear({String? ncode}) {
    final normalized = ncode == null ? null : NarouClient.normalizeNcode(ncode);
    if (ncode == null) {
      _pending.clear();
    } else if (normalized != null) {
      _pending.remove(normalized);
    }
    return _ordered(() async {
      final current = await _read();
      if (ncode == null) return _write({});
      if (normalized == null) return false;
      if (current == null) return false;
      if (!current.containsKey(normalized)) return true;
      return _write({...current}..remove(normalized));
    });
  }

  static bool _validEpisode(int episode) =>
      episode >= 0 && episode <= NarouClient.maxEpisodes;

  Future<Map<String, int>?> _read() async {
    if (_confirmed != null) return _confirmed;
    final records = <String, int>{};
    try {
      final raw = (await _preferences()).get(_key);
      if (raw is String && raw.length <= 4096) {
        final data = jsonDecode(raw);
        if (data is List) {
          for (final entry in data) {
            if (entry case [String rawCode, int episode]) {
              final ncode = NarouClient.normalizeNcode(rawCode);
              if (ncode == null || !_validEpisode(episode)) continue;
              records.remove(ncode);
              records[ncode] = episode;
              if (records.length > _limit) records.remove(records.keys.first);
            }
          }
        }
      }
    } on FormatException {
      // Ignore corrupted local history so browsing continues cleanly.
    } catch (_) {
      return null;
    }
    return _confirmed = records;
  }

  Future<bool> _write(Map<String, int> next) async {
    try {
      final prefs = await _preferences();
      final ok = next.isEmpty
          ? await prefs.remove(_key)
          : await prefs.setString(
              _key,
              jsonEncode([
                for (final entry in next.entries) [entry.key, entry.value],
              ]),
            );
      if (ok) _confirmed = next;
      return ok;
    } catch (_) {
      return false;
    }
  }
}
