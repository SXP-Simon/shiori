import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shiori/core/share/shiori_share.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/state/hikarinagi_session.dart';
import 'package:shiori/ui/hikarinagi/hikarinagi_auth_sheet.dart';
import 'package:shiori/ui/hikarinagi/hikarinagi_record_sheet.dart';
import 'package:shiori_ui/shiori_ui.dart';

/// Exact match origin badge for lookup hits.
enum HikarinagiMatchSource { bangumiId, isbn13, directLink, search }

/// Read-only / lookup catalog screen for Hikarinagi OpenAPI v4.
///
/// Always performs exact `BANGUMI` / `ISBN` lookups before keyword `/v4/search`
/// when opened from a Bangumi or AniList entry, filters `nsfw == true` works,
/// masks unrated/explicit images, and flags machine-translated Chinese intros.
class HikarinagiScreen extends StatefulWidget {
  const HikarinagiScreen({
    super.key,
    required this.controller,
    this.bangumiId,
    this.isbn13s = const [],
    this.initialQuery = '',
    this.initialType,
    this.initialLink,
  });

  final AppController controller;
  final int? bangumiId;
  final List<String> isbn13s;
  final String initialQuery;
  final HikarinagiEntryType? initialType;
  final HikarinagiLink? initialLink;

  @override
  State<HikarinagiScreen> createState() => _HikarinagiScreenState();
}

typedef _MatchedRef = ({
  HikarinagiEntryType type,
  int id,
  HikarinagiMatchSource source,
  String matchedValue,
});

class _HikarinagiScreenState extends State<HikarinagiScreen> {
  HikarinagiSession get session => widget.controller.hikarinagi;

  late final _searchController = TextEditingController(
    text: widget.initialQuery,
  );
  int _requestId = 0;
  int _lastEpoch = 0;
  bool _loading = false;
  bool _loadingVolumes = false;
  bool _searchedFallback = false;
  Object? _error;

  List<_MatchedRef> _exactMatches = const [];
  List<CatalogWorkSummaryDto> _searchItems = const [];
  int _filteredNsfwCount = 0;

  HikarinagiWorkDetail? _selectedWork;
  CatalogVolumeDto? _openedVolume;
  CatalogWorkRecordDto? _record;
  HikarinagiMatchSource? _selectedSource;
  List<CatalogVolumeItemDto> _volumes = const [];

  @override
  void initState() {
    super.initState();
    _lastEpoch = session.epoch;
    session.addListener(_onSessionChanged);
    if (session.authenticated) {
      unawaited(_runInitialFlow());
    }
  }

  @override
  void dispose() {
    session.removeListener(_onSessionChanged);
    _searchController.dispose();
    super.dispose();
  }

  void _onSessionChanged() {
    if (!mounted) return;
    if (_lastEpoch != session.epoch) {
      _lastEpoch = session.epoch;
      _requestId++;
      setState(() {
        _error = null;
        _exactMatches = const [];
        _searchItems = const [];
        _selectedWork = null;
        _openedVolume = null;
        _record = null;
        _volumes = const [];
        _loading = false;
        _loadingVolumes = false;
        _searchedFallback = false;
      });
      if (session.authenticated) {
        unawaited(_runInitialFlow());
      }
      return;
    }
    setState(() {});
  }

  Future<void> _runInitialFlow() async {
    if (!session.authenticated) return;
    final link = widget.initialLink;
    if (link != null) {
      if (link.isVolume) {
        await _openVolumeLink(link);
      } else {
        await _openWork(
          link.entryType,
          link.id,
          HikarinagiMatchSource.directLink,
        );
      }
      return;
    }
    if (widget.bangumiId != null || widget.isbn13s.isNotEmpty) {
      await _runExactLookups();
      return;
    }
    if (widget.initialQuery.trim().isNotEmpty) {
      await _runSearch(widget.initialQuery);
    }
  }

  Future<void> _runExactLookups() async {
    final req = ++_requestId;
    final epoch = session.epoch;
    setState(() {
      _loading = true;
      _error = null;
      _searchedFallback = false;
      _exactMatches = const [];
      _searchItems = const [];
      _selectedWork = null;
      _openedVolume = null;
      _volumes = const [];
    });

    try {
      final hits = <_MatchedRef>[];
      final seen = <String>{};

      void addMatch(
        HikarinagiEntryType type,
        int id,
        HikarinagiMatchSource source,
        String value,
      ) {
        final key = '${type.apiValue}:$id';
        if (seen.add(key)) {
          hits.add((type: type, id: id, source: source, matchedValue: value));
        }
      }

      if (widget.bangumiId != null && widget.bangumiId! > 0) {
        final res = await session.client.lookup(
          site: HikarinagiLookupSite.bangumi,
          values: ['${widget.bangumiId}'],
          type: widget.initialType,
        );
        if (!mounted || req != _requestId || epoch != session.epoch) return;
        for (final item in res.items) {
          for (final match in item.matches) {
            if (match.type.isWork) {
              addMatch(
                match.type,
                match.id,
                HikarinagiMatchSource.bangumiId,
                item.value,
              );
            } else {
              for (final parent in match.parents) {
                if (parent.type.isWork) {
                  addMatch(
                    parent.type,
                    parent.id,
                    HikarinagiMatchSource.bangumiId,
                    item.value,
                  );
                }
              }
            }
          }
        }
      }

      if (widget.isbn13s.isNotEmpty) {
        final res = await session.client.lookup(
          site: HikarinagiLookupSite.isbn,
          values: widget.isbn13s,
        );
        if (!mounted || req != _requestId || epoch != session.epoch) return;
        for (final item in res.items) {
          for (final match in item.matches) {
            if (match.type.isWork) {
              addMatch(
                match.type,
                match.id,
                HikarinagiMatchSource.isbn13,
                item.value,
              );
            } else {
              for (final parent in match.parents) {
                if (parent.type.isWork) {
                  addMatch(
                    parent.type,
                    parent.id,
                    HikarinagiMatchSource.isbn13,
                    item.value,
                  );
                }
              }
            }
          }
        }
      }

      setState(() {
        _exactMatches = hits;
        _loading = false;
      });

      if (hits.length == 1) {
        final only = hits.single;
        await _openWork(only.type, only.id, only.source);
      }
    } catch (e) {
      if (!mounted || req != _requestId || epoch != session.epoch) return;
      setState(() {
        _loading = false;
        _error = e;
      });
    }
  }

  Future<void> _runSearch(String rawQuery) async {
    final query = rawQuery.trim();
    if (query.isEmpty) return;
    final req = ++_requestId;
    final epoch = session.epoch;
    setState(() {
      _loading = true;
      _error = null;
      _searchedFallback = true;
      _searchItems = const [];
      _filteredNsfwCount = 0;
    });
    try {
      final page = await session.client.search(
        query: query,
        types: const [
          HikarinagiEntryType.lightNovel,
          HikarinagiEntryType.manga,
          HikarinagiEntryType.galgame,
        ],
      );
      if (!mounted || req != _requestId || epoch != session.epoch) return;
      setState(() {
        _searchItems = page.items;
        _filteredNsfwCount = page.filteredNsfwCount;
        _loading = false;
      });
    } catch (e) {
      if (!mounted || req != _requestId || epoch != session.epoch) return;
      setState(() {
        _loading = false;
        _error = e;
      });
    }
  }

  Future<void> _openVolumeLink(HikarinagiLink link) async {
    final req = ++_requestId;
    final epoch = session.epoch;
    setState(() {
      _loading = true;
      _error = null;
      _selectedWork = null;
      _openedVolume = null;
      _volumes = const [];
    });
    try {
      final vol = await session.client.volume(link.entryType, link.id);
      if (!mounted || req != _requestId || epoch != session.epoch) return;
      setState(() {
        _openedVolume = vol;
        _selectedSource = HikarinagiMatchSource.directLink;
        _loading = false;
      });
      final series = vol.series;
      if (series != null && series.type.isWork) {
        await _openWork(
          series.type,
          series.id,
          HikarinagiMatchSource.directLink,
          keepVolume: vol,
        );
      }
    } catch (e) {
      if (!mounted || req != _requestId || epoch != session.epoch) return;
      setState(() {
        _loading = false;
        _error = e;
      });
    }
  }

  Future<void> _openWork(
    HikarinagiEntryType type,
    int id,
    HikarinagiMatchSource source, {
    CatalogVolumeDto? keepVolume,
  }) async {
    final req = ++_requestId;
    final epoch = session.epoch;
    setState(() {
      _loading = true;
      _error = null;
      _selectedWork = null;
      _openedVolume = keepVolume;
      _record = null;
      _selectedSource = source;
      _volumes = const [];
      _loadingVolumes =
          type == HikarinagiEntryType.lightNovel ||
          type == HikarinagiEntryType.manga;
    });
    try {
      final work = await session.client.work(type, id);
      if (!mounted || req != _requestId || epoch != session.epoch) return;
      setState(() {
        _selectedWork = work;
        _loading = false;
      });
      unawaited(_loadRecordQuietly(type, work.id, req, epoch));
      if (session.viewer == null) {
        unawaited(session.refreshViewer().catchError((Object _) => null));
      }
      if (type == HikarinagiEntryType.lightNovel ||
          type == HikarinagiEntryType.manga) {
        final vols = type == HikarinagiEntryType.lightNovel
            ? await session.client.lightNovelVolumes(id)
            : await session.client.mangaVolumes(id);
        if (!mounted || req != _requestId || epoch != session.epoch) return;
        setState(() {
          _volumes = vols;
          _loadingVolumes = false;
        });
      }
    } catch (e) {
      if (!mounted || req != _requestId || epoch != session.epoch) return;
      setState(() {
        _loading = false;
        _loadingVolumes = false;
        _error = e;
      });
    }
  }

  Future<void> _loadRecordQuietly(
    HikarinagiEntryType type,
    int id,
    int req,
    int epoch,
  ) async {
    try {
      final rec = await session.client.getRecord(type, id);
      if (!mounted || req != _requestId || epoch != session.epoch) return;
      setState(() => _record = rec);
    } catch (_) {
      // Missing status:read scope or transient error should not block catalog detail.
    }
  }

  HikarinagiBangumiDraft? _currentBangumiDraft() {
    final bgmId = widget.bangumiId;
    if (bgmId == null || bgmId <= 0) return null;
    final entry = widget.controller.bangumi.entry(bgmId);
    if (entry == null) return null;
    return HikarinagiBangumiDraft(
      status: HikarinagiBangumiDraft.mapBangumiStatus(entry.status),
      score: entry.rate,
      comment: entry.comment,
      isPrivate: entry.isPrivate,
    );
  }

  Future<void> _openRecordSheet(HikarinagiWorkDetail work) async {
    final epoch = session.epoch;
    final result = await showHikarinagiRecordSheet(
      context,
      session: session,
      workType: work.type,
      workId: work.id,
      title: work.title.displayTitle(preferChinese: context.isChinese),
      initialRecord: _record,
      bangumiDraft: _currentBangumiDraft(),
    );
    if (result == null || !mounted || epoch != session.epoch) return;
    if (_selectedWork?.id == work.id && _selectedWork?.type == work.type) {
      setState(() => _record = result.deleted ? null : result.record);
    }
  }

  String _typeLabel(BuildContext context, HikarinagiEntryType type) =>
      switch (type) {
        HikarinagiEntryType.lightNovel => context.tr('轻小说', 'Light Novel'),
        HikarinagiEntryType.lightNovelVolume => context.tr(
          '轻小说单行本',
          'LN Volume',
        ),
        HikarinagiEntryType.manga => context.tr('漫画', 'Manga'),
        HikarinagiEntryType.mangaVolume => context.tr('漫画单行本', 'Manga Volume'),
        HikarinagiEntryType.galgame => 'Galgame',
        _ => type.apiValue,
      };

  String _sourceBadge(BuildContext context, HikarinagiMatchSource source) =>
      switch (source) {
        HikarinagiMatchSource.bangumiId => context.tr(
          'Bangumi ID 精确匹配',
          'Exact Bangumi ID',
        ),
        HikarinagiMatchSource.isbn13 => context.tr(
          'ISBN-13 精确匹配',
          'Exact ISBN-13',
        ),
        HikarinagiMatchSource.directLink => context.tr('链接直达', 'Direct link'),
        HikarinagiMatchSource.search => context.tr('关键词搜索', 'Keyword search'),
      };

  String _formatBadge(BuildContext context, HikarinagiBookFormat format) =>
      switch (format) {
        HikarinagiBookFormat.bunko => context.tr('文库本 BUNKO', 'BUNKO'),
        HikarinagiBookFormat.tankobon => context.tr('单行本 TANKOBON', 'TANKOBON'),
        _ => format.apiValue,
      };

  String _errorMessage(BuildContext context, Object error) {
    if (error is HikarinagiApiError) {
      if (error.isNsfwFiltered) {
        return context.tr(
          '该条目包含成人内容，已由 Shiori 过滤隐藏。',
          'This entry is marked NSFW and hidden by Shiori.',
        );
      }
      if (error.isRateLimited) {
        final secs = error.retryAfter?.inSeconds;
        return secs != null
            ? context.tr(
                '请求过于频繁（429），请在 $secs 秒后重试。',
                'Rate limited (429). Retry after ${secs}s.',
              )
            : context.tr(
                '请求过于频繁（429），请稍后重试。',
                'Rate limited (429). Please retry shortly.',
              );
      }
      if (error.isForbidden) {
        return context.tr(
          '当前令牌缺少读取权限（403 AUTH_FORBIDDEN），请检查授权范围。',
          'Missing scope permission (403 AUTH_FORBIDDEN). Check token scopes.',
        );
      }
      if (error.isTokenInvalid) {
        return context.tr(
          '访问令牌无效或已撤销（401），请重新连接 Hikarinagi。',
          'Access token invalid or revoked (401). Please reconnect.',
        );
      }
      return context.tr(
        'Hikarinagi 接口返回错误（${error.code}）',
        'Hikarinagi error (${error.code})',
      );
    }
    return context.tr(
      '加载失败，请检查网络连接后重试。',
      'Could not load data. Check connection and retry.',
    );
  }

  Widget _buildCover(BuildContext context, CatalogImageDto? cover) {
    final scheme = context.nouveau.scheme;
    final safeUrl = cover?.safeUrl;
    if (safeUrl != null) {
      return SizedBox(
        width: 88,
        height: 124,
        child: NouveauNetworkImage(
          url: safeUrl,
          fit: BoxFit.cover,
          placeholder: Center(
            child: Icon(Icons.menu_book_rounded, color: scheme.outline),
          ),
        ),
      );
    }
    final masked = cover != null && !cover.isSafeForDisplay;
    return SizedBox(
      width: 88,
      height: 124,
      child: NouveauContentPanel(
        padding: const EdgeInsets.all(8),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              masked ? Icons.visibility_off_outlined : Icons.menu_book_rounded,
              size: 22,
              color: scheme.onSurfaceVariant,
            ),
            const SizedBox(height: 6),
            Text(
              masked
                  ? context.tr('封面已隐藏', 'Cover hidden')
                  : context.tr('暂无封面', 'No cover'),
              textAlign: TextAlign.center,
              style: Theme.of(
                context,
              ).textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildWorkDetail(BuildContext context, HikarinagiWorkDetail work) {
    final zh = context.isChinese;
    final text = Theme.of(context).textTheme;
    final scheme = context.nouveau.scheme;
    final primaryTitle = work.title.displayTitle(preferChinese: zh);
    final secondaryTitle = zh
        ? (work.title.original != primaryTitle ? work.title.original : null)
        : (work.title.chinese ?? work.title.original);
    final introText = work.intro.displayText(preferChinese: zh);
    final showMtBadge = zh && work.intro.showingMachineTranslatedChinese;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        NouveauCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (_openedVolume != null) ...[
                NouveauNoticeBanner(
                  icon: Icons.book_outlined,
                  message: context.tr(
                    '由单行本 ${_openedVolume!.number ?? '#${_openedVolume!.id}'} 定位至所属作品',
                    'Opened series from volume ${_openedVolume!.number ?? '#${_openedVolume!.id}'}',
                  ),
                ),
                const SizedBox(height: 10),
              ],
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _buildCover(context, work.primaryCover),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            NouveauChip(
                              label: Text(_typeLabel(context, work.type)),
                            ),
                            if (_selectedSource != null)
                              NouveauChip(
                                label: Text(
                                  _sourceBadge(context, _selectedSource!),
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Text(primaryTitle, style: text.titleMedium),
                        if (secondaryTitle != null &&
                            secondaryTitle.isNotEmpty &&
                            secondaryTitle != primaryTitle) ...[
                          const SizedBox(height: 4),
                          Text(
                            secondaryTitle,
                            style: text.bodySmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          children: [
                            if (work.startDate.displayText.isNotEmpty)
                              Text(
                                work.startDate.displayText,
                                style: text.labelMedium?.copyWith(
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                            if (work.rating.average != null)
                              Text(
                                '★ ${work.rating.average!.toStringAsFixed(1)} (${work.rating.count})',
                                style: text.labelMedium?.copyWith(
                                  color: scheme.primary,
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              if (introText.isNotEmpty) ...[
                const SizedBox(height: 12),
                if (showMtBadge) ...[
                  NouveauNoticeBanner(
                    icon: Icons.translate_rounded,
                    message: context.tr(
                      '机翻简介 · 中文介绍由机器翻译生成',
                      'Machine-translated Chinese synopsis',
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
                NouveauExpandableText(text: introText, collapsedMaxLines: 5),
              ],
              const SizedBox(height: 12),
              if (_record != null && _record!.status != null) ...[
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    NouveauChip(
                      label: Text(
                        [
                          hikarinagiStatusLabel(context, _record!.status!),
                          if (_record!.score != null) '${_record!.score}/10',
                          if (_record!.statusPrivate)
                            context.tr('私密', 'Private'),
                        ].join(' · '),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
              ],
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  NouveauVineButton(
                    label: _record == null
                        ? context.tr('记录与收藏夹', 'Track & collect')
                        : context.tr('编辑记录', 'Edit record'),
                    icon: _record == null
                        ? Icons.bookmark_add_outlined
                        : Icons.edit_note_rounded,
                    onPressed: () => _openRecordSheet(work),
                  ),
                  NouveauButton(
                    variant: NouveauButtonVariant.outlined,
                    icon: const Icon(Icons.open_in_new_rounded, size: 17),
                    onPressed: () =>
                        ShioriShare.openWithFeedback(context, work.url),
                    label: Text(
                      context.tr('在 Hikarinagi 打开', 'Open on Hikarinagi'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        if (_loadingVolumes) ...[
          const SizedBox(height: 14),
          const Center(child: NouveauSpinner()),
        ] else if (_volumes.isNotEmpty) ...[
          const SizedBox(height: 16),
          PrismGroupedCard(
            header: PrismSectionHeader(
              title: context.tr(
                '单行本列表（${_volumes.length}）',
                'Volumes (${_volumes.length})',
              ),
              icon: Icons.collections_bookmark_outlined,
            ),
            children: [
              for (final vol in _volumes)
                PrismListRow(
                  title: [
                    if (vol.number != null) '#${vol.number}',
                    vol.title.displayTitle(preferChinese: zh),
                  ].where((s) => s.isNotEmpty).join(' · '),
                  subtitle: [
                    if (vol.format != null) _formatBadge(context, vol.format!),
                    if (vol.isbn != null) 'ISBN ${vol.isbn}',
                    if (vol.release.displayText.isNotEmpty)
                      vol.release.displayText,
                  ].join(' · '),
                  trailing: const Icon(Icons.open_in_new_rounded, size: 16),
                  onTap: () => ShioriShare.openWithFeedback(context, vol.url),
                ),
            ],
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final bottom = NouveauAdaptiveShell.bottomInsetOf(context);
    final zh = context.isChinese;

    return NouveauPage(
      appBar: NouveauAppBar(
        title: const Text('Hikarinagi'),
        actions: [
          NouveauIconButton(
            tooltip: session.authenticated
                ? context.tr('账号与授权', 'Account & auth')
                : context.tr('连接 Hikarinagi', 'Connect Hikarinagi'),
            icon: Icon(
              session.authenticated
                  ? Icons.verified_user_rounded
                  : Icons.login_rounded,
            ),
            onPressed: () => showHikarinagiAuthSheet(context, session: session),
          ),
        ],
      ),
      body: CustomScrollView(
        physics: const BouncingScrollPhysics(
          parent: AlwaysScrollableScrollPhysics(),
        ),
        slivers: [
          if (!session.authenticated)
            NouveauCrestEmptyState.sliver(
              title: session.authorizationExpired
                  ? context.tr('Hikarinagi 授权已失效', 'Authorization expired')
                  : context.tr(
                      '连接 Hikarinagi OpenAPI v4',
                      'Connect Hikarinagi',
                    ),
              subtitle: context.tr(
                '用于轻小说、漫画、Galgame 精确关联（Bangumi ID / ISBN-13）与卷目查询。不会申请 catalog:full。',
                'Look up light novels, manga, and galgames by Bangumi ID or ISBN-13. Never requests catalog:full.',
              ),
              actionLabel: context.tr('连接账号', 'Connect'),
              actionIcon: Icons.vpn_key_outlined,
              onAction: () =>
                  showHikarinagiAuthSheet(context, session: session),
              bottomPadding: bottom,
            )
          else ...[
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              sliver: SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    NouveauSearchBar(
                      controller: _searchController,
                      hintText: context.tr(
                        '搜索轻小说、漫画或 Galgame',
                        'Search light novels, manga, or galgames',
                      ),
                      onSubmitted: _runSearch,
                      onClear: () {
                        _searchController.clear();
                        setState(() {
                          _searchItems = const [];
                          _searchedFallback = false;
                        });
                      },
                    ),
                    const SizedBox(height: 10),
                    if (_exactMatches.isNotEmpty) ...[
                      PrismGroupedCard(
                        header: PrismSectionHeader(
                          title: context.tr('精确关联结果', 'Exact matches'),
                          icon: Icons.verified_outlined,
                        ),
                        children: [
                          for (final match in _exactMatches)
                            PrismListRow(
                              title:
                                  '${_typeLabel(context, match.type)} #${match.id}',
                              subtitle:
                                  '${_sourceBadge(context, match.source)} · ${match.matchedValue}',
                              trailing: const Icon(
                                Icons.chevron_right_rounded,
                                size: 18,
                              ),
                              onTap: () =>
                                  _openWork(match.type, match.id, match.source),
                            ),
                        ],
                      ),
                      const SizedBox(height: 12),
                    ] else if (!_loading &&
                        _error == null &&
                        _selectedWork == null &&
                        (widget.bangumiId != null ||
                            widget.isbn13s.isNotEmpty) &&
                        !_searchedFallback) ...[
                      NouveauNoticeBanner(
                        icon: Icons.search_off_rounded,
                        message: context.tr(
                          '未通过 Bangumi ID / ISBN 精确匹配到条目，可改用关键词搜索。',
                          'No exact Bangumi ID / ISBN match. Search by title instead.',
                        ),
                        actionLabel: context.tr('关键词搜索', 'Search'),
                        onTap: () => _runSearch(_searchController.text),
                      ),
                      const SizedBox(height: 12),
                    ],
                    if (_filteredNsfwCount > 0) ...[
                      NouveauNoticeBanner(
                        icon: Icons.shield_outlined,
                        message: context.tr(
                          '已隐藏 $_filteredNsfwCount 个 NSFW 条目',
                          'Hidden $_filteredNsfwCount NSFW entries',
                        ),
                      ),
                      const SizedBox(height: 10),
                    ],
                    if (_error != null) ...[
                      NouveauNoticeBanner(
                        icon: Icons.error_outline_rounded,
                        iconColor: context.nouveau.scheme.error,
                        message: _errorMessage(context, _error!),
                        actionLabel: context.tr('重试', 'Retry'),
                        onTap: _runInitialFlow,
                      ),
                      const SizedBox(height: 12),
                    ],
                    if (_loading)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 24),
                        child: Center(child: NouveauSpinner()),
                      )
                    else if (_selectedWork != null)
                      _buildWorkDetail(context, _selectedWork!)
                    else if (_searchItems.isNotEmpty)
                      PrismGroupedCard(
                        header: PrismSectionHeader(
                          title: context.tr(
                            '搜索结果（${_searchItems.length}）',
                            'Results (${_searchItems.length})',
                          ),
                          icon: Icons.search_rounded,
                        ),
                        children: [
                          for (final item in _searchItems)
                            PrismListRow(
                              title: item.title.displayTitle(preferChinese: zh),
                              subtitle: [
                                _typeLabel(context, item.type),
                                if (item.date.displayText.isNotEmpty)
                                  item.date.displayText,
                                if (item.makers.isNotEmpty)
                                  item.makers.map((m) => m.name).join(', '),
                              ].join(' · '),
                              trailing: const Icon(
                                Icons.chevron_right_rounded,
                                size: 18,
                              ),
                              onTap: () => _openWork(
                                item.type,
                                item.id,
                                HikarinagiMatchSource.search,
                              ),
                            ),
                        ],
                      ),
                    SizedBox(height: bottom + 16),
                  ],
                ),
              ),
            ),
            if (!_loading &&
                _error == null &&
                _selectedWork == null &&
                _exactMatches.isEmpty &&
                _searchItems.isEmpty &&
                widget.bangumiId == null &&
                widget.isbn13s.isEmpty)
              NouveauCrestEmptyState.sliver(
                title: context.tr('检索 Hikarinagi 资料库', 'Search Hikarinagi'),
                subtitle: context.tr(
                  '输入作品名查询轻小说、漫画与 Galgame，或从 Bangumi / AniList 详情页发起精确关联。',
                  'Search light novels, manga, and galgames, or launch exact lookup from a Bangumi / AniList entry.',
                ),
                bottomPadding: bottom,
              ),
          ],
        ],
      ),
    );
  }
}
