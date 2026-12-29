import 'package:flutter/material.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/l10n/app_language.dart';

/// Keep the heading and long translated titles in the same scrollable area.
Future<String?> showReadingTitlePicker(
  BuildContext context, {
  required List<String> names,
  required String selected,
}) => showNouveauGlassBottomSheet<String>(
  context: context,
  title: context.tr('切换书名', 'Other titles'),
  titleIcon: Icons.translate_rounded,
  child: Column(
    mainAxisSize: MainAxisSize.min,
    spacing: 8,
    children: [
      for (final name in names)
        NouveauSelectOptionTile<String>(
          selected: name == selected,
          option: NouveauSelectOption(
            value: name,
            label: name,
            icon: Icons.menu_book_rounded,
          ),
          onTap: () => Navigator.of(context).pop(name),
        ),
    ],
  ),
);
