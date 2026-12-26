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
    builder: (context, current, _) {
      Widget choices<T>(
        String title,
        Map<T, String> values,
        T active,
        ValueChanged<T> change,
      ) {
        return Padding(
          padding: const EdgeInsets.only(top: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: Theme.of(context).textTheme.titleSmall),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                children: [
                  for (final entry in values.entries)
                    ChoiceChip(
                      label: Text(entry.value),
                      selected: active == entry.key,
                      onSelected: (_) => change(entry.key),
                    ),
                ],
              ),
            ],
          ),
        );
      }

      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            height: 112,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(18),
              gradient: const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0xFF152B2E), Color(0xFF988B69)],
              ),
            ),
            child: NouveauCinemaCaption(
              style: current,
              cue: context.tr(
                '在光影之间，留下一枚书签。\n栞  ·  Shiori',
                'A bookmark between light and shade.\n栞  ·  Shiori',
              ),
            ),
          ),
          choices(
            context.tr('字体', 'Font'),
            {
              false: context.tr('栞 · 文楷', 'Shiori · WenKai'),
              true: context.tr('系统字体', 'System'),
            },
            current.systemFont,
            (value) => style.value = current.copyWith(systemFont: value),
          ),
          choices(
            context.tr('字号', 'Size'),
            {
              NouveauCaptionSize.small: context.tr('小', 'Small'),
              NouveauCaptionSize.standard: context.tr('标准', 'Default'),
              NouveauCaptionSize.large: context.tr('大', 'Large'),
              NouveauCaptionSize.extraLarge: context.tr('特大', 'Extra large'),
            },
            current.size,
            (value) => style.value = current.copyWith(size: value),
          ),
          choices(
            context.tr('背景', 'Background'),
            {
              true: context.tr('半透明底色', 'Dark backing'),
              false: context.tr('仅描边', 'Outline'),
            },
            current.backdrop,
            (value) => style.value = current.copyWith(backdrop: value),
          ),
          const SizedBox(height: 12),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              onPressed: () => style.value = const NouveauCaptionStyle(),
              icon: const Icon(Icons.restart_alt_rounded),
              label: Text(context.tr('恢复默认', 'Reset to defaults')),
            ),
          ),
        ],
      );
    },
  );
}
