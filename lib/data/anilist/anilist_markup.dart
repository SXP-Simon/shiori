import 'dart:convert';

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html;
import 'package:markdown/markdown.dart' as md;

/// Preview a draft locally. AniList also interprets single newlines as breaks
/// and uses three tildes for centering rather than a fenced code block.
String previewAniListMarkdown(String draft) {
  final source = draft.trim();
  final centered =
      source.length >= 6 && source.startsWith('~~~') && source.endsWith('~~~');
  final body = md.markdownToHtml(
    centered ? source.substring(3, source.length - 3) : source,
    extensionSet: md.ExtensionSet.commonMark,
    inlineSyntaxes: [
      _AniListLineBreak(),
      _AniListSpoilerDelimiter(),
      md.StrikethroughSyntax(),
    ],
  );
  return centered ? '<center>$body</center>' : body;
}

// Parse these before Markdown's single-tilde strikethrough, which would
// otherwise expose a spoiler as crossed-out but still readable text.
class _AniListSpoilerDelimiter extends md.InlineSyntax {
  _AniListSpoilerDelimiter() : super(r'~!|!~');

  @override
  bool onMatch(md.InlineParser parser, Match match) {
    parser.addNode(md.Text(match[0]!));
    return true;
  }
}

class _AniListLineBreak extends md.InlineSyntax {
  _AniListLineBreak() : super(r'\n');

  @override
  bool onMatch(md.InlineParser parser, Match match) {
    parser.addNode(md.Element.empty('br'));
    return true;
  }
}

/// Most content is the result of AniList's HTML v2 parser. Old activity
/// responses can also contain escaped HTML in a code fence because AniList's
/// centering delimiter is three tildes. Only repair that distinctive shape.
/// Actual code examples are left alone.
String _legacyCenter(String source) {
  if (!source.startsWith('<pre><code class="language-') ||
      !(source.contains('&lt;img ') || source.contains('markdown_spoiler'))) {
    return source;
  }
  final code = html.parseFragment(source).querySelector('pre > code');
  final marker = code?.attributes['class'] ?? '';
  if (code == null || !marker.startsWith('language-')) return source;
  final title = marker.substring('language-'.length);
  if (!title.contains(' ') && title.isNotEmpty) return source;
  return '<center>$title\n${code.text}</center>';
}

const _escape = HtmlEscape(HtmlEscapeMode.attribute);
final _imageLink = RegExp(
  r'\.(?:png|jpe?g|gif|webp|bmp|avif)$',
  caseSensitive: false,
);

bool aniListImageLink(String url) {
  final uri = Uri.tryParse(url);
  return uri != null && _imageLink.hasMatch(uri.path);
}

/// Keep link handling identical for markup in posts, replies and biographies.
/// Relative paths are AniList links. Image loads never receive OAuth headers.
String? aniListMarkupUrl(String? raw, {bool image = false}) {
  var value = raw?.trim() ?? '';
  if (value.isEmpty ||
      value.length > 4096 ||
      value.contains(r'\') ||
      RegExp(r'[\x00-\x1f]').hasMatch(value)) {
    return null;
  }
  if (value.startsWith('//')) value = 'https:$value';
  if (value.startsWith('/')) value = 'https://anilist.co$value';
  final uri = Uri.tryParse(value);
  if (uri == null ||
      !{'https', 'http'}.contains(uri.scheme) ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty) {
    return null;
  }
  if (image) {
    // User supplied images load automatically. Refuse explicit network
    // addresses, non-web ports and local hostnames.
    final host = uri.host.toLowerCase();
    if (!host.contains('.') ||
        host.endsWith('.local') ||
        host.endsWith('.localhost') ||
        host.endsWith('.internal') ||
        host.endsWith('.lan') ||
        !RegExp(r'^[a-z0-9-]+(?:\.[a-z0-9-]+)*\.[a-z]{2,63}$').hasMatch(host) ||
        (uri.hasPort && uri.port != 443 && uri.port != 80)) {
      return null;
    }
  }
  return uri.toString();
}

/// AniList also accepts posts copied from forums. These optional extensions
/// run on text outside code and never create executable elements.
String _forumTags(String input) {
  // The forum syntax may be embedded in HTML already. Preserve the original
  // query string rather than turning &amp; into a literal part of the URL.
  String attribute(String text) =>
      _escape.convert(text.trim().replaceAll('&amp;', '&'));
  String anchor(String url, String label) =>
      '<a href="${attribute(url)}">$label</a>';
  String image(String url, String width, String alt) =>
      '<img width="$width" src="${attribute(url)}" alt="${attribute(alt)}">';
  String expand(String source) {
    String pair(String name, String tag) => source
        .replaceAll(RegExp('\\[$name\\]', caseSensitive: false), '<$tag>')
        .replaceAll(RegExp('\\[/$name\\]', caseSensitive: false), '</$tag>');
    if (source.contains('[')) {
      source = source.replaceAllMapped(
        RegExp(
          r'\[img(?:=(\d{1,4}%?))?\]\s*([^<\[\]]+?)\s*\[/img\]',
          caseSensitive: false,
        ),
        (m) => image(m[2]!, m[1] ?? '', ''),
      );
      source = source.replaceAllMapped(
        RegExp(
          r'\[url(?:=([^\]<\n]+))?\]([^<\[]+)\[/url\]',
          caseSensitive: false,
        ),
        (m) => anchor(m[1] ?? m[2]!, m[2]!),
      );
      source = source.replaceAllMapped(
        RegExp(
          r'(!?)\[([^\]\n<>]*)\]\(((?:https?://|/)[^\s<>()]+)\)',
          caseSensitive: false,
        ),
        (m) => m[1] == '!' ? image(m[3]!, '', m[2]!) : anchor(m[3]!, m[2]!),
      );
      source = source.replaceAllMapped(
        RegExp(r'\[quote(?:=([^\]<\n]+))?\]', caseSensitive: false),
        (m) => m[1] == null
            ? '<blockquote>'
            : '<blockquote><strong>${m[1]}</strong><br>',
      );
      source = source.replaceAll(
        RegExp(r'\[/quote\]', caseSensitive: false),
        '</blockquote>',
      );
      source = source.replaceAllMapped(
        RegExp(r'\[spoiler(?:=([^\]<\n]+))?\]', caseSensitive: false),
        (m) =>
            '<span class="markdown_spoiler" data-label="${_escape.convert(m[1] ?? '')}">',
      );
      source = source.replaceAll(
        RegExp(r'\[/spoiler\]', caseSensitive: false),
        '</span>',
      );
      for (final tag in const {
        'b': 'strong',
        'i': 'em',
        'u': 'u',
        's': 'del',
        'center': 'center',
      }.entries) {
        source = pair(tag.key, tag.value);
      }
    }
    source = source.replaceAllMapped(
      RegExp(r'img(\d{1,4}%?)?\((https?://[^\s<>()]+)\)', caseSensitive: false),
      (m) => image(m[2]!, m[1] ?? '', ''),
    );
    source = source
        .replaceAll('~!', '<span class="markdown_spoiler">')
        .replaceAll('!~', '</span>');
    return source;
  }

  // Legacy fences and inlined forum source codes may contain literal tags.
  final legacy =
      input.length >= 6 && input.startsWith('~~~') && input.endsWith('~~~');
  var source = legacy
      ? '<center>${input.substring(3, input.length - 3)}</center>'
      : _legacyCenter(input);
  if (legacy || source != input) {
    source = source.replaceAllMapped(
      RegExp(r'^[ \t]*---[ \t]*\r?$', multiLine: true),
      (_) => '<hr>',
    );
    source = source.replaceAllMapped(
      RegExp(r'^#\s*<a>__(.*?)__</a>', multiLine: true),
      (m) => '<h1>${m[1]}</h1>',
    );
    source = source.replaceAll(RegExp(r'\r?\n'), '<br>');
  }
  if (!source.contains('[') &&
      !source.contains('~!') &&
      !source.contains('img(') &&
      !RegExp(r'img\d+%?\(').hasMatch(source)) {
    return source;
  }
  String outsideCode(String source) {
    if (source.contains('[')) {
      // Auto-linking may swallow the closing bracket in [img]URL[/img].
      source = source.replaceAllMapped(
        RegExp(
          r'\[(img|url)(=\d+%?)?\]\s*<a\b[^>]*>([^<]*)</a>(\]?)(?:\s*\[/\1\])?',
          caseSensitive: false,
        ),
        (m) =>
            '[${m[1]}${m[2] ?? ''}]${m[3]!.replaceFirst(RegExp(r'\[/(img|url)\]?$', caseSensitive: false), '')}[/${m[1]}]',
      );
    }
    // Expand only the text between existing tags. Literal brackets and
    // spoiler markers are valid in image descriptions and signed URLs.
    return source.splitMapJoin(
      RegExp(r'''<!--[\s\S]*?-->|</?[a-zA-Z](?:[^<>"']|"[^"]*"|'[^']*')*>'''),
      onMatch: (match) => match[0]!,
      onNonMatch: expand,
    );
  }

  return source.splitMapJoin(
    RegExp(
      r'<(pre|code)\b[^>]*>[\s\S]*?</\1>|\[code\]([\s\S]*?)\[/code\]',
      caseSensitive: false,
    ),
    onMatch: (m) => m[2] == null
        ? m[0]!
        : '<pre><code>${const HtmlEscape().convert(m[2]!)}</code></pre>',
    onNonMatch: outsideCode,
  );
}

/// HTML5 closes inline spans at paragraph boundaries. Isolate v1 spoilers
/// before parsing to keep a malformed multi-block range hidden as a unit.
dom.DocumentFragment parseAniListMarkup(String input) {
  final source = _forumTags(input.trim());
  final parts = <String>[];
  final outer = StringBuffer();
  var cursor = 0;
  var depth = 0;
  final spans = RegExp(r'<(/?)span\b[^>]*>', caseSensitive: false);
  final spoiler = RegExp(r'\b(markdown[_-])?spoiler\b', caseSensitive: false);
  for (final match in spans.allMatches(source)) {
    final opening = match[1]!.isEmpty;
    if (depth == 0) {
      if (!opening || !spoiler.hasMatch(match[0]!)) continue;
      outer.write(source.substring(cursor, match.start));
      final label =
          html
              .parseFragment(match[0]!)
              .querySelector('span')
              ?.attributes['data-label'] ??
          '';
      outer.write(
        '<shiori-spoiler data-label="${_escape.convert(label)}"></shiori-spoiler>',
      );
      cursor = match.end;
      depth = 1;
    } else if (opening) {
      depth++;
    } else if (--depth == 0) {
      parts.add(source.substring(cursor, match.start));
      cursor = match.end;
    }
  }
  if (depth > 0) {
    parts.add(source.substring(cursor));
  } else {
    outer.write(source.substring(cursor));
  }
  final result = html.parseFragment(outer.toString());
  final placeholders = result.querySelectorAll('shiori-spoiler');
  for (var i = 0; i < parts.length && i < placeholders.length; i++) {
    placeholders[i].append(html.parseFragment(parts[i]));
  }
  return result;
}

/// Copy plain visible text only. A quote must not turn a spoiler into public
/// text or silently attach a hidden picture to the outgoing reply.
String aniListQuoteExcerpt(String source) {
  final doc = parseAniListMarkup(source);
  for (final node in doc.querySelectorAll(
    'shiori-spoiler, .spoiler, .markdown-spoiler, .markdown_spoiler, details, '
    'blockquote, script, style, noscript, object, template, svg, form, audio, video, iframe',
  )) {
    node.remove();
  }
  for (final node in doc.querySelectorAll(
    'p,br,div,li,h1,h2,h3,h4,h5,h6,tr,hr',
  )) {
    node.append(dom.Text(' '));
  }
  final value = (doc.text ?? '').replaceAll(RegExp(r'\s+'), ' ').trim();
  // Keep the excerpt short, even on long reviews or repeated forum replies.
  final excerpt = String.fromCharCodes(value.runes.take(200));
  final safe = excerpt.replaceAllMapped(
    RegExp(r'[\\*_~<>\[\]()#]'),
    (m) => '\\${m[0]}',
  );
  return excerpt.length == value.length ? safe : '$safe…';
}
