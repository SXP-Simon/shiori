part of 'source_settings.dart';

class _SourceReview extends StatefulWidget {
  const _SourceReview({required this.library, required this.input});
  final SourceLibrary library;
  final String input;
  @override
  State<_SourceReview> createState() => _SourceReviewState();
}

class _SourceReviewState extends State<_SourceReview> {
  SourcePreview? _result;
  Object? _failure;
  late String _input = widget.input;
  int _loaded = 0, _total = 0;
  final _selected = <String>{};
  CancelToken? _request;
  bool _saving = false;
  final _filterController = TextEditingController();
  String _filter = '';

  bool _usedMirrorFallback = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _request?.cancel();
    _filterController.dispose();
    super.dispose();
  }

  static List<String> _autoMirrorsFor(String input) => switch (input) {
    kazumiDirectory => const [
      kazumiDirectory,
      kazumiCdnDirectory,
      kazumiFastlyDirectory,
    ],
    kazumiCdnDirectory => const [kazumiCdnDirectory, kazumiFastlyDirectory],
    _ => [input],
  };

  static bool _isNetworkFailure(Object error) =>
      error is SourceFailure &&
      (error.issue == SourceIssue.network ||
          error.issue == SourceIssue.timeout);

  Future<void> _load() async {
    _request?.cancel();
    final token = _request = CancelToken();
    _filterController.clear();
    setState(() {
      _result = null;
      _failure = null;
      _loaded = _total = 0;
      _selected.clear();
      _filter = '';
      _usedMirrorFallback = false;
    });
    final candidates = _autoMirrorsFor(_input);
    Object? lastError;
    for (var i = 0; i < candidates.length; i++) {
      if (!mounted || token.isCancelled) return;
      final url = candidates[i];
      try {
        final result = await widget.library.preview(
          url,
          cancelToken: token,
          progress: (n, total) {
            if (!mounted || token.isCancelled) return;
            setState(() {
              _loaded = n;
              _total = total;
            });
          },
        );
        if (mounted && !token.isCancelled) {
          setState(() {
            _input = url;
            _usedMirrorFallback = i > 0;
            _result = result;
          });
        }
        return;
      } catch (error) {
        lastError = error;
        final canFallback =
            i + 1 < candidates.length &&
            !token.isCancelled &&
            _isNetworkFailure(error);
        if (!canFallback) break;
        if (mounted) {
          setState(() {
            _loaded = _total = 0;
          });
        }
      }
    }
    if (mounted && !token.isCancelled) setState(() => _failure = lastError);
  }

  Future<void> _apply() async {
    if (_saving || _selected.isEmpty) return;
    final selection = _result!.entries
        .where((e) => _selected.contains(e.slot))
        .toList();
    setState(() => _saving = true);
    try {
      await widget.library.install(selection);
      if (mounted && ModalRoute.isCurrentOf(context) == true) {
        Navigator.of(context).pop(selection.length);
      }
    } catch (error) {
      if (!mounted) return;
      setState(() => _saving = false);
      showErrorToast(context, _error(context, error));
    }
  }

  Widget _pending(BuildContext context) => ListView(
    padding: _padding,
    children: [
      Row(
        children: [
          _total == 0
              ? _sourceSpinner(context, Icons.radar_rounded)
              : Icon(
                  Icons.rule_rounded,
                  size: 20,
                  color: context.nouveau.accentInk,
                ),
          Expanded(
            child: _Guide(
              _total > 0
                  ? context.tr(
                      '正在检查规则 $_loaded / $_total',
                      'Checking rules $_loaded / $_total',
                    )
                  : context.tr('正在读取目录…', 'Reading directory…'),
            ),
          ),
        ],
      ),
      SizedBox(
        height: 4,
        child: _total == 0
            ? null
            : LinearProgressIndicator(value: _loaded / _total),
      ),
      const SizedBox(height: 14),
      const _LoadingRows(),
    ],
  );

  Widget _retry(BuildContext context) {
    final mirrors = switch (_input) {
      kazumiDirectory => const [kazumiCdnDirectory, kazumiFastlyDirectory],
      kazumiCdnDirectory => const [kazumiFastlyDirectory, kazumiDirectory],
      kazumiFastlyDirectory => const [kazumiCdnDirectory, kazumiDirectory],
      _ => const <String>[],
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        NouveauVineButton(
          label: context.tr('重试', 'Retry'),
          icon: Icons.refresh_rounded,
          onPressed: _load,
        ),
        for (final mirror in mirrors)
          TextButton.icon(
            onPressed: () {
              _input = mirror;
              _load();
            },
            icon: const Icon(Icons.swap_horiz_rounded),
            label: Text(switch (mirror) {
              kazumiCdnDirectory => context.tr(
                '通过 jsDelivr 浏览',
                'Browse via jsDelivr',
              ),
              kazumiFastlyDirectory => context.tr(
                '通过 Fastly 镜像浏览',
                'Browse via Fastly mirror',
              ),
              _ => context.tr('通过 GitHub 浏览', 'Browse via GitHub'),
            }),
          ),
      ],
    );
  }

  Widget _problem(BuildContext context, Object error) => ListView(
    padding: _padding,
    children: [
      _Guide(_error(context, error)),
      _Guide(
        context.tr(
          '现有订阅未改变。可以重试或换一个可信的目录。',
          'Your sources have not changed. Retry or choose another trusted catalog.',
        ),
      ),
      _retry(context),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final result = _result;
    final stored = {for (final e in widget.library.entries) e.slot: e};
    final rows =
        result?.entries
            .where(
              (e) =>
                  _filter.isEmpty ||
                  e.name.toLowerCase().contains(_filter) ||
                  e.domains.any((domain) => domain.contains(_filter)),
            )
            .toList() ??
        const <SourceEntry>[];
    bool installed(SourceEntry e) =>
        stored[e.slot]?.revision == e.revision &&
        stored[e.slot]?.directory == e.directory;
    bool newHost(SourceEntry e) =>
        stored[e.slot]?.domains.containsAll(e.domains) == false;
    final eligible = rows
        .where((e) => !installed(e) && !newHost(e))
        .map((e) => e.slot)
        .toSet();
    final all = _selected.containsAll(eligible);
    final newCount = _selected.where((key) => !stored.containsKey(key)).length;
    final total = _selected.length;
    final excess = newCount + stored.length - SourceLibrary.maxSources;
    return _SourcePage(
      title: context.tr('确认播放源', 'Review sources'),
      footer: result == null || result.entries.isEmpty
          ? null
          : NouveauVineButton(
              label: excess > 0
                  ? context.tr('已达上限，请少选 $excess 项', 'Choose $excess fewer')
                  : total == 0
                  ? context.tr('请选择播放源', 'Select sources')
                  : newCount == 0
                  ? context.tr('更新 $total 项', 'Update $total')
                  : newCount != total
                  ? context.tr(
                      '新增并启用 $newCount 项，更新 ${total - newCount} 项',
                      'Enable $newCount new · Update ${total - newCount}',
                    )
                  : context.tr('添加并启用 $total 项', 'Add and enable $total'),
              icon: Icons.check_rounded,
              onPressed: total == 0 || _saving || excess > 0 ? null : _apply,
            ),
      body: _failure != null
          ? _problem(context, _failure!)
          : result == null
          ? _pending(context)
          : ListView(
              padding: _padding,
              children: [
                if (result.origin case final Uri origin)
                  PrismGroupedCard(
                    children: [
                      PrismListRow(
                        titleMaxLines: null,
                        subtitleMaxLines: null,
                        leading: _usedMirrorFallback
                            ? const KazumiGlyphBadge(cdn: true)
                            : const PrismGlyphBadge(icon: Icons.public_rounded),
                        title: origin.host,
                        subtitle: _usedMirrorFallback
                            ? context.tr(
                                'GitHub 直连超时，已自动切换至国内镜像 · ${origin.path}',
                                'Switched to CDN mirror automatically · ${origin.path}',
                              )
                            : origin.path,
                      ),
                    ],
                  ),
                _Guide(
                  context.tr(
                    '两个模式共用订阅。站点可见番名和选集请求，网页播放时还可能使用站点 Cookie。Shiori 不会发送 Bangumi 或 AniList 令牌。只勾选你信任且有权使用的站点。',
                    'Both modes share subscriptions. Sites see searches and episode requests, and web pages may use site cookies. Shiori keeps your Bangumi and AniList tokens private. Choose only trusted sites you may use.',
                  ),
                ),
                if (result.entries.isEmpty) _retry(context),
                if (result.entries.length > 6)
                  TextField(
                    controller: _filterController,
                    onChanged: (s) =>
                        setState(() => _filter = s.trim().toLowerCase()),
                    decoration: InputDecoration(
                      prefixIcon: const Icon(Icons.search_rounded),
                      hintText: context.tr(
                        '按名称或域名筛选',
                        'Filter by name or host',
                      ),
                      suffixIcon: _filter.isNotEmpty
                          ? IconButton(
                              tooltip: context.tr('清空', 'Clear'),
                              icon: const Icon(Icons.close_rounded),
                              onPressed: () {
                                _filterController.clear();
                                setState(() => _filter = '');
                              },
                            )
                          : null,
                    ),
                  ),
                const SizedBox(height: 8),
                if (result.entries.isNotEmpty)
                  PrismGroupedCard(
                    header: PrismSectionHeader(
                      title: context.tr('可用规则', 'Supported rules'),
                      badge: '${rows.length}',
                      trailing: eligible.isEmpty
                          ? null
                          : TextButton(
                              onPressed: _saving
                                  ? null
                                  : () => setState(() {
                                      if (all) {
                                        _selected.removeAll(
                                          rows.map((e) => e.slot),
                                        );
                                      } else {
                                        _selected.addAll(eligible);
                                      }
                                    }),
                              child: Text(
                                all
                                    ? context.tr('取消全选', 'Deselect all')
                                    : context.tr('全选', 'Select all'),
                              ),
                            ),
                    ),
                    children: [
                      if (rows.isEmpty)
                        _Guide(context.tr('没有匹配的站点', 'No matching sites')),
                      for (final e in rows)
                        Material(
                          type: MaterialType.transparency,
                          child: CheckboxListTile(
                            value: installed(e) || _selected.contains(e.slot),
                            onChanged: installed(e) || _saving
                                ? null
                                : (v) => setState(() {
                                    if (v == true) {
                                      _selected.add(e.slot);
                                    } else {
                                      _selected.remove(e.slot);
                                    }
                                  }),
                            title: Text('${e.name} · v${e.version}'),
                            subtitle: Text(
                              [
                                ?_tierBadge(e),
                                e.domains.join(' · '),
                                _kind(e),
                                if (installed(e))
                                  context.tr('已添加', 'Installed')
                                else if (newHost(e))
                                  context.tr(
                                    '域名已变更，请单独确认',
                                    'New host. Review separately.',
                                  )
                                else if (stored[e.slot]?.revision == e.revision)
                                  context.tr('切换订阅地址', 'Switch mirror')
                                else if (stored.containsKey(e.slot))
                                  context.tr('更新', 'Update'),
                              ].join('  ·  '),
                            ),
                          ),
                        ),
                    ],
                  ),
                if (result.entries.isNotEmpty)
                  _Guide(
                    context.tr(
                      '规则可导入不代表内容可播放。需要验证或动态加载时，可手动在浏览器中查看原网页。',
                      'A supported rule does not guarantee playback. You can open pages that require verification or scripts in a browser.',
                    ),
                  ),
                if (result.skipped.isNotEmpty) ...[
                  const SizedBox(height: 20),
                  PrismGroupedCard(
                    header: PrismSectionHeader(
                      title: context.tr('已跳过', 'Skipped'),
                      badge: '${result.skipped.length}',
                    ),
                    children: [
                      for (final entry in result.skipped.entries)
                        PrismListRow(
                          title: entry.key,
                          subtitle: _error(context, entry.value),
                          leading: const PrismGlyphBadge(
                            icon: Icons.info_outline_rounded,
                          ),
                        ),
                    ],
                  ),
                  _Guide(
                    context.tr(
                      '未完整获取或暂不兼容的项目不会覆盖旧版。',
                      'Unavailable or incompatible entries will not replace existing rules.',
                    ),
                  ),
                ],
              ],
            ),
    );
  }
}
