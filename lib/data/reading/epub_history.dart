import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// Persisted exact reading location inside a local EPUB identified by SHA-256 digest.
class EpubReadingPosition {
  const EpubReadingPosition({
    required this.digest,
    required this.chapterIndex,
    required this.blockIndex,
    this.title = '',
    required this.updatedAtMs,
  });

  final String digest;
  final int chapterIndex;
  final int blockIndex;
  final String title;
  final int updatedAtMs;

  static bool validDigest(String raw) =>
      RegExp(r'^[0-9a-f]{64}$').hasMatch(raw);

  Map<String, Object?> toJson() => {
    'digest': digest,
    'chapterIndex': chapterIndex,
    'blockIndex': blockIndex,
    if (title.isNotEmpty) 'title': title,
    'updatedAtMs': updatedAtMs,
  };

  static EpubReadingPosition? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final digest = raw['digest'];
    final chapterIndex = raw['chapterIndex'];
    final blockIndex = raw['blockIndex'];
    final updatedAtMs = raw['updatedAtMs'];
    if (digest is! String ||
        !validDigest(digest) ||
        chapterIndex is! int ||
        chapterIndex < 0 ||
        blockIndex is! int ||
        blockIndex < 0 ||
        updatedAtMs is! int) {
      return null;
    }
    final titleRaw = raw['title'];
    final title = titleRaw is String ? titleRaw.trim() : '';
    return EpubReadingPosition(
      digest: digest,
      chapterIndex: chapterIndex,
      blockIndex: blockIndex,
      title: title.length > 160 ? title.substring(0, 160) : title,
      updatedAtMs: updatedAtMs,
    );
  }
}

/// Bounded local EPUB reading-position store backed by [SharedPreferences].
class EpubHistoryStore {
  EpubHistoryStore({this.maxBooks = 32});

  static const _historyKey = 'reading.epub.history.v1';

  final int maxBooks;

  /// Saves `(digest, chapterIndex, blockIndex)`, moving the book to the front
  /// and evicting oldest entries beyond [maxBooks].
  Future<void> savePosition({
    required String digest,
    required int chapterIndex,
    required int blockIndex,
    String title = '',
    DateTime? now,
  }) async {
    if (!EpubReadingPosition.validDigest(digest) ||
        chapterIndex < 0 ||
        blockIndex < 0) {
      throw ArgumentError('Invalid EPUB reading position');
    }
    final prefs = await SharedPreferences.getInstance();
    final entries = _readList(prefs);
    entries.removeWhere((item) => item.digest == digest);
    final trimmed = title.trim();
    entries.insert(
      0,
      EpubReadingPosition(
        digest: digest,
        chapterIndex: chapterIndex,
        blockIndex: blockIndex,
        title: trimmed.length > 160 ? trimmed.substring(0, 160) : trimmed,
        updatedAtMs: (now ?? DateTime.now()).millisecondsSinceEpoch,
      ),
    );
    if (entries.length > maxBooks) {
      entries.removeRange(maxBooks, entries.length);
    }
    await prefs.setString(
      _historyKey,
      jsonEncode([for (final item in entries) item.toJson()]),
    );
  }

  /// Loads the last saved position for [digest], or null when absent.
  Future<EpubReadingPosition?> loadPosition(String digest) async {
    if (!EpubReadingPosition.validDigest(digest)) return null;
    final prefs = await SharedPreferences.getInstance();
    for (final entry in _readList(prefs)) {
      if (entry.digest == digest) return entry;
    }
    return null;
  }

  /// Loads all saved reading positions ordered most-recent-first.
  Future<List<EpubReadingPosition>> loadAll() async {
    final prefs = await SharedPreferences.getInstance();
    return List.unmodifiable(_readList(prefs));
  }

  /// Clears saved reading position for one book digest.
  Future<void> clearBook(String digest) async {
    if (!EpubReadingPosition.validDigest(digest)) return;
    final prefs = await SharedPreferences.getInstance();
    final entries = _readList(prefs)
      ..removeWhere((item) => item.digest == digest);
    if (entries.isEmpty) {
      await prefs.remove(_historyKey);
    } else {
      await prefs.setString(
        _historyKey,
        jsonEncode([for (final item in entries) item.toJson()]),
      );
    }
  }

  /// Clears all saved local EPUB reading positions.
  Future<void> clearAll() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_historyKey);
  }

  List<EpubReadingPosition> _readList(SharedPreferences prefs) {
    final raw = prefs.getString(_historyKey);
    if (raw == null || raw.isEmpty) return [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return [];
      final seen = <String>{};
      final result = <EpubReadingPosition>[];
      for (final item in decoded) {
        final pos = EpubReadingPosition.fromJson(item);
        if (pos == null) continue;
        if (seen.add(pos.digest)) {
          result.add(pos);
        }
      }
      return result;
    } on FormatException {
      return [];
    }
  }
}
