import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shiori/core/share/shiori_share.dart';
import 'package:shiori/data/reading/cbz_archive.dart';
import 'package:shiori/data/reading/epub_archive.dart';
import 'package:shiori/data/reading/komga_client.dart';
import 'package:shiori/data/reading/komga_store.dart';
import 'package:shiori/data/reading/reading_tracker_target.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/l10n/localized_error.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/reading/cbz_reader_screen.dart';
import 'package:shiori/ui/reading/epub_reader_screen.dart';
import 'package:shiori/ui/widgets/shiori_toast.dart';
import 'package:shiori_ui/shiori_ui.dart';

/// Factory used to build a [KomgaClient] for a verified server origin and key.
typedef KomgaClientFactory =
    KomgaClient Function(KomgaOrigin origin, String apiKey);

/// Opens an external reader or file link with user feedback.
typedef KomgaLinkOpener =
    Future<bool> Function(BuildContext context, String url);

String _originErrorText(
  BuildContext context,
  KomgaOriginError error,
) => switch (error) {
  KomgaOriginError.empty => context.tr(
    '请输入 Komga 服务器地址',
    'Enter your Komga server URL',
  ),
  KomgaOriginError.invalidScheme => context.tr(
    '仅支持 https://（本机或局域网可使用 http://）',
    'Use https:// (or http:// on localhost and private LAN only)',
  ),
  KomgaOriginError.credentialsInUrl => context.tr(
    '地址中不能包含用户名或密码，请使用 API Key 连接',
    'Do not put usernames or passwords in the URL. Use an API key instead.',
  ),
  KomgaOriginError.queryOrFragmentNotAllowed => context.tr(
    '服务器地址不能包含查询参数或锚点',
    'Server URL cannot include query parameters or fragments',
  ),
  KomgaOriginError.invalidPath => context.tr(
    '请输入不含子路径的服务器根地址，例如 https://komga.example.com',
    'Enter the root server origin without a subpath, e.g. https://komga.example.com',
  ),
  KomgaOriginError.remoteHttpNotAllowed => context.tr(
    '远程服务器必须使用 https://；http:// 仅限 localhost、127.0.0.1、::1 和内网 IP',
    'Remote servers require https://. Plain http:// is limited to localhost, 127.0.0.1, ::1 and private LAN IPs.',
  ),
  KomgaOriginError.invalidUrl => context.tr(
    '服务器地址格式无效',
    'Enter a valid server URL',
  ),
};

String _komgaErrorText(BuildContext context, KomgaException error) =>
    switch (error.kind) {
      KomgaErrorKind.unauthorized => context.tr(
        'API Key 无效或已过期，请检查服务器设置',
        'API key rejected or expired. Check your server settings.',
      ),
      KomgaErrorKind.forbidden => context.tr(
        '当前账号没有访问此内容的权限',
        'This account does not have permission for this item.',
      ),
      KomgaErrorKind.notFound => context.tr(
        '未找到对应的系列或单册',
        'The requested series or volume was not found.',
      ),
      KomgaErrorKind.rateLimited =>
        error.retryAfterSeconds != null && error.retryAfterSeconds! > 0
            ? context.tr(
                '请求过于频繁，请 ${error.retryAfterSeconds} 秒后重试',
                'Too many requests. Retry in ${error.retryAfterSeconds} s.',
              )
            : context.tr(
                '请求过于频繁，请稍后重试',
                'Too many requests. Please try again later.',
              ),
      KomgaErrorKind.redirectBlocked => context.tr(
        '服务器返回了重定向，为保护 API Key 已中止请求',
        'Blocked a redirect so your API key is never sent to another host.',
      ),
      KomgaErrorKind.responseTooLarge => context.tr(
        '响应内容超过大小上限，已停止读取',
        'Response exceeded the safety size limit and was stopped.',
      ),
      KomgaErrorKind.cancelled => context.tr('已取消下载', 'Download cancelled'),
      KomgaErrorKind.timeout => context.tr(
        '连接 Komga 超时，请检查网络或地址',
        'Connection timed out. Check your network and server address.',
      ),
      KomgaErrorKind.network => context.tr(
        '无法连接到 Komga 服务器',
        'Could not connect to the Komga server.',
      ),
      KomgaErrorKind.invalidResponse => context.tr(
        '服务器返回了无法识别的数据格式',
        'The server returned an unexpected response.',
      ),
      KomgaErrorKind.invalidInput => context.tr(
        '请求参数无效，请检查输入',
        'Invalid input. Check your URL, API key or search query.',
      ),
      KomgaErrorKind.serverError => context.tr(
        '服务器返回错误（HTTP ${error.statusCode ?? '?'}）',
        'Server returned HTTP ${error.statusCode ?? '?'}.',
      ),
    };

KeyEventResult _handleScrollKey(ScrollController controller, KeyEvent event) {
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

/// Self-hosted Komga library screen: connect with origin validation and
/// `X-API-Key`, inspect roles via `/api/v2/users/me`, search series, and open
/// volumes while keeping per-origin config and resume points isolated.
class KomgaLibraryScreen extends StatefulWidget {
  const KomgaLibraryScreen({
    super.key,
    this.initialQuery = '',
    this.store,
    this.clientFactory,
    this.onOpenUrl,
    this.controller,
    this.trackerTarget,
  });

  final String initialQuery;
  final KomgaStore? store;
  final KomgaClientFactory? clientFactory;
  final KomgaLinkOpener? onOpenUrl;
  final AppController? controller;
  final ReadingTrackerTarget? trackerTarget;

  @override
  State<KomgaLibraryScreen> createState() => _KomgaLibraryScreenState();
}

class _KomgaLibraryScreenState extends State<KomgaLibraryScreen> {
  late final KomgaStore _store = widget.store ?? KomgaStore();
  late final TextEditingController _searchController = TextEditingController(
    text: widget.initialQuery.trim(),
  );
  final ScrollController _scrollController = ScrollController();

  int _generation = 0;
  bool _bootstrapping = true;
  bool _loading = false;

  List<KomgaOrigin> _savedOrigins = const [];
  KomgaOrigin? _origin;
  KomgaClient? _client;
  KomgaUser? _user;
  List<KomgaSeries> _series = const [];
  Map<String, String> _lastBookBySeries = const {};
  String? _errorText;
  bool _hasSearched = false;

  KomgaClient _buildClient(KomgaOrigin origin, String apiKey) =>
      widget.clientFactory?.call(origin, apiKey) ??
      KomgaClient(origin: origin, apiKey: apiKey);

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
    _client?.close();
    _searchController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _restore() async {
    final gen = ++_generation;
    try {
      final origins = await _store.loadSavedOrigins();
      final active = await _store.loadActiveOrigin();
      if (!mounted || gen != _generation) return;
      _savedOrigins = origins;
      if (active == null) {
        setState(() {
          _bootstrapping = false;
          _origin = null;
          _user = null;
        });
        return;
      }
      final key = await _store.loadCredential(active);
      if (!mounted || gen != _generation) return;
      if (key == null) {
        setState(() => _bootstrapping = false);
        return;
      }
      await _activateSession(active, key, gen: gen);
    } on LocalizedStateError catch (error) {
      if (!mounted || gen != _generation) return;
      setState(() {
        _bootstrapping = false;
        _errorText = context.tr(error.message, error.english);
      });
    } on KomgaException catch (error) {
      if (!mounted || gen != _generation) return;
      setState(() {
        _bootstrapping = false;
        _errorText = _komgaErrorText(context, error);
      });
    }
  }

  Future<void> _activateSession(
    KomgaOrigin origin,
    String apiKey, {
    required int gen,
  }) async {
    final nextClient = _buildClient(origin, apiKey);
    try {
      final user = await nextClient.verifyAccount();
      final history = await _store.loadHistory(origin: origin);
      final origins = await _store.loadSavedOrigins();
      if (!mounted || gen != _generation) {
        nextClient.close();
        return;
      }
      _client?.close();
      setState(() {
        _bootstrapping = false;
        _origin = origin;
        _client = nextClient;
        _user = user;
        _savedOrigins = origins;
        _lastBookBySeries = {
          for (final item in history) item.seriesId: item.bookId,
        };
        _series = const [];
        _hasSearched = false;
        _errorText = null;
      });
      await _searchSeries(_searchController.text, force: true);
    } on KomgaException catch (error) {
      nextClient.close();
      if (!mounted || gen != _generation) return;
      setState(() {
        _bootstrapping = false;
        _origin = origin;
        _user = null;
        _errorText = _komgaErrorText(context, error);
      });
    } on LocalizedStateError catch (error) {
      nextClient.close();
      if (!mounted || gen != _generation) return;
      setState(() {
        _bootstrapping = false;
        _errorText = context.tr(error.message, error.english);
      });
    }
  }

  Future<void> _searchSeries(String rawQuery, {bool force = false}) async {
    final client = _client;
    final origin = _origin;
    if (client == null || origin == null) return;
    final query = rawQuery.trim();
    if (!force && query == _searchController.text.trim() && _loading) return;
    final gen = ++_generation;
    setState(() {
      _loading = true;
      _errorText = null;
    });
    try {
      final items = await client.searchSeries(query, size: 20);
      final history = await _store.loadHistory(origin: origin);
      if (!mounted || gen != _generation) return;
      setState(() {
        _loading = false;
        _series = items;
        _lastBookBySeries = {
          for (final item in history) item.seriesId: item.bookId,
        };
        _hasSearched = true;
      });
    } on KomgaException catch (error) {
      if (!mounted || gen != _generation) return;
      setState(() {
        _loading = false;
        _series = const [];
        _hasSearched = true;
        _errorText = _komgaErrorText(context, error);
      });
    }
  }

  Future<void> _switchSavedOrigin(KomgaOrigin target) async {
    final gen = ++_generation;
    setState(() {
      _loading = true;
      _errorText = null;
    });
    try {
      final key = await _store.loadCredential(target);
      if (!mounted || gen != _generation) return;
      if (key == null) {
        setState(() => _loading = false);
        return;
      }
      await _store.setActiveOrigin(target);
      await _activateSession(target, key, gen: gen);
      if (mounted && gen == _generation) {
        setState(() => _loading = false);
      }
    } on LocalizedStateError catch (error) {
      if (!mounted || gen != _generation) return;
      setState(() {
        _loading = false;
        _errorText = context.tr(error.message, error.english);
      });
    }
  }

  Future<void> _openConfigSheet() async {
    final action = await showNouveauModalSheet<_KomgaConfigResult>(
      context: context,
      builder: (_) => _KomgaConfigSheet(
        currentOrigin: _origin,
        savedOrigins: _savedOrigins,
        store: _store,
        clientFactory: _buildClient,
      ),
    );
    if (!mounted || action == null) return;
    switch (action) {
      case _ConnectedResult(:final origin, :final user, :final apiKey):
        final gen = ++_generation;
        final origins = await _store.loadSavedOrigins();
        final history = await _store.loadHistory(origin: origin);
        if (!mounted || gen != _generation) return;
        _client?.close();
        setState(() {
          _origin = origin;
          _client = _buildClient(origin, apiKey);
          _user = user;
          _savedOrigins = origins;
          _lastBookBySeries = {
            for (final item in history) item.seriesId: item.bookId,
          };
          _series = const [];
          _hasSearched = false;
          _errorText = null;
        });
        showSuccessToast(
          context,
          context.tr('已连接 Komga 书库', 'Connected to Komga'),
          icon: Icons.check_rounded,
        );
        await _searchSeries(_searchController.text, force: true);
      case _SwitchedOriginResult(:final origin):
        await _switchSavedOrigin(origin);
      case _ClearedOriginResult(:final origin):
        final gen = ++_generation;
        final remaining = await _store.loadSavedOrigins();
        if (!mounted || gen != _generation) return;
        if (_origin == origin) {
          _client?.close();
          setState(() {
            _client = null;
            _origin = null;
            _user = null;
            _series = const [];
            _lastBookBySeries = const {};
            _savedOrigins = remaining;
            _hasSearched = false;
            _errorText = null;
          });
        } else {
          setState(() => _savedOrigins = remaining);
        }
        showSuccessToast(
          context,
          context.tr('已清除该服务器凭据与记录', 'Server credentials and history cleared'),
          icon: Icons.delete_outline_rounded,
        );
    }
  }

  Future<void> _openVolumes(KomgaSeries series) async {
    final client = _client;
    final origin = _origin;
    final user = _user;
    if (client == null || origin == null || user == null) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => KomgaVolumesScreen(
          origin: origin,
          client: client,
          user: user,
          series: series,
          store: _store,
          onOpenUrl: _openUrl,
          controller: widget.controller,
          trackerTarget: widget.trackerTarget,
        ),
      ),
    );
    if (!mounted || _origin != origin) return;
    final history = await _store.loadHistory(origin: origin);
    if (!mounted || _origin != origin) return;
    setState(() {
      _lastBookBySeries = {
        for (final item in history) item.seriesId: item.bookId,
      };
    });
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.nouveau;
    final scheme = palette.scheme;
    final type = Theme.of(context).textTheme;
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final connected = _origin != null && _client != null && _user != null;

    return NouveauPage(
      appBar: NouveauAppBar(
        solid: true,
        title: Text(context.tr('Komga 书库', 'Komga library')),
        actions: [
          NouveauIconButton(
            tooltip: context.tr('服务器设置', 'Server settings'),
            icon: const Icon(Icons.settings_outlined),
            onPressed: _openConfigSheet,
          ),
        ],
      ),
      body: Focus(
        autofocus: true,
        onKeyEvent: (_, event) => _handleScrollKey(_scrollController, event),
        child: CustomScrollView(
          controller: _scrollController,
          slivers: [
            if (_bootstrapping)
              SliverFillRemaining(
                hasScrollBody: false,
                child: Padding(
                  padding: EdgeInsets.only(bottom: bottomInset),
                  child: const Center(child: NouveauSpinner()),
                ),
              )
            else if (!connected)
              SliverFillRemaining(
                hasScrollBody: false,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 16,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      if (_errorText != null) ...[
                        NouveauNoticeBanner(
                          icon: Icons.error_outline_rounded,
                          iconColor: scheme.error,
                          message: _errorText!,
                        ),
                        const SizedBox(height: 16),
                      ],
                      NouveauCrestEmptyState(
                        title: context.tr(
                          '尚未连接 Komga 书库',
                          'No Komga server connected',
                        ),
                        subtitle: context.tr(
                          '使用服务器地址与 API Key 检索系列、单册和续读记录',
                          'Connect with a server URL and API key to search series and volumes',
                        ),
                        actionLabel: context.tr('连接服务器', 'Connect server'),
                        actionIcon: Icons.dns_outlined,
                        onAction: _openConfigSheet,
                        bottomPadding: bottomInset + 16,
                      ),
                    ],
                  ),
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
                        runSpacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          NouveauChip(
                            label: Text(_origin!.value),
                            avatar: const Icon(Icons.dns_outlined, size: 16),
                          ),
                          NouveauChip(
                            label: Text(
                              _user!.canDownloadFiles
                                  ? context.tr(
                                      '可下载原文件',
                                      'File download allowed',
                                    )
                                  : context.tr('仅网页阅读', 'Web reader only'),
                            ),
                            avatar: Icon(
                              _user!.canDownloadFiles
                                  ? Icons.download_outlined
                                  : Icons.menu_book_outlined,
                              size: 16,
                            ),
                          ),
                        ],
                      ),
                      if (_origin!.isLocalHttp) ...[
                        const SizedBox(height: 10),
                        NouveauNoticeBanner(
                          icon: Icons.lan_outlined,
                          iconColor: palette.brassInk,
                          message: context.tr(
                            '当前为局域网 HTTP 连接，API Key 仅通过请求头发送至本机或内网地址。',
                            'Connected over local LAN HTTP. Your API key is sent only in the request header.',
                          ),
                        ),
                      ],
                      const SizedBox(height: 12),
                      NouveauSearchBar(
                        controller: _searchController,
                        hintText: context.tr('搜索系列名称', 'Search series'),
                        clearTooltip: context.tr('清空搜索', 'Clear search'),
                        onSubmitted: (value) =>
                            _searchSeries(value, force: true),
                        onClear: () {
                          _searchController.clear();
                          _searchSeries('', force: true);
                        },
                        trailingAction: NouveauIconButton(
                          tooltip: context.tr('搜索', 'Search'),
                          size: NouveauControlSize.compact,
                          icon: const Icon(Icons.search_rounded),
                          onPressed: _loading
                              ? null
                              : () => _searchSeries(
                                  _searchController.text,
                                  force: true,
                                ),
                        ),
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
                    title: context.tr('检索失败', 'Search failed'),
                    subtitle: _errorText,
                    actionLabel: context.tr('重试', 'Retry'),
                    actionIcon: Icons.refresh_rounded,
                    onAction: () =>
                        _searchSeries(_searchController.text, force: true),
                    bottomPadding: bottomInset + 24,
                  ),
                )
              else if (_series.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: NouveauCrestEmptyState(
                    title: _hasSearched
                        ? context.tr('没有匹配的系列', 'No matching series')
                        : context.tr('输入书名开始检索', 'Search for a series'),
                    subtitle: context.tr(
                      '可以更换别名或清空关键词查看全部系列',
                      'Try another title or clear the search to browse series',
                    ),
                    bottomPadding: bottomInset + 24,
                  ),
                )
              else
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(16, 4, 16, bottomInset + 24),
                  sliver: SliverList.separated(
                    itemCount: _series.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 10),
                    itemBuilder: (context, index) {
                      final item = _series[index];
                      final hasResume = _lastBookBySeries.containsKey(item.id);
                      final meta = <String>[
                        context.tr(
                          '${item.booksCount} 册',
                          '${item.booksCount} volumes',
                        ),
                        if (item.publisher.isNotEmpty) item.publisher,
                        if (hasResume) context.tr('有续读记录', 'Resume saved'),
                      ].join(' · ');
                      return NouveauContentPanel(
                        highlighted: hasResume,
                        onTap: () => _openVolumes(item),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            const PrismGlyphBadge(
                              icon: Icons.collections_bookmark_outlined,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    item.displayTitle,
                                    style: type.itemTitle?.copyWith(
                                      color: scheme.onSurface,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    meta,
                                    style: type.metadataValue?.copyWith(
                                      color: scheme.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            const Icon(Icons.chevron_right_rounded, size: 18),
                          ],
                        ),
                      );
                    },
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

sealed class _KomgaConfigResult {
  const _KomgaConfigResult();
}

class _ConnectedResult extends _KomgaConfigResult {
  const _ConnectedResult({
    required this.origin,
    required this.user,
    required this.apiKey,
  });

  final KomgaOrigin origin;
  final KomgaUser user;
  final String apiKey;
}

class _SwitchedOriginResult extends _KomgaConfigResult {
  const _SwitchedOriginResult(this.origin);

  final KomgaOrigin origin;
}

class _ClearedOriginResult extends _KomgaConfigResult {
  const _ClearedOriginResult(this.origin);

  final KomgaOrigin origin;
}

class _KomgaConfigSheet extends StatefulWidget {
  const _KomgaConfigSheet({
    required this.currentOrigin,
    required this.savedOrigins,
    required this.store,
    required this.clientFactory,
  });

  final KomgaOrigin? currentOrigin;
  final List<KomgaOrigin> savedOrigins;
  final KomgaStore store;
  final KomgaClientFactory clientFactory;

  @override
  State<_KomgaConfigSheet> createState() => _KomgaConfigSheetState();
}

class _KomgaConfigSheetState extends State<_KomgaConfigSheet> {
  late final TextEditingController _urlController = TextEditingController(
    text: widget.currentOrigin?.value ?? '',
  );
  final TextEditingController _apiKeyController = TextEditingController();
  bool _obscureKey = true;
  bool _saving = false;
  bool _clearing = false;
  String? _urlError;
  String? _keyError;
  String? _formError;
  bool _isLocalHttp = false;

  @override
  void initState() {
    super.initState();
    _isLocalHttp = widget.currentOrigin?.isLocalHttp ?? false;
    _urlController.addListener(_onUrlChanged);
  }

  @override
  void dispose() {
    _apiKeyController.clear();
    _urlController.removeListener(_onUrlChanged);
    _urlController.dispose();
    _apiKeyController.dispose();
    super.dispose();
  }

  void _onUrlChanged() {
    final check = KomgaOrigin.validate(_urlController.text);
    final nextLocal = check.origin?.isLocalHttp ?? false;
    if (nextLocal != _isLocalHttp || _urlError != null || _formError != null) {
      setState(() {
        _isLocalHttp = nextLocal;
        _urlError = null;
        _formError = null;
      });
    }
  }

  Future<void> _submit() async {
    if (_saving || _clearing) return;
    final parsed = KomgaOrigin.validate(_urlController.text);
    final apiKey = _apiKeyController.text.trim();
    final keyValid = validKomgaApiKey(apiKey);
    if (parsed.origin == null || !keyValid) {
      setState(() {
        _urlError = parsed.error == null
            ? null
            : _originErrorText(context, parsed.error!);
        _keyError = keyValid
            ? null
            : context.tr(
                '请输入有效的 API Key（不含空格或换行）',
                'Enter a valid API key without spaces or line breaks',
              );
        _formError = null;
      });
      return;
    }

    final origin = parsed.origin!;
    setState(() {
      _saving = true;
      _urlError = null;
      _keyError = null;
      _formError = null;
    });

    final probe = widget.clientFactory(origin, apiKey);
    try {
      final user = await probe.verifyAccount();
      await widget.store.saveCredential(origin, apiKey);
      if (!mounted) return;
      _apiKeyController.clear();
      Navigator.of(
        context,
      ).pop(_ConnectedResult(origin: origin, user: user, apiKey: apiKey));
    } on KomgaException catch (error) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _formError = _komgaErrorText(context, error);
      });
    } on LocalizedStateError catch (error) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _formError = context.tr(error.message, error.english);
      });
    } finally {
      probe.close();
    }
  }

  Future<void> _clearCurrent() async {
    final origin = widget.currentOrigin;
    if (origin == null || _saving || _clearing) return;
    final confirmed = await showNouveauConfirmation(
      context: context,
      title: context.tr('清除 Komga 凭据？', 'Clear Komga credentials?'),
      message: context.tr(
        '将删除 ${origin.value} 的 API Key 与该服务器的本地续读记录，不影响其他服务器。',
        'Removes the API key and local resume history for ${origin.value}. Other servers stay untouched.',
      ),
      confirmLabel: context.tr('清除', 'Clear'),
      cancelLabel: context.tr('取消', 'Cancel'),
      icon: Icons.delete_outline_rounded,
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    setState(() {
      _clearing = true;
      _formError = null;
    });
    try {
      await widget.store.clearServer(origin, includeHistory: true);
      if (!mounted) return;
      _apiKeyController.clear();
      Navigator.of(context).pop(_ClearedOriginResult(origin));
    } on LocalizedStateError catch (error) {
      if (!mounted) return;
      setState(() {
        _clearing = false;
        _formError = context.tr(error.message, error.english);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final busy = _saving || _clearing;
    final otherOrigins = [
      for (final item in widget.savedOrigins)
        if (item != widget.currentOrigin) item,
    ];
    return NouveauGlassBottomSheet(
      title: context.tr('连接 Komga 服务器', 'Connect Komga server'),
      titleIcon: Icons.dns_outlined,
      footer: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          NouveauButton(
            label: Text(context.tr('验证并连接', 'Verify and connect')),
            icon: const Icon(Icons.verified_user_outlined),
            loading: _saving,
            loadingLabel: context.tr('正在验证权限', 'Verifying access'),
            onPressed: busy ? null : _submit,
          ),
          if (widget.currentOrigin != null) ...[
            const SizedBox(height: 8),
            NouveauButton(
              variant: NouveauButtonVariant.outlined,
              destructive: true,
              loading: _clearing,
              loadingLabel: context.tr('正在清除', 'Clearing'),
              label: Text(context.tr('清除当前服务器凭据', 'Clear credentials')),
              icon: const Icon(Icons.delete_outline_rounded),
              onPressed: busy ? null : _clearCurrent,
            ),
          ],
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (otherOrigins.isNotEmpty) ...[
            Text(
              context.tr('已保存的其他服务器', 'Other saved servers'),
              style: Theme.of(context).textTheme.groupHeading,
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final saved in otherOrigins)
                  NouveauChip.action(
                    label: Text(saved.value),
                    avatar: const Icon(Icons.swap_horiz_rounded, size: 16),
                    onPressed: busy
                        ? null
                        : () => Navigator.of(
                            context,
                          ).pop(_SwitchedOriginResult(saved)),
                  ),
              ],
            ),
            const SizedBox(height: 14),
            const NouveauDivider(),
            const SizedBox(height: 14),
          ],
          NouveauTextField(
            key: const ValueKey('komga_url_field'),
            fieldKey: const ValueKey('komga_url_input'),
            controller: _urlController,
            enabled: !busy,
            autocorrect: false,
            enableSuggestions: false,
            keyboardType: TextInputType.url,
            textInputAction: TextInputAction.next,
            label: context.tr('服务器地址', 'Server URL'),
            hint: 'https://komga.example.com',
            error: _urlError,
          ),
          if (_isLocalHttp) ...[
            const SizedBox(height: 10),
            NouveauNoticeBanner(
              icon: Icons.lan_outlined,
              iconColor: context.nouveau.brassInk,
              message: context.tr(
                '检测到局域网 HTTP 地址。明文 HTTP 仅限本机或内网 IP，API Key 将通过 X-API-Key 请求头发送。',
                'Local LAN HTTP detected. Plain HTTP is limited to localhost and private IPs. Your API key is sent via the X-API-Key header.',
              ),
            ),
          ],
          const SizedBox(height: 12),
          NouveauTextField(
            key: const ValueKey('komga_api_key_field'),
            fieldKey: const ValueKey('komga_api_key_input'),
            controller: _apiKeyController,
            enabled: !busy,
            sensitive: true,
            obscureText: _obscureKey,
            keyboardType: TextInputType.text,
            textInputAction: TextInputAction.done,
            label: context.tr('API Key', 'API key'),
            hint: context.tr('粘贴 Komga API Key', 'Paste your Komga API key'),
            error: _keyError,
            onSubmitted: (_) => _submit(),
            onChanged: (_) {
              if (_keyError != null || _formError != null) {
                setState(() {
                  _keyError = null;
                  _formError = null;
                });
              }
            },
            suffixIcon: NouveauIconButton(
              size: NouveauControlSize.compact,
              tooltip: _obscureKey
                  ? context.tr('显示 API Key', 'Show API key')
                  : context.tr('隐藏 API Key', 'Hide API key'),
              icon: Icon(
                _obscureKey
                    ? Icons.visibility_outlined
                    : Icons.visibility_off_outlined,
              ),
              onPressed: busy
                  ? null
                  : () => setState(() => _obscureKey = !_obscureKey),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            context.tr(
              '仅通过 X-API-Key 请求头认证，不跟随重定向，且按服务器源地址隔离保存。',
              'Authenticates via X-API-Key header, blocks redirects, and isolates saved data per server origin.',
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
    );
  }
}

/// Lists volumes inside one Komga series, highlights the last-opened volume for
/// `(origin, series.id)`, and gates raw download links on `FILE_DOWNLOAD`.
class KomgaVolumesScreen extends StatefulWidget {
  const KomgaVolumesScreen({
    super.key,
    required this.origin,
    required this.client,
    required this.user,
    required this.series,
    required this.store,
    required this.onOpenUrl,
    this.controller,
    this.trackerTarget,
  });

  final KomgaOrigin origin;
  final KomgaClient client;
  final KomgaUser user;
  final KomgaSeries series;
  final KomgaStore store;
  final KomgaLinkOpener onOpenUrl;
  final AppController? controller;
  final ReadingTrackerTarget? trackerTarget;

  @override
  State<KomgaVolumesScreen> createState() => _KomgaVolumesScreenState();
}

class _KomgaVolumesScreenState extends State<KomgaVolumesScreen> {
  final ScrollController _scrollController = ScrollController();
  bool _loading = true;
  bool _downloading = false;
  int _downloadedBytes = 0;
  int? _downloadTotalBytes;
  String _downloadingTitle = '';
  KomgaCancelToken? _downloadToken;
  List<KomgaBook> _books = const [];
  String? _lastBookId;
  String? _errorText;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _generation++;
    _downloadToken?.cancel();
    _scrollController.dispose();
    super.dispose();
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

  Future<void> _load() async {
    final gen = ++_generation;
    setState(() {
      _loading = true;
      _errorText = null;
    });
    try {
      final books = await widget.client.listBooks(widget.series.id, size: 50);
      final last = await widget.store.lastOpenedBookId(
        widget.origin,
        widget.series.id,
      );
      if (!mounted || gen != _generation) return;
      setState(() {
        _loading = false;
        _books = books;
        _lastBookId = last;
      });
    } on KomgaException catch (error) {
      if (!mounted || gen != _generation) return;
      setState(() {
        _loading = false;
        _errorText = _komgaErrorText(context, error);
      });
    }
  }

  Future<void> _openBook(KomgaBook book) async {
    final url = widget.client.webReaderUrl(book.id);
    await widget.store.recordLastOpened(
      origin: widget.origin,
      seriesId: widget.series.id,
      bookId: book.id,
      bookLabel: book.displayTitle,
    );
    if (!mounted) return;
    setState(() => _lastBookId = book.id);
    await widget.onOpenUrl(context, url);
  }

  Future<void> _readInApp(KomgaBook book) async {
    if (!widget.user.canDownloadFiles || !book.canReadInApp || _downloading) {
      return;
    }
    final token = KomgaCancelToken();
    final gen = _generation;
    setState(() {
      _downloading = true;
      _downloadedBytes = 0;
      _downloadTotalBytes = null;
      _downloadingTitle = book.displayTitle;
      _downloadToken = token;
    });

    try {
      final isEpub = book.isEpub;
      final payload = await widget.client.downloadBookBytes(
        book.id,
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
      await widget.store.recordLastOpened(
        origin: widget.origin,
        seriesId: widget.series.id,
        bookId: book.id,
        bookLabel: book.displayTitle,
      );
      if (!mounted || gen != _generation) return;
      setState(() {
        _downloading = false;
        _downloadToken = null;
        _lastBookId = book.id;
      });
      final refinedTarget = widget.trackerTarget?.inferFrom(
        titleText: book.displayTitle,
        filename: book.name,
        numberLabel: book.numberLabel.isNotEmpty
            ? book.numberLabel
            : book.number?.toString(),
        sourceLabel: book.displayTitle,
      );
      final lowerType = payload.contentType.toLowerCase();
      if (isEpub || lowerType.contains('epub')) {
        await Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => EpubReaderScreen(
              initialBytes: payload.bytes,
              controller: widget.controller,
              trackerTarget: refinedTarget,
            ),
          ),
        );
      } else {
        final archive = CbzArchive.fromBytes(
          payload.bytes,
          label: book.displayTitle,
        );
        if (!mounted) return;
        await Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => CbzReaderScreen(
              title: book.displayTitle,
              initialArchive: archive,
              controller: widget.controller,
              trackerTarget: refinedTarget,
            ),
          ),
        );
      }
    } on KomgaException catch (error) {
      if (!mounted || gen != _generation) return;
      setState(() {
        _downloading = false;
        _downloadToken = null;
      });
      if (error.kind != KomgaErrorKind.cancelled) {
        showErrorToast(context, _komgaErrorText(context, error));
      } else {
        showSuccessToast(
          context,
          _komgaErrorText(context, error),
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

  Future<void> _clearSeriesHistory() async {
    final confirmed = await showNouveauConfirmation(
      context: context,
      title: context.tr('清除续读记录？', 'Clear resume record?'),
      message: context.tr(
        '仅清除本系列在 ${widget.origin.value} 的本地续读标记。',
        'Clears only the local resume marker for this series on ${widget.origin.value}.',
      ),
      confirmLabel: context.tr('清除', 'Clear'),
      cancelLabel: context.tr('取消', 'Cancel'),
      icon: Icons.history_rounded,
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    await widget.store.clearHistory(
      origin: widget.origin,
      seriesId: widget.series.id,
    );
    if (!mounted) return;
    setState(() => _lastBookId = null);
    showSuccessToast(
      context,
      context.tr('已清除本系列续读记录', 'Series resume record cleared'),
      icon: Icons.check_rounded,
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final type = Theme.of(context).textTheme;
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final resumeBook = _lastBookId == null
        ? null
        : _books.where((item) => item.id == _lastBookId).firstOrNull;

    return NouveauPage(
      appBar: NouveauAppBar(
        solid: true,
        title: Text(widget.series.displayTitle),
        actions: [
          if (_lastBookId != null)
            NouveauIconButton(
              tooltip: context.tr('清除续读记录', 'Clear resume record'),
              icon: const Icon(Icons.history_toggle_off_rounded),
              onPressed: _clearSeriesHistory,
            ),
        ],
      ),
      body: Focus(
        autofocus: true,
        onKeyEvent: (_, event) => _handleScrollKey(_scrollController, event),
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
                  title: context.tr('加载单册失败', 'Could not load volumes'),
                  subtitle: _errorText,
                  actionLabel: context.tr('重试', 'Retry'),
                  actionIcon: Icons.refresh_rounded,
                  onAction: _load,
                  bottomPadding: bottomInset + 24,
                ),
              )
            else if (_books.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: NouveauCrestEmptyState(
                  title: context.tr('系列下暂无单册', 'No volumes found'),
                  bottomPadding: bottomInset + 24,
                ),
              )
            else ...[
              if (resumeBook != null)
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                  sliver: SliverToBoxAdapter(
                    child: NouveauNoticeBanner(
                      icon: Icons.bookmark_added_outlined,
                      title: context.tr('上次打开', 'Last opened'),
                      message: resumeBook.displayTitle,
                      actionLabel: context.tr('继续', 'Resume'),
                      onTap: () => _openBook(resumeBook),
                    ),
                  ),
                ),
              SliverPadding(
                padding: EdgeInsets.fromLTRB(16, 12, 16, bottomInset + 24),
                sliver: SliverList.separated(
                  itemCount: _books.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 12),
                  itemBuilder: (context, index) {
                    final book = _books[index];
                    final isResume = book.id == _lastBookId;
                    final progressText = book.completed
                        ? context.tr('已读完', 'Completed')
                        : book.readPage != null &&
                              book.readPage! > 0 &&
                              book.pagesCount > 0
                        ? context.tr(
                            '第 ${book.readPage} / ${book.pagesCount} 页',
                            'Page ${book.readPage} / ${book.pagesCount}',
                          )
                        : book.pagesCount > 0
                        ? context.tr(
                            '共 ${book.pagesCount} 页',
                            '${book.pagesCount} pages',
                          )
                        : '';
                    final downloadUrl = widget.user.canDownloadFiles
                        ? widget.client.fileDownloadUrl(book.id)
                        : null;
                    final canReadInApp =
                        widget.user.canDownloadFiles && book.canReadInApp;

                    return NouveauContentPanel(
                      highlighted: isResume,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              if (book.numberLabel.isNotEmpty)
                                Text(
                                  '#${book.numberLabel}',
                                  style: type.metadataLabel?.copyWith(
                                    color: scheme.primary,
                                  ),
                                ),
                              if (book.mediaProfile.isNotEmpty)
                                NouveauChip(
                                  size: NouveauControlSize.compact,
                                  label: Text(book.mediaProfile),
                                ),
                              if (isResume)
                                NouveauChip(
                                  size: NouveauControlSize.compact,
                                  label: Text(context.tr('上次打开', 'Resume')),
                                ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Text(
                            book.displayTitle,
                            style: type.itemTitle?.copyWith(
                              color: scheme.onSurface,
                            ),
                          ),
                          if (progressText.isNotEmpty) ...[
                            const SizedBox(height: 4),
                            Text(
                              progressText,
                              style: type.metadataValue?.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                          if (book.progressFraction != null) ...[
                            const SizedBox(height: 8),
                            NouveauProgressBar(
                              value: book.progressFraction,
                              semanticsLabel: book.displayTitle,
                              semanticsValue: progressText,
                            ),
                          ],
                          const SizedBox(height: 12),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              if (canReadInApp)
                                NouveauButton(
                                  size: NouveauControlSize.compact,
                                  icon: Icon(
                                    book.isEpub
                                        ? Icons.auto_stories_outlined
                                        : Icons.collections_bookmark_outlined,
                                  ),
                                  label: Text(
                                    context.tr('在应用内阅读', 'Read in Shiori'),
                                  ),
                                  onPressed: _downloading
                                      ? null
                                      : () => _readInApp(book),
                                ),
                              NouveauButton(
                                variant: canReadInApp
                                    ? NouveauButtonVariant.outlined
                                    : NouveauButtonVariant.filled,
                                size: NouveauControlSize.compact,
                                icon: const Icon(Icons.open_in_new_rounded),
                                label: Text(context.tr('网页阅读', 'Web reader')),
                                onPressed: () => _openBook(book),
                              ),
                              if (downloadUrl != null)
                                NouveauButton(
                                  variant: NouveauButtonVariant.outlined,
                                  size: NouveauControlSize.compact,
                                  icon: const Icon(Icons.download_outlined),
                                  label: Text(
                                    context.tr('下载原文件', 'Download file'),
                                  ),
                                  onPressed: () =>
                                      widget.onOpenUrl(context, downloadUrl),
                                ),
                            ],
                          ),
                          if (downloadUrl != null) ...[
                            const SizedBox(height: 8),
                            NouveauSelectableText(
                              downloadUrl,
                              role: NouveauTextRole.link,
                            ),
                          ],
                        ],
                      ),
                    );
                  },
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
