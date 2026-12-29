import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shiori/core/share/shiori_share.dart';
import 'package:shiori/data/reading/adaptation_cutoff.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori_ui/shiori_ui.dart';

/// Immutable display model for an original book/manga/novel work linked to an
/// anime entry.
class SourceWorkCandidate {
  const SourceWorkCandidate({
    required this.key,
    required this.title,
    required this.mediaBadge,
    required this.subtitle,
    required this.onOpen,
    required this.onTrack,
    this.isNovel = false,
    this.isManga = false,
    this.year,
    this.volumes,
    this.chapters,
    this.queryAliases = const [],
  });

  final String key;
  final String title;
  final String mediaBadge;
  final String subtitle;
  final bool isNovel;
  final bool isManga;
  final int? year;
  final int? volumes;
  final int? chapters;
  final List<String> queryAliases;
  final VoidCallback onOpen;
  final void Function(AdaptationCutoffCandidate? cutoff) onTrack;
}

/// Shows linked original works on an anime detail page and offers an explicit,
/// on-demand MangaUpdates cutoff check before opening or prefilling the book
/// tracker. Zero network requests are issued until the user taps the lookup
/// button.
class AnimeSourceHandoffCard extends StatefulWidget {
  const AnimeSourceHandoffCard({
    super.key,
    required this.candidates,
    required this.queryAliases,
    this.cutoffClient,
    this.isRelevant,
    this.trackingLabel,
  });

  final List<SourceWorkCandidate> candidates;
  final List<String> queryAliases;
  final AdaptationCutoffClient? cutoffClient;
  final bool Function()? isRelevant;
  final String? trackingLabel;

  @override
  State<AnimeSourceHandoffCard> createState() => _AnimeSourceHandoffCardState();
}

class _AnimeSourceHandoffCardState extends State<AnimeSourceHandoffCard> {
  late final List<String> _aliases = _uniqueAliases();
  late String _selectedAlias = _aliases.isEmpty ? '' : _aliases.first;
  AdaptationCutoffResult? _result;
  int _selectedMatch = 0;
  bool _loading = false;
  AdaptationCutoffException? _error;
  Timer? _cooldownTimer;
  int _requestId = 0;

  AdaptationCutoffClient get _client =>
      widget.cutoffClient ?? AdaptationCutoffClient.shared;

  List<String> _uniqueAliases() {
    final seen = <String>{};
    final out = <String>[];
    void add(String raw) {
      final clean = raw.trim();
      if (clean.isEmpty) return;
      final key = AdaptationCutoffClient.normalizeQueryKey(clean);
      if (seen.add(key)) out.add(clean);
    }

    for (final alias in widget.queryAliases) {
      add(alias);
    }
    for (final c in widget.candidates) {
      add(c.title);
      for (final alias in c.queryAliases) {
        add(alias);
      }
    }
    return out;
  }

  @override
  void dispose() {
    _cooldownTimer?.cancel();
    super.dispose();
  }

  void _scheduleCooldownTick(Duration remaining) {
    _cooldownTimer?.cancel();
    if (remaining <= Duration.zero) return;
    _cooldownTimer = Timer(const Duration(seconds: 1), () {
      if (!mounted) return;
      final left = _client.activeCooldown;
      if (left == null || left <= Duration.zero) {
        setState(() {
          if (_error?.kind == AdaptationCutoffErrorKind.rateLimited) {
            _error = null;
          }
        });
      } else {
        setState(() {});
        _scheduleCooldownTick(left);
      }
    });
  }

  Future<void> _lookup({bool forceRefresh = false}) async {
    if (_loading || _selectedAlias.trim().isEmpty) return;
    final cooldown = _client.activeCooldown;
    if (cooldown != null && cooldown > Duration.zero) {
      setState(() {
        _error = AdaptationCutoffException(
          AdaptationCutoffErrorKind.rateLimited,
          statusCode: 429,
          retryAfter: _client.now.add(cooldown),
        );
      });
      _scheduleCooldownTick(cooldown);
      return;
    }

    final req = ++_requestId;
    final alias = _selectedAlias;
    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final result = await _client.lookup(alias, forceRefresh: forceRefresh);
      if (!mounted || req != _requestId) return;
      if (widget.isRelevant?.call() == false) {
        setState(() => _loading = false);
        return;
      }
      setState(() {
        _result = result;
        _selectedMatch = 0;
        _loading = false;
      });
    } on AdaptationCutoffException catch (e) {
      if (!mounted || req != _requestId) return;
      if (widget.isRelevant?.call() == false) {
        setState(() => _loading = false);
        return;
      }
      setState(() {
        _error = e;
        _loading = false;
      });
      final left = e.remainingCooldown(_client.now);
      if (e.kind == AdaptationCutoffErrorKind.rateLimited &&
          left != null &&
          left > Duration.zero) {
        _scheduleCooldownTick(left);
      }
    } catch (_) {
      if (!mounted || req != _requestId) return;
      if (widget.isRelevant?.call() == false) {
        setState(() => _loading = false);
        return;
      }
      setState(() {
        _error = const AdaptationCutoffException(
          AdaptationCutoffErrorKind.network,
        );
        _loading = false;
      });
    }
  }

  AdaptationCutoffCandidate? get _activeMatch {
    final result = _result;
    if (result == null || result.candidates.isEmpty) return null;
    final index = _selectedMatch.clamp(0, result.candidates.length - 1);
    return result.candidates[index];
  }

  String _matchLabel(BuildContext context, AdaptationCutoffCandidate match) {
    final type = _localizedMuType(context, match.type);
    return [
      match.title,
      if (type.isNotEmpty) type,
      if (match.year.isNotEmpty) match.year,
    ].join(' · ');
  }

  String _localizedMuType(BuildContext context, String raw) {
    final lower = raw.trim().toLowerCase();
    return switch (lower) {
      'light novel' => context.tr('轻小说', 'Light novel'),
      'novel' || 'web novel' => context.tr('小说', 'Novel'),
      'manga' => context.tr('漫画', 'Manga'),
      'manhwa' => context.tr('韩漫', 'Manhwa'),
      'manhua' => context.tr('国漫', 'Manhua'),
      _ => raw.trim(),
    };
  }

  String _structuredHintText(
    BuildContext context,
    AdaptationCutoffCandidate match,
  ) {
    final endVol = match.endVolume;
    final endCh = match.endChapter;
    final nextVol = match.suggestedNextVolume;
    final nextCh = match.suggestedNextChapter;
    if (endVol != null && endCh != null) {
      return context.tr(
        '动画覆盖至第 $endVol 卷第 $endCh 话 · 建议从第 $nextVol 卷第 $nextCh 话续读',
        'Anime covers through Vol $endVol, Ch $endCh · Continue at Vol $nextVol, Ch $nextCh',
      );
    }
    if (endVol != null) {
      return context.tr(
        '动画覆盖至第 $endVol 卷 · 建议从第 $nextVol 卷续读',
        'Anime covers through Vol $endVol · Continue at Vol $nextVol',
      );
    }
    return context.tr(
      '动画覆盖至第 $endCh 话 · 建议从第 $nextCh 话续读',
      'Anime covers through Ch $endCh · Continue at Ch $nextCh',
    );
  }

  String _errorMessage(BuildContext context, AdaptationCutoffException err) {
    if (err.kind == AdaptationCutoffErrorKind.rateLimited) {
      final remaining =
          _client.activeCooldown ?? err.remainingCooldown(_client.now);
      final seconds = remaining == null ? 0 : remaining.inSeconds.clamp(1, 900);
      if (seconds > 0) {
        return context.tr(
          '查询过于频繁，请 $seconds 秒后重试',
          'Rate limited by MangaUpdates. Try again in ${seconds}s.',
        );
      }
      return context.tr(
        '查询过于频繁，请稍后重试',
        'Rate limited by MangaUpdates. Please try again later.',
      );
    }
    if (err.kind == AdaptationCutoffErrorKind.invalidResponse) {
      return context.tr(
        '原作进度数据格式异常，请稍后重试',
        'Unexpected cutoff data format. Please try again.',
      );
    }
    return context.tr(
      '无法查询原作起止卷话，请检查网络后重试',
      'Could not check anime cutoff. Check your connection and retry.',
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.candidates.isEmpty) return const SizedBox.shrink();
    final text = Theme.of(context).textTheme;
    final scheme = context.nouveau.scheme;
    final cooldown = _client.activeCooldown;
    final coolingDown = cooldown != null && cooldown > Duration.zero;
    final activeMatch = _activeMatch;

    return PrismGroupedCard(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
          child: Row(
            children: [
              Icon(Icons.menu_book_rounded, size: 18, color: scheme.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  context.tr('原作与动画衔接', 'Source & anime handoff'),
                  style: text.titleSmall,
                ),
              ),
            ],
          ),
        ),
        for (final candidate in widget.candidates) ...[
          PrismListRow(
            key: ValueKey('handoff-candidate-${candidate.key}'),
            leading: PrismGlyphBadge(
              icon: candidate.isNovel
                  ? Icons.auto_stories_rounded
                  : Icons.menu_book_rounded,
            ),
            title: candidate.title,
            titleMaxLines: 2,
            subtitle: candidate.subtitle,
            subtitleMaxLines: 2,
            trailing: NouveauChip(label: Text(candidate.mediaBadge)),
            onTap: candidate.onOpen,
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                NouveauButton(
                  key: ValueKey('handoff-open-${candidate.key}'),
                  variant: NouveauButtonVariant.outlined,
                  icon: const Icon(Icons.open_in_new_rounded, size: 16),
                  label: Text(context.tr('打开原作', 'Open source')),
                  onPressed: candidate.onOpen,
                ),
                NouveauButton(
                  key: ValueKey('handoff-track-${candidate.key}'),
                  variant: NouveauButtonVariant.text,
                  icon: const Icon(Icons.bookmark_add_outlined, size: 16),
                  label: Text(
                    widget.trackingLabel ??
                        context.tr('记入在读书架', 'Track in reading list'),
                  ),
                  onPressed: () => candidate.onTrack(activeMatch),
                ),
              ],
            ),
          ),
        ],
        if (_aliases.isNotEmpty) ...[
          const NouveauDivider(height: 1),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_aliases.length > 1) ...[
                  Text(
                    context.tr('查询标题别名', 'Query title alias'),
                    style: text.labelMedium?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final alias in _aliases)
                        NouveauSelectablePill(
                          key: ValueKey('handoff-alias-$alias'),
                          label: alias,
                          selected: alias == _selectedAlias,
                          enabled: !_loading,
                          onTap: () {
                            if (_loading || alias == _selectedAlias) return;
                            setState(() {
                              _selectedAlias = alias;
                              _error = null;
                            });
                          },
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                ],
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    NouveauButton(
                      key: const ValueKey('handoff-check-cutoff'),
                      variant: NouveauButtonVariant.outlined,
                      icon: const Icon(Icons.manage_search_rounded, size: 18),
                      loading: _loading,
                      loadingLabel: context.tr('正在查询…', 'Checking…'),
                      label: Text(context.tr('查看动画起止卷话', 'Check anime cutoff')),
                      onPressed: _loading || coolingDown ? null : _lookup,
                    ),
                    if (_result != null)
                      NouveauButton(
                        key: const ValueKey('handoff-refresh-cutoff'),
                        variant: NouveauButtonVariant.text,
                        icon: const Icon(Icons.refresh_rounded, size: 16),
                        label: Text(context.tr('重新查询', 'Refresh')),
                        onPressed: _loading || coolingDown
                            ? null
                            : () => _lookup(forceRefresh: true),
                      ),
                  ],
                ),
                if (_error case final err?) ...[
                  const SizedBox(height: 10),
                  NouveauFormMessage.error(_errorMessage(context, err)),
                ],
                if (_result case final result?) ...[
                  const SizedBox(height: 10),
                  if (result.isEmpty)
                    Text(
                      context.tr(
                        '未找到匹配的原作记录，可切换标题别名重试。',
                        'No matching source found on MangaUpdates. Try another alias.',
                      ),
                      style: text.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    )
                  else ...[
                    if (result.candidates.length > 1) ...[
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final (index, match)
                              in result.candidates.indexed)
                            NouveauSelectablePill(
                              key: ValueKey(
                                'handoff-mu-match-${match.seriesId}',
                              ),
                              label: _matchLabel(context, match),
                              selected: index == _selectedMatch,
                              enabled: !_loading,
                              onTap: () =>
                                  setState(() => _selectedMatch = index),
                            ),
                        ],
                      ),
                      const SizedBox(height: 10),
                    ],
                    if (activeMatch != null) ...[
                      _CutoffSummary(
                        match: activeMatch,
                        fromCache: result.fromCache,
                        typeLabel: _localizedMuType(context, activeMatch.type),
                        structuredHint: activeMatch.hasStructuredEnd
                            ? _structuredHintText(context, activeMatch)
                            : null,
                      ),
                    ],
                  ],
                ] else if (_error == null) ...[
                  const SizedBox(height: 6),
                  Text(
                    context.tr(
                      '仅在点击后向 MangaUpdates 查询动画改编起止卷话。',
                      'Queries MangaUpdates only when tapped.',
                    ),
                    style: text.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _CutoffSummary extends StatelessWidget {
  const _CutoffSummary({
    required this.match,
    required this.fromCache,
    required this.typeLabel,
    required this.structuredHint,
  });

  final AdaptationCutoffCandidate match;
  final bool fromCache;
  final String typeLabel;
  final String? structuredHint;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = context.nouveau.scheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 6,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(match.title, style: text.labelLarge),
            if (typeLabel.isNotEmpty) NouveauChip(label: Text(typeLabel)),
            if (match.year.isNotEmpty) NouveauChip(label: Text(match.year)),
            if (fromCache) NouveauChip(label: Text(context.tr('缓存', 'Cached'))),
          ],
        ),
        const SizedBox(height: 6),
        if (!match.hasAnimeRange)
          Text(
            context.tr(
              '该条目暂未收录动画起止卷话。',
              'No anime start/end range recorded for this entry.',
            ),
            style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
          )
        else ...[
          if (match.rawStart.isNotEmpty)
            Text(
              context.tr('起点：${match.rawStart}', 'Start: ${match.rawStart}'),
              style: text.bodyMedium,
            ),
          if (match.rawEnd.isNotEmpty)
            Text(
              context.tr('终点：${match.rawEnd}', 'End: ${match.rawEnd}'),
              style: text.bodyMedium,
            ),
          if (structuredHint != null) ...[
            const SizedBox(height: 6),
            Text(
              structuredHint!,
              style: text.labelMedium?.copyWith(color: scheme.primary),
            ),
          ] else if (match.rawEnd.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              context.tr(
                '非标准卷话范围，请按上方原文核对后再记录进度。',
                'Non-standard range — check the raw note above before updating progress.',
              ),
              style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
            ),
          ],
        ],
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              context.tr('数据来源：MangaUpdates', 'Source: MangaUpdates'),
              style: text.labelSmall?.copyWith(color: scheme.onSurfaceVariant),
            ),
            if (match.url.isNotEmpty)
              NouveauButton(
                variant: NouveauButtonVariant.text,
                icon: const Icon(Icons.open_in_new_rounded, size: 14),
                label: Text(context.tr('查看原文', 'Open MangaUpdates')),
                onPressed: () =>
                    ShioriShare.openWithFeedback(context, match.url),
              ),
          ],
        ),
      ],
    );
  }
}
