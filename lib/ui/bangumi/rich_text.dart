import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:shiori/core/share/shiori_share.dart';
import 'package:shiori/data/anilist/anilist_link.dart';
import 'package:shiori/data/bangumi/bangumi_bbcode.dart';
import 'package:shiori/data/bangumi_bridge.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/anilist/images.dart';
import 'package:shiori/ui/anilist/navigation.dart';
import 'package:shiori/ui/bangumi/common.dart';
import 'package:shiori/ui/bangumi/navigation.dart';
import 'package:shiori/ui/bangumi/routes.dart';
import 'package:shiori_ui/shiori_ui.dart';

/// Native BBCode & rich-text renderer for Bangumi comments, topics, blogs,
/// bios and episode discussions.
///
/// Mirrors [AniListRichText]: parses once via the LRU-cached AST in
/// [parseBangumiBbcode], separates text paragraphs from quotes, code blocks and
/// inline images so collapsing never clips artwork, routes Bangumi imagery
/// through [NouveauNetworkImageScope] (ECH / custom mirror), and keeps hidden
/// spoilers out of both the widget tree and the accessibility tree until
/// explicitly revealed.
class BgmBody extends StatefulWidget {
  const BgmBody(
    this.value, {
    super.key,
    this.controller,
    this.full = false,
    this.preview = false,
    this.selectable = false,
  });

  final String value;
  final AppController? controller;
  final bool full;
  final bool preview;

  /// Avoid wrapping every cell of a long SliverList in its own [SelectionArea]
  /// (each registers a separate SelectableRegion + FocusNode). Prefer enabling
  /// [selectable] on the OP / full article or wrapping a page once.
  final bool selectable;

  @override
  State<BgmBody> createState() => _BgmBodyState();
}

class _BgmBodyState extends State<BgmBody> {
  late BgmBbcodeDocument _doc;
  final _gestures = <TapGestureRecognizer>[];
  final _revealedGroups = <int>{};
  bool _showAllSpoilers = false;
  bool _expanded = false;

  @override
  void initState() {
    super.initState();
    _doc = parseBangumiBbcode(widget.value);
  }

  @override
  void didUpdateWidget(covariant BgmBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.value != widget.value) {
      _doc = parseBangumiBbcode(widget.value);
      _showAllSpoilers = false;
      _revealedGroups.clear();
      _expanded = false;
    }
  }

  @override
  void dispose() {
    _clearGestures();
    super.dispose();
  }

  void _clearGestures() {
    for (final g in _gestures) {
      g.dispose();
    }
    _gestures.clear();
  }

  TapGestureRecognizer _tap(VoidCallback onTap) {
    final r = TapGestureRecognizer()..onTap = onTap;
    _gestures.add(r);
    return r;
  }

  bool _isRevealed(int spoilerGroup) =>
      spoilerGroup == 0 ||
      _showAllSpoilers ||
      _revealedGroups.contains(spoilerGroup);

  void _toggleSpoilerGroup(int group) {
    setState(() {
      if (_showAllSpoilers) {
        _showAllSpoilers = false;
        _revealedGroups.clear();
      } else if (!_revealedGroups.remove(group)) {
        _revealedGroups.add(group);
        _expanded = true;
      }
    });
  }

  void _toggleAllSpoilers() {
    setState(() {
      _showAllSpoilers = !_showAllSpoilers;
      if (!_showAllSpoilers) _revealedGroups.clear();
    });
  }

  Future<void> _openUrl(String url) async {
    final app = widget.controller;
    if (app != null) {
      final bgm = BangumiLink.parse(url);
      if (bgm != null) {
        await pushBgm<void>(context, bangumiPage(app, bgm));
        return;
      }
      final al = AniListLink.parse(url);
      if (al != null) {
        await openAniListUrl(context, app, url);
        return;
      }
    }
    await ShioriShare.openWithFeedback(context, url);
  }

  Future<void> _openMention(String username) async {
    final app = widget.controller;
    if (app != null) {
      await openBgmUser(context, app, username);
    } else {
      await ShioriShare.openWithFeedback(
        context,
        'https://bgm.tv/user/${Uri.encodeComponent(username)}',
      );
    }
  }

  List<InlineSpan> _buildInlineSpans(
    BuildContext context,
    List<BgmInline> inlines,
    NouveauPostTypography type, {
    required bool inQuote,
    required bool interactive,
  }) {
    final spans = <InlineSpan>[];
    final emittedHiddenGroups = <int>{};
    final spoilerPillStyle = type.hidden;

    for (final item in inlines) {
      final group = item.spoilerGroup;
      if (!_isRevealed(group)) {
        if (emittedHiddenGroups.add(group)) {
          spans.add(
            TextSpan(
              text: widget.preview
                  ? ' ••• '
                  : context.tr(' 剧透内容 ', ' Spoiler '),
              style: spoilerPillStyle,
              recognizer: interactive
                  ? _tap(() => _toggleSpoilerGroup(group))
                  : null,
              mouseCursor: interactive
                  ? SystemMouseCursors.click
                  : MouseCursor.defer,
            ),
          );
        }
        continue;
      }

      if (item is BgmSmileyInline) {
        spans.add(
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: NouveauInlineEmote(
              image: NetworkImage(item.url),
              fallback: item.raw,
            ),
          ),
        );
        continue;
      }

      if (item is BgmTextInline) {
        if (item.text.isEmpty) continue;
        final hasLink = interactive && item.url != null;
        final hasMention = interactive && item.mention != null;
        final style = type.span(
          bold: item.style.bold,
          italic: item.style.italic,
          underline: item.style.underline,
          strike: item.style.strike,
          color: item.style.color,
          fontSize: item.style.fontSize,
          link: item.url != null,
          mention: item.mention != null,
          quote: inQuote,
          highlighted: group != 0,
        );
        spans.add(
          TextSpan(
            text: item.text,
            style: style,
            recognizer: hasLink
                ? _tap(() => _openUrl(item.url!))
                : hasMention
                ? _tap(() => _openMention(item.mention!))
                : null,
            mouseCursor: hasLink || hasMention
                ? SystemMouseCursors.click
                : MouseCursor.defer,
          ),
        );
      }
    }
    return spans;
  }

  Widget _buildPreview(BuildContext context) {
    final type = NouveauPostTypography.of(context, preview: true);
    final base = type.body;
    final spans = <InlineSpan>[];
    var imageCount = 0;

    for (final block in _doc.blocks) {
      if (!_isRevealed(block.spoilerGroup)) {
        if (spans.isNotEmpty) spans.add(const TextSpan(text: ' '));
        spans.add(TextSpan(text: ' ••• ', style: type.hidden));
        continue;
      }
      switch (block) {
        case BgmImageBlock():
          imageCount++;
        case BgmDividerBlock():
          break;
        case BgmCodeBlock(:final code):
          if (spans.isNotEmpty) spans.add(const TextSpan(text: ' '));
          spans.add(
            TextSpan(text: code.replaceAll('\n', ' '), style: type.inlineCode),
          );
        case BgmParagraphBlock(:final inlines, :final quoteDepth):
          if (spans.isNotEmpty) spans.add(const TextSpan(text: ' '));
          if (quoteDepth > 0) {
            spans.add(TextSpan(text: '“', style: base));
          }
          spans.addAll(
            _buildInlineSpans(
              context,
              inlines,
              type,
              inQuote: quoteDepth > 0,
              interactive: false,
            ),
          );
          if (quoteDepth > 0) {
            spans.add(TextSpan(text: '”', style: base));
          }
      }
    }
    if (imageCount > 0) {
      if (spans.isNotEmpty) spans.add(const TextSpan(text: ' '));
      spans.add(
        TextSpan(
          text: imageCount == 1
              ? context.tr('[图片]', '[Image]')
              : context.tr('[图片 ×$imageCount]', '[Images ×$imageCount]'),
          style: type.imageLabel,
        ),
      );
    }
    if (spans.isEmpty) return const SizedBox.shrink();
    return Text.rich(
      TextSpan(style: base, children: spans),
      maxLines: 3,
      overflow: TextOverflow.ellipsis,
    );
  }

  @override
  Widget build(BuildContext context) {
    _clearGestures();
    if (_doc.isEmpty) return const SizedBox.shrink();
    if (widget.preview) return _buildPreview(context);

    final type = NouveauPostTypography.of(context);

    final collapsible = !widget.full;
    const collapsedMaxImages = 2;
    const collapsedMaxLines = 7;

    // Collect all currently visible image URLs for swipeable fullscreen gallery.
    final gallery = <String>[
      for (final block in _doc.blocks)
        if (block is BgmImageBlock && _isRevealed(block.spoilerGroup))
          block.url,
    ];

    final children = <Widget>[];
    final hiddenBlockSpoilers = <int>{};
    var shownImages = 0;
    var hiddenExtraImages = 0;
    var approxLines = 0;
    var truncated = false;
    var galleryIndex = 0;

    for (final (blockIndex, block) in _doc.blocks.indexed) {
      if (block.spoilerGroup != 0 && !_isRevealed(block.spoilerGroup)) {
        if (hiddenBlockSpoilers.add(block.spoilerGroup)) {
          children.add(
            Padding(
              padding: EdgeInsets.only(top: children.isEmpty ? 0 : 8),
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: ActionChip(
                  visualDensity: VisualDensity.compact,
                  avatar: const Icon(Icons.visibility_outlined, size: 15),
                  label: Text(context.tr('点按查看剧透内容', 'Tap to reveal spoiler')),
                  onPressed: () => _toggleSpoilerGroup(block.spoilerGroup),
                ),
              ),
            ),
          );
        }
        continue;
      }

      final Widget built;
      switch (block) {
        case BgmDividerBlock():
          if (collapsible && !_expanded && approxLines >= collapsedMaxLines) {
            truncated = true;
            continue;
          }
          built = Divider(height: 12, color: context.nouveau.hairline);

        case BgmCodeBlock(:final code):
          final codeLines = '\n'.allMatches(code).length + 1;
          if (collapsible && !_expanded && approxLines >= collapsedMaxLines) {
            truncated = true;
            continue;
          }
          approxLines += math.min(codeLines, 6);
          final displayCode = collapsible && !_expanded && codeLines > 6
              ? '${code.split('\n').take(6).join('\n')}\n…'
              : code;
          if (collapsible && !_expanded && codeLines > 6) {
            truncated = true;
          }
          built = NouveauCodeBlock(
            scrollable: true,
            child: Text(displayCode, style: type.code),
          );

        case BgmImageBlock(:final url, :final width, :final height):
          final currentGalleryIndex = galleryIndex++;
          shownImages++;
          if (collapsible && !_expanded && shownImages > collapsedMaxImages) {
            truncated = true;
            hiddenExtraImages++;
            continue;
          }
          built = BgmInlineImage(
            key: ValueKey((blockIndex, url)),
            url: url,
            desiredWidth: width,
            desiredHeight: height,
            gallery: gallery,
            index: currentGalleryIndex,
            compact: collapsible && !_expanded,
          );

        case BgmParagraphBlock(:final inlines, :final align, :final quoteDepth):
          final spans = _buildInlineSpans(
            context,
            inlines,
            type,
            inQuote: quoteDepth > 0,
            interactive: true,
          );
          if (spans.isEmpty) continue;
          final remaining = collapsedMaxLines - approxLines;
          if (collapsible && !_expanded && remaining <= 0) {
            truncated = true;
            continue;
          }
          final plainEstimate = inlines.fold<int>(
            0,
            (sum, e) => sum + (e is BgmTextInline ? e.text.length : 2),
          );
          final breakEstimate = inlines.fold<int>(
            0,
            (sum, e) =>
                sum + (e is BgmTextInline ? '\n'.allMatches(e.text).length : 0),
          );
          final estLines = math.max(
            breakEstimate + 1,
            (plainEstimate / 28).ceil(),
          );
          int? maxLines;
          if (collapsible && !_expanded && estLines > remaining) {
            maxLines = math.max(2, remaining);
            truncated = true;
          }
          approxLines += math.min(estLines, remaining);
          built = Text.rich(
            TextSpan(style: type.body, children: spans),
            textAlign: switch (align) {
              BgmAlign.center => TextAlign.center,
              BgmAlign.end => TextAlign.end,
              BgmAlign.start => TextAlign.start,
            },
            maxLines: maxLines,
            overflow: maxLines == null
                ? TextOverflow.visible
                : TextOverflow.ellipsis,
          );
      }

      final wrapped = NouveauQuoteBlock.attributed(
        depth: block.quoteDepth,
        author: block.quoteAuthor,
        child: built,
      );
      children.add(
        Padding(
          padding: EdgeInsets.only(
            top: children.isEmpty ? 0 : (block.quoteDepth > 0 ? 6 : 8),
          ),
          child: wrapped,
        ),
      );
    }

    final isLong =
        collapsible &&
        (truncated ||
            _doc.visiblePlainLength > 210 ||
            _doc.visibleLineBreaks > 6 ||
            gallery.length > collapsedMaxImages);

    final bodyColumn = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: children,
    );

    final content = widget.selectable
        ? SelectionArea(child: bodyColumn)
        : bodyColumn;

    if (!_doc.hasSpoilers && !isLong) return content;

    final expandLabel = _expanded
        ? context.tr('收起', 'Collapse')
        : hiddenExtraImages > 0
        ? context.tr(
            '展开全文 (+$hiddenExtraImages 图)',
            'Read more (+$hiddenExtraImages imgs)',
          )
        : context.tr('展开全文', 'Read more');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        content,
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: NouveauPostActions(
            actions: [
              if (_doc.hasSpoilers)
                NouveauPostAction(
                  onPressed: _toggleAllSpoilers,
                  icon: _showAllSpoilers
                      ? Icons.visibility_off_outlined
                      : Icons.visibility_outlined,
                  label: _showAllSpoilers
                      ? context.tr('隐藏剧透', 'Hide spoilers')
                      : context.tr('显示剧透', 'Show spoilers'),
                ),
              if (isLong)
                NouveauPostAction(
                  onPressed: () => setState(() => _expanded = !_expanded),
                  icon: _expanded
                      ? Icons.expand_less_rounded
                      : Icons.expand_more_rounded,
                  label: expandLabel,
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Inline Bangumi post image with bounded memory decoding, rounded container,
/// retry action on failure, and tap-to-zoom fullscreen gallery.
class BgmInlineImage extends StatelessWidget {
  const BgmInlineImage({
    super.key,
    required this.url,
    required this.gallery,
    required this.index,
    this.desiredWidth,
    this.desiredHeight,
    this.compact = false,
  });

  final String url;
  final List<String> gallery;
  final int index;
  final double? desiredWidth;
  final double? desiredHeight;
  final bool compact;

  @override
  Widget build(BuildContext context) => NouveauInlineImage(
    image: NetworkImage(url),
    width: desiredWidth,
    height: desiredHeight,
    compact: compact,
    reserveSpace: false,
    semanticLabel: context.tr('帖子配图，轻触放大', 'Post image. Tap to zoom.'),
    onTap: () =>
        showAniListImage(context, url, '', images: gallery, index: index),
  );
}
