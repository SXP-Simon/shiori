import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/core/share/shiori_share.dart';
import 'package:shiori/data/reading/lnovel_catalog.dart';
import 'package:shiori/data/reading/lnovel_client.dart';
import 'package:shiori/data/reading/lnovel_history.dart';
import 'package:shiori/data/reading/reading_title.dart';
import 'package:shiori/data/title_index.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/ui/reading/reading_title_picker.dart';

/// Reached only after the user selects the Simplified Chinese lnovel source.
class NovelSourceScreen extends StatefulWidget {
  const NovelSourceScreen({
    super.key,
    required this.title,
    this.client,
    this.titleIndex,
    this.history,
    this.open = ShioriShare.openWithFeedback,
  });

  final ReadingTitle title;
  final LNovelClient? client;
  final TitleIndex? titleIndex;
  final LNovelHistory? history;
  final Future<bool> Function(BuildContext, String) open;

  @override
  State<NovelSourceScreen> createState() => _NovelSourceScreenState();
}

// Wake the controls once. Another directory request may have extended
// the same limit while this screen was in the background.
mixin _RetryWindow<T extends StatefulWidget> on State<T> {
  DateTime? _retryAt;
  Timer? _wake;

  void _checkLimit(LNovelClient client) {
    final window = client.retryWindow;
    _retryAt = window?.until;
    if (window != null) {
      _wake = Timer(window.delay, () => setState(() => _checkLimit(client)));
    }
  }

  @override
  void dispose() {
    _wake?.cancel();
    super.dispose();
  }
}

class _NovelSourceScreenState extends State<NovelSourceScreen>
    with _RetryWindow {
  static final _directory = LNovelClient();

  LNovelClient get _client => widget.client ?? _directory;
  LNovelHistory get _history => widget.history ?? LNovelHistory.instance;
  late final _query = TextEditingController(text: widget.title.name);
  final _focus = FocusNode();
  // The index is lazy. Only a failed initial search should need it.
  late final _translations = switch (widget.titleIndex) {
    final index? => widget.title.relatedAnimeTranslations(index),
    null => null,
  };
  LNovelCatalog? _catalog;
  Future<LNovelCatalog>? _request;
  Object? _error;
  bool _edited = false;
  bool _opening = false;

  List<String> get _names =>
      {widget.title.name, ...widget.title.names}.toList();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _query.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _load({bool refresh = false}) async {
    if (_request != null) return;
    final request = _client.catalog(refresh: refresh);
    setState(() {
      _request = request;
      _error = null;
    });
    try {
      final catalog = await request;
      if (!mounted) return;
      // A slow initial download must not replace a query already being edited.
      if (!_edited && !_focus.hasFocus && _catalog == null) {
        _query.text = catalog.suggestedQuery(_names);
      }
      _catalog = catalog;
    } catch (error) {
      _error = error;
      if (mounted && error == LNovelFailure.limited) _checkLimit(_client);
    } finally {
      if (mounted) setState(() => _request = null);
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
    setState(() {
      _edited = true;
      _query.text = choice;
    });
  }

  Future<void> _clearHistory() async {
    _focus.unfocus();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        scrollable: true,
        insetPadding: const EdgeInsets.all(20),
        titleTextStyle: Theme.of(dialog).textTheme.titleMedium,
        title: Text(
          context.tr(
            '清空本机 lnovel 的所有“上次打开”记录？',
            'Clear all lnovel volume history on this device?',
          ),
        ),
        contentTextStyle: Theme.of(dialog).textTheme.bodySmall,
        content: Text(
          context.tr('收藏和阅读进度不变。', 'Bookmarks and progress stay unchanged.'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: Text(context.tr('取消', 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(context.tr('清空', 'Clear')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final cleared = await _history.clear();
    if (mounted) _clearFeedback(context, cleared, all: true);
  }

  Future<void> _showBook(LNovelBook book) async {
    if (_opening) return;
    _opening = true;
    _focus.unfocus();
    try {
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => _Volumes(
            book: book,
            client: _client,
            open: widget.open,
            history: _history,
          ),
        ),
      );
    } finally {
      _opening = false;
    }
  }

  Widget _missing(BuildContext context, LNovelCatalog? catalog) {
    final blank = _query.text.trim().isEmpty;
    final empty = NouveauCrestEmptyState(
      crestSize: 56,
      horizontalPadding: 8,
      bottomPadding: 16,
      title: blank
          ? context.tr('搜索轻小说', 'Find a light novel')
          : context.tr('未找到匹配的书目', 'No matching books'),
      subtitle: context.tr(
        '试试中文书名中的几个字，或输入作者名。此目录只收录部分作品。',
        'Try part of the Chinese title or the author’s name. Some books are missing from this catalog.',
      ),
    );
    if (blank || _edited || catalog == null) return empty;
    return FutureBuilder<List<String>?>(
      future: _translations,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const SizedBox.shrink();
        }
        final names = snapshot.data;
        final name = names == null ? null : catalog.uniqueTitleQuery(names);
        if (name == null) return empty;
        return _row(
          context,
          icon: Icons.search_rounded,
          title: name,
          subtitle: context.tr(
            '用关联动画译名搜索',
            'Search with the related anime’s Chinese title',
          ),
          onTap: () {
            _focus.unfocus();
            setState(() {
              _edited = true;
              _query.text = name;
            });
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final catalog = _catalog;
    final matches = catalog?.search(_query.text) ?? const <LNovelBook>[];
    final loading = _request != null;
    return _page(
      context,
      title: context.tr('轻小说 · lnovel', 'Light novels · lnovel'),
      action: IconButton(
        tooltip: context.tr('清空分卷记录', 'Clear volume history'),
        icon: const Icon(Icons.history_toggle_off_rounded),
        onPressed: _clearHistory,
      ),
      busy: loading,
      refresh: () => _load(refresh: true),
      retryAt: _retryAt,
      error: _error,
      header: [
        NouveauSearchBar(
          controller: _query,
          focusNode: _focus,
          hintText: context.tr('中文书名或作者', 'Chinese title or author'),
          onChanged: (_) => setState(() => _edited = true),
          onSubmitted: (_) => _focus.unfocus(),
          trailingAction: _names.length > 1 || _edited
              ? IconButton(
                  onPressed: _otherTitle,
                  tooltip: context.tr('其他书名', 'Other titles'),
                  icon: const Icon(Icons.translate_rounded),
                )
              : null,
        ),
        const SizedBox(height: 12),
        _hint(
          context,
          context.tr(
            '简体中文书目来自 lnovel。搜索词只在本机使用。',
            'Simplified Chinese catalog from lnovel. Searches stay on this device.',
          ),
        ),
      ],
      results: [
        if (matches.isNotEmpty)
          PrismSectionHeader(
            title: context.tr('匹配书目', 'Matching books'),
            badge: '${matches.length}',
            icon: Icons.menu_book_outlined,
          )
        else if (!loading && _error == null)
          _missing(context, catalog),
      ],
      count: matches.length,
      row: (index) {
        final book = matches[index];
        return _row(
          context,
          title: book.name,
          subtitle: _byline(context, book),
          onTap: () => _showBook(book),
        );
      },
    );
  }
}

class _Volumes extends StatefulWidget {
  const _Volumes({
    required this.book,
    required this.client,
    required this.open,
    required this.history,
  });

  final LNovelBook book;
  final LNovelClient client;
  final LNovelHistory history;
  final Future<bool> Function(BuildContext, String) open;

  @override
  State<_Volumes> createState() => _VolumesState();
}

class _VolumesState extends State<_Volumes> with _RetryWindow {
  Future<LNovelDetails>? _request;
  bool _reverse = false;
  int? _last;
  int? _start;

  Future<LNovelDetails> _load() async {
    final book = widget.book;
    try {
      final result = await widget.client.details(book);
      if (!mounted) return result;
      final volumes = result.volumes;
      _last = await widget.history.lastFor(book.id, volumes.map((v) => v.id));
      final index = volumes.indexWhere((v) => v.id == _last);
      // Anchor only when entering or refreshing. Following a new link or
      // forgetting it must not move the list under the reader's fingers.
      _start = index < 0
          ? null
          : (_reverse ? volumes.length - index - 1 : index);
      return result;
    } on LNovelFailure catch (error) {
      if (mounted && error == LNovelFailure.limited) _checkLimit(widget.client);
      if (mounted && error == LNovelFailure.unavailable) {
        await widget.history.clear(book: book.id);
      }
      rethrow;
    }
  }

  Future<void> _open(LNovelVolume volume) async {
    final outcome = await widget.history.remember(
      widget.book.id,
      volume.id,
      widget.open(context, volume.url.toString()),
    );
    if (!mounted || outcome == LNovelRecordResult.ignored) return;
    if (outcome == LNovelRecordResult.saved) {
      setState(() => _last = volume.id);
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            context.tr(
              '已打开链接，但未能保存记录。',
              'Link opened, but the volume could not be saved.',
            ),
          ),
        ),
      );
    }
  }

  Future<void> _forget() async {
    final cleared = await widget.history.clear(book: widget.book.id);
    if (!mounted) return;
    if (cleared) setState(() => _last = null);
    _clearFeedback(context, cleared, all: false);
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<LNovelDetails>(
    future: _request ??= _load(),
    builder: (context, snapshot) {
      final busy = snapshot.connectionState != ConnectionState.done;
      final result = busy ? null : snapshot.data;
      final book = result?.book ?? widget.book;
      final byline = _byline(context, book);
      final volumes = result?.volumes ?? const <LNovelVolume>[];
      return _page(
        context,
        title: result != null && _start != null
            ? book.name
            : context.tr('分卷目录', 'Book details'),
        busy: busy,
        startAt: result == null ? null : _start,
        refresh: () => setState(() => _request = null),
        retryAt: _retryAt,
        error: busy ? null : snapshot.error,
        header: [
          Text(book.name, style: Theme.of(context).textTheme.titleLarge),
          if (byline.isNotEmpty) ...[
            const SizedBox(height: 6),
            _hint(context, byline),
          ],
        ],
        results: [
          if (result != null) ...[
            PrismSectionHeader(
              title: context.tr('分卷', 'Volumes'),
              badge: '${volumes.length}',
              icon: Icons.collections_bookmark_outlined,
              trailing: TextButton.icon(
                icon: const Icon(Icons.open_in_new_rounded, size: 16),
                label: const Text('lnovel'),
                onPressed: () => widget.open(context, result.url.toString()),
              ),
            ),
            _hint(
              context,
              volumes.isEmpty
                  ? context.tr('此书暂时没有分卷。', 'No volumes listed yet.')
                  : context.tr(
                      '点选分卷将在浏览器中打开哔哩轻小说（linovelib.com）。仅在本机记住上次打开的卷。',
                      'Volumes open on BiliNovel (linovelib.com) in your browser. The last volume opened is saved on this device.',
                    ),
            ),
          ],
        ],
        reverse: _reverse,
        onReverse: volumes.length < 2
            ? null
            : () => setState(() {
                _reverse = !_reverse;
                _start = null;
              }),
        count: volumes.length,
        row: (index) {
          final volume = volumes[_reverse ? volumes.length - 1 - index : index];
          final prefix = '${book.name} ';
          final name = volume.name.startsWith(prefix)
              ? volume.name.substring(prefix.length).trim()
              : volume.name;
          final selected = volume.id == _last;
          final row = _row(
            context,
            title: RegExp(r'^\d{1,4}$').hasMatch(name)
                ? context.tr('第 $name 卷', 'Volume $name')
                : name,
            external: true,
            onTap: () => _open(volume),
          );
          if (!selected) return row;
          return DecoratedBox(
            decoration: BoxDecoration(
              color: context.nouveau.accentFill,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Column(
              children: [
                Row(
                  children: [
                    const SizedBox(width: 6),
                    Expanded(
                      child: _hint(
                        context,
                        context.tr(
                          '上次打开 · linovelib.com',
                          'Last opened · linovelib.com',
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: context.tr('清除此书的记录', 'Forget last volume'),
                      icon: const Icon(Icons.close_rounded, size: 20),
                      onPressed: _forget,
                    ),
                  ],
                ),
                row,
              ],
            ),
          );
        },
      );
    },
  );
}

void _clearFeedback(BuildContext context, bool ok, {required bool all}) {
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(
        !ok
            ? context.tr('未能清除分卷记录。', 'Could not clear volume history.')
            : all
            ? context.tr('已清空分卷记录。', 'Volume history cleared.')
            : context.tr('已清除此书的记录。', 'Last volume forgotten.'),
      ),
    ),
  );
}

String _byline(BuildContext context, LNovelBook book) => [
  ...book.authors,
  if (book.completed case final done?)
    done ? context.tr('完结', 'Completed') : context.tr('连载', 'Ongoing'),
  if (book.updatedAt case final date? when date.year >= 1 && date.year <= 9999)
    _updated(context, date),
].join(' · ');

String _updated(BuildContext context, DateTime date) {
  // Match lnovel's displayed calendar day, including the year.
  final day = date.toUtc().add(const Duration(hours: 8));
  final text = MaterialLocalizations.of(context).formatShortDate(day);
  return context.tr('更新于 $text', 'Updated $text');
}

Widget _hint(BuildContext context, String text) => Text(
  text,
  style: Theme.of(context).textTheme.bodySmall?.copyWith(
    color: context.nouveau.scheme.onSurfaceVariant,
    height: 1.45,
  ),
);

Widget _page(
  BuildContext context, {
  required String title,
  required bool busy,
  required Object? error,
  required VoidCallback refresh,
  required DateTime? retryAt,
  required List<Widget> header,
  required List<Widget> results,
  required int count,
  required Widget Function(int) row,
  Widget? action,
  int? startAt,
  bool reverse = false,
  VoidCallback? onReverse,
}) => Scaffold(
  appBar: AppBar(
    title: startAt == null
        ? FittedBox(fit: BoxFit.scaleDown, child: Text(title))
        : Tooltip(
            message: title,
            child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
    actions: [
      ?action,
      if (onReverse != null)
        IconButton(
          tooltip: reverse
              ? context.tr('恢复原顺序', 'Original order')
              : context.tr('倒序显示', 'Reverse order'),
          icon: Icon(
            reverse
                ? Icons.vertical_align_top_rounded
                : Icons.swap_vert_rounded,
          ),
          onPressed: onReverse,
        ),
      IconButton(
        tooltip: context.tr('刷新目录', 'Refresh catalog'),
        onPressed: busy || retryAt != null ? null : refresh,
        icon: const Icon(Icons.refresh_rounded),
      ),
      const SizedBox(width: 6),
    ],
  ),
  body: SafeArea(
    top: false,
    child: Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760),
        child: _directoryList(
          // Bring the result of reversing, or an error on refresh, into view.
          key: ValueKey((reverse, error != null)),
          initial: startAt == null ? null : startAt + 1,
          itemCount: count + 1,
          itemBuilder: (_, index) => index > 0
              ? row(index - 1)
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ...header,
                    const SizedBox(height: 18),
                    if (busy) ...[
                      LinearProgressIndicator(
                        semanticsLabel: context.tr('正在加载目录', 'Loading catalog'),
                      ),
                      const SizedBox(height: 16),
                    ],
                    if (error != null) ...[
                      NouveauNoticeBanner(
                        message: retryAt == null
                            ? _failure(context, error)
                            : _waitMessage(context, retryAt),
                        icon: Icons.error_outline_rounded,
                        onTap: retryAt == null ? refresh : null,
                        actionLabel: retryAt == null
                            ? context.tr('重试', 'Retry')
                            : null,
                      ),
                      const SizedBox(height: 16),
                    ],
                    ...results,
                  ],
                ),
        ),
      ),
    ),
  ),
);

// Split the lazy list at a stable volume ID. This needs no pixel estimates,
// even with mixed scripts, wrapped titles and large system type.
Widget _directoryList({
  required Key key,
  required int? initial,
  required int itemCount,
  required IndexedWidgetBuilder itemBuilder,
}) {
  if (initial == null) {
    return ListView.builder(
      key: key,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.fromLTRB(18, 12, 18, 28),
      itemCount: itemCount,
      itemBuilder: itemBuilder,
    );
  }
  const center = ValueKey('last-volume');
  return CustomScrollView(
    key: key,
    center: center,
    anchor: .22,
    semanticChildCount: itemCount,
    slivers: [
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(18, 12, 18, 0),
        sliver: SliverList(
          delegate: SliverChildBuilderDelegate(
            (context, i) => itemBuilder(context, initial - 1 - i),
            semanticIndexCallback: (_, i) => initial - 1 - i,
            childCount: initial,
          ),
        ),
      ),
      SliverPadding(
        key: center,
        padding: const EdgeInsets.fromLTRB(18, 0, 18, 28),
        sliver: SliverList.builder(
          itemCount: itemCount - initial,
          semanticIndexOffset: initial,
          itemBuilder: (context, i) => itemBuilder(context, initial + i),
        ),
      ),
    ],
  );
}

String _waitMessage(BuildContext context, DateTime until) {
  final time = DateFormat.Md(
    Localizations.localeOf(context).languageCode,
  ).add_Hms().format(until.toLocal().add(const Duration(microseconds: 999999)));
  return context.tr(
    'lnovel 请求较多，请在 $time 后重试。',
    'lnovel rate limit reached. Try again after $time.',
  );
}

String _failure(BuildContext context, Object error) => switch (error) {
  LNovelFailure.limited => context.tr(
    '现在可以重试 lnovel 了。',
    'You can try lnovel again.',
  ),
  LNovelFailure.unavailable => context.tr(
    '书目已下架或暂时不可用。',
    'This listing is unavailable or has been removed.',
  ),
  LNovelFailure.invalidResponse => context.tr(
    '无法读取 lnovel 返回的目录。',
    'Could not read the catalog from lnovel.',
  ),
  _ => context.tr(
    '暂时连不上 lnovel，请检查网络。',
    'Could not reach lnovel. Check your connection.',
  ),
};

/// Long light-novel names can differ only at the end. Let them wrap.
Widget _row(
  BuildContext context, {
  required String title,
  required VoidCallback onTap,
  String subtitle = '',
  IconData icon = Icons.auto_stories_outlined,
  bool external = false,
}) => PrismPress(
  onTap: onTap,
  selected: false,
  child: Padding(
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 14),
    child: Row(
      children: [
        if (!external) ...[
          PrismGlyphBadge(icon: icon),
          const SizedBox(width: 12),
        ],
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: Theme.of(context).textTheme.titleMedium),
              if (subtitle.isNotEmpty) ...[
                const SizedBox(height: 4),
                _hint(context, subtitle),
              ],
            ],
          ),
        ),
        const SizedBox(width: 10),
        Icon(
          external ? Icons.open_in_new_rounded : Icons.chevron_right_rounded,
          size: 20,
          color: context.nouveau.accentInk,
        ),
      ],
    ),
  ),
);
