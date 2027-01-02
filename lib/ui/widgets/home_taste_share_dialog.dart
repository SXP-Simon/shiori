import 'dart:ui' as ui;

import 'package:file_selector_platform_interface/file_selector_platform_interface.dart'
    as selector;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:share_plus/share_plus.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/ui/widgets/home_taste_copy.dart';
import 'package:shiori/ui/widgets/shiori_toast.dart';
import 'package:shiori_recommend/shiori_recommend.dart';
import 'package:shiori_ui/shiori_ui.dart';

/// Opens the botanical bookplate share poster dialog for an anonymized local
/// [TastePortrait]. Zero account IDs, tokens, or private titles are included.
Future<void> showHomeTasteShareDialog(
  BuildContext context,
  TastePortrait portrait,
) async {
  await showNouveauDialog<bool>(
    context: context,
    builder: (_) => _TasteShareDialog(portrait),
  );
}

class _TasteShareDialog extends StatefulWidget {
  const _TasteShareDialog(this.portrait);

  final TastePortrait portrait;

  @override
  State<_TasteShareDialog> createState() => _TasteShareDialogState();
}

class _TasteShareDialogState extends State<_TasteShareDialog> {
  final _art = GlobalKey();
  bool _busy = false;
  Brightness? _brightness;
  bool get _save => !kIsWeb && defaultTargetPlatform == TargetPlatform.linux;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _brightness ??= Theme.of(context).brightness;
  }

  Rect? _origin(BuildContext context) {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize || box.size.isEmpty) return null;
    final center = box.localToGlobal(box.size.center(Offset.zero));
    final viewport = Offset.zero & MediaQuery.sizeOf(context);
    return Rect.fromCenter(
      center: viewport.contains(center) ? center : viewport.center,
      width: 1,
      height: 1,
    );
  }

  Future<Uint8List> _png() async {
    final boundary =
        _art.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage(
      pixelRatio: (2700 / boundary.size.height).clamp(0.5, 3.0),
    );
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) throw StateError('PNG encoding failed');
      return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    } finally {
      image.dispose();
    }
  }

  Future<void> _export() async {
    if (_busy) return;
    dismissToast(context);
    setState(() => _busy = true);
    try {
      final bytes = await _png();
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      final mode = (_brightness ?? Theme.of(context).brightness).name;
      final name =
          'Shiori-taste-portrait-$mode-${DateTime.now().millisecondsSinceEpoch}.png';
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
          showSuccessToast(context, context.tr('海报已保存', 'Poster saved'));
        }
      } else {
        final result = await SharePlus.instance.share(
          ShareParams(
            files: [file],
            fileNameOverrides: [name],
            title: tasteSummaryTitle(context, widget.portrait),
            sharePositionOrigin: _origin(context),
          ),
        );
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
                  '无法保存海报，请尝试其他位置',
                  'Could not save the poster. Try another folder.',
                )
              : context.tr(
                  '无法分享海报，可改用复制',
                  'Could not share the poster. Try copying instead.',
                ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final portrait = widget.portrait;
    final zh = context.isChinese;
    final effectiveBrightness = _brightness ?? Theme.of(context).brightness;
    final activeFacets = portrait.topicalFacets
        .where((f) => f.stage != FacetLifecycleStage.cooling)
        .take(6)
        .map(
          (f) => NouveauTasteFacetSummary(
            label: f.facet.label(chinese: zh),
            stageLabel: tasteStageLabel(context, f.stage),
            tone: tasteStageTone(f.stage),
            strength: f.strength,
          ),
        )
        .toList(growable: false);

    return NouveauShareDialog(
      dismissLabel: context.tr('返回', 'Back'),
      onDismiss: () => Navigator.of(context).pop(),
      actionLabel: _save
          ? context.tr('保存图片', 'Save image')
          : context.tr('分享海报', 'Share poster'),
      actionIcon: _save ? Icons.download_rounded : Icons.ios_share_rounded,
      onAction: _export,
      busy: _busy,
      brightness: effectiveBrightness,
      onBrightnessChanged: (value) => setState(() => _brightness = value),
      lightLabel: context.tr('浅色', 'Light'),
      darkLabel: context.tr('深色', 'Dark'),
      child: Builder(
        builder: (posterContext) => NouveauTasteShareCard(
          key: const ValueKey('shiori-taste-share-artwork'),
          captureKey: _art,
          title: tasteSummaryTitle(posterContext, portrait),
          slices: tasteCompositionSlices(
            posterContext,
            portrait.componentShares,
          ),
          facets: activeFacets,
          footerNote: posterContext.tr('来查查最近你的成分', 'Check your anime mix'),
          footerLink: 'github.com/umbrae-lab/shiori',
        ),
      ),
    );
  }
}
