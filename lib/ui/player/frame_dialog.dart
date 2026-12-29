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

  @override
  Widget build(BuildContext context) {
    final frame = _frame;
    final saved = _saved.contains(_captions);
    return NouveauCinemaFrameDialog(
      title: context.tr('视频截图', 'Screenshot'),
      closeTooltip: context.tr('关闭', 'Close'),
      onClose: () => Navigator.pop(context),
      busy: _busy,
      loadError: _failed
          ? context.tr(
              '暂时无法读取视频帧，请等画面出现后重试。',
              'No video frame available. Wait for playback and try again.',
            )
          : null,
      frame: frame == null
          ? null
          : NouveauCinemaFrame(
              size: frame.size,
              preview: CustomPaint(painter: _PreviewPainter(frame, _captions)),
              semanticLabel: _captions
                  ? frame.cue
                  : context.tr('原始画面', 'Original frame'),
              details:
                  '${frame.image.width} × ${frame.image.height}   ·   PNG   ·   $_time',
              captionHint: context.tr(
                '此刻没有字幕，将保存原画。',
                'No active subtitle. The original frame will be saved.',
              ),
              captions: frame.cue.isEmpty
                  ? null
                  : (
                      value: _captions,
                      originalLabel: context.tr('原画', 'Original'),
                      captionedLabel: context.tr('带字幕', 'With subtitles'),
                      onChanged: (withText) => setState(() {
                        _captions = withText;
                        _error = null;
                      }),
                    ),
              saved: saved,
              onSave: () => _output(share: false),
              saveLabel: saved
                  ? context.tr('已保存', 'Saved')
                  : context.tr('保存图片', 'Save image'),
              savedMessage:
                  Platform.isWindows || Platform.isMacOS || Platform.isLinux
                  ? context.tr(
                      '已保存到下载文件夹中的 Shiori 目录',
                      'Saved to Downloads/Shiori',
                    )
                  : context.tr('截图已保存', 'Screenshot saved'),
              errorMessage: _error,
              share: Platform.isLinux
                  ? null
                  : (
                      label: context.tr('分享', 'Share'),
                      onPressed: () => _output(share: true),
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
