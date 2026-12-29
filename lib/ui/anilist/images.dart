import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/core/share/shiori_share.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/state/anilist_session.dart';

import 'package:shiori/ui/widgets/shiori_toast.dart';
import 'private_content.dart';

/// A post can specify a pixel width or a percentage. Cap the decoded size as
/// well as the layout size so a grid of large GIFs does not fill the cache.
class AniListInlineImage extends StatelessWidget {
  const AniListInlineImage({
    super.key,
    required this.url,
    this.width = '',
    this.alt = '',
    this.centered = false,
    this.preview = false,
    this.privateSession,
    required this.gallery,
    required this.index,
  });
  final String url;
  final String width;
  final String alt;
  final bool centered;
  final bool preview;
  final AniListSession? privateSession;
  final List<String> gallery;
  final int index;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final limit = math.min(box.maxWidth, preview ? 560.0 : 880.0);
      if (limit <= 0) return const SizedBox.shrink();
      final percent = width.endsWith('%');
      final n = double.tryParse(width.replaceFirst('%', ''));
      final desired = n == null || !n.isFinite || n <= 0
          ? limit
          : percent
          ? box.maxWidth * n / 100
          : n;
      final w = math.min(desired, limit);
      final h = math.min(w * .68, preview ? 280.0 : 460.0);
      final dpr = MediaQuery.devicePixelRatioOf(context).clamp(1.0, 3.0);
      final base = NetworkImage(url);
      final resolve = context
          .dependOnInheritedWidgetOfExactType<NouveauNetworkImageScope>()
          ?.resolve;
      final provider = ResizeImage(
        resolve?.call(base) ?? base,
        width: (w * dpr).ceil().clamp(48, 1600),
        height: (h * dpr).ceil().clamp(48, 1800),
        policy: ResizeImagePolicy.fit,
      );
      return Align(
        alignment: centered ? Alignment.center : Alignment.centerLeft,
        child: SizedBox(
          width: w,
          height: h,
          child: Semantics(
            image: true,
            label: alt.isEmpty
                ? context.tr('帖子配图，轻触放大', 'Post image. Tap to zoom.')
                : (context.isChinese ? '$alt，轻触放大' : '$alt. Tap to zoom.'),
            child: PrismPress(
              borderRadius: BorderRadius.circular(w < 64 ? 6 : 14),
              onTap: () => showAniListImage(
                context,
                url,
                alt,
                images: gallery,
                index: index,
                privateSession: privateSession,
              ),
              child: _Picture(
                key: ValueKey(url),
                provider: provider,
                url: url,
                privateMessage: privateSession != null,
                width: w,
                height: h,
                fit: BoxFit.contain,
              ),
            ),
          ),
        ),
      );
    },
  );
}

class _Picture extends StatefulWidget {
  const _Picture({
    super.key,
    required this.provider,
    required this.url,
    this.width,
    this.height,
    this.privateMessage = false,
    required this.fit,
  });
  final ImageProvider provider;
  final String url;
  final double? width;
  final double? height;
  final BoxFit fit;
  final bool privateMessage;
  @override
  State<_Picture> createState() => _PictureState();
}

class _PictureState extends State<_Picture> {
  int _attempt = 0;
  Future<void> _retry() async {
    await widget.provider.evict();
    if (mounted) setState(() => _attempt++);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.nouveau.scheme;
    final w = widget.width;
    final gallery = w == null;
    final foreground = gallery ? Colors.white : scheme.onSurface;
    final buttonStyle = gallery
        ? TextButton.styleFrom(foregroundColor: foreground)
        : null;
    Widget box(Widget child) {
      final panel = Container(
        alignment: Alignment.center,
        width: w ?? 300,
        height: widget.height ?? 150,
        decoration: BoxDecoration(
          color: gallery
              ? const Color(0xFF101617)
              : scheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(w != null && w < 64 ? 6 : 14),
        ),
        child: child,
      );
      return gallery ? Center(child: panel) : panel;
    }

    final loading = w == null
        ? const Center(
            child: FractionallySizedBox(
              widthFactor: .86,
              heightFactor: .67,
              child: NouveauStreamingShimmer(onDark: true, radius: 16),
            ),
          )
        : NouveauStreamingShimmer(
            width: w,
            height: widget.height,
            radius: w < 64 ? 6 : 14,
          );
    return Image(
      key: ValueKey(_attempt),
      image: widget.provider,
      width: w,
      height: widget.height,
      fit: widget.fit,
      frameBuilder: (context, child, frame, sync) =>
          NouveauImageReveal.frame(context, child, frame, sync, loading),
      errorBuilder: (context, error, stack) {
        if (w != null && w < 146) {
          return box(
            PrismPress(
              onTap: _retry,
              child: Icon(
                Icons.refresh_rounded,
                size: math.min(w * .4, 22),
                semanticLabel: context.tr('重新加载图片', 'Reload image'),
              ),
            ),
          );
        }
        return box(
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.broken_image_outlined,
                  color: gallery ? Colors.white70 : scheme.onSurfaceVariant,
                ),
                const SizedBox(height: 4),
                Text(
                  context.tr('图片加载失败', 'Couldn’t load image'),
                  style: Theme.of(
                    context,
                  ).textTheme.labelMedium?.copyWith(color: foreground),
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextButton(
                      style: buttonStyle,
                      onPressed: _retry,
                      child: Text(context.tr('重试', 'Retry')),
                    ),
                    if (!widget.privateMessage)
                      TextButton(
                        style: buttonStyle,
                        onPressed: () =>
                            ShioriShare.openWithFeedback(context, widget.url),
                        child: Text(context.tr('打开原图', 'Open original')),
                      ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

Future<void> showAniListImage(
  BuildContext context,
  String url,
  String name, {
  List<String>? images,
  int index = 0,
  AniListSession? privateSession,
}) {
  final gallery = images != null && images.isNotEmpty
      ? List<String>.of(images)
      : [url];
  final content = _Gallery(
    images: gallery,
    initial: index.clamp(0, gallery.length - 1),
    name: name,
    privateMessage: privateSession != null,
  );
  final epoch = privateSession?.epoch;
  return showDialog<void>(
    context: context,
    barrierColor: Colors.black87,
    // The gallery insets its controls. Its dark backdrop reaches both bars.
    useSafeArea: false,
    builder: (context) => AnnotatedRegion<SystemUiOverlayStyle>(
      value: nouveauSystemBars(Brightness.dark),
      child: Theme(
        data: buildNouveauTheme(context.nouveauKind, Brightness.dark),
        child: privateSession == null
            ? content
            : aniListPrivateOverlay(privateSession, epoch!, content),
      ),
    ),
  );
}

class _Gallery extends StatefulWidget {
  const _Gallery({
    required this.images,
    required this.initial,
    required this.name,
    required this.privateMessage,
  });
  final List<String> images;
  final int initial;
  final String name;
  final bool privateMessage;
  @override
  State<_Gallery> createState() => _GalleryState();
}

class _GalleryState extends State<_Gallery> {
  late int _index = widget.initial;
  late final _pages = PageController(initialPage: _index);
  int? _copied;

  Future<void> _copy() async {
    final page = _index;
    try {
      await Clipboard.setData(ClipboardData(text: widget.images[page]));
      if (!mounted || page != _index) return;
      setState(() => _copied = page);
      showSuccessToast(context, context.tr('已复制图片链接', 'Image link copied'));
    } on PlatformException {
      if (!mounted) return;
      showErrorToast(
        context,
        context.tr('无法复制图片链接', 'Couldn’t copy image link'),
      );
    }
  }

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  void _move(int by) {
    final page = _index + by;
    if (page >= 0 && page < widget.images.length) {
      _pages.animateToPage(
        page,
        duration: NouveauMotion.quick,
        curve: NouveauMotion.curve,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final multiple = widget.images.length > 1;
    final label = multiple
        ? '${_index + 1} / ${widget.images.length}'
        : widget.name;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.arrowLeft): () => _move(-1),
        const SingleActivator(LogicalKeyboardKey.arrowRight): () => _move(1),
      },
      child: Focus(
        autofocus: true,
        child: Material(
          type: MaterialType.transparency,
          child: SafeArea(
            child: Stack(
              alignment: Alignment.center,
              children: [
                Positioned.fill(
                  child: PageView.builder(
                    controller: _pages,
                    onPageChanged: (i) => setState(() {
                      _index = i;
                      _copied = null;
                    }),
                    itemCount: widget.images.length,
                    itemBuilder: (_, index) => _ZoomPicture(
                      url: widget.images[index],
                      privateMessage: widget.privateMessage,
                    ),
                  ),
                ),
                if (multiple && _index > 0)
                  Positioned(
                    left: 8,
                    child: IconButton.filledTonal(
                      tooltip: context.tr('上一张', 'Previous image'),
                      onPressed: () => _move(-1),
                      icon: const Icon(Icons.chevron_left_rounded),
                    ),
                  ),
                if (multiple && _index < widget.images.length - 1)
                  Positioned(
                    right: 8,
                    child: IconButton.filledTonal(
                      tooltip: context.tr('下一张', 'Next image'),
                      onPressed: () => _move(1),
                      icon: const Icon(Icons.chevron_right_rounded),
                    ),
                  ),
                if (!widget.privateMessage)
                  Positioned(
                    top: 8,
                    left: 8,
                    child: IconButton.filledTonal(
                      tooltip: _copied == _index
                          ? context.tr('已复制图片链接', 'Image link copied')
                          : context.tr('复制图片链接', 'Copy image link'),
                      onPressed: _copy,
                      icon: Icon(
                        _copied == _index
                            ? Icons.done_rounded
                            : Icons.link_rounded,
                      ),
                    ),
                  ),
                Positioned(
                  top: 8,
                  right: 8,
                  child: IconButton.filledTonal(
                    tooltip: context.tr('关闭', 'Close'),
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ),
                if (label.isNotEmpty)
                  Positioned(
                    bottom: 12,
                    left: 20,
                    right: 20,
                    child: IgnorePointer(
                      child: Center(
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: .64),
                            borderRadius: BorderRadius.circular(16),
                          ),
                          child: Text(
                            label,
                            maxLines: 2,
                            textAlign: TextAlign.center,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: Colors.white),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ZoomPicture extends StatefulWidget {
  const _ZoomPicture({required this.url, required this.privateMessage});
  final String url;
  final bool privateMessage;
  @override
  State<_ZoomPicture> createState() => _ZoomPictureState();
}

class _ZoomPictureState extends State<_ZoomPicture> {
  final _transform = TransformationController();
  Offset _anchor = Offset.zero;
  @override
  void dispose() {
    _transform.dispose();
    super.dispose();
  }

  void _zoom() {
    if (_transform.value.getMaxScaleOnAxis() > 1.01) {
      _transform.value = Matrix4.identity();
    } else {
      _transform.value = Matrix4.identity()
        ..translateByDouble(-_anchor.dx, -_anchor.dy, 0, 1)
        ..scaleByDouble(2, 2, 1, 1);
    }
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
    onDoubleTapDown: (details) => _anchor = details.localPosition,
    onDoubleTap: _zoom,
    child: InteractiveViewer(
      transformationController: _transform,
      minScale: 1,
      maxScale: 6,
      child: _Picture(
        provider: ResizeImage(
          context
                  .dependOnInheritedWidgetOfExactType<
                    NouveauNetworkImageScope
                  >()
                  ?.resolve(NetworkImage(widget.url)) ??
              NetworkImage(widget.url),
          width: 3072,
          height: 3072,
          policy: ResizeImagePolicy.fit,
        ),
        url: widget.url,
        privateMessage: widget.privateMessage,
        fit: BoxFit.contain,
      ),
    ),
  );
}
