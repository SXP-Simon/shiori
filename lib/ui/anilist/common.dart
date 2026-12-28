import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/l10n/localized_error.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/widgets/shiori_toast.dart';
import 'package:shiori/ui/widgets/anilist_sheets.dart';

part 'skeletons.dart';

String aniListError(BuildContext context, Object error) =>
    localizedErrorMessage(error, chinese: context.isChinese) ??
    context.tr('请求未完成，请稍后重试', 'Request failed. Try again later.');

/// Complete only the initiating route, even when a deep link opened another
/// page during the request. Returns true when feedback can be shown on top.
bool finishAniListRoute<T>(BuildContext context, [T? result]) {
  if (!context.mounted) return false;
  final route = ModalRoute.of(context);
  if (route == null || !route.isActive) return false;
  if (!route.isCurrent) {
    route.navigator!.removeRoute(route, result);
    return false;
  }
  route.navigator!.pop(result);
  return true;
}

Future<bool> requireAniListAccount(
  BuildContext context,
  AppController controller,
) async {
  if (controller.isAniListAuthenticated) return true;
  await showAniListConnectSheet(context, controller);
  // Loading the newly authenticated viewer can change the state of a toggle.
  // Let the user see that state before deciding whether to change it.
  return false;
}

String aniListCount(BuildContext context, int value) {
  if (context.isChinese) {
    return value >= 10000
        ? '${(value / 10000).toStringAsFixed(1)} 万'
        : '$value';
  }
  if (value >= 1000000) return '${(value / 1000000).toStringAsFixed(1)}M';
  return value >= 1000 ? '${(value / 1000).toStringAsFixed(1)}K' : '$value';
}

String aniListTime(BuildContext context, int seconds, {bool dateOnly = false}) {
  if (seconds <= 0) return '';
  final time = DateTime.fromMillisecondsSinceEpoch(seconds * 1000);
  final delta = DateTime.now().difference(time);
  if (!dateOnly && !delta.isNegative) {
    if (delta.inMinutes < 1) return context.tr('刚刚', 'Just now');
    if (delta.inHours < 1) {
      return (context.isChinese
          ? '${delta.inMinutes} 分钟前'
          : '${delta.inMinutes}m ago');
    }
    if (delta.inDays < 1) {
      return (context.isChinese
          ? '${delta.inHours} 小时前'
          : '${delta.inHours}h ago');
    }
    if (delta.inDays < 7) {
      return (context.isChinese
          ? '${delta.inDays} 天前'
          : '${delta.inDays}d ago');
    }
  }
  String pad(int n) => n.toString().padLeft(2, '0');
  return '${time.year}.${pad(time.month)}.${pad(time.day)}${dateOnly ? '' : ' · ${pad(time.hour)}:${pad(time.minute)}'}';
}

/// Main detail columns line up with the 1100px hero in shiori_ui.
double aniListInset(double width) =>
    math.max(width < 520 ? 16.0 : 20.0, (width - 1100) / 2 + 20);

class AniListPageScaffold extends StatelessWidget {
  const AniListPageScaffold({
    super.key,
    required this.title,
    required this.child,
    this.actions = const [],
  });
  final String title;
  final Widget child;
  final List<Widget> actions;
  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: context.nouveau.scheme.surface,
    appBar: AppBar(
      titleSpacing: 0,
      title: Text(
        title,
        style: Theme.of(context).textTheme.titleLarge,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      scrolledUnderElevation: 0,
      backgroundColor: context.nouveau.scheme.surface,
      leading: IconButton(
        tooltip: context.tr('返回', 'Back'),
        icon: const Icon(Icons.arrow_back_rounded),
        onPressed: () => Navigator.of(context).maybePop(),
      ),
      actions: [...actions, const SizedBox(width: 6)],
    ),
    body: SafeArea(top: false, child: child),
  );
}

class AniListFailure extends StatelessWidget {
  const AniListFailure(this.error, {super.key, required this.retry});
  final Object error;
  final VoidCallback retry;
  @override
  Widget build(BuildContext context) => NouveauCrestEmptyState(
    title: context.tr('加载失败', 'Could not load'),
    subtitle: aniListError(context, error),
    actionLabel: context.tr('重试', 'Retry'),
    actionIcon: Icons.refresh_rounded,
    onAction: retry,
    bottomPadding: 28,
    crestSize: 56,
  );
}

class AniListTabs<T> extends StatefulWidget {
  const AniListTabs({
    super.key,
    required this.values,
    required this.value,
    required this.onChanged,
    this.padding = EdgeInsets.zero,
    this.segmented = false,
  });
  final Map<T, String> values;
  final T value;
  final ValueChanged<T> onChanged;
  final EdgeInsetsGeometry padding;
  final bool segmented;

  @override
  State<AniListTabs<T>> createState() => _AniListTabsState<T>();
}

class _AniListTabsState<T> extends State<AniListTabs<T>> {
  final _scroll = ScrollController(keepScrollOffset: false);
  final _anchors = <T, GlobalKey>{};

  @override
  void didUpdateWidget(AniListTabs<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    _anchors.removeWhere((key, _) => !widget.values.containsKey(key));
    if (oldWidget.value != widget.value) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _reveal(animate: true),
      );
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// Direct links can open the last tab on a narrow screen. Only scroll the
  /// horizontal strip, preserving the reader's position in the enclosing page.
  void _reveal({bool animate = false}) {
    if (!mounted ||
        !_scroll.hasClients ||
        _scroll.position.maxScrollExtent == 0) {
      return;
    }
    final target = _anchors[widget.value]?.currentContext?.findRenderObject();
    final viewport = context.findRenderObject();
    if (target is! RenderBox || viewport is! RenderBox || !target.attached) {
      return;
    }
    final left = target.localToGlobal(Offset.zero, ancestor: viewport).dx;
    if (left >= 0 && left + target.size.width <= viewport.size.width) return;
    _scroll.position.ensureVisible(
      target,
      alignment: .5,
      duration: animate && !MediaQuery.disableAnimationsOf(context)
          ? NouveauMotion.quick
          : Duration.zero,
      curve: NouveauMotion.curve,
    );
  }

  Key _anchor(T value) => _anchors.putIfAbsent(value, () => GlobalKey());

  @override
  Widget build(BuildContext context) =>
      NotificationListener<ScrollMetricsNotification>(
        onNotification: (notice) {
          if (notice.depth == 0) _reveal();
          return false;
        },
        child: NouveauDragScroll(
          child: SingleChildScrollView(
            controller: _scroll,
            padding: widget.padding,
            scrollDirection: Axis.horizontal,
            child: widget.segmented
                ? PrismSegmentedPill<T>(
                    compact: true,
                    selected: widget.value,
                    onChanged: widget.onChanged,
                    options: [
                      for (final entry in widget.values.entries)
                        PillOption(
                          key: _anchor(entry.key),
                          value: entry.key,
                          label: entry.value,
                        ),
                    ],
                  )
                : Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final entry in widget.values.entries)
                        Padding(
                          key: _anchor(entry.key),
                          padding: const EdgeInsets.only(right: 8),
                          child: NouveauSelectablePill(
                            label: entry.value,
                            selected: entry.key == widget.value,
                            onTap: () {
                              if (entry.key != widget.value) {
                                widget.onChanged(entry.key);
                              }
                            },
                          ),
                        ),
                    ],
                  ),
          ),
        ),
      );
}

class AniListFavouriteButton extends StatelessWidget {
  const AniListFavouriteButton({
    super.key,
    required this.controller,
    required this.ref,
    this.compact = false,
  });
  final AppController controller;
  final AniListRef ref;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    if (ref.favouriteBlocked || ref.id <= 0) return const SizedBox.shrink();
    final session = controller.aniListSession;
    return ListenableBuilder(
      listenable: session,
      builder: (context, _) {
        final value = session.favourite(ref);
        final busy = session.isBusy(ref.key);
        final selected = value.selected && controller.isAniListAuthenticated;
        final scheme = context.nouveau.scheme;
        final label = selected
            ? context.tr('取消喜欢', 'Remove from favorites')
            : context.tr('喜欢', 'Add to favorites');
        final count = value.count == null
            ? ''
            : ' · ${aniListCount(context, value.count!)}';
        final color = selected ? scheme.error : scheme.primary;
        final icon = busy
            ? SizedBox.square(
                dimension: 17,
                child: CircularProgressIndicator(strokeWidth: 2, color: color),
              )
            : Icon(
                selected
                    ? Icons.favorite_rounded
                    : Icons.favorite_border_rounded,
                size: compact ? 22 : 18,
                color: color,
              );
        Future<void> toggle() async {
          final epoch = session.epoch;
          if (!await requireAniListAccount(context, controller) ||
              !context.mounted ||
              epoch != session.epoch) {
            return;
          }
          try {
            await session.toggleFavourite(controller.anilistToken, ref);
            if (!context.mounted || epoch != session.epoch) return;
            final saved = session.favourite(ref).selected;
            showSuccessToast(
              context,
              saved
                  ? context.tr('已加入 AniList 喜欢', 'Added to AniList favorites')
                  : context.tr('已取消喜欢', 'Removed from favorites'),
              icon: saved
                  ? Icons.favorite_rounded
                  : Icons.favorite_border_rounded,
            );
          } catch (e) {
            if (!context.mounted || epoch != session.epoch) return;
            showErrorToast(
              context,
              session.needsFavouriteCheck(ref.key)
                  ? context.tr(
                      '喜欢状态未确认，再点一次会先核对。',
                      'Favorite not confirmed. Tap again to check first.',
                    )
                  : aniListError(context, e),
            );
          }
        }

        final tooltip = '$label · ${ref.name}';
        if (compact) {
          return IconButton(
            tooltip: tooltip,
            onPressed: busy ? null : toggle,
            icon: icon,
          );
        }
        return Tooltip(
          message: tooltip,
          child: PrismPress(
            onTap: busy ? null : toggle,
            selected: selected,
            borderRadius: BorderRadius.circular(999),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
              decoration: BoxDecoration(
                color: selected
                    ? Color.alphaBlend(
                        color.withValues(alpha: .12),
                        scheme.surface,
                      )
                    : scheme.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(
                  color: selected
                      ? color.withValues(alpha: .32)
                      : context.nouveau.goldStroke,
                  width: .9,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  icon,
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      '${selected ? context.tr('已喜欢', 'Favorited') : context.tr('喜欢', 'Favorite')}$count',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        color: selected ? color : scheme.onSurface,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Explicit request identity keeps old search, filter, or account responses
/// out of the current list. A failed next page retains what was already read.
class AniListPagedView<T> extends StatefulWidget {
  const AniListPagedView({
    super.key,
    required this.requestKey,
    required this.load,
    required this.itemBuilder,
    this.initialItems,
    this.header,
    this.emptyLabel,
    this.posters = false,
    this.skeleton = const AniListSkeleton.credit(),
    this.columns = false,
    this.bottom = 28,
    this.onRefresh,
    this.keepHeaderPosition = false,
    this.inset,
  });
  final Object requestKey;
  // A complete list, used only on first mount. Refresh and filter changes
  // always start at page one with the current viewer.
  final List<T>? initialItems;
  final Future<AniListPage<T>> Function(int page) load;
  final Widget Function(BuildContext context, T item) itemBuilder;
  final Widget? header;
  final String? emptyLabel;
  final bool posters;
  final Widget skeleton;
  final bool columns;
  final double bottom;
  final double? inset;
  final Future<void> Function()? onRefresh;
  final bool keepHeaderPosition;

  @override
  State<AniListPagedView<T>> createState() => _AniListPagedViewState<T>();
}

class _AniListPagedViewState<T> extends State<AniListPagedView<T>> {
  final _items = <T>[];
  final _scroll = ScrollController();
  bool _retryReset = false;
  bool _appending = false;
  int _page = 0;
  int _request = 0;
  bool _more = true;
  bool _busy = false;
  Object? _error;

  @override
  void initState() {
    super.initState();
    if (widget.initialItems case final items?) {
      _items.addAll(items);
      _more = false;
    } else {
      _load(reset: true);
    }
    _scroll.addListener(_onScroll);
  }

  @override
  void didUpdateWidget(covariant AniListPagedView<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.requestKey != oldWidget.requestKey) {
      _items.clear();
      _page = 0;
      _more = true;
      _load(reset: true);
      // Keep an inline filter visible when it sits below a long biography.
      // Reset standalone result grids outside the current build.
      if (!widget.keepHeaderPosition) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _scroll.hasClients && _scroll.offset != 0) {
            _scroll.jumpTo(0);
          }
        });
      }
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_busy &&
        _more &&
        _error == null &&
        _scroll.position.extentAfter < 320 &&
        _scroll.offset > 0) {
      _load();
    }
  }

  Future<void> _load({bool reset = false}) async {
    if (!reset && (_busy || !_more)) return;
    final request = ++_request;
    final page = reset ? 1 : _page + 1;
    setState(() {
      _busy = true;
      _appending = !reset;
      _error = null;
    });
    try {
      final result = await widget.load(page);
      if (!mounted || request != _request) return;
      setState(() {
        if (reset) _items.clear();
        _items.addAll(result.items);
        _more = result.hasNext;
        _page = page;
        _busy = false;
      });
    } catch (e) {
      if (!mounted || request != _request) return;
      setState(() {
        _error = e;
        _retryReset = reset;
        _busy = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final layout = NouveauPosterLayout.of(context, box.maxWidth);
      final inset =
          widget.inset ??
          (widget.posters ? layout.padding : aniListInset(box.maxWidth));
      final wide =
          widget.columns &&
          _aniListColumnsFit(context, box.maxWidth - inset * 2);
      // Keep loaded children mounted. Initial and subsequent pages occupy the
      // same sliver slots, including the last partial row on wide screens.
      final columns = widget.posters
          ? layout.grid.crossAxisCount
          : (wide ? 2 : 1);
      final pending = !_busy
          ? 0
          : _items.isEmpty
          ? columns * (widget.posters ? 2 : 4)
          : _appending
          ? columns
          : 0;
      final count = _items.length + pending;
      Widget row(int i) {
        if (i < _items.length) return widget.itemBuilder(context, _items[i]);
        if (widget.posters) return NouveauPosterSkeleton(index: i);
        return widget.skeleton;
      }

      return RefreshIndicator(
        onRefresh: () async {
          await widget.onRefresh?.call();
          if (mounted) await _load(reset: true);
        },
        child: CustomScrollView(
          controller: _scroll,
          cacheExtent: 600,
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          physics: const BouncingScrollPhysics(
            parent: AlwaysScrollableScrollPhysics(),
          ),
          slivers: [
            if (widget.header != null) SliverToBoxAdapter(child: widget.header),
            if (_items.isEmpty && _error != null)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.only(top: 22),
                  child: AniListFailure(
                    _error!,
                    retry: () => _load(reset: true),
                  ),
                ),
              )
            else if (count == 0 && !_more && widget.emptyLabel != '')
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.only(top: 24),
                  child: NouveauCrestEmptyState(
                    title:
                        widget.emptyLabel ??
                        context.tr('暂无内容', 'Nothing here yet'),
                    bottomPadding: 0,
                    crestSize: 56,
                  ),
                ),
              )
            else
              SliverPadding(
                padding: EdgeInsets.fromLTRB(inset, 4, inset, 4),
                sliver: widget.posters
                    ? SliverGrid.builder(
                        gridDelegate: layout.grid,
                        itemCount: count,
                        addAutomaticKeepAlives: false,
                        addRepaintBoundaries: true,
                        itemBuilder: (_, i) => row(i),
                      )
                    : SliverList.separated(
                        itemCount: wide ? (count + 1) ~/ 2 : count,
                        addAutomaticKeepAlives: false,
                        addRepaintBoundaries: true,
                        itemBuilder: (_, i) => wide
                            ? Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Expanded(child: row(i * 2)),
                                  const SizedBox(width: 14),
                                  Expanded(
                                    child: i * 2 + 1 < count
                                        ? row(i * 2 + 1)
                                        : const SizedBox.shrink(),
                                  ),
                                ],
                              )
                            : row(i),
                        separatorBuilder: (_, _) => const SizedBox(height: 12),
                      ),
              ),
            if (!_busy &&
                (_more || _error != null) &&
                (_items.isNotEmpty || _error == null))
              SliverToBoxAdapter(
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 14),
                    child: Column(
                      children: [
                        if (_error != null)
                          Text(
                            aniListError(context, _error!),
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        NouveauSectionLinkPill(
                          label: _error == null
                              ? context.tr('加载更多', 'Load more')
                              : context.tr('重试', 'Retry'),
                          onTap: () => _load(
                            reset:
                                _page == 0 || (_error != null && _retryReset),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            SliverToBoxAdapter(child: SizedBox(height: widget.bottom)),
          ],
        ),
      );
    },
  );
}

class AniListPanel extends StatelessWidget {
  const AniListPanel({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(14),
    this.highlighted = false,
    this.onTap,
  });
  final Widget child;
  final EdgeInsetsGeometry padding;
  final bool highlighted;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.nouveau;
    final card = Container(
      width: double.infinity,
      padding: padding,
      decoration: BoxDecoration(
        color: highlighted
            ? Color.alphaBlend(
                palette.scheme.primary.withValues(alpha: .065),
                palette.scheme.surfaceContainerLow,
              )
            : palette.scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: highlighted
              ? palette.scheme.primary.withValues(alpha: .4)
              : palette.hairline,
        ),
      ),
      child: child,
    );
    return onTap == null ? card : PrismPress(onTap: onTap, child: card);
  }
}
