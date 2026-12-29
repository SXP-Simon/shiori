import 'dart:convert';
import 'dart:io' show gzip;
import 'dart:typed_data' show Uint32List;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shiori/data/bangumi/bangumi_models.dart';
import 'package:shiori/data/title_folding.dart';

/// The complete series database stays on Bangumi. A small, read-only extract
/// of bangumi-data provides cross-references, local title search and schedules
/// when neither tracker can be reached. Never stores account or episode data.
class TitleIndex {
  TitleIndex({Future<String> Function()? load}) : _load = load;
  static const version = '0.3.242';
  static const source = 'https://github.com/bangumi-data/bangumi-data';
  final Future<String> Function()? _load;
  _Rows? _ready;
  late final Future<_Rows> _rows =
      (_load == null ? _read() : _load().then(_Rows.fromRows))
          .catchError((Object _) => _Rows.empty())
          .then((data) => _ready = data);

  /// Never perform I/O from a tile build. Load the index in the background
  /// only for local search, cross-references and Bangumi title localization.
  String? englishTitle(int id) {
    final rows = _ready;
    final i = rows?.byBangumi[id];
    if (rows == null || i == null || !rows._columns[10].has(i)) return null;
    return rows.englishByRow[i] ??= rows._columns[10][i];
  }

  List<String> aliasesFor(int id) {
    final rows = _ready;
    final i = rows?.byBangumi[id];
    if (rows == null || i == null) return const [];
    return [
      for (var j = 8; j < _Rows._width; j++)
        if (rows._columns[j].has(i)) rows._columns[j][i],
    ];
  }

  /// Also true if reading the optional index yielded no titles.
  bool get prepared => _ready != null;

  Future<void> prepare() async {
    if (_ready == null) await _rows;
  }

  /// Filter an existing anime list by ID. Normalize once per query and
  /// reuse the packed index without scanning the catalog or unpacking rows.
  bool Function(int aniListId)? aniListTitleMatcher(String query) =>
      _animeTitleMatcher(query, bangumi: false);

  bool Function(int bangumiId)? bangumiTitleMatcher(String query) =>
      _animeTitleMatcher(query, bangumi: true);

  bool Function(int)? _animeTitleMatcher(
    String query, {
    required bool bangumi,
  }) {
    final rows = _ready;
    if (rows == null) return null;
    final ids = bangumi ? rows.byBangumi : rows.byAniList;
    final text = _normalize(query);
    if (text.isEmpty) return null;
    // Only expand two-character searches to whole aliases: 龙族 should
    // not add 龍族教義. Direct substring matches are always preserved.
    final key = text.length == 2 ? '\t$text\t' : text;
    final folded = hasHanPair(text) ? foldTitleText(key, foldHan: true) : null;
    // Bangumi's compact records have already been checked directly.
    final direct = bangumi ? key : text;
    return (id) {
      final i = ids[id];
      if (i == null) return false;
      return rows.normalized[i].contains(direct) ||
          folded != null && rows.hasFoldedAlias(i, key, folded);
    };
  }

  /// Recover the spelling that explains an offline title match.
  static String? regionalAlias(String query, Iterable<String> variants) {
    if (!hasHanPair(query)) return null;
    final key = foldTitleText(_normalize(query), foldHan: true);
    for (final name in variants) {
      if (foldTitleText(_normalize(name), foldHan: true) == key) return name;
    }
    return null;
  }

  static final _hanPair = RegExp(r'[\u3400-\u9fff].*[\u3400-\u9fff]');
  static bool hasHanPair(String query) => _hanPair.hasMatch(query);

  static _Rows _unpack(Uint8List bytes) =>
      _Rows(const LineSplitter().convert(utf8.decode(gzip.decode(bytes))));
  static Future<_Rows> _read() async {
    final data = await rootBundle.load('assets/catalog/bangumi.tsv.gz');
    return compute(
      _unpack,
      Uint8List.sublistView(data),
      debugLabel: 'Shiori.titleIndex',
    );
  }

  /// Synchronous, zero-I/O cross-reference lookup when the index is already
  /// unpacked in memory. Returns null without triggering asset decompression.
  TitleRow? peek({int? bangumi, int? aniList, int? mal}) {
    final rows = _ready;
    if (rows == null) return null;
    return _lookup(rows, bangumi: bangumi, aniList: aniList, mal: mal);
  }

  /// Different IDs can refer to a split or merged season. Conflicts suppress
  /// the suggestion. An ID suggestion alone never authorizes a sync.
  Future<TitleRow?> find({int? bangumi, int? aniList, int? mal}) async {
    if (bangumi == null && aniList == null && mal == null) return null;
    final rows = _ready ?? await _rows;
    return _lookup(rows, bangumi: bangumi, aniList: aniList, mal: mal);
  }

  TitleRow? _lookup(_Rows rows, {int? bangumi, int? aniList, int? mal}) {
    if (bangumi == null && aniList == null && mal == null) return null;
    final candidates = <int>{
      if (bangumi != null && rows.byBangumi[bangumi] != null)
        rows.byBangumi[bangumi]!,
      if (aniList != null && rows.byAniList[aniList] != null)
        rows.byAniList[aniList]!,
      if (mal != null && rows.byMal[mal] != null) rows.byMal[mal]!,
    };
    if (candidates.length != 1) return null;
    final result = rows.at(candidates.single);
    if (result == null ||
        bangumi != null && result.id != bangumi ||
        aniList != null &&
            result.aniList != null &&
            result.aniList != aniList ||
        mal != null && result.mal != null && result.mal != mal) {
      return null;
    }
    return result;
  }

  /// Return distinct Chinese titles from local rows whose full title matches
  /// one of [names]. Never performs network I/O or asserts edition equivalence.
  Future<List<String>> chineseAliasesFor(
    Iterable<String> names, {
    int limit = 6,
  }) async {
    if (limit < 1) return const [];
    final keys = <String>{};
    final existing = <String>{};
    for (final name in names.take(24)) {
      final normalized = _normalize(name);
      if (normalized.isEmpty) continue;
      final folded = foldTitleText(normalized, foldHan: true);
      existing.add(folded);
      final hasHan = _hasHan.hasMatch(normalized);
      if (hasHan ? normalized.length >= 2 : normalized.length >= 3) {
        keys.add(normalized);
      }
    }
    if (keys.isEmpty) return const [];
    final rows = _ready ?? await _rows;
    final found = <String>[];
    final seen = <String>{...existing};
    for (var i = rows.normalized.length - 1; i >= 0; i--) {
      final hay = rows.normalized[i];
      if (!keys.any((key) => hay.contains('\t$key\t'))) continue;
      final candidates = [
        if (rows._columns[8].has(i)) rows._columns[8][i],
        if (rows._columns.last.has(i)) rows._columns.last[i],
      ];
      for (final raw in candidates) {
        final candidate = raw.trim();
        if (candidate.isEmpty || !_hasHan.hasMatch(candidate)) continue;
        final folded = foldTitleText(_normalize(candidate), foldHan: true);
        if (folded.isEmpty || !seen.add(folded)) continue;
        found.add(candidate);
        if (found.length >= limit) return List.unmodifiable(found);
      }
    }
    return List.unmodifiable(found);
  }

  static final _hasHan = RegExp(r'[\u3400-\u9fff]');

  Future<List<TitleRow>> searchRows(
    String text, {
    int? year,
    int limit = 50,
    bool regional = false,
  }) async {
    final normalized = _normalize(text);
    if (limit < 1 || (normalized.isEmpty && text.trim().isNotEmpty)) {
      return const [];
    }
    final rows = _ready ?? await _rows;
    final matches = <TitleRow>[], partial = <TitleRow>[];
    final whole = '\t$normalized\t';
    for (var i = rows.normalized.length - 1; i >= 0; i--) {
      final title = rows.normalized[i];
      if (normalized.isNotEmpty && !title.contains(normalized)) continue;
      final exact = normalized.isNotEmpty && title.contains(whole);
      if (!exact && partial.length >= limit) continue;
      final record = rows.at(i);
      if (record == null) continue;
      if (year != null && record.year != year) continue;
      (exact ? matches : partial).add(record);
      if (matches.length >= limit ||
          normalized.isEmpty && partial.length >= limit) {
        break;
      }
    }
    // Only manual offline browsing opts in. A literal whole title wins,
    // but a sequel containing the query should not hide the original.
    if (regional && matches.isEmpty && hasHanPair(normalized)) {
      final folded = foldTitleText(whole, foldHan: true);
      for (var i = rows.normalized.length - 1; i >= 0; i--) {
        if (!rows.hasFoldedAlias(i, whole, folded) ||
            rows.normalized[i].contains(normalized)) {
          continue;
        }
        final record = rows.at(i);
        if (record == null || year != null && record.year != year) continue;
        matches.add(record);
        if (matches.length >= limit) break;
      }
    }
    return [...matches, ...partial.take(limit - matches.length)];
  }

  Future<List<BangumiSubject>> search(
    String text, {
    int? year,
    int limit = 50,
    bool regional = false,
  }) async => (await searchRows(
    text,
    year: year,
    limit: limit,
    regional: regional,
  )).map((row) => row.subject).toList();

  /// The server's weekday is authoritative. When the bundled schedule
  /// disagrees with it, the calendar must not display a precise time.
  DateTime? broadcast(int id, int weekday, DateTime now) {
    final rows = _ready;
    if (rows == null) return null;
    final i = rows.byBangumi[id];
    if (i == null) return null;
    final time = rows.at(i)?.broadcastThisWeek(now);
    if (time == null || time.add(const Duration(hours: 9)).weekday != weekday) {
      return null;
    }
    return time;
  }

  /// Resolves the exact broadcast UTC instant for [targetJstDate] (any day in
  /// the past 7 days through next 7 days window) when the weekday matches.
  DateTime? broadcastForDate(int id, DateTime targetJstDate) {
    final rows = _ready;
    if (rows == null) return null;
    final i = rows.byBangumi[id];
    if (i == null) return null;
    final instant = DateTime.utc(
      targetJstDate.year,
      targetJstDate.month,
      targetJstDate.day,
    ).subtract(const Duration(hours: 9));
    final time = rows.at(i)?.broadcastThisWeek(instant);
    if (time == null) return null;
    final jst = time.add(const Duration(hours: 9));
    if (jst.year != targetJstDate.year ||
        jst.month != targetJstDate.month ||
        jst.day != targetJstDate.day) {
      return null;
    }
    return time;
  }

  /// Offline seasonal / custom-date-range query backed by the bundled
  /// bangumi-data premiere dates (`YYYY-MM-DD`, inclusive), returning full
  /// cross-referenced [TitleRow] records (including `aniList` and `mal` IDs).
  Future<List<TitleRow>> byDateRangeRows(
    String startIso,
    String endIso, {
    int limit = 160,
  }) async {
    if (limit < 1) return const [];
    final rows = _ready ?? await _rows;
    final startKey = startIso.replaceAll('-', '');
    final endKey = endIso.replaceAll('-', '');
    if (startKey.length != 8 || endKey.length != 8) return const [];
    final results = <TitleRow>[];
    for (var i = rows.normalized.length - 1; i >= 0; i--) {
      final rawDate = rows._columns[3][i];
      if (rawDate.length != 8) continue;
      if (rawDate.compareTo(startKey) < 0 || rawDate.compareTo(endKey) > 0) {
        continue;
      }
      final record = rows.at(i);
      if (record == null) continue;
      results.add(record);
      if (results.length >= limit) break;
    }
    return results;
  }

  /// Offline seasonal / custom-date-range query backed by the bundled
  /// bangumi-data premiere dates (`YYYY-MM-DD`, inclusive).
  Future<List<BangumiSubject>> byDateRange(
    String startIso,
    String endIso, {
    int limit = 160,
  }) async => (await byDateRangeRows(
    startIso,
    endIso,
    limit: limit,
  )).map((row) => row.subject).toList();

  /// Fallback only. No inferred episode count or "just released" badges.
  Future<Map<int, List<BangumiSubject>>> week(DateTime date) async {
    final rows = _ready ?? await _rows;
    final days = <int, List<BangumiSubject>>{};
    for (final i in rows.weekly.reversed) {
      final row = rows.at(i);
      final t = row?.broadcastThisWeek(date);
      if (row == null || t == null) continue;
      final weekday = t.add(const Duration(hours: 9)).weekday;
      (days[weekday] ??= []).add(row.subject);
    }
    return days;
  }

  static final _spacing = RegExp(r'''[\s.·:：～〜!！?？「」_/'‘’"\\-]+''');
  static String _normalize(String title) =>
      title.toLowerCase().replaceAll(_spacing, '');
}

// The bundled TSV has one line per field so gzip can match like values
// across titles. Retain just the field and the start of each cell, not tens
// of thousands of separate strings or a second row-oriented copy.
class _Column {
  _Column(this.text, int count) : starts = Uint32List(count + 1) {
    for (var i = 1; i < count; i++) {
      final tab = text.indexOf('\t', starts[i - 1]);
      if (tab < 0) throw const FormatException();
      starts[i] = tab + 1;
    }
    if (text.indexOf('\t', starts[count - 1]) != -1) {
      throw const FormatException();
    }
    starts[count] = text.length + 1;
  }

  final String text;
  final Uint32List starts;

  bool has(int row) => starts[row] + 1 < starts[row + 1];
  String operator [](int row) =>
      text.substring(starts[row], starts[row + 1] - 1);
}

class _Rows {
  _Rows.empty();

  // Custom loaders supply ordinary TSV with one title per line.
  factory _Rows.fromRows(String text) {
    final rows = const LineSplitter()
        .convert(text)
        .map((line) => line.split('\t'))
        .where((row) => row.length == 9 || row.length == _width)
        .toList();
    if (rows.isEmpty) return _Rows.empty();
    return _Rows([
      for (var j = 0; j < _width; j++)
        rows.map((row) => j < row.length ? row[j] : '').join('\t'),
    ]);
  }

  _Rows(List<String> fields) {
    if (fields.length != _width) throw const FormatException();
    final count = '\t'.allMatches(fields.first).length + 1;
    for (final field in fields) {
      _columns.add(_Column(field, count));
    }
    final ids = [byBangumi, byAniList, byMal];
    for (var j = 0; j < ids.length; j++) {
      final column = _columns[j];
      for (var i = 0; i < count; i++) {
        if (!column.has(i)) continue;
        if (int.tryParse(column[i]) case final int id) {
          ids[j][id] = i;
        }
      }
    }
    for (var i = 0; i < count; i++) {
      if (_columns[5].has(i)) weekly.add(i);
      normalized.add(
        [
          '',
          for (var j = 8; j < _width; j++)
            if (_columns[j].has(i)) TitleIndex._normalize(_columns[j][i]),
          '',
        ].join('\t'),
      );
    }
  }

  static const _width = 12;
  final _columns = <_Column>[];
  final normalized = <String>[];
  // Reuse Bangumi row numbers and cache English names as they are used.
  late final englishByRow = List<String?>.filled(normalized.length, null);
  final byBangumi = <int, int>{},
      byAniList = <int, int>{},
      byMal = <int, int>{};
  final weekly = <int>[];

  bool hasFoldedAlias(int i, String key, String folded) {
    final names = normalized[i];
    if (folded != key && names.contains(folded)) return true;
    // The last alias, when present, is zh-Hant. Only fold that alias
    // on demand, skipping impossible lengths for whole-title matches.
    if (!_columns.last.has(i)) return false;
    final start = names.lastIndexOf('\t', names.length - 2);
    final size = names.length - start;
    if (size < folded.length || key.startsWith('\t') && size != folded.length) {
      return false;
    }
    return foldTitleText(
      names.substring(start),
      foldHan: true,
    ).contains(folded);
  }

  TitleRow? at(int i) {
    final fields = [for (final column in _columns) column[i]];
    final id = int.tryParse(fields[0]);
    if (id == null || id <= 0 || fields[8].isEmpty) return null;
    return TitleRow._(id, fields);
  }
}

class TitleRow {
  TitleRow._(this.id, this._fields);
  final int id;
  final List<String> _fields;
  int? get aniList => int.tryParse(_fields[1]);
  int? get mal => int.tryParse(_fields[2]);
  int? get start => int.tryParse(_fields[5]);
  int? get end => int.tryParse(_fields[6]);
  String get format => _fields[4].toUpperCase();
  String get nameCn => _fields[8];
  String get nameNative => _fields[9];
  String get nameEnglish => _fields[10];
  int? get year =>
      _fields[3].length >= 4 ? int.tryParse(_fields[3].substring(0, 4)) : null;
  String get dateIso => _fields[3].length == 8
      ? '${_fields[3].substring(0, 4)}-${_fields[3].substring(4, 6)}-${_fields[3].substring(6)}'
      : '';

  /// Best Latin-script title available for English-source queries (prefers
  /// explicit English title, falling back to Latin-script native/title text).
  String get bestEnglishTitle {
    if (nameEnglish.trim().isNotEmpty) return nameEnglish.trim();
    final hasLatin = RegExp(r'[A-Za-z]{2,}');
    final hasCjk = RegExp(r'[\u3040-\u30ff\u3400-\u9fff]');
    for (final candidate in [nameNative, nameCn]) {
      final trimmed = candidate.trim();
      if (trimmed.isNotEmpty &&
          hasLatin.hasMatch(trimmed) &&
          !hasCjk.hasMatch(trimmed)) {
        return trimmed;
      }
    }
    return '';
  }

  /// Return an instant within the seven JST calendar days starting today.
  /// An open-ended rule expires after a season, rather than repeating forever.
  DateTime? broadcastThisWeek(DateTime now) {
    final first = start;
    if (first == null) return null;
    final today = now.toUtc().add(const Duration(hours: 9));
    final base =
        DateTime.utc(
          today.year,
          today.month,
          today.day,
          -9,
        ).millisecondsSinceEpoch ~/
        60000;
    const week = 7 * 24 * 60;
    final minute = base + ((first - base) % week);
    if (minute < first || minute > (end ?? first + 14 * week)) return null;
    return DateTime.fromMillisecondsSinceEpoch(minute * 60000, isUtc: true);
  }

  BangumiSubject get subject {
    final rawDate = _fields[3];
    return BangumiSubject(
      id: id,
      nameCn: _fields[8],
      name: _fields[9],
      aliases: _fields.skip(10).where((v) => v.isNotEmpty).toList(),
      platform: _fields[4].toUpperCase(),
      date: rawDate.length == 8
          ? '${rawDate.substring(0, 4)}-${rawDate.substring(4, 6)}-${rawDate.substring(6)}'
          : '',
    );
  }

  /// Only allow fixed first-party links. No URL from a rule or user input.
  Map<String, String> get platforms {
    final links = <String, String>{};
    for (final part in _fields[7].split(',')) {
      if (!RegExp(r'^[0-5][\w-]{1,64}$').hasMatch(part)) continue;
      final key = part.substring(1);
      final (name, url) = switch (part[0]) {
        '0' => ('bilibili', 'https://www.bilibili.com/bangumi/media/md$key/'),
        '1' => ('AcFun', 'https://www.acfun.cn/bangumi/aa$key'),
        '2' => ('Youku', 'https://list.youku.com/show/id_z$key.html'),
        '3' => ('腾讯视频', 'https://v.qq.com/detail/$key.html'),
        '4' => ('iQIYI', 'https://www.iqiyi.com/$key.html'),
        _ => ('芒果 TV', 'https://www.mgtv.com/h/$key.html'),
      };
      links[name] = url;
    }
    return links;
  }
}
