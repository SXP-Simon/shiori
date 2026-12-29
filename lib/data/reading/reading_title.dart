import 'package:shiori/data/anilist/anilist_link.dart';
import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/data/bangumi/bangumi_models.dart';
import 'package:shiori/data/bangumi_bridge.dart';
import 'package:shiori/data/title_index.dart';

/// A book without a more specific format can come from an offline bookmark.
enum ReadingFormat { manga, novel, book }

/// Public catalog metadata only. A title is a search hint, never proof that
/// two editions or their reading progress correspond.
class ReadingTitle {
  const ReadingTitle({
    required this.name,
    required this.names,
    this.format = ReadingFormat.book,
    this.aniListId,
    this.malId,
    this.bangumiId,
    this.sameNameAnimeIds = const {},
  });

  final String name;
  final List<String> names;
  final ReadingFormat format;
  final int? aniListId, malId, bangumiId;
  final Set<int> sameNameAnimeIds;
  static final _han = RegExp(r'[\u3400-\u9fff]');
  // A regional alias can lose a season or a side-story qualifier. Keep the
  // existing primary title in these cases instead of guessing a shorter one.
  static final _edition = RegExp(
    r'第\s*[0-9０-９一二三四五六七八九十]+\s*(?:[季期卷巻]|クール)|'
    r'外[传傳伝]|番外|[剧劇][场場]版|\b(?:ova|oad|s(?:eason\s*)?\d+)\b',
    caseSensitive: false,
  );

  /// Local search suggestions only. Never look up a book or MAL ID in the
  /// anime index, or send an inferred translation to another provider.
  Future<List<String>?> relatedAnimeTranslations(TitleIndex index) async {
    if (format != ReadingFormat.novel ||
        aniListId == null ||
        names.isEmpty ||
        sameNameAnimeIds.isEmpty) {
      return null;
    }
    await index.prepare();
    final primary = <String>{}, regional = <String>{};
    for (final id in sameNameAnimeIds) {
      if (id <= 0 || id == aniListId) continue;
      final row = index.peek(aniList: id);
      if (row == null || row.aniList != id || row.nameNative != names.first) {
        continue;
      }
      final name = row.nameCn.trim();
      if (!validQuery(name) || !_han.hasMatch(name)) continue;
      primary.add(name);
      final alternative = row.nameHant.trim();
      if (alternative != name &&
          _han.hasMatch(alternative) &&
          validQuery(alternative) &&
          ![name, row.nameNative, alternative].any(_edition.hasMatch)) {
        regional.add(alternative);
      }
    }
    if (primary.length != 1 || regional.length > 1) return null;
    return [primary.single, ...regional];
  }

  /// Keep IDs and alternate titles when the reader chooses a translation.
  ReadingTitle withName(String value) => names.contains(value) && value != name
      ? ReadingTitle(
          name: value,
          names: names,
          format: format,
          aniListId: aniListId,
          malId: malId,
          bangumiId: bangumiId,
          sameNameAnimeIds: sameNameAnimeIds,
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
      sameNameAnimeIds:
          media.format == 'NOVEL' && names.first == media.nativeTitle
          ? Set.unmodifiable({
              for (final item in media.relations)
                if (item.kind == AniListKind.anime &&
                    item.id > 0 &&
                    item.id != media.id &&
                    item.animeNativeTitle == media.nativeTitle &&
                    (item.relationType == 'ADAPTATION' ||
                        item.relationType == 'SOURCE'))
                  item.id,
            })
          : const {},
      malId: (media.idMal ?? 0) > 0 ? media.idMal : null,
    );
  }
}
