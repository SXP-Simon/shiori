import 'package:flutter/material.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/data/storage/local_shelf_store.dart';
import 'package:shiori/l10n/app_language.dart';

NouveauCaptionStyle readCaptionStyle(LocalShelfStore store) {
  final values = store.loadCaptionStyle();
  return NouveauCaptionStyle(
    size:
        NouveauCaptionSize.values
            .where((s) => s.name == values.size)
            .firstOrNull ??
        NouveauCaptionSize.standard,
    systemFont: values.systemFont,
    backdrop: values.backdrop,
  );
}

class CaptionControls extends StatelessWidget {
  const CaptionControls({super.key, required this.style});

  final ValueNotifier<NouveauCaptionStyle> style;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: style,
    builder: (context, current, _) => NouveauCinemaCaptionEditor(
      value: current,
      sample: context.tr(
        '在光影之间，留下一枚书签。\n栞  ·  Shiori',
        'A bookmark between light and shade.\n栞  ·  Shiori',
      ),
      font: (
        title: context.tr('字体', 'Font'),
        bundled: context.tr('栞 · 文楷', 'Shiori · WenKai'),
        system: context.tr('系统字体', 'System'),
      ),
      sizeTitle: context.tr('字号', 'Size'),
      sizeLabels: {
        NouveauCaptionSize.small: context.tr('小', 'Small'),
        NouveauCaptionSize.standard: context.tr('标准', 'Default'),
        NouveauCaptionSize.large: context.tr('大', 'Large'),
        NouveauCaptionSize.extraLarge: context.tr('特大', 'Extra large'),
      },
      background: (
        title: context.tr('背景', 'Background'),
        backing: context.tr('半透明底色', 'Dark backing'),
        outline: context.tr('仅描边', 'Outline'),
      ),
      onChanged: (value) => style.value = value,
      resetLabel: context.tr('恢复默认', 'Reset to defaults'),
      onReset: () => style.value = const NouveauCaptionStyle(),
    ),
  );
}
