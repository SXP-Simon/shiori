import 'package:flutter/material.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/services/clipboard_link_service.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/ui/widgets/anilist_icon.dart';
import 'package:shiori/ui/widgets/ecosystem_icons.dart';

/// Displays a compact Shiori glass sheet when multiple Bangumi / AniList links
/// are detected together in clipboard text (e.g. a friend's recommendation list).
Future<void> showClipboardLinksSheet(
  BuildContext context, {
  required AppController controller,
  required List<ResolvedClipboardLink> links,
  required ValueChanged<ResolvedClipboardLink> onSelect,
}) async {
  if (links.isEmpty) return;
  final preferChinese = context.isChinese;
  final titles = [
    for (final link in links)
      link.peekOfflineTitle(
        controller.catalog.index,
        preferChinese: preferChinese,
      ),
  ];

  var picked = false;
  await showNouveauModalSheet<void>(
    context: context,
    builder: (sheetCtx) {
      return ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(sheetCtx).height * 0.62,
        ),
        child: NouveauGlassBottomSheet(
          title: sheetCtx.tr(
            '剪贴板中的 ${links.length} 个链接',
            '${links.length} links in clipboard',
          ),
          titleIcon: Icons.content_paste_go_rounded,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < links.length; i++)
                _ClipboardLinkRow(
                  link: links[i],
                  offlineTitle: titles[i],
                  onTap: () {
                    if (picked) return;
                    picked = true;
                    Navigator.of(sheetCtx).pop();
                    onSelect(links[i]);
                  },
                ),
            ],
          ),
        ),
      );
    },
  );
}

class _ClipboardLinkRow extends StatelessWidget {
  const _ClipboardLinkRow({
    required this.link,
    required this.offlineTitle,
    required this.onTap,
  });

  final ResolvedClipboardLink link;
  final String? offlineTitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final kind = link.kindLabel(context);
    final target = offlineTitle ?? link.fallbackTargetLabel(context);
    // Lead with the distinguishing title/ID so narrow viewports and large
    // text scales never clip the identifier off the end of the line.
    final title = target.isEmpty ? kind : '$target · $kind';
    return PrismListRow(
      leading: link.isBangumi
          ? const BangumiGlyphBadge()
          : link.isAniList
          ? const AniListGlyphBadge()
          : const PrismGlyphBadge(icon: Icons.auto_stories_outlined),
      title: title,
      subtitle: link.displayPath,
      trailing: const Icon(Icons.chevron_right_rounded, size: 18),
      onTap: onTap,
    );
  }
}
