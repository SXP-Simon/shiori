import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// Reading directions/modes supported by the CBZ reader.
/// - [rtl]: Japanese manga right-to-left page flip (`PageView(reverse: true)`).
/// - [flip]: Western left-to-right page flip.
/// - [strip]: Fit-width vertical webtoon scroll.
enum CbzReadMode { rtl, flip, strip }

/// Persistent CBZ reader layout preferences (`shiori.reading.cbz_prefs.v1`).
class CbzReaderPrefs {
  const CbzReaderPrefs({
    this.defaultMode = CbzReadMode.flip,
    this.landscapeSpread = false,
    this.coverAlone = true,
  });

  final CbzReadMode defaultMode;
  final bool landscapeSpread;
  final bool coverAlone;

  CbzReaderPrefs copyWith({
    CbzReadMode? defaultMode,
    bool? landscapeSpread,
    bool? coverAlone,
  }) => CbzReaderPrefs(
    defaultMode: defaultMode ?? this.defaultMode,
    landscapeSpread: landscapeSpread ?? this.landscapeSpread,
    coverAlone: coverAlone ?? this.coverAlone,
  );

  Map<String, Object?> toJson() => {
    'defaultMode': defaultMode.name,
    'landscapeSpread': landscapeSpread,
    'coverAlone': coverAlone,
  };

  static CbzReaderPrefs fromJson(Object? raw) {
    if (raw is! Map) return const CbzReaderPrefs();
    final modeRaw = raw['defaultMode'];
    final mode = switch (modeRaw) {
      'rtl' => CbzReadMode.rtl,
      'strip' => CbzReadMode.strip,
      _ => CbzReadMode.flip,
    };
    return CbzReaderPrefs(
      defaultMode: mode,
      landscapeSpread: raw['landscapeSpread'] == true,
      coverAlone: raw['coverAlone'] != false,
    );
  }
}

/// Pure helper computing double-page spreads and cover offsets.
class CbzSpreadLayout {
  const CbzSpreadLayout._();

  /// Groups page indices into 1- or 2-page spreads.
  ///
  /// When [coverAlone] is true, page `0` occupies its own single spread before
  /// pairing `[1, 2]`, `[3, 4]`, etc.
  static List<List<int>> buildSpreads(
    int pageCount, {
    required bool coverAlone,
  }) {
    if (pageCount <= 0) return const [];
    final spreads = <List<int>>[];
    var i = 0;
    if (coverAlone) {
      spreads.add([0]);
      i = 1;
    }
    while (i < pageCount) {
      if (i + 1 < pageCount) {
        spreads.add([i, i + 1]);
        i += 2;
      } else {
        spreads.add([i]);
        i++;
      }
    }
    return spreads;
  }

  /// Returns the spread index containing [pageIndex].
  static int spreadIndexForPage(List<List<int>> spreads, int pageIndex) {
    for (var s = 0; s < spreads.length; s++) {
      if (spreads[s].contains(pageIndex)) return s;
    }
    return 0;
  }
}

/// Local reading progress keyed by archive SHA-256 digest (never a full path).
class CbzProgress {
  const CbzProgress({
    required this.archiveDigest,
    required this.label,
    required this.pageIndex,
    required this.pageCount,
    required this.stripOffsetFraction,
    required this.mode,
    required this.updatedAtMs,
  });

  final String archiveDigest;
  final String label;
  final int pageIndex;
  final int pageCount;
  final double stripOffsetFraction;
  final CbzReadMode mode;
  final int updatedAtMs;

  Map<String, dynamic> toJson() => {
    'digest': archiveDigest,
    'label': label,
    'pageIndex': pageIndex,
    'pageCount': pageCount,
    'stripOffsetFraction': stripOffsetFraction,
    'mode': mode.name,
    'updatedAtMs': updatedAtMs,
  };

  static final RegExp _sha256Pattern = RegExp(r'^[0-9a-f]{64}$');

  static CbzProgress? fromJson(Object? raw) {
    if (raw is! Map<String, dynamic>) return null;
    final digest = raw['digest'];
    final label = raw['label'];
    final pageIndex = raw['pageIndex'];
    final pageCount = raw['pageCount'];
    final fraction = raw['stripOffsetFraction'];
    final modeRaw = raw['mode'];
    final updated = raw['updatedAtMs'];

    if (digest is! String || !_sha256Pattern.hasMatch(digest)) return null;
    if (label is! String || label.trim().isEmpty) return null;
    if (pageIndex is! int || pageIndex < 0) return null;
    if (pageCount is! int || pageCount <= 0) return null;
    if (fraction is! num || !fraction.isFinite) return null;
    if (updated is! int || updated < 0) return null;

    final mode = switch (modeRaw) {
      'rtl' => CbzReadMode.rtl,
      'strip' => CbzReadMode.strip,
      _ => CbzReadMode.flip,
    };
    return CbzProgress(
      archiveDigest: digest,
      label: label.trim().length <= 120
          ? label.trim()
          : label.trim().substring(0, 120),
      pageIndex: pageIndex.clamp(0, pageCount - 1),
      pageCount: pageCount,
      stripOffsetFraction: fraction.toDouble().clamp(0.0, 1.0),
      mode: mode,
      updatedAtMs: updated,
    );
  }
}

/// Bounded SharedPreferences store keeping up to 32 recent CBZ reading states
/// plus persistent default reading mode and landscape spread preferences.
class CbzHistory {
  CbzHistory({DateTime Function()? clock}) : _clock = clock ?? DateTime.now;

  static const String storageKey = 'shiori.reading.cbz_history.v1';
  static const String prefsKey = 'shiori.reading.cbz_prefs.v1';
  static const int maxEntries = 32;

  final DateTime Function() _clock;

  Future<CbzReaderPrefs> loadPrefs() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(prefsKey);
    if (raw == null || raw.isEmpty) return const CbzReaderPrefs();
    try {
      return CbzReaderPrefs.fromJson(jsonDecode(raw));
    } on FormatException {
      return const CbzReaderPrefs();
    }
  }

  Future<void> savePrefs(CbzReaderPrefs value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(prefsKey, jsonEncode(value.toJson()));
  }

  Future<List<CbzProgress>> loadAll() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(storageKey);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      final byDigest = <String, CbzProgress>{};
      for (final item in decoded) {
        final parsed = CbzProgress.fromJson(item);
        if (parsed == null) continue;
        final existing = byDigest[parsed.archiveDigest];
        if (existing == null || parsed.updatedAtMs >= existing.updatedAtMs) {
          byDigest[parsed.archiveDigest] = parsed;
        }
      }
      final sorted = byDigest.values.toList()
        ..sort((a, b) => b.updatedAtMs.compareTo(a.updatedAtMs));
      return List.unmodifiable(sorted.take(maxEntries));
    } on FormatException {
      return const [];
    }
  }

  Future<CbzProgress?> lookup(String archiveDigest) async {
    if (!CbzProgress._sha256Pattern.hasMatch(archiveDigest)) return null;
    final all = await loadAll();
    for (final entry in all) {
      if (entry.archiveDigest == archiveDigest) return entry;
    }
    return null;
  }

  Future<void> save({
    required String archiveDigest,
    required String label,
    required int pageIndex,
    required int pageCount,
    required double stripOffsetFraction,
    required CbzReadMode mode,
  }) async {
    if (!CbzProgress._sha256Pattern.hasMatch(archiveDigest) || pageCount <= 0) {
      return;
    }
    final next = CbzProgress(
      archiveDigest: archiveDigest,
      label: label.trim().isEmpty
          ? 'comic.cbz'
          : (label.trim().length <= 120
                ? label.trim()
                : label.trim().substring(0, 120)),
      pageIndex: pageIndex.clamp(0, pageCount - 1),
      pageCount: pageCount,
      stripOffsetFraction: stripOffsetFraction.isFinite
          ? stripOffsetFraction.clamp(0.0, 1.0)
          : 0.0,
      mode: mode,
      updatedAtMs: _clock().millisecondsSinceEpoch,
    );
    final list = (await loadAll())
        .where((item) => item.archiveDigest != archiveDigest)
        .toList();
    list.insert(0, next);
    await _persist(list);
  }

  Future<void> remove(String archiveDigest) async {
    final filtered = (await loadAll())
        .where((item) => item.archiveDigest != archiveDigest)
        .toList();
    await _persist(filtered);
  }

  Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(storageKey);
  }

  Future<void> _persist(List<CbzProgress> items) async {
    final prefs = await SharedPreferences.getInstance();
    if (items.isEmpty) {
      await prefs.remove(storageKey);
      return;
    }
    items.sort((a, b) => b.updatedAtMs.compareTo(a.updatedAtMs));
    await prefs.setString(
      storageKey,
      jsonEncode([for (final item in items.take(maxEntries)) item.toJson()]),
    );
  }
}
