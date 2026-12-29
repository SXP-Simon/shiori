import 'package:flutter/material.dart';
import 'package:shiori/core/share/shiori_share.dart';
import 'package:shiori/data/reading/mangaupdates_client.dart';
import 'package:shiori/data/reading/mangaupdates_history.dart';
import 'package:shiori/data/reading/reading_title.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/ui/reading/reading_title_picker.dart';
import 'package:shiori/ui/widgets/shiori_toast.dart';
import 'package:shiori_ui/shiori_ui.dart';

/// On-demand MangaUpdates lookup screen showing editions, serialization status,
/// latest chapter, and anime adaptation start/end chapters.
class MangaUpdatesScreen extends StatefulWidget {
  const MangaUpdatesScreen({
    super.key,
    required this.title,
    this.initialQuery,
    this.client,
    this.history,
  });

  final ReadingTitle title;
  final String? initialQuery;
  final MangaUpdatesClient? client;
  final MangaUpdatesHistory? history;

  @override
  State<MangaUpdatesScreen> createState() => _MangaUpdatesScreenState();
}

class _MangaUpdatesScreenState extends State<MangaUpdatesScreen> {
  late final MangaUpdatesClient _client;
  late final bool _ownsClient;
  late final MangaUpdatesHistory _history;
  late final String _bookKey;
  late final TextEditingController _queryController;
  final FocusNode _searchFocus = FocusNode();

  int _searchGen = 0;
  int _detailGen = 0;
  bool _searching = false;
  bool _hasSearched = false;
  MangaUpdatesError? _searchError;
  List<MangaUpdatesSearchResult> _results = const [];

  bool _loadingDetail = false;
  int? _attemptedSeriesId;
  MangaUpdatesError? _detailError;
  MangaUpdatesSeries? _selected;

  MangaUpdatesInspection? _saved;

  @override
  void initState() {
    super.initState();
    _ownsClient = widget.client == null;
    _client = widget.client ?? MangaUpdatesClient();
    _history = widget.history ?? MangaUpdatesHistory();
    _bookKey = MangaUpdatesHistory.bookKeyFor(widget.title);
    final seed = (widget.initialQuery?.trim().isNotEmpty == true)
        ? widget.initialQuery!.trim()
        : widget.title.name;
    _queryController = TextEditingController(text: seed);
    _loadSaved();
    _runSearch(seed);
  }

  @override
  void dispose() {
    _searchGen++;
    _detailGen++;
    _queryController.dispose();
    _searchFocus.dispose();
    if (_ownsClient) _client.close();
    super.dispose();
  }

  Future<void> _loadSaved() async {
    try {
      final saved = await _history.lookup(_bookKey);
      if (!mounted) return;
      setState(() => _saved = saved);
    } catch (_) {
      // Corrupted or unavailable preferences never block lookup.
    }
  }

  Future<void> _runSearch(String raw) async {
    final query = raw.trim();
    final gen = ++_searchGen;
    _detailGen++;
    if (query.isEmpty) {
      setState(() {
        _searching = false;
        _hasSearched = false;
        _searchError = null;
        _results = const [];
        _selected = null;
        _detailError = null;
        _loadingDetail = false;
        _attemptedSeriesId = null;
      });
      return;
    }

    setState(() {
      _searching = true;
      _hasSearched = true;
      _searchError = null;
      _selected = null;
      _detailError = null;
      _loadingDetail = false;
      _attemptedSeriesId = null;
    });

    try {
      final items = await _client.searchSeries(query);
      if (!mounted || gen != _searchGen) return;
      setState(() {
        _searching = false;
        _results = items;
      });
    } on MangaUpdatesError catch (error) {
      if (!mounted || gen != _searchGen) return;
      setState(() {
        _searching = false;
        _searchError = error;
        _results = const [];
      });
    }
  }

  Future<void> _openSeries(int seriesId) async {
    final gen = ++_detailGen;
    setState(() {
      _loadingDetail = true;
      _attemptedSeriesId = seriesId;
      _detailError = null;
      _selected = null;
    });

    try {
      final series = await _client.fetchSeries(seriesId);
      if (!mounted || gen != _detailGen) return;
      setState(() {
        _loadingDetail = false;
        _selected = series;
      });
      try {
        await _history.record(_bookKey, series);
        final saved = await _history.lookup(_bookKey);
        if (!mounted || gen != _detailGen) return;
        setState(() => _saved = saved);
      } catch (_) {
        // Persistence errors do not hide loaded series metadata.
      }
    } on MangaUpdatesError catch (error) {
      if (!mounted || gen != _detailGen) return;
      setState(() {
        _loadingDetail = false;
        _detailError = error;
      });
    }
  }

  void _backToResults() {
    _detailGen++;
    setState(() {
      _selected = null;
      _detailError = null;
      _loadingDetail = false;
      _attemptedSeriesId = null;
    });
  }

  Future<void> _switchAlias() async {
    final current = _queryController.text.trim();
    final selected = widget.title.names.contains(current)
        ? current
        : widget.title.name;
    final choice = await showReadingTitlePicker(
      context,
      names: widget.title.names,
      selected: selected,
    );
    if (!mounted || choice == null) return;
    _queryController.text = choice;
    _queryController.selection = TextSelection.collapsed(offset: choice.length);
    await _runSearch(choice);
  }

  Future<void> _clearSaved() async {
    final confirmed = await showNouveauConfirmation(
      context: context,
      title: context.tr('清除本地核对记录？', 'Clear saved lookup?'),
      message: context.tr(
        '将移除本书上次查看的 MangaUpdates 条目记录，不影响外部账号或书架进度。',
        'Removes the last inspected MangaUpdates series saved for this title. External accounts and progress are unaffected.',
      ),
      confirmLabel: context.tr('清除', 'Clear'),
      destructive: true,
      icon: Icons.delete_outline_rounded,
    );
    if (!confirmed || !mounted) return;
    await reportAction(
      context,
      () async {
        await _history.remove(_bookKey);
        if (!mounted) return;
        setState(() => _saved = null);
      },
      success: context.tr('已清除本地记录', 'Saved lookup cleared'),
      failure: context.tr('清除失败，请重试', 'Could not clear saved lookup'),
      icon: Icons.check_rounded,
    );
  }

  @override
  Widget build(BuildContext context) {
    final inDetail =
        _selected != null || _loadingDetail || _detailError != null;
    final bottomInset = MediaQuery.paddingOf(context).bottom + 24;
    final width = MediaQuery.sizeOf(context).width;
    final horizontal = width < 380 ? 14.0 : 18.0;

    return PopScope(
      canPop: !inDetail,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && inDetail) _backToResults();
      },
      child: NouveauPage(
        appBar: NouveauAppBar(
          solid: true,
          title: const Text('MangaUpdates'),
          actions: [
            if (_saved != null)
              NouveauIconButton(
                tooltip: context.tr('清除本地记录', 'Clear saved lookup'),
                icon: const Icon(Icons.history_toggle_off_rounded),
                onPressed: _clearSaved,
              ),
          ],
        ),
        body: CustomScrollView(
          slivers: [
            SliverPadding(
              padding: EdgeInsets.fromLTRB(horizontal, 10, horizontal, 0),
              sliver: SliverList.list(
                children: [
                  NouveauSearchBar(
                    controller: _queryController,
                    focusNode: _searchFocus,
                    hintText: context.tr(
                      '输入书名或罗马音检索',
                      'Search by title or romanized name',
                    ),
                    clearTooltip: context.tr('清空', 'Clear'),
                    onClear: () => _queryController.clear(),
                    onSubmitted: _runSearch,
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      NouveauButton(
                        variant: NouveauButtonVariant.tonal,
                        size: NouveauControlSize.compact,
                        icon: const Icon(Icons.search_rounded),
                        loading: _searching,
                        loadingLabel: context.tr('正在检索', 'Searching'),
                        label: Text(context.tr('搜索', 'Search')),
                        onPressed: _searching
                            ? null
                            : () => _runSearch(_queryController.text),
                      ),
                      if (widget.title.names.length > 1)
                        NouveauChip.action(
                          avatar: const Icon(Icons.translate_rounded, size: 16),
                          label: Text(context.tr('切换别名', 'Aliases')),
                          size: NouveauControlSize.compact,
                          onPressed: _switchAlias,
                        ),
                    ],
                  ),
                  if (_searchError case final error? when !inDetail) ...[
                    const SizedBox(height: 10),
                    NouveauNoticeBanner(
                      icon: error.kind == MangaUpdatesErrorKind.rateLimited
                          ? Icons.schedule_rounded
                          : Icons.error_outline_rounded,
                      iconColor: Theme.of(context).colorScheme.error,
                      title: error.kind == MangaUpdatesErrorKind.rateLimited
                          ? context.tr('请求过于频繁', 'Rate limited')
                          : context.tr('检索失败', 'Lookup failed'),
                      message: error.localized(context.isChinese),
                      actionLabel:
                          error.kind == MangaUpdatesErrorKind.invalidQuery
                          ? null
                          : context.tr('重试', 'Retry'),
                      onTap: error.kind == MangaUpdatesErrorKind.invalidQuery
                          ? null
                          : () => _runSearch(_queryController.text),
                    ),
                  ],
                  if (_saved case final saved? when !inDetail) ...[
                    const SizedBox(height: 10),
                    NouveauNoticeBanner(
                      icon: Icons.history_rounded,
                      title: context.tr('上次核对', 'Last inspected'),
                      message: [
                        saved.title,
                        if (saved.type.isNotEmpty) saved.type,
                        if (saved.year.isNotEmpty) saved.year,
                      ].join(' · '),
                      actionLabel: context.tr('查看', 'Open'),
                      onTap: () => _openSeries(saved.seriesId),
                    ),
                  ],
                  if (widget.title.animeHint &&
                      !inDetail &&
                      _searchError == null) ...[
                    const SizedBox(height: 10),
                    NouveauNoticeBanner(
                      icon: Icons.info_outline_rounded,
                      message: context.tr(
                        '公开目录仅作参考：请核对版本与语言后查看动画改编起止卷话。',
                        'Public catalog hint only: confirm the edition before reading the anime chapter range.',
                      ),
                    ),
                  ],
                  if (_searching || _loadingDetail) ...[
                    const SizedBox(height: 12),
                    NouveauProgressBar(
                      semanticsLabel: context.tr(
                        '正在读取 MangaUpdates 数据',
                        'Loading MangaUpdates data',
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (inDetail)
              ..._detailSlivers(context, horizontal, bottomInset)
            else
              ..._resultSlivers(context, horizontal, bottomInset),
          ],
        ),
      ),
    );
  }

  List<Widget> _resultSlivers(
    BuildContext context,
    double horizontal,
    double bottomInset,
  ) {
    if (_searchError != null) {
      return [
        SliverFillRemaining(
          hasScrollBody: false,
          child: NouveauCrestEmptyState(
            title: context.tr('暂时没有加载候选条目', 'No candidates loaded'),
            subtitle: context.tr(
              '可调整关键词、切换别名，或稍后再试。',
              'Adjust the query, pick another title alias, or retry shortly.',
            ),
            bottomPadding: bottomInset,
          ),
        ),
      ];
    }

    if (_searching && _results.isEmpty) {
      return [
        SliverFillRemaining(
          hasScrollBody: false,
          child: NouveauCrestEmptyState(
            title: context.tr('正在检索 MangaUpdates…', 'Searching MangaUpdates…'),
            subtitle: context.tr(
              '仅发送当前书名关键词。',
              'Sending only the title query.',
            ),
            bottomPadding: bottomInset,
          ),
        ),
      ];
    }

    if (_results.isEmpty) {
      return [
        SliverFillRemaining(
          hasScrollBody: false,
          child: NouveauCrestEmptyState(
            title: _hasSearched
                ? context.tr('未找到公开匹配条目', 'No matching public series')
                : context.tr('输入书名后开始检索', 'Enter a title to search'),
            subtitle: _hasSearched
                ? context.tr(
                    '已自动过滤成人向标签，可尝试日文原名或罗马音别名。',
                    'Adult-tagged entries are filtered out. Try the original or romanized title.',
                  )
                : context.tr(
                    '可查看连载状态、最新话数及动画对应起止卷话。',
                    'Check serialization status, latest chapter, and anime start/end range.',
                  ),
            actionLabel: widget.title.names.length > 1
                ? context.tr('切换别名', 'Switch alias')
                : null,
            actionIcon: widget.title.names.length > 1
                ? Icons.translate_rounded
                : null,
            onAction: widget.title.names.length > 1 ? _switchAlias : null,
            bottomPadding: bottomInset,
          ),
        ),
      ];
    }

    return [
      SliverPadding(
        padding: EdgeInsets.fromLTRB(horizontal, 16, horizontal, bottomInset),
        sliver: SliverList.list(
          children: [
            PrismSectionHeader(
              title: context.tr('候选条目', 'Matching series'),
              icon: Icons.menu_book_rounded,
              badge: '${_results.length}',
            ),
            const SizedBox(height: 8),
            PrismGroupedCard(
              children: [
                for (final item in _results)
                  PrismListRow(
                    titleMaxLines: null,
                    subtitleMaxLines: null,
                    leading: PrismGlyphBadge(
                      icon: _saved?.seriesId == item.seriesId
                          ? Icons.bookmark_added_rounded
                          : Icons.auto_stories_outlined,
                    ),
                    title: item.title,
                    subtitle: _candidateSubtitle(item, context),
                    trailing: const Icon(Icons.chevron_right_rounded, size: 18),
                    onTap: () => _openSeries(item.seriesId),
                  ),
              ],
            ),
          ],
        ),
      ),
    ];
  }

  List<Widget> _detailSlivers(
    BuildContext context,
    double horizontal,
    double bottomInset,
  ) {
    final isZh = context.isChinese;
    final backButton = Align(
      alignment: AlignmentDirectional.centerStart,
      child: NouveauButton(
        variant: NouveauButtonVariant.text,
        size: NouveauControlSize.compact,
        icon: const Icon(Icons.arrow_back_rounded),
        label: Text(context.tr('返回候选列表', 'Back to results')),
        onPressed: _backToResults,
      ),
    );

    if (_detailError case final error?) {
      final retryId = _attemptedSeriesId;
      return [
        SliverPadding(
          padding: EdgeInsets.fromLTRB(horizontal, 10, horizontal, 0),
          sliver: SliverList.list(
            children: [
              backButton,
              const SizedBox(height: 8),
              NouveauNoticeBanner(
                icon: error.kind == MangaUpdatesErrorKind.restricted
                    ? Icons.shield_outlined
                    : Icons.error_outline_rounded,
                iconColor: Theme.of(context).colorScheme.error,
                title: error.kind == MangaUpdatesErrorKind.restricted
                    ? context.tr('内容已过滤', 'Filtered by safety policy')
                    : context.tr('详情读取失败', 'Could not load series'),
                message: error.localized(isZh),
                actionLabel:
                    error.kind != MangaUpdatesErrorKind.restricted &&
                        retryId != null
                    ? context.tr('重试', 'Retry')
                    : null,
                onTap:
                    error.kind != MangaUpdatesErrorKind.restricted &&
                        retryId != null
                    ? () => _openSeries(retryId)
                    : null,
              ),
            ],
          ),
        ),
        SliverFillRemaining(
          hasScrollBody: false,
          child: NouveauCrestEmptyState(
            title: context.tr('暂无可显示的详情', 'Series details unavailable'),
            subtitle: context.tr(
              '可返回列表选择其他候选条目。',
              'Return to the list to inspect another entry.',
            ),
            actionLabel: context.tr('返回列表', 'Back'),
            onAction: _backToResults,
            bottomPadding: bottomInset,
          ),
        ),
      ];
    }

    final series = _selected;
    if (series == null) {
      return [
        SliverPadding(
          padding: EdgeInsets.fromLTRB(horizontal, 10, horizontal, 0),
          sliver: SliverToBoxAdapter(child: backButton),
        ),
        SliverFillRemaining(
          hasScrollBody: false,
          child: NouveauCrestEmptyState(
            title: context.tr('正在读取条目详情…', 'Loading series details…'),
            subtitle: context.tr(
              '获取连载状态与动画对应卷话。',
              'Fetching status and anime adaptation range.',
            ),
            bottomPadding: bottomInset,
          ),
        ),
      ];
    }

    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final facts = <({String label, String value})>[
      if (series.type.isNotEmpty)
        (label: context.tr('类型', 'Type'), value: series.type),
      if (series.year.isNotEmpty)
        (label: context.tr('年份', 'Year'), value: series.year),
      if (series.latestChapter.isNotEmpty)
        (
          label: context.tr('最新话', 'Latest chapter'),
          value: series.latestChapter,
        ),
    ];

    return [
      SliverPadding(
        padding: EdgeInsets.fromLTRB(horizontal, 8, horizontal, bottomInset),
        sliver: SliverList.list(
          children: [
            backButton,
            const SizedBox(height: 6),
            NouveauSelectableText(series.title, role: NouveauTextRole.title),
            const SizedBox(height: 12),
            NouveauContentPanel(
              highlighted: true,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.live_tv_rounded,
                        size: 18,
                        color: scheme.primary,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          context.tr('动画改编起止卷话', 'Anime adaptation range'),
                          style: textTheme.titleSmall?.copyWith(
                            color: scheme.primary,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  if (series.anime.isEmpty)
                    Text(
                      context.tr(
                        'MangaUpdates 暂无动画起止卷话记录。',
                        'No anime start or end chapters are recorded on MangaUpdates yet.',
                      ),
                      style: textTheme.bodyMedium?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    )
                  else ...[
                    _RangeLine(
                      label: context.tr('动画起点', 'Anime start'),
                      value: series.anime.start.isEmpty
                          ? context.tr('未记录', 'Not listed')
                          : series.anime.start,
                    ),
                    const SizedBox(height: 8),
                    const NouveauDivider(subtle: true),
                    const SizedBox(height: 8),
                    _RangeLine(
                      label: context.tr('动画终点', 'Anime end'),
                      value: series.anime.end.isEmpty
                          ? context.tr('未记录', 'Not listed')
                          : series.anime.end,
                    ),
                  ],
                ],
              ),
            ),
            if (series.status.isNotEmpty) ...[
              const SizedBox(height: 12),
              NouveauContentPanel(
                child: _RangeLine(
                  label: context.tr('原作连载状态', 'Serialization status'),
                  value: series.status,
                ),
              ),
            ],
            if (facts.isNotEmpty) ...[
              const SizedBox(height: 12),
              NouveauFactHighlights(facts: facts),
            ],
            if (series.url.isNotEmpty) ...[
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  NouveauButton(
                    icon: const Icon(Icons.open_in_new_rounded),
                    label: Text(
                      context.tr('在 MangaUpdates 查看', 'View on MangaUpdates'),
                    ),
                    onPressed: () =>
                        ShioriShare.openWithFeedback(context, series.url),
                  ),
                ],
              ),
            ],
            if (series.description.isNotEmpty) ...[
              const SizedBox(height: 16),
              PrismSectionHeader(
                title: context.tr('简介', 'Synopsis'),
                icon: Icons.subject_rounded,
              ),
              const SizedBox(height: 6),
              NouveauExpandableText(
                text: series.description,
                collapsedMaxLines: 5,
              ),
            ],
            if (series.genres.isNotEmpty) ...[
              const SizedBox(height: 16),
              PrismSectionHeader(
                title: context.tr('标签', 'Genres'),
                icon: Icons.label_outline_rounded,
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final genre in series.genres)
                    NouveauChip(
                      size: NouveauControlSize.compact,
                      label: Text(genre),
                    ),
                ],
              ),
            ],
            if (series.associatedTitles.isNotEmpty) ...[
              const SizedBox(height: 16),
              PrismSectionHeader(
                title: context.tr('别名', 'Associated titles'),
                icon: Icons.translate_rounded,
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final alt in series.associatedTitles)
                    NouveauChip(
                      size: NouveauControlSize.compact,
                      label: Text(alt),
                    ),
                ],
              ),
            ],
            if (series.publishers.isNotEmpty) ...[
              const SizedBox(height: 16),
              PrismSectionHeader(
                title: context.tr('出版社', 'Publishers'),
                icon: Icons.apartment_rounded,
              ),
              const SizedBox(height: 8),
              PrismGroupedCard(
                children: [
                  for (final pub in series.publishers)
                    PrismListRow(
                      titleMaxLines: null,
                      subtitleMaxLines: null,
                      title: pub.name,
                      subtitle: pub.type.isEmpty ? null : pub.type,
                      trailing: pub.url.isEmpty
                          ? null
                          : const Icon(Icons.open_in_new_rounded, size: 18),
                      onTap: pub.url.isEmpty
                          ? null
                          : () =>
                                ShioriShare.openWithFeedback(context, pub.url),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    ];
  }

  String _candidateSubtitle(
    MangaUpdatesSearchResult item,
    BuildContext context,
  ) {
    final parts = <String>[
      if (item.type.isNotEmpty) item.type,
      if (item.year.isNotEmpty) item.year,
      if (_saved?.seriesId == item.seriesId) context.tr('上次查看', 'Last viewed'),
    ];
    final head = parts.join(' · ');
    final tags = item.genres.take(3).join(' / ');
    if (head.isEmpty) return tags;
    if (tags.isEmpty) return head;
    return '$head\n$tags';
  }
}

class _RangeLine extends StatelessWidget {
  const _RangeLine({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: theme.textTheme.labelMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 3),
        NouveauSelectableText(value, role: NouveauTextRole.body),
      ],
    );
  }
}
