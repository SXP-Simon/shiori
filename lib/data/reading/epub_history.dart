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

/// Persistent typography preferences for the EPUB reader (`reading.epub.prefs.v1`).
class EpubTypographyPrefs {
  const EpubTypographyPrefs({
    this.fontScale = 1.0,
    this.lineHeight = 1.72,
    this.paragraphSpacing = 16.0,
  });

  static const double minFontScale = 0.85;
  static const double maxFontScale = 1.40;
  static const double minLineHeight = 1.45;
  static const double maxLineHeight = 2.10;
  static const double minParagraphSpacing = 8.0;
  static const double maxParagraphSpacing = 28.0;

  /// Multiplier composed multiplicatively with system `MediaQuery.textScalerOf`.
  final double fontScale;
  final double lineHeight;
  final double paragraphSpacing;

  EpubTypographyPrefs copyWith({
    double? fontScale,
    double? lineHeight,
    double? paragraphSpacing,
  }) => EpubTypographyPrefs(
    fontScale: (fontScale ?? this.fontScale).clamp(minFontScale, maxFontScale),
    lineHeight: (lineHeight ?? this.lineHeight).clamp(
      minLineHeight,
      maxLineHeight,
    ),
    paragraphSpacing: (paragraphSpacing ?? this.paragraphSpacing).clamp(
      minParagraphSpacing,
      maxParagraphSpacing,
    ),
  );

  Map<String, Object?> toJson() => {
    'fontScale': fontScale,
    'lineHeight': lineHeight,
    'paragraphSpacing': paragraphSpacing,
  };

  static EpubTypographyPrefs fromJson(Object? raw) {
    if (raw is! Map) return const EpubTypographyPrefs();
    final fs = raw['fontScale'];
    final lh = raw['lineHeight'];
    final ps = raw['paragraphSpacing'];
    return EpubTypographyPrefs(
      fontScale: fs is num && fs.isFinite
          ? fs.toDouble().clamp(minFontScale, maxFontScale)
          : 1.0,
      lineHeight: lh is num && lh.isFinite
          ? lh.toDouble().clamp(minLineHeight, maxLineHeight)
          : 1.72,
      paragraphSpacing: ps is num && ps.isFinite
          ? ps.toDouble().clamp(minParagraphSpacing, maxParagraphSpacing)
          : 16.0,
    );
  }
}

/// Local bookmark inside an EPUB keyed by archive SHA-256 digest.
class EpubBookmark {
  const EpubBookmark({
    required this.digest,
    required this.chapterIndex,
    required this.blockIndex,
    required this.chapterTitle,
    required this.excerpt,
    required this.createdAtMs,
  });

  final String digest;
  final int chapterIndex;
  final int blockIndex;
  final String chapterTitle;
  final String excerpt;
  final int createdAtMs;

  Map<String, Object?> toJson() => {
    'digest': digest,
    'chapterIndex': chapterIndex,
    'blockIndex': blockIndex,
    'chapterTitle': chapterTitle,
    'excerpt': excerpt,
    'createdAtMs': createdAtMs,
  };

  static EpubBookmark? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final digest = raw['digest'];
    final chapterIndex = raw['chapterIndex'];
    final blockIndex = raw['blockIndex'];
    final chapterTitle = raw['chapterTitle'];
    final excerpt = raw['excerpt'];
    final createdAtMs = raw['createdAtMs'];
    if (digest is! String ||
        !EpubReadingPosition.validDigest(digest) ||
        chapterIndex is! int ||
        chapterIndex < 0 ||
        blockIndex is! int ||
        blockIndex < 0 ||
        createdAtMs is! int) {
      return null;
    }
    return EpubBookmark(
      digest: digest,
      chapterIndex: chapterIndex,
      blockIndex: blockIndex,
      chapterTitle: chapterTitle is String
          ? (chapterTitle.length > 160
                ? chapterTitle.substring(0, 160)
                : chapterTitle)
          : '',
      excerpt: excerpt is String
          ? (excerpt.length > 160 ? excerpt.substring(0, 160) : excerpt)
          : '',
      createdAtMs: createdAtMs,
    );
  }
}

/// Bounded local EPUB reading-position, typography-prefs, and bookmark store
/// backed by [SharedPreferences].
class EpubHistoryStore {
  EpubHistoryStore({this.maxBooks = 32, this.maxBookmarks = 64});

  static const _historyKey = 'reading.epub.history.v1';
  static const prefsKey = 'reading.epub.prefs.v1';
  static const bookmarksKey = 'reading.epub.bookmarks.v1';

  final int maxBooks;
  final int maxBookmarks;

  /// Loads persistent EPUB typography preferences.
  Future<EpubTypographyPrefs> loadPrefs() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(prefsKey);
    if (raw == null || raw.isEmpty) return const EpubTypographyPrefs();
    try {
      return EpubTypographyPrefs.fromJson(jsonDecode(raw));
    } on FormatException {
      return const EpubTypographyPrefs();
    }
  }

  /// Saves persistent EPUB typography preferences.
  Future<void> savePrefs(EpubTypographyPrefs value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(prefsKey, jsonEncode(value.toJson()));
  }

  /// Loads saved bookmarks for [digest], newest first.
  Future<List<EpubBookmark>> loadBookmarks(String digest) async {
    if (!EpubReadingPosition.validDigest(digest)) return const [];
    final prefs = await SharedPreferences.getInstance();
    return List.unmodifiable([
      for (final item in _readBookmarks(prefs))
        if (item.digest == digest) item,
    ]);
  }

  /// Adds or moves a bookmark at `(digest, chapterIndex, blockIndex)`.
  Future<void> addBookmark({
    required String digest,
    required int chapterIndex,
    required int blockIndex,
    required String chapterTitle,
    required String excerpt,
    DateTime? now,
  }) async {
    if (!EpubReadingPosition.validDigest(digest) ||
        chapterIndex < 0 ||
        blockIndex < 0) {
      return;
    }
    final prefs = await SharedPreferences.getInstance();
    final all = _readBookmarks(prefs)
      ..removeWhere(
        (item) =>
            item.digest == digest &&
            item.chapterIndex == chapterIndex &&
            item.blockIndex == blockIndex,
      );
    final trimmedTitle = chapterTitle.trim();
    final trimmedExcerpt = excerpt.replaceAll(RegExp(r'\s+'), ' ').trim();
    all.insert(
      0,
      EpubBookmark(
        digest: digest,
        chapterIndex: chapterIndex,
        blockIndex: blockIndex,
        chapterTitle: trimmedTitle.length > 160
            ? trimmedTitle.substring(0, 160)
            : trimmedTitle,
        excerpt: trimmedExcerpt.length > 160
            ? trimmedExcerpt.substring(0, 160)
            : trimmedExcerpt,
        createdAtMs: (now ?? DateTime.now()).millisecondsSinceEpoch,
      ),
    );
    if (all.length > maxBookmarks) {
      all.removeRange(maxBookmarks, all.length);
    }
    await prefs.setString(
      bookmarksKey,
      jsonEncode([for (final item in all) item.toJson()]),
    );
  }

  /// Removes a bookmark matching `(digest, chapterIndex, blockIndex)`.
  Future<void> removeBookmark({
    required String digest,
    required int chapterIndex,
    required int blockIndex,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final all = _readBookmarks(prefs)
      ..removeWhere(
        (item) =>
            item.digest == digest &&
            item.chapterIndex == chapterIndex &&
            item.blockIndex == blockIndex,
      );
    if (all.isEmpty) {
      await prefs.remove(bookmarksKey);
    } else {
      await prefs.setString(
        bookmarksKey,
        jsonEncode([for (final item in all) item.toJson()]),
      );
    }
  }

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

  List<EpubBookmark> _readBookmarks(SharedPreferences prefs) {
    final raw = prefs.getString(bookmarksKey);
    if (raw == null || raw.isEmpty) return [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return [];
      final seen = <String>{};
      final result = <EpubBookmark>[];
      for (final item in decoded) {
        final bm = EpubBookmark.fromJson(item);
        if (bm == null) continue;
        final key = '${bm.digest}:${bm.chapterIndex}:${bm.blockIndex}';
        if (seen.add(key)) result.add(bm);
      }
      return result;
    } on FormatException {
      return [];
    }
  }
}
