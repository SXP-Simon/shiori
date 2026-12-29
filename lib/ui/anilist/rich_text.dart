import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:html/dom.dart' as dom;
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/data/anilist/anilist_link.dart';
import 'package:shiori/data/anilist/anilist_markup.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/state/app_controller.dart';

import 'images.dart';
import 'navigation.dart';
import 'private_content.dart';

/// A native renderer for AniList posts, bios, reviews and nested replies.
/// Build text and media separately so text scaling, selection and collapsing
/// never truncate a picture. There is no browser or executable HTML here.
class AniListRichText extends StatefulWidget {
  const AniListRichText({
    super.key,
    required this.controller,
    required this.source,
    this.preview = false,
    this.expandable = false,
    this.privateMessage = false,
  });
  final AppController controller;
  final String source;
  final bool preview;
  final bool expandable;
  final bool privateMessage;
  @override
  State<AniListRichText> createState() => _AniListRichTextState();
}

class _AniListRichTextState extends State<AniListRichText> {
  late dom.DocumentFragment _document;
  final _gestures = <dom.Node, TapGestureRecognizer>{};
  final _shown = <dom.Node>{};
  Set<String>? _approvedImages;
  late int _epoch;
  bool _expanded = false;

  @override
  void initState() {
    super.initState();
    _parse();
  }

  void _parse() {
    _epoch = widget.controller.aniListSession.epoch;
    _document = parseAniListMarkup(widget.source);
    _expanded = false;
    _shown.clear();
    _approvedImages = null;
  }

  @override
  void didUpdateWidget(covariant AniListRichText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.source != widget.source ||
        oldWidget.privateMessage != widget.privateMessage ||
        (widget.privateMessage &&
            _epoch != widget.controller.aniListSession.epoch) ||
        oldWidget.controller != widget.controller) {
      _clearGestures();
      _parse();
    }
  }

  void _clearGestures() {
    for (final gesture in _gestures.values) {
      gesture.dispose();
    }
    _gestures.clear();
  }

  @override
  void dispose() {
    _clearGestures();
    super.dispose();
  }

  Future<void> _openLink(String url) async {
    final controller = widget.controller;
    if (widget.privateMessage && _epoch != controller.aniListSession.epoch) {
      return;
    }
    if (widget.privateMessage &&
        AniListLink.parse(url, relative: true) == null) {
      final session = controller.aniListSession;
      final epoch = session.epoch;
      final destination = Uri.parse(url).origin;
      void close(BuildContext sheet, bool open) {
        if (ModalRoute.of(sheet)?.isCurrent == true) Navigator.pop(sheet, open);
      }

      final approved = await showNouveauGlassBottomSheet<bool>(
        context: context,
        title: context.tr('前往外部网站？', 'Open external website?'),
        titleIcon: Icons.open_in_new_rounded,
        child: aniListPrivateOverlay(
          session,
          epoch,
          Builder(
            builder: (sheet) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Present the actual origin, never the sender's link label
                // or a truncated hostname. Do not display sensitive queries.
                Text(destination, textDirection: TextDirection.ltr),
                const SizedBox(height: 16),
                NouveauVineButton(
                  label: sheet.tr('打开链接', 'Open link'),
                  onPressed: () => close(sheet, true),
                ),
                NouveauButton(
                  variant: NouveauButtonVariant.text,
                  onPressed: () => close(sheet, false),
                  label: Text(sheet.tr('取消', 'Cancel')),
                ),
              ],
            ),
          ),
        ),
      );
      if (!mounted ||
          approved != true ||
          epoch != session.epoch ||
          ModalRoute.of(context)?.isCurrent != true) {
        return;
      }
    }
    await openAniListUrl(context, controller, url);
  }

  Widget _imagePrompt(String url) => NouveauImageConsent(
    origin: Uri.parse(url).origin,
    label: context.tr('加载外部图片', 'Load external image'),
    onPressed: () => setState(() => (_approvedImages ??= {}).add(url)),
  );

  ({List<NouveauArticleBlock> blocks, bool moreMedia}) _blocks(
    BuildContext context,
  ) {
    final type = NouveauPostTypography.article(
      context,
      preview: widget.preview,
    );
    final base = type.body;
    final blocks = <NouveauArticleBlock>[];
    final gallery = <String>[];
    final maxImages = widget.preview ? 2 : 1;
    var pictures = 0;
    var moreMedia = false;
    final runs = <InlineSpan>[];
    var centered = false;
    var quote = 0;
    var breaks = 0;
    final listNumbers = <int?>[];

    void flush() {
      breaks = 0;
      if (runs.isEmpty) return;
      blocks.add(
        NouveauArticleBlock.text(
          TextSpan(style: base, children: List.of(runs)),
          centered: centered,
          quoteDepth: quote,
        ),
      );
      runs.clear();
    }

    void write(
      String value,
      TextStyle style, {
      dom.Node? target,
      VoidCallback? tap,
    }) {
      if (value.isEmpty) return;
      if (runs.isEmpty || breaks > 0) {
        value = value.trimLeft();
        if (value.isEmpty) return;
      }
      if (breaks > 0 && runs.isNotEmpty) {
        runs.add(TextSpan(text: '\n' * breaks));
      }
      breaks = 0;
      final recognizer = target != null && tap != null
          ? (_gestures.putIfAbsent(target, TapGestureRecognizer.new)
              ..onTap = tap)
          : null;
      runs.add(
        TextSpan(
          text: value,
          style: style,
          recognizer: recognizer,
          mouseCursor: recognizer == null
              ? MouseCursor.defer
              : SystemMouseCursors.click,
        ),
      );
    }

    void picture(String url, String width, String alt) {
      flush();
      pictures++;
      if ((widget.preview || widget.expandable) && pictures > maxImages) {
        moreMedia = true;
        if (!_expanded) return;
      }
      final Widget image;
      if (widget.privateMessage && _approvedImages?.contains(url) != true) {
        image = _imagePrompt(url);
      } else {
        // A gallery can preload neighbours. Never add hidden or individually
        // unapproved images to the list in the first place.
        final number = gallery.length;
        gallery.add(url);
        image = AniListInlineImage(
          key: ValueKey((blocks.length, url)),
          url: url,
          alt: alt.trim(),
          width: width.trim(),
          gallery: gallery,
          index: number,
          preview: widget.preview && !_expanded,
          centered: centered,
          privateSession: widget.privateMessage
              ? widget.controller.aniListSession
              : null,
        );
      }
      blocks.add(NouveauArticleBlock.embed(image, quoteDepth: quote));
    }

    void link(dom.Node node, String url, String caption, TextStyle style) {
      write(
        caption,
        type.mark(style, NouveauTextMark.link),
        target: node,
        tap: () => _openLink(url),
      );
    }

    void visit(dom.Node node, TextStyle style, int depth, {String? href}) {
      if (depth > 48) return;
      if (node is dom.Text) {
        final content = node.data.replaceAll(RegExp(r'[\t\r\n]+'), ' ');
        if (href != null) {
          link(node, href, content, style);
        } else {
          write(content, style);
        }
        return;
      }
      if (node is! dom.Element) return;
      final tag = node.localName;
      if (const {
        'script',
        'style',
        'object',
        'noscript',
        'svg',
        'template',
        'form',
        'button',
        'audio',
        'head',
      }.contains(tag)) {
        return;
      }
      if (tag == 'br') {
        breaks = (breaks + 1).clamp(1, 2);
        return;
      }
      if (tag == 'hr') {
        flush();
        if (blocks.isEmpty || !blocks.last.isDivider) {
          blocks.add(NouveauArticleBlock.divider(quoteDepth: quote));
        }
        return;
      }
      if (tag == 'img') {
        final alt = node.attributes['alt'] ?? '';
        final url = aniListMarkupUrl(
          node.attributes['src'] ?? node.attributes['data-src'],
          image: true,
        );
        if (url == null) {
          if (alt.isNotEmpty) write(alt, style);
          return;
        }
        picture(url, node.attributes['width'] ?? '', alt);
        if (href != null && href != url) {
          link(node, href, context.tr('图片来源', 'Image source'), style);
        }
        return;
      }
      if (tag == 'video' ||
          tag == 'iframe' ||
          node.classes.contains('youtube')) {
        final id = node.id;
        final url =
            node.classes.contains('youtube') &&
                RegExp(r'^[\w-]{6,24}$').hasMatch(id)
            ? 'https://www.youtube.com/watch?v=$id'
            : aniListMarkupUrl(
                node.attributes['src'] ??
                    node.querySelector('source')?.attributes['src'],
              );
        if (url != null) {
          flush();
          link(node, url, context.tr('▷  打开视频', '▷  Open video'), style);
          flush();
        }
        return;
      }
      final spoiler =
          tag == 'shiori-spoiler' ||
          tag == 'details' ||
          node.classes.any(
            const {'spoiler', 'markdown-spoiler', 'markdown_spoiler'}.contains,
          );
      if (spoiler) {
        // Keep a spoiler on a new line as a separate tap target. A paragraph
        // ending in a forced break otherwise shares its glyph hit test.
        if (breaks > 0 || tag == 'div' || tag == 'details') flush();
        final shown = _shown.contains(node);
        final label =
            node.attributes['data-label']?.trim() ??
            node.querySelector('summary')?.text.trim() ??
            '';
        final custom = label.isNotEmpty && label.toLowerCase() != 'spoiler'
            ? ' · $label'
            : '';
        write(
          shown
              ? (context.isChinese ? ' 收起剧透$custom ' : ' Hide spoiler$custom ')
              : (context.isChinese ? ' 查看剧透$custom ' : ' Show spoiler$custom '),
          type.mark(style, NouveauTextMark.spoiler),
          target: node,
          tap: () => setState(() {
            if (shown) {
              _shown.remove(node);
            } else {
              _shown.add(node);
              _expanded = true;
            }
          }),
        );
        // Never visit hidden descendants, including their links and images.
        if (!shown) return;
      }
      if (tag == 'summary') return;
      if (tag == 'a') {
        final url = aniListMarkupUrl(node.attributes['href']);
        if (url != null) {
          final caption = node.text.trim();
          if (aniListImageLink(url) &&
              (caption.isEmpty || caption == url) &&
              node.querySelector('img, .markdown-spoiler, shiori-spoiler') ==
                  null &&
              aniListMarkupUrl(url, image: true) != null) {
            picture(url, '', '');
            return;
          }
          if (node.nodes.isEmpty) {
            link(node, url, url, style);
            return;
          }
          href = url;
        }
      }
      if (tag == 'pre') {
        flush();
        blocks.add(
          NouveauArticleBlock.text(
            TextSpan(style: type.code, text: node.text.trimRight()),
            code: true,
            quoteDepth: quote,
          ),
        );
        return;
      }
      final block = const {
        'center',
        'p',
        'div',
        'h1',
        'h2',
        'h3',
        'h4',
        'h5',
        'h6',
        'blockquote',
        'ul',
        'ol',
        'li',
        'section',
        'table',
        'tr',
      }.contains(tag);
      if (block) flush();
      final wasCentered = centered;
      if (tag == 'center' || node.attributes['align'] == 'center') {
        centered = true;
      }
      if (tag == 'blockquote') quote++;
      if (tag == 'ul' || tag == 'ol') {
        listNumbers.add(
          tag == 'ul'
              ? null
              : int.tryParse(node.attributes['start'] ?? '') ?? 1,
        );
      }
      if (tag == 'li') {
        final n = listNumbers.lastOrNull;
        write(
          n == null ? '•  ' : '$n.  ',
          type.mark(style, NouveauTextMark.listMarker),
        );
        if (n != null) listNumbers.last = n + 1;
      }
      final mark = switch (tag) {
        'h1' => NouveauTextMark.title,
        'h2' => NouveauTextMark.subtitle,
        'h3' || 'h4' || 'h5' || 'h6' => NouveauTextMark.heading,
        'strong' || 'b' || 'th' => NouveauTextMark.bold,
        'i' || 'em' => NouveauTextMark.italic,
        'del' || 's' || 'strike' => NouveauTextMark.strike,
        'u' => NouveauTextMark.underline,
        'code' => NouveauTextMark.inlineCode,
        'small' || 'sup' || 'sub' => NouveauTextMark.small,
        _ => null,
      };
      final next = mark == null ? style : type.mark(style, mark);
      for (final child in node.nodes) {
        visit(child, next, depth + 1, href: href);
      }
      if (tag == 'td' || tag == 'th') write('   ', style);
      if (block) flush();
      if (tag == 'blockquote') quote--;
      if (tag == 'ul' || tag == 'ol') listNumbers.removeLast();
      centered = wasCentered;
    }

    for (final node in _document.nodes) {
      visit(node, base, 0);
    }
    flush();
    return (blocks: blocks, moreMedia: moreMedia);
  }

  @override
  Widget build(BuildContext context) {
    final content = _blocks(context);
    return NouveauArticle(
      blocks: content.blocks,
      preview: widget.preview,
      collapsedMaxLines: widget.preview
          ? 8
          : widget.expandable
          ? 5
          : null,
      hasMoreContent: content.moreMedia,
      expanded: _expanded,
      onExpansionChanged: (next) => setState(() => _expanded = next),
    );
  }
}
