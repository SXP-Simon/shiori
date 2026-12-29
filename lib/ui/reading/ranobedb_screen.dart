import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:shiori/core/share/shiori_share.dart';
import 'package:shiori/data/reading/ranobedb_client.dart';
import 'package:shiori/data/reading/reading_title.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/ui/reading/reading_title_picker.dart';
import 'package:shiori_ui/shiori_ui.dart';

/// Public RanobeDB lookup for light novel bunko volumes, release dates, and
/// verified BOOK☆WALKER store links. Opened only after user selection.
class RanobeDbScreen extends StatefulWidget {
  const RanobeDbScreen({
    super.key,
    required this.title,
    this.client,
    this.open = ShioriShare.openWithFeedback,
  });

  final ReadingTitle title;
  final RanobeDbClient? client;
  final Future<bool> Function(BuildContext, String) open;

  @override
  State<RanobeDbScreen> createState() => _RanobeDbScreenState();
}

mixin _RanobeRetryWindow<T extends StatefulWidget> on State<T> {
  DateTime? _retryAt;
  Timer? _wake;

  void _checkLimit(RanobeDbClient client) {
    _wake?.cancel();
    final window = client.retryWindow;
    _retryAt = window?.until;
    if (window != null) {
      _wake = Timer(window.delay, () {
        if (mounted) setState(() => _checkLimit(client));
      });
    }
  }

  @override
  void dispose() {
    _wake?.cancel();
    super.dispose();
  }
}

class _RanobeDbScreenState extends State<RanobeDbScreen>
    with _RanobeRetryWindow {
  static final _sharedClient = RanobeDbClient();

  RanobeDbClient get _client => widget.client ?? _sharedClient;
  late final _query = TextEditingController(text: widget.title.name);
  final _focus = FocusNode();

  List<RanobeSeriesSummary>? _results;
  String? _searchedQuery;
  Future<List<RanobeSeriesSummary>>? _request;
  Object? _error;
  bool _opening = false;
  int _generation = 0;

  List<String> get _names =>
      {widget.title.name, ...widget.title.names}.toList();

  @override
  void initState() {
    super.initState();
    if (_query.text.trim().isNotEmpty) {
      _search();
    }
  }

  @override
  void dispose() {
    _query.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _search({bool refresh = false, String? overrideQuery}) async {
    final target = (overrideQuery ?? _query.text).trim();
    if (target.isEmpty) {
      setState(() {
        _results = null;
        _searchedQuery = '';
        _error = null;
        _request = null;
      });
      return;
    }
    final generation = ++_generation;
    final future = _client.search(target, refresh: refresh);
    setState(() {
      _searchedQuery = target;
      _request = future;
      _error = null;
    });
    try {
      final list = await future;
      if (!mounted || generation != _generation) return;
      _results = list;
    } catch (error) {
      if (!mounted || generation != _generation) return;
      _error = error;
      if (error == RanobeDbFailure.limited) _checkLimit(_client);
    } finally {
      if (mounted && generation == _generation) {
        setState(() => _request = null);
      }
    }
    if (mounted && generation == _generation && _error == null) {
      setState(() => _checkLimit(_client));
    }
  }

  Future<void> _otherTitle() async {
    _focus.unfocus();
    final choice = await showReadingTitlePicker(
      context,
      names: _names,
      selected: _query.text,
    );
    if (!mounted || choice == null) return;
    _query.text = choice;
    await _search(overrideQuery: choice);
  }

  Future<void> _openSeries(RanobeSeriesSummary series) async {
    if (_opening) return;
    _opening = true;
    _focus.unfocus();
    try {
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => _RanobeSeriesScreen(
            summary: series,
            title: widget.title,
            client: _client,
            open: widget.open,
          ),
        ),
      );
    } finally {
      _opening = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final busy = _request != null;
    final items = _results ?? const <RanobeSeriesSummary>[];
    final searched = (_searchedQuery ?? '').isNotEmpty;
    final canSearch = !busy && _retryAt == null;
    return NouveauPage.settings(
      appBar: NouveauAppBar(
        title: FittedBox(fit: BoxFit.scaleDown, child: const Text('RanobeDB')),
        actions: [
          NouveauIconButton(
            tooltip: context.tr('刷新结果', 'Refresh results'),
            icon: const Icon(Icons.refresh_rounded),
            onPressed: canSearch ? () => _search(refresh: true) : null,
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: ListView(
          primary: true,
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 28),
          children: [
            NouveauSearchBar(
              controller: _query,
              focusNode: _focus,
              hintText: context.tr('轻小说标题或罗马音', 'Light novel title or romaji'),
              onSubmitted: (_) {
                _focus.unfocus();
                if (_retryAt == null) _search();
              },
              trailingAction: _names.length > 1
                  ? NouveauIconButton(
                      onPressed: _otherTitle,
                      tooltip: context.tr('其他书名', 'Other titles'),
                      icon: const Icon(Icons.translate_rounded),
                    )
                  : null,
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                NouveauButton(
                  icon: const Icon(Icons.search_rounded),
                  label: Text(context.tr('搜索', 'Search')),
                  onPressed: canSearch ? () => _search() : null,
                ),
                Text(
                  context.tr(
                    '已过滤隐藏、锁定与限制级条目。',
                    'Hidden, locked, and NSFW entries are filtered out.',
                  ),
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: context.nouveau.scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            if (busy) ...[
              NouveauProgressBar(
                semanticsLabel: context.tr(
                  '正在查询 RanobeDB',
                  'Searching RanobeDB',
                ),
              ),
              const SizedBox(height: 16),
            ],
            if (_error != null) ...[
              NouveauNoticeBanner(
                message: _retryAt != null
                    ? _waitMessage(context, _retryAt!)
                    : _failureMessage(context, _error!),
                icon: Icons.error_outline_rounded,
                onTap: _retryAt == null ? () => _search(refresh: true) : null,
                actionLabel: _retryAt == null
                    ? context.tr('重试', 'Retry')
                    : null,
              ),
              const SizedBox(height: 16),
            ],
            if (items.isNotEmpty) ...[
              PrismSectionHeader(
                title: context.tr('文库系列', 'Light novel series'),
                badge: '${items.length}',
                icon: Icons.auto_stories_outlined,
              ),
              const SizedBox(height: 8),
              for (final series in items) ...[
                _SeriesCard(
                  series: series,
                  aniListMatch: series.matchesAniList(widget.title.aniListId),
                  malMatch: series.matchesMal(widget.title.malId),
                  onTap: () => _openSeries(series),
                ),
                const SizedBox(height: 12),
              ],
            ] else if (!busy && _error == null)
              NouveauCrestEmptyState(
                crestSize: 56,
                horizontalPadding: 8,
                bottomPadding: 16,
                title: searched
                    ? context.tr('未找到匹配的文库系列', 'No matching series')
                    : context.tr('搜索 RanobeDB', 'Search RanobeDB'),
                subtitle: context.tr(
                  '可切换日文原名、英文译名或罗马音查询分卷与发售日期。',
                  'Try the Japanese, English, or romaji title to check volumes and release dates.',
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _SeriesCard extends StatelessWidget {
  const _SeriesCard({
    required this.series,
    required this.aniListMatch,
    required this.malMatch,
    required this.onTap,
  });

  final RanobeSeriesSummary series;
  final bool aniListMatch;
  final bool malMatch;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final subColor = context.nouveau.scheme.onSurfaceVariant;
    final secondary = [
      if (series.title.isNotEmpty && series.title != series.displayTitle)
        series.title,
      if (series.romajiOrig.isNotEmpty &&
          series.romajiOrig != series.displayTitle &&
          series.romajiOrig != series.title)
        series.romajiOrig,
    ].join(' · ');
    final range = _dateRange(context, series.startDate, series.endDate);
    return NouveauCard(
      padding: const EdgeInsets.all(14),
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(series.displayTitle, style: text.titleMedium),
          if (secondary.isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(secondary, style: text.bodySmall?.copyWith(color: subColor)),
          ],
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              NouveauChip(
                size: NouveauControlSize.inline,
                label: Text(
                  context.tr(
                    '共 ${series.volumeCount} 卷',
                    '${series.volumeCount} vol.',
                  ),
                ),
              ),
              if (range.isNotEmpty)
                NouveauChip(
                  size: NouveauControlSize.inline,
                  label: Text(range),
                ),
              if (aniListMatch)
                NouveauChip(
                  size: NouveauControlSize.inline,
                  avatar: const Icon(Icons.verified_outlined, size: 14),
                  label: Text(context.tr('AniList 编号一致', 'AniList ID match')),
                ),
              if (malMatch)
                NouveauChip(
                  size: NouveauControlSize.inline,
                  avatar: const Icon(Icons.verified_outlined, size: 14),
                  label: Text(context.tr('MAL 编号一致', 'MAL ID match')),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerRight,
            child: NouveauButton(
              variant: NouveauButtonVariant.tonal,
              icon: const Icon(Icons.chevron_right_rounded),
              label: Text(context.tr('核对分卷', 'View volumes')),
              onPressed: onTap,
            ),
          ),
        ],
      ),
    );
  }
}

class _RanobeSeriesScreen extends StatefulWidget {
  const _RanobeSeriesScreen({
    required this.summary,
    required this.title,
    required this.client,
    required this.open,
  });

  final RanobeSeriesSummary summary;
  final ReadingTitle title;
  final RanobeDbClient client;
  final Future<bool> Function(BuildContext, String) open;

  @override
  State<_RanobeSeriesScreen> createState() => _RanobeSeriesScreenState();
}

class _RanobeSeriesScreenState extends State<_RanobeSeriesScreen>
    with _RanobeRetryWindow {
  RanobeSeriesDetails? _details;
  Future<RanobeSeriesDetails>? _request;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool refresh = false}) async {
    if (_request != null) return;
    final future = widget.client.details(widget.summary.id, refresh: refresh);
    setState(() {
      _request = future;
      _error = null;
    });
    try {
      final result = await future;
      if (!mounted) return;
      _details = result;
    } catch (error) {
      if (!mounted) return;
      _error = error;
      if (error == RanobeDbFailure.limited) _checkLimit(widget.client);
    } finally {
      if (mounted) setState(() => _request = null);
    }
    if (mounted && _error == null) {
      setState(() => _checkLimit(widget.client));
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final subColor = context.nouveau.scheme.onSurfaceVariant;
    final busy = _request != null;
    final details = _details;
    final displayTitle = details?.displayTitle ?? widget.summary.displayTitle;
    final range = _dateRange(
      context,
      details?.startDate ?? widget.summary.startDate,
      details?.endDate ?? widget.summary.endDate,
    );
    final aniListMatch =
        details?.matchesAniList(widget.title.aniListId) ??
        widget.summary.matchesAniList(widget.title.aniListId);
    final malMatch =
        details?.matchesMal(widget.title.malId) ??
        widget.summary.matchesMal(widget.title.malId);
    final bookwalkerUrl = details?.bookwalkerUrl;
    final books = details?.books ?? const <RanobeBookVolume>[];

    return NouveauPage.settings(
      appBar: NouveauAppBar(
        title: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(context.tr('文库分卷与发售', 'Volumes & releases')),
        ),
        actions: [
          NouveauIconButton(
            tooltip: context.tr('刷新详情', 'Refresh details'),
            icon: const Icon(Icons.refresh_rounded),
            onPressed: busy || _retryAt != null
                ? null
                : () => _load(refresh: true),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: ListView(
          primary: true,
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 28),
          children: [
            Text(displayTitle, style: text.titleLarge),
            const SizedBox(height: 6),
            if (range.isNotEmpty)
              Text(range, style: text.bodySmall?.copyWith(color: subColor)),
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                if (details != null && details.publicationStatus.isNotEmpty)
                  NouveauChip(
                    size: NouveauControlSize.inline,
                    label: Text(
                      _statusLabel(context, details.publicationStatus),
                    ),
                  ),
                NouveauChip(
                  size: NouveauControlSize.inline,
                  label: Text(
                    context.tr(
                      '共 ${details != null ? books.length : widget.summary.volumeCount} 卷',
                      '${details != null ? books.length : widget.summary.volumeCount} vol.',
                    ),
                  ),
                ),
                if (aniListMatch)
                  NouveauChip(
                    size: NouveauControlSize.inline,
                    avatar: const Icon(Icons.verified_outlined, size: 14),
                    label: Text(context.tr('AniList 编号一致', 'AniList ID match')),
                  ),
                if (malMatch)
                  NouveauChip(
                    size: NouveauControlSize.inline,
                    avatar: const Icon(Icons.verified_outlined, size: 14),
                    label: Text(context.tr('MAL 编号一致', 'MAL ID match')),
                  ),
              ],
            ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (bookwalkerUrl != null)
                  NouveauButton(
                    icon: const Icon(Icons.storefront_outlined),
                    label: const Text('BOOK☆\u200bWALKER'),
                    onPressed: () =>
                        widget.open(context, bookwalkerUrl.toString()),
                  ),
                NouveauButton(
                  variant: NouveauButtonVariant.outlined,
                  icon: const Icon(Icons.open_in_new_rounded),
                  label: const Text('RanobeDB'),
                  onPressed: () => widget.open(
                    context,
                    (details?.seriesUrl ?? widget.summary.seriesUrl).toString(),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            if (busy) ...[
              NouveauProgressBar(
                semanticsLabel: context.tr('正在加载分卷', 'Loading volumes'),
              ),
              const SizedBox(height: 16),
            ],
            if (_error != null) ...[
              NouveauNoticeBanner(
                message: _retryAt != null
                    ? _waitMessage(context, _retryAt!)
                    : _failureMessage(context, _error!),
                icon: Icons.error_outline_rounded,
                onTap: _retryAt == null ? () => _load(refresh: true) : null,
                actionLabel: _retryAt == null
                    ? context.tr('重试', 'Retry')
                    : null,
              ),
              const SizedBox(height: 16),
            ],
            if (details != null) ...[
              PrismSectionHeader(
                title: context.tr('分卷列表', 'Volumes'),
                badge: '${books.length}',
                icon: Icons.collections_bookmark_outlined,
              ),
              const SizedBox(height: 6),
              if (books.isEmpty)
                NouveauCrestEmptyState(
                  crestSize: 52,
                  horizontalPadding: 8,
                  bottomPadding: 16,
                  title: context.tr('暂无可显示分卷', 'No visible volumes'),
                  subtitle: context.tr(
                    '未列出分卷，或已过滤隐藏与限制级条目。',
                    'No volumes are listed, or hidden and NSFW entries were excluded.',
                  ),
                )
              else
                for (final book in books)
                  NouveauListTile(
                    title: Text(book.displayTitle),
                    subtitle: Text(
                      [
                        book.releaseDate ?? context.tr('发售日未知', 'Date unknown'),
                        if (book.lang.isNotEmpty) book.lang.toUpperCase(),
                        if (book.edition.isNotEmpty) book.edition,
                      ].join(' · '),
                    ),
                  ),
            ],
            const SizedBox(height: 12),
            Text(
              context.tr(
                '编号一致仅用于辅助核对版本，不会自动关联进度；书店链接仅根据正整数编号生成。',
                'ID matches help verify editions without syncing progress. Store links are constructed from validated positive IDs only.',
              ),
              style: text.bodySmall?.copyWith(color: subColor),
            ),
          ],
        ),
      ),
    );
  }
}

String _dateRange(BuildContext context, String? start, String? end) {
  if (start == null && end == null) return '';
  if (start != null && end != null) return '$start – $end';
  if (start != null) {
    return context.tr('$start 起', 'From $start');
  }
  return context.tr('至 $end', 'Until $end');
}

String _statusLabel(BuildContext context, String status) => switch (status) {
  'ongoing' => context.tr('连载中', 'Ongoing'),
  'completed' => context.tr('已完结', 'Completed'),
  'hiatus' => context.tr('休刊中', 'Hiatus'),
  'cancelled' || 'canceled' => context.tr('已中止', 'Cancelled'),
  'stalled' => context.tr('停滞', 'Stalled'),
  _ => status,
};

String _waitMessage(BuildContext context, DateTime until) {
  final time = DateFormat.Md(
    Localizations.localeOf(context).languageCode,
  ).add_Hms().format(until.toLocal().add(const Duration(microseconds: 999999)));
  return context.tr(
    'RanobeDB 请求较多，请在 $time 后重试。',
    'RanobeDB rate limit reached. Try again after $time.',
  );
}

String _failureMessage(BuildContext context, Object error) => switch (error) {
  RanobeDbFailure.limited => context.tr(
    '现在可以重试 RanobeDB 了。',
    'You can try RanobeDB again.',
  ),
  RanobeDbFailure.unavailable => context.tr(
    '该系列已隐藏、锁定或包含受限内容。',
    'This series is hidden, locked, or restricted.',
  ),
  RanobeDbFailure.invalidResponse => context.tr(
    '无法读取 RanobeDB 返回的数据。',
    'Could not read the response from RanobeDB.',
  ),
  _ => context.tr(
    '暂时连不上 RanobeDB，请检查网络。',
    'Could not reach RanobeDB. Check your connection.',
  ),
};
