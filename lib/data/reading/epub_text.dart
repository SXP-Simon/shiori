part of 'epub_book.dart';

final _controls = RegExp(
  r'[\x00-\x08\x0b\x0c\x0e-\x1f\x7f-\x9f\u202a-\u202e\u2066-\u2069]',
);
final _spaces = RegExp(r'\s+');

String _clean(String text) =>
    text.replaceAll(_controls, '').replaceAll(_spaces, ' ').trim();

const _skip = {
  'script',
  'style',
  'noscript',
  'template',
  'iframe',
  'object',
  'svg',
  'canvas',
  'math',
  'audio',
  'video',
  'nav',
  'rt',
  'rtc',
  'rp',
};
const _headings = {'h1', 'h2', 'h3', 'h4', 'h5', 'h6'};
const _blocks = {
  ..._headings,
  'p',
  'div',
  'section',
  'article',
  'blockquote',
  'br',
  'hr',
  'pre',
  'li',
  'dt',
  'dd',
  'td',
  'th',
  'figcaption',
  'aside',
};

bool _hidden(XmlElement element) =>
    _skip.contains(element.name.local.toLowerCase()) ||
    element.getAttribute('hidden') != null ||
    element.getAttribute('aria-hidden') == 'true';

final _rubyIndent = RegExp(r'^[ \t\r\n]+$');

// Whitespace between ruby tags can be XML indentation. Keep spaces within
// the base text, and the author's word boundaries on either side of the ruby.
String _text(XmlNode node) {
  final text = node.value ?? '';
  final parent = node.parent;
  if (parent is XmlElement &&
      parent.name.local.toLowerCase() == 'ruby' &&
      _rubyIndent.hasMatch(text)) {
    return '';
  }
  return text;
}

String _label(XmlElement? element) {
  if (element == null) return '';
  final buffer = StringBuffer();
  void collect(XmlNode node) {
    if (node is XmlText || node is XmlCDATA) {
      buffer.write(_text(node));
    } else if (node is XmlElement && !_hidden(node)) {
      if (node.name.local.toLowerCase() == 'br') buffer.write(' ');
      node.children.forEach(collect);
    }
  }

  collect(element);
  final text = _clean(buffer.toString());
  return text.length <= 256 ? text : '';
}

enum _TextMode { prose, heading, pre }

/// Collect only text. In particular, an image, CSS URL, script or anchor in a
/// book never becomes an executable resource, a network call or a tap target.
Iterable<EpubSection> _sections(
  XmlElement body,
  Map<String, String> labels,
) sync* {
  final paragraphs = <String>[];
  final starts = <int, String>{0: labels[''] ?? ''};
  final buffer = StringBuffer();

  void flush(_TextMode mode) {
    if (buffer.isEmpty) return;
    final raw = buffer.toString();
    buffer.clear();
    final text = mode == _TextMode.pre
        ? raw
              .replaceAll(_controls, '')
              .replaceAll('\r\n', '\n')
              .replaceAll('\r', '\n')
        : _clean(raw);
    if (text.trim().isEmpty) return;
    // Avoid laying out a single very long unbroken Text widget. Preserve
    // surrogate pairs even when an author omitted paragraph boundaries.
    var from = 0;
    while (from < text.length) {
      var end = from + 2048;
      if (end >= text.length) {
        end = text.length;
      } else if ((text.codeUnitAt(end) & 0xfc00) == 0xdc00) {
        end--;
      }
      paragraphs.add(text.substring(from, end));
      from = end;
    }
  }

  void visit(XmlNode node, _TextMode mode) {
    if (node is XmlText || node is XmlCDATA) {
      buffer.write(_text(node));
      return;
    }
    if (node is! XmlElement || _hidden(node)) return;
    final tag = node.name.local.toLowerCase();
    final heading = _headings.contains(tag);
    final join = mode != _TextMode.prose && tag == 'br';
    final block = _blocks.contains(tag) && !join;
    if (block) flush(mode);
    final beginning = paragraphs.length;
    final id =
        node.getAttribute('id', namespaceUri: '*') ??
        (tag == 'a' ? node.getAttribute('name') : null);
    if (id != null && id.isNotEmpty && labels.containsKey(id)) {
      flush(mode);
      starts[paragraphs.length] = labels[id]!;
    }
    if (join) buffer.write(mode == _TextMode.pre ? '\n' : ' ');
    final childMode = switch (tag) {
      'pre' => _TextMode.pre,
      _ when heading => _TextMode.heading,
      _ => mode,
    };
    for (final child in node.children) {
      visit(child, childMode);
    }
    if (block) flush(childMode);
    // Only promote the opening paragraph. A later heading belongs where the
    // author put it, after any introductory prose.
    if (heading &&
        beginning == 0 &&
        starts.length == 1 &&
        starts[0]!.isEmpty &&
        paragraphs.isNotEmpty) {
      final text = paragraphs.first;
      if (text.length <= 256) starts[0] = text;
    }
  }

  visit(body, _TextMode.prose);
  flush(_TextMode.prose);
  final offsets = starts.keys.toList();
  for (var i = 0; i < offsets.length; i++) {
    final start = offsets[i];
    final end = i + 1 < offsets.length ? offsets[i + 1] : paragraphs.length;
    if (start < end) {
      yield EpubSection(
        title: starts[start]!,
        paragraphs: List.unmodifiable(paragraphs.getRange(start, end)),
      );
    }
  }
}
