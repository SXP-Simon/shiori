part of 'shiori_share.dart';

/// Keep the common actions together, even when the detail page has several
/// extra links or a signed-in viewer can compose an AniList post.
class _TitleActions extends StatelessWidget {
  const _TitleActions({
    required this.share,
    required this.card,
    required this.copyDetails,
    required this.copyLink,
    required this.copyTitle,
  });

  final VoidCallback share, card, copyDetails;
  final VoidCallback? copyLink;
  final String copyTitle;

  @override
  Widget build(BuildContext context) {
    final actions = [
      (Icons.ios_share_rounded, context.tr('系统分享', 'Share'), share),
      (Icons.photo_library_outlined, context.tr('分享图卡', 'Share card'), card),
      if (copyLink case final callback?)
        (Icons.link_rounded, context.tr('复制链接', 'Copy link'), callback),
      (Icons.copy_all_rounded, copyTitle, copyDetails),
    ];
    return LayoutBuilder(
      builder: (context, bounds) {
        final paired =
            bounds.maxWidth >= 300 &&
            MediaQuery.textScalerOf(context).scale(14) <= 16;
        final width = paired ? (bounds.maxWidth - 10) / 2 : bounds.maxWidth;
        final primary = context.nouveau.accentInk;
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Wrap(
            spacing: 10,
            runSpacing: 8,
            children: [
              for (final (index, action) in actions.indexed)
                SizedBox(
                  width: index == actions.length - 1 && index.isEven
                      ? bounds.maxWidth
                      : width,
                  child: TextButton(
                    onPressed: action.$3,
                    style: TextButton.styleFrom(
                      backgroundColor: index < 2
                          ? primary.withValues(alpha: .11)
                          : context.nouveau.scheme.surfaceContainerHigh
                                .withValues(alpha: .65),
                      foregroundColor: index < 2
                          ? primary
                          : context.nouveau.scheme.onSurface,
                      minimumSize: const Size(0, 48),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 10,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(18),
                      ),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(action.$1, size: 19),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(action.$2, textAlign: TextAlign.center),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

Future<void> _showCard(BuildContext sheet, AnimeShare anime, String url) async {
  final shared = await showDialog<bool>(
    context: sheet,
    builder: (_) => _CardDialog(anime, url),
  );
  if (shared == true &&
      sheet.mounted &&
      ModalRoute.of(sheet)?.isCurrent == true) {
    Navigator.of(sheet).pop();
  }
}

class _CardDialog extends StatefulWidget {
  const _CardDialog(this.anime, this.url);
  final AnimeShare anime;
  final String url;

  @override
  State<_CardDialog> createState() => _CardDialogState();
}

class _CardDialogState extends State<_CardDialog> {
  final _art = GlobalKey();
  bool _busy = false;
  // share_plus supports text only on Linux. Use its system file chooser.
  bool get _save => !kIsWeb && defaultTargetPlatform == TargetPlatform.linux;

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
      const name = 'Shiori-card.png';
      final file = XFile.fromData(bytes, mimeType: 'image/png', name: name);
      if (_save) {
        final dest = await selector.FileSelectorPlatform.instance
            .getSaveLocation(
              acceptedTypeGroups: const [
                selector.XTypeGroup(label: 'PNG', extensions: ['png']),
              ],
              options: const selector.SaveDialogOptions(suggestedName: name),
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
            fileNameOverrides: const [name],
            title: widget.anime.title,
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
  Widget build(BuildContext context) {
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
      clipBehavior: Clip.antiAlias,
      backgroundColor: Theme.of(context).colorScheme.surface,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 412),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: FittedBox(
                fit: BoxFit.contain,
                child: MediaQuery.withNoTextScaling(
                  child: RepaintBoundary(
                    key: _art,
                    child: SizedBox(
                      width: 360,
                      child: _Artwork(widget.anime, widget.url),
                    ),
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
              child: OverflowBar(
                alignment: MainAxisAlignment.spaceBetween,
                overflowAlignment: OverflowBarAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: Text(context.tr('返回', 'Back')),
                  ),
                  FilledButton.icon(
                    onPressed: _busy ? null : _send,
                    icon: _busy
                        ? const SizedBox.square(
                            dimension: 17,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : Icon(
                            _save
                                ? Icons.download_rounded
                                : Icons.ios_share_rounded,
                            size: 18,
                          ),
                    label: Text(
                      _save
                          ? context.tr('保存图片', 'Save image')
                          : context.tr('发送图片', 'Share image'),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Artwork extends StatelessWidget {
  const _Artwork(this.anime, this.url);
  final AnimeShare anime;
  final String url;

  @override
  Widget build(BuildContext context) {
    // A single decoded frame supplies both the backdrop and the poster. A
    // missing or unavailable image leaves a usable, text-only design.
    if (anime.cover.isEmpty) return _layout(context, null);
    final source = NetworkImage(anime.cover);
    final scope = context
        .dependOnInheritedWidgetOfExactType<NouveauNetworkImageScope>();
    return Image(
      image: scope?.resolve(source) ?? source,
      fit: BoxFit.cover,
      excludeFromSemantics: true,
      frameBuilder: (context, image, frame, _) =>
          _layout(context, frame == null ? null : image),
      errorBuilder: (context, _, _) => _layout(context, null),
    );
  }

  Widget _layout(BuildContext context, Widget? art) {
    final palette = context.nouveau;
    final scheme = palette.scheme;
    final theme = Theme.of(context).textTheme;
    final paper = Color.alphaBlend(
      palette.accentInk.withValues(alpha: .045),
      scheme.surface.withValues(alpha: 1),
    );
    final muted = scheme.onSurfaceVariant;
    final facts = art == null ? anime.facts : anime.release;
    final title = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          anime.title,
          style: theme.headlineSmall?.copyWith(
            fontWeight: FontWeight.w700,
            height: 1.2,
            fontSize: 23,
            color: scheme.onSurface,
          ),
        ),
        if (anime.alternative.isNotEmpty) ...[
          const SizedBox(height: 5),
          Text(
            anime.alternative,
            style: theme.bodySmall?.copyWith(color: muted, height: 1.35),
          ),
        ],
        if (facts.isNotEmpty) ...[
          const SizedBox(height: 9),
          Text(
            facts,
            style: theme.labelLarge?.copyWith(
              color: palette.accentInk,
              height: 1.4,
              fontSize: 12.5,
              letterSpacing: 0,
            ),
          ),
        ],
      ],
    );
    return ColoredBox(
      key: const ValueKey('shiori-share-artwork'),
      color: paper,
      child: Stack(
        children: [
          if (art != null)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: 166,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  art,
                  DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          paper.withValues(alpha: .08),
                          paper.withValues(alpha: .48),
                          paper.withValues(alpha: .94),
                          paper,
                        ],
                        stops: const [0, .38, .73, 1],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          if (art != null && anime.rating.isNotEmpty)
            Positioned(
              right: 18,
              top: 18,
              child: DecoratedBox(
                decoration: const ShapeDecoration(
                  shape: StadiumBorder(side: BorderSide(color: Colors.white30)),
                  color: Color(0xC21A171D),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  child: Text(
                    '★ ${anime.rating}',
                    style: theme.labelLarge?.copyWith(
                      color: Colors.white,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            ),
          Padding(
            padding: EdgeInsets.fromLTRB(22, art == null ? 28 : 64, 22, 18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (art == null)
                  title
                else
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: 108,
                        height: 154,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(14),
                          color: paper,
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: .18),
                              blurRadius: 15,
                              offset: const Offset(0, 5),
                            ),
                          ],
                        ),
                        padding: const EdgeInsets.all(2),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(12),
                          child: art,
                        ),
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.only(top: 54),
                          child: title,
                        ),
                      ),
                    ],
                  ),
                if (anime.credits.isNotEmpty) ...[
                  const SizedBox(height: 18),
                  Text(
                    anime.credits,
                    style: theme.labelMedium?.copyWith(
                      color: palette.accentInk,
                      height: 1.5,
                    ),
                  ),
                ],
                if (anime.summary.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Text(
                    anime.summary,
                    style: theme.bodyMedium?.copyWith(
                      color: scheme.onSurface,
                      height: 1.64,
                      fontSize: 15,
                    ),
                  ),
                ],
                const SizedBox(height: 20),
                Divider(
                  height: 1,
                  color: palette.accentInk.withValues(alpha: .22),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Shiori',
                            style: theme.titleLarge?.copyWith(
                              fontFamily: kNouveauDisplayFont,
                              fontSize: 21,
                              color: palette.accentInk,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          if (url.isNotEmpty) ...[
                            const SizedBox(height: 4),
                            Text(
                              url,
                              style: theme.labelMedium?.copyWith(color: muted),
                            ),
                          ],
                        ],
                      ),
                    ),
                    if (url.isNotEmpty && url.length <= 180) ...[
                      const SizedBox(width: 14),
                      RepaintBoundary(
                        child: CustomPaint(
                          size: const Size.square(66),
                          painter: _CatalogCode(url),
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Four modules of quiet space and opaque, high-contrast squares work in
/// both themes. Only the canonical URL printed beside the code is encoded.
class _CatalogCode extends CustomPainter {
  _CatalogCode(this.url);
  final String url;
  late final qr = QrImage(
    QrCode.fromData(data: url, errorCorrectLevel: QrErrorCorrectLevel.M),
  );
  @override
  void paint(Canvas canvas, Size size) {
    final ink = Paint()
      ..color = const Color(0xFF19171A)
      ..isAntiAlias = false;
    final steps = qr.moduleCount + 8;
    final pitch = size.shortestSide / steps;
    canvas.drawRRect(
      RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(6)),
      Paint()..color = Colors.white,
    );
    for (var row = 0; row < qr.moduleCount; row++) {
      for (var col = 0; col < qr.moduleCount; col++) {
        if (qr.isDark(row, col)) {
          canvas.drawRect(
            Rect.fromLTWH((col + 4) * pitch, (row + 4) * pitch, pitch, pitch),
            ink,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(_CatalogCode oldDelegate) => oldDelegate.url != url;
}
