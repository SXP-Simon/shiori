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
                TextButton(
                  onPressed: () => close(sheet, false),
                  child: Text(sheet.tr('取消', 'Cancel')),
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

  Widget _imagePrompt(String url) => OutlinedButton(
    onPressed: () => setState(() => (_approvedImages ??= {}).add(url)),
    style: OutlinedButton.styleFrom(
      alignment: Alignment.centerLeft,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Icon(Icons.image_outlined, size: 18),
            const SizedBox(width: 8),
            Expanded(child: Text(context.tr('加载外部图片', 'Load external image'))),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          Uri.parse(url).origin,
          textDirection: TextDirection.ltr,
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
            color: context.nouveau.scheme.onSurfaceVariant,
          ),
        ),
      ],
    ),
  );

  List<_Block> _blocks(BuildContext context) {
    final scheme = context.nouveau.scheme;
    final theme = Theme.of(context).textTheme;
    final base = (widget.preview ? theme.bodySmall : theme.bodyMedium)!
        .copyWith(color: scheme.onSurfaceVariant, height: 1.55);
    final blocks = <_Block>[];
    final runs = <InlineSpan>[];
    var centered = false;
    var quote = 0;
    var breaks = 0;
    final listNumbers = <int?>[];

    void flush() {
      breaks = 0;
      if (runs.isEmpty) return;
      blocks.add(
        _Block(
          text: TextSpan(style: base, children: List.of(runs)),
          centered: centered,
          quote: quote,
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
      blocks.add(
        _Block(
          picture: (url: url, width: width.trim(), alt: alt.trim()),
          centered: centered,
          quote: quote,
        ),
      );
    }

    void link(dom.Node node, String url, String caption, TextStyle style) {
      write(
        caption,
        style.copyWith(color: scheme.primary, fontWeight: FontWeight.w600),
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
        if (blocks.isEmpty || !blocks.last.divider) {
          blocks.add(_Block(divider: true, quote: quote));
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
          style.copyWith(
            color: scheme.primary,
            fontWeight: FontWeight.w600,
            backgroundColor: scheme.primaryContainer.withValues(alpha: .55),
          ),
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
          _Block(
            text: TextSpan(
              style: base.copyWith(
                fontFamily: 'monospace',
                fontSize: base.fontSize! * .94,
                height: 1.5,
              ),
              text: node.text.trimRight(),
            ),
            code: true,
            quote: quote,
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
          style.copyWith(color: scheme.primary),
        );
        if (n != null) listNumbers.last = n + 1;
      }
      final next = switch (tag) {
        'h1' || 'h2' || 'h3' || 'h4' || 'h5' || 'h6' => style.copyWith(
          fontSize:
              base.fontSize! *
              (tag == 'h1'
                  ? 1.42
                  : tag == 'h2'
                  ? 1.28
                  : 1.14),
          height: 1.35,
          fontWeight: FontWeight.w700,
          color: scheme.onSurface,
        ),
        'strong' || 'b' || 'th' => style.copyWith(
          color: scheme.onSurface,
          fontWeight: FontWeight.w700,
        ),
        'i' || 'em' => style.copyWith(fontStyle: FontStyle.italic),
        'del' ||
        's' ||
        'strike' => style.copyWith(decoration: TextDecoration.lineThrough),
        'u' => style.copyWith(decoration: TextDecoration.underline),
        'code' => style.copyWith(
          fontFamily: 'monospace',
          backgroundColor: scheme.surfaceContainerHighest,
        ),
        'small' ||
        'sup' ||
        'sub' => style.copyWith(fontSize: base.fontSize! * .82),
        _ => style,
      };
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
    return blocks;
  }

  @override
  Widget build(BuildContext context) {
    final blocks = _blocks(context);
    final scheme = context.nouveau.scheme;
    final collapsible = widget.preview || widget.expandable;
    return LayoutBuilder(
      builder: (context, box) {
        final gallery = <String>[];
        final children = <Widget>[];
        var remaining = widget.preview ? 8 : 5;
        final maxImages = widget.preview ? 2 : 1;
        var exceeds = false;
        var pictures = 0;
        for (final (index, block) in blocks.indexed) {
          final indent = block.quote.clamp(0, 3) * 10.0;
          final pic = block.picture;
          final text = block.text;
          Widget child;
          if (pic != null) {
            pictures++;
            if (collapsible && pictures > maxImages) {
              exceeds = true;
              if (!_expanded) continue;
            }
            if (widget.privateMessage &&
                _approvedImages?.contains(pic.url) != true) {
              child = _imagePrompt(pic.url);
            } else {
              // Only approved images enter the gallery. PageView can preload
              // neighbours, so guarding the inline widget alone is not enough.
              final number = gallery.length;
              gallery.add(pic.url);
              child = AniListInlineImage(
                key: ValueKey((index, pic.url)),
                url: pic.url,
                alt: pic.alt,
                width: pic.width,
                gallery: gallery,
                index: number,
                preview: widget.preview && !_expanded,
                centered: block.centered,
                privateSession: widget.privateMessage
                    ? widget.controller.aniListSession
                    : null,
              );
            }
          } else if (block.divider) {
            if (collapsible && !_expanded && remaining <= 0) continue;
            child = Divider(height: 10, color: context.nouveau.hairline);
          } else if (text != null) {
            int? limit;
            if (collapsible) {
              if (remaining <= 0) {
                exceeds = true;
                if (!_expanded) continue;
              } else {
                final painter =
                    TextPainter(
                      text: text,
                      textDirection: Directionality.of(context),
                      textScaler: MediaQuery.textScalerOf(context),
                      maxLines: remaining,
                    )..layout(
                      maxWidth: (box.maxWidth - indent - (block.code ? 20 : 0))
                          .clamp(1.0, double.infinity),
                    );
                if (painter.didExceedMaxLines) {
                  exceeds = true;
                  if (!_expanded) limit = remaining;
                  remaining = 0;
                } else {
                  remaining -= painter.computeLineMetrics().length;
                }
                painter.dispose();
              }
            }
            child = Text.rich(
              text,
              textAlign: block.centered ? TextAlign.center : TextAlign.start,
              maxLines: limit,
              overflow: limit == null
                  ? TextOverflow.clip
                  : TextOverflow.ellipsis,
            );
            if (block.code) {
              child = Container(
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(12),
                ),
                padding: const EdgeInsets.all(10),
                child: child,
              );
            }
          } else {
            continue;
          }
          if (block.quote > 0) {
            child = Container(
              padding: EdgeInsets.only(left: indent, top: 4, bottom: 4),
              decoration: BoxDecoration(
                color: scheme.primary.withValues(alpha: .05),
                border: Border(
                  left: BorderSide(
                    color: scheme.primary.withValues(alpha: .52),
                    width: 2,
                  ),
                ),
              ),
              child: child,
            );
          }
          children.add(
            Padding(
              padding: EdgeInsets.only(
                top: children.isEmpty
                    ? 0
                    : block.quote > 0
                    ? 4
                    : widget.preview
                    ? 7
                    : 10,
              ),
              child: child,
            ),
          );
        }
        if (exceeds) {
          children.add(
            Align(
              alignment: Alignment.centerLeft,
              child: PrismPress(
                onTap: () => setState(() => _expanded = !_expanded),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        _expanded
                            ? context.tr('收起', 'Show less')
                            : context.tr('展开全文', 'Read more'),
                        style: Theme.of(context).textTheme.labelMedium
                            ?.copyWith(color: scheme.primary),
                      ),
                      Icon(
                        _expanded
                            ? Icons.expand_less_rounded
                            : Icons.expand_more_rounded,
                        color: scheme.primary,
                        size: 18,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        }
        final body = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: children,
        );
        return widget.preview ? body : SelectionArea(child: body);
      },
    );
  }
}

class _Block {
  const _Block({
    this.text,
    this.picture,
    this.centered = false,
    this.quote = 0,
    this.code = false,
    this.divider = false,
  });
  final TextSpan? text;
  final ({String url, String width, String alt})? picture;
  final bool centered;
  final int quote;
  final bool code;
  final bool divider;
}
