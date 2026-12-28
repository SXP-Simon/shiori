import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:shiori/core/share/shiori_share.dart';
import 'package:shiori/data/bangumi/bangumi_models.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/l10n/localized_error.dart';
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori_ui/shiori_ui.dart';

double bgmInset(BuildContext context) =>
    math.max(16, (MediaQuery.sizeOf(context).width - 1080) / 2);
EdgeInsets bgmPadding(
  BuildContext context, {
  double top = 16,
  double bottom = 112,
}) {
  final x = bgmInset(context);
  return EdgeInsets.fromLTRB(x, top, x, bottom);
}

String bgmTitle(AppController controller, BangumiSubject s) {
  if (controller.titleLanguage == TitleLanguage.jp && s.name.isNotEmpty) {
    return s.name;
  }
  if (!controller.appLanguage.isChinese && s.type == 2) {
    return controller.catalog.index.englishTitle(s.id) ?? s.title;
  }
  return s.title;
}

bool bgmMatchesTitle(AppController app, BangumiSubject s, String query) {
  if (query.isEmpty) return true;
  bool matches(String value) => value.toLowerCase().contains(query);
  return matches(s.name) ||
      matches(s.nameCn) ||
      s.aliases.any(matches) ||
      s.type == 2 && matches(app.catalog.index.englishTitle(s.id) ?? '');
}

String bgmType(BuildContext context, int type) => switch (type) {
  1 => context.tr('书籍', 'Books'),
  3 => context.tr('音乐', 'Music'),
  4 => context.tr('游戏', 'Games'),
  6 => context.tr('三次元', 'Live action'),
  _ => context.tr('动画', 'Anime'),
};

/// Use calendar components in fixed zones. A midnight airing in Japan
/// can fall on the previous date in China.
String bgmBroadcastTime(BuildContext context, DateTime instant) {
  final china = instant.toUtc().add(const Duration(hours: 8));
  final japan = instant.toUtc().add(const Duration(hours: 9));
  String clock(DateTime t) =>
      '${t.month}/${t.day} ${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
  return context.tr(
    '北京 ${clock(china)}  ·  日本 ${clock(japan)}',
    'Beijing ${clock(china)}  ·  JST ${clock(japan)}',
  );
}

String bgmDate(int seconds) {
  if (seconds <= 0) return '';
  final t = DateTime.fromMillisecondsSinceEpoch(seconds * 1000);
  return '${t.year}.${t.month.toString().padLeft(2, '0')}.${t.day.toString().padLeft(2, '0')}';
}

String bgmError(BuildContext context, Object? error) =>
    error is LocalizedStateError || error is LocalizedArgumentError
    ? localizedErrorMessage(error!, chinese: context.isChinese)!
    : context.tr(
        '暂时无法加载，请检查网络后重试',
        'Could not load this section. Check your connection.',
      );

void bgmNotice(BuildContext context, String label) {
  ScaffoldMessenger.maybeOf(context)
    ?..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(content: Text(label), behavior: SnackBarBehavior.floating),
    );
}

Future<void> bgmAction(
  BuildContext context,
  Future<void> Function() action,
) async {
  try {
    await action();
  } catch (e) {
    if (context.mounted) bgmNotice(context, bgmError(context, e));
  }
}

Future<T?> pushBgm<T>(BuildContext context, Widget child) =>
    Navigator.of(context).push<T>(MaterialPageRoute<T>(builder: (_) => child));

class BgmScaffold extends StatelessWidget {
  const BgmScaffold({
    super.key,
    required this.title,
    required this.child,
    this.actions = const [],
    this.url,
  });
  final String title;
  final List<Widget> actions;
  final Widget child;
  final String? url;
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
      titleSpacing: Navigator.canPop(context) ? 0 : 16,
      actions: [
        ...actions,
        if (url != null)
          IconButton(
            tooltip: context.tr('分享', 'Share'),
            onPressed: () => ShioriShare.showShareSheet(
              context,
              title: title,
              primaryUrl: url!,
              subject: 'Bangumi',
            ),
            icon: const Icon(Icons.ios_share_rounded),
          ),
      ],
    ),
    body: SafeArea(top: false, child: child),
  );
}

class BgmStrip extends StatefulWidget {
  const BgmStrip({
    super.key,
    required this.children,
    this.padding = EdgeInsets.zero,
  });
  final List<Widget> children;
  final EdgeInsetsGeometry padding;

  @override
  State<BgmStrip> createState() => _BgmStripState();
}

class _BgmStripState extends State<BgmStrip> {
  final _controller = ScrollController();
  bool _canScrollLeft = false;
  bool _canScrollRight = false;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_syncEdges);
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncEdges());
  }

  @override
  void didUpdateWidget(covariant BgmStrip oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.children.length != widget.children.length) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _syncEdges());
    }
  }

  @override
  void dispose() {
    _controller
      ..removeListener(_syncEdges)
      ..dispose();
    super.dispose();
  }

  void _syncEdges() {
    if (!mounted || !_controller.hasClients) return;
    final pos = _controller.position;
    if (!pos.hasContentDimensions) return;
    final left = pos.pixels > 2;
    final right = pos.pixels < pos.maxScrollExtent - 2;
    if (left != _canScrollLeft || right != _canScrollRight) {
      setState(() {
        _canScrollLeft = left;
        _canScrollRight = right;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final scroll = NotificationListener<ScrollMetricsNotification>(
      onNotification: (_) {
        _syncEdges();
        return false;
      },
      child: NouveauDragScroll(
        child: SingleChildScrollView(
          controller: _controller,
          scrollDirection: Axis.horizontal,
          padding: widget.padding,
          child: Row(
            children: [
              for (final (i, v) in widget.children.indexed) ...[
                if (i > 0) const SizedBox(width: 8),
                v,
              ],
            ],
          ),
        ),
      ),
    );
    if (!_canScrollLeft && !_canScrollRight) return scroll;
    return RepaintBoundary(
      child: ShaderMask(
        blendMode: BlendMode.dstIn,
        shaderCallback: (bounds) {
          final fade = bounds.width > 0
              ? (26.0 / bounds.width).clamp(0.0, 0.25)
              : 0.0;
          final stops = <double>[
            0,
            if (_canScrollLeft) fade,
            if (_canScrollRight) 1 - fade,
            1,
          ];
          final colors = <Color>[
            _canScrollLeft ? Colors.transparent : Colors.black,
            if (_canScrollLeft) Colors.black,
            if (_canScrollRight) Colors.black,
            _canScrollRight ? Colors.transparent : Colors.black,
          ];
          return LinearGradient(
            colors: colors,
            stops: stops,
          ).createShader(bounds);
        },
        child: scroll,
      ),
    );
  }
}

class BgmTabs<T> extends StatefulWidget {
  const BgmTabs({
    super.key,
    required this.options,
    required this.selected,
    required this.onSelect,
    this.padding = EdgeInsets.zero,
    this.compact = true,
  });
  final Map<T, String> options;
  final T selected;
  final ValueChanged<T> onSelect;
  final EdgeInsetsGeometry padding;
  final bool compact;
  @override
  State<BgmTabs<T>> createState() => _BgmTabsState<T>();
}

class _BgmTabsState<T> extends State<BgmTabs<T>> {
  final _key = GlobalKey();
  @override
  void initState() {
    super.initState();
    _reveal(false);
  }

  @override
  void didUpdateWidget(BgmTabs<T> old) {
    super.didUpdateWidget(old);
    if (old.selected != widget.selected) _reveal(true);
  }

  void _reveal(bool animate) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final c = _key.currentContext;
      final render = c?.findRenderObject();
      if (!mounted || c == null || render == null || !render.attached) return;
      Scrollable.maybeOf(c, axis: Axis.horizontal)?.position.ensureVisible(
        render,
        alignment: .5,
        duration: animate && !MediaQuery.disableAnimationsOf(c)
            ? NouveauMotion.quick
            : Duration.zero,
        curve: NouveauMotion.ease,
      );
    });
  }

  @override
  Widget build(BuildContext context) => BgmStrip(
    padding: widget.padding,
    children: [
      PrismSegmentedPill<T>(
        options: [
          for (final option in widget.options.entries)
            PillOption<T>(
              value: option.key,
              label: option.value,
              key: option.key == widget.selected ? _key : null,
            ),
        ],
        selected: widget.selected,
        onChanged: widget.onSelect,
        compact: widget.compact,
      ),
    ],
  );
}

/// Slim underline navigation tabs that separate primary section navigation from
/// filter pills below without adding bulky stacked capsule height on mobile.
class BgmUnderlineTabs<T> extends StatefulWidget {
  const BgmUnderlineTabs({
    super.key,
    required this.options,
    required this.selected,
    required this.onSelect,
    this.padding = EdgeInsets.zero,
  });

  final Map<T, String> options;
  final T selected;
  final ValueChanged<T> onSelect;
  final EdgeInsetsGeometry padding;

  @override
  State<BgmUnderlineTabs<T>> createState() => _BgmUnderlineTabsState<T>();
}

class _BgmUnderlineTabsState<T> extends State<BgmUnderlineTabs<T>> {
  final _key = GlobalKey();

  @override
  void initState() {
    super.initState();
    _reveal(false);
  }

  @override
  void didUpdateWidget(BgmUnderlineTabs<T> old) {
    super.didUpdateWidget(old);
    if (old.selected != widget.selected) _reveal(true);
  }

  void _reveal(bool animate) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final c = _key.currentContext;
      final render = c?.findRenderObject();
      if (!mounted || c == null || render == null || !render.attached) return;
      Scrollable.maybeOf(c, axis: Axis.horizontal)?.position.ensureVisible(
        render,
        alignment: .5,
        duration: animate && !MediaQuery.disableAnimationsOf(c)
            ? NouveauMotion.quick
            : Duration.zero,
        curve: NouveauMotion.ease,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.nouveau;
    final scheme = palette.scheme;
    final disableMotion = MediaQuery.disableAnimationsOf(context);
    final baseStyle = Theme.of(context).textTheme.labelLarge;

    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: palette.hairline, width: 0.8)),
      ),
      child: NouveauDragScroll(
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: widget.padding,
          child: Row(
            children: [
              for (final entry in widget.options.entries)
                () {
                  final active = entry.key == widget.selected;
                  return InkWell(
                    key: active ? _key : null,
                    borderRadius: const BorderRadius.vertical(
                      top: Radius.circular(10),
                    ),
                    onTap: () {
                      if (!active) widget.onSelect(entry.key);
                    },
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(10, 6, 10, 0),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            entry.value,
                            maxLines: 1,
                            style: baseStyle?.copyWith(
                              color: active
                                  ? scheme.primary
                                  : scheme.onSurfaceVariant,
                              fontWeight: active
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                            ),
                          ),
                          const SizedBox(height: 6),
                          AnimatedContainer(
                            duration: disableMotion
                                ? Duration.zero
                                : const Duration(milliseconds: 200),
                            curve: NouveauMotion.ease,
                            height: 2.5,
                            width: active ? 20 : 0,
                            decoration: BoxDecoration(
                              color: active
                                  ? scheme.primary
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(999),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                }(),
            ],
          ),
        ),
      ),
    );
  }
}

/// Compact pill-shaped dropdown selector used to fold secondary dimensions
/// (like media type or sort order) into a single toolbar row on mobile.
class BgmSelectPill<T> extends StatelessWidget {
  const BgmSelectPill({
    super.key,
    required this.options,
    required this.selected,
    required this.onSelect,
    this.highlighted = false,
    this.tooltip,
    this.icon,
  });

  final Map<T, String> options;
  final T selected;
  final ValueChanged<T> onSelect;
  final bool highlighted;
  final String? tooltip;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final palette = context.nouveau;
    final scheme = palette.scheme;
    final label = options[selected] ?? options.values.firstOrNull ?? '';
    final fg = highlighted ? scheme.onPrimaryContainer : scheme.onSurface;

    return PopupMenuButton<T>(
      tooltip: tooltip ?? label,
      initialValue: selected,
      position: PopupMenuPosition.under,
      onSelected: (value) {
        if (value != selected) onSelect(value);
      },
      itemBuilder: (context) => [
        for (final entry in options.entries)
          PopupMenuItem<T>(
            value: entry.key,
            height: 40,
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    entry.value,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      fontWeight: entry.key == selected
                          ? FontWeight.w700
                          : FontWeight.w400,
                      color: entry.key == selected ? scheme.primary : null,
                    ),
                  ),
                ),
                if (entry.key == selected) ...[
                  const SizedBox(width: 8),
                  Icon(Icons.check_rounded, size: 17, color: scheme.primary),
                ],
              ],
            ),
          ),
      ],
      child: Container(
        padding: const EdgeInsets.fromLTRB(10, 5, 6, 5),
        decoration: BoxDecoration(
          color: highlighted ? palette.accentFill : scheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: highlighted ? palette.accentStroke : palette.hairline,
            width: 0.9,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 14, color: fg),
              const SizedBox(width: 4),
            ],
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 120),
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  color: fg,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const SizedBox(width: 1),
            Icon(Icons.arrow_drop_down_rounded, size: 17, color: fg),
          ],
        ),
      ),
    );
  }
}

class BgmMessage extends StatelessWidget {
  const BgmMessage(
    this.text, {
    super.key,
    this.retry,
    this.action,
    this.icon = Icons.info_outline_rounded,
  });
  final String text;
  final VoidCallback? retry;
  final String? action;
  final IconData icon;
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final message = Text(
      text,
      style: Theme.of(
        context,
      ).textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
    );
    final button = action != null
        ? TextButton(onPressed: retry, child: Text(action!))
        : IconButton(
            onPressed: retry,
            tooltip: context.tr('重试', 'Retry'),
            icon: const Icon(Icons.refresh_rounded),
          );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: retry,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
          child: Row(
            children: [
              Icon(icon, size: 19, color: scheme.primary),
              const SizedBox(width: 10),
              Expanded(
                child: LayoutBuilder(
                  builder: (ctx, bounds) {
                    if (retry == null) return message;
                    final large = MediaQuery.textScalerOf(ctx).scale(14) > 18;
                    if (action != null && (bounds.maxWidth < 310 || large)) {
                      return Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [message, button],
                      );
                    }
                    return Row(
                      children: [
                        Expanded(child: message),
                        const SizedBox(width: 6),
                        button,
                      ],
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Built on first appearance; rebuilding the theme or an unrelated
/// progress indicator does not reissue requests or shuffle the shelf.
class BgmRead<T extends Object> extends StatefulWidget {
  const BgmRead({
    super.key,
    required this.load,
    required this.builder,
    this.placeholder,
    this.identity,
    this.onError,
  });
  final Future<T> Function() load;
  final Widget Function(T) builder;
  final Widget? placeholder;
  final Object? identity;
  final Widget Function(Object, VoidCallback)? onError;
  @override
  State<BgmRead<T>> createState() => _BgmReadState<T>();
}

class _BgmReadState<T extends Object> extends State<BgmRead<T>>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;
  late Future<T> future = Future.sync(widget.load);
  @override
  void didUpdateWidget(BgmRead<T> old) {
    super.didUpdateWidget(old);
    if (old.identity != widget.identity) future = Future.sync(widget.load);
  }

  void _retry() => setState(() => future = Future.sync(widget.load));
  @override
  Widget build(BuildContext context) {
    super.build(context);
    return FutureBuilder<T>(
      future: future,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return widget.placeholder ?? const NouveauParagraphSkeleton();
        }
        if (snap.hasError) {
          return widget.onError?.call(snap.error!, _retry) ??
              BgmMessage(bgmError(context, snap.error), retry: _retry);
        }
        return widget.builder(snap.requireData);
      },
    );
  }
}

/// A paginated sliver retaining loaded items on a failed next page. Only the
/// response that belongs to the current filter/account may extend the list.
class BgmPaged<T> extends StatefulWidget {
  const BgmPaged({
    super.key,
    required this.request,
    required this.itemKey,
    required this.sliver,
    this.identity,
    this.before = const [],
    this.empty,
    this.failure,
    this.loading,
    this.bottom = 112,
  });
  final Future<BangumiPage<T>> Function(int offset) request;
  final Object Function(T item) itemKey;
  final Widget Function(List<T> items) sliver;
  final Object? identity;
  final List<Widget> before;
  final Widget? empty, loading;
  final Widget Function(Object error, VoidCallback retry)? failure;
  final double bottom;
  @override
  State<BgmPaged<T>> createState() => _BgmPagedState<T>();
}

class _BgmPagedState<T> extends State<BgmPaged<T>> {
  final _scroll = ScrollController();
  final _items = <T>[];
  final _seen = <Object>{};
  int _ticket = 0;
  int? _offset = 0;
  bool _loading = false;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_nearEnd);
    unawaited(_fetch());
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(BgmPaged<T> old) {
    super.didUpdateWidget(old);
    if (widget.identity != old.identity) {
      // Scrolled-under app bars also listen to these notifications. Send
      // them after the new filter's slivers have been laid out.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _scroll.hasClients && _scroll.offset != 0) {
          _scroll.jumpTo(0);
        }
      });
      unawaited(_fetch(reset: true));
    }
  }

  void _nearEnd() {
    if (_scroll.hasClients &&
        _scroll.position.extentAfter < 360 &&
        _error == null &&
        _items.isNotEmpty) {
      unawaited(_fetch());
    }
  }

  Future<void> _fetch({bool reset = false}) async {
    if (!reset && (_loading || _offset == null)) return;
    final ticket = ++_ticket;
    setState(() {
      if (reset) {
        _offset = 0;
        _items.clear();
        _seen.clear();
      }
      _loading = true;
      _error = null;
    });
    try {
      final start = _offset!;
      final page = await widget.request(start);
      if (!mounted || _ticket != ticket) return;
      _items.addAll(page.items.where((v) => _seen.add(widget.itemKey(v))));
      _offset = page.hasMore && page.nextOffset > start
          ? page.nextOffset
          : null;
    } catch (e) {
      if (mounted && _ticket == ticket) _error = e;
    } finally {
      if (mounted && _ticket == ticket) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    Widget wrap(Widget child) => SliverToBoxAdapter(child: child);
    final error = _error;
    return RefreshIndicator(
      onRefresh: () => _fetch(reset: true),
      child: CustomScrollView(
        controller: _scroll,
        cacheExtent: 600,
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          for (final child in widget.before) wrap(child),
          if (_items.isNotEmpty) widget.sliver(_items),
          if (error != null)
            wrap(
              _items.isEmpty && widget.failure != null
                  ? widget.failure!(error, _fetch)
                  : Padding(
                      padding: bgmPadding(context, bottom: 12),
                      child: BgmMessage(
                        bgmError(context, error),
                        retry: _fetch,
                      ),
                    ),
            )
          else if (_loading)
            wrap(
              _items.isEmpty
                  ? widget.loading ??
                        const NouveauPosterGridSkeleton(shrinkWrap: true)
                  : const Padding(
                      padding: EdgeInsets.all(20),
                      child: Center(
                        child: CircularProgressIndicator.adaptive(),
                      ),
                    ),
            )
          else if (_offset != null)
            wrap(
              Center(
                child: TextButton.icon(
                  onPressed: _fetch,
                  icon: const Icon(Icons.expand_more_rounded),
                  label: Text(context.tr('加载更多', 'Load more')),
                ),
              ),
            )
          else if (_items.isEmpty)
            wrap(
              widget.empty ??
                  NouveauCrestEmptyState(
                    title: context.tr('暂无结果', 'No results'),
                    bottomPadding: 28,
                  ),
            ),
          wrap(SizedBox(height: widget.bottom)),
        ],
      ),
    );
  }
}

class BgmPosterGrid extends StatelessWidget {
  const BgmPosterGrid({
    super.key,
    required this.controller,
    required this.items,
    required this.onOpen,
  });
  final AppController controller;
  final List<BangumiSubject> items;
  final ValueChanged<BangumiSubject> onOpen;

  @override
  Widget build(BuildContext context) => SliverLayoutBuilder(
    builder: (context, c) {
      final layout = NouveauPosterLayout.of(context, c.crossAxisExtent);
      final cols = layout.grid.crossAxisCount;
      final available = math.max(0.0, c.crossAxisExtent - layout.padding * 2);
      final tileWidth =
          (available - layout.grid.crossAxisSpacing * (cols - 1)) / cols;
      return SliverPadding(
        padding: EdgeInsets.fromLTRB(layout.padding, 12, layout.padding, 6),
        sliver: SliverGrid.builder(
          gridDelegate: layout.grid,
          itemCount: items.length,
          addAutomaticKeepAlives: false,
          addRepaintBoundaries: true,
          itemBuilder: (_, i) => _Poster(
            controller: controller,
            subject: items[i],
            tileWidth: tileWidth,
            onTap: () => onOpen(items[i]),
          ),
        ),
      );
    },
  );
}

final _largeBangumiCover = RegExp(
  r'^https://lain\.bgm\.tv/pic/cover/l/[0-9a-f]{2}/[0-9a-f]{2}/\d+(?:_[a-zA-Z0-9]+)?\.(?:jpg|png|webp)$',
);

// Official width-only variants keep the aspect ratio. Preserve the original
// URL for fallback, signed links and unknown image paths.
String bangumiCoverAt(String url, double pixels) {
  if (!pixels.isFinite ||
      pixels <= 0 ||
      pixels > 1200 ||
      !_largeBangumiCover.hasMatch(url)) {
    return url;
  }
  final width = const [200, 400, 600, 800, 1200].firstWhere((n) => n >= pixels);
  return url.replaceFirst('/pic/', '/r/$width/pic/');
}

class _Poster extends StatelessWidget {
  const _Poster({
    required this.controller,
    required this.subject,
    required this.tileWidth,
    required this.onTap,
  });
  final AppController controller;
  final BangumiSubject subject;
  final double tileWidth;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => NouveauPosterCard(
    // Leave room for the hover zoom and avoid a second resample near the
    // exact device resolution, especially on standard-density desktops.
    title: bgmTitle(controller, subject),
    posterUrl: bangumiCoverAt(
      subject.coverUrl,
      tileWidth * math.max(1.5, MediaQuery.devicePixelRatioOf(context) * 1.2),
    ),
    fallbackUrl: subject.coverUrl,
    badgeFallback: subject.score > 0
        ? '★ ${subject.score.toStringAsFixed(1)}'
        : subject.relation.isNotEmpty
        ? subject.relation
        : subject.platform,
    onTap: onTap,
  );
}

class BgmShelf extends StatelessWidget {
  const BgmShelf({
    super.key,
    required this.controller,
    required this.onOpen,
    required this.items,
    this.loading = false,
    this.inset = 0,
  });
  final AppController controller;
  final List<BangumiSubject> items;
  final ValueChanged<BangumiSubject> onOpen;
  final bool loading;
  final double inset;

  @override
  Widget build(BuildContext context) {
    final w = MediaQuery.sizeOf(context).width >= 780 ? 152.0 : 121.0;
    return SizedBox(
      height: w / .67 + NouveauPosterLayout.captionHeight(context),
      child: NouveauDragScroll(
        child: ListView.separated(
          padding: EdgeInsets.symmetric(horizontal: inset),
          scrollDirection: Axis.horizontal,
          primary: false,
          cacheExtent: 420,
          addAutomaticKeepAlives: false,
          addRepaintBoundaries: true,
          itemCount: loading ? 6 : items.length,
          separatorBuilder: (_, _) => const SizedBox(width: 12),
          itemBuilder: (_, i) => SizedBox(
            width: w,
            child: loading
                ? NouveauPosterSkeleton(index: i)
                : _Poster(
                    controller: controller,
                    subject: items[i],
                    tileWidth: w,
                    onTap: () => onOpen(items[i]),
                  ),
          ),
        ),
      ),
    );
  }
}

class BgmFace extends StatelessWidget {
  const BgmFace({
    super.key,
    required this.url,
    this.size = 48,
    this.poster = false,
    this.character = false,
    this.name = '',
  });
  final String url;
  final double size;
  final bool poster;
  final bool character;
  final String name;
  @override
  Widget build(BuildContext context) => SizedBox(
    width: size,
    height: poster ? size * 1.42 : size,
    child: NouveauNetworkImage(
      url: url,
      // Character portraits are often tall, full-length illustrations.
      alignment: character ? Alignment.topCenter : Alignment.center,
      placeholder: name.trim().isEmpty
          ? null
          : ExcludeSemantics(
              child: ColoredBox(
                color: Theme.of(context).colorScheme.primaryContainer,
                child: Center(
                  child: Text(
                    name.trim().characters.first,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.onPrimaryContainer,
                      fontSize: size * .4,
                    ),
                    textScaler: TextScaler.noScaling,
                  ),
                ),
              ),
            ),
      decodeToDisplaySize: true,
      borderRadius: BorderRadius.circular(poster ? 11 : size / 2),
    ),
  );
}

class BgmLabel extends StatelessWidget {
  const BgmLabel(this.text, {super.key, this.trailing, this.icon, this.count});
  final String text;
  final Widget? trailing;
  final IconData? icon;
  final int? count;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 22, bottom: 12),
    child: PrismSectionHeader(
      title: text,
      trailing: trailing,
      icon: icon,
      badge: count != null ? '$count' : null,
    ),
  );
}
