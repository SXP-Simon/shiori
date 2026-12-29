import 'dart:convert';
import 'dart:typed_data';

import '../title_folding.dart';

/// Public directory metadata only. A title match is never a tracker ID match.
enum LNovelFailure implements Exception {
  network,
  limited,
  unavailable,
  invalidResponse,
}

class LNovelBook {
  LNovelBook._(
    this.id,
    this.name,
    this.authors,
    this.completed,
    this.updatedAt,
    this._spelling,
  ) : _title = foldTitleText(_spelling, foldHan: true),
      _authorSpellings = authors.map(_literal).toList(),
      _authors = authors.map(_key).toList();

  final int id;
  final String name;
  final List<String> authors;
  final bool? completed;
  final DateTime? updatedAt;
  final String _spelling, _title;
  final List<String> _authorSpellings, _authors;

  static LNovelBook? _parse(Object? row) {
    if (row is! Map || !_id(row['nid']) || !_listed(row)) return null;
    final name = _text(row['name']);
    final labels = row['labels'];
    if (name.isEmpty || _restricted(name) || labels is! List) {
      return null;
    }
    final credits = row['authors'];
    final authors = <String>{
      if (credits is List)
        for (final credit in credits.whereType<Map>())
          if (credit['position'] == 'author') _text(credit['name']),
    }..remove('');
    // "done" describes upstream indexing, not publication status.
    return LNovelBook._(
      row['nid'] as int,
      name,
      List.unmodifiable(authors.take(8)),
      labels.contains('完结')
          ? true
          : labels.contains('连载')
          ? false
          : null,
      DateTime.tryParse(_text(row['updatedAt'])),
      _literal(name),
    );
  }
}

class LNovelCatalog {
  LNovelCatalog._(this._books);

  final List<LNovelBook> _books;

  factory LNovelCatalog.decode(Uint8List bytes) {
    final rows = _data(bytes);
    if (rows is! List) throw LNovelFailure.invalidResponse;
    final books = <int, LNovelBook>{};
    for (final row in rows) {
      final book = LNovelBook._parse(row);
      if (book != null) books.putIfAbsent(book.id, () => book);
    }
    if (rows.isNotEmpty && books.isEmpty) throw LNovelFailure.invalidResponse;
    return LNovelCatalog._(books.values.toList());
  }

  /// Choose a useful *editable query*, not a book. Prefer an exact alternate
  /// name to a partial match for the display title.
  String suggestedQuery(Iterable<String> names) {
    String? first, partial;
    var longest = 1;
    for (final name in names.take(24)) {
      final query = _key(name);
      if (query.isEmpty) continue;
      first ??= name;
      for (final book in _books) {
        if (book._title == query) return name;
        if (query.length > longest && book._title.contains(query)) {
          partial = name;
          longest = query.length;
        }
      }
    }
    return partial ?? first ?? '';
  }

  /// Only suggest an explicit series name that uniquely matches a full title.
  /// Ordinary title prefixes often refer to sequels or different editions.
  String? shorterQuery(Iterable<String> names) {
    final keys = <String>{};
    for (final name in names.take(24)) {
      if (name.length < 6 || name.length > 320) continue;
      final close = const {'“': '”', '「': '」', '『': '』', '《': '》'}[name[0]];
      if (close == null && !name.endsWith('系列')) continue;
      final end = close == null ? name.length - 2 : name.indexOf(close);
      if (end < 4 || end == name.length - 1) continue;
      final title = name.substring(close == null ? 0 : 1, end);
      if (_hanTitle.hasMatch(title)) keys.add(_key(title));
    }
    if (keys.isEmpty) return null;
    String? candidate;
    for (final book in _books) {
      if (!keys.contains(book._title)) continue;
      if (candidate != null || !_hanTitle.hasMatch(book.name)) return null;
      candidate = book.name;
    }
    return candidate;
  }

  List<LNovelBook> search(String text) {
    final original = _literal(text);
    if (original.isEmpty) return const [];
    final query = foldTitleText(original, foldHan: true);
    final exact = <LNovelBook>[],
        equivalent = <LNovelBook>[],
        titles = <LNovelBook>[],
        variants = <LNovelBook>[],
        authorExact = <LNovelBook>[],
        authorEquivalent = <LNovelBook>[],
        authorTitles = <LNovelBook>[],
        authorVariants = <LNovelBook>[];
    for (final book in _books) {
      // Folding isn't reversible (e.g. 發 and 髮). Keep all editions and
      // prefer the spelling the reader typed within each match class.
      if (book._title == query) {
        (book._spelling == original ? exact : equivalent).add(book);
      } else if (book._title.contains(query)) {
        (book._spelling.contains(original) ? titles : variants).add(book);
      } else if (book._authorSpellings.contains(original)) {
        authorExact.add(book);
      } else if (book._authors.contains(query)) {
        authorEquivalent.add(book);
      } else if (book._authorSpellings.any((name) => name.contains(original))) {
        authorTitles.add(book);
      } else if (book._authors.any((name) => name.contains(query))) {
        authorVariants.add(book);
      }
    }
    return [
      ...exact,
      ...equivalent,
      ...titles,
      ...variants,
      ...authorExact,
      ...authorEquivalent,
      ...authorTitles,
      ...authorVariants,
    ];
  }
}

class LNovelVolume {
  const LNovelVolume._(this.id, this.name, this.url);

  final int id;
  final String name;
  final Uri url;
}

class LNovelDetails {
  const LNovelDetails._(this.book, this.volumes);

  final LNovelBook book;
  final List<LNovelVolume> volumes;

  Uri get url => Uri.https('lnovel.animes.garden', '/bili/novel/${book.id}');

  factory LNovelDetails.decode(Uint8List bytes, int expectedId) {
    final row = _data(bytes);
    if (row is! Map || row['nid'] != expectedId) {
      throw LNovelFailure.invalidResponse;
    }
    final book = LNovelBook._parse(row);
    if (book == null) throw LNovelFailure.unavailable;
    final entries = row['volumes'];
    if (entries is! List) throw LNovelFailure.invalidResponse;
    final volumes = <int, LNovelVolume>{};
    for (final entry in entries.whereType<Map>()) {
      final id = entry['vid'];
      if (id is! int ||
          !_id(id) ||
          entry['nid'] is! int ||
          entry['nid'] != expectedId ||
          !_listed(entry, volume: true)) {
        continue;
      }
      final title = _text(entry['title']);
      final label = _text(entry['volume']);
      if (_restricted(title) || _restricted(label)) continue;
      final name = [
        if (label.isNotEmpty && !title.contains(label)) label,
        if (title.isNotEmpty) title,
      ].join(' · ');
      if (name.isEmpty) continue;
      // Only follow the two numeric identifiers. Never trust a returned URL,
      // image, feed, or HTML field as a navigation target.
      volumes.putIfAbsent(
        id,
        () => LNovelVolume._(
          id,
          name,
          Uri.https('www.linovelib.com', '/novel/$expectedId/vol_$id.html'),
        ),
      );
    }
    if (entries.isNotEmpty && volumes.isEmpty) throw LNovelFailure.unavailable;
    return LNovelDetails._(book, List.unmodifiable(volumes.values));
  }
}

Object? _data(Uint8List bytes) {
  try {
    final json = jsonDecode(utf8.decode(bytes));
    if (json is Map && json['ok'] == true && json['provider'] == 'bilinovel') {
      return json['data'];
    }
  } on FormatException {
    throw LNovelFailure.invalidResponse;
  }
  throw LNovelFailure.invalidResponse;
}

bool _id(Object? value) => value is int && value > 0 && value <= 0x7fffffff;

bool _listed(Map row, {bool volume = false}) {
  if (!volume && row['isDeleted'] != false) return false;
  final labels = row['labels'];
  if (labels is List &&
      labels.any((label) => label is! String || _restricted(label))) {
    return false;
  }
  for (final flag in const ['isDeleted', 'isAdult', 'adult', 'nsfw', 'isR18']) {
    if (row.containsKey(flag) && row[flag] != false) return false;
  }
  return true;
}

final _controls = RegExp(r'[\x00-\x1f\x7f-\x9f\u202a-\u202e\u2066-\u2069]');
String _text(Object? value) => value is String && value.length <= 320
    ? value.replaceAll(_controls, ' ').trim()
    : '';

// The index has no universal age-rating field. Suppress explicit markers in
// names and labels too. Do not surface images, descriptions or unfiltered lists.
final _adult = RegExp(
  r'r[\s‐‑–—-]*18|nsfw|18\s*(?:禁|[+＋]|[岁歲歳]以上)|成人向|成人限定|限制[级級]',
  caseSensitive: false,
);

bool _restricted(String value) => _adult.hasMatch(foldTitleText(value));

final _hanTitle = RegExp(r'^[\u3400-\u9fff]{4,}$');
final _spaces = RegExp(r'[^\p{L}\p{N}]', unicode: true);
String _literal(String text) => text.length <= 320
    ? foldTitleText(text).toLowerCase().replaceAll(_spaces, '')
    : '';

String _key(String text) => foldTitleText(_literal(text), foldHan: true);
