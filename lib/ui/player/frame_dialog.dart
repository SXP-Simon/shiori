import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/core/share/shiori_share.dart';
import 'package:shiori/ui/widgets/shiori_toast.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/services/player/cinema_host.dart';
import 'package:shiori/services/player/video_frame.dart';

/// Both variants refer to one paused instant, even when saving them separately.
class FrameDialog extends StatefulWidget {
  const FrameDialog({
    super.key,
    required this.capture,
    required this.position,
    this.save = saveFrame,
  });

  final Future<VideoFrame> Function() capture;
  final Duration position;
  final Future<bool> Function(File) save;

  @override
  State<FrameDialog> createState() => _FrameDialogState();
}

class _FrameDialogState extends State<FrameDialog> {
  VideoFrame? _frame;
  final _saved = <bool>{};
  bool _failed = false;
  bool _captions = false;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _capture();
  }

  Future<void> _capture() async {
    try {
      final frame = await widget.capture();
      if (!mounted) {
        await frame.dispose();
        return;
      }
      setState(() {
        _frame = frame;
        _captions = frame.cue.isNotEmpty;
      });
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  void dispose() {
    if (!_busy) unawaited(_frame?.dispose());
    super.dispose();
  }

  Future<void> _output({required bool share}) async {
    final frame = _frame;
    if (_busy || frame == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final file = await frame.export(captions: _captions);
      if (!mounted) return;
      if (share) {
        final result = await SharePlus.instance.share(
          ShareParams(
            files: [XFile(file.path, mimeType: 'image/png')],
            sharePositionOrigin: ShioriShare.origin(context),
          ),
        );
        if (result.status == ShareResultStatus.unavailable && mounted) {
          _error = context.tr(
            '当前无法分享，请先保存图片',
            'Sharing unavailable. Save the image first.',
          );
        }
      } else if (await widget.save(file)) {
        _saved.add(_captions);
        if (mounted) {
          showSuccessToast(
            context,
            context.tr('截图已保存', 'Frame saved'),
            icon: Icons.photo_library_outlined,
          );
        }
      }
    } catch (_) {
      if (mounted) {
        _error = share
            ? context.tr('无法分享截图，请重试', 'Could not share this frame. Try again.')
            : context.tr(
                '保存失败，请检查可用空间后重试',
                'Could not save. Check free space and try again.',
              );
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      } else {
        await frame.dispose();
      }
    }
  }

  String get _time {
    final at = widget.position;
    String two(int value) => value.toString().padLeft(2, '0');
    return [
      if (at.inHours > 0) two(at.inHours),
      two(at.inMinutes.remainder(60)),
      two(at.inSeconds.remainder(60)),
    ].join(':');
  }

  Widget _preview(VideoFrame frame) => ClipRRect(
    borderRadius: BorderRadius.circular(16),
    child: ColoredBox(
      color: Colors.black,
      child: AspectRatio(
        aspectRatio: frame.size.aspectRatio,
        child: InteractiveViewer(
          maxScale: 6,
          child: Semantics(
            image: true,
            label: _captions ? frame.cue : context.tr('原始画面', 'Original frame'),
            child: FittedBox(
              child: CustomPaint(
                size: frame.size,
                painter: _PreviewPainter(frame, _captions),
              ),
            ),
          ),
        ),
      ),
    ),
  );

  Widget _options(VideoFrame frame) {
    final saved = _saved.contains(_captions);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '${frame.image.width} × ${frame.image.height}   ·   PNG   ·   $_time',
          style: Theme.of(context).textTheme.labelMedium?.copyWith(
            color: context.nouveau.scheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 10),
        if (frame.cue.isEmpty)
          Text(
            context.tr(
              '此刻没有字幕，将保存原画。',
              'No active subtitle. The original frame will be saved.',
            ),
          )
        else
          Wrap(
            spacing: 10,
            children: [
              for (final withText in [false, true])
                ChoiceChip(
                  label: Text(
                    withText
                        ? context.tr('带字幕', 'With subtitles')
                        : context.tr('原画', 'Original'),
                  ),
                  selected: _captions == withText,
                  onSelected: _busy
                      ? null
                      : (_) => setState(() {
                          _captions = withText;
                          _error = null;
                        }),
                ),
            ],
          ),
        const SizedBox(height: 14),
        Wrap(
          spacing: 10,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              icon: Icon(saved ? Icons.check_rounded : Icons.save_alt_rounded),
              label: Text(
                saved
                    ? context.tr('已保存', 'Saved')
                    : context.tr('保存图片', 'Save image'),
              ),
              onPressed: _busy || saved ? null : () => _output(share: false),
            ),
            if (!Platform.isLinux)
              OutlinedButton.icon(
                icon: const Icon(Icons.share_outlined),
                label: Text(context.tr('分享', 'Share')),
                onPressed: _busy ? null : () => _output(share: true),
              ),
          ],
        ),
        if (_busy)
          const Padding(
            padding: EdgeInsets.only(top: 8),
            child: NouveauStreamingShimmer(height: 4, radius: 2),
          ),
        if (_error != null || saved)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Semantics(
              liveRegion: true,
              child: Text(
                _error ??
                    (Platform.isWindows || Platform.isMacOS || Platform.isLinux
                        ? context.tr(
                            '已保存到下载文件夹中的 Shiori 目录',
                            'Saved to Downloads/Shiori',
                          )
                        : context.tr('截图已保存', 'Screenshot saved')),
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: _error != null
                      ? context.nouveau.scheme.error
                      : context.nouveau.accentInk,
                ),
              ),
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final frame = _frame;
    return PopScope(
      canPop: !_busy,
      child: Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        constraints: const BoxConstraints(maxWidth: 900),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  const PrismGlyphBadge(icon: Icons.photo_camera_outlined),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      context.tr('视频截图', 'Screenshot'),
                      style: Theme.of(context).textTheme.titleMedium,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  IconButton(
                    tooltip: context.tr('关闭', 'Close'),
                    onPressed: _busy ? null : () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Flexible(
                child: LayoutBuilder(
                  builder: (context, box) {
                    if (frame == null) {
                      return _failed
                          ? SingleChildScrollView(
                              child: Text(
                                context.tr(
                                  '暂时无法读取视频帧，请等画面出现后重试。',
                                  'No video frame available. Wait for playback and try again.',
                                ),
                              ),
                            )
                          : const AspectRatio(
                              aspectRatio: 16 / 9,
                              child: NouveauStreamingShimmer(radius: 16),
                            );
                    }
                    if (box.maxWidth >= 560 && box.maxHeight < 500) {
                      return Row(
                        children: [
                          Expanded(child: Center(child: _preview(frame))),
                          const SizedBox(width: 16),
                          SizedBox(
                            width: 235,
                            child: SingleChildScrollView(
                              child: _options(frame),
                            ),
                          ),
                        ],
                      );
                    }
                    return SingleChildScrollView(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Center(
                            child: ConstrainedBox(
                              constraints: BoxConstraints(
                                maxHeight: box.maxHeight * .64,
                              ),
                              child: _preview(frame),
                            ),
                          ),
                          const SizedBox(height: 14),
                          _options(frame),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PreviewPainter extends CustomPainter {
  const _PreviewPainter(this.frame, this.captions);

  final VideoFrame frame;
  final bool captions;

  @override
  void paint(Canvas canvas, Size size) =>
      frame.paint(canvas, captions: captions);

  @override
  bool shouldRepaint(_PreviewPainter oldDelegate) =>
      frame != oldDelegate.frame || captions != oldDelegate.captions;
}
