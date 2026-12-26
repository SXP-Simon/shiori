part of 'common.dart';

bool aniListPairFits(BuildContext context, double width) =>
    width >= 310 && MediaQuery.textScalerOf(context).scale(14) < 18;

bool _aniListColumnsFit(BuildContext context, double contentWidth) =>
    contentWidth >= 770 && MediaQuery.textScalerOf(context).scale(14) <= 20;

/// The image, text and action slots match the corresponding AniList rows.
/// None of the skeletons expose a focusable or actionable placeholder.
class AniListSkeleton extends StatelessWidget {
  const AniListSkeleton.credit({super.key, this.paired = false})
    : _shape = _Shape.credit;
  const AniListSkeleton.library({super.key})
    : _shape = _Shape.library,
      paired = false;
  const AniListSkeleton.notification({super.key})
    : _shape = _Shape.notification,
      paired = false;
  const AniListSkeleton.post({super.key})
    : _shape = _Shape.post,
      paired = false;
  const AniListSkeleton.review({super.key})
    : _shape = _Shape.review,
      paired = false;
  const AniListSkeleton.recommendation({super.key, this.paired = false})
    : _shape = _Shape.recommendation;
  const AniListSkeleton.distribution({super.key})
    : _shape = _Shape.distribution,
      paired = false;

  final _Shape _shape;
  final bool paired;

  @override
  Widget build(BuildContext context) => AniListPanel(
    padding: EdgeInsets.all(_shape == _Shape.credit ? 10 : 14),
    child: switch (_shape) {
      _Shape.credit =>
        paired
            ? LayoutBuilder(
                builder: (context, constraints) =>
                    aniListPairFits(context, constraints.maxWidth)
                    ? const Row(
                        children: [
                          Expanded(child: _PortraitLine()),
                          SizedBox(width: 20),
                          Expanded(child: _PortraitLine(reverse: true)),
                        ],
                      )
                    : const Column(
                        children: [
                          _PortraitLine(),
                          SizedBox(height: 20),
                          _PortraitLine(),
                        ],
                      ),
              )
            : const _PortraitLine(),
      _Shape.library => const _PortraitLine(height: 70, progress: true),
      _Shape.notification => const _PortraitLine(width: 46, height: 46),
      _Shape.recommendation => Column(
        children: [
          if (paired) ...[
            const _PortraitLine(width: 34, height: 46),
            const SizedBox(height: 12),
          ],
          const _PortraitLine(width: 66, height: 96, progress: true),
        ],
      ),
      _Shape.post || _Shape.review => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _PortraitLine(width: 34, height: 34),
          const SizedBox(height: 14),
          if (_shape == _Shape.review) ...[
            const NouveauSkeletonLine(fraction: .73, height: 17),
            const SizedBox(height: 8),
          ],
          const NouveauParagraphSkeleton(lines: 2),
          const SizedBox(height: 14),
          const Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              NouveauStreamingShimmer(width: 50, height: 26, radius: 13),
              NouveauStreamingShimmer(width: 68, height: 26, radius: 13),
            ],
          ),
        ],
      ),
      _Shape.distribution => Column(
        children: [
          for (final length in const [.68, 1.0, .84, .52, .38])
            Padding(
              padding: EdgeInsets.symmetric(vertical: 9),
              child: Column(
                children: [
                  const NouveauSkeletonLine(fraction: .35),
                  const SizedBox(height: 9),
                  NouveauSkeletonLine(fraction: length, height: 7),
                ],
              ),
            ),
        ],
      ),
    },
  );
}

enum _Shape {
  credit,
  post,
  review,
  notification,
  recommendation,
  library,
  distribution,
}

class _PortraitLine extends StatelessWidget {
  const _PortraitLine({
    this.width = 50,
    this.height = 66,
    this.reverse = false,
    this.progress = false,
  });

  final double width;
  final double height;
  final bool reverse;
  final bool progress;

  @override
  Widget build(BuildContext context) {
    final portrait = NouveauStreamingShimmer(
      width: width,
      height: height,
      radius: 12,
    );
    return Row(
      children: [
        if (!reverse) ...[portrait, const SizedBox(width: 10)],
        Expanded(
          child: Column(
            children: [
              const NouveauSkeletonLine(fraction: .7, height: 13),
              const SizedBox(height: 8),
              const NouveauSkeletonLine(fraction: .46, height: 10),
              if (progress) ...[
                const SizedBox(height: 12),
                const NouveauSkeletonLine(height: 6),
              ],
            ],
          ),
        ),
        if (reverse) ...[const SizedBox(width: 10), portrait],
      ],
    );
  }
}

class AniListSkeletonList extends StatelessWidget {
  const AniListSkeletonList({
    super.key,
    this.item = const AniListSkeleton.post(),
    this.count = 4,
    this.columns = false,
    this.header,
    this.inset,
  });

  final Widget item;
  final Widget? header;
  final int count;
  final bool columns;
  final double? inset;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final padding = inset ?? aniListInset(box.maxWidth);
      final wide =
          columns && _aniListColumnsFit(context, box.maxWidth - padding * 2);
      return ListView(
        primary: false,
        padding: EdgeInsets.zero,
        children: [
          ?header,
          for (var i = 0; i < count; i++)
            Padding(
              padding: EdgeInsets.fromLTRB(padding, 4, padding, 8),
              child: wide
                  ? Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: item),
                        const SizedBox(width: 14),
                        Expanded(child: item),
                      ],
                    )
                  : item,
            ),
        ],
      );
    },
  );
}
