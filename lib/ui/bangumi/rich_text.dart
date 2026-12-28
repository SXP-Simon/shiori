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

  Color _readableColor(Color color, ColorScheme scheme, Brightness brightness) {
    final lum = color.computeLuminance();
    if (brightness == Brightness.dark && lum < 0.14) {
      return Color.lerp(color, scheme.onSurface, 0.65) ?? scheme.onSurface;
    }
    if (brightness == Brightness.light && lum > 0.84) {
      return Color.lerp(color, scheme.onSurface, 0.55) ?? scheme.onSurface;
    }
    return color;
  }

  TextStyle _resolveTextStyle(
    BgmTextStyle s,
    TextStyle base,
    ColorScheme scheme,
    Brightness brightness, {
    bool isLink = false,
    bool isMention = false,
    bool inQuote = false,
    bool revealedSpoiler = false,
  }) {
    final underline = s.underline || isLink;
    final strike = s.strike;
    final color = isLink || isMention
        ? scheme.primary
        : s.color != null
        ? _readableColor(s.color!, scheme, brightness)
        : inQuote
        ? scheme.onSurfaceVariant
        : null;
    return base.copyWith(
      fontWeight: s.bold || isLink || isMention ? FontWeight.w700 : null,
      fontStyle: s.italic ? FontStyle.italic : null,
      fontSize: s.fontSize,
      color: color,
      backgroundColor: revealedSpoiler
          ? scheme.surfaceContainerHighest.withValues(alpha: 0.78)
          : null,
      decoration: underline || strike
          ? TextDecoration.combine([
              if (underline) TextDecoration.underline,
              if (strike) TextDecoration.lineThrough,
            ])
          : null,
      decorationColor: color,
    );
  }

  List<InlineSpan> _buildInlineSpans(
    BuildContext context,
    List<BgmInline> inlines,
    TextStyle base,
    ColorScheme scheme,
    Brightness brightness, {
    required bool inQuote,
    required bool interactive,
  }) {
    final spans = <InlineSpan>[];
    final emittedHiddenGroups = <int>{};
    final spoilerPillStyle = base.copyWith(
      color: scheme.onSurfaceVariant,
      fontWeight: FontWeight.w600,
      fontSize: (base.fontSize ?? 14) * 0.88,
      backgroundColor: scheme.surfaceContainerHighest,
    );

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
            child: _BgmSmiley(url: item.url, fallback: item.raw),
          ),
        );
        continue;
      }

      if (item is BgmTextInline) {
        if (item.text.isEmpty) continue;
        final hasLink = interactive && item.url != null;
        final hasMention = interactive && item.mention != null;
        final style = _resolveTextStyle(
          item.style,
          base,
          scheme,
          brightness,
          isLink: item.url != null,
          isMention: item.mention != null,
          inQuote: inQuote,
          revealedSpoiler: group != 0,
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
    final theme = Theme.of(context);
    final scheme = context.nouveau.scheme;
    final brightness = theme.brightness;
    final base =
        (theme.textTheme.bodyMedium ?? const TextStyle(fontSize: 14)).copyWith(
          height: 1.48,
          color: scheme.onSurfaceVariant,
        );
    final spans = <InlineSpan>[];
    var imageCount = 0;

    for (final block in _doc.blocks) {
      if (!_isRevealed(block.spoilerGroup)) {
        if (spans.isNotEmpty) spans.add(const TextSpan(text: ' '));
        spans.add(
          TextSpan(
            text: ' ••• ',
            style: base.copyWith(backgroundColor: scheme.surfaceContainerHigh),
          ),
        );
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
            TextSpan(
              text: code.replaceAll('\n', ' '),
              style: base.copyWith(fontFamily: 'monospace'),
            ),
          );
        case BgmParagraphBlock(:final inlines, :final quoteDepth):
          if (spans.isNotEmpty) spans.add(const TextSpan(text: ' '));
          if (quoteDepth > 0) {
            spans.add(
              TextSpan(
                text: '“',
                style: base.copyWith(color: scheme.onSurfaceVariant),
              ),
            );
          }
          spans.addAll(
            _buildInlineSpans(
              context,
              inlines,
              base,
              scheme,
              brightness,
              inQuote: quoteDepth > 0,
              interactive: false,
            ),
          );
          if (quoteDepth > 0) {
            spans.add(
              TextSpan(
                text: '”',
                style: base.copyWith(color: scheme.onSurfaceVariant),
              ),
            );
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
          style: base.copyWith(
            color: scheme.primary,
            fontWeight: FontWeight.w600,
          ),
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

    final theme = Theme.of(context);
    final palette = context.nouveau;
    final scheme = palette.scheme;
    final brightness = theme.brightness;
    final base =
        (theme.textTheme.bodyMedium ?? const TextStyle(fontSize: 15)).copyWith(
          height: 1.55,
          color: scheme.onSurface,
        );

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

    Widget wrapQuote(
      Widget child, {
      required int depth,
      required String? author,
    }) {
      if (depth <= 0) return child;
      final indent = (depth.clamp(1, 3) - 1) * 8.0;
      return Container(
        margin: EdgeInsets.only(left: indent),
        padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
        decoration: BoxDecoration(
          color: scheme.primary.withValues(alpha: 0.055),
          borderRadius: const BorderRadius.horizontal(
            right: Radius.circular(10),
          ),
          border: Border(
            left: BorderSide(
              color: scheme.primary.withValues(alpha: 0.52),
              width: 2.5,
            ),
          ),
        ),
        child: author != null && author.isNotEmpty
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    author,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: scheme.primary,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 3),
                  child,
                ],
              )
            : child,
      );
    }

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
          built = Divider(height: 12, color: palette.hairline);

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
          built = Container(
            width: double.infinity,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: palette.hairline, width: 0.8),
            ),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Text(
                displayCode,
                style: base.copyWith(
                  fontFamily: 'monospace',
                  fontSize: (base.fontSize ?? 14) * 0.88,
                  height: 1.45,
                ),
              ),
            ),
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
            base,
            scheme,
            brightness,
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
                sum +
                (e is BgmTextInline ? '\n'.allMatches(e.text).length : 0),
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
            TextSpan(style: base, children: spans),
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

      final wrapped = wrapQuote(
        built,
        depth: block.quoteDepth,
        author: block.quoteAuthor,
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
          child: Wrap(
            spacing: 6,
            runSpacing: 2,
            children: [
              if (_doc.hasSpoilers)
                TextButton.icon(
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    minimumSize: const Size(0, 32),
                  ),
                  onPressed: _toggleAllSpoilers,
                  icon: Icon(
                    _showAllSpoilers
                        ? Icons.visibility_off_outlined
                        : Icons.visibility_outlined,
                    size: 16,
                  ),
                  label: Text(
                    _showAllSpoilers
                        ? context.tr('隐藏剧透', 'Hide spoilers')
                        : context.tr('显示剧透', 'Show spoilers'),
                  ),
                ),
              if (isLong)
                TextButton.icon(
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    minimumSize: const Size(0, 32),
                  ),
                  onPressed: () => setState(() => _expanded = !_expanded),
                  icon: Icon(
                    _expanded
                        ? Icons.expand_less_rounded
                        : Icons.expand_more_rounded,
                    size: 17,
                  ),
                  label: Text(expandLabel),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Inline Bangumi emoticon `(bgmNN)` loaded from `lain.bgm.tv` via Shiori's
/// ECH/mirror image scope with graceful plain-text fallback on failure.
class _BgmSmiley extends StatelessWidget {
  const _BgmSmiley({required this.url, required this.fallback});

  final String url;
  final String fallback;

  @override
  Widget build(BuildContext context) {
    final base = NetworkImage(url);
    final resolve = context
        .dependOnInheritedWidgetOfExactType<NouveauNetworkImageScope>()
        ?.resolve;
    final provider = ResizeImage(
      resolve?.call(base) ?? base,
      width: 64,
      height: 64,
      policy: ResizeImagePolicy.fit,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 1.5),
      child: Image(
        image: provider,
        width: 21,
        height: 21,
        fit: BoxFit.contain,
        gaplessPlayback: true,
        filterQuality: FilterQuality.medium,
        errorBuilder: (context, _, _) => Text(
          fallback,
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
            color: context.nouveau.scheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}

/// Inline Bangumi post image with bounded memory decoding, rounded container,
/// retry action on failure, and tap-to-zoom fullscreen gallery.
class BgmInlineImage extends StatefulWidget {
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
  State<BgmInlineImage> createState() => _BgmInlineImageState();
}

class _BgmInlineImageState extends State<BgmInlineImage> {
  int _attempt = 0;

  @override
  Widget build(BuildContext context) {
    final palette = context.nouveau;
    final scheme = palette.scheme;
    return LayoutBuilder(
      builder: (context, box) {
        final maxW = math.min(box.maxWidth, widget.compact ? 420.0 : 720.0);
        if (!maxW.isFinite || maxW <= 0) return const SizedBox.shrink();
        final desiredW = widget.desiredWidth;
        final w = (desiredW != null && desiredW > 0)
            ? math.min(desiredW, maxW)
            : maxW;
        final maxH = widget.compact ? 220.0 : 380.0;
        final desiredH = widget.desiredHeight;
        final h = (desiredH != null && desiredH > 0)
            ? math.min(desiredH, maxH)
            : math.min(w * 0.62, maxH);
        final dpr = MediaQuery.devicePixelRatioOf(context).clamp(1.0, 3.0);
        final base = NetworkImage(widget.url);
        final resolve = context
            .dependOnInheritedWidgetOfExactType<NouveauNetworkImageScope>()
            ?.resolve;
        final provider = ResizeImage(
          resolve?.call(base) ?? base,
          width: (w * dpr).ceil().clamp(64, 1440),
          height: (h * dpr).ceil().clamp(64, 1600),
          policy: ResizeImagePolicy.fit,
        );

        return Align(
          alignment: AlignmentDirectional.centerStart,
          child: Semantics(
            image: true,
            label: context.tr('帖子配图，轻触放大', 'Post image. Tap to zoom.'),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: Material(
                color: scheme.surfaceContainerHigh,
                child: InkWell(
                  onTap: () => showAniListImage(
                    context,
                    widget.url,
                    '',
                    images: widget.gallery,
                    index: widget.index,
                  ),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: w,
                      maxHeight: h,
                      minWidth: math.min(w, 84),
                      minHeight: math.min(h, 64),
                    ),
                    child: Image(
                      key: ValueKey((widget.url, _attempt)),
                      image: provider,
                      fit: BoxFit.contain,
                      gaplessPlayback: true,
                      frameBuilder: (context, child, frame, sync) =>
                          NouveauImageReveal.frame(
                            context,
                            child,
                            frame,
                            sync,
                            NouveauStreamingShimmer(
                              width: w,
                              height: math.min(h, 160),
                              radius: 12,
                            ),
                          ),
                      errorBuilder: (context, _, _) => Container(
                        width: math.min(w, 260),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: scheme.surfaceContainerHigh,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: palette.hairline,
                            width: 0.8,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.broken_image_outlined,
                              size: 18,
                              color: scheme.onSurfaceVariant,
                            ),
                            const SizedBox(width: 8),
                            Flexible(
                              child: Text(
                                context.tr('图片加载失败', 'Couldn’t load image'),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.labelMedium
                                    ?.copyWith(color: scheme.onSurfaceVariant),
                              ),
                            ),
                            const SizedBox(width: 4),
                            IconButton(
                              visualDensity: VisualDensity.compact,
                              tooltip: context.tr('重试', 'Retry'),
                              onPressed: () async {
                                await provider.evict();
                                if (mounted) setState(() => _attempt++);
                              },
                              icon: const Icon(Icons.refresh_rounded, size: 17),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
