import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shiori/data/reading/epub_archive.dart';
import 'package:shiori/data/reading/epub_book.dart';
import 'package:shiori/data/reading/epub_history.dart';
import 'package:shiori/data/reading/reading_tracker_target.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/reading/reading_progress_sync_sheet.dart';
import 'package:shiori/ui/widgets/shiori_toast.dart';
import 'package:shiori_ui/shiori_ui.dart';

/// Injectable EPUB byte loader (defaults to [EpubPicker.pick]).
typedef EpubBytesLoader = Future<Uint8List?> Function();

String _epubErrorText(BuildContext context, EpubErrorKind kind) =>
    switch (kind) {
      EpubErrorKind.tooLarge => context.tr(
        '文件超过 24 MiB 大小限制',
        'File exceeds the 24 MiB limit',
      ),
      EpubErrorKind.tooManyEntries => context.tr(
        '压缩包条目超过 2,048 个上限',
        'Archive contains more than 2,048 entries',
      ),
      EpubErrorKind.entryTooLarge => context.tr(
        '单个章节或资源超过 4 MiB 解压上限',
        'An entry exceeds the 4 MiB uncompressed limit',
      ),
      EpubErrorKind.zipBomb => context.tr(
        '检测到异常压缩率，已阻止解压',
        'Blocked decompression due to suspicious compression ratio',
      ),
      EpubErrorKind.unsafePath => context.tr(
        '检测到不安全的压缩包路径，已拒绝打开',
        'Rejected an archive containing unsafe file paths',
      ),
      EpubErrorKind.entityAttack => context.tr(
        '检测到不安全的 XML 实体声明，已拒绝打开',
        'Rejected XML/XHTML containing unsafe DTD or entity declarations',
      ),
      EpubErrorKind.encrypted => context.tr(
        '不支持加密的 EPUB 文件',
        'Encrypted EPUB archives are not supported',
      ),
      EpubErrorKind.unsupportedCompression => context.tr(
        '压缩包使用了不支持的压缩方式',
        'Archive uses an unsupported compression method',
      ),
      EpubErrorKind.missingContainer => context.tr(
        '缺少 META-INF/container.xml，不是有效的 EPUB 文件',
        'Missing META-INF/container.xml container descriptor',
      ),
      EpubErrorKind.invalidOpf => context.tr(
        'OPF 目录清单无效或损坏',
        'Invalid or unreadable OPF manifest',
      ),
      EpubErrorKind.noChapters => context.tr(
        '未能解析出可读章节内容',
        'No readable chapters were found in this EPUB',
      ),
      EpubErrorKind.pickerFailed => context.tr(
        '无法读取所选文件',
        'Could not read the selected file',
      ),
      EpubErrorKind.corruptArchive => context.tr(
        'EPUB 压缩包已损坏或格式无效',
        'EPUB archive is corrupt or invalid',
      ),
    };

KeyEventResult _handleReaderScrollKey(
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

/// Lunar-inspired pure-Dart local EPUB reader built strictly with `shiori_ui`.
/// Supports TOC `#anchor` jumps, `<ruby>` furigana, `<br>` short-verse breaks,
/// bounded inline images, keyboard scrolling, and exact paragraph resume across
/// exit, screen rotation, and 2x system text scaling.
class EpubReaderScreen extends StatefulWidget {
  const EpubReaderScreen({
    super.key,
    this.initialBytes,
    this.loader,
    this.historyStore,
    this.controller,
    this.trackerTarget,
  });

  /// Optional preloaded archive bytes (for offline tests or direct hand-off).
  final Uint8List? initialBytes;

  /// Optional injectable `.epub` file picker callback.
  final EpubBytesLoader? loader;

  /// Optional override for reading-position persistence.
  final EpubHistoryStore? historyStore;

  /// Optional app controller for explicit Bangumi/AniList progress write-back.
  final AppController? controller;

  /// Optional catalog target linked to this reading session.
  final ReadingTrackerTarget? trackerTarget;

  @override
  State<EpubReaderScreen> createState() => _EpubReaderScreenState();
}

class _EpubReaderScreenState extends State<EpubReaderScreen> {
  late final EpubHistoryStore _history =
      widget.historyStore ?? EpubHistoryStore();
  final ScrollController _scrollController = ScrollController();
  final FocusNode _readerFocusNode = FocusNode(debugLabel: 'epub_reader_body');
  final GlobalKey _viewportKey = GlobalKey();

  EpubBook? _book;
  int _chapterIndex = 0;
  int _blockIndex = 0;
  List<GlobalKey> _blockKeys = const [];
  final Map<String, Uint8List?> _imageCache = {};

  bool _loading = false;
  bool _restoringScroll = false;
  bool _switchingChapter = false;
  String? _errorText;
  Timer? _persistTimer;
  Size? _lastViewportSize;
  double? _lastScaleFactor;
  int _loadGen = 0;

  @override
  void initState() {
    super.initState();
    final bytes = widget.initialBytes;
    if (bytes != null) {
      unawaited(_openBytes(bytes));
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final size = MediaQuery.sizeOf(context);
    final scale = MediaQuery.textScalerOf(context).scale(16);
    final changed =
        (_lastViewportSize != null && _lastViewportSize != size) ||
        (_lastScaleFactor != null && (_lastScaleFactor! - scale).abs() > 0.01);
    _lastViewportSize = size;
    _lastScaleFactor = scale;
    if (changed && _book != null && !_restoringScroll) {
      _scheduleScrollToBlock(_blockIndex);
    }
  }

  @override
  void dispose() {
    _loadGen++;
    _persistTimer?.cancel();
    _flushPersistNow();
    _scrollController.dispose();
    _readerFocusNode.dispose();
    super.dispose();
  }

  void _flushPersistNow() {
    final book = _book;
    if (book == null) return;
    unawaited(
      _history.savePosition(
        digest: book.digest,
        chapterIndex: _chapterIndex,
        blockIndex: _blockIndex,
        title: book.title,
      ),
    );
  }

  void _schedulePersist() {
    final book = _book;
    if (book == null) return;
    _persistTimer?.cancel();
    _persistTimer = Timer(const Duration(milliseconds: 250), () {
      _flushPersistNow();
    });
  }

  Future<void> _pickAndOpen() async {
    if (_loading) return;
    final gen = ++_loadGen;
    setState(() {
      _loading = true;
      _errorText = null;
    });
    try {
      final bytes = await (widget.loader ?? EpubPicker.pick)();
      if (!mounted || gen != _loadGen) return;
      if (bytes == null) {
        setState(() => _loading = false);
        return;
      }
      await _openBytes(bytes, gen: gen);
    } on EpubException catch (error) {
      if (!mounted || gen != _loadGen) return;
      setState(() {
        _loading = false;
        _errorText = _epubErrorText(context, error.kind);
      });
    }
  }

  Future<void> _openBytes(Uint8List bytes, {int? gen}) async {
    final currentGen = gen ?? ++_loadGen;
    setState(() {
      _loading = true;
      _errorText = null;
    });
    try {
      final book = EpubBook.parseBytes(bytes);
      final saved = await _history.loadPosition(book.digest);
      if (!mounted || currentGen != _loadGen) return;
      final chapterIdx = saved == null
          ? 0
          : saved.chapterIndex.clamp(0, book.chapters.length - 1);
      final maxBlock = book.chapters[chapterIdx].blocks.length - 1;
      final blockIdx = saved == null || maxBlock < 0
          ? 0
          : saved.blockIndex.clamp(0, maxBlock);

      _imageCache.clear();
      setState(() {
        _book = book;
        _chapterIndex = chapterIdx;
        _blockIndex = blockIdx;
        _blockKeys = List.generate(
          book.chapters[chapterIdx].blocks.length,
          (_) => GlobalKey(),
        );
        _loading = false;
        _errorText = null;
      });
      _scheduleScrollToBlock(blockIdx);
    } on EpubException catch (error) {
      if (!mounted || currentGen != _loadGen) return;
      setState(() {
        _loading = false;
        _errorText = _epubErrorText(context, error.kind);
      });
    }
  }

  Future<void> _goToChapter(
    int chapterIdx, {
    int blockIdx = 0,
    bool force = false,
  }) async {
    final book = _book;
    if (book == null || _switchingChapter) return;
    if (chapterIdx < 0 || chapterIdx >= book.chapters.length) return;
    final chapter = book.chapters[chapterIdx];
    final targetBlock = chapter.blocks.isEmpty
        ? 0
        : blockIdx.clamp(0, chapter.blocks.length - 1);

    if (!force && chapterIdx == _chapterIndex) {
      setState(() => _blockIndex = targetBlock);
      await _history.savePosition(
        digest: book.digest,
        chapterIndex: chapterIdx,
        blockIndex: targetBlock,
        title: book.title,
      );
      _scheduleScrollToBlock(targetBlock);
      return;
    }

    _switchingChapter = true;
    setState(() {
      _chapterIndex = chapterIdx;
      _blockIndex = targetBlock;
      _blockKeys = List.generate(chapter.blocks.length, (_) => GlobalKey());
    });
    try {
      await _history.savePosition(
        digest: book.digest,
        chapterIndex: chapterIdx,
        blockIndex: targetBlock,
        title: book.title,
      );
    } finally {
      _switchingChapter = false;
    }
    if (!mounted) return;
    _scheduleScrollToBlock(targetBlock);
  }

  void _scheduleScrollToBlock(int targetIndex) {
    _restoringScroll = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        _restoringScroll = false;
        return;
      }
      if (targetIndex == 0 && _scrollController.hasClients) {
        _scrollController.jumpTo(0);
        _restoringScroll = false;
        return;
      }
      if (targetIndex >= 0 && targetIndex < _blockKeys.length) {
        final ctx = _blockKeys[targetIndex].currentContext;
        if (ctx != null) {
          Scrollable.ensureVisible(
            ctx,
            alignment: 0.0,
            duration: Duration.zero,
          );
        }
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _restoringScroll = false;
      });
    });
  }

  bool _onScrollNotification(ScrollNotification notification) {
    if (_restoringScroll || _book == null || _blockKeys.isEmpty) return false;
    if (notification is! ScrollUpdateNotification &&
        notification is! ScrollEndNotification) {
      return false;
    }
    final viewportBox =
        _viewportKey.currentContext?.findRenderObject() as RenderBox?;
    if (viewportBox == null || !viewportBox.hasSize) return false;
    final topY = viewportBox.localToGlobal(Offset.zero).dy;

    var detected = _blockIndex;
    for (var i = 0; i < _blockKeys.length; i++) {
      final ctx = _blockKeys[i].currentContext;
      if (ctx == null) continue;
      final box = ctx.findRenderObject() as RenderBox?;
      if (box == null || !box.hasSize) continue;
      final bottomY = box.localToGlobal(Offset(0, box.size.height)).dy;
      if (bottomY > topY + 8) {
        detected = i;
        break;
      }
    }
    if (detected != _blockIndex) {
      _blockIndex = detected;
      _schedulePersist();
    }
    return false;
  }

  Future<void> _openToc() async {
    final book = _book;
    if (book == null) return;
    final selected = await showNouveauModalSheet<EpubTocEntry>(
      context: context,
      builder: (_) => _EpubTocSheet(
        toc: book.toc,
        activeChapterIndex: _chapterIndex,
        activeBlockIndex: _blockIndex,
      ),
    );
    if (!mounted || selected == null) return;
    await _goToChapter(
      selected.chapterIndex,
      blockIdx: selected.blockIndex,
      force: true,
    );
    if (mounted) {
      _readerFocusNode.requestFocus();
    }
  }

  Future<void> _clearHistory() async {
    final book = _book;
    final confirmed = await showNouveauConfirmation(
      context: context,
      title: context.tr('清除阅读进度？', 'Clear reading progress?'),
      message: book == null
          ? context.tr(
              '清除所有本机 EPUB 的续读记录。',
              'Clears all local EPUB resume records.',
            )
          : context.tr(
              '将清除《${book.title}》的本机续读位置。',
              'Clears the saved paragraph position for "${book.title}".',
            ),
      confirmLabel: context.tr('清除', 'Clear'),
      cancelLabel: context.tr('取消', 'Cancel'),
      icon: Icons.history_toggle_off_rounded,
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    if (book == null) {
      await _history.clearAll();
    } else {
      await _history.clearBook(book.digest);
      if (mounted) {
        setState(() => _blockIndex = 0);
        _scheduleScrollToBlock(0);
      }
    }
    if (!mounted) return;
    showSuccessToast(
      context,
      context.tr('已清除续读记录', 'Reading progress cleared'),
      icon: Icons.check_rounded,
    );
  }

  Uint8List? _loadImage(EpubBook book, String path) =>
      _imageCache.putIfAbsent(path, () {
        try {
          return book.readImageBytes(path);
        } on EpubException {
          return null;
        }
      });

  bool get _canSync =>
      widget.controller != null &&
      widget.trackerTarget != null &&
      widget.trackerTarget!.hasTrackableId;

  Future<void> _openSyncSheet() async {
    final controller = widget.controller;
    final target = widget.trackerTarget;
    final book = _book;
    if (controller == null || target == null || book == null) return;
    final refined = target.inferFrom(
      titleText: book.title,
      seriesIndex: book.seriesIndex,
      sourceLabel: book.title,
    );
    await showReadingProgressSyncSheet(
      context,
      controller: controller,
      target: refined,
      subtitleHint: context.tr(
        '当前阅读：${book.title}（第 ${_chapterIndex + 1} / ${book.chapters.length} 章）',
        'Reading: ${book.title} (Chapter ${_chapterIndex + 1} / ${book.chapters.length})',
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final book = _book;
    final chapter = book == null ? null : book.chapters[_chapterIndex];
    final palette = context.nouveau;
    final scheme = palette.scheme;
    final type = Theme.of(context).textTheme;
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final isFinalChapter =
        book != null && _chapterIndex == book.chapters.length - 1;

    return NouveauPage(
      appBar: NouveauAppBar(
        solid: true,
        title: Text(
          chapter?.title ?? book?.title ?? context.tr('本机 EPUB', 'Local EPUB'),
        ),
        actions: [
          if (book != null) ...[
            if (_canSync)
              NouveauIconButton(
                key: const ValueKey('epub_sync_progress'),
                tooltip: context.tr('回写阅读进度', 'Sync reading progress'),
                icon: const Icon(Icons.cloud_done_outlined),
                onPressed: _openSyncSheet,
              ),
            NouveauIconButton(
              tooltip: context.tr('目录', 'Table of contents'),
              icon: const Icon(Icons.toc_rounded),
              onPressed: _openToc,
            ),
            NouveauIconButton(
              tooltip: context.tr('清除续读记录', 'Clear progress'),
              icon: const Icon(Icons.history_toggle_off_rounded),
              onPressed: _clearHistory,
            ),
          ],
          NouveauIconButton(
            tooltip: context.tr('打开本机 EPUB', 'Open local EPUB'),
            icon: const Icon(Icons.folder_open_outlined),
            onPressed: _loading ? null : _pickAndOpen,
          ),
        ],
      ),
      body: _loading
          ? Padding(
              padding: EdgeInsets.only(bottom: bottomInset),
              child: const Center(child: NouveauSpinner()),
            )
          : book == null || chapter == null
          ? Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
              child: Column(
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
                  Flexible(
                    child: NouveauCrestEmptyState(
                      title: context.tr('打开本机轻小说 EPUB', 'Open a local EPUB'),
                      subtitle: context.tr(
                        '支持目录锚点、注音与插图排版，并按段落自动续读（仅在本机解析，上限 24 MiB）',
                        'Parses TOC anchors, ruby furigana and images on-device with paragraph resume (24 MiB limit)',
                      ),
                      actionLabel: context.tr('选择 EPUB 文件', 'Choose EPUB file'),
                      actionIcon: Icons.auto_stories_outlined,
                      onAction: _pickAndOpen,
                      bottomPadding: bottomInset + 16,
                    ),
                  ),
                ],
              ),
            )
          : Focus(
              focusNode: _readerFocusNode,
              autofocus: true,
              onKeyEvent: (_, event) =>
                  _handleReaderScrollKey(_scrollController, event),
              child: Column(
                children: [
                  Expanded(
                    child: NotificationListener<ScrollNotification>(
                      onNotification: _onScrollNotification,
                      child: SingleChildScrollView(
                        key: _viewportKey,
                        controller: _scrollController,
                        padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
                        child: Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 720),
                            child: NouveauSelectionArea(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Semantics(
                                    label: context.tr(
                                      '当前书籍：${book.title}，第 ${_chapterIndex + 1} / ${book.chapters.length} 章',
                                      '${book.title}, chapter ${_chapterIndex + 1} of ${book.chapters.length}',
                                    ),
                                    child: Text(
                                      [
                                        book.title,
                                        if (book.author.isNotEmpty) book.author,
                                        context.tr(
                                          '${_chapterIndex + 1} / ${book.chapters.length}',
                                          '${_chapterIndex + 1} / ${book.chapters.length}',
                                        ),
                                      ].join(' · '),
                                      style: type.metadataLabel?.copyWith(
                                        color: scheme.onSurfaceVariant,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 12),
                                  const NouveauDivider(),
                                  const SizedBox(height: 18),
                                  for (
                                    var i = 0;
                                    i < chapter.blocks.length;
                                    i++
                                  )
                                    Padding(
                                      key: _blockKeys[i],
                                      padding: EdgeInsets.only(
                                        bottom:
                                            chapter.blocks[i].kind ==
                                                EpubBlockKind.heading
                                            ? 14
                                            : 16,
                                      ),
                                      child: _EpubBlockView(
                                        block: chapter.blocks[i],
                                        imageBytes:
                                            chapter.blocks[i].kind ==
                                                EpubBlockKind.image
                                            ? _loadImage(
                                                book,
                                                chapter.blocks[i].imagePath,
                                              )
                                            : null,
                                      ),
                                    ),
                                  if (isFinalChapter && _canSync) ...[
                                    const SizedBox(height: 16),
                                    NouveauNoticeBanner(
                                      key: const ValueKey(
                                        'epub_end_sync_banner',
                                      ),
                                      icon: Icons.cloud_done_outlined,
                                      title: context.tr(
                                        '已到达最后一章',
                                        'Reached the final chapter',
                                      ),
                                      message: context.tr(
                                        '确认后才会回写至 Bangumi / AniList。',
                                        'Only updates Bangumi / AniList after you confirm.',
                                      ),
                                      actionLabel: context.tr('回写进度', 'Sync'),
                                      onTap: _openSyncSheet,
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const NouveauDivider(),
                  Padding(
                    padding: EdgeInsets.fromLTRB(12, 8, 12, bottomInset + 8),
                    child: LayoutBuilder(
                      builder: (context, bounds) {
                        final compactBar =
                            bounds.maxWidth < 350 ||
                            MediaQuery.textScalerOf(context).scale(14) > 20;
                        final prevAction = _chapterIndex > 0
                            ? () => _goToChapter(_chapterIndex - 1)
                            : null;
                        final nextAction =
                            _chapterIndex < book.chapters.length - 1
                            ? () => _goToChapter(_chapterIndex + 1)
                            : null;
                        final tocLabel = context.tr(
                          '目录（${_chapterIndex + 1}/${book.chapters.length}）',
                          'TOC (${_chapterIndex + 1}/${book.chapters.length})',
                        );
                        if (compactBar) {
                          return Row(
                            children: [
                              NouveauIconButton(
                                key: const ValueKey('epub_prev_chapter'),
                                size: NouveauControlSize.compact,
                                tonal: true,
                                tooltip: context.tr('上一章', 'Previous'),
                                icon: const Icon(Icons.chevron_left_rounded),
                                onPressed: prevAction,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: NouveauButton(
                                  variant: NouveauButtonVariant.text,
                                  size: NouveauControlSize.compact,
                                  label: Text(
                                    tocLabel,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  onPressed: _openToc,
                                ),
                              ),
                              const SizedBox(width: 8),
                              NouveauIconButton(
                                key: const ValueKey('epub_next_chapter'),
                                size: NouveauControlSize.compact,
                                tonal: true,
                                tooltip: context.tr('下一章', 'Next'),
                                icon: const Icon(Icons.chevron_right_rounded),
                                onPressed: nextAction,
                              ),
                            ],
                          );
                        }
                        return Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            NouveauButton(
                              key: const ValueKey('epub_prev_chapter'),
                              variant: NouveauButtonVariant.outlined,
                              size: NouveauControlSize.compact,
                              icon: const Icon(Icons.chevron_left_rounded),
                              label: Text(context.tr('上一章', 'Previous')),
                              onPressed: prevAction,
                            ),
                            Flexible(
                              child: NouveauButton(
                                variant: NouveauButtonVariant.text,
                                size: NouveauControlSize.compact,
                                icon: const Icon(Icons.toc_rounded),
                                label: Text(
                                  tocLabel,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                onPressed: _openToc,
                              ),
                            ),
                            NouveauButton(
                              key: const ValueKey('epub_next_chapter'),
                              variant: NouveauButtonVariant.outlined,
                              size: NouveauControlSize.compact,
                              icon: const Icon(Icons.chevron_right_rounded),
                              iconAlignment: IconAlignment.end,
                              label: Text(context.tr('下一章', 'Next')),
                              onPressed: nextAction,
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}

class _EpubBlockView extends StatelessWidget {
  const _EpubBlockView({required this.block, this.imageBytes});

  final EpubBlock block;
  final Uint8List? imageBytes;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final type = Theme.of(context).textTheme;

    switch (block.kind) {
      case EpubBlockKind.image:
        final bytes = imageBytes;
        if (bytes == null) {
          return NouveauNoticeBanner(
            icon: Icons.broken_image_outlined,
            message: block.alt.isNotEmpty
                ? block.alt
                : context.tr('无法显示插图', 'Image unavailable'),
          );
        }
        return LayoutBuilder(
          builder: (context, bounds) {
            final dpr = MediaQuery.devicePixelRatioOf(context);
            final displayWidth =
                (bounds.maxWidth.isFinite ? bounds.maxWidth : 360.0).clamp(
                  120.0,
                  560.0,
                );
            final cacheWidth = (displayWidth * dpr).round().clamp(64, 2048);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: displayWidth),
                    child: Image.memory(
                      bytes,
                      cacheWidth: cacheWidth,
                      fit: BoxFit.contain,
                      semanticLabel: block.alt.isNotEmpty ? block.alt : null,
                      errorBuilder: (_, _, _) => NouveauNoticeBanner(
                        icon: Icons.broken_image_outlined,
                        message: block.alt.isNotEmpty
                            ? block.alt
                            : context.tr('插图解码失败', 'Could not decode image'),
                      ),
                    ),
                  ),
                ),
                if (block.alt.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(
                    block.alt,
                    textAlign: TextAlign.center,
                    style: type.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ],
            );
          },
        );
      case EpubBlockKind.heading:
        final style = switch (block.headingLevel) {
          1 => type.headlineSmall,
          2 => type.sectionHeading,
          _ => type.groupHeading,
        }?.copyWith(color: scheme.onSurface);
        return Semantics(
          header: true,
          label: block.accessibleText,
          excludeSemantics: true,
          child: _buildRichText(context, style),
        );
      case EpubBlockKind.paragraph:
        final style = type.bodyLarge?.copyWith(
          color: scheme.onSurface,
          height: 1.72,
        );
        return Semantics(
          label: block.accessibleText,
          excludeSemantics: true,
          child: _buildRichText(context, style),
        );
    }
  }

  Widget _buildRichText(BuildContext context, TextStyle? baseStyle) {
    final scheme = Theme.of(context).colorScheme;
    final rubyStyle = Theme.of(context).textTheme.labelSmall?.copyWith(
      color: scheme.onSurfaceVariant,
      height: 1.05,
    );
    return Text.rich(
      TextSpan(
        style: baseStyle,
        children: [
          for (final span in block.spans)
            if (span.isLineBreak)
              const TextSpan(text: '\n')
            else if (span.ruby != null && span.ruby!.isNotEmpty)
              WidgetSpan(
                alignment: PlaceholderAlignment.bottom,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 1),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Text(
                        span.ruby!,
                        style: rubyStyle,
                        textAlign: TextAlign.center,
                      ),
                      Text(
                        span.text,
                        style: baseStyle?.copyWith(height: 1.15),
                        textAlign: TextAlign.center,
                      ),
                    ],
                  ),
                ),
              )
            else
              TextSpan(text: span.text),
        ],
      ),
    );
  }
}

class _EpubTocSheet extends StatefulWidget {
  const _EpubTocSheet({
    required this.toc,
    required this.activeChapterIndex,
    required this.activeBlockIndex,
  });

  final List<EpubTocEntry> toc;
  final int activeChapterIndex;
  final int activeBlockIndex;

  @override
  State<_EpubTocSheet> createState() => _EpubTocSheetState();
}

class _EpubTocSheetState extends State<_EpubTocSheet> {
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocus = FocusNode(debugLabel: 'epub_toc_search');
  final FocusNode _listFocus = FocusNode(debugLabel: 'epub_toc_list');
  final ScrollController _scrollController = ScrollController();
  final GlobalKey _activeKey = GlobalKey();
  String _query = '';

  @override
  void initState() {
    super.initState();
    _scrollToActive();
  }

  @override
  void dispose() {
    _searchController.dispose();
    _searchFocus.dispose();
    _listFocus.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _scrollToActive() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final ctx = _activeKey.currentContext;
      if (ctx != null) {
        Scrollable.ensureVisible(ctx, alignment: 0.35, duration: Duration.zero);
      }
    });
  }

  void _onQueryChanged(String value) {
    final wasFiltered = _query.trim().isNotEmpty;
    final next = value;
    final nowEmpty = next.trim().isEmpty;
    setState(() => _query = next);
    if (wasFiltered && nowEmpty) {
      _scrollToActive();
    }
  }

  void _clearFilter() {
    _searchController.clear();
    setState(() => _query = '');
    _listFocus.requestFocus();
    _scrollToActive();
  }

  bool _isActiveEntry(EpubTocEntry entry) =>
      entry.chapterIndex == widget.activeChapterIndex;

  @override
  Widget build(BuildContext context) {
    final q = _query.trim().toLowerCase();
    final filtered = q.isEmpty
        ? widget.toc
        : [
            for (final item in widget.toc)
              if (item.title.toLowerCase().contains(q)) item,
          ];
    final maxSheetHeight = (MediaQuery.sizeOf(context).height * 0.72).clamp(
      240.0,
      640.0,
    );

    return NouveauGlassBottomSheet(
      title: context.tr('目录', 'Table of contents'),
      titleIcon: Icons.toc_rounded,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxSheetHeight),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            NouveauSearchBar(
              key: const ValueKey('epub_toc_search'),
              controller: _searchController,
              focusNode: _searchFocus,
              hintText: context.tr('搜索章节标题', 'Filter chapters'),
              clearTooltip: context.tr('清空筛选', 'Clear filter'),
              onChanged: _onQueryChanged,
              onClear: _clearFilter,
            ),
            const SizedBox(height: 12),
            if (filtered.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 24),
                child: Text(
                  context.tr('没有匹配的目录项', 'No matching chapters'),
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              )
            else
              Flexible(
                child: Focus(
                  focusNode: _listFocus,
                  onKeyEvent: (_, event) =>
                      _handleReaderScrollKey(_scrollController, event),
                  child: SingleChildScrollView(
                    controller: _scrollController,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (var i = 0; i < filtered.length; i++)
                          Builder(
                            builder: (context) {
                              final entry = filtered[i];
                              final active = _isActiveEntry(entry);
                              final attachKey =
                                  active &&
                                  (i == filtered.indexWhere(_isActiveEntry));
                              return Padding(
                                key: attachKey ? _activeKey : null,
                                padding: EdgeInsets.only(
                                  left: (entry.depth.clamp(0, 3) * 14.0),
                                  bottom: 4,
                                ),
                                child: NouveauListTile(
                                  selected: active,
                                  leading: Icon(
                                    active
                                        ? Icons.bookmark_rounded
                                        : Icons.article_outlined,
                                    size: 18,
                                  ),
                                  title: Text(entry.title),
                                  subtitle: entry.fragment != null
                                      ? Text(
                                          context.tr(
                                            '章节 ${entry.chapterIndex + 1} · 锚点 #${entry.fragment}',
                                            'Chapter ${entry.chapterIndex + 1} · #${entry.fragment}',
                                          ),
                                        )
                                      : Text(
                                          context.tr(
                                            '第 ${entry.chapterIndex + 1} 章',
                                            'Chapter ${entry.chapterIndex + 1}',
                                          ),
                                        ),
                                  onTap: () => Navigator.of(context).pop(entry),
                                ),
                              );
                            },
                          ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
