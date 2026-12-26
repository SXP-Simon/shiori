import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/core/share/shiori_share.dart';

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
    required this.gallery,
    required this.index,
  });
  final String url;
  final String width;
  final String alt;
  final bool centered;
  final bool preview;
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
      final h = preview
          ? 350.0
          : math
                .max(460.0, MediaQuery.sizeOf(context).height * .82)
                .clamp(460.0, 900.0);
      final dpr = MediaQuery.devicePixelRatioOf(context).clamp(1.0, 3.0);
      final provider = ResizeImage(
        NetworkImage(url),
        width: (w * dpr).ceil().clamp(48, 1600),
        height: (h * dpr).ceil().clamp(48, 1800),
        policy: ResizeImagePolicy.fit,
      );
      return Align(
        alignment: centered ? Alignment.center : Alignment.centerLeft,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: w, maxHeight: h),
          child: Semantics(
            image: true,
            label: alt.isEmpty ? '帖子配图，轻触放大' : '$alt，轻触放大',
            child: PrismPress(
              borderRadius: BorderRadius.circular(w < 64 ? 6 : 14),
              onTap: () => showAniListImage(
                context,
                url,
                alt,
                images: gallery,
                index: index,
              ),
              child: _Picture(
                key: ValueKey(url),
                provider: provider,
                url: url,
                width: w,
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
    required this.fit,
  });
  final ImageProvider provider;
  final String url;
  final double? width;
  final BoxFit fit;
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
    Widget box(Widget child) => Container(
      alignment: Alignment.center,
      width: w,
      height: w == null ? 150 : math.min(w * .68, 170),
      color: scheme.surfaceContainerHigh,
      child: child,
    );
    return Image(
      key: ValueKey(_attempt),
      image: widget.provider,
      width: w,
      fit: widget.fit,
      frameBuilder: (context, child, frame, sync) {
        if (frame != null || sync) return child;
        return box(const NouveauStreamingShimmer());
      },
      errorBuilder: (context, error, stack) {
        if (w != null && w < 146) {
          return box(
            PrismPress(
              onTap: _retry,
              child: Icon(
                Icons.refresh_rounded,
                size: math.min(w * .4, 22),
                semanticLabel: '重新加载图片',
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
                  color: scheme.onSurfaceVariant,
                ),
                const SizedBox(height: 4),
                Text('图片加载失败', style: Theme.of(context).textTheme.labelMedium),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextButton(onPressed: _retry, child: const Text('重试')),
                    TextButton(
                      onPressed: () =>
                          ShioriShare.openWithFeedback(context, widget.url),
                      child: const Text('打开原图'),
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
}) {
  final gallery = images != null && images.isNotEmpty
      ? List<String>.of(images)
      : [url];
  return showDialog<void>(
    context: context,
    barrierColor: Colors.black87,
    builder: (_) => _Gallery(
      images: gallery,
      initial: index.clamp(0, gallery.length - 1),
      name: name,
    ),
  );
}

class _Gallery extends StatefulWidget {
  const _Gallery({
    required this.images,
    required this.initial,
    required this.name,
  });
  final List<String> images;
  final int initial;
  final String name;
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
    } on PlatformException {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(
        context,
      )?.showSnackBar(const SnackBar(content: Text('无法复制图片链接')));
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
                    itemBuilder: (_, index) =>
                        _ZoomPicture(url: widget.images[index]),
                  ),
                ),
                if (multiple && _index > 0)
                  Positioned(
                    left: 8,
                    child: IconButton.filledTonal(
                      tooltip: '上一张',
                      onPressed: () => _move(-1),
                      icon: const Icon(Icons.chevron_left_rounded),
                    ),
                  ),
                if (multiple && _index < widget.images.length - 1)
                  Positioned(
                    right: 8,
                    child: IconButton.filledTonal(
                      tooltip: '下一张',
                      onPressed: () => _move(1),
                      icon: const Icon(Icons.chevron_right_rounded),
                    ),
                  ),
                Positioned(
                  top: 8,
                  left: 8,
                  child: IconButton.filledTonal(
                    tooltip: _copied == _index ? '已复制图片链接' : '复制图片链接',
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
                    tooltip: '关闭',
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
                      child: Text(
                        label,
                        maxLines: 2,
                        textAlign: TextAlign.center,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          shadows: [Shadow(blurRadius: 8)],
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
  const _ZoomPicture({required this.url});
  final String url;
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
          NetworkImage(widget.url),
          width: 3072,
          height: 3072,
          policy: ResizeImagePolicy.fit,
        ),
        url: widget.url,
        fit: BoxFit.contain,
      ),
    ),
  );
}
