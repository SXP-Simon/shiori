import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/data/reading/local_book_picker.dart';
import 'package:shiori/data/reading/local_reading_session.dart';

/// Compute on the worker that already has the book. Retain only its digest.
final class LocalBookFingerprint {
  LocalBookFingerprint(Uint8List bytes)
    : _digest = sha256.convert(bytes).toString();
  final String _digest;
}

typedef _Positions = Map<String, LocalReadingPosition>;

/// A small, device-local history. No names, paths, titles, book contents or
/// account identifiers are needed to resume a user-selected copy.
class LocalReadingStore {
  LocalReadingStore({Future<SharedPreferences> Function()? preferences})
    : _preferences = preferences ?? SharedPreferences.getInstance;

  static final instance = LocalReadingStore();
  static const _key = 'shiori_reading_positions_v1';
  static const _limit = 64;
  static final _validId = RegExp(r'^(epub|cbz):[0-9a-f]{64}$');

  final Future<SharedPreferences> Function() _preferences;
  final _active = <String, Object>{};
  _Positions? _confirmed;
  Future<void>? _tail;

  // Only wait for work that is still in flight. Retaining a completed Future
  // also retains the earlier caller's async zone across reader lifetimes.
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

  Future<LocalReadingSession> open(LocalBookFormat format, Uint8List bytes) =>
      _ordered(() async {
        final fingerprint = await compute(LocalBookFingerprint.new, bytes);
        return _session(format, fingerprint, await _read());
      });

  Future<LocalReadingSession?> openIdentified(
    LocalBookFormat format,
    LocalBookFingerprint fingerprint, {
    required bool Function() active,
  }) => _ordered(() async {
    // The reader may have closed while indexing or waiting for a prior save.
    if (!active()) return null;
    final positions = await _read();
    return active() ? _session(format, fingerprint, positions) : null;
  });

  // Bind callbacks here, outside the scope of the original byte buffer.
  LocalReadingSession _session(
    LocalBookFormat format,
    LocalBookFingerprint fingerprint,
    _Positions? positions,
  ) {
    final id = '${format.name}:${fingerprint._digest}';
    final token = Object();
    _active.remove(id);
    _active[id] = token;
    if (_active.length > _limit) _active.remove(_active.keys.first);
    return LocalReadingSession(
      initial: positions?[id],
      save: (value) => _change(id, token, value),
      forget: () => _change(id, token, null),
    );
  }

  static bool _valid(int value) => value >= 0 && value <= 0x7fffffff;

  // The legacy preferences API updates its cache before a platform write is
  // acknowledged. Never advertise a failed save as a successful resume.
  Future<_Positions?> _read() async {
    if (_confirmed != null) return _confirmed;
    final Object? raw;
    try {
      raw = (await _preferences()).get(_key);
    } catch (_) {
      return null;
    }
    final values = <String, LocalReadingPosition>{};
    if (raw is String && raw.length <= 16384) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) {
          for (final entry in decoded.entries) {
            if (!_validId.hasMatch(entry.key)) continue;
            if (entry.value case [int section, int offset]) {
              if (!_valid(section) || !_valid(offset)) continue;
              values[entry.key] = LocalReadingPosition(
                section: section,
                offset: offset,
              );
              if (values.length > _limit) values.remove(values.keys.first);
            }
          }
        }
      } on FormatException {
        // A corrupt history must not prevent opening a book.
      }
    }
    return _confirmed = values;
  }

  Future<bool> _change(String id, Object token, LocalReadingPosition? value) =>
      _ordered(() async {
        // An earlier route can finish a delayed save after reopening the same
        // book or clearing all history. It no longer owns this position.
        if (_active[id] != token) return false;
        if (value != null &&
            (!_valid(value.section) || !_valid(value.offset))) {
          return false;
        }
        final current = await _read();
        if (current == null) return false;
        final next = {...current}..remove(id);
        if (value != null) {
          next[id] = value;
          if (next.length > _limit) next.remove(next.keys.first);
        }
        return _write(next);
      });

  Future<bool> clear() => _ordered(() async {
    await _read();
    if (!await _write({})) return false;
    _active.clear();
    return true;
  });

  Future<bool> _write(_Positions next) async {
    try {
      final prefs = await _preferences();
      final ok = next.isEmpty
          ? await prefs.remove(_key)
          : await prefs.setString(
              _key,
              jsonEncode({
                for (final entry in next.entries)
                  entry.key: [entry.value.section, entry.value.offset],
              }),
            );
      if (ok) _confirmed = next;
      return ok;
    } catch (_) {
      return false;
    }
  }
}
