import 'package:shiori/data/anilist/anilist_link.dart';
import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/data/bangumi/bangumi_models.dart';
import 'package:shiori/data/bangumi_bridge.dart';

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
    this.animeHint = false,
  });

  final String name;
  final List<String> names;
  final ReadingFormat format;
  final int? aniListId, malId, bangumiId;
  final bool animeHint;

  /// Keep IDs and alternate titles when the reader chooses a translation.
  ReadingTitle withName(String value) => names.contains(value) && value != name
      ? ReadingTitle(
          name: value,
          names: names,
          format: format,
          aniListId: aniListId,
          malId: malId,
          bangumiId: bangumiId,
          animeHint: animeHint,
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

  /// Build a search hint from a public Bangumi anime page so readers can
  /// check MangaUpdates adaptation cutoffs without treating it as a book ID.
  static ReadingTitle? sourceHintFromBangumi(
    BangumiSubject subject,
    String display,
  ) {
    if (subject.type != 2 ||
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
      bangumiId: subject.id,
      animeHint: true,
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

  /// Build a search hint from a public AniList anime page for looking up the
  /// corresponding source manga/novel and adaptation range.
  static ReadingTitle? sourceHintFromAniList(
    AniListMediaInfo media,
    String display,
  ) {
    if (media.isManga || media.id <= 0 || media.isAdult) return null;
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
      aniListId: media.id,
      malId: (media.idMal ?? 0) > 0 ? media.idMal : null,
      animeHint: true,
    );
  }
}
