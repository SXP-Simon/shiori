import 'dart:convert';

import 'package:html/dom.dart';
import 'package:html/parser.dart' as html_parser;

import 'package:shiori/models/anime_models.dart';

/// Pure HTML and JSON parser for https://9anime.ms.
class NineAnimeParser {
  const NineAnimeParser();

  static const String baseUrl = 'https://9anime.ms';

  static String resolveUrl(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      return trimmed;
    }
    if (trimmed.startsWith('//')) {
      return 'https:$trimmed';
    }
    return Uri.parse(baseUrl).resolve(trimmed).toString();
  }

  static String slugFromUrl(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.pathSegments.isEmpty) {
      return url.replaceAll(RegExp(r'^/+|/+$'), '');
    }
    for (var i = uri.pathSegments.length - 1; i >= 0; i--) {
      final seg = uri.pathSegments[i].trim();
      if (seg.isNotEmpty) return seg;
    }
    return '';
  }

  HomeFeed parseHomeHtml(String html) {
    final doc = html_parser.parse(html);

    // 1. Featured Bento Tiles
    final featured = <AnimeCardItem>[];
    for (final tile in doc.querySelectorAll(
      'section.ix-bento article.ix-bento__tile',
    )) {
      final img = tile.querySelector('img');
      final backdropRaw = _imgSrc(img);
      final posterRaw = img?.attributes['data-ix-alt']?.trim() ?? '';
      final backdropUrl = resolveUrl(backdropRaw);
      final posterUrl = posterRaw.isNotEmpty
          ? resolveUrl(posterRaw)
          : backdropUrl;

      final linkEl =
          tile.querySelector('a.ix-bento__hit') ??
          tile.querySelector('h2 a') ??
          tile.querySelector('a[href*="/info/"]');
      final infoUrl = resolveUrl(linkEl?.attributes['href'] ?? '');

      final flipEl =
          tile.querySelector('.ix-flip') ??
          tile.querySelector('h2 a') ??
          tile.querySelector('h2');
      final titles = _extractTitles(flipEl);

      final watchEl =
          tile.querySelector('a.ix-btn.pri') ??
          tile.querySelector('a[href*="watch-"]');
      final directWatchUrl = resolveUrl(watchEl?.attributes['href'] ?? '');

      final epText = _cleanText(tile.querySelector('.ep')?.text);
      final subCount = _parseInt(tile.querySelector('.tg i.s')?.text);
      final dubCount = _parseInt(tile.querySelector('.tg i.d')?.text);
      final meta = _cleanText(tile.querySelector('small')?.text);
      final ref = tile.attributes['data-deck-ref']?.trim() ?? '';

      if (infoUrl.isEmpty && titles.en.isEmpty) continue;
      featured.add(
        AnimeCardItem(
          slug: slugFromUrl(infoUrl),
          infoUrl: infoUrl,
          enTitle: titles.en,
          jpTitle: titles.jp,
          posterUrl: posterUrl,
          backdropUrl: backdropUrl,
          latestEp: epText,
          subCount: subCount,
          dubCount: dubCount,
          meta: meta,
          directWatchUrl: directWatchUrl,
          ref: ref,
        ),
      );
    }

    // 2. Fresh Releases
    final fresh = <AnimeCardItem>[];
    for (final card in doc.querySelectorAll(
      'section[data-ix-fresh] article.ix-card',
    )) {
      final parsed = _parseCardElement(card);
      if (parsed != null) fresh.add(parsed);
    }

    // 3. Top 10 Week & All
    final topWeek = _parseBoard(doc.querySelector('[data-ix-board="week"]'));
    final topAll = _parseBoard(doc.querySelector('[data-ix-board="all"]'));

    return HomeFeed(
      featured: featured,
      fresh: fresh,
      topWeek: topWeek,
      topAll: topAll,
    );
  }

  List<AnimeCardItem> parseCardListHtml(String html) {
    final doc = html_parser.parse(html);
    var cards = doc.querySelectorAll('main article.ix-card');
    if (cards.isEmpty) {
      cards = doc.querySelectorAll('article.ix-card');
    }

    final results = <AnimeCardItem>[];
    for (final card in cards) {
      final parsed = _parseCardElement(card);
      if (parsed != null) results.add(parsed);
    }
    return results;
  }

  List<ScheduleEntry> parseScheduleJson(String jsonStr, String dateJst) {
    final trimmed = jsonStr.trim();
    if (trimmed.isEmpty) return const [];

    final decoded = jsonDecode(trimmed);
    final List<dynamic> list;
    if (decoded is List) {
      list = decoded;
    } else if (decoded is Map) {
      final items =
          decoded['items'] ??
          decoded['data'] ??
          decoded['schedule'] ??
          const [];
      list = items is List ? items : const [];
    } else {
      return const [];
    }

    final entries = <ScheduleEntry>[];
    for (final raw in list) {
      if (raw is! Map) continue;
      final map = Map<String, dynamic>.from(raw);
      final timeJst = (map['time'] ?? '').toString().trim();
      final title = (map['title'] ?? '').toString().trim();
      final enTitle = (map['english_title'] ?? '').toString().trim();
      final jpTitle = (map['romaji_title'] ?? '').toString().trim();
      final episode = (map['episode'] ?? '').toString().trim();
      final url = resolveUrl((map['url'] ?? '').toString());
      final poster = resolveUrl((map['poster'] ?? '').toString());
      final ref = (map['ref'] ?? '').toString().trim();

      final effectiveEn = enTitle.isNotEmpty
          ? enTitle
          : (title.isNotEmpty ? title : jpTitle);
      final effectiveJp = jpTitle.isNotEmpty ? jpTitle : effectiveEn;

      if (effectiveEn.isEmpty && url.isEmpty) continue;

      entries.add(
        ScheduleEntry(
          timeJst: timeJst,
          dateJst: dateJst,
          airingAtUtc: _parseJstDateTime(dateJst, timeJst),
          enTitle: effectiveEn,
          jpTitle: effectiveJp,
          episode: episode,
          infoUrl: url,
          posterUrl: poster,
          ref: ref,
        ),
      );
    }

    return entries;
  }

  List<ScheduleEntry> parseScheduleHtml(String html, String dateJst) {
    final doc = html_parser.parse(html);
    final rows = doc.querySelectorAll('#ix-cal-list .ix-srow');
    final entries = <ScheduleEntry>[];

    for (final row in rows) {
      final timeJst = _cleanText(
        row.querySelector('time')?.text ??
            row.querySelector('.ix-srow__t')?.text ??
            row.querySelector('b')?.text,
      );
      final link =
          row.querySelector('a[href*="/info/"]') ??
          row.querySelector('a[href]');
      final infoUrl = resolveUrl(link?.attributes['href'] ?? '');

      final flip = row.querySelector('.ix-flip') ?? link;
      final titles = _extractTitles(flip);
      final poster = resolveUrl(_imgSrc(row.querySelector('img')));
      final episode = _cleanText(
        row.querySelector('.ep')?.text ??
            row.querySelector('.ix-srow__ep')?.text ??
            row.querySelector('small')?.text,
      );
      final ref = row.attributes['data-deck-ref']?.trim() ?? '';

      if (titles.en.isEmpty && infoUrl.isEmpty) continue;

      entries.add(
        ScheduleEntry(
          timeJst: timeJst,
          dateJst: dateJst,
          airingAtUtc: _parseJstDateTime(dateJst, timeJst),
          enTitle: titles.en,
          jpTitle: titles.jp,
          episode: episode,
          infoUrl: infoUrl,
          posterUrl: poster,
          ref: ref,
        ),
      );
    }

    return entries;
  }

  AnimeDetail parseDetailHtml(String html, String infoUrl) {
    final doc = html_parser.parse(html);
    final resolvedInfoUrl = resolveUrl(infoUrl);

    final backdropUrl = resolveUrl(_imgSrc(doc.querySelector('.ix-cover img')));
    final posterUrl = resolveUrl(
      _imgSrc(
        doc.querySelector('.ix-poster img'),
      ).ifEmpty(() => _imgSrc(doc.querySelector('.ix-cover img'))),
    );

    final titleEl = doc.querySelector('h1.ix-flip') ?? doc.querySelector('h1');
    final titles = _extractTitles(titleEl);
    final altTitle = _cleanText(doc.querySelector('p.ix-alt')?.text);

    // Meta tags (.ix-meta .ix-tag)
    String type = '';
    String year = '';
    String aired = '';
    String season = '';
    String episodesCount = '';
    String score = '';
    String status = '';
    String rated = '';
    String duration = '';
    String romajiTitle = '';
    String nativeTitle = '';
    final studios = <String>[];
    final seenStudios = <String>{};
    String malUrl = '';
    int? malId;
    String anilistUrl = '';
    int? anilistId;
    final extraFacts = <String, String>{};
    int subCount = 0;
    int dubCount = 0;

    for (final tag in doc.querySelectorAll('.ix-meta .ix-tag')) {
      final text = _cleanText(tag.text);
      if (text.isEmpty) continue;
      final classes = tag.classes;
      if (classes.contains('s') || text.toUpperCase().startsWith('SUB')) {
        subCount = _parseInt(text);
      } else if (classes.contains('d') ||
          text.toUpperCase().startsWith('DUB')) {
        dubCount = _parseInt(text);
      } else if (RegExp(r'^\d{4}$').hasMatch(text)) {
        year = text;
      } else if (text.toLowerCase().startsWith('score ')) {
        final s = text.substring(6).trim();
        if (s.isNotEmpty && score.isEmpty) score = s;
      } else if (RegExp(r'^\d+(\.\d+)?$').hasMatch(text) && score.isEmpty) {
        score = text;
      } else if (type.isEmpty &&
          const {
            'SERIES',
            'TV',
            'MOVIE',
            'OVA',
            'ONA',
            'SPECIAL',
            'MUSIC',
          }.contains(text.toUpperCase())) {
        type = text;
      } else if (status.isEmpty &&
          const {
            'COMPLETE',
            'COMPLETED',
            'AIRING',
            'ONGOING',
            'UPCOMING',
          }.contains(text.toUpperCase())) {
        status = text;
      }
    }

    // Facts dl (#ix-t-about dl.ix-facts)
    final factsDl =
        doc.querySelector('#ix-t-about dl.ix-facts') ??
        doc.querySelector('dl.ix-facts');
    if (factsDl != null) {
      final dts = factsDl.querySelectorAll('dt');
      final dds = factsDl.querySelectorAll('dd');
      final count = dts.length < dds.length ? dts.length : dds.length;
      for (var i = 0; i < count; i++) {
        final rawKey = _cleanText(dts[i].text);
        final key = rawKey.toLowerCase();
        final dd = dds[i];
        final val = _cleanText(dd.text);
        if (val.isEmpty) continue;

        if (key.contains('type') || key.contains('format')) {
          if (type.isEmpty) type = val;
        } else if (key.contains('status')) {
          status = val;
        } else if (key == 'length' ||
            key.contains('duration') ||
            key.contains('runtime')) {
          if (duration.isEmpty) duration = val;
        } else if (key.contains('score')) {
          final numMatch = RegExp(r'(\d+(?:\.\d+)?)').firstMatch(val);
          score = numMatch?.group(1) ?? val;
        } else if (key == 'rated' || key.contains('rating')) {
          final lowerVal = val.toLowerCase();
          if (lowerVal != 'none' &&
              lowerVal != 'n/a' &&
              lowerVal != 'unknown' &&
              lowerVal != '-') {
            rated = val;
          }
        } else if (key.contains('aired') || key.contains('released')) {
          aired = val;
          if (year.isEmpty) {
            final ym = RegExp(r'\b(19|20)\d{2}\b').firstMatch(val);
            if (ym != null) year = ym.group(0)!;
          }
        } else if (key.contains('season') || key.contains('premiered')) {
          season = val;
          if (year.isEmpty) {
            final ym = RegExp(r'\b(19|20)\d{2}\b').firstMatch(val);
            if (ym != null) year = ym.group(0)!;
          }
        } else if (key == 'episodes' || key.contains('episode')) {
          episodesCount = val;
        } else if (key.contains('studio')) {
          final links = dd.querySelectorAll('a');
          if (links.isNotEmpty) {
            for (final a in links) {
              final s = _cleanText(a.text);
              if (s.isNotEmpty && seenStudios.add(s.toLowerCase())) {
                studios.add(s);
              }
            }
          } else if (seenStudios.add(val.toLowerCase())) {
            studios.add(val);
          }
        } else if (key.contains('japanese')) {
          final romajiLink = dd.querySelector('a');
          final muteSpan = dd.querySelector('.ix-mute');
          final r = _cleanText(romajiLink?.text);
          final n = _cleanText(muteSpan?.text);
          if (r.isNotEmpty) romajiTitle = r;
          if (n.isNotEmpty) nativeTitle = n;
          if (romajiTitle.isEmpty && nativeTitle.isEmpty) {
            nativeTitle = val;
          }
        } else if (key.contains('elsewhere') || key.contains('links')) {
          for (final a in dd.querySelectorAll('a[href]')) {
            final href = resolveUrl(a.attributes['href'] ?? '');
            final lower = href.toLowerCase();
            if (lower.contains('myanimelist.net/anime/')) {
              malUrl = href;
              final m = RegExp(r'/anime/(\d+)').firstMatch(href);
              if (m != null) malId = int.tryParse(m.group(1)!);
            } else if (lower.contains('anilist.co/anime/')) {
              anilistUrl = href;
              final m = RegExp(r'/anime/(\d+)').firstMatch(href);
              if (m != null) anilistId = int.tryParse(m.group(1)!);
            }
          }
        } else if (!key.contains('genre')) {
          extraFacts[rawKey] = val;
        }
      }
    }

    // Fallback: scan entire page for external MAL / AniList links if Elsewhere missed
    if (anilistUrl.isEmpty) {
      final alLink = doc.querySelector('a[href*="anilist.co/anime/"]');
      if (alLink != null) {
        anilistUrl = resolveUrl(alLink.attributes['href'] ?? '');
        final m = RegExp(r'/anime/(\d+)').firstMatch(anilistUrl);
        if (m != null) anilistId = int.tryParse(m.group(1)!);
      }
    }
    if (malUrl.isEmpty) {
      final malLink = doc.querySelector('a[href*="myanimelist.net/anime/"]');
      if (malLink != null) {
        malUrl = resolveUrl(malLink.attributes['href'] ?? '');
        final m = RegExp(r'/anime/(\d+)').firstMatch(malUrl);
        if (m != null) malId = int.tryParse(m.group(1)!);
      }
    }

    final synopsis = _cleanText(
      doc.querySelector('#ix-t-about .ix-story')?.text ??
          doc.querySelector('.ix-story')?.text,
    );

    // Genres — strictly scoped to #ix-t-about / dl.ix-facts so we never
    // accidentally scrape the site-wide footer or nav genre directory.
    final genres = <String>[];
    final seenGenres = <String>{};
    final genreScope = factsDl ?? doc.querySelector('#ix-t-about');
    if (genreScope != null) {
      for (final g in genreScope.querySelectorAll('a[href*="/genre/"]')) {
        final text = _cleanText(g.text);
        if (text.isNotEmpty && seenGenres.add(text.toLowerCase())) {
          genres.add(text);
        }
      }
    }

    // Episodes (#ix-t-eps a.ix-ep)
    final episodes = <EpisodeItem>[];
    var epElements = doc.querySelectorAll('#ix-t-eps a.ix-ep');
    if (epElements.isEmpty) {
      epElements = doc.querySelectorAll('a.ix-ep');
    }
    for (final epEl in epElements) {
      final watchHref = resolveUrl(epEl.attributes['href'] ?? '');
      if (watchHref.isEmpty) continue;

      final epNumAttr = epEl.attributes['data-ep'] ?? '';
      final parsedEp = int.tryParse(epNumAttr.trim()) ?? _parseInt(epEl.text);
      final number = parsedEp > 0 ? parsedEp : episodes.length + 1;
      final rawName = (epEl.attributes['data-name'] ?? '').trim();
      final title = rawName.isNotEmpty ? rawName : 'Episode $number';
      final hasSub =
          epEl.querySelector('.ix-tag.s') != null ||
          epEl.querySelector('i.s') != null ||
          epEl.querySelector('.ix-tag.d') == null;
      final hasDub =
          epEl.querySelector('.ix-tag.d') != null ||
          epEl.querySelector('i.d') != null;

      episodes.add(
        EpisodeItem(
          number: number,
          title: title,
          watchUrl: watchHref,
          hasSub: hasSub,
          hasDub: hasDub,
        ),
      );
    }

    // Fallback sub/dub counts if meta didn't provide them
    if (subCount == 0 && episodes.isNotEmpty) {
      subCount = episodes.where((e) => e.hasSub).length;
    }
    if (dubCount == 0 && episodes.isNotEmpty) {
      dubCount = episodes.where((e) => e.hasDub).length;
    }

    // Watch order (#ix-t-order tbody tr)
    final watchOrder = <SeasonOrderItem>[];
    final orderRows = doc.querySelectorAll('#ix-t-order tbody tr');
    for (var i = 0; i < orderRows.length; i++) {
      final row = orderRows[i];
      final link =
          row.querySelector('a[href*="/info/"]') ??
          row.querySelector('a[href]');
      final rowUrl = resolveUrl(link?.attributes['href'] ?? '');
      final rowTitle = _cleanText(
        row.querySelector('.ix-flip')?.attributes['data-ix-en'] ??
            row.querySelector('.ix-flip')?.text ??
            link?.text,
      );
      if (rowTitle.isEmpty && rowUrl.isEmpty) continue;

      final rowPoster = resolveUrl(_imgSrc(row.querySelector('img')));
      final cells = row.querySelectorAll('td');
      final parsedOrder = _parseInt(cells.isNotEmpty ? cells.first.text : '');
      final orderNum = parsedOrder > 0 ? parsedOrder : i + 1;

      String rowType = '';
      String rowYear = '';
      String rowEps = '';
      for (final cell in cells) {
        final ct = _cleanText(cell.text);
        if (ct.isEmpty) continue;
        if (rowYear.isEmpty && RegExp(r'^(19|20)\d{2}$').hasMatch(ct)) {
          rowYear = ct;
        } else if (rowType.isEmpty &&
            const {
              'TV',
              'MOVIE',
              'OVA',
              'ONA',
              'SPECIAL',
              'MUSIC',
            }.contains(ct.toUpperCase())) {
          rowType = ct.toUpperCase();
        } else if (rowEps.isEmpty &&
            RegExp(r'^\d+\s*ep', caseSensitive: false).hasMatch(ct)) {
          rowEps = ct;
        }
      }

      final isCurrent =
          row.classes.contains('is-now') ||
          row.classes.contains('current') ||
          row.classes.contains('active') ||
          (rowUrl.isNotEmpty &&
              slugFromUrl(rowUrl) == slugFromUrl(resolvedInfoUrl));

      watchOrder.add(
        SeasonOrderItem(
          order: orderNum,
          title: rowTitle,
          infoUrl: rowUrl,
          posterUrl: rowPoster,
          type: rowType,
          year: rowYear,
          episodes: rowEps,
          isCurrent: isCurrent,
        ),
      );
    }

    // Similar (#ix-t-similar article.ix-card)
    final similar = <AnimeCardItem>[];
    for (final card in doc.querySelectorAll('#ix-t-similar article.ix-card')) {
      final parsed = _parseCardElement(card);
      if (parsed != null) similar.add(parsed);
    }

    return AnimeDetail(
      slug: slugFromUrl(resolvedInfoUrl),
      infoUrl: resolvedInfoUrl,
      enTitle: titles.en,
      jpTitle: titles.jp,
      altTitle: altTitle,
      nativeTitle: nativeTitle,
      romajiTitle: romajiTitle,
      posterUrl: posterUrl,
      backdropUrl: backdropUrl,
      synopsis: synopsis,
      type: type,
      year: year,
      aired: aired,
      season: season,
      episodesCount: episodesCount,
      score: score,
      status: status,
      rated: rated,
      duration: duration,
      studios: studios,
      malUrl: malUrl,
      malId: malId,
      anilistUrl: anilistUrl,
      anilistId: anilistId,
      extraFacts: extraFacts,
      subCount: subCount,
      dubCount: dubCount,
      genres: genres,
      episodes: episodes,
      watchOrder: watchOrder,
      similar: similar,
    );
  }

  List<AnimeCardItem> _parseBoard(Element? board) {
    if (board == null) return const [];
    final items = <AnimeCardItem>[];

    // Rank 1 (.ix-p1)
    final p1 = board.querySelector('.ix-p1');
    if (p1 != null) {
      final parsed = _parseRankItem(p1, defaultRank: 1);
      if (parsed != null) items.add(parsed);
    }

    // Ranks 2..10 (ol.ix-prs li.ix-pr)
    final rows = board.querySelectorAll('ol.ix-prs li.ix-pr');
    for (var i = 0; i < rows.length; i++) {
      final parsed = _parseRankItem(rows[i], defaultRank: i + 2);
      if (parsed != null) items.add(parsed);
    }

    return items;
  }

  AnimeCardItem? _parseRankItem(Element el, {required int defaultRank}) {
    final link =
        el.querySelector('a[href*="/info/"]') ?? el.querySelector('a[href]');
    final infoUrl = resolveUrl(link?.attributes['href'] ?? '');
    final flip =
        el.querySelector('.ix-flip') ??
        el.querySelector('h3 a') ??
        el.querySelector('h4 a') ??
        link;
    final titles = _extractTitles(flip);
    if (infoUrl.isEmpty && titles.en.isEmpty) return null;

    final posterUrl = resolveUrl(_imgSrc(el.querySelector('img')));
    final epText = _cleanText(el.querySelector('.ep')?.text);
    final subCount = _parseInt(
      el.querySelector('.tg i.s')?.text ?? el.querySelector('i.s')?.text,
    );
    final dubCount = _parseInt(
      el.querySelector('.tg i.d')?.text ?? el.querySelector('i.d')?.text,
    );
    final meta = _cleanText(el.querySelector('small')?.text);
    final ref = el.attributes['data-deck-ref']?.trim() ?? '';

    return AnimeCardItem(
      slug: slugFromUrl(infoUrl),
      infoUrl: infoUrl,
      enTitle: titles.en,
      jpTitle: titles.jp,
      posterUrl: posterUrl,
      latestEp: epText,
      subCount: subCount,
      dubCount: dubCount,
      meta: meta,
      rank: defaultRank,
      ref: ref,
    );
  }

  AnimeCardItem? _parseCardElement(Element card) {
    final posterUrl = resolveUrl(
      _imgSrc(
        card.querySelector('.ix-card__art img') ?? card.querySelector('img'),
      ),
    );
    final latestEp = _cleanText(card.querySelector('.ep')?.text);
    final subCount = _parseInt(card.querySelector('.tg i.s')?.text);
    final dubCount = _parseInt(card.querySelector('.tg i.d')?.text);

    final link =
        card.querySelector('.ix-card__name a[href]') ??
        card.querySelector('a.ix-card__hit[href]') ??
        card.querySelector('h3 a[href]') ??
        card.querySelector('a[href*="/info/"]');
    final infoUrl = resolveUrl(link?.attributes['href'] ?? '');

    final flip =
        card.querySelector('.ix-flip') ??
        card.querySelector('.ix-card__name a') ??
        card.querySelector('h3 a') ??
        link;
    final titles = _extractTitles(flip);

    if (infoUrl.isEmpty && titles.en.isEmpty) return null;

    final meta = _cleanText(card.querySelector('small')?.text);
    final ref = card.attributes['data-deck-ref']?.trim() ?? '';

    return AnimeCardItem(
      slug: slugFromUrl(infoUrl),
      infoUrl: infoUrl,
      enTitle: titles.en,
      jpTitle: titles.jp,
      posterUrl: posterUrl,
      latestEp: latestEp,
      subCount: subCount,
      dubCount: dubCount,
      meta: meta,
      ref: ref,
    );
  }

  static ({String en, String jp}) _extractTitles(Element? el) {
    if (el == null) return (en: '', jp: '');
    final dataEn = _cleanText(el.attributes['data-ix-en']);
    final dataJp = _cleanText(el.attributes['data-ix-jp']);
    final text = _cleanText(el.text);

    final en = dataEn.isNotEmpty ? dataEn : (text.isNotEmpty ? text : dataJp);
    final jp = dataJp.isNotEmpty ? dataJp : en;
    return (en: en, jp: jp);
  }

  static String _imgSrc(Element? img) {
    if (img == null) return '';
    for (final attr in const [
      'src',
      'data-src',
      'data-original',
      'data-lazy-src',
    ]) {
      final v = img.attributes[attr]?.trim();
      if (v != null && v.isNotEmpty && !v.startsWith('data:')) {
        return v;
      }
    }
    return '';
  }

  static String _cleanText(String? raw) {
    if (raw == null) return '';
    return raw.replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  static int _parseInt(String? raw) {
    if (raw == null) return 0;
    final m = RegExp(r'\d+').firstMatch(raw);
    return m == null ? 0 : (int.tryParse(m.group(0)!) ?? 0);
  }

  static DateTime _parseJstDateTime(String dateJst, String timeJst) {
    final timeMatch = RegExp(r'(\d{1,2}):(\d{2})').firstMatch(timeJst);
    final hh = timeMatch != null ? timeMatch.group(1)!.padLeft(2, '0') : '00';
    final mm = timeMatch != null ? timeMatch.group(2)! : '00';
    final parsed = DateTime.tryParse('${dateJst}T$hh:$mm:00+09:00');
    if (parsed != null) return parsed.toUtc();
    return DateTime.now().toUtc();
  }
}

extension _StringExt on String {
  String ifEmpty(String Function() fallback) => isEmpty ? fallback() : this;
}
