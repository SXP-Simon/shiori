import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/data/reading/epub_book.dart';
import 'package:shiori/data/reading/local_reading_session.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/ui/reading/preceding_sliver_list.dart';

/// A text-only reader for the currently selected local book. No account or
/// tracker identifiers are needed to remember a place in this edition.
class EpubReaderScreen extends StatefulWidget {
  const EpubReaderScreen({
    super.key,
    required this.book,
    required this.session,
  });

  final EpubBook book;
  final LocalReadingSession session;

  @override
  State<EpubReaderScreen> createState() => _EpubReaderScreenState();
}

class _EpubReaderScreenState extends State<EpubReaderScreen> {
  final _body = ScrollController(keepScrollOffset: false);
  final _previous = FocusNode();
  final _next = FocusNode();
  int _section = 0;
  int _offset = 0;
  int _revision = 0;
  int _fontSize = 18;
  bool _remember = true;
  bool _writeFailed = false;
  bool _saving = false;
  bool _savePending = false;
  bool _confirmSave = false;

  int get _mainCount => widget.book.sections.length;
  int get _sectionCount => _mainCount + widget.book.supplements.length;
  EpubSection _sectionAt(int index) => index < _mainCount
      ? widget.book.sections[index]
      : widget.book.supplements[index - _mainCount];
  EpubSection get _current => _sectionAt(_section);

  @override
  void initState() {
    super.initState();
    final saved = widget.session.initial;
    if (saved == null || saved.section < 0 || saved.section >= _sectionCount) {
      return;
    }
    _section = saved.section;
    if (saved.offset >= 0 && saved.offset < _current.paragraphs.length) {
      _offset = saved.offset;
    }
  }

  @override
  void dispose() {
    _previous.dispose();
    _next.dispose();
    _body.dispose();
    super.dispose();
  }

  String _name(int index) {
    final title = _sectionAt(index).title;
    if (title.isNotEmpty) return title;
    if (index >= _mainCount) {
      final number = index - _mainCount + 1;
      return context.tr('补充 $number', 'Extra $number');
    }
    return context.tr('第 ${index + 1} 节', 'Section ${index + 1}');
  }

  void _go(int section) {
    setState(() {
      _section = section;
      _offset = 0;
      _revision++;
    });
    _save();
  }

  void _stopped(int index) {
    if (_offset == index) return;
    _offset = index;
    _save();
  }

  Future<void> _save({bool preferenceChanged = false}) async {
    if (!_remember && !preferenceChanged) return;
    // A burst of wheel events can outpace local storage. Keep only the latest
    // intent behind the in-flight write, even if the reader has since closed.
    _savePending = true;
    _confirmSave |= preferenceChanged;
    if (_saving) return;
    _saving = true;
    final session = widget.session;
    try {
      while (_savePending) {
        _savePending = false;
        final clear = !_remember;
        final position = LocalReadingPosition(
          section: _section,
          offset: _offset,
        );
        var ok = false;
        try {
          ok = await (clear ? session.forget() : session.save(position));
        } catch (_) {
          // An unavailable preference store should not interrupt reading.
        }
        if (!mounted || _savePending) continue;
        if (clear && !ok) _remember = true;
        final show = _confirmSave || (!ok && !_writeFailed);
        _writeFailed = !ok;
        _confirmSave = false;
        if (show) _showSaveResult(ok: ok, clear: clear);
      }
    } finally {
      _saving = false;
    }
  }

  void _showSaveResult({required bool ok, required bool clear}) {
    final message = !ok
        ? context.tr(
            '无法更新本机阅读位置',
            'Could not update the local reading position.',
          )
        : clear
        ? context.tr(
            '已清除位置，本次阅读不再自动保存。',
            'Position cleared. Saving paused for this session.',
          )
        : context.tr('已记住本机阅读位置', 'Position saved on this device.');
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _contents() async {
    final searchable = _sectionCount > 8;
    // Even a few long titles can scroll off screen in landscape or large type.
    final current = GlobalKey();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final row = current.currentContext;
      if (row == null) return;
      Scrollable.ensureVisible(
        row,
        alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      );
    });
    final section = await showNouveauGlassBottomSheet<int>(
      context: context,
      title: searchable ? null : context.tr('目录', 'Contents'),
      titleIcon: Icons.format_list_bulleted_rounded,
      child: Builder(
        builder: (sheet) {
          Widget option(int index) => Padding(
            key: index == _section ? current : null,
            padding: const EdgeInsets.only(bottom: 8),
            child: NouveauSelectOptionTile<int>(
              option: NouveauSelectOption(
                value: index,
                label: _name(index),
                tag: index >= _mainCount ? context.tr('补充', 'Extra') : null,
                icon: Icons.bookmark_outline_rounded,
              ),
              selected: index == _section,
              onTap: () => Navigator.of(sheet).pop(index),
            ),
          );
          final size = MediaQuery.sizeOf(sheet);
          final height = size.height - MediaQuery.viewInsetsOf(sheet).bottom;
          if (searchable) {
            return _LongContents(
              viewport: Size(size.width, height),
              start: _section,
              count: _sectionCount,
              name: _name,
              row: option,
            );
          }
          return ConstrainedBox(
            constraints: BoxConstraints(maxHeight: height * .6),
            child: SingleChildScrollView(
              primary: false,
              child: Column(children: List.generate(_sectionCount, option)),
            ),
          );
        },
      ),
    );
    if (mounted && section != null) _go(section);
  }

  void _settings() {
    showNouveauGlassBottomSheet<void>(
      context: context,
      title: context.tr('阅读设置', 'Reading settings'),
      titleIcon: Icons.text_fields_rounded,
      child: Builder(
        builder: (sheet) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(context.tr('正文字号', 'Text size')),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                for (final size in [16, 18, 20, 22, 26])
                  ChoiceChip(
                    selected: _fontSize == size,
                    label: Text('$size'),
                    onSelected: (_) {
                      Navigator.of(sheet).pop();
                      setState(() => _fontSize = size);
                    },
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              context.tr(
                '纯文字阅读，不显示插图和原书排版。',
                'Text only. Illustrations and the original layout are omitted.',
              ),
              style: Theme.of(sheet).textTheme.bodySmall,
            ),
            const Divider(height: 32),
            Text(
              _remember
                  ? context.tr(
                      '再次选择同一文件时，从上次读到的段落继续。清除后，本次阅读不再自动保存。',
                      'Reopen this file to resume. Clearing the position pauses saving for this session.',
                    )
                  : context.tr(
                      '自动保存已暂停。',
                      'Saving is paused for this session.',
                    ),
            ),
            const SizedBox(height: 8),
            TextButton.icon(
              icon: Icon(
                _remember
                    ? Icons.bookmark_remove_outlined
                    : Icons.bookmark_add_outlined,
              ),
              label: Text(
                _remember
                    ? context.tr('清除本机阅读位置', 'Clear saved position')
                    : context.tr('记住本机阅读位置', 'Remember my position'),
              ),
              onPressed: () {
                Navigator.of(sheet).pop();
                _remember = !_remember;
                _save(preferenceChanged: true);
              },
            ),
          ],
        ),
      ),
    );
  }

  // Page keys still belong to this book when a toolbar button has focus.
  @override
  Widget build(BuildContext context) =>
      PrimaryScrollController(controller: _body, child: _screen(context));

  Widget _screen(BuildContext context) {
    final title = widget.book.title.isEmpty
        ? context.tr('本地 EPUB', 'Local EPUB')
        : widget.book.title;
    final extra = _section >= _mainCount;
    final number = extra ? _section - _mainCount + 1 : _section + 1;
    final count = extra ? widget.book.supplements.length : _mainCount;
    final progress = '$number / $count';
    final scaler = MediaQuery.textScalerOf(context);
    final revision = _revision;

    VoidCallback? turn(int direction, int remaining) {
      if (remaining == 0) return null;
      return () {
        // A second tap can still hit this button before the next frame.
        if (revision != _revision) return;
        // A button disabled during a window switch cannot regain focus.
        // Keep it focused for repeated Enter presses until the last turn.
        if (remaining == 1) (direction < 0 ? _previous : _next).unfocus();
        _go(_section + direction);
      };
    }

    return Scaffold(
      appBar: AppBar(
        title: Tooltip(
          message: title,
          child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
        actions: [
          IconButton(
            tooltip: context.tr('阅读设置', 'Reading settings'),
            icon: const Icon(Icons.text_fields_rounded),
            onPressed: _settings,
          ),
          const SizedBox(width: 6),
        ],
      ),
      body: SafeArea(
        top: false,
        bottom: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: LayoutBuilder(
              builder: (context, bounds) => _AnchoredList(
                key: ValueKey((revision, _fontSize, bounds.maxWidth, scaler)),
                controller: _body,
                start: _offset,
                count: _current.paragraphs.length,
                row: _paragraph,
                onStopped: _stopped,
                isCurrent: () => revision == _revision,
              ),
            ),
          ),
        ),
      ),
      bottomNavigationBar: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Divider(height: 1),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 5,
                ),
                child: Row(
                  children: [
                    IconButton(
                      focusNode: _previous,
                      tooltip: context.tr('上一节', 'Previous section'),
                      icon: const Icon(Icons.chevron_left_rounded),
                      onPressed: turn(-1, number - 1),
                    ),
                    Expanded(
                      child: Tooltip(
                        message: context.tr('目录', 'Contents'),
                        child: TextButton(
                          onPressed: _contents,
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Row(
                              children: [
                                const Icon(
                                  Icons.format_list_bulleted_rounded,
                                  size: 20,
                                ),
                                const SizedBox(width: 8),
                                Text(context.tr('目录', 'Contents')),
                                const SizedBox(width: 12),
                                Text(
                                  extra
                                      ? context.tr(
                                          '补充 $progress',
                                          'Extra $progress',
                                        )
                                      : progress,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                    IconButton(
                      focusNode: _next,
                      tooltip: context.tr('下一节', 'Next section'),
                      icon: const Icon(Icons.chevron_right_rounded),
                      onPressed: turn(1, count - number),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _paragraph(int index) {
    final theme = Theme.of(context).textTheme;
    final text = _current.paragraphs[index];
    final heading = _name(_section);
    final author = widget.book.author;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        22,
        index == 0 ? 20 : 0,
        22,
        index == _current.paragraphs.length - 1 ? 36 : 16,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (index == 0) ...[
            Text(
              author.isEmpty ? 'EPUB' : 'EPUB · $author',
              style: theme.labelMedium?.copyWith(
                color: context.nouveau.accentInk,
              ),
            ),
            const SizedBox(height: 10),
            Semantics(
              header: true,
              child: Text(heading, style: theme.titleLarge),
            ),
            SizedBox(height: text == heading ? 8 : 24),
          ],
          if (index != 0 || text != heading)
            Text(
              text,
              style: theme.bodyLarge?.copyWith(
                fontSize: _fontSize.toDouble(),
                height: 1.75,
                letterSpacing: .1,
              ),
            ),
        ],
      ),
    );
  }
}

class _LongContents extends StatefulWidget {
  const _LongContents({
    required this.viewport,
    required this.start,
    required this.count,
    required this.name,
    required this.row,
  });

  final Size viewport;
  final int start;
  final int count;
  final String Function(int) name;
  final Widget Function(int) row;

  @override
  State<_LongContents> createState() => _LongContentsState();
}

class _LongContentsState extends State<_LongContents> {
  final _search = TextEditingController();
  List<int>? _matches;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _filter(String input) {
    final query = input.trim().toLowerCase();
    setState(() {
      _matches = query.isEmpty
          ? null
          : [
              for (var i = 0; i < widget.count; i++)
                if (widget.name(i).toLowerCase().contains(query)) i,
            ];
    });
  }

  @override
  Widget build(BuildContext context) {
    final matches = _matches;
    final start = matches == null ? widget.start : 0;
    // Leave room for a result next to the input above a landscape keyboard.
    // Keep the field mounted when the keyboard changes the available height.
    final compact = widget.viewport.height < 300;
    final wide = compact && widget.viewport.width >= 560;
    return SizedBox(
      height: (widget.viewport.height * .6).clamp(
        wide ? 82.0 : 160.0,
        double.infinity,
      ),
      child: Flex(
        direction: wide ? Axis.horizontal : Axis.vertical,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: wide ? 200 : null,
            child: NouveauSearchBar(
              controller: _search,
              hintText: context.tr('搜索目录', 'Search contents'),
              onChanged: _filter,
            ),
          ),
          const SizedBox(width: 12, height: 8),
          Expanded(
            child: matches != null && matches.isEmpty
                ? Center(
                    child: Text(context.tr('没有匹配的章节', 'No matching chapters')),
                  )
                : _AnchoredList(
                    // A new filter starts at the first match. Clearing it
                    // restores the active chapter, even after scrolling results.
                    key: ObjectKey(matches),
                    start: start,
                    anchor: start == 0 || compact ? 0 : .35,
                    count: matches?.length ?? widget.count,
                    row: (index) => widget.row(matches?[index] ?? index),
                  ),
          ),
        ],
      ),
    );
  }
}

/// Give the saved paragraph a zero scroll offset. The preceding sliver grows
/// upwards, so restoring a late chapter never builds or measures its prefix.
class _AnchoredList extends StatefulWidget {
  const _AnchoredList({
    super.key,
    required this.start,
    required this.count,
    required this.row,
    this.onStopped,
    this.anchor = 0,
    this.controller,
    this.isCurrent,
  });

  final int start;
  final int count;
  final Widget Function(int) row;
  final ValueChanged<int>? onStopped;
  final double anchor;
  final ScrollController? controller;
  final ValueGetter<bool>? isCurrent;

  @override
  State<_AnchoredList> createState() => _AnchoredListState();
}

class _AnchoredListState extends State<_AnchoredList>
    with WidgetsBindingObserver {
  final _viewport = GlobalKey();
  final _before = GlobalKey();
  final _after = GlobalKey();
  late final _scroll =
      widget.controller ?? ScrollController(keepScrollOffset: false);
  late final _start = widget.start;
  bool _exiting = false;

  @override
  void initState() {
    super.initState();
    if (widget.onStopped != null) WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (widget.controller == null) _scroll.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _interrupted();
  }

  // Capture the current paragraph before the new viewport reflows the text.
  @override
  void didChangeMetrics() => _interrupted();

  @override
  void didChangeTextScaleFactor() => _interrupted();

  // A fling can outlive its route. Sample the last painted frame on interruption,
  // without measuring or saving every frame of ordinary scrolling.
  void _interrupted() {
    if (_scroll.hasClients && _scroll.position.isScrollingNotifier.value) {
      _measure();
    }
  }

  void _measure() {
    // After a chapter change the old list can still receive an interruption
    // before the next frame replaces it, even when restarting the same chapter.
    if (!mounted || _exiting || widget.isCurrent?.call() == false) return;
    final viewport = _viewport.currentContext?.findRenderObject();
    if (viewport is! RenderBox || !viewport.hasSize) return;
    int? first;
    var best = viewport.size.height;
    for (final key in [_before, _after]) {
      final list = key.currentContext?.findRenderObject();
      if (list is! RenderSliverList || list.geometry?.visible != true) continue;
      for (
        var child = list.firstChild;
        child != null;
        child = list.childAfter(child)
      ) {
        final top = child.localToGlobal(Offset.zero, ancestor: viewport).dy;
        if (top < best && top + child.size.height > 16) {
          best = top;
          final index = list.indexOf(child);
          first = key == _before ? _start - index - 1 : _start + index;
        }
      }
    }
    if (first != null) widget.onStopped?.call(first);
  }

  @override
  Widget build(BuildContext context) {
    final view = _view();
    if (widget.onStopped == null) return view;
    return PopScope<void>(
      onPopInvokedWithResult: (popped, _) {
        if (!popped) return;
        _interrupted();
        _exiting = true;
      },
      child: view,
    );
  }

  Widget _view() => SizedBox.expand(
    key: _viewport,
    child: NotificationListener<ScrollEndNotification>(
      onNotification: (event) {
        if (widget.onStopped != null && event.depth == 0) {
          WidgetsBinding.instance.addPostFrameCallback((_) => _measure());
        }
        return false;
      },
      child: CustomScrollView(
        controller: _scroll,
        center: _after,
        anchor: widget.anchor,
        semanticChildCount: widget.count,
        paintOrder: SliverPaintOrder.lastIsTop,
        slivers: [
          if (_start > 0)
            PrecedingSliverList(
              key: _before,
              itemCount: _start,
              itemBuilder: (_, index) => widget.row(index),
            ),
          // Give Flutter's ScrollAction a focus inside this viewport, even
          // when the contents list sits in a scrollable bottom sheet.
          Focus(
            key: _after,
            autofocus: true,
            skipTraversal: true,
            includeSemantics: false,
            child: SliverList.builder(
              itemCount: widget.count - _start,
              semanticIndexOffset: _start,
              itemBuilder: (_, index) => widget.row(_start + index),
            ),
          ),
        ],
      ),
    ),
  );
}
