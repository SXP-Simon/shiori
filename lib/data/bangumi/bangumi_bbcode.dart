import 'dart:ui' show Color;

/// Alignment for a BBCode paragraph block.
enum BgmAlign { start, center, end }

/// Immutable inline text styling accumulated from BBCode tags.
class BgmTextStyle {
  const BgmTextStyle({
    this.bold = false,
    this.italic = false,
    this.underline = false,
    this.strike = false,
    this.color,
    this.fontSize,
  });

  final bool bold;
  final bool italic;
  final bool underline;
  final bool strike;
  final Color? color;
  final double? fontSize;

  BgmTextStyle copyWith({
    bool? bold,
    bool? italic,
    bool? underline,
    bool? strike,
    Color? Function()? color,
    double? Function()? fontSize,
  }) => BgmTextStyle(
    bold: bold ?? this.bold,
    italic: italic ?? this.italic,
    underline: underline ?? this.underline,
    strike: strike ?? this.strike,
    color: color != null ? color() : this.color,
    fontSize: fontSize != null ? fontSize() : this.fontSize,
  );
}

sealed class BgmInline {
  const BgmInline({required this.spoilerGroup});

  /// `0` when outside `[mask]`/`[spoiler]`, otherwise the 1-based top-level
  /// spoiler group index so each spoiler can be revealed independently or via
  /// the post-level toggle.
  final int spoilerGroup;
}

class BgmTextInline extends BgmInline {
  const BgmTextInline(
    this.text, {
    this.style = const BgmTextStyle(),
    this.url,
    this.mention,
    super.spoilerGroup = 0,
  });

  final String text;
  final BgmTextStyle style;
  final String? url;
  final String? mention;
}

class BgmSmileyInline extends BgmInline {
  const BgmSmileyInline({
    required this.id,
    required this.raw,
    required this.url,
    super.spoilerGroup = 0,
  });

  final int id;
  final String raw;
  final String url;
}

sealed class BgmBbBlock {
  const BgmBbBlock({
    this.quoteDepth = 0,
    this.quoteAuthor,
    this.spoilerGroup = 0,
  });

  final int quoteDepth;
  final String? quoteAuthor;
  final int spoilerGroup;
}

class BgmParagraphBlock extends BgmBbBlock {
  const BgmParagraphBlock({
    required this.inlines,
    this.align = BgmAlign.start,
    super.quoteDepth = 0,
    super.quoteAuthor,
    super.spoilerGroup = 0,
  });

  final List<BgmInline> inlines;
  final BgmAlign align;
}

class BgmCodeBlock extends BgmBbBlock {
  const BgmCodeBlock(this.code, {super.quoteDepth = 0, super.spoilerGroup = 0});

  final String code;
}

class BgmImageBlock extends BgmBbBlock {
  const BgmImageBlock({
    required this.url,
    this.width,
    this.height,
    super.quoteDepth = 0,
    super.spoilerGroup = 0,
  });

  final String url;
  final double? width;
  final double? height;
}

class BgmDividerBlock extends BgmBbBlock {
  const BgmDividerBlock({super.quoteDepth = 0, super.spoilerGroup = 0});
}

class BgmBbcodeDocument {
  const BgmBbcodeDocument({
    required this.blocks,
    required this.hasSpoilers,
    required this.imageCount,
    required this.visiblePlainLength,
    required this.visibleLineBreaks,
  });

  final List<BgmBbBlock> blocks;
  final bool hasSpoilers;
  final int imageCount;
  final int visiblePlainLength;
  final int visibleLineBreaks;

  bool get isEmpty => blocks.isEmpty;
}

/// Validates and normalizes a Bangumi BBCode URL.
///
/// Rewrites official `bgm.tv` / `bangumi.tv` / `chii.in` image & smiley URLs
/// onto `https://lain.bgm.tv/...` so Mainland users automatically route them
/// through `BangumiTransport` (ECH + custom image mirror).
String? bangumiMarkupUrl(
  String? raw, {
  bool image = false,
  bool photo = false,
}) {
  var value = raw?.trim() ?? '';
  if (value.isEmpty ||
      value.length > 4096 ||
      value.contains(r'\') ||
      _controlChars.hasMatch(value)) {
    return null;
  }
  if (photo &&
      !value.contains('://') &&
      !value.startsWith('//') &&
      !value.startsWith('/')) {
    final cleaned = value.replaceFirst(RegExp(r'^/+'), '');
    if (cleaned.isEmpty || cleaned.contains('..')) return null;
    value = 'https://lain.bgm.tv/pic/photo/l/$cleaned';
  } else if (value.startsWith('//')) {
    value = 'https:$value';
  } else if (value.startsWith('/')) {
    if (image && (value.startsWith('/pic/') || value.startsWith('/img/'))) {
      value = 'https://lain.bgm.tv$value';
    } else {
      value = 'https://bgm.tv$value';
    }
  }
  final uri = Uri.tryParse(value);
  if (uri == null ||
      (uri.scheme != 'https' && uri.scheme != 'http') ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty) {
    return null;
  }
  final host = uri.host.toLowerCase();
  if (image) {
    if (!host.contains('.') ||
        host.endsWith('.local') ||
        host.endsWith('.localhost') ||
        host.endsWith('.internal') ||
        host.endsWith('.lan') ||
        !_publicDomain.hasMatch(host) ||
        (uri.hasPort && uri.port != 443 && uri.port != 80)) {
      return null;
    }
    if ((host == 'bgm.tv' || host == 'bangumi.tv' || host == 'chii.in') &&
        (uri.path.startsWith('/pic/') || uri.path.startsWith('/img/'))) {
      return uri
          .replace(scheme: 'https', host: 'lain.bgm.tv', port: 443)
          .toString();
    }
    if (host == 'lain.bgm.tv' && uri.scheme == 'http') {
      return uri.replace(scheme: 'https', port: 443).toString();
    }
  }
  return uri.toString();
}

/// Resolves a Bangumi emoticon code `(bgmNN)` to its `lain.bgm.tv` image URL.
String? bangumiSmileyUrl(int id) {
  if (id >= 1 && id <= 23) {
    final code = id.toString().padLeft(2, '0');
    final ext = (id == 11 || id == 23) ? 'gif' : 'png';
    return 'https://lain.bgm.tv/img/smiles/bgm/$code.$ext';
  }
  if (id >= 24 && id <= 125) {
    final tv = (id - 23).toString().padLeft(2, '0');
    return 'https://lain.bgm.tv/img/smiles/tv/$tv.gif';
  }
  if (id >= 200 && id <= 238) {
    return 'https://lain.bgm.tv/img/smiles/tv_vs/bgm_$id.png';
  }
  if (id >= 500 && id <= 529) {
    return 'https://lain.bgm.tv/img/smiles/tv_500/bgm_$id.gif';
  }
  return null;
}

/// Parses a CSS hex or named color attribute from `[color=...]`.
Color? parseBgmColor(String? raw) {
  if (raw == null) return null;
  var value = raw.trim().toLowerCase();
  if (value.isEmpty) return null;
  if ((value.startsWith('"') && value.endsWith('"')) ||
      (value.startsWith("'") && value.endsWith("'"))) {
    value = value.substring(1, value.length - 1).trim();
  }
  if (value.startsWith('#')) {
    final hex = value.substring(1);
    if (hex.length == 3 && _hexOnly.hasMatch(hex)) {
      final expanded = '${hex[0]}${hex[0]}${hex[1]}${hex[1]}${hex[2]}${hex[2]}';
      final parsed = int.tryParse(expanded, radix: 16);
      return parsed == null ? null : Color(0xFF000000 | parsed);
    }
    if (hex.length == 6 && _hexOnly.hasMatch(hex)) {
      final parsed = int.tryParse(hex, radix: 16);
      return parsed == null ? null : Color(0xFF000000 | parsed);
    }
    return null;
  }
  return _namedColors[value];
}

final _controlChars = RegExp(r'[\x00-\x1f]');
final _publicDomain = RegExp(r'^[a-z0-9-]+(?:\.[a-z0-9-]+)*\.[a-z]{2,63}$');
final _hexOnly = RegExp(r'^[0-9a-f]+$');

const _namedColors = <String, Color>{
  'red': Color(0xFFD32F2F),
  'crimson': Color(0xFFDC143C),
  'coral': Color(0xFFFF7F50),
  'tomato': Color(0xFFFF6347),
  'orange': Color(0xFFEF6C00),
  'gold': Color(0xFFD4AF37),
  'yellow': Color(0xFFFBC02D),
  'green': Color(0xFF2E7D32),
  'lime': Color(0xFF689F38),
  'olive': Color(0xFF808000),
  'teal': Color(0xFF00796B),
  'cyan': Color(0xFF0097A7),
  'aqua': Color(0xFF00ACC1),
  'blue': Color(0xFF1976D2),
  'navy': Color(0xFF1A237E),
  'indigo': Color(0xFF3949AB),
  'purple': Color(0xFF7B1FA2),
  'violet': Color(0xFF8E24AA),
  'magenta': Color(0xFFC2185B),
  'pink': Color(0xFFD81B60),
  'brown': Color(0xFF6D4C41),
  'maroon': Color(0xFF800000),
  'gray': Color(0xFF757575),
  'grey': Color(0xFF757575),
  'silver': Color(0xFF9E9E9E),
  'black': Color(0xFF212121),
  'white': Color(0xFFFAFAFA),
};

final _tagRe = RegExp(
  r'\[(/?)(mask|spoiler|quote|b|s|del|u|i|size|color|align|center|font|url|photo|img|code|hr)(?:=([^\]\r\n]{0,2048}))?\]',
  caseSensitive: false,
);

final _inlineTokenRe = RegExp(
  r'\(bgm(\d{1,3})\)|https?://[^\s<>\[\]"'
  "'"
  r'（）【】《》，。！？、；：]+|(?<![A-Za-z0-9_@./])@([A-Za-z0-9_]{2,32})\b',
  caseSensitive: false,
);

final _imgDimRe = RegExp(r'^(\d{1,4})(?:[xX,](\d{1,4}))?$');

const _maxCacheEntries = 256;
final _parseCache = <String, BgmBbcodeDocument>{};

/// Parses Bangumi BBCode into a structured block/inline AST with an in-memory
/// LRU cache so scrolling long threads never re-parses the same post.
BgmBbcodeDocument parseBangumiBbcode(String source) {
  final cached = _parseCache.remove(source);
  if (cached != null) {
    _parseCache[source] = cached;
    return cached;
  }
  final parsed = _parseInternal(source);
  _parseCache[source] = parsed;
  while (_parseCache.length > _maxCacheEntries) {
    _parseCache.remove(_parseCache.keys.first);
  }
  return parsed;
}

/// Clears the parsed BBCode cache (useful in tests).
void clearBangumiBbcodeCache() => _parseCache.clear();

String _stripQuotes(String raw) {
  final t = raw.trim();
  if (t.length >= 2 &&
      ((t.startsWith('"') && t.endsWith('"')) ||
          (t.startsWith("'") && t.endsWith("'")))) {
    return t.substring(1, t.length - 1).trim();
  }
  return t;
}

BgmBbcodeDocument _parseInternal(String rawSource) {
  final text = rawSource.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  if (text.trim().isEmpty) {
    return const BgmBbcodeDocument(
      blocks: [],
      hasSpoilers: false,
      imageCount: 0,
      visiblePlainLength: 0,
      visibleLineBreaks: 0,
    );
  }

  final blocks = <BgmBbBlock>[];
  final runs = <BgmInline>[];
  var quoteDepth = 0;
  final quoteAuthors = <String?>[];
  final alignStack = <BgmAlign>[BgmAlign.start];
  final colorStack = <Color?>[];
  final sizeStack = <double?>[];
  final urlStack = <String?>[];
  final boldCount = <int>[0];
  final italicCount = <int>[0];
  final underlineCount = <int>[0];
  final strikeCount = <int>[0];

  var spoilerDepth = 0;
  var nextSpoilerGroup = 0;
  var currentSpoilerGroup = 0;
  var hasSpoilers = false;
  var imageCount = 0;
  var visiblePlainLength = 0;
  var visibleLineBreaks = 0;

  // Capture modes for raw-body tags (`[code]`, `[img]`, `[photo]`, `[url]` without arg).
  String? captureTag;
  String? captureAttr;
  int captureSpoilerGroup = 0;
  final captureBuffer = StringBuffer();

  BgmTextStyle currentStyle() => BgmTextStyle(
    bold: boldCount[0] > 0,
    italic: italicCount[0] > 0,
    underline: underlineCount[0] > 0,
    strike: strikeCount[0] > 0,
    color: colorStack.isNotEmpty ? colorStack.last : null,
    fontSize: sizeStack.isNotEmpty ? sizeStack.last : null,
  );

  void flushParagraph() {
    if (runs.isEmpty) return;
    // Trim leading/trailing pure whitespace breaks at block boundaries.
    var start = 0;
    var end = runs.length;
    while (start < end) {
      final item = runs[start];
      if (item is BgmTextInline &&
          item.url == null &&
          item.mention == null &&
          item.spoilerGroup == 0 &&
          item.text.trim().isEmpty) {
        start++;
      } else {
        break;
      }
    }
    while (end > start) {
      final item = runs[end - 1];
      if (item is BgmTextInline &&
          item.url == null &&
          item.mention == null &&
          item.spoilerGroup == 0 &&
          item.text.trim().isEmpty) {
        end--;
      } else {
        break;
      }
    }
    if (start >= end) {
      runs.clear();
      return;
    }
    final slice = runs.sublist(start, end);
    final first = slice.first;
    if (first is BgmTextInline && first.url == null && first.mention == null) {
      final trimmed = first.text.replaceFirst(RegExp(r'^\n+'), '');
      if (trimmed.isEmpty && slice.length > 1) {
        slice.removeAt(0);
      } else {
        slice[0] = BgmTextInline(
          trimmed,
          style: first.style,
          spoilerGroup: first.spoilerGroup,
        );
      }
    }
    final last = slice.last;
    if (last is BgmTextInline && last.url == null && last.mention == null) {
      final trimmed = last.text.replaceFirst(RegExp(r'\n+$'), '');
      if (trimmed.isEmpty && slice.length > 1) {
        slice.removeLast();
      } else {
        slice[slice.length - 1] = BgmTextInline(
          trimmed,
          style: last.style,
          spoilerGroup: last.spoilerGroup,
        );
      }
    }
    final author = quoteAuthors.isNotEmpty ? quoteAuthors.last : null;
    if (quoteAuthors.isNotEmpty) {
      quoteAuthors[quoteAuthors.length - 1] = null;
    }
    final blockSpoiler =
        slice.every((e) => e.spoilerGroup != 0) &&
            slice.map((e) => e.spoilerGroup).toSet().length == 1
        ? slice.first.spoilerGroup
        : 0;
    blocks.add(
      BgmParagraphBlock(
        inlines: List<BgmInline>.unmodifiable(slice),
        align: alignStack.last,
        quoteDepth: quoteDepth.clamp(0, 3),
        quoteAuthor: author,
        spoilerGroup: blockSpoiler,
      ),
    );
    runs.clear();
  }

  void appendInlineText(String value) {
    if (value.isEmpty) return;
    final style = currentStyle();
    final activeUrl = urlStack.isNotEmpty ? urlStack.last : null;
    final spoilerGroup = spoilerDepth > 0 ? currentSpoilerGroup : 0;

    if (spoilerGroup == 0) {
      visiblePlainLength += value.length;
      for (var i = 0; i < value.length; i++) {
        if (value.codeUnitAt(i) == 10) visibleLineBreaks++;
      }
    }

    if (activeUrl != null) {
      runs.add(
        BgmTextInline(
          value,
          style: style,
          url: activeUrl,
          spoilerGroup: spoilerGroup,
        ),
      );
      return;
    }

    var cursor = 0;
    for (final m in _inlineTokenRe.allMatches(value)) {
      if (m.start > cursor) {
        runs.add(
          BgmTextInline(
            value.substring(cursor, m.start),
            style: style,
            spoilerGroup: spoilerGroup,
          ),
        );
      }
      final raw = m.group(0)!;
      final bgmCode = m.group(1);
      final mention = m.group(2);
      if (bgmCode != null) {
        final id = int.tryParse(bgmCode);
        final smileyUrl = id == null ? null : bangumiSmileyUrl(id);
        if (id != null && smileyUrl != null) {
          runs.add(
            BgmSmileyInline(
              id: id,
              raw: raw,
              url: smileyUrl,
              spoilerGroup: spoilerGroup,
            ),
          );
        } else {
          runs.add(
            BgmTextInline(raw, style: style, spoilerGroup: spoilerGroup),
          );
        }
      } else if (mention != null) {
        runs.add(
          BgmTextInline(
            raw,
            style: style,
            mention: mention,
            spoilerGroup: spoilerGroup,
          ),
        );
      } else {
        // Bare URL: strip trailing punctuation that isn't part of the URL.
        var urlText = raw;
        var trailing = '';
        while (urlText.isNotEmpty &&
            const {
              '.',
              ',',
              '!',
              '?',
              ';',
              ':',
              ')',
              ']',
            }.contains(urlText[urlText.length - 1])) {
          if (urlText.endsWith(')') &&
              '('.allMatches(urlText).length >=
                  ')'.allMatches(urlText).length) {
            break;
          }
          trailing = '${urlText[urlText.length - 1]}$trailing';
          urlText = urlText.substring(0, urlText.length - 1);
        }
        final normalized = bangumiMarkupUrl(urlText);
        if (normalized != null) {
          runs.add(
            BgmTextInline(
              urlText,
              style: style,
              url: normalized,
              spoilerGroup: spoilerGroup,
            ),
          );
        } else {
          runs.add(
            BgmTextInline(urlText, style: style, spoilerGroup: spoilerGroup),
          );
        }
        if (trailing.isNotEmpty) {
          runs.add(
            BgmTextInline(trailing, style: style, spoilerGroup: spoilerGroup),
          );
        }
      }
      cursor = m.end;
    }
    if (cursor < value.length) {
      runs.add(
        BgmTextInline(
          value.substring(cursor),
          style: style,
          spoilerGroup: spoilerGroup,
        ),
      );
    }
  }

  void finalizeCapture() {
    final kind = captureTag;
    if (kind == null) return;
    final body = captureBuffer.toString();
    final attr = captureAttr;
    final group = captureSpoilerGroup;
    captureTag = null;
    captureAttr = null;
    captureSpoilerGroup = 0;
    captureBuffer.clear();

    if (kind == 'code') {
      flushParagraph();
      final trimmed = body
          .replaceFirst(RegExp(r'^\n'), '')
          .replaceFirst(RegExp(r'\n$'), '');
      if (trimmed.isNotEmpty) {
        blocks.add(
          BgmCodeBlock(
            trimmed,
            quoteDepth: quoteDepth.clamp(0, 3),
            spoilerGroup: group,
          ),
        );
        if (group == 0) {
          visiblePlainLength += trimmed.length;
          visibleLineBreaks += '\n'.allMatches(trimmed).length + 2;
        }
      }
      return;
    }

    if (kind == 'img' || kind == 'photo') {
      final url = bangumiMarkupUrl(body, image: true, photo: kind == 'photo');
      if (url != null) {
        flushParagraph();
        double? w;
        double? h;
        if (attr != null) {
          final dim = _imgDimRe.firstMatch(_stripQuotes(attr));
          if (dim != null) {
            w = double.tryParse(dim.group(1)!);
            if (dim.group(2) != null) h = double.tryParse(dim.group(2)!);
          }
        }
        imageCount++;
        blocks.add(
          BgmImageBlock(
            url: url,
            width: w,
            height: h,
            quoteDepth: quoteDepth.clamp(0, 3),
            spoilerGroup: group,
          ),
        );
      }
      return;
    }

    if (kind == 'url') {
      final normalized = bangumiMarkupUrl(body);
      if (normalized != null) {
        if (group == 0) visiblePlainLength += body.trim().length;
        runs.add(
          BgmTextInline(
            body.trim(),
            style: currentStyle(),
            url: normalized,
            spoilerGroup: group,
          ),
        );
      } else if (body.trim().isNotEmpty) {
        appendInlineText(body);
      }
    }
  }

  var cursor = 0;
  for (final match in _tagRe.allMatches(text)) {
    final chunk = text.substring(cursor, match.start);
    cursor = match.end;
    final ending = match.group(1) == '/';
    final tag = match.group(2)!.toLowerCase();
    final attr = match.group(3);

    if (captureTag != null) {
      if (ending && tag == captureTag) {
        captureBuffer.write(chunk);
        finalizeCapture();
      } else {
        captureBuffer
          ..write(chunk)
          ..write(match.group(0));
      }
      continue;
    }

    appendInlineText(chunk);

    if (tag == 'hr') {
      flushParagraph();
      if (blocks.isEmpty || blocks.last is! BgmDividerBlock) {
        blocks.add(
          BgmDividerBlock(
            quoteDepth: quoteDepth.clamp(0, 3),
            spoilerGroup: spoilerDepth > 0 ? currentSpoilerGroup : 0,
          ),
        );
      }
      continue;
    }

    if (!ending && (tag == 'code' || tag == 'img' || tag == 'photo')) {
      captureTag = tag;
      captureAttr = attr;
      captureSpoilerGroup = spoilerDepth > 0 ? currentSpoilerGroup : 0;
      captureBuffer.clear();
      continue;
    }

    if (!ending && tag == 'url' && (attr == null || attr.trim().isEmpty)) {
      captureTag = 'url';
      captureAttr = null;
      captureSpoilerGroup = spoilerDepth > 0 ? currentSpoilerGroup : 0;
      captureBuffer.clear();
      continue;
    }

    switch (tag) {
      case 'mask':
      case 'spoiler':
        hasSpoilers = true;
        if (!ending) {
          if (spoilerDepth == 0) {
            nextSpoilerGroup++;
            currentSpoilerGroup = nextSpoilerGroup;
          }
          spoilerDepth++;
        } else if (spoilerDepth > 0) {
          spoilerDepth--;
          if (spoilerDepth == 0) currentSpoilerGroup = 0;
        }
      case 'quote':
        flushParagraph();
        if (!ending) {
          quoteDepth++;
          final rawAuthor = attr == null ? '' : _stripQuotes(attr);
          quoteAuthors.add(rawAuthor.isEmpty ? null : rawAuthor);
        } else if (quoteDepth > 0) {
          quoteDepth--;
          if (quoteAuthors.isNotEmpty) quoteAuthors.removeLast();
        }
      case 'align':
        flushParagraph();
        if (!ending) {
          final v = attr == null ? '' : _stripQuotes(attr).toLowerCase();
          alignStack.add(switch (v) {
            'center' => BgmAlign.center,
            'right' => BgmAlign.end,
            _ => BgmAlign.start,
          });
        } else if (alignStack.length > 1) {
          alignStack.removeLast();
        }
      case 'center':
        flushParagraph();
        if (!ending) {
          alignStack.add(BgmAlign.center);
        } else if (alignStack.length > 1) {
          alignStack.removeLast();
        }
      case 'b':
        boldCount[0] = ending
            ? (boldCount[0] > 0 ? boldCount[0] - 1 : 0)
            : boldCount[0] + 1;
      case 'i':
        italicCount[0] = ending
            ? (italicCount[0] > 0 ? italicCount[0] - 1 : 0)
            : italicCount[0] + 1;
      case 'u':
        underlineCount[0] = ending
            ? (underlineCount[0] > 0 ? underlineCount[0] - 1 : 0)
            : underlineCount[0] + 1;
      case 's':
      case 'del':
        strikeCount[0] = ending
            ? (strikeCount[0] > 0 ? strikeCount[0] - 1 : 0)
            : strikeCount[0] + 1;
      case 'color':
        if (!ending) {
          colorStack.add(parseBgmColor(attr));
        } else if (colorStack.isNotEmpty) {
          colorStack.removeLast();
        }
      case 'size':
        if (!ending) {
          final parsed = attr == null
              ? null
              : double.tryParse(_stripQuotes(attr).replaceAll('px', ''));
          sizeStack.add(
            parsed == null || !parsed.isFinite
                ? null
                : parsed.clamp(11.0, 24.0),
          );
        } else if (sizeStack.isNotEmpty) {
          sizeStack.removeLast();
        }
      case 'url':
        if (!ending) {
          final resolved = bangumiMarkupUrl(_stripQuotes(attr ?? ''));
          urlStack.add(resolved);
        } else if (urlStack.isNotEmpty) {
          urlStack.removeLast();
        }
      case 'font':
        // Ignored gracefully to keep typography harmonious with Shiori.
        break;
    }
  }

  final tail = text.substring(cursor);
  if (captureTag != null) {
    captureBuffer.write(tail);
    // Do not auto-emit unclosed [img]/[photo] as images, and keep unclosed
    // [code] readable if it wasn't empty.
    if (captureTag == 'code') {
      finalizeCapture();
    }
  } else {
    appendInlineText(tail);
  }
  flushParagraph();

  return BgmBbcodeDocument(
    blocks: List<BgmBbBlock>.unmodifiable(blocks),
    hasSpoilers: hasSpoilers,
    imageCount: imageCount,
    visiblePlainLength: visiblePlainLength,
    visibleLineBreaks: visibleLineBreaks,
  );
}
