import 'package:flutter/material.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori_ui/shiori_ui.dart';

Future<String?> showReadingTitlePicker(
  BuildContext context, {
  required List<String> names,
  required String selected,
}) => showNouveauSelectOptionSheet<String>(
  context: context,
  title: context.tr('切换书名', 'Other titles'),
  titleIcon: Icons.translate_rounded,
  selectedValue: selected,
  options: [
    for (final name in names)
      NouveauSelectOption(
        value: name,
        label: name,
        icon: Icons.menu_book_rounded,
      ),
  ],
);
