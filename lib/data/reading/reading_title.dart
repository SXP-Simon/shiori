import 'package:shiori/data/anilist/anilist_link.dart';
import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/data/bangumi/bangumi_models.dart';
import 'package:shiori/data/bangumi_bridge.dart';
import 'package:shiori/data/reading/manhua.dart';

/// A book without a more specific format can come from an offline bookmark.
enum ReadingFormat { manga, novel, book }

/// Public catalog metadata only. A title is a search hint, never proof that
/// two editions or their reading progress correspond.
class ReadingTitle {
  const ReadingTitle({
    required this.name,
    required this.names,
    this.format = ReadingFormat.book,
    this.edition,
    this.aniListId,
    this.malId,
    this.bangumiId,
  });

  final String name;
  final List<String> names;
  final ReadingFormat format;
  final ({String name, String url})? edition;
  final int? aniListId, malId, bangumiId;

  /// Keep IDs and alternate titles when the reader chooses a translation.
  ReadingTitle withName(String value) => names.contains(value) && value != name
      ? ReadingTitle(
          name: value,
          names: names,
          format: format,
          edition: edition,
          aniListId: aniListId,
          malId: malId,
          bangumiId: bangumiId,
        )
      : this;

  static bool validQuery(String value) {
    final text = value.trim();
    return text.isNotEmpty &&
        text.length <= 160 &&
        !text.contains('://') &&
        !RegExp(r'[\x00-\x1f\x7f]').hasMatch(text) &&
        !BangumiLink.sensitive(text) &&
        AniListSearchInput.parse(text).keyword != null;
  }

  static List<String> _titles(Iterable<String> values) {
    final seen = <String>{};
    return List.unmodifiable(
      values
          .map((value) => value.trim())
          .where((value) => validQuery(value) && seen.add(value.toLowerCase()))
          .take(16),
    );
  }

  // Infobox lists and repeated keys are joined with 、. Only link a
  // series if all recognised references agree, regardless of the alias.
  static ({String name, String url})? _edition(BangumiSubject subject) {
    final manga = subject.platform == '漫画';
    if (!manga && subject.platform != '小说' && subject.platform != '轻小说') {
      return null;
    }
    final works = <({String name, String url})>{};
    for (final key in ['连载地址', '连载网站', '链接', if (manga) '官方网站']) {
      final value = subject.info[key];
      if (value == null || value.length > 2048) continue;
      for (final link in value.split('、')) {
        if (manga) {
          if (manhuaPage(link) case final page?) works.add(page);
          continue;
        }
        if (link.length > 80) continue;
        // Some older Narō listings use plain HTTP.
        final code = RegExp(
          r'^https?://ncode\.syosetu\.com/(n[0-9]{4}[a-z]{1,2})/?$',
        ).firstMatch(link);
        if (code != null) {
          works.add((
            name: '小説家になろう',
            url: 'https://ncode.syosetu.com/${code[1]}/',
          ));
        }
        final id = RegExp(
          r'^https://kakuyomu\.jp/works/([1-9][0-9]{17,19})/?$',
        ).firstMatch(link);
        if (id != null) {
          works.add((name: 'カクヨム', url: 'https://kakuyomu.jp/works/${id[1]}'));
        }
      }
    }
    if (works.isNotEmpty) return works.singleOrNull;
    return _publisherEdition(subject.info);
  }

  // Link the publisher's book page. A preview may not exist for this ISBN.
  static ({String name, String url})? _publisherEdition(
    Map<String, String> info,
  ) {
    final isbn = info['ISBN'] ?? info['ISBN-13'];
    if (isbn == null ||
        (info['ISBN-13'] ?? isbn) != isbn ||
        !RegExp(r'^9784[0-9]{9}$').hasMatch(isbn)) {
      return null;
    }
    // ISBN-13 uses alternating weights. ISBN-10 shares the nine middle digits.
    var sum = 0, legacy = 0;
    for (var i = 0; i < 13; i++) {
      final digit = isbn.codeUnitAt(i) - 48;
      sum += digit * (i.isEven ? 1 : 3);
      if (i >= 3 && i < 12) legacy += digit * (i - 2);
    }
    if (sum % 10 != 0) return null;
    if (info['ISBN-10'] case final old?) {
      final check = legacy % 11;
      if (old != '${isbn.substring(3, 12)}${check == 10 ? 'X' : check}') {
        return null;
      }
    }
    final publisher = info['出版社'];
    if (publisher == '小学館' && isbn.startsWith('978409')) {
      return (
        name: '小学館',
        url: 'https://www.shogakukan.co.jp/books/${isbn.substring(4, 12)}',
      );
    }
    const sb = 'SBクリエイティブ';
    if ((publisher == sb && isbn.startsWith('97848156')) ||
        ((publisher == sb || publisher == 'ソフトバンククリエイティブ') &&
            isbn.startsWith('97847973'))) {
      // SB keeps the ISBN-13 check digit even on older imprints.
      return (
        name: sb,
        url: 'https://www.sbcr.jp/product/${isbn.substring(3)}/',
      );
    }
    return null;
  }

  static ReadingTitle? fromBangumi(BangumiSubject subject, String display) {
    if (subject.type != 1 ||
        subject.id <= 0 ||
        subject.nsfw ||
        subject.locked) {
      return null;
    }
    final names = _titles([subject.name, subject.nameCn, ...subject.aliases]);
    if (names.isEmpty) return null;
    return ReadingTitle(
      name: names.contains(display) ? display : names.first,
      names: names,
      format: switch (subject.platform) {
        '漫画' => ReadingFormat.manga,
        '小说' || '轻小说' => ReadingFormat.novel,
        _ => ReadingFormat.book,
      },
      edition: _edition(subject),
      bangumiId: subject.id,
    );
  }

  static ReadingTitle? fromAniList(AniListMediaInfo media, String display) {
    if (!media.isManga || media.id <= 0 || media.isAdult) return null;
    final names = _titles([
      media.nativeTitle,
      media.englishTitle,
      media.romajiTitle,
      media.preferredTitle,
      ...media.details.synonyms,
    ]);
    if (names.isEmpty) return null;
    return ReadingTitle(
      name: names.contains(display) ? display : names.first,
      names: names,
      format: switch (media.format) {
        'MANGA' || 'ONE_SHOT' => ReadingFormat.manga,
        'NOVEL' => ReadingFormat.novel,
        _ => ReadingFormat.book,
      },
      aniListId: media.id,
      malId: (media.idMal ?? 0) > 0 ? media.idMal : null,
    );
  }
}
