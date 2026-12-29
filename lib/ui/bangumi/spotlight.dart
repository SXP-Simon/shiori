import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:shiori/data/bangumi/bangumi_models.dart';
import 'package:shiori/data/bangumi_bridge.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/bangumi/common.dart';
import 'package:shiori/ui/bangumi/navigation.dart';
import 'package:shiori/ui/bangumi/shelf_pane.dart';
import 'package:shiori_ui/shiori_ui.dart';

/// Bangumi supplies a poster, even for wide displays. Use one decoded frame,
/// with a clear focal area and a paper gradient under the type.
class BangumiSpotlight extends StatefulWidget {
  const BangumiSpotlight({
    super.key,
    required this.app,
    required this.items,
    required this.fromChart,
    this.seasonLabel,
  });
  final AppController app;
  final List<BangumiSubject> items;
  final bool fromChart;
  final String? seasonLabel;

  @override
  State<BangumiSpotlight> createState() => _BangumiSpotlightState();
}

class _BangumiSpotlightState extends State<BangumiSpotlight> {
  final _pages = PageController(keepPage: false);
  int _current = 0;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(BangumiSpotlight old) {
    super.didUpdateWidget(old);
    final id = old.items.elementAtOrNull(_current)?.id;
    final next = old.fromChart == widget.fromChart
        ? widget.items.indexWhere((item) => item.id == id)
        : 0;
    if (math.max(0, next) == _current) return;
    _current = math.max(0, next);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _pages.hasClients) _pages.jumpToPage(_current);
    });
  }

  void _move(int index) {
    if (!_pages.hasClients || index == _current) return;
    if (MediaQuery.disableAnimationsOf(context) ||
        (index - _current).abs() > 1) {
      _pages.jumpToPage(index);
    } else {
      _pages.animateToPage(
        index,
        duration: NouveauMotion.quick,
        curve: NouveauMotion.curve,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final items = widget.items;
    final scheme = Theme.of(context).colorScheme;
    return LayoutBuilder(
      builder: (context, box) {
        final wide = box.maxWidth >= 620;
        final scaler = MediaQuery.textScalerOf(context);
        final enlarged = scaler.scale(14) > 18;
        final headline = wide ? 35.0 : 24.0;
        final height = math.max(
          wide ? 318.0 : 224.0,
          (wide ? 106 : 92) +
              scaler.scale(headline) * 2.45 +
              scaler.scale(15) * (wide ? 5.4 : 3.8),
        );
        Widget panel(BangumiSubject? item) {
          final inset = wide ? 32.0 : 17.0;
          final fraction = wide
              ? math.min(
                  .49,
                  (inset + scaler.scale(headline) * 9.5) / box.maxWidth,
                )
              : enlarged
              ? .68
              : .56;
          final original = item?.coverUrl ?? '';
          final width =
              math.max(box.maxWidth, height * .75) *
              MediaQuery.devicePixelRatioOf(context);
          final paper = Color.alphaBlend(
            scheme.primary.withValues(alpha: .07),
            scheme.surface,
          );
          // Even pure black/white artwork must leave enough contrast for the
          // smaller labels. Start fading only beyond the text column.
          final opacity = MediaQuery.highContrastOf(context)
              ? .92
              : scheme.brightness == Brightness.light
              ? .68
              : .72;
          return Stack(
            fit: StackFit.expand,
            children: [
              ExcludeSemantics(
                child: item == null
                    ? const NouveauStreamingShimmer()
                    : NouveauNetworkImage(
                        key: ValueKey(item.id),
                        url: bangumiCoverAt(original, width),
                        fallbackUrl: original,
                        decodeToDisplaySize: true,
                        alignment: Alignment(0, wide ? -.30 : -.36),
                        placeholder: const _PaperArt(),
                      ),
              ),
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [
                      paper.withValues(alpha: opacity),
                      paper.withValues(alpha: opacity + .03),
                      paper.withValues(alpha: opacity),
                      paper.withValues(alpha: opacity * .23),
                      paper.withValues(alpha: 0),
                    ],
                    stops: [
                      0,
                      fraction * .43,
                      fraction,
                      fraction + .115,
                      fraction + .26,
                    ],
                  ),
                ),
              ),
              Material(
                color: Colors.transparent,
                child: InkWell(
                  excludeFromSemantics: true,
                  canRequestFocus: false,
                  onTap: item == null
                      ? null
                      : () => openBgmSubject(context, widget.app, item),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Padding(
                      padding: EdgeInsets.only(left: inset),
                      child: SizedBox(
                        width: box.maxWidth * fraction - inset,
                        child: item == null
                            ? _SpotlightSkeleton(wide: wide)
                            : _FeatureInfo(
                                app: widget.app,
                                subject: item,
                                chart: widget.fromChart,
                                seasonLabel: widget.seasonLabel,
                                headline: headline,
                                wide: wide,
                              ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          );
        }

        return Material(
          color: scheme.surfaceContainer,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(wide ? 28 : 23),
            side: BorderSide(color: scheme.primary.withValues(alpha: .12)),
          ),
          child: SizedBox(
            height: height,
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (items.isEmpty)
                  panel(null)
                else
                  NouveauDragScroll(
                    child: PageView.builder(
                      controller: _pages,
                      onPageChanged: (n) => setState(() => _current = n),
                      itemCount: items.length,
                      itemBuilder: (_, i) => panel(items[i]),
                    ),
                  ),
                if (items.length > 1)
                  Positioned(
                    right: wide ? 18 : 10,
                    bottom: wide ? 16 : 8,
                    child: _Pager(
                      wide: wide,
                      count: items.length,
                      current: _current,
                      move: _move,
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _PaperArt extends StatelessWidget {
  const _PaperArt();

  @override
  Widget build(BuildContext context) => const Align(
    alignment: Alignment(.5, .4),
    child: AspectRatio(aspectRatio: .86, child: NouveauSprig()),
  );
}

class _FeatureInfo extends StatelessWidget {
  static final _trendingInfo = RegExp(
    r'^(?:([1-9]\d{0,3})话\s*/\s*)?((?:19|20)\d{2})年(?:\d{1,2}月(?:\d{1,2}日)?)?(?:\s*/|$)',
  );

  const _FeatureInfo({
    required this.app,
    required this.subject,
    required this.chart,
    required this.seasonLabel,
    required this.headline,
    required this.wide,
  });
  final AppController app;
  final BangumiSubject subject;
  final bool chart, wide;
  final String? seasonLabel;
  final double headline;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), type = theme.textTheme;
    final scheme = theme.colorScheme;
    final ink = scheme.onSurface;
    final accent = Color.lerp(ink, scheme.primary, .19)!;
    final secondaryInk = Color.lerp(ink, scheme.onSurfaceVariant, .16)!;
    final title = bgmTitle(app, subject);
    final secondary = title == subject.name ? subject.nameCn : subject.name;
    final bookmarked = app.isBookmarked(subject.slug);
    // The trending feed puts the episode count and date in a short info
    // line. Use these as display hints only, never as playback episode IDs.
    final brief = _trendingInfo.firstMatch(subject.summary);
    final year = subject.year > 0 ? '${subject.year}' : brief?[2];
    final episodes = subject.episodeCount > 0
        ? subject.episodeCount
        : int.tryParse(brief?[1] ?? '');
    final details = [
      if (subject.platform.isNotEmpty) subject.platform,
      ?year,
      if (episodes != null)
        context.tr('$episodes 集', '$episodes ${episodes == 1 ? 'ep' : 'eps'}'),
    ];
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(
              seasonLabel != null
                  ? Icons.local_florist_rounded
                  : chart
                  ? Icons.local_fire_department_rounded
                  : Icons.event_available_rounded,
              size: 17,
              color: accent,
            ),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                seasonLabel ??
                    (chart
                        ? context.tr('人气精选', 'TRENDING')
                        : context.tr('今日放送', 'TODAY')),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: type.labelLarge?.copyWith(
                  color: accent,
                  letterSpacing: 1.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
        SizedBox(height: wide ? 14 : 10),
        Text(
          title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: type.displaySmall?.copyWith(
            fontSize: headline,
            color: ink,
            height: 1.16,
            fontWeight: FontWeight.w700,
          ),
        ),
        if (wide && secondary.isNotEmpty && secondary != title) ...[
          const SizedBox(height: 5),
          Text(
            secondary,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: type.bodyMedium?.copyWith(
              color: secondaryInk,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
        if (subject.score > 0 || details.isNotEmpty) ...[
          SizedBox(height: wide ? 16 : 11),
          Row(
            children: [
              if (subject.score > 0) ...[
                Icon(Icons.star_rounded, size: 19, color: accent),
                const SizedBox(width: 3),
                Text(
                  subject.score.toStringAsFixed(1),
                  style: type.titleSmall?.copyWith(color: ink),
                ),
                if (details.isNotEmpty)
                  Container(
                    color: accent.withValues(alpha: .52),
                    height: 12,
                    width: 1,
                    margin: EdgeInsets.symmetric(horizontal: wide ? 12 : 8),
                  ),
              ],
              if (details.isNotEmpty)
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, box) {
                      final font = wide ? 14.0 : 12.0;
                      final room =
                          box.maxWidth /
                          MediaQuery.textScalerOf(context).scale(font);
                      final count = room < 6
                          ? 1
                          : room < 10
                          ? 2
                          : 3;
                      return Text(
                        details.take(count).join(wide ? '  ·  ' : ' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: type.bodySmall?.copyWith(
                          fontSize: font,
                          fontWeight: FontWeight.w500,
                          color: secondaryInk,
                        ),
                      );
                    },
                  ),
                ),
            ],
          ),
        ],
        SizedBox(height: wide ? 23 : 16),
        LayoutBuilder(
          builder: (context, box) {
            final label = context.tr('查看详情', 'View details');
            final space = box.maxWidth;
            final compact =
                space < MediaQuery.textScalerOf(context).scale(95) + 55;
            Future<void> open() => openBgmSubject(context, app, subject);
            final palette = context.nouveau;
            return Row(
              children: [
                if (compact)
                  IconButton.filled(
                    onPressed: open,
                    tooltip: label,
                    style: IconButton.styleFrom(
                      backgroundColor: scheme.primaryContainer,
                      foregroundColor: scheme.onPrimaryContainer,
                      side: BorderSide(color: palette.accentStroke),
                    ),
                    icon: const Icon(Icons.arrow_forward_rounded),
                  )
                else
                  Flexible(
                    child: FilledButton(
                      onPressed: open,
                      style: FilledButton.styleFrom(
                        // Keep the theme tint opaque over changing artwork,
                        // matching NouveauHeroSpotlightCarousel & NouveauVineButton.
                        backgroundColor: scheme.primaryContainer,
                        foregroundColor: scheme.onPrimaryContainer,
                        side: BorderSide(color: palette.accentStroke),
                        padding: EdgeInsets.symmetric(
                          horizontal: wide ? 20 : 14,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(
                            child: Text(
                              label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(width: 7),
                          const Icon(Icons.arrow_forward_rounded, size: 17),
                        ],
                      ),
                    ),
                  ),
                const SizedBox(width: 8),
                IconButton.outlined(
                  onPressed: () =>
                      toggleBangumiBookmark(app, subject, context: context),
                  tooltip: bookmarked
                      ? context.tr('移除 Shiori 书签', 'Remove Shiori bookmark')
                      : context.tr('加入 Shiori 书签', 'Bookmark in Shiori'),
                  style: IconButton.styleFrom(
                    foregroundColor: accent,
                    backgroundColor: scheme.surface.withValues(alpha: .55),
                    side: BorderSide(
                      color: scheme.primary.withValues(alpha: .32),
                    ),
                  ),
                  icon: Icon(
                    bookmarked
                        ? Icons.bookmark_rounded
                        : Icons.bookmark_add_outlined,
                    size: 20,
                  ),
                ),
              ],
            );
          },
        ),
      ],
    );
  }
}

class _SpotlightSkeleton extends StatelessWidget {
  const _SpotlightSkeleton({required this.wide});
  final bool wide;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisAlignment: MainAxisAlignment.center,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const NouveauSkeletonLine(fraction: .42, height: 12),
      const SizedBox(height: 19),
      NouveauSkeletonLine(
        fraction: .9,
        height: wide ? 33 : 24,
        emphasized: true,
      ),
      if (wide) ...[
        const SizedBox(height: 10),
        const NouveauSkeletonLine(fraction: .54, height: 13),
      ],
      const SizedBox(height: 19),
      const NouveauSkeletonLine(fraction: .69, height: 13),
      const SizedBox(height: 24),
      const Row(
        children: [
          Flexible(
            child: NouveauStreamingShimmer(width: 120, height: 40, radius: 22),
          ),
          SizedBox(width: 10),
          NouveauStreamingShimmer(width: 40, height: 40, radius: 20),
        ],
      ),
    ],
  );
}

class _Pager extends StatelessWidget {
  const _Pager({
    required this.wide,
    required this.count,
    required this.current,
    required this.move,
  });

  final bool wide;
  final int count, current;
  final ValueChanged<int> move;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final motion = !MediaQuery.disableAnimationsOf(context);
    final highContrast = MediaQuery.highContrastOf(context);
    final marker = Color.lerp(scheme.primary, scheme.onSurface, .4)!;
    Widget arrow(int by) => IconButton(
      tooltip: by < 0
          ? context.tr('上一个推荐', 'Previous pick')
          : context.tr('下一个推荐', 'Next pick'),
      onPressed: () => move((current + by) % count),
      color: scheme.onSurface,
      icon: Icon(
        by < 0 ? Icons.chevron_left_rounded : Icons.chevron_right_rounded,
        size: 21,
      ),
      visualDensity: VisualDensity.compact,
    );
    return Material(
      color: scheme.surface.withValues(alpha: highContrast ? .9 : .64),
      borderRadius: BorderRadius.circular(99),
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: wide ? 1 : 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (wide) arrow(-1),
            for (int i = 0; i < count; i++)
              Semantics(
                button: true,
                selected: i == current,
                label: '${i + 1} / $count',
                child: InkResponse(
                  onTap: () => move(i),
                  radius: 13,
                  child: SizedBox(
                    width: wide ? 22 : 18,
                    height: wide ? 38 : 28,
                    child: Center(
                      child: AnimatedContainer(
                        duration: motion ? NouveauMotion.quick : Duration.zero,
                        width: i == current ? 15 : 5,
                        height: 5,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(5),
                          color: marker.withValues(
                            alpha: i == current ? 1 : .42,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            if (wide) arrow(1),
          ],
        ),
      ),
    );
  }
}
