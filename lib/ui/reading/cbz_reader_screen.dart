import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shiori/data/reading/cbz_archive.dart';
import 'package:shiori/data/reading/cbz_history.dart';
import 'package:shiori/data/reading/reading_tracker_target.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/reading/reading_progress_sync_sheet.dart';
import 'package:shiori_ui/shiori_ui.dart';

/// Local CBZ comic reader supporting single-page flip mode, fit-width webtoon
/// strip mode, orientation-safe resume, keyboard navigation, and corrupt-page
/// recovery using only `package:shiori_ui/shiori_ui.dart` controls.
class CbzReaderScreen extends StatefulWidget {
  const CbzReaderScreen({
    super.key,
    this.title,
    this.initialArchive,
    this.loader,
    this.history,
    this.controller,
    this.trackerTarget,
  });

  final String? title;
  final CbzArchive? initialArchive;
  final Future<CbzArchive?> Function()? loader;
  final CbzHistory? history;
  final AppController? controller;
  final ReadingTrackerTarget? trackerTarget;

  @override
  State<CbzReaderScreen> createState() => _CbzReaderScreenState();
}

class _CbzReaderScreenState extends State<CbzReaderScreen> {
  static const int _maxCachedPages = 8;

  late final CbzHistory _history;
  final FocusNode _keyboardFocus = FocusNode();
  PageController? _pageController;
  ScrollController? _stripController;

  CbzArchive? _archive;
  CbzException? _openError;
  bool _opening = false;

  CbzReaderPrefs _prefs = const CbzReaderPrefs();
  CbzReadMode _mode = CbzReadMode.flip;
  int _pageIndex = 0;
  double _stripOffsetFraction = 0.0;
  Size? _lastViewportSize;
  bool _restoringScroll = false;
  bool _isLandscapeSpread = false;

  final Map<int, Uint8List> _pageCache = {};
  final Map<int, String> _pageErrors = {};
  Uint8List? _lastGoodBytes;
  int? _lastGoodIndex;

  List<CbzProgress> _recent = const [];
  bool _resumedNoticeShown = false;

  @override
  void initState() {
    super.initState();
    _history = widget.history ?? CbzHistory();
    _stripController = ScrollController();
    unawaited(_loadPrefsAndRecent());
    if (widget.initialArchive != null) {
      unawaited(_attachArchive(widget.initialArchive!, checkHistory: true));
    }
  }

  Future<void> _loadPrefsAndRecent() async {
    try {
      final prefs = await _history.loadPrefs();
      final list = await _history.loadAll();
      if (!mounted) return;
      setState(() {
        _prefs = prefs;
        _recent = list;
        if (_archive == null) {
          _mode = prefs.defaultMode;
        }
      });
    } catch (_) {
      // Unreadable preferences never block opening a local archive.
    }
  }

  Future<void> _updatePrefs(CbzReaderPrefs next) async {
    final archive = _archive;
    setState(() {
      _prefs = next;
      if (archive != null && _mode != CbzReadMode.strip) {
        final spreads = CbzSpreadLayout.buildSpreads(
          archive.pageCount,
          coverAlone: next.coverAlone,
        );
        final initial = _isLandscapeSpread && next.landscapeSpread
            ? CbzSpreadLayout.spreadIndexForPage(spreads, _pageIndex)
            : _pageIndex;
        _pageController?.dispose();
        _pageController = PageController(initialPage: initial);
      }
    });
    try {
      await _history.savePrefs(next);
    } catch (_) {}
  }

  @override
  void dispose() {
    _saveProgress();
    _keyboardFocus.dispose();
    _pageController?.dispose();
    _stripController?.dispose();
    super.dispose();
  }

  Future<void> _pickArchive() async {
    if (_opening) return;
    setState(() {
      _opening = true;
      _openError = null;
    });
    try {
      final opened = await (widget.loader ?? CbzArchive.pickAndOpen)();
      if (!mounted) return;
      if (opened == null) {
        setState(() => _opening = false);
        return;
      }
      await _attachArchive(opened, checkHistory: true);
    } on CbzException catch (error) {
      if (!mounted) return;
      setState(() {
        _opening = false;
        _openError = error;
      });
    }
  }

  Future<void> _attachArchive(
    CbzArchive archive, {
    required bool checkHistory,
  }) async {
    CbzProgress? saved;
    CbzReaderPrefs loadedPrefs = _prefs;
    if (checkHistory) {
      try {
        loadedPrefs = await _history.loadPrefs();
        saved = await _history.lookup(archive.digest);
      } catch (_) {}
    }
    if (!mounted) return;

    final maxPage = archive.pageCount - 1;
    final resumeIndex = saved == null ? 0 : saved.pageIndex.clamp(0, maxPage);
    final resumeFraction = saved == null
        ? 0.0
        : saved.stripOffsetFraction.clamp(0.0, 1.0);
    final resumeMode = saved?.mode ?? loadedPrefs.defaultMode;

    _pageController?.dispose();
    _pageController = PageController(initialPage: resumeIndex);

    setState(() {
      _prefs = loadedPrefs;
      _opening = false;
      _openError = null;
      _archive = archive;
      _mode = resumeMode;
      _pageIndex = resumeIndex;
      _stripOffsetFraction = resumeFraction;
      _pageCache.clear();
      _pageErrors.clear();
      _lastGoodBytes = null;
      _lastGoodIndex = null;
      _resumedNoticeShown = false;
    });

    if (resumeMode == CbzReadMode.strip && resumeFraction > 0) {
      _scheduleStripRestore();
    }
    if (saved != null && !_resumedNoticeShown) {
      _resumedNoticeShown = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || ModalRoute.isCurrentOf(context) == false) return;
        showNouveauToast(
          context,
          context.tr(
            '已续读至第 ${resumeIndex + 1} 页',
            'Resumed at page ${resumeIndex + 1}',
          ),
          icon: Icons.bookmark_added_rounded,
          position: NouveauToastPosition.top,
        );
      });
    }
    unawaited(_saveProgress());
  }

  void _switchMode(CbzReadMode next) {
    final archive = _archive;
    if (archive == null || next == _mode) return;
    setState(() {
      _mode = next;
      _prefs = _prefs.copyWith(defaultMode: next);
      if (next == CbzReadMode.strip) {
        _stripOffsetFraction = archive.pageCount <= 1
            ? 0.0
            : (_pageIndex / (archive.pageCount - 1)).clamp(0.0, 1.0);
      } else {
        final spreads = CbzSpreadLayout.buildSpreads(
          archive.pageCount,
          coverAlone: _prefs.coverAlone,
        );
        final initial = _isLandscapeSpread && _prefs.landscapeSpread
            ? CbzSpreadLayout.spreadIndexForPage(spreads, _pageIndex)
            : _pageIndex;
        _pageController?.dispose();
        _pageController = PageController(initialPage: initial);
      }
    });
    if (next == CbzReadMode.strip) {
      _scheduleStripRestore();
    }
    unawaited(_saveProgress());
    unawaited(_history.savePrefs(_prefs));
  }

  void _scheduleStripRestore() {
    if (_restoringScroll) return;
    _restoringScroll = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _restoringScroll = false;
      if (!mounted || _mode != CbzReadMode.strip) return;
      final controller = _stripController;
      if (controller == null || !controller.hasClients) return;
      final maxExtent = controller.position.maxScrollExtent;
      if (maxExtent <= 0) return;
      final target = (_stripOffsetFraction.clamp(0.0, 1.0) * maxExtent).clamp(
        0.0,
        maxExtent,
      );
      if ((controller.offset - target).abs() > 1.0) {
        controller.jumpTo(target);
      }
    });
  }

  void _jumpToPage(int target) {
    final archive = _archive;
    if (archive == null) return;
    final clamped = target.clamp(0, archive.pageCount - 1);
    if (clamped == _pageIndex && _mode != CbzReadMode.strip) return;
    setState(() {
      _pageIndex = clamped;
      _stripOffsetFraction = archive.pageCount <= 1
          ? 0.0
          : clamped / (archive.pageCount - 1);
    });
    if (_mode != CbzReadMode.strip) {
      final controller = _pageController;
      if (controller != null && controller.hasClients) {
        final spreads = CbzSpreadLayout.buildSpreads(
          archive.pageCount,
          coverAlone: _prefs.coverAlone,
        );
        final pageTarget = _isLandscapeSpread
            ? CbzSpreadLayout.spreadIndexForPage(spreads, clamped)
            : clamped;
        controller.jumpToPage(pageTarget);
      }
    } else {
      _scheduleStripRestore();
    }
    unawaited(_saveProgress());
  }

  void _stepForward() {
    final archive = _archive;
    if (archive == null) return;
    if (_mode == CbzReadMode.strip) {
      final controller = _stripController;
      if (controller != null && controller.hasClients) {
        final next =
            (controller.offset + controller.position.viewportDimension * 0.85)
                .clamp(0.0, controller.position.maxScrollExtent);
        controller.jumpTo(next);
        return;
      }
    }
    if (_isLandscapeSpread) {
      final spreads = CbzSpreadLayout.buildSpreads(
        archive.pageCount,
        coverAlone: _prefs.coverAlone,
      );
      final currentSpread = CbzSpreadLayout.spreadIndexForPage(
        spreads,
        _pageIndex,
      );
      if (currentSpread >= spreads.length - 1) return;
      _jumpToPage(spreads[currentSpread + 1].first);
      return;
    }
    if (_pageIndex >= archive.pageCount - 1) return;
    _jumpToPage(_pageIndex + 1);
  }

  void _stepBackward() {
    final archive = _archive;
    if (archive == null) return;
    if (_mode == CbzReadMode.strip) {
      final controller = _stripController;
      if (controller != null && controller.hasClients) {
        final prev =
            (controller.offset - controller.position.viewportDimension * 0.85)
                .clamp(0.0, controller.position.maxScrollExtent);
        controller.jumpTo(prev);
        return;
      }
    }
    if (_isLandscapeSpread) {
      final spreads = CbzSpreadLayout.buildSpreads(
        archive.pageCount,
        coverAlone: _prefs.coverAlone,
      );
      final currentSpread = CbzSpreadLayout.spreadIndexForPage(
        spreads,
        _pageIndex,
      );
      if (currentSpread <= 0) return;
      _jumpToPage(spreads[currentSpread - 1].first);
      return;
    }
    if (_pageIndex <= 0) return;
    _jumpToPage(_pageIndex - 1);
  }

  KeyEventResult _handleKeyEvent(FocusNode _, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    final isRtl = _mode == CbzReadMode.rtl;
    if (key == LogicalKeyboardKey.pageDown || key == LogicalKeyboardKey.space) {
      _stepForward();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.pageUp) {
      _stepBackward();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      if (isRtl) {
        _stepBackward();
      } else {
        _stepForward();
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft) {
      if (isRtl) {
        _stepForward();
      } else {
        _stepBackward();
      }
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _onFlipPageChanged(int index) {
    final archive = _archive;
    if (archive == null) return;
    final int clamped;
    if (_isLandscapeSpread) {
      final spreads = CbzSpreadLayout.buildSpreads(
        archive.pageCount,
        coverAlone: _prefs.coverAlone,
      );
      final spreadIdx = index.clamp(0, spreads.length - 1);
      clamped = spreads[spreadIdx].first.clamp(0, archive.pageCount - 1);
    } else {
      clamped = index.clamp(0, archive.pageCount - 1);
    }
    setState(() {
      _pageIndex = clamped;
      _stripOffsetFraction = archive.pageCount <= 1
          ? 0.0
          : clamped / (archive.pageCount - 1);
    });
    unawaited(_saveProgress());
  }

  bool _onStripScroll(ScrollNotification notification) {
    final archive = _archive;
    if (archive == null || notification.metrics.axis != Axis.vertical) {
      return false;
    }
    final maxExtent = notification.metrics.maxScrollExtent;
    final fraction = maxExtent <= 0
        ? 0.0
        : (notification.metrics.pixels / maxExtent).clamp(0.0, 1.0);
    final approxPage = archive.pageCount <= 1
        ? 0
        : (fraction * (archive.pageCount - 1)).round().clamp(
            0,
            archive.pageCount - 1,
          );
    if ((fraction - _stripOffsetFraction).abs() > 0.005 ||
        approxPage != _pageIndex) {
      setState(() {
        _stripOffsetFraction = fraction;
        _pageIndex = approxPage;
      });
    }
    if (notification is ScrollEndNotification) {
      unawaited(_saveProgress());
    }
    return false;
  }

  Future<void> _saveProgress() async {
    final archive = _archive;
    if (archive == null) return;
    try {
      await _history.save(
        archiveDigest: archive.digest,
        label: archive.label,
        pageIndex: _pageIndex,
        pageCount: archive.pageCount,
        stripOffsetFraction: _stripOffsetFraction,
        mode: _mode,
      );
      if (mounted) {
        final list = await _history.loadAll();
        if (mounted) setState(() => _recent = list);
      }
    } catch (_) {
      // Storage failures never disrupt reading.
    }
  }

  Uint8List? _loadPageBytes(int index) {
    final archive = _archive;
    if (archive == null) return null;
    if (_pageCache.containsKey(index)) {
      final value = _pageCache.remove(index)!;
      _pageCache[index] = value;
      return value;
    }
    if (_pageErrors.containsKey(index)) return null;
    try {
      final bytes = archive.extractPage(index);
      if (_pageCache.length >= _maxCachedPages) {
        _pageCache.remove(_pageCache.keys.first);
      }
      _pageCache[index] = bytes;
      return bytes;
    } on CbzException catch (error) {
      _pageErrors[index] = error.localized(context.isChinese);
      return null;
    } catch (_) {
      _pageErrors[index] = context.tr(
        '该页面无法读取，请重试。',
        'Could not read this page. Try again.',
      );
      return null;
    }
  }

  void _retryPage(int index) {
    setState(() {
      _pageCache.remove(index);
      _pageErrors.remove(index);
    });
  }

  void _markDecoded(int index, Uint8List bytes) {
    _lastGoodBytes = bytes;
    _lastGoodIndex = index;
  }

  Future<void> _openHistorySheet() async {
    await _loadPrefsAndRecent();
    if (!mounted) return;
    await showNouveauGlassBottomSheet<void>(
      context: context,
      title: context.tr('本机续读记录', 'Local reading history'),
      titleIcon: Icons.history_rounded,
      child: StatefulBuilder(
        builder: (sheet, update) {
          if (_recent.isEmpty) {
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Text(
                sheet.tr('暂无续读记录。', 'No saved CBZ progress yet.'),
                style: Theme.of(sheet).textTheme.bodyMedium,
                textAlign: TextAlign.center,
              ),
            );
          }

          Future<void> removeOne(String digest) async {
            await _history.remove(digest);
            final refreshed = await _history.loadAll();
            if (!mounted) return;
            setState(() => _recent = refreshed);
            if (sheet.mounted) update(() {});
          }

          Future<void> clearAll() async {
            final confirmed = await showNouveauConfirmation(
              context: sheet,
              title: sheet.tr('清空全部续读记录？', 'Clear all CBZ history?'),
              message: sheet.tr(
                '将移除所有本机漫画的续读页码和滚动位置，不会删除原文件。',
                'Removes saved pages and scroll offsets for all local archives. Original files are untouched.',
              ),
              confirmLabel: sheet.tr('清空', 'Clear all'),
              destructive: true,
              icon: Icons.delete_sweep_outlined,
            );
            if (!confirmed) return;
            await _history.clear();
            if (!mounted) return;
            setState(() => _recent = const []);
            if (sheet.mounted) update(() {});
          }

          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: NouveauButton(
                  variant: NouveauButtonVariant.text,
                  destructive: true,
                  size: NouveauControlSize.compact,
                  icon: const Icon(Icons.delete_sweep_outlined),
                  label: Text(sheet.tr('清空全部', 'Clear all')),
                  onPressed: clearAll,
                ),
              ),
              const SizedBox(height: 6),
              PrismGroupedCard(
                children: [
                  for (final entry in _recent)
                    PrismListRow(
                      titleMaxLines: null,
                      subtitleMaxLines: null,
                      leading: PrismGlyphBadge(
                        icon: entry.mode == CbzReadMode.strip
                            ? Icons.view_day_outlined
                            : Icons.menu_book_rounded,
                      ),
                      title: entry.label,
                      subtitle: sheet.tr(
                        '第 ${entry.pageIndex + 1} / ${entry.pageCount} 页 · ${entry.mode == CbzReadMode.strip ? '条漫适宽' : '单页翻阅'}',
                        'Page ${entry.pageIndex + 1} of ${entry.pageCount} · ${entry.mode == CbzReadMode.strip ? 'Strip' : 'Flip'}',
                      ),
                      trailing: NouveauIconButton(
                        tooltip: sheet.tr('删除记录', 'Delete entry'),
                        icon: const Icon(Icons.delete_outline_rounded),
                        size: NouveauControlSize.compact,
                        onPressed: () => removeOne(entry.archiveDigest),
                      ),
                    ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }

  bool get _canSync =>
      widget.controller != null &&
      widget.trackerTarget != null &&
      widget.trackerTarget!.hasTrackableId;

  Future<void> _openSyncSheet() async {
    final controller = widget.controller;
    final target = widget.trackerTarget;
    final archive = _archive;
    if (controller == null || target == null || archive == null) return;
    final refined = target.inferFrom(
      titleText: widget.title,
      filename: archive.label,
      sourceLabel: widget.title ?? archive.label,
    );
    await showReadingProgressSyncSheet(
      context,
      controller: controller,
      target: refined,
      subtitleHint: context.tr(
        '当前漫画：${widget.title ?? archive.label}（第 ${_pageIndex + 1} / ${archive.pageCount} 页）',
        'Reading: ${widget.title ?? archive.label} (Page ${_pageIndex + 1} / ${archive.pageCount})',
      ),
    );
  }

  Future<void> _openLayoutSheet() async {
    await showNouveauModalSheet<void>(
      context: context,
      builder: (_) => _CbzLayoutSheet(initial: _prefs, onChanged: _updatePrefs),
    );
  }

  @override
  Widget build(BuildContext context) {
    final archive = _archive;
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final headerTitle =
        archive?.label ??
        widget.title ??
        context.tr('本机 CBZ 阅读', 'Local CBZ reader');
    final isFinalPage = archive != null && _pageIndex >= archive.pageCount - 1;

    return NouveauPage(
      appBar: NouveauAppBar(
        solid: true,
        title: Text(headerTitle),
        actions: [
          if (archive != null && _canSync)
            NouveauIconButton(
              key: const ValueKey('cbz_sync_progress'),
              tooltip: context.tr('回写阅读进度', 'Sync reading progress'),
              icon: const Icon(Icons.cloud_done_outlined),
              onPressed: _openSyncSheet,
            ),
          if (archive != null)
            NouveauIconButton(
              key: const ValueKey('cbz_layout_prefs'),
              tooltip: context.tr('阅读排版与双页', 'Layout & spread'),
              icon: const Icon(Icons.tune_rounded),
              onPressed: _openLayoutSheet,
            ),
          NouveauIconButton(
            tooltip: context.tr('打开本机 CBZ', 'Open local CBZ'),
            icon: const Icon(Icons.folder_open_outlined),
            onPressed: _opening ? null : _pickArchive,
          ),
          NouveauIconButton(
            tooltip: context.tr('续读记录', 'Reading history'),
            icon: const Icon(Icons.history_rounded),
            onPressed: _openHistorySheet,
          ),
        ],
      ),
      body: archive == null
          ? _emptyBody(context, bottomInset)
          : Focus(
              autofocus: true,
              focusNode: _keyboardFocus,
              onKeyEvent: _handleKeyEvent,
              child: LayoutBuilder(
                builder: (context, bounds) {
                  final viewport = bounds.biggest;
                  final isLandscape = bounds.maxWidth > bounds.maxHeight;
                  final nextSpread =
                      _mode != CbzReadMode.strip &&
                      isLandscape &&
                      _prefs.landscapeSpread;
                  final spreadChanged = nextSpread != _isLandscapeSpread;
                  _isLandscapeSpread = nextSpread;

                  if (spreadChanged ||
                      (_lastViewportSize != null &&
                          _lastViewportSize != viewport)) {
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (!mounted) return;
                      if (_mode == CbzReadMode.strip) {
                        _scheduleStripRestore();
                      } else {
                        final spreads = CbzSpreadLayout.buildSpreads(
                          archive.pageCount,
                          coverAlone: _prefs.coverAlone,
                        );
                        final target = nextSpread
                            ? CbzSpreadLayout.spreadIndexForPage(
                                spreads,
                                _pageIndex,
                              )
                            : _pageIndex;
                        final controller = _pageController;
                        if (controller != null && controller.hasClients) {
                          controller.jumpToPage(target);
                        }
                      }
                    });
                  }
                  _lastViewportSize = viewport;

                  final compactChrome = bounds.maxHeight < 460;
                  return Column(
                    children: [
                      Padding(
                        padding: EdgeInsets.fromLTRB(
                          14,
                          compactChrome ? 4 : 8,
                          14,
                          compactChrome ? 4 : 8,
                        ),
                        child: Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          alignment: WrapAlignment.center,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            PrismSegmentedPill<CbzReadMode>(
                              compact: true,
                              adaptToWidth: true,
                              selected: _mode,
                              onChanged: _switchMode,
                              options: [
                                PillOption(
                                  value: CbzReadMode.rtl,
                                  label: context.tr('右翻', 'RTL'),
                                  shortLabel: context.tr('右翻', 'RTL'),
                                  icon:
                                      Icons.format_textdirection_r_to_l_rounded,
                                ),
                                PillOption(
                                  value: CbzReadMode.flip,
                                  label: context.tr('左翻', 'LTR'),
                                  shortLabel: context.tr('左翻', 'LTR'),
                                  icon: Icons.menu_book_rounded,
                                ),
                                PillOption(
                                  value: CbzReadMode.strip,
                                  label: context.tr('条漫适宽', 'Strip'),
                                  shortLabel: context.tr('条漫', 'Strip'),
                                  icon: Icons.view_day_outlined,
                                ),
                              ],
                            ),
                            if (isLandscape && _mode != CbzReadMode.strip)
                              NouveauChip.choice(
                                key: const ValueKey('cbz_spread_chip'),
                                size: NouveauControlSize.compact,
                                selected: _prefs.landscapeSpread,
                                label: Text(context.tr('双页并排', 'Spread')),
                                onSelected: (selected) => unawaited(
                                  _updatePrefs(
                                    _prefs.copyWith(landscapeSpread: selected),
                                  ),
                                ),
                              ),
                            if (isLandscape &&
                                _mode != CbzReadMode.strip &&
                                _prefs.landscapeSpread)
                              NouveauChip.choice(
                                key: const ValueKey('cbz_cover_alone_chip'),
                                size: NouveauControlSize.compact,
                                selected: _prefs.coverAlone,
                                label: Text(context.tr('首页单占', 'Cover alone')),
                                onSelected: (selected) => unawaited(
                                  _updatePrefs(
                                    _prefs.copyWith(coverAlone: selected),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      Expanded(
                        child: _mode == CbzReadMode.strip
                            ? _buildStripReader(archive)
                            : _buildFlipReader(
                                archive,
                                reverse: _mode == CbzReadMode.rtl,
                                doublePage: nextSpread,
                              ),
                      ),
                      if (isFinalPage && _canSync)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(12, 6, 12, 2),
                          child: NouveauNoticeBanner(
                            key: const ValueKey('cbz_end_sync_banner'),
                            icon: Icons.cloud_done_outlined,
                            title: context.tr(
                              '已读至最后一页',
                              'Reached the last page',
                            ),
                            message: context.tr(
                              '确认后才会回写至 Bangumi / AniList。',
                              'Only updates Bangumi / AniList after you confirm.',
                            ),
                            actionLabel: context.tr('回写进度', 'Sync'),
                            onTap: _openSyncSheet,
                          ),
                        ),
                      _buildFooterBar(context, archive, bottomInset),
                    ],
                  );
                },
              ),
            ),
    );
  }

  Widget _emptyBody(BuildContext context, double bottomInset) {
    final isZh = context.isChinese;
    return CustomScrollView(
      slivers: [
        if (_openError case final error?)
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            sliver: SliverToBoxAdapter(
              child: NouveauNoticeBanner(
                icon: Icons.error_outline_rounded,
                iconColor: Theme.of(context).colorScheme.error,
                title: context.tr('无法打开压缩包', 'Could not open archive'),
                message: error.localized(isZh),
                actionLabel: context.tr('重新选择', 'Pick again'),
                onTap: _opening ? null : _pickArchive,
              ),
            ),
          ),
        if (_opening)
          const SliverPadding(
            padding: EdgeInsets.fromLTRB(16, 12, 16, 0),
            sliver: SliverToBoxAdapter(child: NouveauProgressBar()),
          ),
        if (_recent.isNotEmpty)
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            sliver: SliverToBoxAdapter(
              child: NouveauNoticeBanner(
                icon: Icons.history_rounded,
                title: context.tr('已有续读记录', 'Saved reading history'),
                message: context.tr(
                  '已记录 ${_recent.length} 本漫画的阅读位置（仅保存摘要与文件名）。',
                  '${_recent.length} local archives tracked by digest and filename only.',
                ),
                actionLabel: context.tr('查看', 'Manage'),
                onTap: _openHistorySheet,
              ),
            ),
          ),
        SliverFillRemaining(
          hasScrollBody: false,
          child: NouveauCrestEmptyState(
            title: context.tr('打开本机 CBZ 漫画', 'Open a local CBZ archive'),
            subtitle: context.tr(
              '支持日漫右翻、左翻、条漫适宽与横屏双页并排，单包上限 48 MiB。',
              'RTL/LTR flip, fit-width strip, landscape double-page spread and resume (48 MiB limit).',
            ),
            actionLabel: context.tr('选择 CBZ 文件', 'Choose CBZ file'),
            actionIcon: Icons.folder_open_outlined,
            onAction: _opening ? null : _pickArchive,
            bottomPadding: bottomInset + 24,
          ),
        ),
      ],
    );
  }

  Widget _buildSinglePage(CbzArchive archive, int index) {
    final bytes = _loadPageBytes(index);
    if (bytes == null) {
      return _pageFailureView(
        context,
        index,
        _pageErrors[index] ?? context.tr('页面读取失败', 'Could not read this page.'),
        keepPrevious: true,
      );
    }
    return _buildPageImage(
      context,
      index,
      bytes,
      fit: BoxFit.contain,
      keepPreviousOnError: true,
    );
  }

  Widget _buildFlipReader(
    CbzArchive archive, {
    required bool reverse,
    required bool doublePage,
  }) {
    final spreads = doublePage
        ? CbzSpreadLayout.buildSpreads(
            archive.pageCount,
            coverAlone: _prefs.coverAlone,
          )
        : const <List<int>>[];
    final initial = doublePage
        ? CbzSpreadLayout.spreadIndexForPage(spreads, _pageIndex)
        : _pageIndex;
    final controller = _pageController ??= PageController(initialPage: initial);
    return PageView.builder(
      key: ValueKey('cbz_page_view_${reverse}_$doublePage'),
      controller: controller,
      reverse: reverse,
      itemCount: doublePage ? spreads.length : archive.pageCount,
      onPageChanged: _onFlipPageChanged,
      itemBuilder: (context, index) {
        if (!doublePage) {
          return InteractiveViewer(
            minScale: 1.0,
            maxScale: 4.0,
            child: _buildSinglePage(archive, index),
          );
        }
        final spread = spreads[index];
        if (spread.length == 1) {
          return InteractiveViewer(
            minScale: 1.0,
            maxScale: 4.0,
            child: _buildSinglePage(archive, spread.first),
          );
        }
        final first = spread[0];
        final second = spread[1];
        // In Japanese RTL double-page spreads, the earlier page sits on the right.
        final leftIdx = reverse ? second : first;
        final rightIdx = reverse ? first : second;
        return InteractiveViewer(
          key: ValueKey('cbz_spread_viewer_$index'),
          minScale: 1.0,
          maxScale: 4.0,
          child: Row(
            key: ValueKey('cbz_spread_row_$index'),
            children: [
              Expanded(child: _buildSinglePage(archive, leftIdx)),
              Expanded(child: _buildSinglePage(archive, rightIdx)),
            ],
          ),
        );
      },
    );
  }

  Widget _buildStripReader(CbzArchive archive) {
    final controller = _stripController ??= ScrollController();
    return NotificationListener<ScrollNotification>(
      onNotification: _onStripScroll,
      child: ListView.builder(
        controller: controller,
        itemCount: archive.pageCount,
        itemBuilder: (context, index) {
          final bytes = _loadPageBytes(index);
          if (bytes == null) {
            return Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: NouveauNoticeBanner(
                icon: Icons.broken_image_outlined,
                iconColor: Theme.of(context).colorScheme.error,
                title: context.tr(
                  '第 ${index + 1} 页无法读取',
                  'Page ${index + 1} unreadable',
                ),
                message:
                    _pageErrors[index] ??
                    context.tr('页面数据可能已损坏。', 'This page may be corrupted.'),
                actionLabel: context.tr('重试', 'Retry'),
                onTap: () => _retryPage(index),
              ),
            );
          }
          return _buildPageImage(
            context,
            index,
            bytes,
            fit: BoxFit.fitWidth,
            keepPreviousOnError: false,
          );
        },
      ),
    );
  }

  Widget _buildPageImage(
    BuildContext context,
    int index,
    Uint8List bytes, {
    required BoxFit fit,
    required bool keepPreviousOnError,
  }) {
    final image = Image.memory(
      bytes,
      key: ValueKey('cbz-page-$index-${bytes.length}'),
      fit: fit,
      gaplessPlayback: true,
      semanticLabel: context.tr('第 ${index + 1} 页', 'Page ${index + 1}'),
      frameBuilder: (ctx, child, frame, wasSynchronouslyLoaded) {
        if (wasSynchronouslyLoaded || frame != null) {
          _markDecoded(index, bytes);
        }
        return child;
      },
      errorBuilder: (ctx, _, _) => _pageFailureView(
        ctx,
        index,
        ctx.tr('图片解码失败，可能已损坏。', 'Image failed to decode.'),
        keepPrevious: keepPreviousOnError,
      ),
    );

    if (fit == BoxFit.fitWidth) return image;
    return Center(child: image);
  }

  Widget _pageFailureView(
    BuildContext context,
    int index,
    String message, {
    required bool keepPrevious,
  }) {
    final previous = keepPrevious ? _lastGoodBytes : null;
    final previousIndex = _lastGoodIndex;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          NouveauNoticeBanner(
            icon: Icons.broken_image_outlined,
            iconColor: Theme.of(context).colorScheme.error,
            title: context.tr(
              '第 ${index + 1} 页无法显示',
              'Page ${index + 1} unavailable',
            ),
            message: message,
            actionLabel: context.tr('重试', 'Retry'),
            onTap: () => _retryPage(index),
          ),
          if (previous != null && previousIndex != null) ...[
            const SizedBox(height: 12),
            Text(
              context.tr(
                '继续显示上一张可读页面（第 ${previousIndex + 1} 页）',
                'Keeping the last readable page (${previousIndex + 1})',
              ),
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Image.memory(
              previous,
              fit: BoxFit.contain,
              height: 220,
              errorBuilder: (_, _, _) => const SizedBox.shrink(),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildFooterBar(
    BuildContext context,
    CbzArchive archive,
    double bottomInset,
  ) {
    final maxPage = archive.pageCount - 1;
    final atStart = _pageIndex <= 0;
    final atEnd = _pageIndex >= maxPage;
    return Padding(
      padding: EdgeInsets.fromLTRB(12, 6, 12, bottomInset + 8),
      child: NouveauContentPanel(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Row(
          children: [
            NouveauIconButton(
              tooltip: context.tr('上一页', 'Previous page'),
              icon: const Icon(Icons.chevron_left_rounded),
              size: NouveauControlSize.compact,
              onPressed: atStart && _mode == CbzReadMode.flip
                  ? null
                  : _stepBackward,
            ),
            Expanded(
              child: archive.pageCount > 1
                  ? NouveauSlider(
                      value: _pageIndex.toDouble(),
                      min: 0,
                      max: maxPage.toDouble(),
                      divisions: maxPage,
                      label: '${_pageIndex + 1} / ${archive.pageCount}',
                      semanticFormatterCallback: (value) => context.tr(
                        '第 ${value.round() + 1} 页，共 ${archive.pageCount} 页',
                        'Page ${value.round() + 1} of ${archive.pageCount}',
                      ),
                      onChanged: (value) => _jumpToPage(value.round()),
                    )
                  : const SizedBox.shrink(),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Text(
                '${_pageIndex + 1} / ${archive.pageCount}',
                style: Theme.of(context).textTheme.labelMedium,
              ),
            ),
            NouveauIconButton(
              tooltip: context.tr('下一页', 'Next page'),
              icon: const Icon(Icons.chevron_right_rounded),
              size: NouveauControlSize.compact,
              onPressed: atEnd && _mode == CbzReadMode.flip
                  ? null
                  : _stepForward,
            ),
          ],
        ),
      ),
    );
  }
}

class _CbzLayoutSheet extends StatefulWidget {
  const _CbzLayoutSheet({required this.initial, required this.onChanged});

  final CbzReaderPrefs initial;
  final Future<void> Function(CbzReaderPrefs next) onChanged;

  @override
  State<_CbzLayoutSheet> createState() => _CbzLayoutSheetState();
}

class _CbzLayoutSheetState extends State<_CbzLayoutSheet> {
  late CbzReaderPrefs _prefs = widget.initial;

  void _update(CbzReaderPrefs next) {
    setState(() => _prefs = next);
    unawaited(widget.onChanged(next));
  }

  @override
  Widget build(BuildContext context) {
    return NouveauGlassBottomSheet(
      title: context.tr('阅读排版与双页', 'Layout & spread'),
      titleIcon: Icons.tune_rounded,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          NouveauSwitchTile(
            key: const ValueKey('cbz_spread_switch'),
            contentPadding: EdgeInsets.zero,
            title: Text(context.tr('横屏双页并排', 'Landscape double-page spread')),
            subtitle: Text(
              context.tr(
                '宽于高且非条漫模式下并排显示两页，自动遵循右翻/左翻顺序。',
                'Pairs two pages side-by-side in landscape while respecting RTL/LTR order.',
              ),
            ),
            value: _prefs.landscapeSpread,
            onChanged: (value) =>
                _update(_prefs.copyWith(landscapeSpread: value)),
          ),
          NouveauSwitchTile(
            key: const ValueKey('cbz_cover_alone_switch'),
            contentPadding: EdgeInsets.zero,
            title: Text(context.tr('首页单占（封面偏移）', 'Cover alone offset')),
            subtitle: Text(
              context.tr(
                '第 1 页单独成跨页，从第 2–3 页开始配对展开。',
                'Keeps page 1 alone before pairing pages 2–3, 4–5, etc.',
              ),
            ),
            value: _prefs.coverAlone,
            onChanged: _prefs.landscapeSpread
                ? (value) => _update(_prefs.copyWith(coverAlone: value))
                : null,
          ),
        ],
      ),
    );
  }
}
