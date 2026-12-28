import 'dart:async';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

enum LNovelRecordResult { ignored, saved, failed }

/// A browser handoff is a place in the directory, never reading progress.
/// Keep only the most recent 32 pairs of BiliNovel book and volume IDs.
class LNovelHistory {
  LNovelHistory({Future<SharedPreferences> Function()? preferences})
    : _preferences = preferences ?? SharedPreferences.getInstance;

  static final instance = LNovelHistory();
  static const _key = 'shiori_lnovel_opened_v1';
  static const _limit = 32;

  final Future<SharedPreferences> Function() _preferences;
  final _pending = <int, ({int volume, Object token})>{};
  Map<int, int>? _confirmed;
  Future<void>? _tail;

  // Serialize storage, but never hold up a clear behind a browser prompt.
  // Keep only in-flight work. A completed Future retains its caller's zone.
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

  /// Only a newly validated listing can make a saved ID visible. A missing
  /// volume must never resolve to the entry now occupying its old row.
  Future<int?> lastFor(int book, Iterable<int> listed) {
    final pending = _pending[book];
    if (pending != null && !listed.contains(pending.volume)) {
      _pending.remove(book);
    }
    return _ordered(() async {
      final current = await _read();
      if (current == null) return null;
      final volume = current[book];
      if (volume == null || listed.contains(volume)) return volume;
      await _write({...current}..remove(book));
      return null;
    });
  }

  Future<LNovelRecordResult> remember(
    int book,
    int volume,
    Future<bool> opened,
  ) async {
    final attempt = (volume: volume, token: Object());
    _pending.remove(book);
    _pending[book] = attempt;
    if (_pending.length > _limit) _pending.remove(_pending.keys.first);
    try {
      if (!await opened || !_valid(book) || !_valid(volume)) {
        return LNovelRecordResult.ignored;
      }
      return await _ordered(() async {
        final current = await _read();
        // A later choice, a removed listing or a clear wins over a late reply.
        if (_pending[book] != attempt) return LNovelRecordResult.ignored;
        if (current == null) return LNovelRecordResult.failed;
        final next = {...current}..remove(book);
        next[book] = volume;
        if (next.length > _limit) next.remove(next.keys.first);
        return await _write(next)
            ? LNovelRecordResult.saved
            : LNovelRecordResult.failed;
      });
    } finally {
      if (_pending[book] == attempt) _pending.remove(book);
    }
  }

  Future<bool> clear({int? book}) {
    if (book == null) {
      _pending.clear();
    } else {
      _pending.remove(book);
    }
    return _ordered(() async {
      final current = await _read();
      if (book == null) return _write({});
      if (current == null) return false;
      if (!current.containsKey(book)) return true;
      return _write({...current}..remove(book));
    });
  }

  static bool _valid(int id) => id > 0 && id <= 0x7fffffff;

  Future<Map<int, int>?> _read() async {
    if (_confirmed != null) return _confirmed;
    final records = <int, int>{};
    try {
      final raw = (await _preferences()).get(_key);
      if (raw is String && raw.length <= 4096) {
        final data = jsonDecode(raw);
        if (data is List) {
          for (final entry in data) {
            if (entry case [int book, int volume]) {
              if (!_valid(book) || !_valid(volume)) continue;
              records[book] = volume;
              if (records.length > _limit) records.remove(records.keys.first);
            }
          }
        }
      }
    } on FormatException {
      // A damaged preference should not block opening the directory.
    } catch (_) {
      return null;
    }
    return _confirmed = records;
  }

  Future<bool> _write(Map<int, int> next) async {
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
      // SharedPreferences can change its cache before a failed platform write.
      if (ok) _confirmed = next;
      return ok;
    } catch (_) {
      return false;
    }
  }
}
