import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart' show PointerScrollEvent;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/data/reading/cbz_book.dart';
import 'package:shiori/data/reading/local_book_picker.dart';
import 'package:shiori/data/reading/local_reading_session.dart';
import 'package:shiori/data/reading/local_reading_store.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/ui/widgets/shiori_toast.dart';

class CbzReaderScreen extends StatelessWidget {
  const CbzReaderScreen({
    super.key,
    required this.bytes,
    this.session,
    this.createBook = CbzBook.new,
  });

  final Uint8List bytes;
  final LocalReadingSession? session;
  final CbzBook Function() createBook;

  @override
  Widget build(BuildContext context) => AnnotatedRegion<SystemUiOverlayStyle>(
    key: ObjectKey(bytes),
    value: nouveauSystemBars(Brightness.dark),
    child: Theme(
      data: buildNouveauTheme(context.nouveauKind, Brightness.dark),
      child: _Reader(key: ObjectKey(session), source: this),
    ),
  );
}

class _Reader extends StatefulWidget {
  const _Reader({super.key, required this.source});

  final CbzReaderScreen source;

  @override
  State<_Reader> createState() => _ReaderState();
}

enum _Option { fitPage, fitWidth, leftToRight, rightToLeft, recording }

// Millionths of the page height, independent of zoom and window size.
// A zero offset retains the original page-only behavior.
const _stripUnits = 1000000;

class _ReaderState extends State<_Reader> with WidgetsBindingObserver {
  late final _book = widget.source.createBook();
  LocalReadingSession? _session;
  final _transform = TransformationController();
  final _page = GlobalKey<_PageViewState>();
  int _count = 0, _index = 0, _offset = 0;
  LocalReadingPosition? _turnOrigin;
  int? _preview;
  ui.Image? _image;
  CbzFailure? _error;
  bool _reading = false, _controls = true, _rtl = false;
  bool _paused = false, _saveFailed = false;
  bool _fitWidth = false, _closing = false;
  Future<void> _writes = Future.value();
  int _revision = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _open();
  }

  @override
  void dispose() {
    // Closing the worker may synchronously finish a pending page request.
    _closing = true;
    WidgetsBinding.instance.removeObserver(this);
    _book.close();
    _image?.dispose();
    _transform.dispose();
    super.dispose();
  }

  bool get _active => !_closing && (ModalRoute.of(context)?.isActive ?? true);

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed && _active) _snapshot();
  }

  LocalReadingPosition? get _position {
    if (_turnOrigin != null) return _turnOrigin;
    final page = _page.currentState;
    if (_image == null || page == null) return null;
    return LocalReadingPosition(section: _index, offset: page.stripOffset);
  }

  // Capture a strip on exit or interruption, never on each pan frame.
  void _snapshot({bool resume = false}) {
    if (_paused) return;
    final position = _position;
    if (position == null || (!resume && position.offset == _offset)) return;
    _offset = position.offset;
    _remember(position.section);
  }

  Future<void> _open() async {
    try {
      final count = await _book.open(widget.source.bytes);
      if (!_active) return;
      final session =
          widget.source.session ??
          await LocalReadingStore.instance.openIdentified(
            LocalBookFormat.cbz,
            _book.fingerprint,
            active: () => _active,
          );
      if (session == null || !_active) return;
      _session = session;
      final saved = session.initial;
      setState(() {
        _count = count;
        if (saved != null && saved.section >= 0 && saved.section < count) {
          _index = saved.section;
          if (saved.offset > 0 && saved.offset < _stripUnits) {
            _offset = saved.offset;
            _fitWidth = true;
          }
        }
      });
      await _read();
    } on CbzFailure catch (error) {
      if (_active) setState(() => _error = error);
    }
  }

  // Coalesce quick turns. Never queue up a separate decode per gesture.
  Future<void> _read() async {
    if (_reading) return;
    _reading = true;
    try {
      while (_active) {
        final requested = _index;
        ui.Image? image;
        CbzFailure? failure;
        try {
          image = await _book.page(requested);
        } on CbzFailure catch (error) {
          failure = error;
        }
        if (!_active || requested != _index) {
          image?.dispose();
          continue;
        }
        setState(() {
          _image = image;
          _error = failure;
          if (failure != null) _controls = true;
        });
        if (image != null) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (_active && identical(_image, image)) {
              final origin = _turnOrigin;
              if (origin != null) {
                _offset = _fitWidth && origin.section == requested
                    ? origin.offset
                    : 0;
                _turnOrigin = null;
              }
              if (_offset > 0) _page.currentState?.restore(_offset);
              if (!_paused) _remember(requested);
            }
          });
        }
        return;
      }
    } finally {
      _reading = false;
    }
  }

  // The last displayed page wins. A clear must follow any write already in
  // flight, even if the reader closes before that write finishes.
  void _remember(int? page) {
    final session = _session;
    if (session == null) return;
    final offset = _offset;
    final revision = ++_revision;
    _writes = _writes.then((_) async {
      if (revision != _revision) return;
      bool ok;
      try {
        ok = page == null
            ? await session.forget()
            : await session.save(
                LocalReadingPosition(section: page, offset: offset),
              );
      } catch (_) {
        ok = false;
      }
      if (_active && revision == _revision) _notify(page, ok);
    });
  }

  void _notify(int? page, bool ok) {
    final message = switch (page) {
      null when ok => context.tr(
        '已清除位置，本次阅读不再记录。',
        'Position cleared. Saving paused for this session.',
      ),
      null => context.tr(
        '未能清除位置，本次阅读已暂停记录。',
        'Could not clear the position. Saving is paused.',
      ),
      _ when !ok && !_saveFailed => context.tr(
        '未能保存本机阅读位置。',
        'Could not save the position on this device.',
      ),
      _ => null,
    };
    _saveFailed = page != null && !ok;
    if (message == null) return;
    if (ModalRoute.isCurrentOf(context) == false) return;
    showToast(context, message, tone: ok ? ToastTone.success : ToastTone.error);
  }

  void _jump(int index) {
    if (index < 0 || index >= _count || index == _index) return;
    // Keep just the last displayed panel until another page actually paints.
    // Failed or skipped requests must not replace it or trigger extra writes.
    _turnOrigin = _paused ? null : _position;
    if (_turnOrigin == null) _offset = 0;
    _image?.dispose();
    _transform.value = Matrix4.identity();
    setState(() {
      _image = null;
      _error = null;
      _preview = null;
      _index = index;
    });
    _read();
  }

  void _move(int direction) => _jump(_index + (_rtl ? -direction : direction));

  Future<void> _settings() async {
    Widget option(
      _Option value,
      String label,
      IconData icon, {
      bool selected = false,
    }) => NouveauSelectOptionTile<_Option>(
      option: NouveauSelectOption(value: value, label: label, icon: icon),
      selected: selected,
      onTap: () => Navigator.of(context).pop(value),
    );
    final directions = [
      option(
        _Option.leftToRight,
        context.tr('从左向右翻页', 'Left to right'),
        Icons.arrow_forward_rounded,
        selected: !_rtl,
      ),
      option(
        _Option.rightToLeft,
        context.tr('从右向左翻页', 'Right to left'),
        Icons.arrow_back_rounded,
        selected: _rtl,
      ),
    ];
    final choice = await showNouveauGlassBottomSheet<_Option>(
      context: context,
      title: context.tr('阅读设置', 'Reader settings'),
      titleIcon: Icons.menu_book_rounded,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        spacing: 8,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              ChoiceChip(
                label: Text(context.tr('适合整页', 'Fit page')),
                selected: !_fitWidth,
                onSelected: (_) => Navigator.of(context).pop(_Option.fitPage),
              ),
              ChoiceChip(
                label: Text(context.tr('适合宽度', 'Fit width')),
                selected: _fitWidth,
                onSelected: (_) => Navigator.of(context).pop(_Option.fitWidth),
              ),
            ],
          ),
          LayoutBuilder(
            builder: (context, box) {
              final largeText = MediaQuery.textScalerOf(context).scale(15) > 21;
              if (box.maxWidth < 520 || largeText) {
                return Column(spacing: 8, children: directions);
              }
              return Row(
                spacing: 8,
                children: [
                  for (final tile in directions) Expanded(child: tile),
                ],
              );
            },
          ),
          const SizedBox(height: 4),
          NouveauNoticeBanner(
            message: _paused
                ? context.tr(
                    '本次阅读已暂停记录位置。',
                    'Saving is paused for this session.',
                  )
                : context.tr(
                    '阅读位置只保存在本机。下次选择同一文件即可继续。',
                    'Positions stay on this device. Choose the same file to continue reading.',
                  ),
          ),
          option(
            _Option.recording,
            _paused
                ? context.tr('继续记录位置', 'Resume saving')
                : context.tr('清除位置并暂停记录', 'Clear position and pause saving'),
            _paused
                ? Icons.bookmark_add_outlined
                : Icons.bookmark_remove_outlined,
          ),
        ],
      ),
    );
    if (!mounted || choice == null) return;
    if (choice == _Option.recording) {
      dismissToast(context);
      setState(() => _paused = !_paused);
      if (_paused) {
        _turnOrigin = null;
        _offset = 0;
        _remember(null);
      } else {
        _snapshot(resume: true);
      }
    } else if (choice == _Option.fitWidth || choice == _Option.fitPage) {
      final fitWidth = choice == _Option.fitWidth;
      if (fitWidth == _fitWidth) return;
      if (!fitWidth && _turnOrigin != null) {
        _turnOrigin = LocalReadingPosition(section: _turnOrigin!.section);
      }
      _transform.value = Matrix4.identity();
      setState(() => _fitWidth = fitWidth);
    } else {
      setState(() => _rtl = choice == _Option.rightToLeft);
    }
  }

  String _pageLabel(int index) => context.tr(
    '第 ${index + 1} 页，共 $_count 页',
    'Page ${index + 1} of $_count',
  );

  Widget _navigation() {
    Widget arrow(int direction) {
      final step = _rtl ? -direction : direction;
      final next = _index + step;
      return IconButton(
        tooltip: step < 0
            ? context.tr('上一页', 'Previous page')
            : context.tr('下一页', 'Next page'),
        onPressed: next < 0 || next >= _count ? null : () => _jump(next),
        icon: Icon(
          direction < 0
              ? Icons.chevron_left_rounded
              : Icons.chevron_right_rounded,
        ),
      );
    }

    return SafeArea(
      top: false,
      child: Center(
        heightFactor: 1,
        child: ConstrainedBox(
          // Slider otherwise expands to the full height the Scaffold offers
          // its bottomNavigationBar, leaving the page with no viewport.
          constraints: const BoxConstraints(
            maxWidth: 760,
            maxHeight: kToolbarHeight,
          ),
          child: Row(
            children: [
              arrow(-1),
              Expanded(
                child: Directionality(
                  textDirection: _rtl ? TextDirection.rtl : TextDirection.ltr,
                  child: Slider(
                    value: (_preview ?? _index).toDouble(),
                    max: (_count - 1).toDouble(),
                    divisions: _count - 1,
                    semanticFormatterCallback: (value) =>
                        _pageLabel(value.round()),
                    onChanged: (value) =>
                        setState(() => _preview = value.round()),
                    onChangeEnd: (value) {
                      setState(() => _preview = null);
                      _jump(value.round());
                    },
                  ),
                ),
              ),
              arrow(1),
            ],
          ),
        ),
      ),
    );
  }

  String _message(CbzFailure issue) => switch (issue) {
    CbzFailure.encrypted => context.tr(
      '暂不支持加密的漫画包。',
      'Encrypted archives are not supported.',
    ),
    CbzFailure.unsupported => context.tr(
      '请选择使用存储或 Deflate 压缩的 CBZ。',
      'Choose a CBZ with stored or Deflate entries.',
    ),
    CbzFailure.noPages => context.tr(
      '没有找到 JPEG、PNG 或 WebP 漫画页。',
      'No JPEG, PNG or WebP pages found.',
    ),
    CbzFailure.tooLarge when _count == 0 => context.tr(
      '漫画包或展开的内容过大，请选择较短的单话或分卷。',
      'Archive or expanded contents too large. Try a shorter chapter.',
    ),
    CbzFailure.tooLarge => context.tr(
      '这一页的图片过大。',
      'This page is too large to display.',
    ),
    CbzFailure.damagedPage => context.tr(
      '这一页损坏或图片格式不支持。',
      'This page is damaged or uses an unsupported image format.',
    ),
    _ => context.tr(
      '无法打开漫画包，请检查文件。',
      'Could not open this comic. Check the file.',
    ),
  };

  Widget _body() {
    final error = _error;
    if (error != null) {
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: NouveauNoticeBanner(
              icon: Icons.broken_image_outlined,
              message: _message(error),
            ),
          ),
        ),
      );
    }
    final image = _image;
    if (image == null) return const Center(child: CircularProgressIndicator());
    return _PageView(
      key: _page,
      image: image,
      fitWidth: _fitWidth,
      transform: _transform,
      label: _pageLabel(_index),
      controls: _controls,
      toggle: () => setState(() => _controls = !_controls),
      move: _move,
    );
  }

  @override
  Widget build(BuildContext context) {
    final current = _preview ?? _index;
    return CallbackShortcuts(
      bindings: {
        if (_fitWidth) ...{
          const SingleActivator(LogicalKeyboardKey.arrowUp): () =>
              _page.currentState?.scroll(-1),
          const SingleActivator(LogicalKeyboardKey.arrowDown): () =>
              _page.currentState?.scroll(1),
        },
        const SingleActivator(LogicalKeyboardKey.arrowLeft): () => _move(-1),
        const SingleActivator(LogicalKeyboardKey.arrowRight): () => _move(1),
        const SingleActivator(LogicalKeyboardKey.pageUp): () =>
            _jump(_index - 1),
        const SingleActivator(LogicalKeyboardKey.pageDown): () =>
            _jump(_index + 1),
        const SingleActivator(LogicalKeyboardKey.home): () => _jump(0),
        const SingleActivator(LogicalKeyboardKey.end): () => _jump(_count - 1),
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          appBar: _controls
              ? AppBar(
                  centerTitle: true,
                  title: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: _count == 0
                        ? Text(context.tr('本地漫画', 'Local comic'))
                        : Semantics(
                            liveRegion: true,
                            label: _pageLabel(current),
                            excludeSemantics: true,
                            child: Text('${current + 1} / $_count'),
                          ),
                  ),
                  actions: [
                    if (_image != null)
                      ValueListenableBuilder(
                        valueListenable: _transform,
                        builder: (context, transform, _) {
                          final zoomed = transform.getMaxScaleOnAxis() > 1.01;
                          return IconButton(
                            tooltip: zoomed
                                ? context.tr('还原缩放', 'Reset zoom')
                                : context.tr('放大页面', 'Zoom in'),
                            onPressed: () => _page.currentState?.zoom(),
                            icon: Icon(
                              zoomed
                                  ? Icons.zoom_out_rounded
                                  : Icons.zoom_in_rounded,
                            ),
                          );
                        },
                      ),
                    if (_count > 0)
                      IconButton(
                        tooltip: context.tr('阅读设置', 'Reader settings'),
                        onPressed: _settings,
                        icon: const Icon(Icons.tune_rounded),
                      ),
                  ],
                )
              : null,
          body: PopScope<void>(
            onPopInvokedWithResult: (popped, _) {
              if (popped) _snapshot();
            },
            child: SafeArea(child: SizedBox.expand(child: _body())),
          ),
          bottomNavigationBar: _controls && _count > 1 ? _navigation() : null,
        ),
      ),
    );
  }
}

class _PageView extends StatefulWidget {
  const _PageView({
    super.key,
    required this.image,
    required this.transform,
    required this.label,
    required this.controls,
    required this.toggle,
    required this.move,
    required this.fitWidth,
  });

  final ui.Image image;
  final TransformationController transform;
  final String label;
  final bool controls;
  final VoidCallback toggle;
  final ValueChanged<int> move;
  final bool fitWidth;

  @override
  State<_PageView> createState() => _PageViewState();
}

class _PageViewState extends State<_PageView> {
  Offset? _drag;
  Offset _anchor = Offset.zero;
  Matrix4? _beforeWheel;
  Size _viewport = Size.zero, _canvas = Size.zero;
  ({Matrix4 matrix, int offset})? _clamped;

  TransformationController get _transform => widget.transform;
  bool get _zoomed => _transform.value.getMaxScaleOnAxis() > 1.01;
  bool get _longPage => _canvas.height > _viewport.height;

  @override
  void didUpdateWidget(_PageView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.fitWidth || widget.image != oldWidget.image) _clamped = null;
  }

  int get stripOffset {
    final held = _clamped;
    if (held != null && identical(held.matrix, _transform.value)) {
      return held.offset;
    }
    if (!_longPage) return 0;
    return (_transform.toScene(Offset.zero).dy / _canvas.height * _stripUnits)
        .round()
        .clamp(0, _stripUnits - 1);
  }

  void restore(int offset) {
    final dy = -_canvas.height * offset / _stripUnits;
    _place(Offset(0, dy), 1);
    // A taller viewport can show this panel only below the top edge. Keep
    // its position until a pan or zoom replaces the clamped transform.
    _clamped = dy < _viewport.height - _canvas.height
        ? (matrix: _transform.value, offset: offset)
        : null;
  }

  void _place(Offset offset, double scale) {
    scale = math.max(1, scale);
    final dx = ui.clampDouble(
      offset.dx,
      _viewport.width - _canvas.width * scale,
      0,
    );
    final dy = ui.clampDouble(
      offset.dy,
      _viewport.height - _canvas.height * scale,
      0,
    );
    _transform.value = Matrix4.identity()
      ..translateByDouble(dx, dy, 0, 1)
      ..scaleByDouble(scale, scale, 1, 1);
  }

  void zoom([Offset? focus]) {
    final anchor = focus ?? _viewport.center(Offset.zero);
    final scale = _zoomed ? 1.0 : 2.0;
    _place(anchor - _transform.toScene(anchor) * scale, scale);
  }

  void scroll(int direction) {
    _pan(_transform.value, _viewport.height * .8 * direction);
  }

  void _pan(Matrix4 matrix, double delta) {
    final position = MatrixUtils.transformPoint(matrix, Offset.zero);
    _place(position - Offset(0, delta), matrix.getMaxScaleOnAxis());
  }

  void _layout(Size viewport) {
    final previous = _viewport;
    final position = viewport != previous && widget.fitWidth && !_zoomed
        ? stripOffset
        : 0;
    _viewport = viewport;
    final height = widget.fitWidth
        ? viewport.width * widget.image.height / widget.image.width
        : viewport.height;
    _canvas = Size(viewport.width, math.max(viewport.height, height));
    if (viewport == previous || previous.isEmpty) return;
    // Keep the same part of a strip in view on rotation. Also clamp the
    // bottom edge when hiding the toolbars makes the viewport taller.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || viewport != _viewport) return;
      if (position > 0) {
        restore(position);
        return;
      }
      final matrix = _transform.value;
      final offset = MatrixUtils.transformPoint(matrix, Offset.zero);
      _place(
        offset * (viewport.width / previous.width),
        matrix.getMaxScaleOnAxis(),
      );
    });
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      _layout(constraints.biggest);
      return Semantics(
        image: true,
        label: widget.label,
        hint: widget.controls
            ? context.tr('点按隐藏工具栏', 'Tap to hide controls')
            : context.tr('点按显示工具栏', 'Tap to show controls'),
        onTap: widget.toggle,
        onScrollUp: _longPage ? () => scroll(1) : null,
        onScrollDown: _longPage ? () => scroll(-1) : null,
        child: GestureDetector(
          key: ValueKey((widget.image, widget.fitWidth)),
          excludeFromSemantics: true,
          onTap: widget.toggle,
          onDoubleTapDown: (details) => _anchor = details.localPosition,
          onDoubleTap: () => zoom(_anchor),
          child: Listener(
            onPointerSignal: (event) {
              // InteractiveViewer handles the signal first. On a tall page
              // a plain wheel should pan from the pre-signal transform.
              final before = _beforeWheel;
              _beforeWheel = null;
              if (before != null &&
                  event is PointerScrollEvent &&
                  event.kind == ui.PointerDeviceKind.mouse &&
                  event.scrollDelta.dy != 0 &&
                  !HardwareKeyboard.instance.isControlPressed) {
                _pan(before, event.scrollDelta.dy);
              }
            },
            child: InteractiveViewer(
              constrained: false,
              transformationController: _transform,
              maxScale: 6,
              onInteractionStart: (details) {
                _beforeWheel = _longPage && details.pointerCount == 0
                    ? _transform.value
                    : null;
                _drag = details.pointerCount == 1 && !_zoomed
                    ? Offset.zero
                    : null;
              },
              onInteractionUpdate: (details) {
                if (details.pointerCount != 1 || _zoomed) _drag = null;
                if (_drag != null) _drag = _drag! + details.focalPointDelta;
              },
              onInteractionEnd: (_) {
                final drag = _drag;
                _drag = null;
                if (drag == null ||
                    _zoomed ||
                    drag.dx.abs() < 44 ||
                    drag.dx.abs() < 1.5 * drag.dy.abs()) {
                  return;
                }
                widget.move(drag.dx < 0 ? 1 : -1);
              },
              child: SizedBox.fromSize(
                size: _canvas,
                child: RawImage(image: widget.image, fit: BoxFit.contain),
              ),
            ),
          ),
        ),
      );
    },
  );
}
