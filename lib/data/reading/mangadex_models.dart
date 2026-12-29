part of 'mangadex.dart';

enum MangaDexLanguage {
  chinese(['zh', 'zh-hk']),
  simplified(['zh']),
  traditional(['zh-hk']),
  english(['en']),
  japanese(['ja']);

  const MangaDexLanguage(this.codes);
  final List<String> codes;

  // The combined option is a request filter only. Each chapter keeps the
  // specific language returned by the provider.
  static final _translations = {
    for (final language in values)
      if (language.codes.length == 1) language.codes.single: language,
  };
}

enum MangaDexMatch { aniList, mal, unverified }

class MangaDexPage<T> {
  const MangaDexPage(this.items, this.nextOffset);

  final List<T> items;
  final int? nextOffset;
}

final _uuid = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
);

String _text(Object? value) => value is String && value.length <= 512
    ? value
          .replaceAll(RegExp(r'[\x00-\x1f\x7f\u202a-\u202e\u2066-\u2069]'), ' ')
          .trim()
    : '';

Iterable<Map> _objects(Object? value) =>
    value is List ? value.whereType<Map>() : const [];

String _names(Map row, String type) => {
  for (final relation in _objects(row['relationships']))
    if (relation['type'] == type && relation['attributes'] is Map)
      _text(relation['attributes']['name']),
}.where((s) => s.isNotEmpty).take(4).join(' · ');

typedef MangaDexPublisher = ({String name, String url});

class MangaDexTitle {
  const MangaDexTitle._({
    required this.id,
    required this.name,
    required this.chineseName,
    required this.englishName,
    required this.authors,
    required this.year,
    required this.match,
    required this.languages,
    required this.japaneseVolumesUrl,
    required this.englishPublisher,
    required this.japanesePublisher,
    required this.simplifiedPublisher,
  });

  final String id, name, chineseName, englishName, authors;
  final int? year;
  final MangaDexMatch match;
  final Set<MangaDexLanguage> languages;
  final String? japaneseVolumesUrl;
  final MangaDexPublisher? englishPublisher,
      japanesePublisher,
      simplifiedPublisher;

  String get url => 'https://mangadex.org/title/$id';

  // MangaDex supplies a relative series key. Never open a metadata URL.
  static String? _volumes(Object? key) {
    if (key is! String) return null;
    final id = RegExp(
      r'^series/([1-9][0-9]{0,9})(?:/list)?/?$',
    ).firstMatch(key)?.group(1);
    return id == null ? null : 'https://bookwalker.jp/series/$id/list/';
  }

  // Allow only series pages on fixed hosts. WEBTOON identifies a series
  // by one decimal title_no. Reject all other queries and fragments.
  static MangaDexPublisher? _publisher(Object? link) {
    if (link is! String || link.length > 200) return null;
    const number = r'^[1-9][0-9]{0,8}$';
    const segment = r'[a-z0-9]+(?:-[a-z0-9]+)*';
    const slug = '^$segment';
    // Publishers use both slash conventions for their series landing pages.
    const series = '$slug/?\$';
    for (final (name, prefix, pattern) in const [
      ('VIZ Manga', 'https://www.viz.com/vizmanga/chapters/', '$slug\$'),
      ('MANGA Plus', 'https://mangaplus.shueisha.co.jp/titles/', number),
      ('Manga UP!', 'https://global.manga-up.com/manga/', number),
      ('Yen Press', 'https://yenpress.com/series/', series),
      ('Kodansha', 'https://kodansha.us/series/', series),
      ('J-Novel Club', 'https://j-novel.club/series/', series),
      ('Seven Seas', 'https://sevenseasentertainment.com/series/', series),
      ('Tapas', 'https://tapas.io/series/', '$slug/info\$'),
      (
        'WEBTOON',
        'https://www.webtoons.com/en/',
        '^[a-z]+/$segment'
            r'/list\?title_no=[1-9][0-9]{0,8}$',
      ),
    ]) {
      if (!link.startsWith(prefix)) continue;
      final id = link.substring(prefix.length);
      if (RegExp(pattern).hasMatch(id)) return (name: name, url: '$prefix$id');
    }
    return null;
  }

  // These are work IDs. Discard the optional first-episode selector and
  // build a fresh series URL instead of passing the catalogue link through.
  static MangaDexPublisher? _japanesePublisher(Object? link) {
    if (link is! String || link.length > 80) return null;
    final comic = RegExp(
      r'^https://comic-walker\.com/detail/(KC_[0-9]{6}_S)(?:\?episodeType=first)?$',
    ).firstMatch(link)?.group(1);
    if (comic != null) {
      return (
        name: 'ComicWalker',
        url: 'https://comic-walker.com/detail/$comic',
      );
    }
    final up = RegExp(
      r'^https://www\.manga-up\.com/titles/([1-9][0-9]{0,7})/?$',
    ).firstMatch(link)?.group(1);
    if (up == null) return null;
    return (name: 'Manga UP!', url: 'https://www.manga-up.com/titles/$up');
  }

  static MangaDexTitle? _parse(Map row, int? aniListId, int? malId) {
    final id = row['id'];
    final data = row['attributes'];
    if (row['type'] != 'manga' ||
        id is! String ||
        !_uuid.hasMatch(id) ||
        data is! Map ||
        data['state'] != 'published' ||
        data['contentRating'] != 'safe') {
      return null;
    }
    final titles = data['title'];
    if (titles is! Map) return null;
    final name = titles.values
        .map(_text)
        .where((v) => v.isNotEmpty)
        .firstOrNull;
    if (name == null) return null;

    final links = data['links'];
    int? link(String key) {
      final value = links is Map ? links[key] : null;
      final text = value is int ? value.toString() : _text(value);
      return RegExp(r'^[1-9][0-9]{0,9}$').hasMatch(text)
          ? int.parse(text)
          : null;
    }

    final aniList = link('al'), mal = link('mal');
    if (aniListId != null && aniList != null && aniList != aniListId ||
        malId != null && mal != null && mal != malId) {
      return null;
    }
    final aliases = [titles, ..._objects(data['altTitles'])];
    String localized(String code) =>
        aliases
            .map((alias) => _text(alias[code]))
            .where((s) => s.isNotEmpty)
            .firstOrNull ??
        '';
    final chinese = localized('zh');
    final year = data['year'];
    final languages = data['availableTranslatedLanguages'];
    return MangaDexTitle._(
      id: id,
      name: name,
      chineseName: chinese.isEmpty ? localized('zh-hk') : chinese,
      englishName: localized('en'),
      authors: _names(row, 'author'),
      year: year is int && year > 0 && year <= 9999 ? year : null,
      match: aniList != null && aniList == aniListId
          ? MangaDexMatch.aniList
          : mal != null && mal == malId
          ? MangaDexMatch.mal
          : MangaDexMatch.unverified,
      japaneseVolumesUrl: _volumes(links is Map ? links['bw'] : null),
      englishPublisher: _publisher(links is Map ? links['engtl'] : null),
      simplifiedPublisher: data['originalLanguage'] == 'zh' && links is Map
          ? manhuaPage(links['raw'])
          : null,
      japanesePublisher: data['originalLanguage'] == 'ja' && links is Map
          ? _japanesePublisher(links['raw'])
          : null,
      languages: {
        if (languages is List)
          for (final code in languages) ?MangaDexLanguage._translations[code],
      },
    );
  }
}

class MangaDexChapter {
  const MangaDexChapter._({
    required this.id,
    required this.title,
    required this.number,
    required this.volume,
    required this.groups,
    required this.language,
    required this.url,
    required this.mangaPlus,
  });

  final String id, title, number, volume, groups, url;
  final bool mangaPlus;
  final MangaDexLanguage language;

  // MangaDex ChapterVolume allows a decimal and/or a one-letter suffix.
  // Treat numbers as labels so 0, 1.2 and 1.20 stay distinct.
  static final _number = RegExp(r'^(0|[1-9][0-9]*)(\.[0-9]+)?[a-zA-Z]?$');

  static String? parseNumber(String input) {
    final value = input.trim();
    return value.length <= 8 && _number.hasMatch(value)
        ? value.toLowerCase()
        : null;
  }

  // Some feed rows are publisher links, with zero pages on MangaDex.
  // Never hand an arbitrary API URL to the OS.
  static final _viewer = RegExp(
    r'^https://mangaplus\.shueisha\.co\.jp/viewer/[1-9][0-9]{0,14}$',
  );

  static MangaDexChapter? _parse(
    Map row,
    String mangaId,
    MangaDexLanguage language,
  ) {
    final id = row['id'];
    final data = row['attributes'];
    if (row['type'] != 'chapter' ||
        id is! String ||
        !_uuid.hasMatch(id) ||
        data is! Map ||
        !language.codes.contains(data['translatedLanguage']) ||
        data['isUnavailable'] != false) {
      return null;
    }
    final translation =
        MangaDexLanguage._translations[data['translatedLanguage']];
    if (translation == null) return null;
    final parents = _objects(
      row['relationships'],
    ).where((r) => r['type'] == 'manga');
    if (parents.length != 1 || parents.single['id'] != mangaId) return null;
    for (final key in [
      'readableAt',
      if (data['publishAt'] != null) 'publishAt',
    ]) {
      final date = DateTime.tryParse(_text(data[key]));
      if (date == null || date.isAfter(DateTime.now())) return null;
    }
    final external = data['externalUrl'];
    final pages = data['pages'];
    if (external == null) {
      if (pages is! int || pages <= 0) return null;
    } else if (external is! String || !_viewer.hasMatch(external)) {
      return null;
    }
    return MangaDexChapter._(
      id: id,
      title: _text(data['title']),
      number: _text(data['chapter']),
      volume: _text(data['volume']),
      groups: _names(row, 'scanlation_group'),
      language: translation,
      url: external as String? ?? 'https://mangadex.org/chapter/$id',
      mangaPlus: external != null,
    );
  }
}
