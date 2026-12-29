part of 'source_settings.dart';

Widget _sourceSpinner(BuildContext context, IconData icon) =>
    NouveauCinemaSpinner(
      size: 20,
      icon: icon,
      color: context.nouveau.accentInk,
    );

/// The same one-source search is used for diagnostics and explicit title
/// corrections. Diagnostics never attach a hit to a title.
class SourceMatchScreen extends StatefulWidget {
  const SourceMatchScreen({
    super.key,
    required this.library,
    this.titles = const [],
    this.subjectKey,
    this.initialSourceId,
  });

  final SourceLibrary library;
  final List<String> titles;
  final String? subjectKey;
  final String? initialSourceId;
  @override
  State<SourceMatchScreen> createState() => _SourceMatchScreenState();
}

class _SourceMatchScreenState extends State<SourceMatchScreen> {
  late final _query = TextEditingController(
    text: widget.titles.firstOrNull ?? '',
  );
  String? _source;
  String _keyword = '';
  List<SourceHit>? _hits;
  Object? _failure;
  SourceHit? _hit;
  List<SourceRoad>? _roads;
  Object? _mediaFailure;
  String? _resolved;
  CancelToken? _request;
  SourceRoad? _probing;

  @override
  void initState() {
    super.initState();
    _source = widget.initialSourceId;
  }

  @override
  void dispose() {
    _query.dispose();
    _request?.cancel();
    super.dispose();
  }

  void _cancel() {
    _request?.cancel();
    _request = null;
    _probing = null;
  }

  void _collapse() {
    _cancel();
    _hit = null;
    _roads = null;
    _resolved = null;
    _mediaFailure = null;
    _failure = null;
  }

  void _reset() {
    _collapse();
    _hits = null;
  }

  Future<void> _search(String id) async {
    final keyword = _query.text.trim();
    if (keyword.isEmpty) return;
    FocusScope.of(context).unfocus();
    final token = CancelToken();
    setState(() {
      _reset();
      _source = id;
      _keyword = keyword;
      _request = token;
    });
    try {
      final hits = await widget.library.lookup(id, keyword, cancelToken: token);
      if (mounted && !token.isCancelled) setState(() => _hits = hits);
    } catch (error) {
      if (mounted && !token.isCancelled) setState(() => _failure = error);
    } finally {
      if (mounted && !token.isCancelled) setState(() => _request = null);
    }
  }

  Future<void> _check(SourceHit hit) async {
    final token = CancelToken();
    setState(() {
      _collapse();
      _request = token;
      _hit = hit;
    });
    try {
      final result = await widget.library.inspect(hit, cancelToken: token);
      final roads = result.where((r) => r.episodes.isNotEmpty).toList();
      if (roads.isEmpty) throw const SourceFailure(SourceIssue.missing);
      if (mounted && !token.isCancelled) setState(() => _roads = roads);
    } catch (error) {
      if (mounted && !token.isCancelled) setState(() => _failure = error);
    } finally {
      if (mounted && !token.isCancelled) setState(() => _request = null);
    }
  }

  Future<void> _probe(SourceRoad road, int number) async {
    final token = CancelToken();
    setState(() {
      _cancel();
      _request = token;
      _probing = road;
      _mediaFailure = null;
      _resolved = null;
    });
    try {
      final media = await widget.library.resolve(
        road,
        number,
        cancelToken: token,
      );
      if (mounted && !token.isCancelled) {
        setState(
          () => _resolved =
              '${road.name} · $number · ${Uri.parse(media.m3u8Url).host}',
        );
      }
    } catch (error) {
      if (mounted && !token.isCancelled) setState(() => _mediaFailure = error);
    } finally {
      if (mounted && !token.isCancelled) {
        setState(() {
          _request = null;
          _probing = null;
        });
      }
    }
  }

  Future<void> _bind() async {
    final selected = _hit;
    final subject = widget.subjectKey;
    if (subject == null || selected == null || _roads?.isNotEmpty != true) {
      return;
    }
    try {
      await widget.library.match(subject, _keyword, selected);
      if (mounted &&
          _hit == selected &&
          ModalRoute.isCurrentOf(context) == true) {
        showSuccessToast(
          context,
          context.tr('已保存片源匹配', 'Source match saved'),
          icon: Icons.link_rounded,
        );
        Navigator.pop(context);
      }
    } catch (error) {
      if (mounted && _hit == selected) {
        showErrorToast(context, _error(context, error));
      }
    }
  }

  Widget _line(SourceRoad road) {
    final numbers = road.episodes.keys.toList()..sort();
    final episodesText =
        numbers.take(8).join(' · ') + (numbers.length > 8 ? ' …' : '');
    final tierLabel = road.tier == null
        ? null
        : road.demoted
        ? '${formatSourceTier(road.tier!)} (${context.tr('降权', 'Demoted')})'
        : formatSourceTier(road.tier!);
    final label = tierLabel == null
        ? episodesText
        : '$tierLabel  ·  $episodesText';
    final pending = _probing == road;
    return PrismListRow(
      titleMaxLines: null,
      subtitleMaxLines: null,
      title: road.name,
      subtitle: label,
      trailing: TextButton.icon(
        onPressed: pending
            ? () => setState(_cancel)
            : _request == null
            ? () => _probe(road, numbers.first)
            : null,
        icon: pending
            ? _sourceSpinner(context, Icons.link_rounded)
            : const Icon(Icons.link_rounded, size: 20),
        label: IndexedStack(
          index: pending ? 1 : 0,
          alignment: Alignment.center,
          children: [
            Text(context.tr('试解析', 'Check link')),
            Text(context.tr('取消', 'Cancel')),
          ],
        ),
      ),
    );
  }

  Widget _details() {
    final roads = _roads;
    if (_failure != null) return _Guide(_error(context, _failure!));
    if (roads == null) return const _LoadingRows();
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 2, 8, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final road in roads) _line(road),
          if (_mediaFailure != null)
            _Guide(_error(context, _mediaFailure!))
          else if (_resolved != null)
            _Guide(context.tr('已找到链接 · $_resolved', 'Link found · $_resolved'))
          else
            _Guide(
              context.tr(
                '试解析仅检查首个可用集号的链接，不代表已成功播放。',
                'Checks the first listed link. Playback is not tested.',
              ),
            ),
          if (widget.subjectKey != null)
            NouveauVineButton(
              label: context.tr('使用这个条目', 'Use this title'),
              onPressed: _request == null ? _bind : null,
              icon: Icons.link_rounded,
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.library,
    builder: (context, _) {
      final available = widget.library.entries.where((e) => e.enabled).toList();
      final entry =
          available.where((e) => e.id == _source).firstOrNull ??
          available.firstOrNull;
      final subject = widget.subjectKey;
      final saved = entry == null || subject == null
          ? null
          : widget.library.matchFor(entry.id, subject);
      final current = entry?.id == _source;
      final hits = current ? _hits : null;
      final searching = current && hits == null && _request != null;
      final inspecting = _request != null && _roads == null ? _hit : null;
      return _SourcePage(
        title: subject == null
            ? context.tr('测试播放源', 'Check source')
            : context.tr('校正番名', 'Match titles'),
        body: ListView(
          padding: _padding,
          children: [
            if (entry == null)
              SourceSetupCard(library: widget.library)
            else ...[
              PrismGroupedCard(
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 8,
                    ),
                    child: Row(
                      children: [
                        const PrismGlyphBadge(icon: Icons.dns_rounded),
                        const SizedBox(width: 12),
                        Expanded(
                          child: DropdownButtonHideUnderline(
                            child: DropdownButton<String>(
                              isExpanded: true,
                              value: entry.id,
                              style: Theme.of(context).textTheme.bodyLarge,
                              borderRadius: BorderRadius.circular(16),
                              items: [
                                for (final site in available)
                                  DropdownMenuItem(
                                    value: site.id,
                                    child: Text(
                                      '${site.name} · ${site.base.host}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                              ],
                              onChanged: (s) => setState(() {
                                _reset();
                                _source = s;
                              }),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (saved != null)
                    PrismListRow(
                      title: saved,
                      subtitle: context.tr(
                        '此番在该站点的指定条目',
                        'Saved match for this site',
                      ),
                      trailing: TextButton(
                        onPressed: () => _save(
                          context,
                          widget.library.clearMatch(entry.id, subject!),
                          message: context.tr(
                            '已解除片源匹配',
                            'Source match cleared',
                          ),
                        ),
                        child: Text(context.tr('解除', 'Clear')),
                      ),
                    ),
                ],
              ),
              _Guide(
                subject == null
                    ? context.tr(
                        '只向所选站点发送查询，点击结果可检查选集和线路。',
                        'Searches only the selected site. Tap a result to check episodes and channels.',
                      )
                    : context.tr(
                        '只校正这部番在该站点的名称。请核对季数和集数，自动选源仍会按集号匹配。',
                        'This correction applies only to this title and site. Check the season and episodes. Automatic selection still matches episode numbers.',
                      ),
              ),
              TextField(
                controller: _query,
                textInputAction: TextInputAction.search,
                onSubmitted: (_) => _search(entry.id),
                onChanged: (_) {
                  if (_hits != null || _request != null || _failure != null) {
                    setState(_reset);
                  }
                },
                maxLength: 180,
                decoration: InputDecoration(
                  labelText: context.tr('站点上的番名', 'Title on this site'),
                  counterText: '',
                  suffixIcon: ValueListenableBuilder<TextEditingValue>(
                    valueListenable: _query,
                    builder: (context, value, _) => Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (value.text.isNotEmpty)
                          IconButton(
                            tooltip: context.tr('清空', 'Clear'),
                            icon: const Icon(Icons.close_rounded),
                            onPressed: () {
                              _query.clear();
                              setState(_reset);
                            },
                          ),
                        IconButton(
                          tooltip: searching
                              ? context.tr('停止搜索', 'Stop searching')
                              : context.tr('搜索', 'Search'),
                          icon: searching
                              ? _sourceSpinner(context, Icons.radar_rounded)
                              : const Icon(Icons.search_rounded),
                          onPressed: searching
                              ? () => setState(_reset)
                              : () => _search(entry.id),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              if (widget.titles.length > 1) ...[
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    for (final alias in widget.titles.take(8))
                      ActionChip(
                        onPressed: () {
                          _query.text = alias;
                          _search(entry.id);
                        },
                        label: Text(
                          alias,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 14),
              if (current && hits == null && _failure != null)
                _Guide(_error(context, _failure!))
              else if (searching)
                const _LoadingRows()
              else if (hits != null) ...[
                PrismSectionHeader(
                  title: _keyword,
                  badge: '${hits.length}',
                  icon: Icons.manage_search_rounded,
                ),
                const SizedBox(height: 10),
                if (hits.isEmpty)
                  _Guide(
                    context.tr(
                      '没有结果。请试试原名或其他译名。',
                      'Nothing found. Try the original or another title.',
                    ),
                  ),
                if (hits.isNotEmpty)
                  PrismGroupedCard(
                    children: [
                      for (final hit in hits)
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            PrismListRow(
                              titleMaxLines: null,
                              subtitleMaxLines: null,
                              title: hit.title,
                              subtitle: hit.hint,
                              keepTrailingInline: true,
                              trailing: hit == inspecting
                                  ? _sourceSpinner(context, Icons.radar_rounded)
                                  : Icon(
                                      hit == _hit
                                          ? Icons.expand_less_rounded
                                          : Icons.expand_more_rounded,
                                      size: 20,
                                    ),
                              onTap: () => hit == _hit
                                  ? setState(_collapse)
                                  : _check(hit),
                            ),
                            if (_hit == hit) _details(),
                          ],
                        ),
                    ],
                  ),
              ],
            ],
          ],
        ),
      );
    },
  );
}
