import 'package:flutter/material.dart';
import 'package:shiori/data/reading/komga.dart';
import 'package:shiori/data/reading/reading_title.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/ui/reading/directory_body.dart';
import 'package:shiori/ui/reading/local_reader.dart';
import 'package:shiori/ui/reading/reading_title_picker.dart';
import 'package:shiori_ui/shiori_ui.dart';

/// All server state belongs to this route. Searching, selecting a series and
/// obtaining the file are separate actions, even with a prefilled title.
class KomgaLibraryPage extends StatefulWidget {
  const KomgaLibraryPage({
    super.key,
    this.title,
    this.createClient = KomgaClient.new,
  });

  final ReadingTitle? title;
  final KomgaClient Function({required String address, required String apiKey})
  createClient;

  @override
  State<KomgaLibraryPage> createState() => _KomgaLibraryPageState();
}

class _KomgaLibraryPageState extends State<KomgaLibraryPage> {
  final _address = TextEditingController();
  final _key = TextEditingController();
  final _text = TextEditingController();
  KomgaClient? _connecting, _session;
  KomgaFailure? _error;
  KomgaSearch _scope = KomgaSearch.series;
  String? _query;
  int _search = 0;

  @override
  void dispose() {
    _connecting?.close();
    _session?.close();
    _address.dispose();
    _key.dispose();
    _text.dispose();
    super.dispose();
  }

  Future<void> _connect() async {
    if (_connecting != null || _session != null) return;
    FocusScope.of(context).focusedChild?.unfocus();
    final KomgaClient candidate;
    try {
      candidate = widget.createClient(
        address: _address.text,
        apiKey: _key.text,
      );
    } on KomgaFailure catch (error) {
      setState(() => _error = error);
      return;
    }
    _key.clear();
    setState(() {
      _connecting = candidate;
      _error = null;
    });
    try {
      await candidate.verify();
      if (!mounted || _connecting != candidate) return;
      _address.clear();
      _text.text = widget.title?.name ?? '';
      setState(() {
        _connecting = null;
        _session = candidate;
      });
    } on KomgaFailure catch (error) {
      candidate.close();
      if (!mounted || _connecting != candidate) return;
      setState(() {
        _connecting = null;
        _error = error;
      });
    }
  }

  void _disconnect([KomgaFailure? error]) {
    FocusScope.of(context).focusedChild?.unfocus();
    _connecting?.close();
    _session?.close();
    _text.clear();
    setState(() {
      _session = _connecting = null;
      _error = error;
      _query = null;
      _scope = KomgaSearch.series;
    });
  }

  void _edit([KomgaSearch? scope]) {
    if (_query == null && _error == null && scope == null) return;
    _session?.cancel();
    setState(() {
      if (scope != null) _scope = scope;
      _query = null;
      _error = null;
    });
  }

  Future<void> _aliases() async {
    final selected = await showReadingTitlePicker(
      context,
      names: widget.title!.names,
      selected: _text.text,
    );
    if (!mounted || selected == null) return;
    _text.text = selected;
    _edit();
  }

  void _submit() {
    FocusScope.of(context).focusedChild?.unfocus();
    final text = _text.text.trim();
    _session?.cancel();
    setState(() {
      _search++;
      _query = ReadingTitle.validQuery(text) ? text : null;
      _error = _query == null ? KomgaFailure.query : null;
    });
  }

  Widget _credential({required bool secret}) => TextField(
    controller: secret ? _key : _address,
    enabled: _connecting == null,
    obscureText: secret,
    enableIMEPersonalizedLearning: false,
    enableSuggestions: false,
    autocorrect: false,
    keyboardType: secret ? TextInputType.visiblePassword : TextInputType.url,
    textInputAction: secret ? TextInputAction.done : TextInputAction.next,
    onSubmitted: secret ? (_) => _connect() : null,
    decoration: InputDecoration(
      prefixIcon: Icon(secret ? Icons.key_outlined : Icons.https_outlined),
      labelText: secret
          ? context.tr('API 密钥', 'API key')
          : context.tr('服务器地址', 'Server URL'),
      hintText: secret ? null : 'https://books.example/komga',
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(18)),
    ),
  );

  List<Widget> _login() => [
    PrismSectionHeader(
      title: context.tr('连接私人书库', 'Connect your library'),
      icon: Icons.dns_outlined,
    ),
    const SizedBox(height: 8),
    Text(
      context.tr(
        '只连接可信的 HTTPS 服务。请在 Komga 账号设置中创建密钥，账号需有下载权限。',
        'Use a trusted HTTPS server and an account with download access. Create your API key in Komga account settings.',
      ),
    ),
    const SizedBox(height: 20),
    _credential(secret: false),
    const SizedBox(height: 14),
    _credential(secret: true),
    const SizedBox(height: 16),
    if (_connecting != null) ...[
      LinearProgressIndicator(
        semanticsLabel: context.tr('检查权限', 'Checking access'),
      ),
      TextButton(
        onPressed: _disconnect,
        child: Text(context.tr('取消', 'Cancel')),
      ),
    ] else
      NouveauVineButton(
        label: context.tr('连接', 'Connect'),
        icon: Icons.link_rounded,
        onPressed: _connect,
      ),
    const SizedBox(height: 16),
    if (_error case final error?)
      _warning(context, error)
    else
      NouveauNoticeBanner(
        icon: Icons.lock_outline_rounded,
        message: context.tr(
          '连接时只核对账号权限。退出书库后，Shiori 不保留服务地址和密钥。',
          'Connecting only checks access. Shiori forgets the address and key when you leave the library.',
        ),
      ),
  ];

  List<Widget> _find(KomgaClient session) => [
    PrismSectionHeader(
      title: session.host,
      icon: Icons.lock_outline,
      trailing: (widget.title?.names.length ?? 0) > 1
          ? Wrap(
              children: [
                NouveauTheaterRoutePill(
                  label: context.tr('切换书名', 'Other titles'),
                  icon: Icons.translate_rounded,
                  onTap: _aliases,
                ),
              ],
            )
          : null,
    ),
    const SizedBox(height: 14),
    NouveauSearchBar(
      controller: _text,
      hintText: context.tr('输入书名', 'Enter a title'),
      onSubmitted: (_) => _submit(),
      onChanged: (_) => _edit(),
      leadingAction: const SizedBox(width: 4),
      trailingAction: IconButton.filled(
        tooltip: context.tr('搜索', 'Search'),
        icon: const Icon(Icons.search_rounded),
        onPressed: _submit,
      ),
    ),
    const SizedBox(height: 12),
    Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final scope in KomgaSearch.values)
          Semantics(
            selected: _scope == scope,
            child: NouveauTheaterRoutePill(
              label: scope == KomgaSearch.series
                  ? context.tr('系列', 'Series')
                  : context.tr('单册', 'Books'),
              highlighted: _scope == scope,
              onTap: () {
                if (scope != _scope) _edit(scope);
              },
            ),
          ),
      ],
    ),
    const SizedBox(height: 16),
    if (_error case final error?)
      _warning(context, error)
    else if (_query == null)
      NouveauNoticeBanner(
        message: context.tr(
          '点击搜索后才会把书名发给此书库。可以按系列查找，也可以试试单册标题。',
          'Search sends the title to this library. Look up a series or switch to individual book titles.',
        ),
      ),
  ];

  @override
  Widget build(BuildContext context) {
    final session = _session;
    return _Page(
      disconnect: session == null ? null : _disconnect,
      header: session == null ? _login() : _find(session),
      results: session == null || _query == null
          ? null
          : _Catalog(
              key: ValueKey(_search),
              session: session,
              query: _query,
              scope: _scope,
              onExpired: _disconnect,
            ),
    );
  }
}

class _Page extends StatelessWidget {
  const _Page({required this.header, this.results, this.disconnect});

  final List<Widget> header;
  final Widget? results;
  final VoidCallback? disconnect;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Komga'),
      scrolledUnderElevation: 0,
      actions: [
        if (disconnect != null)
          IconButton(
            tooltip: context.tr('断开连接', 'Disconnect'),
            icon: const Icon(Icons.link_off_rounded),
            onPressed: disconnect,
          ),
      ],
    ),
    body: directoryBody(
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: CustomScrollView(
              primary: true,
              key: ValueKey(disconnect != null),
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              slivers: [
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: header,
                    ),
                  ),
                ),
                ?results,
                const SliverToBoxAdapter(child: SizedBox(height: 24)),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

class _Catalog extends StatefulWidget {
  const _Catalog({
    super.key,
    required this.session,
    required this.onExpired,
    this.scope = KomgaSearch.books,
    this.query,
    this.series,
  }) : assert((series == null) != (query == null));

  final KomgaClient session;
  final ValueChanged<KomgaFailure> onExpired;
  final KomgaSearch scope;
  final String? query;
  final KomgaSeries? series;

  @override
  State<_Catalog> createState() => _CatalogState();
}

class _CatalogState extends State<_Catalog> {
  final _items = <KomgaEntry>[];
  final _seen = <String>{};
  bool _loading = false;
  int? _next = 0;
  KomgaFailure? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final page = _next;
    if (page == null || _loading) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final series = widget.series;
      final result = series == null
          ? await widget.session.search(
              widget.query!,
              scope: widget.scope,
              page: page,
            )
          : await widget.session.volumes(series, page: page);
      if (!mounted) return;
      _items.addAll(result.items.where((entry) => _seen.add(entry.id)));
      _next = result.nextPage;
    } on KomgaFailure catch (error) {
      if (!mounted || error == KomgaFailure.cancelled) return;
      if (_expired(error) && ModalRoute.of(context)?.isCurrent == true) {
        widget.onExpired(error);
        return;
      }
      _error = error;
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _select(KomgaEntry entry) async {
    if (ModalRoute.of(context)?.isCurrent != true) return;
    final session = widget.session;
    // Already visible rows stay usable during a slow request for more.
    if (_loading) session.cancel();
    final result = await switch (entry) {
      KomgaSeries() => Navigator.of(context).push<KomgaFailure>(
        MaterialPageRoute(
          builder: (route) => PopScope<KomgaFailure>(
            onPopInvokedWithResult: (popped, _) {
              if (popped) session.cancel();
            },
            child: _Page(
              header: [
                Text(entry.title, style: Theme.of(route).textTheme.titleLarge),
                const SizedBox(height: 8),
                Text(
                  route.tr(
                    '选中单册后再确认下载。CBZ 上限 32 MiB，文字 EPUB 上限 16 MiB。',
                    'Choose a book to review before downloading. CBZ up to 32 MiB and text EPUB up to 16 MiB.',
                  ),
                ),
              ],
              results: _Catalog(
                session: session,
                series: entry,
                onExpired: (error) => Navigator.pop(route, error),
              ),
            ),
          ),
        ),
      ),
      KomgaBook() => showNouveauGlassBottomSheet<Object>(
        context: context,
        title: context.tr('确认下载', 'Download?'),
        titleIcon: Icons.download_outlined,
        child: _Download(session: session, book: entry),
      ),
    };
    if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
    if (result is KomgaFailure) {
      widget.onExpired(result);
    } else if (result is Widget) {
      await Navigator.of(
        context,
      ).push<void>(MaterialPageRoute(builder: (_) => result));
    }
  }

  Widget _row(KomgaEntry entry) {
    final theme = Theme.of(context);
    final book = entry is KomgaBook ? entry : null;
    final blocked = book?.blocked;
    final subtitle = switch (entry) {
      KomgaSeries(:final count) => context.tr(
        '$count 册',
        count == 1 ? '1 book' : '$count books',
      ),
      KomgaBook() => _description(
        context,
        entry,
        showSeries: widget.series == null,
      ),
    };
    return PrismPress(
      onTap: blocked == null ? () => _select(entry) : null,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 4),
        child: Row(
          children: [
            PrismGlyphBadge(
              icon: book == null
                  ? Icons.library_books_outlined
                  : Icons.menu_book_outlined,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(entry.title, style: theme.textTheme.bodyLarge),
                  const SizedBox(height: 4),
                  Text(subtitle, style: theme.textTheme.bodySmall),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Icon(
              blocked == null
                  ? Icons.chevron_right_rounded
                  : Icons.block_rounded,
              size: 20,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ],
        ),
      ),
    );
  }

  Widget _footer() {
    if (_loading) {
      return LinearProgressIndicator(
        semanticsLabel: context.tr('加载中', 'Loading'),
      );
    }
    if (_error case final error?) {
      return _warning(
        context,
        error,
        retry: error == KomgaFailure.query ? null : _load,
      );
    }
    if (_next != null) {
      return TextButton.icon(
        label: Text(context.tr('加载更多', 'Load more')),
        icon: const Icon(Icons.expand_more_rounded),
        onPressed: _load,
      );
    }
    if (_items.isEmpty) {
      return NouveauNoticeBanner(
        message: widget.series == null
            ? context.tr(
                '未找到匹配作品。试试完整书名、其他译名，或切换系列和单册。',
                'No matches. Try the full title, another translation or switch between Series and Books.',
              )
            : context.tr('此系列没有可用单册。', 'No books available in this series.'),
      );
    }
    return const SizedBox.shrink();
  }

  @override
  Widget build(BuildContext context) => SliverMainAxisGroup(
    slivers: [
      SliverList.separated(
        itemCount: _items.length,
        itemBuilder: (_, index) => _row(_items[index]),
        separatorBuilder: (_, _) => const Divider(height: 1),
      ),
      SliverToBoxAdapter(child: _footer()),
    ],
  );
}

class _Download extends StatefulWidget {
  const _Download({required this.session, required this.book});

  final KomgaClient session;
  final KomgaBook book;

  @override
  State<_Download> createState() => _DownloadState();
}

class _DownloadState extends State<_Download> {
  int? _percent;
  Object? _error;

  bool get _active => mounted && ModalRoute.of(context)?.isCurrent == true;

  void _progress(double value) {
    final percent = (value * 100).floor();
    if (_active && percent != _percent) setState(() => _percent = percent);
  }

  Future<void> _download() async {
    if (_percent != null || !_active) return;
    setState(() {
      _percent = 0;
      _error = null;
    });
    try {
      final reader = await loadLocalReader(
        widget.book.format!,
        () => widget.session.download(widget.book, progress: _progress),
        active: () => _active,
      );
      if (!mounted || !_active || reader == null) return;
      Navigator.pop(context, reader);
    } catch (error) {
      if (!mounted || !_active) return;
      if (error is KomgaFailure && _expired(error)) {
        Navigator.pop(context, error);
        return;
      }
      setState(() {
        _percent = null;
        _error = error;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final book = widget.book;
    final error = _error;
    final percent = _percent;
    return PopScope<Object>(
      onPopInvokedWithResult: (popped, _) {
        if (popped && _percent != null) widget.session.cancel();
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(book.title, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 6),
          Text(_description(context, book)),
          const SizedBox(height: 14),
          Text(
            context.tr(
              '从 ${widget.session.host} 下载整本，关闭后不留副本。进度仅存本机。',
              'From ${widget.session.host}. No copy is saved. Progress stays local.',
            ),
          ),
          if (error != null) ...[
            const SizedBox(height: 12),
            Semantics(
              liveRegion: true,
              child: NouveauNoticeBanner(
                icon: Icons.error_outline,
                message: error is KomgaFailure
                    ? _message(context, error)
                    : localReaderError(context, book.format!, error),
              ),
            ),
          ],
          const SizedBox(height: 18),
          if (percent != null) ...[
            LinearProgressIndicator(
              value: percent < 100 ? percent / 100 : null,
            ),
            const SizedBox(height: 8),
            Text(
              percent < 100
                  ? context.tr('正在下载 $percent%', 'Downloading $percent%')
                  : context.tr('正在打开书籍', 'Opening book'),
              textAlign: TextAlign.center,
            ),
          ] else if (error == null || error == KomgaFailure.unavailable)
            NouveauVineButton(
              label: context.tr('下载并阅读', 'Download and read'),
              icon: Icons.download_outlined,
              onPressed: _download,
            ),
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(context.tr('取消', 'Cancel')),
          ),
        ],
      ),
    );
  }
}

String _description(
  BuildContext context,
  KomgaBook book, {
  bool showSeries = true,
}) {
  final format = book.format;
  final max = format == null ? null : format.maxBytes >> 20;
  final number = book.number;
  final tag = number.isEmpty || number.startsWith('#') || number.startsWith('＃')
      ? number
      : '#$number';
  final bytes = book.sizeBytes;
  final size = bytes < 1024
      ? '$bytes B'
      : bytes < 1 << 20
      ? '${(bytes / 1024).toStringAsFixed(1)} KiB'
      : '${(bytes / (1 << 20)).toStringAsFixed(1)} MiB';
  return [
    if (showSeries && !book.title.startsWith(book.series)) book.series,
    if (tag.isNotEmpty && number != book.title && tag != book.title) tag,
    if (format != null) format.name.toUpperCase(),
    if (book.blocked == KomgaFailure.tooLarge)
      context.tr('超过 $max MiB 上限', 'Exceeds the $max MiB limit')
    else
      size,
    if (format == null) _message(context, KomgaFailure.unsupported),
  ].join(' · ');
}

bool _expired(KomgaFailure failure) =>
    failure == KomgaFailure.unauthorized || failure == KomgaFailure.permission;

Widget _warning(
  BuildContext context,
  KomgaFailure error, {
  VoidCallback? retry,
}) => Semantics(
  liveRegion: true,
  child: NouveauNoticeBanner(
    message: _message(context, error),
    icon: Icons.error_outline,
    actionLabel: retry == null ? null : context.tr('重试', 'Retry'),
    onTap: retry,
  ),
);

String _message(BuildContext context, KomgaFailure error) => switch (error) {
  KomgaFailure.address => context.tr(
    '请输入完整 HTTPS 地址，不含登录信息、查询参数或片段。',
    'Use an HTTPS server URL without credentials, query or fragment.',
  ),
  KomgaFailure.key || KomgaFailure.unauthorized => context.tr(
    '请核对 Komga API 密钥。',
    'Check your Komga API key.',
  ),
  KomgaFailure.permission => context.tr(
    '此账号没有文件下载权限。请联系书库管理员。',
    'File download access is required. Contact the library administrator.',
  ),
  KomgaFailure.query => context.tr(
    '请输入不超过 160 个字符的书名，避免粘贴链接或授权信息。',
    'Enter up to 160 characters without links or credentials.',
  ),
  KomgaFailure.changed => context.tr(
    '这本书可能已经变更，请重新搜索后再试。',
    'This book may have changed. Search again before opening.',
  ),
  KomgaFailure.tooLarge => context.tr(
    '超过本机大小限制',
    'Exceeds the local size limit',
  ),
  KomgaFailure.unsupported => context.tr(
    '格式不支持或尚未就绪',
    'Unsupported format or not ready',
  ),
  KomgaFailure.invalid => context.tr(
    '无法识别 Komga 响应或书籍文件。',
    'Unexpected Komga response or file.',
  ),
  KomgaFailure.unavailable => context.tr(
    '请求失败。请检查网络、HTTPS 地址和证书。不支持重定向。',
    'Check your connection, HTTPS URL and certificate. Redirects are not supported.',
  ),
  KomgaFailure.cancelled => context.tr('已取消', 'Cancelled'),
};
