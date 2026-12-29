import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shiori/core/share/shiori_share.dart';
import 'package:shiori/data/reading/cbz_archive.dart';
import 'package:shiori/data/reading/epub_archive.dart';
import 'package:shiori/data/reading/opds_client.dart';
import 'package:shiori/data/reading/opds_store.dart';
import 'package:shiori/data/reading/reading_tracker_target.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/l10n/localized_error.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/reading/cbz_reader_screen.dart';
import 'package:shiori/ui/reading/epub_reader_screen.dart';
import 'package:shiori/ui/widgets/shiori_toast.dart';
import 'package:shiori_ui/shiori_ui.dart';

/// Factory used to build an [OpdsClient] for a validated endpoint and credential.
typedef OpdsClientFactory =
    OpdsClient Function(OpdsEndpoint endpoint, OpdsAuth auth);

/// Opens an external download or catalog link with user feedback.
typedef OpdsLinkOpener =
    Future<bool> Function(BuildContext context, String url);

String _presetLabel(BuildContext context, OpdsServerPreset preset) =>
    switch (preset) {
      OpdsServerPreset.general => context.tr('通用 OPDS', 'OPDS'),
      OpdsServerPreset.kavita => 'Kavita',
      OpdsServerPreset.calibreWeb => 'Calibre-Web',
      OpdsServerPreset.suwayomi => 'Suwayomi',
      OpdsServerPreset.komga => 'Komga OPDS',
      OpdsServerPreset.lanraragi => 'LANraragi',
      OpdsServerPreset.publicCatalog => context.tr('公共书库', 'Public OPDS'),
    };

String _presetHint(OpdsServerPreset preset) => switch (preset) {
  OpdsServerPreset.kavita => 'https://kavita.example/api/opds/your-key',
  OpdsServerPreset.calibreWeb => 'https://calibre.example/opds',
  OpdsServerPreset.suwayomi => 'http://192.168.1.10:4567/api/opds',
  OpdsServerPreset.komga => 'https://komga.example/opds/v1.2/catalog',
  OpdsServerPreset.lanraragi => 'http://192.168.1.10:3000/api/opds',
  OpdsServerPreset.publicCatalog => 'https://standardebooks.org/feeds/opds',
  OpdsServerPreset.general => 'https://books.example/opds',
};

String _urlErrorText(
  BuildContext context,
  OpdsUrlError error,
) => switch (error) {
  OpdsUrlError.empty => context.tr(
    '请输入 OPDS 书库地址',
    'Enter an OPDS catalog URL',
  ),
  OpdsUrlError.invalidScheme => context.tr(
    '仅支持 https://（局域网地址需显式开启 HTTP 选项）',
    'Only https:// is allowed (local LAN http:// requires explicit opt-in)',
  ),
  OpdsUrlError.credentialsInUrl => context.tr(
    '地址中不能包含用户名或密码，请使用下方的认证选项',
    'Do not embed usernames or passwords in the URL. Use the auth section below.',
  ),
  OpdsUrlError.fragmentNotAllowed => context.tr(
    '书库地址不能包含 # 锚点',
    'Catalog URL cannot include a # fragment',
  ),
  OpdsUrlError.remoteHttpNotAllowed => context.tr(
    '远程书库必须使用 https://，已拒绝不安全的明文 HTTP',
    'Remote catalogs require https://. Plain HTTP is blocked.',
  ),
  OpdsUrlError.lanHttpNotEnabled => context.tr(
    '请先打开「允许局域网 HTTP」开关后再连接内网明文地址',
    'Enable "Allow LAN HTTP" to connect to a local private-network HTTP server.',
  ),
  OpdsUrlError.invalidUrl => context.tr(
    '书库地址格式无效',
    'Enter a valid catalog URL',
  ),
};

String _opdsErrorText(
  BuildContext context,
  OpdsException error,
) => switch (error.kind) {
  OpdsErrorKind.unauthorized => context.tr(
    '认证失败，请检查账号密码或 Bearer 令牌',
    'Authentication failed. Check your username, password or token.',
  ),
  OpdsErrorKind.forbidden => context.tr(
    '当前账号无权访问此书库或文件',
    'This account does not have permission for this feed or file.',
  ),
  OpdsErrorKind.notFound => context.tr(
    '未找到对应的目录或书籍',
    'The requested feed or publication was not found.',
  ),
  OpdsErrorKind.rateLimited =>
    error.retryAfterSeconds != null && error.retryAfterSeconds! > 0
        ? context.tr(
            '请求过于频繁，请 ${error.retryAfterSeconds} 秒后重试',
            'Too many requests. Retry in ${error.retryAfterSeconds} s.',
          )
        : context.tr(
            '请求过于频繁，请稍后重试',
            'Too many requests. Please try again later.',
          ),
  OpdsErrorKind.redirectBlocked => context.tr(
    '服务器返回了重定向，为保护凭据已中止请求',
    'Blocked a redirect so your credentials are never sent to another host.',
  ),
  OpdsErrorKind.responseTooLarge => context.tr(
    '响应体积超出安全上限，已停止接收',
    'Response exceeded the safety size limit and was stopped.',
  ),
  OpdsErrorKind.unsafeXml => context.tr(
    '检测到不安全的 XML DTD/实体声明，已拒绝解析',
    'Rejected XML containing unsafe DTD or entity declarations.',
  ),
  OpdsErrorKind.cancelled => context.tr('已取消下载', 'Download cancelled'),
  OpdsErrorKind.timeout => context.tr(
    '连接 OPDS 书库超时，请检查网络与地址',
    'Connection timed out. Check your network and catalog URL.',
  ),
  OpdsErrorKind.network => context.tr(
    '无法连接到 OPDS 书库',
    'Could not connect to the OPDS catalog.',
  ),
  OpdsErrorKind.invalidResponse => context.tr(
    '无法识别的 OPDS 1.2/2.0 目录格式',
    'Unrecognized OPDS 1.2/2.0 feed response.',
  ),
  OpdsErrorKind.invalidInput => context.tr(
    '请求参数无效，请检查地址与认证信息',
    'Invalid input. Check your URL, query or credentials.',
  ),
  OpdsErrorKind.serverError => context.tr(
    '服务器返回错误（HTTP ${error.statusCode ?? '?'}）',
    'Server returned HTTP ${error.statusCode ?? '?'}.',
  ),
};

KeyEventResult _handleOpdsScrollKey(
  ScrollController controller,
  KeyEvent event,
) {
  if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
    return KeyEventResult.ignored;
  }
  final primary = FocusManager.instance.primaryFocus?.context?.widget;
  if (primary is EditableText || !controller.hasClients) {
    return KeyEventResult.ignored;
  }
  final key = event.logicalKey;
  final position = controller.position;
  final page = (position.viewportDimension * 0.82).clamp(120.0, 900.0);
  double? delta;
  if (key == LogicalKeyboardKey.pageDown) {
    delta = page;
  } else if (key == LogicalKeyboardKey.pageUp) {
    delta = -page;
  } else if (key == LogicalKeyboardKey.space) {
    delta = HardwareKeyboard.instance.isShiftPressed ? -page : page;
  }
  if (delta == null) return KeyEventResult.ignored;
  final target = (controller.offset + delta).clamp(
    position.minScrollExtent,
    position.maxScrollExtent,
  );
  if (target != controller.offset) {
    controller.jumpTo(target);
  }
  return KeyEventResult.handled;
}

String _formatBytes(int bytes) {
  if (bytes >= 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MiB';
  }
  if (bytes >= 1024) {
    return '${(bytes / 1024).toStringAsFixed(0)} KiB';
  }
  return '$bytes B';
}

/// Standard OPDS 1.2 (Atom XML) & OPDS 2.0 (JSON) catalog browser with
/// encrypted Basic/Bearer storage, OpenSearch queries, pagination, and direct
/// EPUB streaming hand-off into [EpubReaderScreen].
class OpdsLibraryScreen extends StatefulWidget {
  const OpdsLibraryScreen({
    super.key,
    this.initialQuery = '',
    this.store,
    this.clientFactory,
    this.onOpenUrl,
    this.controller,
    this.trackerTarget,
  });

  final String initialQuery;
  final OpdsStore? store;
  final OpdsClientFactory? clientFactory;
  final OpdsLinkOpener? onOpenUrl;
  final AppController? controller;
  final ReadingTrackerTarget? trackerTarget;

  @override
  State<OpdsLibraryScreen> createState() => _OpdsLibraryScreenState();
}

class _OpdsLibraryScreenState extends State<OpdsLibraryScreen> {
  late final OpdsStore _store = widget.store ?? OpdsStore();
  late final TextEditingController _searchController = TextEditingController(
    text: widget.initialQuery.trim(),
  );
  final ScrollController _scrollController = ScrollController();

  int _generation = 0;
  bool _bootstrapping = true;
  bool _loading = false;
  bool _downloading = false;
  int _downloadedBytes = 0;
  int? _downloadTotalBytes;
  String _downloadingTitle = '';
  OpdsCancelToken? _downloadToken;

  List<OpdsServerProfile> _servers = const [];
  OpdsServerProfile? _activeServer;
  OpdsClient? _client;
  final List<OpdsFeed> _feedStack = [];
  List<OpdsHistoryRecord> _history = const [];
  String _localFilter = '';
  String? _errorText;

  OpdsFeed? get _currentFeed => _feedStack.isEmpty ? null : _feedStack.last;

  OpdsClient _buildClient(OpdsEndpoint endpoint, OpdsAuth auth) =>
      widget.clientFactory?.call(endpoint, auth) ??
      OpdsClient(endpoint: endpoint, auth: auth);

  Future<bool> _openUrl(BuildContext context, String url) =>
      widget.onOpenUrl?.call(context, url) ??
      ShioriShare.openWithFeedback(context, url);

  @override
  void initState() {
    super.initState();
    unawaited(_restore());
  }

  @override
  void dispose() {
    _generation++;
    _downloadToken?.cancel();
    _client?.close();
    _searchController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _restore() async {
    final gen = ++_generation;
    try {
      final servers = await _store.loadServers();
      final active = await _store.loadActiveServer();
      if (!mounted || gen != _generation) return;
      _servers = servers;
      if (active == null) {
        setState(() => _bootstrapping = false);
        return;
      }
      final auth = await _store.loadAuth(active);
      if (!mounted || gen != _generation) return;
      await _activateServer(active, auth, gen: gen);
    } on LocalizedStateError catch (error) {
      if (!mounted || gen != _generation) return;
      setState(() {
        _bootstrapping = false;
        _errorText = context.tr(error.message, error.english);
      });
    } on OpdsException catch (error) {
      if (!mounted || gen != _generation) return;
      setState(() {
        _bootstrapping = false;
        _errorText = _opdsErrorText(context, error);
      });
    }
  }

  Future<void> _activateServer(
    OpdsServerProfile profile,
    OpdsAuth auth, {
    required int gen,
    OpdsFeed? preloadedFeed,
  }) async {
    final endpoint = profile.endpoint;
    if (endpoint == null) {
      setState(() {
        _bootstrapping = false;
        _loading = false;
        _errorText = _urlErrorText(context, OpdsUrlError.invalidUrl);
      });
      return;
    }
    final nextClient = _buildClient(endpoint, auth);
    try {
      final feed = preloadedFeed ?? await nextClient.fetchFeed();
      final history = await _store.loadHistory(serverUrl: profile.url);
      final servers = await _store.loadServers();
      if (!mounted || gen != _generation) {
        nextClient.close();
        return;
      }
      final old = _client;
      _client = nextClient;
      old?.close();
      setState(() {
        _bootstrapping = false;
        _loading = false;
        _activeServer = profile;
        _servers = servers;
        _history = history;
        _feedStack
          ..clear()
          ..add(feed);
        _localFilter = '';
        _errorText = null;
      });
    } catch (error) {
      nextClient.close();
      if (!mounted || gen != _generation) return;
      setState(() {
        _bootstrapping = false;
        _loading = false;
        _errorText = error is OpdsException
            ? _opdsErrorText(context, error)
            : error is LocalizedStateError
            ? context.tr(error.message, error.english)
            : _opdsErrorText(
                context,
                const OpdsException(OpdsErrorKind.invalidResponse),
              );
      });
    }
  }

  Future<void> _openConnectSheet() async {
    final gen = _generation;
    final result = await showNouveauModalSheet<_OpdsSheetResult>(
      context: context,
      builder: (_) => _OpdsConnectSheet(
        store: _store,
        clientFactory: _buildClient,
        servers: _servers,
        currentServer: _activeServer,
      ),
    );
    if (!mounted || gen != _generation || result == null) return;

    if (result is _OpdsConnectedResult) {
      final nextGen = ++_generation;
      setState(() {
        _loading = true;
        _errorText = null;
      });
      await _activateServer(
        result.profile,
        result.auth,
        gen: nextGen,
        preloadedFeed: result.feed,
      );
      if (!mounted || nextGen != _generation) return;
      showSuccessToast(
        context,
        context.tr('已连接 OPDS 书库', 'Connected to OPDS catalog'),
        icon: Icons.check_rounded,
      );
    } else if (result is _OpdsSwitchServerResult) {
      await _switchServer(result.profile);
    } else if (result is _OpdsRemovedServerResult) {
      await _afterServerRemoved(result.serverUrl);
    }
  }

  Future<void> _switchServer(OpdsServerProfile profile) async {
    final gen = ++_generation;
    _downloadToken?.cancel();
    setState(() {
      _loading = true;
      _downloading = false;
      _errorText = null;
    });
    try {
      await _store.setActiveServer(profile);
      final auth = await _store.loadAuth(profile);
      if (!mounted || gen != _generation) return;
      await _activateServer(profile, auth, gen: gen);
    } on LocalizedStateError catch (error) {
      if (!mounted || gen != _generation) return;
      setState(() {
        _loading = false;
        _errorText = context.tr(error.message, error.english);
      });
    } on OpdsException catch (error) {
      if (!mounted || gen != _generation) return;
      setState(() {
        _loading = false;
        _errorText = _opdsErrorText(context, error);
      });
    }
  }

  Future<void> _afterServerRemoved(String removedUrl) async {
    final gen = ++_generation;
    _downloadToken?.cancel();
    final remaining = await _store.loadServers();
    if (!mounted || gen != _generation) return;
    _servers = remaining;
    if (_activeServer?.url == removedUrl) {
      _client?.close();
      _client = null;
      if (remaining.isEmpty) {
        setState(() {
          _activeServer = null;
          _feedStack.clear();
          _history = const [];
          _downloading = false;
          _errorText = null;
        });
      } else {
        await _switchServer(remaining.last);
      }
    } else {
      setState(() {});
    }
  }

  Future<void> _openFeedUrl(String url, {required bool pushStack}) async {
    final client = _client;
    if (client == null || _loading) return;
    final gen = ++_generation;
    setState(() {
      _loading = true;
      _errorText = null;
    });
    try {
      final feed = await client.fetchFeed(url);
      if (!mounted || gen != _generation) return;
      setState(() {
        _loading = false;
        if (pushStack) {
          _feedStack.add(feed);
        } else if (_feedStack.isNotEmpty) {
          _feedStack[_feedStack.length - 1] = feed;
        } else {
          _feedStack.add(feed);
        }
        _localFilter = '';
      });
      if (_scrollController.hasClients) {
        _scrollController.jumpTo(0);
      }
    } on OpdsException catch (error) {
      if (!mounted || gen != _generation) return;
      setState(() {
        _loading = false;
        _errorText = _opdsErrorText(context, error);
      });
    }
  }

  void _popFeed() {
    if (_feedStack.length <= 1 || _loading) return;
    setState(() {
      _feedStack.removeLast();
      _localFilter = '';
      _errorText = null;
    });
    if (_scrollController.hasClients) {
      _scrollController.jumpTo(0);
    }
  }

  Future<void> _runSearch(String raw) async {
    final query = raw.trim();
    final feed = _currentFeed;
    final client = _client;
    if (feed == null || client == null) return;
    if (query.isEmpty) {
      setState(() => _localFilter = '');
      return;
    }
    if (!feed.hasRemoteSearch) {
      setState(() => _localFilter = query);
      return;
    }
    final gen = ++_generation;
    setState(() {
      _loading = true;
      _errorText = null;
    });
    try {
      final results = await client.search(feed, query);
      if (!mounted || gen != _generation) return;
      setState(() {
        _loading = false;
        _feedStack.add(results);
        _localFilter = '';
      });
      if (_scrollController.hasClients) {
        _scrollController.jumpTo(0);
      }
    } on OpdsException catch (error) {
      if (!mounted || gen != _generation) return;
      setState(() {
        _loading = false;
        _errorText = _opdsErrorText(context, error);
      });
    }
  }

  Future<void> _openInApp(OpdsEntry entry, OpdsAcquisition acquisition) async {
    final client = _client;
    final server = _activeServer;
    if (client == null || server == null || _downloading) return;

    final isEpub = acquisition.kind == OpdsMediaKind.epub;
    final token = OpdsCancelToken();
    final gen = _generation;
    setState(() {
      _downloading = true;
      _downloadedBytes = 0;
      _downloadTotalBytes = null;
      _downloadingTitle = entry.title;
      _downloadToken = token;
    });

    try {
      final bytes = await client.downloadBook(
        acquisition.href,
        cancelToken: token,
        maxBytes: isEpub
            ? EpubArchive.defaultMaxArchiveBytes
            : CbzArchive.maxArchiveBytes,
        onProgress: (received, total) {
          if (!mounted || gen != _generation) return;
          setState(() {
            _downloadedBytes = received;
            _downloadTotalBytes = total;
          });
        },
      );
      if (!mounted || gen != _generation) return;
      await _store.recordOpened(
        serverUrl: server.url,
        entry: entry,
        acquisition: acquisition,
      );
      final history = await _store.loadHistory(serverUrl: server.url);
      if (!mounted || gen != _generation) return;
      setState(() {
        _downloading = false;
        _downloadToken = null;
        _history = history;
      });
      final refinedTarget = widget.trackerTarget?.inferFrom(
        titleText: entry.title,
        seriesIndex: entry.seriesIndex,
        sourceLabel: entry.title,
      );
      if (isEpub) {
        await Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => EpubReaderScreen(
              initialBytes: bytes,
              controller: widget.controller,
              trackerTarget: refinedTarget,
            ),
          ),
        );
      } else {
        final archive = CbzArchive.fromBytes(bytes, label: entry.title);
        if (!mounted) return;
        await Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => CbzReaderScreen(
              title: entry.title,
              initialArchive: archive,
              controller: widget.controller,
              trackerTarget: refinedTarget,
            ),
          ),
        );
      }
    } on OpdsException catch (error) {
      if (!mounted || gen != _generation) return;
      setState(() {
        _downloading = false;
        _downloadToken = null;
      });
      if (error.kind != OpdsErrorKind.cancelled) {
        showErrorToast(context, _opdsErrorText(context, error));
      } else {
        showSuccessToast(
          context,
          _opdsErrorText(context, error),
          icon: Icons.close_rounded,
        );
      }
    } on CbzException catch (error) {
      if (!mounted || gen != _generation) return;
      setState(() {
        _downloading = false;
        _downloadToken = null;
      });
      showErrorToast(context, context.tr(error.zhMessage, error.enMessage));
    }
  }

  Future<void> _openExternalAcquisition(
    OpdsEntry entry,
    OpdsAcquisition acquisition,
  ) async {
    final server = _activeServer;
    if (server != null) {
      await _store.recordOpened(
        serverUrl: server.url,
        entry: entry,
        acquisition: acquisition,
      );
      final history = await _store.loadHistory(serverUrl: server.url);
      if (mounted) {
        setState(() => _history = history);
      }
    }
    if (!mounted) return;
    await _openUrl(context, acquisition.href);
  }

  Future<void> _openHistorySheet() async {
    final server = _activeServer;
    if (server == null) return;
    final selected = await showNouveauGlassBottomSheet<OpdsHistoryRecord>(
      context: context,
      title: context.tr('最近阅读', 'Recent items'),
      titleIcon: Icons.history_rounded,
      child: _history.isEmpty
          ? Padding(
              padding: const EdgeInsets.symmetric(vertical: 20),
              child: Text(
                context.tr('暂无最近打开记录', 'No recent items yet'),
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            )
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                PrismGroupedCard(
                  children: [
                    for (final record in _history)
                      PrismListRow(
                        titleMaxLines: 2,
                        subtitleMaxLines: 1,
                        leading: PrismGlyphBadge(
                          icon: record.mediaKind == OpdsMediaKind.epub
                              ? Icons.auto_stories_outlined
                              : Icons.collections_bookmark_outlined,
                        ),
                        title: record.title,
                        subtitle: record.seriesName.isNotEmpty
                            ? record.seriesName
                            : record.mediaKind.name.toUpperCase(),
                        onTap: () => Navigator.of(context).pop(record),
                      ),
                  ],
                ),
              ],
            ),
    );
    if (!mounted || selected == null) return;
    final fakeEntry = OpdsEntry(
      id: selected.entryId,
      title: selected.title,
      seriesName: selected.seriesName,
      seriesIndex: selected.seriesIndex,
    );
    final fakeAcq = OpdsAcquisition(
      href: selected.acquisitionUrl,
      mimeType: '',
      kind: selected.mediaKind,
    );
    if (selected.mediaKind == OpdsMediaKind.epub ||
        selected.mediaKind == OpdsMediaKind.cbz) {
      await _openInApp(fakeEntry, fakeAcq);
    } else {
      await _openExternalAcquisition(fakeEntry, fakeAcq);
    }
  }

  List<OpdsEntry> _visibleEntries(OpdsFeed feed) {
    final filter = _localFilter.trim().toLowerCase();
    if (filter.isEmpty) return feed.entries;
    return [
      for (final entry in feed.entries)
        if (entry.title.toLowerCase().contains(filter) ||
            entry.seriesName.toLowerCase().contains(filter) ||
            entry.authors.any((a) => a.toLowerCase().contains(filter)))
          entry,
    ];
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final type = Theme.of(context).textTheme;
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final feed = _currentFeed;
    final visible = feed == null ? const <OpdsEntry>[] : _visibleEntries(feed);

    return NouveauPage(
      appBar: NouveauAppBar(
        solid: true,
        title: Text(feed?.title ?? context.tr('OPDS 通用书库', 'OPDS catalogs')),
        actions: [
          if (_feedStack.length > 1)
            NouveauIconButton(
              tooltip: context.tr('返回上一级目录', 'Previous feed'),
              icon: const Icon(Icons.arrow_back_ios_new_rounded),
              onPressed: _loading ? null : _popFeed,
            ),
          if (_activeServer != null)
            NouveauIconButton(
              tooltip: context.tr('最近打开记录', 'Recent history'),
              icon: const Icon(Icons.history_rounded),
              onPressed: _openHistorySheet,
            ),
          NouveauIconButton(
            tooltip: context.tr('管理 OPDS 书库', 'Manage OPDS catalogs'),
            icon: const Icon(Icons.settings_outlined),
            onPressed: _openConnectSheet,
          ),
        ],
      ),
      body: Focus(
        autofocus: true,
        onKeyEvent: (_, event) =>
            _handleOpdsScrollKey(_scrollController, event),
        child: CustomScrollView(
          controller: _scrollController,
          slivers: [
            if (_downloading)
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                sliver: SliverToBoxAdapter(
                  child: NouveauNoticeBanner(
                    icon: Icons.downloading_rounded,
                    title: context.tr(
                      '正在下载：$_downloadingTitle',
                      'Downloading: $_downloadingTitle',
                    ),
                    message: _downloadTotalBytes != null
                        ? '${_formatBytes(_downloadedBytes)} / ${_formatBytes(_downloadTotalBytes!)}'
                        : _formatBytes(_downloadedBytes),
                    actionLabel: context.tr('取消', 'Cancel'),
                    onTap: () => _downloadToken?.cancel(),
                  ),
                ),
              ),
            if (_bootstrapping)
              SliverFillRemaining(
                hasScrollBody: false,
                child: Padding(
                  padding: EdgeInsets.only(bottom: bottomInset),
                  child: const Center(child: NouveauSpinner()),
                ),
              )
            else if (_activeServer == null)
              SliverFillRemaining(
                hasScrollBody: false,
                child: NouveauCrestEmptyState(
                  title: context.tr(
                    '尚未连接 OPDS 书库',
                    'No OPDS catalog connected',
                  ),
                  subtitle:
                      _errorText ??
                      context.tr(
                        '兼容 OPDS 1.2 / 2.0：Kavita、Calibre-Web、Suwayomi、Komga、LANraragi 或公共书库。',
                        'Supports OPDS 1.2 & 2.0: Kavita, Calibre-Web, Suwayomi, Komga, LANraragi or public catalogs.',
                      ),
                  actionLabel: context.tr('连接书库', 'Connect catalog'),
                  actionIcon: Icons.add_link_rounded,
                  onAction: _openConnectSheet,
                  bottomPadding: bottomInset + 24,
                ),
              )
            else ...[
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                sliver: SliverToBoxAdapter(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          NouveauChip(
                            size: NouveauControlSize.compact,
                            label: Text(
                              feed?.format == OpdsFeedFormat.opds2
                                  ? 'OPDS 2.0'
                                  : 'OPDS 1.2',
                            ),
                          ),
                          if (_activeServer!.allowLanHttp)
                            NouveauChip(
                              size: NouveauControlSize.compact,
                              avatar: const Icon(Icons.lan_outlined, size: 14),
                              label: Text(context.tr('局域网 HTTP', 'LAN HTTP')),
                            ),
                          if (_activeServer!.authKind != OpdsAuthKind.none)
                            NouveauChip(
                              size: NouveauControlSize.compact,
                              label: Text(
                                _activeServer!.authKind == OpdsAuthKind.basic
                                    ? 'Basic'
                                    : 'Bearer',
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      NouveauSearchBar(
                        key: const ValueKey('opds_search_bar'),
                        controller: _searchController,
                        hintText: feed?.hasRemoteSearch == true
                            ? context.tr(
                                '通过 OpenSearch 检索书库',
                                'Search catalog via OpenSearch',
                              )
                            : context.tr(
                                '筛选当前目录条目',
                                'Filter entries in this feed',
                              ),
                        clearTooltip: context.tr('清空搜索', 'Clear search'),
                        onSubmitted: _runSearch,
                        onChanged: (value) {
                          if (feed?.hasRemoteSearch != true) {
                            setState(() => _localFilter = value);
                          }
                        },
                        onClear: () {
                          _searchController.clear();
                          setState(() => _localFilter = '');
                        },
                      ),
                    ],
                  ),
                ),
              ),
              if (_loading)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Padding(
                    padding: EdgeInsets.only(bottom: bottomInset),
                    child: const Center(child: NouveauSpinner()),
                  ),
                )
              else if (_errorText != null)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: NouveauCrestEmptyState(
                    title: context.tr('无法加载 OPDS 目录', 'Could not load feed'),
                    subtitle: _errorText,
                    actionLabel: context.tr('重新连接', 'Reconnect'),
                    actionIcon: Icons.refresh_rounded,
                    onAction: _openConnectSheet,
                    bottomPadding: bottomInset + 24,
                  ),
                )
              else if (feed == null || visible.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: NouveauCrestEmptyState(
                    title: context.tr('当前目录没有条目', 'No entries in this feed'),
                    bottomPadding: bottomInset + 24,
                  ),
                )
              else ...[
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(
                    16,
                    8,
                    16,
                    feed.nextPageUrl == null ? bottomInset + 24 : 8,
                  ),
                  sliver: SliverList.separated(
                    itemCount: visible.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 12),
                    itemBuilder: (context, index) {
                      final entry = visible[index];
                      final epub = entry.epubAcquisition;
                      final cbz = entry.cbzAcquisition;
                      final navUrl = entry.navigationUrl;
                      final otherAcq = epub == null && cbz == null
                          ? entry.acquisitions.firstOrNull
                          : null;

                      return NouveauContentPanel(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                if (entry.seriesName.isNotEmpty)
                                  NouveauChip(
                                    size: NouveauControlSize.compact,
                                    label: Text(
                                      entry.seriesPositionLabel.isNotEmpty
                                          ? '${entry.seriesName} #${entry.seriesPositionLabel}'
                                          : entry.seriesName,
                                    ),
                                  ),
                                if (epub != null)
                                  const NouveauChip(
                                    size: NouveauControlSize.compact,
                                    label: Text('EPUB'),
                                  ),
                                if (cbz != null)
                                  const NouveauChip(
                                    size: NouveauControlSize.compact,
                                    label: Text('CBZ'),
                                  ),
                                if (entry.isNavigation)
                                  NouveauChip(
                                    size: NouveauControlSize.compact,
                                    label: Text(context.tr('目录', 'Catalog')),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            Text(
                              entry.title,
                              style: type.itemTitle?.copyWith(
                                color: scheme.onSurface,
                              ),
                            ),
                            if (entry.authors.isNotEmpty ||
                                entry.publisher.isNotEmpty) ...[
                              const SizedBox(height: 4),
                              Text(
                                [
                                  if (entry.authors.isNotEmpty)
                                    entry.authors.join(' / '),
                                  if (entry.publisher.isNotEmpty)
                                    entry.publisher,
                                ].join(' · '),
                                style: type.metadataValue?.copyWith(
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                            if (entry.summary.isNotEmpty) ...[
                              const SizedBox(height: 6),
                              Text(
                                entry.summary,
                                maxLines: 3,
                                overflow: TextOverflow.ellipsis,
                                style: type.bodySmall?.copyWith(
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                            const SizedBox(height: 12),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                if (epub != null)
                                  NouveauButton(
                                    size: NouveauControlSize.compact,
                                    icon: const Icon(
                                      Icons.auto_stories_outlined,
                                    ),
                                    label: Text(
                                      context.tr('在应用内阅读', 'Read in Shiori'),
                                    ),
                                    onPressed: _downloading
                                        ? null
                                        : () => _openInApp(entry, epub),
                                  ),
                                if (cbz != null)
                                  NouveauButton(
                                    variant: epub == null
                                        ? NouveauButtonVariant.filled
                                        : NouveauButtonVariant.outlined,
                                    size: NouveauControlSize.compact,
                                    icon: const Icon(
                                      Icons.collections_bookmark_outlined,
                                    ),
                                    label: Text(
                                      epub == null
                                          ? context.tr(
                                              '在应用内阅读',
                                              'Read in Shiori',
                                            )
                                          : context.tr('阅读 CBZ', 'Read CBZ'),
                                    ),
                                    onPressed: _downloading
                                        ? null
                                        : () => _openInApp(entry, cbz),
                                  ),
                                if (otherAcq != null)
                                  NouveauButton(
                                    variant: NouveauButtonVariant.outlined,
                                    size: NouveauControlSize.compact,
                                    icon: const Icon(Icons.open_in_new_rounded),
                                    label: Text(
                                      context.tr('获取文件', 'Open file'),
                                    ),
                                    onPressed: () => _openExternalAcquisition(
                                      entry,
                                      otherAcq,
                                    ),
                                  ),
                                if (navUrl != null &&
                                    (entry.isNavigation ||
                                        (epub == null && cbz == null)))
                                  NouveauButton(
                                    variant: NouveauButtonVariant.outlined,
                                    size: NouveauControlSize.compact,
                                    icon: const Icon(
                                      Icons.folder_open_outlined,
                                    ),
                                    label: Text(
                                      context.tr('浏览目录', 'Browse feed'),
                                    ),
                                    onPressed: _loading
                                        ? null
                                        : () => _openFeedUrl(
                                            navUrl,
                                            pushStack: true,
                                          ),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
                if (feed.nextPageUrl != null)
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(16, 8, 16, bottomInset + 24),
                    sliver: SliverToBoxAdapter(
                      child: NouveauButton(
                        variant: NouveauButtonVariant.outlined,
                        icon: const Icon(Icons.chevron_right_rounded),
                        label: Text(context.tr('下一页', 'Next page')),
                        onPressed: _loading
                            ? null
                            : () => _openFeedUrl(
                                feed.nextPageUrl!,
                                pushStack: false,
                              ),
                      ),
                    ),
                  ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}

sealed class _OpdsSheetResult {}

class _OpdsConnectedResult extends _OpdsSheetResult {
  _OpdsConnectedResult({
    required this.profile,
    required this.auth,
    required this.feed,
  });

  final OpdsServerProfile profile;
  final OpdsAuth auth;
  final OpdsFeed feed;
}

class _OpdsSwitchServerResult extends _OpdsSheetResult {
  _OpdsSwitchServerResult(this.profile);

  final OpdsServerProfile profile;
}

class _OpdsRemovedServerResult extends _OpdsSheetResult {
  _OpdsRemovedServerResult(this.serverUrl);

  final String serverUrl;
}

class _OpdsConnectSheet extends StatefulWidget {
  const _OpdsConnectSheet({
    required this.store,
    required this.clientFactory,
    required this.servers,
    required this.currentServer,
  });

  final OpdsStore store;
  final OpdsClientFactory clientFactory;
  final List<OpdsServerProfile> servers;
  final OpdsServerProfile? currentServer;

  @override
  State<_OpdsConnectSheet> createState() => _OpdsConnectSheetState();
}

class _OpdsConnectSheetState extends State<_OpdsConnectSheet> {
  late final TextEditingController _nameController = TextEditingController(
    text: widget.currentServer?.name ?? '',
  );
  late final TextEditingController _urlController = TextEditingController(
    text: widget.currentServer?.url ?? '',
  );
  final TextEditingController _userController = TextEditingController();
  final TextEditingController _secretController = TextEditingController();

  late OpdsServerPreset _preset =
      widget.currentServer?.preset ?? OpdsServerPreset.general;
  late OpdsAuthKind _authKind =
      widget.currentServer?.authKind ?? OpdsAuthKind.none;
  late bool _allowLanHttp = widget.currentServer?.allowLanHttp ?? false;
  bool _looksLocalHttp = false;
  bool _obscureSecret = true;
  bool _saving = false;
  bool _clearing = false;
  int _epoch = 0;

  String? _urlError;
  String? _authError;
  String? _formError;

  @override
  void initState() {
    super.initState();
    _looksLocalHttp = OpdsEndpoint.looksLikeLocalHttp(_urlController.text);
    _urlController.addListener(_onUrlChanged);
  }

  @override
  void dispose() {
    _epoch++;
    _secretController.clear();
    _urlController.removeListener(_onUrlChanged);
    _nameController.dispose();
    _urlController.dispose();
    _userController.dispose();
    _secretController.dispose();
    super.dispose();
  }

  void _onUrlChanged() {
    final nextLocal = OpdsEndpoint.looksLikeLocalHttp(_urlController.text);
    if (nextLocal != _looksLocalHttp ||
        _urlError != null ||
        _formError != null) {
      setState(() {
        _looksLocalHttp = nextLocal;
        _urlError = null;
        _formError = null;
      });
    }
  }

  OpdsAuth _buildAuth() => switch (_authKind) {
    OpdsAuthKind.none => const OpdsAuth.none(),
    OpdsAuthKind.basic => OpdsAuth.basic(
      username: _userController.text.trim(),
      password: _secretController.text,
    ),
    OpdsAuthKind.bearer => OpdsAuth.bearer(_secretController.text.trim()),
  };

  Future<void> _submit() async {
    if (_saving || _clearing) return;
    final parsed = OpdsEndpoint.validate(
      _urlController.text,
      allowLanHttp: _allowLanHttp,
    );
    final auth = _buildAuth();
    if (parsed.endpoint == null || !auth.isValid) {
      setState(() {
        _urlError = parsed.error == null
            ? null
            : _urlErrorText(context, parsed.error!);
        _authError = auth.isValid
            ? null
            : context.tr(
                _authKind == OpdsAuthKind.basic
                    ? '请输入不含冒号或换行的用户名及密码'
                    : '请输入有效的 Bearer 令牌',
                _authKind == OpdsAuthKind.basic
                    ? 'Enter a valid username (no colon) and password'
                    : 'Enter a valid bearer token without spaces',
              );
        _formError = null;
      });
      return;
    }

    final endpoint = parsed.endpoint!;
    final profile = OpdsServerProfile(
      url: endpoint.value,
      originKey: endpoint.originKey,
      name: _nameController.text.trim(),
      allowLanHttp: endpoint.isLocalHttp && _allowLanHttp,
      authKind: auth.kind,
      preset: _preset,
    );
    final currentEpoch = ++_epoch;
    setState(() {
      _saving = true;
      _urlError = null;
      _authError = null;
      _formError = null;
    });

    final probe = widget.clientFactory(endpoint, auth);
    try {
      final feed = await probe.fetchFeed();
      await widget.store.saveServer(profile, auth);
      if (!mounted || currentEpoch != _epoch) return;
      _secretController.clear();
      Navigator.of(
        context,
      ).pop(_OpdsConnectedResult(profile: profile, auth: auth, feed: feed));
    } on OpdsException catch (error) {
      if (!mounted || currentEpoch != _epoch) return;
      setState(() {
        _saving = false;
        _formError = _opdsErrorText(context, error);
      });
    } on LocalizedStateError catch (error) {
      if (!mounted || currentEpoch != _epoch) return;
      setState(() {
        _saving = false;
        _formError = context.tr(error.message, error.english);
      });
    } finally {
      probe.close();
    }
  }

  Future<void> _removeCurrent() async {
    final current = widget.currentServer;
    if (current == null || _saving || _clearing) return;
    final confirmed = await showNouveauConfirmation(
      context: context,
      title: context.tr('移除 OPDS 书库？', 'Remove OPDS catalog?'),
      message: context.tr(
        '将删除 ${current.displayName} 的加密凭据和本地记录，不影响其他书库。',
        'Removes credentials and history for ${current.displayName}. Other catalogs remain untouched.',
      ),
      confirmLabel: context.tr('移除', 'Remove'),
      cancelLabel: context.tr('取消', 'Cancel'),
      icon: Icons.delete_outline_rounded,
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    final currentEpoch = ++_epoch;
    setState(() {
      _clearing = true;
      _formError = null;
    });
    try {
      await widget.store.removeServer(current.url, includeHistory: true);
      if (!mounted || currentEpoch != _epoch) return;
      _secretController.clear();
      Navigator.of(context).pop(_OpdsRemovedServerResult(current.url));
    } on LocalizedStateError catch (error) {
      if (!mounted || currentEpoch != _epoch) return;
      setState(() {
        _clearing = false;
        _formError = context.tr(error.message, error.english);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final busy = _saving || _clearing;
    final otherServers = [
      for (final item in widget.servers)
        if (item.url != widget.currentServer?.url) item,
    ];

    return NouveauGlassBottomSheet(
      title: context.tr('连接 OPDS 书库', 'Connect OPDS catalog'),
      titleIcon: Icons.rss_feed_rounded,
      footer: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          NouveauButton(
            label: Text(context.tr('验证并连接', 'Verify and connect')),
            icon: const Icon(Icons.verified_user_outlined),
            loading: _saving,
            loadingLabel: context.tr('正在读取书库', 'Loading catalog'),
            onPressed: busy ? null : _submit,
          ),
          if (widget.currentServer != null) ...[
            const SizedBox(height: 8),
            NouveauButton(
              variant: NouveauButtonVariant.outlined,
              destructive: true,
              loading: _clearing,
              loadingLabel: context.tr('正在移除', 'Removing'),
              label: Text(context.tr('移除当前书库', 'Remove catalog')),
              icon: const Icon(Icons.delete_outline_rounded),
              onPressed: busy ? null : _removeCurrent,
            ),
          ],
        ],
      ),
      child: ExcludeFocus(
        excluding: busy,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (otherServers.isNotEmpty) ...[
              Text(
                context.tr('已保存的其他书库', 'Other saved catalogs'),
                style: Theme.of(context).textTheme.groupHeading,
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final saved in otherServers)
                    NouveauChip.action(
                      label: Text(saved.displayName),
                      avatar: const Icon(Icons.swap_horiz_rounded, size: 16),
                      onPressed: busy
                          ? null
                          : () => Navigator.of(
                              context,
                            ).pop(_OpdsSwitchServerResult(saved)),
                    ),
                ],
              ),
              const SizedBox(height: 14),
              const NouveauDivider(),
              const SizedBox(height: 14),
            ],
            Text(
              context.tr('服务预设', 'Server preset'),
              style: Theme.of(context).textTheme.groupHeading,
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final preset in OpdsServerPreset.values)
                  NouveauChip.choice(
                    label: Text(_presetLabel(context, preset)),
                    selected: _preset == preset,
                    onSelected: busy
                        ? null
                        : (_) => setState(() {
                            _preset = preset;
                          }),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            NouveauTextField(
              key: const ValueKey('opds_name_field'),
              controller: _nameController,
              enabled: !busy,
              textInputAction: TextInputAction.next,
              label: context.tr('名称（可选）', 'Name (optional)'),
              hint: _presetLabel(context, _preset),
            ),
            const SizedBox(height: 12),
            NouveauTextField(
              key: const ValueKey('opds_url_field'),
              fieldKey: const ValueKey('opds_url_input'),
              controller: _urlController,
              enabled: !busy,
              autocorrect: false,
              enableSuggestions: false,
              keyboardType: TextInputType.url,
              textInputAction: TextInputAction.next,
              label: context.tr('OPDS 目录地址', 'OPDS feed URL'),
              hint: _presetHint(_preset),
              error: _urlError,
            ),
            if (_looksLocalHttp || _allowLanHttp) ...[
              const SizedBox(height: 8),
              NouveauSwitchTile(
                contentPadding: EdgeInsets.zero,
                title: Text(context.tr('允许局域网 HTTP', 'Allow private LAN HTTP')),
                subtitle: Text(
                  context.tr(
                    '仅限 localhost 与内网 IP；远程地址始终强制 HTTPS。',
                    'Localhost and private IPs only; remote hosts always require HTTPS.',
                  ),
                ),
                value: _allowLanHttp,
                onChanged: busy
                    ? null
                    : (value) => setState(() {
                        _allowLanHttp = value;
                        _urlError = null;
                      }),
              ),
            ],
            const SizedBox(height: 12),
            PrismSegmentedPill<OpdsAuthKind>(
              compact: true,
              selected: _authKind,
              onChanged: busy
                  ? (_) {}
                  : (kind) => setState(() {
                      _authKind = kind;
                      _authError = null;
                    }),
              options: [
                PillOption(
                  value: OpdsAuthKind.none,
                  label: context.tr('匿名', 'None'),
                ),
                const PillOption(value: OpdsAuthKind.basic, label: 'Basic'),
                const PillOption(value: OpdsAuthKind.bearer, label: 'Bearer'),
              ],
            ),
            if (_authKind == OpdsAuthKind.basic) ...[
              const SizedBox(height: 12),
              NouveauTextField(
                key: const ValueKey('opds_user_field'),
                controller: _userController,
                enabled: !busy,
                autocorrect: false,
                enableSuggestions: false,
                keyboardType: TextInputType.text,
                textInputAction: TextInputAction.next,
                label: context.tr('用户名', 'Username'),
              ),
            ],
            if (_authKind != OpdsAuthKind.none) ...[
              const SizedBox(height: 12),
              NouveauTextField(
                key: const ValueKey('opds_secret_field'),
                fieldKey: const ValueKey('opds_secret_input'),
                controller: _secretController,
                enabled: !busy,
                sensitive: true,
                obscureText: _obscureSecret,
                keyboardType: TextInputType.text,
                textInputAction: TextInputAction.done,
                label: _authKind == OpdsAuthKind.basic
                    ? context.tr('密码', 'Password')
                    : context.tr('Bearer 令牌', 'Bearer token'),
                hint: _authKind == OpdsAuthKind.basic
                    ? context.tr('粘贴或输入密码', 'Enter password')
                    : context.tr('粘贴 Bearer 令牌', 'Paste bearer token'),
                error: _authError,
                onSubmitted: (_) => _submit(),
                suffixIcon: NouveauIconButton(
                  size: NouveauControlSize.compact,
                  tooltip: _obscureSecret
                      ? context.tr('显示凭据', 'Show secret')
                      : context.tr('隐藏凭据', 'Hide secret'),
                  icon: Icon(
                    _obscureSecret
                        ? Icons.visibility_outlined
                        : Icons.visibility_off_outlined,
                  ),
                  onPressed: busy
                      ? null
                      : () => setState(() => _obscureSecret = !_obscureSecret),
                ),
              ),
            ],
            const SizedBox(height: 8),
            Text(
              context.tr(
                '凭据经系统安全通道加密并按源地址隔离；携带认证头时不跟随重定向。',
                'Credentials are encrypted via platform storage and isolated per origin. Redirects are blocked when auth headers are attached.',
              ),
              style: Theme.of(context).textTheme.helpParagraph?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
            if (_formError != null) ...[
              const SizedBox(height: 10),
              NouveauFormMessage.error(_formError!),
            ],
          ],
        ),
      ),
    );
  }
}
