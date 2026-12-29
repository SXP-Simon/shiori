import 'dart:typed_data';

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:shiori/data/reading/epub_archive.dart';

/// Immutable inline text span inside a heading or paragraph block.
class EpubInlineSpan {
  const EpubInlineSpan._({this.text = '', this.ruby, this.isLineBreak = false});

  const EpubInlineSpan.text(String text) : this._(text: text);

  const EpubInlineSpan.ruby(String base, String reading)
    : this._(text: base, ruby: reading);

  const EpubInlineSpan.lineBreak() : this._(isLineBreak: true);

  final String text;
  final String? ruby;
  final bool isLineBreak;
}

/// Structural type of an immutable parsed chapter block.
enum EpubBlockKind { heading, paragraph, image }

/// One addressable reading unit inside an EPUB chapter.
class EpubBlock {
  const EpubBlock._({
    required this.index,
    required this.kind,
    this.headingLevel = 2,
    this.spans = const [],
    this.imagePath = '',
    this.alt = '',
    this.anchorIds = const {},
  });

  factory EpubBlock.heading({
    required int index,
    required int level,
    required List<EpubInlineSpan> spans,
    Set<String> anchorIds = const {},
  }) => EpubBlock._(
    index: index,
    kind: EpubBlockKind.heading,
    headingLevel: level.clamp(1, 6),
    spans: List.unmodifiable(spans),
    anchorIds: Set.unmodifiable(anchorIds),
  );

  factory EpubBlock.paragraph({
    required int index,
    required List<EpubInlineSpan> spans,
    Set<String> anchorIds = const {},
  }) => EpubBlock._(
    index: index,
    kind: EpubBlockKind.paragraph,
    spans: List.unmodifiable(spans),
    anchorIds: Set.unmodifiable(anchorIds),
  );

  factory EpubBlock.image({
    required int index,
    required String imagePath,
    String alt = '',
    Set<String> anchorIds = const {},
  }) => EpubBlock._(
    index: index,
    kind: EpubBlockKind.image,
    imagePath: imagePath,
    alt: alt,
    anchorIds: Set.unmodifiable(anchorIds),
  );

  final int index;
  final EpubBlockKind kind;
  final int headingLevel;
  final List<EpubInlineSpan> spans;
  final String imagePath;
  final String alt;
  final Set<String> anchorIds;

  /// Base text with `<br>` line breaks preserved (without furigana readings).
  String get plainText {
    if (kind == EpubBlockKind.image) return alt;
    final buf = StringBuffer();
    for (final span in spans) {
      if (span.isLineBreak) {
        buf.write('\n');
      } else {
        buf.write(span.text);
      }
    }
    return buf.toString();
  }

  /// Screen-reader friendly text keeping both base text and furigana readings.
  String get accessibleText {
    if (kind == EpubBlockKind.image) return alt;
    final buf = StringBuffer();
    for (final span in spans) {
      if (span.isLineBreak) {
        buf.write('\n');
      } else if (span.ruby != null && span.ruby!.isNotEmpty) {
        buf.write('${span.text}（${span.ruby}）');
      } else {
        buf.write(span.text);
      }
    }
    return buf.toString();
  }
}

/// One spine chapter parsed into immutable addressable blocks.
class EpubChapter {
  const EpubChapter({
    required this.index,
    required this.path,
    required this.title,
    required this.blocks,
    required this.anchorToBlock,
  });

  final int index;
  final String path;
  final String title;
  final List<EpubBlock> blocks;
  final Map<String, int> anchorToBlock;

  EpubChapter withTitle(String value) => EpubChapter(
    index: index,
    path: path,
    title: value,
    blocks: blocks,
    anchorToBlock: anchorToBlock,
  );
}

/// Resolved table-of-contents entry pointing to an exact chapter and block.
class EpubTocEntry {
  const EpubTocEntry({
    required this.title,
    required this.chapterIndex,
    required this.blockIndex,
    this.fragment,
    this.depth = 0,
  });

  final String title;
  final int chapterIndex;
  final int blockIndex;
  final String? fragment;
  final int depth;
}

/// Parsed local EPUB book backed by a validated [EpubArchive].
class EpubBook {
  const EpubBook._({
    required this.archive,
    required this.title,
    required this.author,
    required this.language,
    required this.chapters,
    required this.toc,
    this.seriesName = '',
    this.seriesIndex,
  });

  final EpubArchive archive;
  final String title;
  final String author;
  final String language;
  final List<EpubChapter> chapters;
  final List<EpubTocEntry> toc;
  final String seriesName;
  final double? seriesIndex;

  String get digest => archive.digest;

  /// Reads inline illustration bytes from the archive after verifying a known
  /// raster image signature (PNG, JPEG, GIF, or WebP).
  Uint8List? readImageBytes(String path) {
    final bytes = archive.readBytes(path);
    if (bytes == null || !_isSupportedImage(bytes)) return null;
    return bytes;
  }

  static bool _isSupportedImage(Uint8List b) {
    if (b.length >= 8 &&
        b[0] == 0x89 &&
        b[1] == 0x50 &&
        b[2] == 0x4E &&
        b[3] == 0x47 &&
        b[4] == 0x0D &&
        b[5] == 0x0A &&
        b[6] == 0x1A &&
        b[7] == 0x0A) {
      return true;
    }
    if (b.length >= 3 && b[0] == 0xFF && b[1] == 0xD8 && b[2] == 0xFF) {
      return true;
    }
    if (b.length >= 6 &&
        b[0] == 0x47 &&
        b[1] == 0x49 &&
        b[2] == 0x46 &&
        b[3] == 0x38) {
      return true;
    }
    if (b.length >= 12 &&
        b[0] == 0x52 &&
        b[1] == 0x49 &&
        b[2] == 0x46 &&
        b[3] == 0x46 &&
        b[8] == 0x57 &&
        b[9] == 0x45 &&
        b[10] == 0x42 &&
        b[11] == 0x50) {
      return true;
    }
    return false;
  }

  /// Parses raw EPUB bytes into an immutable [EpubBook].
  static EpubBook parseBytes(Uint8List bytes) =>
      parseArchive(EpubArchive.open(bytes));

  /// Parses an already-opened [EpubArchive] into an immutable [EpubBook].
  static EpubBook parseArchive(EpubArchive archive) {
    final containerXml = archive.readSafeXml('META-INF/container.xml');
    if (containerXml == null) {
      throw const EpubException(EpubErrorKind.missingContainer);
    }
    final containerDoc = _XmlNode.parse(containerXml);
    final rootfile = containerDoc.findFirst('rootfile');
    final rawOpfPath = rootfile?.attr('full-path')?.trim() ?? '';
    if (rawOpfPath.isEmpty) {
      throw const EpubException(EpubErrorKind.missingContainer);
    }
    final opfPath = resolveEpubPath('', rawOpfPath);
    if (opfPath == null) {
      throw const EpubException(EpubErrorKind.unsafePath);
    }
    final opfXml = archive.readSafeXml(opfPath);
    if (opfXml == null) {
      throw const EpubException(EpubErrorKind.invalidOpf);
    }

    final opfDoc = _XmlNode.parse(opfXml);
    final package = opfDoc.findFirst('package');
    if (package == null) {
      throw const EpubException(EpubErrorKind.invalidOpf);
    }
    final metadata = package.findFirst('metadata');
    final title = _cleanText(
      metadata?.findFirst('title')?.text ?? '',
    ).ifEmpty('Untitled EPUB');
    final author = _cleanText(metadata?.findFirst('creator')?.text ?? '');
    final language = _cleanText(metadata?.findFirst('language')?.text ?? '');
    var seriesName = '';
    double? seriesIndex;
    if (metadata != null) {
      for (final meta in metadata.findAll('meta')) {
        final key = (meta.attr('property') ?? meta.attr('name') ?? '')
            .trim()
            .toLowerCase();
        final content = _cleanText(meta.attr('content') ?? meta.text);
        if (content.isEmpty) continue;
        if (seriesName.isEmpty &&
            (key == 'belongs-to-collection' || key == 'calibre:series')) {
          seriesName = content;
        } else if (seriesIndex == null &&
            (key == 'group-position' || key == 'calibre:series_index')) {
          final parsed = double.tryParse(content);
          if (parsed != null && parsed.isFinite && parsed >= 0) {
            seriesIndex = parsed;
          }
        }
      }
    }

    final manifest = <String, _ManifestItem>{};
    String? navPath;
    String? ncxPath;
    final manifestNode = package.findFirst('manifest');
    if (manifestNode != null) {
      for (final item in manifestNode.findAll('item')) {
        final id = item.attr('id')?.trim() ?? '';
        final href = item.attr('href')?.trim() ?? '';
        if (id.isEmpty || href.isEmpty) continue;
        final resolved = resolveEpubPath(opfPath, href);
        if (resolved == null) continue;
        final mediaType = (item.attr('media-type') ?? '').trim().toLowerCase();
        final props = (item.attr('properties') ?? '')
            .split(RegExp(r'\s+'))
            .where((p) => p.isNotEmpty)
            .toSet();
        manifest[id] = _ManifestItem(
          id: id,
          path: resolved,
          mediaType: mediaType,
          properties: props,
        );
        if (props.contains('nav')) {
          navPath ??= resolved;
        }
        if (mediaType == 'application/x-dtbncx+xml') {
          ncxPath ??= resolved;
        }
      }
    }

    final spineNode = package.findFirst('spine');
    if (spineNode == null) {
      throw const EpubException(EpubErrorKind.invalidOpf);
    }
    final spineTocId = spineNode.attr('toc')?.trim();
    if (spineTocId != null && manifest.containsKey(spineTocId)) {
      ncxPath = manifest[spineTocId]!.path;
    }

    final chapters = <EpubChapter>[];
    final pathToChapter = <String, int>{};
    for (final itemref in spineNode.findAll('itemref')) {
      final idref = itemref.attr('idref')?.trim() ?? '';
      final item = manifest[idref];
      if (item == null) continue;
      if (!item.isDocument) continue;
      final xhtml = archive.readSafeXml(item.path);
      if (xhtml == null) continue;
      final chapterIndex = chapters.length;
      final parsed = _parseChapter(
        index: chapterIndex,
        path: item.path,
        xhtml: xhtml,
      );
      if (parsed.blocks.isEmpty) continue;
      pathToChapter[item.path] = chapterIndex;
      chapters.add(parsed);
    }

    if (chapters.isEmpty) {
      throw const EpubException(EpubErrorKind.noChapters);
    }

    List<EpubTocEntry> toc = const [];
    if (navPath != null) {
      final navXml = archive.readSafeXml(navPath);
      if (navXml != null) {
        toc = _parseEpub3Nav(
          navPath: navPath,
          navXml: navXml,
          pathToChapter: pathToChapter,
          chapters: chapters,
        );
      }
    }
    if (toc.isEmpty && ncxPath != null) {
      final ncxXml = archive.readSafeXml(ncxPath);
      if (ncxXml != null) {
        toc = _parseNcxToc(
          ncxPath: ncxPath,
          ncxXml: ncxXml,
          pathToChapter: pathToChapter,
          chapters: chapters,
        );
      }
    }
    if (toc.isEmpty) {
      toc = [
        for (final chapter in chapters)
          EpubTocEntry(
            title: chapter.title,
            chapterIndex: chapter.index,
            blockIndex: 0,
          ),
      ];
    }

    // Refine chapter titles using matching top-of-chapter TOC labels.
    final updatedChapters = [...chapters];
    for (final entry in toc) {
      if (entry.blockIndex == 0 && entry.title.isNotEmpty) {
        final current = updatedChapters[entry.chapterIndex];
        if (current.title.startsWith('Chapter ') || current.title.isEmpty) {
          updatedChapters[entry.chapterIndex] = current.withTitle(entry.title);
        }
      }
    }

    return EpubBook._(
      archive: archive,
      title: title,
      author: author,
      language: language,
      chapters: List.unmodifiable(updatedChapters),
      toc: List.unmodifiable(toc),
      seriesName: seriesName,
      seriesIndex: seriesIndex,
    );
  }

  static EpubChapter _parseChapter({
    required int index,
    required String path,
    required String xhtml,
  }) {
    final normalized = _expandNonVoidSelfClosing(xhtml);
    final doc = html_parser.parse(normalized);
    final body = doc.body;
    final builder = _ChapterBuilder(chapterPath: path);
    if (body != null) {
      builder.visitContainer(body);
    }
    builder.flushInline();

    final titleNode = doc.querySelector('head > title');
    String title = _cleanText(titleNode?.text ?? '');
    if (title.isEmpty) {
      for (final block in builder.blocks) {
        if (block.kind == EpubBlockKind.heading) {
          final h = _cleanText(block.plainText);
          if (h.isNotEmpty) {
            title = h;
            break;
          }
        }
      }
    }
    if (title.isEmpty) {
      title = 'Chapter ${index + 1}';
    }

    return EpubChapter(
      index: index,
      path: path,
      title: title,
      blocks: List.unmodifiable(builder.blocks),
      anchorToBlock: Map.unmodifiable(builder.anchorToBlock),
    );
  }

  static List<EpubTocEntry> _parseEpub3Nav({
    required String navPath,
    required String navXml,
    required Map<String, int> pathToChapter,
    required List<EpubChapter> chapters,
  }) {
    final doc = html_parser.parse(_expandNonVoidSelfClosing(navXml));
    dom.Element? tocNav;
    for (final nav in doc.querySelectorAll('nav')) {
      final epubType =
          nav.attributes['epub:type'] ?? nav.attributes['type'] ?? '';
      if (epubType.split(RegExp(r'\s+')).contains('toc')) {
        tocNav = nav;
        break;
      }
    }
    tocNav ??= doc.querySelector('nav');
    if (tocNav == null) return const [];
    final rootList = tocNav.children
        .where((e) => e.localName == 'ol')
        .firstOrNull;
    if (rootList == null) return const [];

    final entries = <EpubTocEntry>[];
    void walkList(dom.Element ol, int depth) {
      for (final li in ol.children) {
        if (li.localName != 'li') continue;
        final link = li.children.where((e) => e.localName == 'a').firstOrNull;
        if (link != null) {
          final href = link.attributes['href']?.trim() ?? '';
          final label = _cleanText(link.text);
          final resolved = _resolveTocTarget(
            basePath: navPath,
            href: href,
            pathToChapter: pathToChapter,
            chapters: chapters,
          );
          if (resolved != null && label.isNotEmpty) {
            entries.add(
              EpubTocEntry(
                title: label,
                chapterIndex: resolved.$1,
                blockIndex: resolved.$2,
                fragment: resolved.$3,
                depth: depth,
              ),
            );
          }
        }
        for (final child in li.children) {
          if (child.localName == 'ol') {
            walkList(child, depth + 1);
          }
        }
      }
    }

    walkList(rootList, 0);
    return entries;
  }

  static List<EpubTocEntry> _parseNcxToc({
    required String ncxPath,
    required String ncxXml,
    required Map<String, int> pathToChapter,
    required List<EpubChapter> chapters,
  }) {
    final doc = _XmlNode.parse(ncxXml);
    final navMap = doc.findFirst('navMap');
    if (navMap == null) return const [];
    final entries = <EpubTocEntry>[];
    void walkPoint(_XmlNode point, int depth) {
      if (point.localName == 'navPoint') {
        final label = _cleanText(
          point.findFirst('navLabel')?.findFirst('text')?.text ?? '',
        );
        final src = point.findFirst('content')?.attr('src')?.trim() ?? '';
        final resolved = _resolveTocTarget(
          basePath: ncxPath,
          href: src,
          pathToChapter: pathToChapter,
          chapters: chapters,
        );
        if (resolved != null && label.isNotEmpty) {
          entries.add(
            EpubTocEntry(
              title: label,
              chapterIndex: resolved.$1,
              blockIndex: resolved.$2,
              fragment: resolved.$3,
              depth: depth,
            ),
          );
        }
        for (final child in point.children) {
          if (child.localName == 'navPoint') {
            walkPoint(child, depth + 1);
          }
        }
      }
    }

    for (final child in navMap.children) {
      walkPoint(child, 0);
    }
    return entries;
  }

  static (int, int, String?)? _resolveTocTarget({
    required String basePath,
    required String href,
    required Map<String, int> pathToChapter,
    required List<EpubChapter> chapters,
  }) {
    if (href.isEmpty) return null;
    final hashIdx = href.indexOf('#');
    final filePart = hashIdx >= 0 ? href.substring(0, hashIdx) : href;
    final rawFrag = hashIdx >= 0 ? href.substring(hashIdx + 1).trim() : '';
    final String? fragment;
    if (rawFrag.isEmpty) {
      fragment = null;
    } else {
      String decoded;
      try {
        decoded = Uri.decodeComponent(rawFrag);
      } on ArgumentError {
        decoded = rawFrag;
      }
      fragment = decoded.isEmpty ? null : decoded;
    }
    final resolvedPath = resolveEpubPath(basePath, filePart);
    if (resolvedPath == null) return null;
    final chapterIndex = pathToChapter[resolvedPath];
    if (chapterIndex == null) return null;
    final blockIndex = fragment == null
        ? 0
        : (chapters[chapterIndex].anchorToBlock[fragment] ?? 0);
    return (chapterIndex, blockIndex, fragment);
  }
}

class _ManifestItem {
  const _ManifestItem({
    required this.id,
    required this.path,
    required this.mediaType,
    required this.properties,
  });

  final String id;
  final String path;
  final String mediaType;
  final Set<String> properties;

  bool get isDocument =>
      mediaType == 'application/xhtml+xml' ||
      mediaType == 'text/html' ||
      path.toLowerCase().endsWith('.xhtml') ||
      path.toLowerCase().endsWith('.html') ||
      path.toLowerCase().endsWith('.htm');
}

class _ChapterBuilder {
  _ChapterBuilder({required this.chapterPath});

  static const _blockTags = {
    'address',
    'article',
    'aside',
    'blockquote',
    'dd',
    'div',
    'dl',
    'dt',
    'figcaption',
    'figure',
    'footer',
    'h1',
    'h2',
    'h3',
    'h4',
    'h5',
    'h6',
    'header',
    'li',
    'main',
    'nav',
    'ol',
    'p',
    'pre',
    'section',
    'ul',
  };

  static const _skipTags = {'head', 'script', 'style', 'noscript', 'rp'};

  final String chapterPath;
  final List<EpubBlock> blocks = [];
  final Map<String, int> anchorToBlock = {};

  final List<EpubInlineSpan> _inline = [];
  final Set<String> _pendingAnchors = {};

  void _captureAnchors(dom.Element el) {
    final id = el.attributes['id']?.trim();
    if (id != null && id.isNotEmpty) _pendingAnchors.add(id);
    final name = el.attributes['name']?.trim();
    if (name != null && name.isNotEmpty) _pendingAnchors.add(name);
  }

  void _registerAnchors(int blockIndex, Set<String> anchors) {
    for (final id in anchors) {
      anchorToBlock.putIfAbsent(id, () => blockIndex);
    }
  }

  void visitContainer(dom.Element element) {
    for (final node in element.nodes) {
      if (node is dom.Text) {
        _appendText(node.text);
      } else if (node is dom.Element) {
        final tag = node.localName?.toLowerCase() ?? '';
        if (_skipTags.contains(tag)) continue;
        if (tag == 'img') {
          flushInline();
          _emitImage(node, node.attributes['src'] ?? '');
          continue;
        }
        if (tag == 'svg') {
          final href = _extractSvgImageHref(node);
          if (href.isNotEmpty) {
            flushInline();
            _emitImage(node, href);
            continue;
          }
        }
        if (_blockTags.contains(tag)) {
          flushInline();
          _captureAnchors(node);
          if (tag.length == 2 && tag.startsWith('h')) {
            final level = int.tryParse(tag[1]) ?? 2;
            _collectInline(node);
            flushInline(headingLevel: level);
          } else {
            visitContainer(node);
            flushInline();
          }
        } else if (tag == 'ruby') {
          _captureAnchors(node);
          _collectRuby(node);
        } else if (tag == 'br') {
          _captureAnchors(node);
          _inline.add(const EpubInlineSpan.lineBreak());
        } else {
          _captureAnchors(node);
          _collectInline(node);
        }
      }
    }
  }

  void _collectInline(dom.Element element) {
    for (final node in element.nodes) {
      if (node is dom.Text) {
        _appendText(node.text);
      } else if (node is dom.Element) {
        final tag = node.localName?.toLowerCase() ?? '';
        if (_skipTags.contains(tag)) continue;
        if (tag == 'br') {
          _captureAnchors(node);
          _inline.add(const EpubInlineSpan.lineBreak());
        } else if (tag == 'ruby') {
          _captureAnchors(node);
          _collectRuby(node);
        } else if (tag == 'img') {
          flushInline();
          _emitImage(node, node.attributes['src'] ?? '');
        } else if (tag == 'svg') {
          final href = _extractSvgImageHref(node);
          if (href.isNotEmpty) {
            flushInline();
            _emitImage(node, href);
          }
        } else {
          _captureAnchors(node);
          _collectInline(node);
        }
      }
    }
  }

  void _collectRuby(dom.Element ruby) {
    final baseBuf = StringBuffer();
    final rtBuf = StringBuffer();

    void flushPair() {
      final base = _collapseInline(baseBuf.toString());
      final reading = _collapseInline(rtBuf.toString());
      baseBuf.clear();
      rtBuf.clear();
      if (base.isEmpty) return;
      if (reading.isEmpty) {
        _inline.add(EpubInlineSpan.text(base));
      } else {
        _inline.add(EpubInlineSpan.ruby(base, reading));
      }
    }

    for (final node in ruby.nodes) {
      if (node is dom.Text) {
        if (rtBuf.isNotEmpty) flushPair();
        baseBuf.write(node.text);
      } else if (node is dom.Element) {
        final tag = node.localName?.toLowerCase() ?? '';
        if (tag == 'rp') continue;
        if (tag == 'rt') {
          rtBuf.write(node.text);
          flushPair();
        } else if (tag == 'rb') {
          if (rtBuf.isNotEmpty) flushPair();
          baseBuf.write(node.text);
        } else {
          _captureAnchors(node);
          baseBuf.write(node.text);
        }
      }
    }
    flushPair();
  }

  void _appendText(String raw) {
    final collapsed = _collapseInline(raw);
    if (collapsed.isEmpty) return;
    _inline.add(EpubInlineSpan.text(collapsed));
  }

  String _extractSvgImageHref(dom.Element svg) {
    final imgEl = svg.querySelector('image');
    if (imgEl == null) return '';
    for (final entry in imgEl.attributes.entries) {
      final key = entry.key.toString().toLowerCase();
      if (key == 'href' || key == 'xlink:href') {
        final value = entry.value.trim();
        if (value.isNotEmpty) return value;
      }
    }
    return '';
  }

  void _emitImage(dom.Element node, String rawHref) {
    _captureAnchors(node);
    final resolved = resolveEpubPath(chapterPath, rawHref);
    if (resolved == null) {
      _pendingAnchors.clear();
      return;
    }
    final svgTitle = node.localName?.toLowerCase() == 'svg'
        ? (node.querySelector('title')?.text ?? '')
        : '';
    final alt = _cleanText(
      node.attributes['alt'] ??
          node.attributes['title'] ??
          node.attributes['aria-label'] ??
          svgTitle,
    );
    final anchors = Set<String>.from(_pendingAnchors);
    _pendingAnchors.clear();
    final idx = blocks.length;
    blocks.add(
      EpubBlock.image(
        index: idx,
        imagePath: resolved,
        alt: alt,
        anchorIds: anchors,
      ),
    );
    _registerAnchors(idx, anchors);
  }

  void flushInline({int? headingLevel}) {
    if (_inline.isEmpty) {
      return;
    }
    final trimmed = _trimLineSpans(_inline);
    _inline.clear();
    if (trimmed.isEmpty) return;
    final anchors = Set<String>.from(_pendingAnchors);
    _pendingAnchors.clear();
    final idx = blocks.length;
    final block = headingLevel == null
        ? EpubBlock.paragraph(index: idx, spans: trimmed, anchorIds: anchors)
        : EpubBlock.heading(
            index: idx,
            level: headingLevel,
            spans: trimmed,
            anchorIds: anchors,
          );
    blocks.add(block);
    _registerAnchors(idx, anchors);
  }

  static List<EpubInlineSpan> _trimLineSpans(List<EpubInlineSpan> raw) {
    final result = <EpubInlineSpan>[];
    for (final span in raw) {
      if (span.isLineBreak) {
        if (result.isNotEmpty) {
          final prev = result.last;
          if (!prev.isLineBreak && prev.ruby == null) {
            final t = prev.text.trimRight();
            if (t.isEmpty) {
              result.removeLast();
            } else {
              result[result.length - 1] = EpubInlineSpan.text(t);
            }
          }
        }
        result.add(span);
        continue;
      }
      if (span.ruby != null) {
        result.add(span);
        continue;
      }
      var text = span.text;
      if (result.isEmpty || result.last.isLineBreak) {
        text = text.trimLeft();
      }
      if (text.isEmpty) continue;
      if (result.isNotEmpty &&
          !result.last.isLineBreak &&
          result.last.ruby == null) {
        final merged = '${result.last.text}$text';
        result[result.length - 1] = EpubInlineSpan.text(merged);
      } else {
        result.add(EpubInlineSpan.text(text));
      }
    }
    while (result.isNotEmpty) {
      final last = result.last;
      if (last.isLineBreak) {
        result.removeLast();
      } else if (last.ruby == null && last.text.trim().isEmpty) {
        result.removeLast();
      } else if (last.ruby == null) {
        result[result.length - 1] = EpubInlineSpan.text(last.text.trimRight());
        break;
      } else {
        break;
      }
    }
    final hasVisible = result.any(
      (s) =>
          !s.isLineBreak &&
          (s.text.trim().isNotEmpty || (s.ruby?.isNotEmpty ?? false)),
    );
    return hasVisible ? result : const [];
  }
}

/// Converts self-closing non-void XML elements like `<a id="x"/>` or
/// `<span id="y"/>` into explicit open/close tags before HTML5 parsing.
String _expandNonVoidSelfClosing(String xhtml) {
  const voidTags = {
    'area',
    'base',
    'br',
    'col',
    'embed',
    'hr',
    'img',
    'input',
    'link',
    'meta',
    'param',
    'source',
    'track',
    'wbr',
  };
  return xhtml.replaceAllMapped(
    RegExp(r'<([A-Za-z][A-Za-z0-9:_-]*)(\s[^<>]*?)?\s*/>'),
    (match) {
      final name = match.group(1)!;
      final lower = name.toLowerCase();
      if (voidTags.contains(lower)) return match.group(0)!;
      final attrs = match.group(2) ?? '';
      return '<$name$attrs></$name>';
    },
  );
}

String _collapseInline(String raw) =>
    raw.replaceAll(RegExp(r'[\t\r\n ]+'), ' ');

String _cleanText(String raw) => _collapseInline(raw).trim();

extension on String {
  String ifEmpty(String fallback) => isEmpty ? fallback : this;
}

/// Minimal pure-Dart XML DOM parser for `container.xml`, `.opf`, and `.ncx`
/// files where HTML5 parsing would mis-handle self-closing XML elements.
class _XmlNode {
  _XmlNode(this.name, this.attributes);

  final String name;
  final Map<String, String> attributes;
  final List<_XmlNode> children = [];
  final StringBuffer _textBuf = StringBuffer();

  String get localName {
    final idx = name.indexOf(':');
    return idx >= 0 ? name.substring(idx + 1) : name;
  }

  String get text {
    final buf = StringBuffer(_textBuf.toString());
    for (final child in children) {
      buf.write(child.text);
    }
    return buf.toString();
  }

  String? attr(String target) {
    final direct = attributes[target];
    if (direct != null) return direct;
    final lower = target.toLowerCase();
    for (final entry in attributes.entries) {
      if (entry.key.toLowerCase() == lower) return entry.value;
    }
    return null;
  }

  _XmlNode? findFirst(String local) {
    final target = local.toLowerCase();
    for (final child in children) {
      if (child.localName.toLowerCase() == target) return child;
      final nested = child.findFirst(target);
      if (nested != null) return nested;
    }
    return null;
  }

  Iterable<_XmlNode> findAll(String local) sync* {
    final target = local.toLowerCase();
    for (final child in children) {
      if (child.localName.toLowerCase() == target) yield child;
      yield* child.findAll(target);
    }
  }

  static _XmlNode parse(String xml) {
    final root = _XmlNode('#root', const {});
    final stack = <_XmlNode>[root];
    final len = xml.length;
    var i = 0;

    while (i < len) {
      final lt = xml.indexOf('<', i);
      if (lt < 0) {
        stack.last._textBuf.write(_decodeEntities(xml.substring(i)));
        break;
      }
      if (lt > i) {
        stack.last._textBuf.write(_decodeEntities(xml.substring(i, lt)));
      }
      if (xml.startsWith('<!--', lt)) {
        final end = xml.indexOf('-->', lt + 4);
        if (end < 0) break;
        i = end + 3;
        continue;
      }
      if (xml.startsWith('<?', lt)) {
        final end = xml.indexOf('?>', lt + 2);
        if (end < 0) break;
        i = end + 2;
        continue;
      }
      if (xml.startsWith('<![CDATA[', lt)) {
        final end = xml.indexOf(']]>', lt + 9);
        if (end < 0) break;
        stack.last._textBuf.write(xml.substring(lt + 9, end));
        i = end + 3;
        continue;
      }
      final gt = _findTagEnd(xml, lt + 1);
      if (gt < 0) break;
      var inner = xml.substring(lt + 1, gt).trim();
      i = gt + 1;
      if (inner.isEmpty) continue;
      if (inner.startsWith('/')) {
        if (stack.length > 1) stack.removeLast();
        continue;
      }
      final selfClosing = inner.endsWith('/');
      if (selfClosing) {
        inner = inner.substring(0, inner.length - 1).trim();
      }
      final nameMatch = RegExp(
        r'^([A-Za-z_][A-Za-z0-9:._-]*)',
      ).firstMatch(inner);
      if (nameMatch == null) continue;
      final tagName = nameMatch.group(1)!;
      final attrSource = inner.substring(nameMatch.end);
      final attrs = _parseAttrs(attrSource);
      final node = _XmlNode(tagName, attrs);
      stack.last.children.add(node);
      if (!selfClosing) {
        stack.add(node);
      }
    }
    return root;
  }

  static int _findTagEnd(String xml, int start) {
    String? quote;
    for (var i = start; i < xml.length; i++) {
      final ch = xml[i];
      if (quote != null) {
        if (ch == quote) quote = null;
      } else if (ch == '"' || ch == "'") {
        quote = ch;
      } else if (ch == '>') {
        return i;
      }
    }
    return -1;
  }

  static Map<String, String> _parseAttrs(String source) {
    final result = <String, String>{};
    final pattern = RegExp(
      r'''([A-Za-z_][A-Za-z0-9:._-]*)\s*=\s*(?:"([^"]*)"|'([^']*)')''',
    );
    for (final match in pattern.allMatches(source)) {
      final key = match.group(1)!;
      final value = match.group(2) ?? match.group(3) ?? '';
      result[key] = _decodeEntities(value);
    }
    return result;
  }

  static String _decodeEntities(String input) {
    if (!input.contains('&')) return input;
    return input.replaceAllMapped(
      RegExp(r'&(#x[0-9A-Fa-f]+|#[0-9]+|amp|lt|gt|quot|apos);'),
      (m) {
        final token = m.group(1)!;
        return switch (token) {
          'amp' => '&',
          'lt' => '<',
          'gt' => '>',
          'quot' => '"',
          'apos' => "'",
          _ when token.startsWith('#x') => String.fromCharCode(
            int.tryParse(token.substring(2), radix: 16) ?? 0xFFFD,
          ),
          _ => String.fromCharCode(int.tryParse(token.substring(1)) ?? 0xFFFD),
        };
      },
    );
  }
}
