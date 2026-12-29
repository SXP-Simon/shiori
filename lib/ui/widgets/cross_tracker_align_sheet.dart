import 'package:flutter/material.dart';
import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/data/reading/cross_tracker_links.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/l10n/localized_error.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/state/bangumi_session.dart';
import 'package:shiori/ui/anilist/common.dart';
import 'package:shiori/ui/bangumi/common.dart';
import 'package:shiori/ui/bangumi/tracking.dart';
import 'package:shiori/ui/widgets/entry_number_input.dart';
import 'package:shiori/ui/widgets/shiori_toast.dart';
import 'package:shiori_ui/shiori_ui.dart';

enum CrossTrackerDirection { bangumiToAniList, aniListToBangumi }

AniListMediaStatus bangumiToAniListStatus(BangumiStatus status) =>
    switch (status) {
      BangumiStatus.wish => AniListMediaStatus.planning,
      BangumiStatus.watching => AniListMediaStatus.current,
      BangumiStatus.completed => AniListMediaStatus.completed,
      BangumiStatus.onHold => AniListMediaStatus.paused,
      BangumiStatus.dropped => AniListMediaStatus.dropped,
    };

BangumiStatus aniListToBangumiStatus(AniListMediaStatus status) =>
    switch (status) {
      AniListMediaStatus.planning => BangumiStatus.wish,
      AniListMediaStatus.current ||
      AniListMediaStatus.repeating => BangumiStatus.watching,
      AniListMediaStatus.completed => BangumiStatus.completed,
      AniListMediaStatus.paused => BangumiStatus.onHold,
      AniListMediaStatus.dropped => BangumiStatus.dropped,
    };

/// Opens a side-by-side comparison and manual alignment sheet between Bangumi
/// and AniList for either an anime (`TitleIndex`-linked) or a book/manga
/// (manually paired via [CrossTrackerBookLinks]).
Future<bool?> showCrossTrackerAlignSheet(
  BuildContext context,
  AppController controller, {
  BangumiSubject? bangumiSubject,
  AniListMediaInfo? aniListMedia,
  CrossTrackerBookLinks? bookLinks,
}) {
  assert(
    bangumiSubject != null || aniListMedia != null,
    'Provide at least one subject or media entry.',
  );
  final bgmEpoch = controller.bangumi.epoch;
  final alEpoch = controller.aniListSession.epoch;
  return showNouveauModalSheet<bool?>(
    context: context,
    enableDrag: false,
    builder: (_) => ListenableBuilder(
      listenable: Listenable.merge([
        controller.bangumi,
        controller.aniListSession,
      ]),
      child: _CrossTrackerAlignSheet(
        controller: controller,
        initialBangumi: bangumiSubject,
        initialAniList: aniListMedia,
        bookLinks: bookLinks ?? CrossTrackerBookLinks.shared,
        bgmEpoch: bgmEpoch,
        alEpoch: alEpoch,
      ),
      builder: (ctx, child) {
        if (controller.bangumi.epoch == bgmEpoch &&
            controller.aniListSession.epoch == alEpoch) {
          return child!;
        }
        return NouveauGlassBottomSheet(
          title: ctx.tr(
            '账号已变更，请重新打开',
            'Your account changed. Reopen this sheet.',
          ),
          titleIcon: Icons.manage_accounts_outlined,
          child: NouveauVineButton(
            label: ctx.tr('关闭', 'Close'),
            onPressed: () => Navigator.of(ctx).pop(),
          ),
        );
      },
    ),
  );
}

class _CrossTrackerAlignSheet extends StatefulWidget {
  const _CrossTrackerAlignSheet({
    required this.controller,
    required this.initialBangumi,
    required this.initialAniList,
    required this.bookLinks,
    required this.bgmEpoch,
    required this.alEpoch,
  });

  final AppController controller;
  final BangumiSubject? initialBangumi;
  final AniListMediaInfo? initialAniList;
  final CrossTrackerBookLinks bookLinks;
  final int bgmEpoch;
  final int alEpoch;

  @override
  State<_CrossTrackerAlignSheet> createState() =>
      _CrossTrackerAlignSheetState();
}

class _CrossTrackerAlignSheetState extends State<_CrossTrackerAlignSheet> {
  AppController get app => widget.controller;
  bool get _isBook {
    if (widget.initialBangumi != null) return widget.initialBangumi!.type == 1;
    return widget.initialAniList?.isManga == true;
  }

  bool get _epochsValid =>
      app.bangumi.epoch == widget.bgmEpoch &&
      app.aniListSession.epoch == widget.alEpoch;

  BangumiSubject? _bgmSubject;
  AniListMediaInfo? _alMedia;
  CrossTrackerBookLink? _manualLink;

  bool _resolving = true;
  bool _saving = false;
  bool _searching = false;
  bool _progressEdited = false;
  bool _volumesEdited = false;
  String? _error;
  String? _searchError;
  CrossTrackerDirection _direction = CrossTrackerDirection.bangumiToAniList;

  late final TextEditingController _progressCtrl = TextEditingController();
  late final TextEditingController _volumesCtrl = TextEditingController();
  late final TextEditingController _pairCtrl = TextEditingController();

  List<BangumiSubject> _bgmResults = const [];
  List<AniListMediaInfo> _alResults = const [];

  @override
  void initState() {
    super.initState();
    _bgmSubject = widget.initialBangumi;
    _alMedia = widget.initialAniList;
    if (_alMedia != null && _bgmSubject == null) {
      _direction = CrossTrackerDirection.aniListToBangumi;
    }
    _pairCtrl.text = _defaultSearchQuery();
    _resolvePair();
  }

  @override
  void dispose() {
    _progressCtrl.dispose();
    _volumesCtrl.dispose();
    _pairCtrl.dispose();
    super.dispose();
  }

  String _defaultSearchQuery() {
    if (_bgmSubject != null) {
      return _bgmSubject!.name.isNotEmpty
          ? _bgmSubject!.name
          : _bgmSubject!.nameCn;
    }
    final al = _alMedia;
    if (al == null) return '';
    return al.nativeTitle.isNotEmpty ? al.nativeTitle : al.bestTitle;
  }

  BangumiEntry? get _bgmEntry =>
      _bgmSubject == null ? null : app.bangumi.entry(_bgmSubject!.id);

  AniListMediaListEntry? get _alEntry =>
      _alMedia == null ? null : app.aniListSession.entry(_alMedia!);

  Future<void> _resolvePair() async {
    setState(() {
      _resolving = true;
      _error = null;
    });
    try {
      if (_isBook) {
        if (_bgmSubject != null && _alMedia == null) {
          final link = await widget.bookLinks.findByBangumi(_bgmSubject!.id);
          if (!mounted || !_epochsValid) return;
          _manualLink = link;
          if (link != null) {
            final fetched = await app.anilist.fetchMedia(
              id: link.aniListMangaId,
              token: app.anilistToken,
              includeRichDetails: true,
            );
            if (!mounted || !_epochsValid) return;
            if (fetched != null && fetched.isManga && !fetched.isAdult) {
              _alMedia = fetched;
            }
          }
        } else if (_alMedia != null && _bgmSubject == null) {
          final link = await widget.bookLinks.findByAniList(_alMedia!.id);
          if (!mounted || !_epochsValid) return;
          _manualLink = link;
          if (link != null) {
            final fetched = await app.bangumi.client.subject(
              link.bangumiBookId,
            );
            if (!mounted || !_epochsValid) return;
            if (fetched.type == 1 && !fetched.nsfw && !fetched.locked) {
              _bgmSubject = fetched;
            }
          }
        }
      } else {
        // Anime links stay strictly in TitleIndex (bangumi-data).
        if (_bgmSubject != null && _alMedia == null) {
          final row = await app.catalog.index.find(bangumi: _bgmSubject!.id);
          if (!mounted || !_epochsValid) return;
          final alId = row?.aniList;
          if (alId != null && alId > 0) {
            final fetched = await app.anilist.fetchMedia(
              id: alId,
              token: app.anilistToken,
              includeRichDetails: true,
            );
            if (!mounted || !_epochsValid) return;
            if (fetched != null && !fetched.isManga && !fetched.isAdult) {
              _alMedia = fetched;
            }
          }
        } else if (_alMedia != null && _bgmSubject == null) {
          final row = await app.catalog.index.find(
            aniList: _alMedia!.id,
            mal: _alMedia!.idMal,
          );
          if (!mounted || !_epochsValid) return;
          if (row != null) {
            final fetched = await app.bangumi.client.subject(row.subject.id);
            if (!mounted || !_epochsValid) return;
            if (fetched.type == 2 && !fetched.nsfw && !fetched.locked) {
              _bgmSubject = fetched;
            }
          }
        }
      }
      if (!mounted || !_epochsValid) return;
      _syncDefaultsFromDirection(force: true);
    } catch (e) {
      if (!mounted || !_epochsValid) return;
      _error =
          localizedErrorMessage(e, chinese: context.isChinese) ??
          context.tr(
            '无法读取另一站点的对应条目，请稍后重试',
            'Could not load the paired entry. Try again later.',
          );
    } finally {
      if (mounted) setState(() => _resolving = false);
    }
  }

  void _syncDefaultsFromDirection({bool force = false}) {
    final bgm = _bgmEntry;
    final al = _alEntry;
    if (force || !_progressEdited) {
      final value = _direction == CrossTrackerDirection.bangumiToAniList
          ? ((bgm?.progress ?? 0) > 0 ? bgm!.progress : (al?.progress ?? 0))
          : ((al?.progress ?? 0) > 0 ? al!.progress : (bgm?.progress ?? 0));
      _progressCtrl.text = '$value';
      _progressEdited = false;
    }
    if (_isBook && (force || !_volumesEdited)) {
      // Preserve existing volumes on the target when the source lacks them.
      final value = _direction == CrossTrackerDirection.bangumiToAniList
          ? ((bgm?.volStatus ?? 0) > 0
                ? bgm!.volStatus
                : (al?.progressVolumes ?? 0))
          : ((al?.progressVolumes ?? 0) > 0
                ? al!.progressVolumes
                : (bgm?.volStatus ?? 0));
      _volumesCtrl.text = '$value';
      _volumesEdited = false;
    }
  }

  Future<void> _searchCandidates() async {
    if (_searching || _saving || !_epochsValid || !_isBook) return;
    final query = _pairCtrl.text.trim();
    if (query.isEmpty) {
      setState(
        () => _searchError = context.tr(
          '请输入书籍标题、ID 或网址',
          'Enter a book title, ID, or URL.',
        ),
      );
      return;
    }
    setState(() {
      _searching = true;
      _searchError = null;
      _bgmResults = const [];
      _alResults = const [];
    });
    try {
      final needBangumi = _bgmSubject == null;
      final parsedId = parseCrossTrackerBookId(query, isBangumi: needBangumi);
      if (needBangumi) {
        if (parsedId != null) {
          final item = await app.bangumi.client.subject(parsedId);
          if (!mounted || !_epochsValid) return;
          if (item.type != 1 || item.nsfw || item.locked) {
            setState(
              () => _searchError = context.tr(
                '该编号不是可用的 Bangumi 书籍条目',
                'This ID is not an available Bangumi book entry.',
              ),
            );
            return;
          }
          setState(() => _bgmResults = [item]);
        } else {
          final page = await app.bangumi.client.search(
            query,
            type: 1,
            limit: 6,
          );
          if (!mounted || !_epochsValid) return;
          setState(
            () => _bgmResults = page.items
                .where((s) => s.type == 1 && !s.nsfw && !s.locked)
                .toList(),
          );
        }
      } else {
        if (parsedId != null) {
          final item = await app.anilist.fetchMedia(
            id: parsedId,
            token: app.anilistToken,
            includeRichDetails: true,
          );
          if (!mounted || !_epochsValid) return;
          if (item == null || !item.isManga || item.isAdult) {
            setState(
              () => _searchError = context.tr(
                '该编号不是可用的 AniList 漫画/小说条目',
                'This ID is not an available AniList manga/novel entry.',
              ),
            );
            return;
          }
          setState(() => _alResults = [item]);
        } else {
          final page = await app.anilist.browseMedia(
            kind: AniListKind.manga,
            search: query,
            perPage: 6,
            token: app.anilistToken,
          );
          if (!mounted || !_epochsValid) return;
          setState(
            () => _alResults = page.items
                .where((m) => m.isManga && !m.isAdult)
                .toList(),
          );
        }
      }
      if (mounted && _bgmResults.isEmpty && _alResults.isEmpty) {
        setState(
          () => _searchError = context.tr(
            '未找到匹配的书籍条目，请尝试原名或粘贴链接。',
            'No matching book entry found. Try the native title or paste a URL.',
          ),
        );
      }
    } catch (e) {
      if (!mounted || !_epochsValid) return;
      setState(
        () => _searchError =
            localizedErrorMessage(e, chinese: context.isChinese) ??
            context.tr(
              '搜索失败，请检查网络或输入内容',
              'Search failed. Check your connection and query.',
            ),
      );
    } finally {
      if (mounted) setState(() => _searching = false);
    }
  }

  Future<void> _bindBangumi(BangumiSubject candidate) async {
    final al = _alMedia;
    if (al == null || _saving || !_epochsValid) return;
    setState(() {
      _saving = true;
      _searchError = null;
    });
    try {
      final link = await widget.bookLinks.pair(
        bangumiBookId: candidate.id,
        aniListMangaId: al.id,
        bangumiTitle: candidate.title,
        aniListTitle: al.bestTitle,
      );
      if (!mounted || !_epochsValid) return;
      setState(() {
        _manualLink = link;
        _bgmSubject = candidate;
        _bgmResults = const [];
        _syncDefaultsFromDirection(force: true);
      });
      showSuccessToast(context, context.tr('已绑定双站书籍配对', 'Book pairing saved'));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _bindAniList(AniListMediaInfo candidate) async {
    final bgm = _bgmSubject;
    if (bgm == null || _saving || !_epochsValid) return;
    setState(() {
      _saving = true;
      _searchError = null;
    });
    try {
      // Fetch full details if needed before aligning progress.
      final full = await app.anilist.fetchMedia(
        id: candidate.id,
        token: app.anilistToken,
        includeRichDetails: true,
      );
      if (!mounted || !_epochsValid) return;
      final resolved = (full != null && full.isManga && !full.isAdult)
          ? full
          : candidate;
      final link = await widget.bookLinks.pair(
        bangumiBookId: bgm.id,
        aniListMangaId: resolved.id,
        bangumiTitle: bgm.title,
        aniListTitle: resolved.bestTitle,
      );
      if (!mounted || !_epochsValid) return;
      setState(() {
        _manualLink = link;
        _alMedia = resolved;
        _alResults = const [];
        _syncDefaultsFromDirection(force: true);
      });
      showSuccessToast(context, context.tr('已绑定双站书籍配对', 'Book pairing saved'));
    } catch (_) {
      if (!mounted || !_epochsValid) return;
      setState(
        () => _searchError = context.tr(
          '绑定失败，请稍后重试',
          'Could not save pairing. Please try again.',
        ),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _unpair() async {
    if (_saving || !_epochsValid || !_isBook) return;
    setState(() => _saving = true);
    try {
      if (widget.initialBangumi != null) {
        await widget.bookLinks.unpairByBangumi(widget.initialBangumi!.id);
      } else if (widget.initialAniList != null) {
        await widget.bookLinks.unpairByAniList(widget.initialAniList!.id);
      }
      if (!mounted || !_epochsValid) return;
      setState(() {
        _manualLink = null;
        if (widget.initialBangumi == null) _bgmSubject = null;
        if (widget.initialAniList == null) _alMedia = null;
        _error = null;
      });
      showSuccessToast(context, context.tr('已解除书籍配对', 'Book pairing removed'));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  String? _validateNumbers() {
    final p = _progressCtrl.wholeNumber;
    final v = _isBook ? _volumesCtrl.wholeNumber : 0;
    if (p == null || v == null) {
      return context.tr(
        '请输入非负整数（支持全角数字，不支持小数、分隔符或换行）。',
        'Enter non-negative whole numbers (ASCII or fullwidth digits only; no decimals, separators, or line breaks).',
      );
    }
    return null;
  }

  Future<void> _applyAlignment() async {
    if (_saving || !_epochsValid) return;
    final bgm = _bgmSubject;
    final al = _alMedia;
    if (bgm == null || al == null) return;
    final numberProblem = _validateNumbers();
    if (numberProblem != null) {
      setState(() => _error = numberProblem);
      return;
    }

    final targetProgress = _progressCtrl.wholeNumber!;
    final targetVolumes = _isBook ? _volumesCtrl.wholeNumber! : 0;
    final bgmEntry = _bgmEntry;
    final alEntry = _alEntry;

    if (_direction == CrossTrackerDirection.bangumiToAniList) {
      if (!app.isAniListAuthenticated) {
        setState(
          () => _error = context.tr(
            '请先连接并授权 AniList 账号后再更新。',
            'Connect and authorize your AniList account before updating.',
          ),
        );
        return;
      }
      if (bgmEntry == null) {
        setState(
          () => _error = context.tr(
            'Bangumi 尚无此条目的收藏记录，请先添加或切换方向。',
            'No Bangumi entry exists yet. Add one or switch direction.',
          ),
        );
        return;
      }
    } else {
      if (alEntry == null) {
        setState(
          () => _error = context.tr(
            'AniList 尚无此条目的列表记录，请先添加或切换方向。',
            'No AniList entry exists yet. Add one or switch direction.',
          ),
        );
        return;
      }
    }

    FocusScope.of(context).unfocus();
    setState(() {
      _saving = true;
      _error = null;
    });

    final route = ModalRoute.of(context);
    try {
      if (_direction == CrossTrackerDirection.bangumiToAniList) {
        final preservedVolumes = _isBook
            ? (targetVolumes > 0
                  ? targetVolumes
                  : (alEntry?.progressVolumes ?? 0))
            : (alEntry?.progressVolumes ?? 0);
        // Never downgrade a private entry or leak a private Bangumi entry.
        final isPrivate =
            alEntry?.isPrivate == true ||
            bgmEntry!.isPrivate ||
            !app.anilistPublicUpdates;
        final draft = AniListMediaListEntry(
          id: alEntry?.id ?? 0,
          mediaId: al.id,
          status: bangumiToAniListStatus(bgmEntry!.status),
          progress: targetProgress,
          progressVolumes: preservedVolumes,
          score: alEntry?.score ?? 0,
          viewerScore: alEntry?.viewerScore,
          repeat: alEntry?.repeat ?? 0,
          priority: alEntry?.priority ?? 0,
          startedAt: alEntry?.startedAt ?? const AniListDate(),
          completedAt: alEntry?.completedAt ?? const AniListDate(),
          hiddenFromStatusLists: alEntry?.hiddenFromStatusLists ?? false,
          customLists: alEntry?.customLists ?? const {},
          advancedScores: alEntry?.advancedScores ?? const {},
          isPrivate: isPrivate,
          notes: alEntry?.notes ?? '',
        );
        final saved = await app.saveAniListDraft(
          media: al,
          original: alEntry,
          draft: draft,
          scoreFormat: app.anilistUser?.scoreFormat,
        );
        if (!mounted || !_epochsValid) return;
        if (saved == null) {
          setState(
            () => _error = context.tr(
              '账号已变更，请重新打开',
              'Your account changed. Reopen this sheet.',
            ),
          );
          return;
        }
      } else {
        final preservedVolumes = _isBook
            ? (targetVolumes > 0 ? targetVolumes : (bgmEntry?.volStatus ?? 0))
            : (bgmEntry?.volStatus ?? 0);
        final isPrivate = bgmEntry?.isPrivate == true || alEntry!.isPrivate;
        final nextEntry = BangumiEntry(
          subject: bgm,
          status: aniListToBangumiStatus(alEntry!.status),
          rate: bgmEntry?.rate ?? 0,
          progress: _isBook ? targetProgress : (bgmEntry?.progress ?? 0),
          volStatus: preservedVolumes,
          comment: bgmEntry?.comment ?? '',
          tags: bgmEntry?.tags ?? const [],
          isPrivate: isPrivate,
        );
        await app.bangumi.save(nextEntry, expected: bgmEntry, verify: true);
        if (!mounted || !_epochsValid) return;
        if (!_isBook && targetProgress > (bgmEntry?.progress ?? 0)) {
          final eps = await app.bangumi.client.episodes(bgm.id, type: 0);
          if (!mounted || !_epochsValid) return;
          final toMark = eps
              .where(
                (e) =>
                    e.sort >= 1 &&
                    e.sort <= targetProgress &&
                    app.bangumi.episodeState(e.id) !=
                        BangumiEpisodeState.watched,
              )
              .toList();
          if (toMark.isNotEmpty) {
            await app.bangumi.setEpisodes(
              bgm,
              toMark,
              BangumiEpisodeState.watched,
            );
            if (!mounted || !_epochsValid) return;
          }
        }
      }
      if (mounted && _epochsValid && route?.isCurrent == true) {
        Navigator.of(context).pop(true);
        showSuccessToast(
          context,
          _direction == CrossTrackerDirection.bangumiToAniList
              ? context.tr(
                  '已按 Bangumi 更新 AniList',
                  'Updated AniList from Bangumi',
                )
              : context.tr(
                  '已按 AniList 更新 Bangumi',
                  'Updated Bangumi from AniList',
                ),
        );
      }
    } catch (e) {
      if (!mounted || !_epochsValid) return;
      setState(
        () => _error =
            localizedErrorMessage(e, chinese: context.isChinese) ??
            aniListError(context, e),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _snapshotCard(
    BuildContext context, {
    required String site,
    required IconData icon,
    required String title,
    required String status,
    required String progress,
    required String volumes,
    required String score,
    required String visibility,
  }) {
    final text = Theme.of(context).textTheme;
    final scheme = context.nouveau.scheme;
    return PrismGroupedCard(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(icon, size: 16, color: scheme.primary),
                  const SizedBox(width: 6),
                  Expanded(child: Text(site, style: text.labelLarge)),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
              ),
              const NouveauDivider(height: 14),
              Text(
                '${context.tr('状态', 'Status')}：$status',
                style: text.bodySmall,
              ),
              Text(
                '${_isBook ? context.tr('话数', 'Chapters') : context.tr('集数', 'Episodes')}：$progress',
                style: text.bodySmall,
              ),
              if (_isBook)
                Text(
                  '${context.tr('卷数', 'Volumes')}：$volumes',
                  style: text.bodySmall,
                ),
              Text(
                '${context.tr('评分', 'Score')}：$score',
                style: text.bodySmall,
              ),
              Text(
                '${context.tr('可见性', 'Visibility')}：$visibility',
                style: text.bodySmall,
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _numberField({
    required Key fieldKey,
    required String label,
    required TextEditingController controller,
    required ValueChanged<String> onChanged,
  }) {
    final text = Theme.of(context).textTheme;
    final invalid =
        controller.text.trim().isNotEmpty && controller.wholeNumber == null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(label, style: text.labelMedium),
        const SizedBox(height: 4),
        NouveauPillFieldSurface(
          height: (MediaQuery.textScalerOf(context).scale(16) * 1.6 + 16).clamp(
            44.0,
            130.0,
          ),
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Center(
            child: Semantics(
              label: label,
              child: NouveauTextField(
                fieldKey: fieldKey,
                controller: controller,
                enabled: !_saving,
                keyboardType: TextInputType.number,
                // Keep pasted newlines intact so lossless validation rejects them.
                minLines: 1,
                maxLines: 2,
                textAlign: TextAlign.center,
                textAlignVertical: TextAlignVertical.center,
                variant: NouveauFieldStyle.embedded,
                size: NouveauControlSize.compact,
                onChanged: onChanged,
              ),
            ),
          ),
        ),
        if (invalid) ...[
          const SizedBox(height: 4),
          NouveauFormMessage.error(
            context.tr(
              '请输入非负整数（不支持小数或换行）',
              'Enter a whole number (no decimals or line breaks).',
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildPairingPrompt(BuildContext context) {
    final needBangumi = _bgmSubject == null;
    final text = Theme.of(context).textTheme;
    return ExcludeFocus(
      excluding: _saving || _searching,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            _isBook
                ? needBangumi
                      ? context.tr(
                          '尚未绑定对应的 Bangumi 书籍。可输入书名、编号或 bgm.tv 书籍链接搜索配对。',
                          'No paired Bangumi book yet. Search by title, ID, or bgm.tv subject URL.',
                        )
                      : context.tr(
                          '尚未绑定对应的 AniList 漫画/小说。可输入书名、编号或 anilist.co/manga 链接搜索配对。',
                          'No paired AniList manga/novel yet. Search by title, ID, or anilist.co/manga URL.',
                        )
                : context.tr(
                    '本地动画索引未找到对应的双站条目。请确认作品是否为同一季。',
                    'No cross-site anime mapping found in the bundled index.',
                  ),
            style: text.bodySmall,
          ),
          if (_isBook) ...[
            const SizedBox(height: 12),
            NouveauPillFieldSurface(
              child: NouveauTextField(
                fieldKey: const ValueKey('align-pair-query'),
                controller: _pairCtrl,
                enabled: !_saving && !_searching,
                variant: NouveauFieldStyle.embedded,
                hint: needBangumi
                    ? context.tr(
                        '书名 / ID / bgm.tv 链接',
                        'Title / ID / bgm.tv URL',
                      )
                    : context.tr(
                        '书名 / ID / anilist.co/manga 链接',
                        'Title / ID / anilist.co/manga URL',
                      ),
                onSubmitted: (_) => _searchCandidates(),
              ),
            ),
            const SizedBox(height: 10),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: NouveauButton(
                key: const ValueKey('align-pair-search'),
                variant: NouveauButtonVariant.outlined,
                icon: const Icon(Icons.search_rounded, size: 18),
                loading: _searching,
                loadingLabel: context.tr('正在搜索…', 'Searching…'),
                label: Text(context.tr('搜索配对书籍', 'Search books')),
                onPressed: _saving || _searching ? null : _searchCandidates,
              ),
            ),
            if (_searchError case final err?) ...[
              const SizedBox(height: 8),
              NouveauFormMessage.error(err),
            ],
            if (_bgmResults.isNotEmpty) ...[
              const SizedBox(height: 10),
              PrismGroupedCard(
                children: [
                  for (final item in _bgmResults)
                    PrismListRow(
                      key: ValueKey('align-pick-bgm-${item.id}'),
                      leading: const PrismGlyphBadge(
                        icon: Icons.menu_book_rounded,
                      ),
                      title: bgmTitle(app, item),
                      subtitle: [
                        if (item.platform.isNotEmpty)
                          item.platform
                        else
                          bgmType(context, item.type),
                        if (item.year > 0) '${item.year}',
                        '#${item.id}',
                      ].join(' · '),
                      trailing: NouveauChip(
                        label: Text(context.tr('绑定', 'Pair')),
                      ),
                      onTap: _saving ? null : () => _bindBangumi(item),
                    ),
                ],
              ),
            ],
            if (_alResults.isNotEmpty) ...[
              const SizedBox(height: 10),
              PrismGroupedCard(
                children: [
                  for (final item in _alResults)
                    PrismListRow(
                      key: ValueKey('align-pick-al-${item.id}'),
                      leading: const PrismGlyphBadge(
                        icon: Icons.menu_book_rounded,
                      ),
                      title: item.bestTitle,
                      subtitle: [
                        if (item.format.isNotEmpty)
                          aniListLabel(item.format, chinese: context.isChinese),
                        if (item.seasonYear != null) '${item.seasonYear}',
                        '#${item.id}',
                      ].join(' · '),
                      trailing: NouveauChip(
                        label: Text(context.tr('绑定', 'Pair')),
                      ),
                      onTap: _saving ? null : () => _bindAniList(item),
                    ),
                ],
              ),
            ],
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = context.nouveau.scheme;
    final bgm = _bgmSubject;
    final al = _alMedia;
    final bgmEntry = _bgmEntry;
    final alEntry = _alEntry;

    return NouveauGlassBottomSheet(
      title: context.tr('双站进度核对', 'Cross-tracker alignment'),
      titleIcon: Icons.sync_alt_rounded,
      child: _resolving
          ? Padding(
              padding: const EdgeInsets.symmetric(vertical: 24),
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const NouveauSpinner(size: 28),
                    const SizedBox(height: 10),
                    Text(
                      context.tr('正在查找对应条目…', 'Looking up paired entry…'),
                      style: text.bodySmall,
                    ),
                  ],
                ),
              ),
            )
          : (bgm == null || al == null)
          ? _buildPairingPrompt(context)
          : ExcludeFocus(
              excluding: _saving,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_isBook && _manualLink != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          NouveauChip(
                            label: Text(
                              context.tr(
                                '手动书籍配对 · #${bgm.id} ↔ #${al.id}',
                                'Paired book · #${bgm.id} ↔ #${al.id}',
                              ),
                            ),
                          ),
                          NouveauButton(
                            key: const ValueKey('align-unpair'),
                            variant: NouveauButtonVariant.text,
                            icon: const Icon(Icons.link_off_rounded, size: 16),
                            label: Text(context.tr('解除配对', 'Unpair')),
                            onPressed: _saving ? null : _unpair,
                          ),
                        ],
                      ),
                    ),
                  LayoutBuilder(
                    builder: (context, bounds) {
                      final bgmCard = _snapshotCard(
                        context,
                        site: 'Bangumi',
                        icon: Icons.bookmark_rounded,
                        title: bgmTitle(app, bgm),
                        status: bgmEntry == null
                            ? context.tr('未记录', 'Not tracked')
                            : bangumiStatusLabel(
                                context,
                                bgmEntry.status,
                                type: bgm.type,
                              ),
                        progress: bgmEntry == null
                            ? '—'
                            : '${bgmEntry.progress}',
                        volumes: bgmEntry == null
                            ? '—'
                            : '${bgmEntry.volStatus}',
                        score: bgmEntry == null || bgmEntry.rate == 0
                            ? '—'
                            : '${bgmEntry.rate}/10',
                        visibility: bgmEntry == null
                            ? context.tr('未记录', '—')
                            : app.bangumi.viewer == null
                            ? context.tr('本机', 'Local')
                            : bgmEntry.isPrivate
                            ? context.tr('私密', 'Private')
                            : context.tr('公开', 'Public'),
                      );
                      final alCard = _snapshotCard(
                        context,
                        site: 'AniList',
                        icon: Icons.auto_stories_rounded,
                        title: al.bestTitle,
                        status: alEntry == null
                            ? context.tr('未记录', 'Not tracked')
                            : alEntry.status.labelFor(
                                al.kind,
                                chinese: context.isChinese,
                              ),
                        progress: alEntry == null ? '—' : '${alEntry.progress}',
                        volumes: alEntry == null
                            ? '—'
                            : '${alEntry.progressVolumes}',
                        score:
                            alEntry == null ||
                                (alEntry.score == 0 &&
                                    alEntry.viewerScore == null)
                            ? '—'
                            : '${alEntry.viewerScore ?? alEntry.score}',
                        visibility: !app.isAniListAuthenticated
                            ? context.tr('未连接', 'Signed out')
                            : alEntry == null
                            ? context.tr('未记录', '—')
                            : alEntry.isPrivate
                            ? context.tr('私密', 'Private')
                            : context.tr('公开', 'Public'),
                      );
                      if (bounds.maxWidth < 460) {
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            bgmCard,
                            const SizedBox(height: 8),
                            alCard,
                          ],
                        );
                      }
                      return Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(child: bgmCard),
                          const SizedBox(width: 10),
                          Expanded(child: alCard),
                        ],
                      );
                    },
                  ),
                  const SizedBox(height: 14),
                  Text(
                    context.tr('选择同步方向', 'Sync direction'),
                    style: text.labelLarge,
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      Semantics(
                        label: context.tr(
                          '以 Bangumi 更新 AniList',
                          'Update AniList from Bangumi',
                        ),
                        child: NouveauSelectablePill(
                          key: const ValueKey('align-dir-bgm-to-al'),
                          enabled: !_saving,
                          selected:
                              _direction ==
                              CrossTrackerDirection.bangumiToAniList,
                          label: context.tr('更新 AniList', 'Update AniList'),
                          onTap: () {
                            if (_saving ||
                                _direction ==
                                    CrossTrackerDirection.bangumiToAniList) {
                              return;
                            }
                            setState(() {
                              _direction =
                                  CrossTrackerDirection.bangumiToAniList;
                              _error = null;
                              _syncDefaultsFromDirection(force: true);
                            });
                          },
                        ),
                      ),
                      Semantics(
                        label: context.tr(
                          '以 AniList 更新 Bangumi',
                          'Update Bangumi from AniList',
                        ),
                        child: NouveauSelectablePill(
                          key: const ValueKey('align-dir-al-to-bgm'),
                          enabled: !_saving,
                          selected:
                              _direction ==
                              CrossTrackerDirection.aniListToBangumi,
                          label: context.tr('更新 Bangumi', 'Update Bangumi'),
                          onTap: () {
                            if (_saving ||
                                _direction ==
                                    CrossTrackerDirection.aniListToBangumi) {
                              return;
                            }
                            setState(() {
                              _direction =
                                  CrossTrackerDirection.aniListToBangumi;
                              _error = null;
                              _syncDefaultsFromDirection(force: true);
                            });
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    _direction == CrossTrackerDirection.bangumiToAniList
                        ? context.tr(
                            '当前：以 Bangumi 更新 AniList',
                            'Current: Update AniList from Bangumi',
                          )
                        : context.tr(
                            '当前：以 AniList 更新 Bangumi',
                            'Current: Update Bangumi from AniList',
                          ),
                    style: text.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 14),
                  _numberField(
                    fieldKey: const ValueKey('align-target-progress'),
                    label: _isBook
                        ? context.tr('目标已读话数', 'Target chapters')
                        : context.tr('目标已看集数', 'Target episodes'),
                    controller: _progressCtrl,
                    onChanged: (_) => setState(() {
                      _progressEdited = true;
                      _error = null;
                    }),
                  ),
                  if (_isBook) ...[
                    const SizedBox(height: 10),
                    _numberField(
                      fieldKey: const ValueKey('align-target-volumes'),
                      label: context.tr('目标已读卷数', 'Target volumes'),
                      controller: _volumesCtrl,
                      onChanged: (_) => setState(() {
                        _volumesEdited = true;
                        _error = null;
                      }),
                    ),
                  ],
                  const SizedBox(height: 10),
                  Text(
                    context.tr(
                      '同步时会保留目标条目已有的评分、短评/笔记、标签、私密可见性及缺失的卷数。',
                      'Preserves existing target scores, notes/comments, tags, private visibility, and missing volumes.',
                    ),
                    style: text.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  if (_error case final err?) ...[
                    const SizedBox(height: 10),
                    NouveauFormMessage.error(err),
                  ],
                  const SizedBox(height: 14),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      NouveauButton(
                        key: const ValueKey('align-apply'),
                        loading: _saving,
                        loadingLabel: context.tr('正在同步…', 'Syncing…'),
                        icon: const Icon(Icons.sync_rounded, size: 18),
                        label: Text(context.tr('确认对齐', 'Apply alignment')),
                        onPressed: _saving ? null : _applyAlignment,
                      ),
                      NouveauButton(
                        variant: NouveauButtonVariant.outlined,
                        label: Text(context.tr('取消', 'Cancel')),
                        onPressed: _saving
                            ? null
                            : () => Navigator.of(context).pop(),
                      ),
                    ],
                  ),
                ],
              ),
            ),
    );
  }
}
