import 'package:flutter/material.dart';

import '../../theme/nouveau_theme.dart';

class NouveauNetworkImage extends StatelessWidget {
  const NouveauNetworkImage({
    super.key,
    required this.url,
    this.fallbackUrl = '',
    this.fit = BoxFit.cover,
    this.borderRadius,
  });

  final String url;
  final String fallbackUrl;
  final BoxFit fit;
  final BorderRadius? borderRadius;

  static const Map<String, String> defaultHeaders = {
    'Referer': 'https://9anime.ms/',
    'User-Agent':
        'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Mobile Safari/537.36',
  };

  @override
  Widget build(BuildContext context) {
    final primary = url.trim();
    final fallback = fallbackUrl.trim();

    Widget child;
    if (primary.isEmpty && fallback.isEmpty) {
      child = const _EmptyImageFrame();
    } else if (primary.isEmpty) {
      child = _buildImage(context, fallback, fallbackOnError: false);
    } else {
      child = _buildImage(
        context,
        primary,
        fallbackOnError: fallback.isNotEmpty && fallback != primary,
        fallback: fallback,
      );
    }

    if (borderRadius != null) {
      return ClipRRect(
        borderRadius: borderRadius!,
        child: child,
      );
    }
    return child;
  }

  Widget _buildImage(
    BuildContext context,
    String sourceUrl, {
    required bool fallbackOnError,
    String fallback = '',
  }) {
    final disableMotion = MediaQuery.disableAnimationsOf(context);
    return Image.network(
      sourceUrl,
      headers: defaultHeaders,
      fit: fit,
      gaplessPlayback: true,
      frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
        if (wasSynchronouslyLoaded || disableMotion) return child;
        if (frame != null) {
          return AnimatedOpacity(
            opacity: 1,
            duration: const Duration(milliseconds: 260),
            curve: NouveauMotion.ease,
            child: child,
          );
        }
        return Stack(
          fit: StackFit.expand,
          children: [
            const _StreamingShimmer(),
            AnimatedOpacity(
              opacity: 0,
              duration: const Duration(milliseconds: 260),
              curve: NouveauMotion.ease,
              child: child,
            ),
          ],
        );
      },
      errorBuilder: (context, error, stackTrace) {
        if (fallbackOnError && fallback.isNotEmpty) {
          return _buildImage(context, fallback, fallbackOnError: false);
        }
        return const _EmptyImageFrame();
      },
    );
  }
}

/// Smooth streaming shimmer skeleton box shown while images are loading.
class _StreamingShimmer extends StatefulWidget {
  const _StreamingShimmer();

  @override
  State<_StreamingShimmer> createState() => _StreamingShimmerState();
}

class _StreamingShimmerState extends State<_StreamingShimmer>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1350),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.stop();
      _controller.value = 0.5;
    } else if (!_controller.isAnimating) {
      _controller.repeat();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.nouveau;
    final scheme = palette.scheme;
    final dark = palette.brightness == Brightness.dark;
    final base = dark ? const Color(0xFF141418) : scheme.surfaceContainer;
    final highlight =
        dark ? const Color(0xFF23232A) : scheme.surfaceContainerHigh;

    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final shift = (_controller.value * 2.4) - 1.2;
        return DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment(shift - 0.85, -0.35),
              end: Alignment(shift + 0.85, 0.35),
              colors: [base, highlight, base],
              stops: const [0.1, 0.5, 0.9],
            ),
          ),
        );
      },
    );
  }
}

/// Clean tonal surface used when no image URL exists or loading fails—zero cheap placeholder icon.
class _EmptyImageFrame extends StatelessWidget {
  const _EmptyImageFrame();

  @override
  Widget build(BuildContext context) {
    final palette = context.nouveau;
    final scheme = palette.scheme;
    final dark = palette.brightness == Brightness.dark;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: dark ? const Color(0xFF121216) : scheme.surfaceContainer,
      ),
    );
  }
}
