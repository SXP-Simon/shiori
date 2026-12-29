import 'dart:convert';
import 'dart:typed_data';

import 'package:xml/xml.dart';
import 'package:xml/xml_events.dart';

import 'package:shiori/data/reading/local_archive.dart';

part 'epub_text.dart';

const int maxEpubBytes = 16 << 20;

enum EpubFailure implements Exception {
  invalid,
  tooLarge,
  encrypted,
  unsupported,
  noText,
}

/// An offline text edition. No ZIP data, references or markup reach the UI.
class EpubBook {
  const EpubBook({
    required this.title,
    required this.author,
    required this.sections,
    this.supplements = const [],
  });

  final String title;
  final String author;
  final List<EpubSection> sections;

  /// Non-linear material remains available without shifting chapter indices.
  final List<EpubSection> supplements;
}

class EpubSection {
  const EpubSection({required this.title, required this.paragraphs});

  final String title;
  final List<String> paragraphs;
}

/// Run on a worker isolate. Only the explicitly selected book is read.
EpubBook parseEpub(Uint8List bytes) {
  try {
    final archive = LocalArchive.open(
      bytes,
      maxBytes: maxEpubBytes,
      maxEntryBytes: maxEpubBytes,
      maxExpandedBytes: 64 << 20,
    );
    if (archive.entry('META-INF/encryption.xml') != null) {
      throw EpubFailure.encrypted;
    }
    final mime = archive.entry('mimetype')?.read(maxBytes: 64);
    if (mime == null || utf8.decode(mime).trim() != 'application/epub+zip') {
      throw EpubFailure.unsupported;
    }
    return _Epub(archive).read();
  } on LocalArchiveFailure catch (e) {
    throw switch (e) {
      LocalArchiveFailure.tooLarge => EpubFailure.tooLarge,
      LocalArchiveFailure.invalid => EpubFailure.invalid,
      LocalArchiveFailure.encrypted => EpubFailure.encrypted,
      LocalArchiveFailure.unsupported => EpubFailure.unsupported,
    };
  } on EpubFailure {
    rethrow;
  } catch (_) {
    // XML and archive exceptions can include a file name or bits of the text.
    throw EpubFailure.invalid;
  }
}

class _Epub {
  _Epub(this.archive);

  final LocalArchive archive;
  int _remainingBytes = 6 << 20;

  EpubBook read() {
    final container = _document('META-INF/container.xml', limit: 64 << 10);
    if (container.name != 'container') throw EpubFailure.invalid;
    final rootfile = container
        .descendants('rootfile')
        .where(
          (e) =>
              e.getAttribute('media-type') == 'application/oebps-package+xml',
        )
        .firstOrNull;
    final package = _resolve('', rootfile?.getAttribute('full-path'));
    if (package == null || package.anchor.isNotEmpty) throw EpubFailure.invalid;
    final root = _document(package.path);
    if (root.name != 'package') throw EpubFailure.invalid;
    final version = root.getAttribute('version')?.split('.').first;
    if (version != '2' && version != '3') throw EpubFailure.unsupported;
    final metadata = root.child('metadata');
    final title = _label(metadata?.child('title'));
    final authors = metadata
        ?.childrenNamed('creator')
        .map(_label)
        .where((name) => name.isNotEmpty)
        .take(4)
        .toSet();

    final manifest = root.child('manifest');
    final spine = root.child('spine');
    if (manifest == null || spine == null) throw EpubFailure.invalid;
    final items = <String, _Element>{};
    _Element? nav;
    for (final item in manifest.childrenNamed('item')) {
      final id = item.getAttribute('id');
      if (id == null || id.isEmpty || items.containsKey(id)) {
        throw EpubFailure.invalid;
      }
      items[id] = item;
      if (_hasToken(item.getAttribute('properties'), 'nav')) nav ??= item;
    }

    final (labels, navDocument) = _navigation(
      package.path,
      nav,
      items[spine.getAttribute('toc')],
    );
    final sections = <EpubSection>[];
    final supplements = <EpubSection>[];
    final seen = <String>{};
    var paragraphs = 0;
    var characters = 0;

    void append(_Element ref, List<EpubSection> destination) {
      final item = items[ref.getAttribute('idref')];
      if (item == null) throw EpubFailure.invalid;
      final type = item.getAttribute('media-type');
      if (type != 'application/xhtml+xml' && type != 'text/html') return;
      if (item == nav && navDocument == null) return;
      final target = _resolve(package.path, item.getAttribute('href'));
      if (target == null) throw EpubFailure.invalid;
      if (!seen.add(target.path)) return;
      // Only <nav> itself is excluded from text. A navigation document may
      // contain other chapters, so reuse it without charging its bytes twice.
      final document = item == nav
          ? navDocument!
          : _document(target.path, limit: 1 << 20);
      final body = document.child('body');
      if (document.name != 'html' || body == null) {
        throw EpubFailure.invalid;
      }
      for (final section in _sections(body, labels[target.path] ?? const {})) {
        destination.add(section);
        paragraphs += section.paragraphs.length;
        for (final text in section.paragraphs) {
          characters += text.length;
        }
        if (sections.length + supplements.length > 2048 ||
            paragraphs > 40000 ||
            characters > 2 << 20) {
          throw EpubFailure.tooLarge;
        }
      }
    }

    // Finish the linear spine first so a shared resource keeps its place.
    final refs = spine.childrenNamed('itemref');
    for (final ref in refs) {
      if (ref.getAttribute('linear') != 'no') append(ref, sections);
    }
    for (final ref in refs) {
      if (ref.getAttribute('linear') != 'no') continue;
      try {
        append(ref, supplements);
      } on XmlException {
        // A malformed optional appendix need not block the main text.
      } on EpubFailure catch (failure) {
        if (failure != EpubFailure.invalid &&
            failure != EpubFailure.unsupported) {
          rethrow;
        }
      }
    }
    if (sections.isEmpty) {
      if (supplements.isEmpty) throw EpubFailure.noText;
      sections.addAll(supplements);
      supplements.clear();
    }
    return EpubBook(
      title: title,
      author: authors?.join(' · ') ?? '',
      sections: List.unmodifiable(sections),
      supplements: List.unmodifiable(supplements),
    );
  }

  /// The EPUB 3 navigation document takes precedence over a legacy EPUB 2
  /// NCX. Missing or malformed optional navigation can fall back to headings.
  (Map<String, Map<String, String>>, _Element?) _navigation(
    String package,
    _Element? nav,
    _Element? ncx,
  ) {
    final labels = <String, Map<String, String>>{};
    _Element? navDocument;
    for (final item in [nav, ncx].nonNulls) {
      final path = _resolve(package, item.getAttribute('href'))?.path;
      if (path == null || archive.entry(path) == null) continue;
      void add(String? href, _Element? title) {
        final target = _resolve(path, href);
        final text = _label(title);
        if (target != null && text.isNotEmpty) {
          (labels[target.path] ??= {})[target.anchor] ??= text;
        }
      }

      try {
        final document = _document(
          path,
          limit: item == nav ? 1 << 20 : 512 << 10,
        );
        if (item == nav) {
          if (document.name != 'html' || document.child('body') == null) {
            continue;
          }
          navDocument = document;
          final toc = document
              .descendants('nav')
              .where(
                (e) =>
                    _hasToken(e.getAttribute('type', anyPrefix: true), 'toc') ||
                    _hasToken(e.getAttribute('role'), 'doc-toc'),
              )
              .firstOrNull;
          if (toc == null) continue;
          for (final link in toc.descendants('a')) {
            add(link.getAttribute('href'), link);
          }
        } else {
          for (final point in document.descendants('navPoint')) {
            add(
              point.child('content')?.getAttribute('src'),
              point.child('navLabel')?.child('text'),
            );
          }
        }
      } on XmlException {
        continue;
      }
      if (labels.isNotEmpty) break;
    }
    return (labels, navDocument);
  }

  _Element _document(String path, {int limit = 512 << 10}) {
    final entry = archive.entry(path);
    if (entry == null) throw EpubFailure.invalid;
    _remainingBytes -= entry.size;
    if (_remainingBytes < 0) throw EpubFailure.tooLarge;
    final bytes = entry.read(maxBytes: limit);
    final String text;
    try {
      text = utf8.decode(bytes);
    } on FormatException {
      throw EpubFailure.unsupported;
    }
    // Parse one bounded document at a time. Static character entities only.
    late _Element root;
    final stack = <_Element>[];
    var remaining = 32000;
    var misplacedDeclaration = false;
    for (final event in parseEvents(
      text,
      validateDocument: true,
      validateNesting: true,
      entityMapping: const XmlDefaultEntityMapping.html5(),
    )) {
      switch (event) {
        case XmlStartElementEvent():
          remaining -= event.attributes.length;
          final element = _Element(event);
          if (stack.isEmpty) {
            root = element;
          } else {
            stack.last.children.add(element);
          }
          if (!event.isSelfClosing) stack.add(element);
        case XmlEndElementEvent():
          stack.removeLast();
        case XmlTextEvent(:final value) || XmlCDATAEvent(:final value):
          stack.lastOrNull?.addText(value);
        case XmlDoctypeEvent(internalSubset: != null):
          throw EpubFailure.unsupported;
        case XmlDeclarationEvent() || XmlDoctypeEvent() when stack.isNotEmpty:
          // Optional navigation can ignore malformed markup, but must still
          // enforce the whole document's limits and reject internal DTDs.
          misplacedDeclaration = true;
      }
      if (--remaining < 0 || stack.length > 64) throw EpubFailure.tooLarge;
    }
    if (misplacedDeclaration) {
      throw XmlParserException('Unexpected declaration inside an element');
    }
    return root;
  }
}

// Retain the parser's validated start events and ordered text, including
// CDATA. Nothing in the text reader needs a second, editable XML document.
class _Element {
  _Element(this.start);

  final XmlStartElementEvent start;
  final children = <Object>[]; // _Element or String
  String get name => start.localName;

  String? getAttribute(String key, {bool anyPrefix = false}) {
    for (final attr in start.attributes) {
      if ((anyPrefix ? attr.localName : attr.name) == key) return attr.value;
    }
    return null;
  }

  void addText(String text) {
    if (name.toLowerCase() == 'ruby' && _rubyIndent.hasMatch(text)) return;
    children.add(text);
  }

  Iterable<_Element> childrenNamed(String key) =>
      children.whereType<_Element>().where((child) => child.name == key);
  _Element? child(String key) => childrenNamed(key).firstOrNull;

  Iterable<_Element> descendants(String key) sync* {
    for (final child in children) {
      if (child is! _Element) continue;
      if (child.name == key) yield child;
      yield* child.descendants(key);
    }
  }
}

bool _hasToken(String? list, String token) =>
    list?.split(RegExp(r'\s+')).contains(token) ?? false;

// EPUB links can mix literal Unicode and percent-encoded UTF-8. Decode each
// contiguous run once. A stray '%' still reaches the decoder and is rejected.
final _escapes = RegExp(r'(?:%[0-9a-fA-F]{2})+|%');

String _decodeLinkPart(String part) =>
    part.replaceAllMapped(_escapes, (match) => Uri.decodeComponent(match[0]!));

/// Resolve internal relative links one segment at a time. Do not normalize
/// away attempts to cross the container root, or decode separators as paths.
({String path, String anchor})? _resolve(String base, String? href) {
  if (href == null ||
      href.isEmpty ||
      href.length > 1024 ||
      href.contains('?')) {
    return null;
  }
  final hash = href.indexOf('#');
  final path = hash < 0 ? href : href.substring(0, hash);
  final parts = base.isEmpty ? <String>[] : base.split('/');
  try {
    if (path.isNotEmpty) {
      if (parts.isNotEmpty) parts.removeLast();
      for (final encoded in path.split('/')) {
        final part = _decodeLinkPart(encoded);
        if (part == '.') continue;
        if (part == '..') {
          if (parts.isEmpty) return null;
          parts.removeLast();
        } else if (part.isEmpty || RegExp(r'[/\\:\x00-\x1f]').hasMatch(part)) {
          return null;
        } else {
          parts.add(part);
        }
      }
    }
    if (parts.isEmpty) return null;
    final anchor = hash < 0 ? '' : _decodeLinkPart(href.substring(hash + 1));
    return (path: parts.join('/'), anchor: anchor);
  } on FormatException {
    return null;
  } on ArgumentError {
    return null;
  }
}
