part of 'shiori_share.dart';

Future<void> _showCard(
  BuildContext sheet,
  NouveauShareContent content,
  String coverUrl,
) async {
  // Encode exactly the public URL printed on the card, only on request.
  final url = content.linkLabel;
  final code = url.isNotEmpty && url.length <= 180
      ? QrImage(
          QrCode.fromData(data: url, errorCorrectLevel: QrErrorCorrectLevel.M),
        )
      : null;
  final shared = await showNouveauDialog<bool>(
    context: sheet,
    builder: (_) => _CardDialog(content, coverUrl, code),
  );
  if (shared == true &&
      sheet.mounted &&
      ModalRoute.of(sheet)?.isCurrent == true) {
    Navigator.of(sheet).pop();
  }
}

class _CardDialog extends StatefulWidget {
  const _CardDialog(this.content, this.coverUrl, this.code);

  final NouveauShareContent content;
  final String coverUrl;
  final QrImage? code;

  @override
  State<_CardDialog> createState() => _CardDialogState();
}

class _CardDialogState extends State<_CardDialog> {
  final _art = GlobalKey();
  bool _busy = false;
  Brightness? _brightness;
  // share_plus supports text only on Linux. Use its system file chooser.
  bool get _save => !kIsWeb && defaultTargetPlatform == TargetPlatform.linux;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _brightness ??= Theme.of(context).brightness;
  }

  Future<Uint8List> _png() async {
    final boundary =
        _art.currentContext!.findRenderObject() as RenderRepaintBoundary;
    // Capture only the artwork. Keep the output independent of screen size,
    // scaling and the surrounding page, including any account information.
    final image = await boundary.toImage(
      pixelRatio: (2700 / boundary.size.height).clamp(0.1, 3.0),
    );
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) throw StateError('PNG encoding failed');
      return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    } finally {
      image.dispose();
    }
  }

  Future<void> _send() async {
    if (_busy) return;
    dismissToast(context);
    setState(() => _busy = true);
    try {
      final bytes = await _png();
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      final mode = (_brightness ?? Theme.of(context).brightness).name;
      final name =
          'Shiori-card-$mode-${DateTime.now().millisecondsSinceEpoch}.png';
      final file = XFile.fromData(bytes, mimeType: 'image/png', name: name);
      if (_save) {
        final dest = await selector.FileSelectorPlatform.instance
            .getSaveLocation(
              acceptedTypeGroups: const [
                selector.XTypeGroup(label: 'PNG', extensions: ['png']),
              ],
              options: selector.SaveDialogOptions(suggestedName: name),
            );
        if (dest == null) return;
        await file.saveTo(dest.path);
        if (mounted) {
          showSuccessToast(context, context.tr('图卡已保存', 'Card saved'));
        }
      } else {
        final result = await SharePlus.instance.share(
          ShareParams(
            files: [file],
            fileNameOverrides: [name],
            title: widget.content.title,
            sharePositionOrigin: ShioriShare.origin(context),
          ),
        );
        // Some OS versions open the chooser without reporting the outcome.
        // Treat cancellation as a return to the preview. Never claim delivery.
        if (result.status == ShareResultStatus.dismissed) return;
      }
      if (mounted && ModalRoute.of(context)?.isCurrent == true) {
        Navigator.of(context).pop(true);
      }
    } catch (_) {
      if (mounted && ModalRoute.of(context)?.isCurrent == true) {
        showErrorToast(
          context,
          _save
              ? context.tr(
                  '无法保存图卡，请尝试其他位置',
                  'Could not save the card. Try another folder.',
                )
              : context.tr(
                  '无法分享图卡，可改用文字分享',
                  'Could not share the card. Try sharing as text.',
                ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => NouveauShareDialog(
    dismissLabel: context.tr('返回', 'Back'),
    onDismiss: () => Navigator.of(context).pop(),
    actionLabel: _save
        ? context.tr('保存图片', 'Save image')
        : context.tr('发送图片', 'Share image'),
    actionIcon: _save ? Icons.download_rounded : Icons.ios_share_rounded,
    onAction: _send,
    busy: _busy,
    brightness: _brightness ?? Theme.of(context).brightness,
    onBrightnessChanged: (value) => setState(() => _brightness = value),
    lightLabel: context.tr('浅色', 'Light'),
    darkLabel: context.tr('深色', 'Dark'),
    child: _artwork(context),
  );

  Widget _artwork(BuildContext context) {
    final code = widget.code;
    final url = widget.content.linkLabel.toLowerCase();
    final codeCaption = url.contains('anilist.co')
        ? 'AniList'
        : (url.contains('bgm.tv') ||
              url.contains('bangumi.tv') ||
              url.contains('chii.in'))
        ? 'Bangumi'
        : null;
    Widget card(Widget? frame) => NouveauShareCard(
      key: const ValueKey('shiori-share-artwork'),
      captureKey: _art,
      content: widget.content,
      cover: frame,
      backdrop: frame,
      repoLabel: 'github.com/umbrae-lab/shiori',
      codeSize: 64,
      codeCaption: codeCaption,
      code: code == null
          ? null
          : NouveauMatrixCode(
              moduleCount: code.moduleCount,
              isDark: code.isDark,
            ),
    );

    // A single decoded frame supplies both the backdrop and the poster. A
    // missing or unavailable image leaves a usable, text-only design.
    if (widget.coverUrl.isEmpty) return card(null);
    final source = NetworkImage(widget.coverUrl);
    final scope = context
        .dependOnInheritedWidgetOfExactType<NouveauNetworkImageScope>();
    return Image(
      image: scope?.resolve(source) ?? source,
      fit: BoxFit.cover,
      excludeFromSemantics: true,
      frameBuilder: (_, image, frame, _) => card(frame == null ? null : image),
      errorBuilder: (_, _, _) => card(null),
    );
  }
}
